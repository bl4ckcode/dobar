"""
Staff Management Routes - Endpoints for managing bar staff
"""

from fastapi import APIRouter, Depends, HTTPException, status, Query
from fastapi import Body
from pydantic import BaseModel, EmailStr
from typing import Optional, List
from datetime import datetime, timezone
import json

from ...database import database
from ...auth.rbac_middleware import (
    AuthUser, BarAuthContext, 
    get_current_user, require_bar_role, require_bar_permission,
    add_user_to_bar, remove_user_from_bar, get_user_bars
)
from ...auth.rbac_models import (
    BarRole, Permission, BarStaff, StaffInvitation, UserProfile, get_permissions_for_role,
    role_within_rank,
)
from ...auth.auth_models import User
from ...bars_and_restaurants.models.relational_models import Bar
from ...bars_and_restaurants.services.staff_invitations import (
    create_staff_invitation, lock_bar_invitations, normalize_email,
    normalize_phone, sanitized_invitation_errors,
)
from ...errors import APIError, ErrorCode
from ...bars_and_restaurants.services.staff_invitation_delivery import deliver_staff_invitation


def _record_get(record, key, default=None):
    """Safe accessor for databases.Record objects (which lack .get())."""
    try:
        return record[key]
    except (KeyError, IndexError):
        return default


staff_router = APIRouter(prefix="/bars/{bar_id}/staff", tags=["Staff Management"])


# SCHEMAS
class StaffMember(BaseModel):
    id: int
    user_id: int
    bar_id: int
    role: str
    nickname: Optional[str] = None
    employee_id: Optional[str] = None
    is_active: bool
    display_name: Optional[str] = None
    email: Optional[str] = None
    phone: Optional[str] = None

class StaffInviteRequest(BaseModel):
    contact: str  # Email or phone number
    role: str

class StaffUpdateRequest(BaseModel):
    role: Optional[str] = None
    nickname: Optional[str] = None
    is_active: Optional[bool] = None

class StaffInvitationResponse(BaseModel):
    id: int
    bar_id: int
    email: Optional[str]
    phone: Optional[str]
    role: str
    status: str
    invitation_code: str
    expires_at: datetime

class StaffRoleUpdateRequest(BaseModel):
    role: str

class MyBarsResponse(BaseModel):
    bar_id: int
    bar_name: str
    role: str
    permissions: List[str]


class InvitationCodeRequest(BaseModel):
    invitation_code: str


class InvitationPreviewResponse(BaseModel):
    venue_name: str
    venue_address: Optional[str] = None
    venue_image_url: Optional[str] = None
    role: str
    masked_recipient: str
    expires_at: datetime
    permissions: List[str]


class PendingInvitationResponse(InvitationPreviewResponse):
    invitation_id: int
    invitation_code: str
    bar_id: int


class AcceptInvitationResponse(BaseModel):
    bar_id: int
    bar_name: str
    role: str
    permissions: List[str]
    message: str


# ROUTES
@staff_router.get("", response_model=List[StaffMember])
async def list_staff(
    bar_id: int,
    auth: BarAuthContext = Depends(require_bar_permission(Permission.STAFF_VIEW))
):
    """List all staff members for a bar."""
    query = """
        SELECT bs.id, bs.user_id, bs.bar_id, bs.role, bs.nickname, 
               bs.employee_id, bs.is_active, up.display_name, u.email, 
               u.phone_number as phone
        FROM bar_staff bs
        LEFT JOIN user_profiles up ON bs.user_id = up.user_id
        LEFT JOIN users u ON bs.user_id = u.id
        WHERE bs.bar_id = :bar_id AND bs.is_active = true
        ORDER BY bs.role, bs.created_at
    """
    results = await database.fetch_all(query, {"bar_id": bar_id})
    return [StaffMember(**dict(r)) for r in results]


@staff_router.post("/invite", response_model=StaffInvitationResponse)
async def invite_staff(
    bar_id: int,
    invite: StaffInviteRequest,
    auth: BarAuthContext = Depends(require_bar_permission(Permission.STAFF_MANAGE))
):
    """Invite someone to join the bar's staff.

    Authorization (role defaults + custom permissions) is shared with the
    compatibility route ``POST /staff/invite``. Contact/role validation, the
    no-inviting-above-your-own-role rule, the existing-member check,
    code generation and persistence are all delegated to
    ``create_staff_invitation``.
    """
    invitation = await create_staff_invitation(auth, invite.contact, invite.role)
    await deliver_staff_invitation(invitation)
    return StaffInvitationResponse(**invitation)


@staff_router.put("/{staff_id}/role")
async def update_staff_role(
    bar_id: int,
    staff_id: int,
    request: StaffRoleUpdateRequest,
    auth: BarAuthContext = Depends(require_bar_permission(Permission.STAFF_MANAGE))
):
    """Change a staff member's role.

    Same rank rule as invitations: nobody can assign a role above their own,
    or change the role of someone ranked above them. This includes the
    caller's own membership, so e.g. a cashier holding ``staff:manage`` cannot
    promote themselves (or anyone) to manager/admin/owner.
    """
    try:
        new_role = BarRole(request.role)
    except ValueError:
        raise HTTPException(status_code=400, detail=f"Invalid role: {request.role}")
        
    staff = await database.fetch_one(
        BarStaff.__table__.select().where(
            (BarStaff.id == staff_id) & (BarStaff.bar_id == bar_id) & (BarStaff.is_active == True)
        )
    )
    if not staff:
        raise APIError.not_found("Staff member")
        
    # Security checks
    if staff["role"] == BarRole.OWNER.value and not auth.is_owner():
        raise HTTPException(status_code=403, detail="Only owner can change another owner's role")
        
    if new_role == BarRole.OWNER and not auth.is_owner():
        raise HTTPException(status_code=403, detail="Only owner can promote someone to owner")

    if not role_within_rank(auth.role, staff["role"]):
        raise HTTPException(
            status_code=403,
            detail=f"Cannot change the role of a {staff['role']}: role is above your own ({auth.role})",
        )

    if not role_within_rank(auth.role, new_role):
        raise HTTPException(
            status_code=403,
            detail=f"Cannot assign {new_role.value}: role is above your own ({auth.role})",
        )
        
    # Write only if the target is still the active member (and role) that the
    # rank checks above were made against; a concurrent promotion must not be
    # overwritten by a caller who was only allowed to change the old role.
    updated = await database.fetch_one(
        BarStaff.__table__.update()
        .where(
            (BarStaff.id == staff_id)
            & (BarStaff.bar_id == bar_id)
            & (BarStaff.is_active == True)
            & (BarStaff.role == staff["role"])
        )
        .values(role=new_role.value, updated_at=datetime.utcnow())
        .returning(BarStaff.id)
    )
    if updated is None:
        raise APIError.conflict("Staff member changed; reload and try again")

    return {
        "message": "Role updated successfully",
        "staff_id": str(staff_id),
        "new_role": new_role.value
    }


@staff_router.delete("/{staff_id}")
async def remove_staff(
    bar_id: int,
    staff_id: int,
    auth: BarAuthContext = Depends(require_bar_permission(Permission.STAFF_MANAGE))
):
    """Remove a staff member from the bar.

    Same rank rule as invitations and role changes: nobody can remove a
    member ranked above them (e.g. a cashier holding ``staff:manage`` cannot
    remove a manager, admin or owner).
    """
    staff = await database.fetch_one(
        BarStaff.__table__.select().where(
            (BarStaff.id == staff_id) & (BarStaff.bar_id == bar_id)
        )
    )
    if not staff:
        raise APIError.not_found("Staff member")
    
    if staff["role"] == BarRole.OWNER.value and not auth.is_owner():
        raise HTTPException(status_code=403, detail="Only owner can remove another owner")

    if not role_within_rank(auth.role, staff["role"]):
        raise HTTPException(
            status_code=403,
            detail=f"Cannot remove a {staff['role']}: role is above your own ({auth.role})",
        )
    
    # Same guard as the role update: remove only the membership that was
    # authorized above, not one promoted in the meantime.
    removed = await database.fetch_one(
        BarStaff.__table__.update()
        .where(
            (BarStaff.id == staff_id)
            & (BarStaff.bar_id == bar_id)
            & (BarStaff.role == staff["role"])
        )
        .values(is_active=False, updated_at=datetime.utcnow())
        .returning(BarStaff.id)
    )
    if removed is None:
        raise APIError.conflict("Staff member changed; reload and try again")
    return {"message": "Staff member removed"}


# MY BARS ROUTER
my_bars_router = APIRouter(prefix="/me/bars", tags=["My Bars"])


@my_bars_router.get("", response_model=List[MyBarsResponse])
async def get_my_bars(user: AuthUser = Depends(get_current_user)):
    """Get all bars the current user has access to."""
    bars = await get_user_bars(user.id)
    result = []
    for bar in bars:
        try:
            role_enum = BarRole(bar["role"])
            permissions = [p.value for p in get_permissions_for_role(role_enum)]
        except ValueError:
            permissions = []
        result.append(MyBarsResponse(
            bar_id=bar["bar_id"], bar_name=bar["bar_name"],
            role=bar["role"], permissions=permissions
        ))
    return result


def _mask_recipient(email, phone):
    if email:
        local, _, domain = email.partition("@")
        if len(local) <= 2:
            masked_local = local[0] + "*" * max(len(local)-1, 1)
        else:
            masked_local = local[0] + "*" * (len(local)-2) + local[-1]
        return f"{masked_local}@{domain}"
    if phone:
        digits = "".join(ch for ch in phone if ch.isdigit())
        if len(digits) <= 4:
            return "*" * len(digits)
        return "*" * (len(digits)-4) + digits[-4:]
    return ""


def _normalize_phone(value):
    # Same rule the invite flow uses to detect existing members.
    return normalize_phone(value)


def _recipient_matches(invitation, user):
    inv_email = _record_get(invitation, "email")
    inv_phone = _record_get(invitation, "phone")
    # Reject malformed invitations where both contacts are NULL — fail closed.
    if not inv_email and not inv_phone:
        return False
    if inv_email:
        if not user.email:
            return False
        if normalize_email(inv_email) != normalize_email(user.email):
            return False
    if inv_phone:
        if not user.phone_number:
            return False
        if not _normalize_phone(inv_phone) or _normalize_phone(inv_phone) != _normalize_phone(user.phone_number):
            return False
    return True


def _require_verified_contact(invitation, user):
    """Fail closed: matching contact must be server-verified on the user."""
    invitation_email = _record_get(invitation, "email")
    invitation_phone = _record_get(invitation, "phone")
    if invitation_email and not user.email_verified:
        raise APIError(
            403, ErrorCode.INVITATION_CONTACT_UNVERIFIED,
            "Invitation recipient email is not verified",
            details={"contact_type": ["email"]},
        )
    if invitation_phone and not user.phone_verified:
        raise APIError(
            403, ErrorCode.INVITATION_CONTACT_UNVERIFIED,
            "Invitation recipient phone is not verified",
            details={"contact_type": ["phone"]},
        )


def _invitation_expired(invitation):
    expires_at = invitation["expires_at"]
    if expires_at.tzinfo is None:
        expires_at = expires_at.replace(tzinfo=timezone.utc)
    return expires_at < datetime.now(timezone.utc)


@my_bars_router.get("/invitations/pending", response_model=List[PendingInvitationResponse])
async def get_pending_invitations(user: AuthUser = Depends(get_current_user)):
    async with sanitized_invitation_errors(
        "list", message="Could not load pending invitations", user_id=user.id,
    ):
        return await _get_pending_invitations(user)


async def _get_pending_invitations(user: AuthUser):
    from sqlalchemy import and_, or_, func

    contacts = []
    if user.email and user.email_verified:
        contacts.append(func.lower(func.trim(StaffInvitation.email)) == user.email.strip().lower())
    if user.phone_number and user.phone_verified:
        contacts.append(
            func.regexp_replace(StaffInvitation.phone, "[^0-9]", "", "g")
            == _normalize_phone(user.phone_number)
        )
    if not contacts:
        return []
    invitations = await database.fetch_all(
        StaffInvitation.__table__.select().where(and_(
            StaffInvitation.status == "pending",
            StaffInvitation.expires_at > datetime.utcnow(),
            or_(*contacts),
        )).order_by(StaffInvitation.expires_at, StaffInvitation.id)
    )
    result = []
    for invitation in invitations:
        if invitation["status"] != "pending" or _invitation_expired(invitation):
            continue
        if not _recipient_matches(invitation, user):
            continue
        try:
            _require_verified_contact(invitation, user)
        except APIError:
            continue
        bar = await database.fetch_one(Bar.__table__.select().where(Bar.id == invitation["bar_id"]))
        if not bar:
            continue
        preview = _invitation_preview(invitation, bar)
        result.append(PendingInvitationResponse(
            **preview.model_dump(), invitation_id=invitation["id"],
            invitation_code=invitation["invitation_code"], bar_id=invitation["bar_id"],
        ))
    return result


def _invitation_preview(invitation, bar):
    try:
        role = BarRole(invitation["role"])
    except ValueError:
        raise APIError(422, ErrorCode.VALIDATION_ERROR, "Invalid role stored in invitation")
    expires_at = invitation["expires_at"]
    if expires_at.tzinfo is None:
        expires_at = expires_at.replace(tzinfo=timezone.utc)
    return InvitationPreviewResponse(
        venue_name=bar["name"],
        venue_address=_record_get(bar, "address"),
        venue_image_url=_record_get(bar, "logo_url") or _record_get(bar, "cover_url"),
        role=role.value,
        masked_recipient=_mask_recipient(_record_get(invitation, "email"), _record_get(invitation, "phone")),
        expires_at=expires_at,
        permissions=[p.value for p in get_permissions_for_role(role)],
    )


@my_bars_router.post("/invitations/preview", response_model=InvitationPreviewResponse)
async def preview_invitation(payload: InvitationCodeRequest, user: AuthUser = Depends(get_current_user)):
    async with sanitized_invitation_errors("preview", user_id=user.id):
        return await _preview_invitation(payload, user)


async def _preview_invitation(payload: InvitationCodeRequest, user: AuthUser):
    invitation = await database.fetch_one(
        StaffInvitation.__table__.select().where(
            StaffInvitation.invitation_code == payload.invitation_code
        )
    )
    if not invitation:
        raise APIError(404, ErrorCode.INVITATION_INVALID, "Invitation not found")
    if invitation["status"] == "revoked":
        raise APIError(410, ErrorCode.INVITATION_REVOKED, "Invitation revoked")
    if invitation["status"] == "expired" or _invitation_expired(invitation):
        raise APIError(410, ErrorCode.INVITATION_EXPIRED, "Invitation expired")
    if invitation["status"] == "accepted":
        accepted_by = _record_get(invitation, "accepted_by_user_id")
        if accepted_by is not None and accepted_by != user.id:
            raise APIError(409, ErrorCode.INVITATION_ALREADY_USED, "Invitation already used")
        if accepted_by not in (None, user.id):
            raise APIError(410, ErrorCode.BAD_REQUEST, "Invitation already used")
    if not _recipient_matches(invitation, user):
        raise APIError(403, ErrorCode.INVITATION_CONTACT_MISMATCH, "Invitation recipient does not match authenticated user")
    _require_verified_contact(invitation, user)

    bar = await database.fetch_one(
        Bar.__table__.select().where(Bar.id == invitation["bar_id"])
    )
    if not bar:
        raise APIError(404, ErrorCode.NOT_FOUND, "Bar not found")

    return _invitation_preview(invitation, bar)


@my_bars_router.post("/accept-invitation", response_model=AcceptInvitationResponse)
async def accept_invitation(
    payload: Optional[InvitationCodeRequest] = Body(None),
    invitation_code: Optional[str] = Query(None),
    user: AuthUser = Depends(get_current_user),
):
    # Sanitized: a failure here (e.g. inside the claim/membership transaction,
    # which then rolls back) never logs or returns the code or contact.
    async with sanitized_invitation_errors("accept", user_id=user.id):
        return await _accept_invitation(payload, invitation_code, user)


async def _accept_invitation(
    payload: Optional[InvitationCodeRequest],
    invitation_code: Optional[str],
    user: AuthUser,
):
    if payload is not None and invitation_code is not None and payload.invitation_code != invitation_code:
        raise APIError(400, ErrorCode.BAD_REQUEST, "Conflicting invitation_code values")
    code = payload.invitation_code if payload is not None else invitation_code
    if not code:
        raise APIError(400, ErrorCode.VALIDATION_ERROR, "invitation_code is required")

    invitation = await database.fetch_one(
        StaffInvitation.__table__.select().where(
            StaffInvitation.invitation_code == code
        )
    )
    if not invitation:
        raise APIError(404, ErrorCode.INVITATION_INVALID, "Invitation not found")
    if invitation["status"] == "revoked":
        raise APIError(410, ErrorCode.INVITATION_REVOKED, "Invitation revoked")
    # Accepted check before expiry: a same-user replay after expiry returns
    # current active access, never 410, and never restores removed access.
    accepted_by = _record_get(invitation, "accepted_by_user_id")
    if invitation["status"] == "accepted":
        if accepted_by is not None and accepted_by != user.id:
            raise APIError(409, ErrorCode.INVITATION_ALREADY_USED, "Invitation already used by another user")
        if not _recipient_matches(invitation, user):
            raise APIError(403, ErrorCode.INVITATION_CONTACT_MISMATCH, "Invitation recipient does not match authenticated user")
        _require_verified_contact(invitation, user)
        # Replay: return current active membership, never restore removed access.
        current_staff = await database.fetch_one(
            BarStaff.__table__.select().where(
                (BarStaff.user_id == user.id) &
                (BarStaff.bar_id == invitation["bar_id"]) &
                (BarStaff.is_active == True)
            )
        )
        bar = await database.fetch_one(Bar.__table__.select().where(Bar.id == invitation["bar_id"]))
        if current_staff:
            current_role = BarRole(current_staff["role"])
            current_permissions = [p.value for p in get_permissions_for_role(current_role)]
            return AcceptInvitationResponse(
                bar_id=invitation["bar_id"],
                bar_name=bar["name"] if bar else "",
                role=current_role.value,
                permissions=current_permissions,
                message="Invitation already accepted",
            )
        raise APIError(403, ErrorCode.INVITATION_ALREADY_USED, "Invitation already accepted; no active membership")
    if invitation["status"] == "expired" or _invitation_expired(invitation):
        raise APIError(410, ErrorCode.INVITATION_EXPIRED, "Invitation expired")
    if not _recipient_matches(invitation, user):
        contact_types = []
        if _record_get(invitation, "email"):
            contact_types.append("email")
        if _record_get(invitation, "phone"):
            contact_types.append("phone")
        raise APIError(
            403, ErrorCode.INVITATION_CONTACT_MISMATCH,
            "Invitation recipient does not match authenticated user",
            details={"contact_type": contact_types},
        )
    _require_verified_contact(invitation, user)

    if invitation["status"] != "pending":
        raise APIError(410, ErrorCode.INVITATION_ALREADY_USED, "Invitation is not pending")

    try:
        role = BarRole(invitation["role"])
    except ValueError:
        raise APIError(422, ErrorCode.VALIDATION_ERROR, "Invalid role stored in invitation")
    bar = await database.fetch_one(Bar.__table__.select().where(Bar.id == invitation["bar_id"]))
    if not bar:
        raise APIError(404, ErrorCode.NOT_FOUND, "Bar not found")

    claimed_invitation = False
    async with database.transaction():
        # Same per-venue lock as invitation issuance, taken first (issuance
        # also locks the bar before touching invitations, so there is no
        # lock-order inversion). Without it, an acceptance could commit
        # between issuance's membership check and its insert, leaving a
        # pending invitation for someone who just became an active member.
        await lock_bar_invitations(invitation["bar_id"])
        now_naive = datetime.utcnow()
        claimed_row = await database.fetch_one(
            StaffInvitation.__table__.update()
            .where(
                (StaffInvitation.id == invitation["id"]) &
                (StaffInvitation.status == "pending")
            )
            .values(
                status="accepted",
                accepted_at=now_naive,
                accepted_by_user_id=user.id,
            )
            .returning(StaffInvitation.__table__.c.id)
        )
        claimed_invitation = claimed_row is not None
        if claimed_invitation:
            await add_user_to_bar(
                user.id,
                invitation["bar_id"],
                role,
                invitation["invited_by_id"],
            )

    if not claimed_invitation:
        current_invitation = await database.fetch_one(
            StaffInvitation.__table__.select().where(
                StaffInvitation.id == invitation["id"]
            )
        )
        if (
            current_invitation
            and current_invitation["status"] == "accepted"
            and _record_get(current_invitation, "accepted_by_user_id") == user.id
        ):
            current_staff = await database.fetch_one(
                BarStaff.__table__.select().where(
                    (BarStaff.user_id == user.id)
                    & (BarStaff.bar_id == invitation["bar_id"])
                    & (BarStaff.is_active == True)
                )
            )
            if current_staff:
                current_role = BarRole(current_staff["role"])
                return AcceptInvitationResponse(
                    bar_id=invitation["bar_id"],
                    bar_name=bar["name"],
                    role=current_role.value,
                    permissions=[
                        permission.value
                        for permission in get_permissions_for_role(current_role)
                    ],
                    message="Invitation already accepted",
                )
        raise APIError(409, ErrorCode.INVITATION_ALREADY_USED, "Invitation already used")

    permissions = [p.value for p in get_permissions_for_role(role)]
    return AcceptInvitationResponse(
        bar_id=invitation["bar_id"],
        bar_name=bar["name"],
        role=invitation["role"],
        permissions=permissions,
        message="Invitation accepted",
    )
