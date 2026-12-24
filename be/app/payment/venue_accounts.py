"""Venue-owned payment accounts (Mercado Pago Split 1:1). Spec: .specs/payment-provider/M01.

A venue owner connects the venue's Mercado Pago account through OAuth. The
payment engine (DPE) exchanges the code and returns ``seller_credential``:
ciphertext only the DPE can open. The backend stores it per venue, sends it with
the venue's charges and refunds, and hands it back to the DPE for webhook
re-reads. It is never logged or returned to clients.

Behind ``MERCADOPAGO_PURCHASES_ENABLED``: while off, purchases keep going to
Pagar.me exactly as before and nothing here is consulted at checkout.
"""

import asyncio
import base64
import hashlib
import logging
import os
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from sqlalchemy import String, cast, select

from app.auth.rbac_models import BarRole, BarStaff
from app.errors import APIError, ErrorCode

from .models import PaymentOAuthState, VenuePaymentAccount

logger = logging.getLogger(__name__)

PROVIDER = "mercadopago"
STATE_TTL = timedelta(minutes=10)
# A Pix charge can wait this long for its payment; until then the venue's
# credential is kept so the approval notification can still be read.
PENDING_PAYMENT_WINDOW = timedelta(days=2)
CONNECTED = "connected"
NEEDS_RECONNECTION = "needs_reconnection"
DISCONNECTED = "disconnected"
NOT_CONNECTED = "not_connected"
SELLER_ERRORS = ("SELLER_NOT_CONNECTED", "SELLER_UNAUTHORIZED")


class VenueConnectionError(Exception):
    """OAuth callback could not complete; ``reason`` is safe to show in a URL."""

    def __init__(self, reason: str, bar_id: Optional[int] = None):
        super().__init__(reason)
        self.reason = reason
        self.bar_id = bar_id


def mercadopago_purchases_enabled() -> bool:
    return os.getenv("MERCADOPAGO_PURCHASES_ENABLED", "false").lower() == "true"


def purchase_provider() -> str:
    return PROVIDER if mercadopago_purchases_enabled() else "pagarme"


def venue_payments_unavailable() -> APIError:
    return APIError(
        status_code=409,
        error_code=ErrorCode.VENUE_PAYMENTS_UNAVAILABLE,
        message="This venue cannot take in-app payments right now",
    )


def _now() -> datetime:
    # Naive UTC, like every other timestamp in this schema.
    return datetime.utcnow()


def _naive_utc(value: Any) -> Optional[datetime]:
    if not value:
        return None
    if isinstance(value, str):
        value = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if value.tzinfo is not None:
        value = value.astimezone(timezone.utc).replace(tzinfo=None)
    return value


def _hash_state(state: str) -> str:
    return hashlib.sha256(state.encode()).hexdigest()


def _table():
    return VenuePaymentAccount.__table__


async def is_active_owner(db, user_id: int, bar_id: int) -> bool:
    row = await db.fetch_one(BarStaff.__table__.select().where(
        BarStaff.user_id == user_id, BarStaff.bar_id == bar_id,
        BarStaff.is_active == True,  # noqa: E712
        BarStaff.role == BarRole.OWNER.value,
    ))
    return row is not None


async def get_account(db, bar_id: int):
    return await db.fetch_one(_table().select().where(
        VenuePaymentAccount.bar_id == bar_id, VenuePaymentAccount.provider == PROVIDER
    ))


async def connected_account(db, bar_id: int):
    account = await get_account(db, bar_id)
    if account and account["status"] == CONNECTED and account["sealed_credential"]:
        return account
    return None


async def sellers_by_bar(db, bar_ids) -> dict:
    """Mercado Pago seller each venue is (or was last) connected to."""
    rows = await db.fetch_all(_table().select().where(
        VenuePaymentAccount.provider == PROVIDER, VenuePaymentAccount.bar_id.in_(bar_ids)))
    return {row["bar_id"]: row["seller_user_id"] for row in rows}


async def account_status(db, bar_id: int) -> dict:
    account = await get_account(db, bar_id)
    status = account["status"] if account else NOT_CONNECTED
    return {
        "provider": PROVIDER,
        "status": status,
        "purchases_enabled": mercadopago_purchases_enabled(),
        "seller_user_id": account["seller_user_id"] if account and status != DISCONNECTED else None,
        "live_mode": bool(account["live_mode"]) if account else False,
        "connected_at": account["connected_at"] if account else None,
        "expires_at": account["expires_at"] if account and status == CONNECTED else None,
    }


async def checkout_config(db, bar_id: int) -> dict:
    """What a paying customer's app needs: which provider, and the venue's public tokenization key."""
    if not mercadopago_purchases_enabled():
        return {"provider": "pagarme", "available": True, "public_key": None, "saved_cards": True}
    account = await connected_account(db, bar_id)
    return {
        "provider": PROVIDER,
        "available": account is not None and bool(account["public_key"]),
        "public_key": account["public_key"] if account else None,
        "saved_cards": account is not None and bool(account["public_key"]),
    }


# ------------------------------------------------------------------ connection


async def start_mercadopago_connection(db, dpe, bar_id: int, user_id: int) -> str:
    """Authorization URL for the owner; the state is single use and lasts 10 minutes."""
    state = secrets.token_urlsafe(32)
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    result = await dpe.mercadopago_authorization_url(state, challenge)
    if result.get("status") == "error" or not result.get("authorization_url"):
        raise APIError(status_code=503, error_code=ErrorCode.SERVER_UNAVAILABLE,
                       message="Mercado Pago connection is unavailable; try again later")
    now = _now()
    await db.execute(PaymentOAuthState.__table__.insert().values(
        state_hash=_hash_state(state), provider=PROVIDER, bar_id=bar_id, user_id=user_id,
        code_verifier=verifier, expires_at=now + STATE_TTL, created_at=now,
    ))
    return result["authorization_url"]


async def complete_mercadopago_connection(db, dpe, state: str, code: str) -> int:
    """Finish the OAuth callback. Returns the connected bar id or raises VenueConnectionError."""
    if not state or not code:
        raise VenueConnectionError("invalid_request")
    table = PaymentOAuthState.__table__
    async with db.transaction():
        row = await db.fetch_one(
            table.select().where(PaymentOAuthState.state_hash == _hash_state(state)).with_for_update()
        )
        if row is None or row["used_at"] is not None or row["expires_at"] < _now():
            raise VenueConnectionError("invalid_state")
        # Single use whatever happens next: a replayed callback is rejected.
        await db.execute(table.update().where(PaymentOAuthState.id == row["id"]).values(used_at=_now()))
    bar_id = row["bar_id"]
    if not await is_active_owner(db, row["user_id"], bar_id):
        raise VenueConnectionError("not_owner", bar_id)
    existing = await get_account(db, bar_id)
    if existing:
        # The venue's connection changed after this Connect click (a disconnect
        # or another connect finished first): this callback is stale.
        changed_at = existing["connected_at"]
        if existing["status"] == DISCONNECTED and existing["updated_at"]:
            changed_at = max(filter(None, [changed_at, existing["updated_at"]]))
        if changed_at and changed_at > row["created_at"]:
            raise VenueConnectionError("connection_changed", bar_id)
    result = await dpe.mercadopago_exchange(code, row["code_verifier"])
    if result.get("status") == "error" or not result.get("seller_credential"):
        logger.warning("Mercado Pago code exchange failed for bar %s (%s)", bar_id, result.get("error_code"))
        raise VenueConnectionError("authorization_failed", bar_id)
    new_seller = str(result.get("seller_user_id") or "")
    if (existing and existing["sealed_credential"] and existing["seller_user_id"]
            and new_seller and new_seller != existing["seller_user_id"]
            and await has_pending_payments(db, bar_id)):
        # Replacing the credential would orphan payments still waiting at the old seller.
        raise VenueConnectionError("payments_pending", bar_id)
    await _store_credential(db, bar_id, result, connected_by=row["user_id"])
    logger.info("Bar %s connected Mercado Pago seller %s", bar_id, result.get("seller_user_id"))
    return bar_id


async def _store_credential(
    db, bar_id: int, result: dict, connected_by: Optional[int] = None,
    replacing: Optional[str] = None,
) -> bool:
    """Persist a credential. With ``replacing`` (a refresh), only the credential
    that was refreshed may be replaced, so a refresh that finishes after a
    disconnect or reconnect cannot restore or overwrite the newer state."""
    now = _now()
    values = {
        "status": CONNECTED,
        "sealed_credential": result["seller_credential"],
        "can_refresh": bool(result.get("can_refresh")),
        "expires_at": _naive_utc(result.get("expires_at")),
        "refresh_after": _naive_utc(result.get("refresh_after")),
        "last_error_code": None,
        "updated_at": now,
    }
    if result.get("seller_user_id"):
        values["seller_user_id"] = str(result["seller_user_id"])
    if result.get("public_key"):
        values["public_key"] = result["public_key"]
    if "live_mode" in result:
        values["live_mode"] = bool(result["live_mode"])
    if connected_by is not None:
        values.update(connected_by_user_id=connected_by, connected_at=now)
    if replacing is not None:
        updated = await db.fetch_val(_table().update().where(
            VenuePaymentAccount.bar_id == bar_id, VenuePaymentAccount.provider == PROVIDER,
            VenuePaymentAccount.status == CONNECTED, VenuePaymentAccount.sealed_credential == replacing,
        ).values(**values).returning(_table().c.id))
        return updated is not None
    existing = await get_account(db, bar_id)
    if existing:
        await db.execute(_table().update().where(_table().c.id == existing["id"]).values(**values))
    else:
        await db.execute(_table().insert().values(bar_id=bar_id, provider=PROVIDER, **values))
    return True


async def has_pending_payments(db, bar_id: int) -> bool:
    """Payments that may still settle at the current seller: known pending ones, and
    charges whose outcome never reached us (the retry or notification needs that seller)."""
    from app.bars_and_restaurants.models.relational_models import Order
    from .models import IdempotencyKey
    from .order_payments import attempt_failed

    row = await db.fetch_one(Order.__table__.select().where(
        Order.bar_id == bar_id, Order.payment_status == "pending",
        Order.payment_id.isnot(None),
        Order.updated_at > _now() - PENDING_PAYMENT_WINDOW,
    ).limit(1))
    if row is not None:
        return True
    attempts = await db.fetch_all(select(IdempotencyKey.response_body).select_from(
        IdempotencyKey.__table__.join(Order.__table__, IdempotencyKey.request_path
            == cast("/payments/v2/charge/", String) + cast(Order.id, String))
    ).where(
        Order.bar_id == bar_id, Order.payment_status != "paid",
        IdempotencyKey.created_at > _now() - PENDING_PAYMENT_WINDOW,
    ))
    for attempt in attempts:
        result = (attempt["response_body"] or {}).get("result") or {}
        if not result or (result.get("status") == "error" and not attempt_failed(result)):
            return True
    return False


async def disconnect(db, bar_id: int) -> None:
    """Stop new purchases at once. Revoking the app on Mercado Pago is the owner's step.

    The credential is dropped now only if nothing is waiting to settle; otherwise
    it stays (usable only to read existing payments) until the purge below."""
    values = dict(status=DISCONNECTED, can_refresh=False, refresh_after=None, updated_at=_now())
    if not await has_pending_payments(db, bar_id):
        values["sealed_credential"] = None
    await db.execute(_table().update().where(
        VenuePaymentAccount.bar_id == bar_id, VenuePaymentAccount.provider == PROVIDER
    ).values(**values))


async def purge_settled_credentials(db) -> int:
    """Drop credentials kept after a disconnect once no payment is waiting."""
    rows = await db.fetch_all(_table().select().where(
        VenuePaymentAccount.provider == PROVIDER,
        VenuePaymentAccount.status == DISCONNECTED,
        VenuePaymentAccount.sealed_credential.isnot(None),
    ))
    purged = 0
    for account in rows:
        if not await has_pending_payments(db, account["bar_id"]):
            await db.execute(_table().update().where(_table().c.id == account["id"]).values(
                sealed_credential=None, updated_at=_now()))
            purged += 1
    return purged


async def mark_needs_reconnection(db, bar_id: int, error_code: str, credential: Optional[str] = None) -> None:
    """Flag the account. ``credential`` is the one that failed: a failure for an
    older credential must not disable a newer connection."""
    conditions = [
        VenuePaymentAccount.bar_id == bar_id, VenuePaymentAccount.provider == PROVIDER,
        VenuePaymentAccount.status == CONNECTED,
    ]
    if credential is not None:
        conditions.append(VenuePaymentAccount.sealed_credential == credential)
    await db.execute(_table().update().where(*conditions).values(
        status=NEEDS_RECONNECTION, last_error_code=error_code[:40], updated_at=_now()))
    logger.warning("Bar %s Mercado Pago account needs reconnection (%s)", bar_id, error_code)


# ------------------------------------------------------------------ credentials


def _same_seller_credential(current, account) -> Optional[str]:
    """The credential now in place, unless the venue moved to another seller: callers
    chose their customer and card for the seller in ``account``."""
    if current and current["status"] == CONNECTED \
            and current["seller_user_id"] == account["seller_user_id"]:
        return current["sealed_credential"]
    return None


async def _refresh(db, dpe, account) -> Optional[str]:
    """Refresh a due credential. Returns a usable credential of the same seller or None."""
    used = account["sealed_credential"]
    result = await dpe.mercadopago_refresh(used)
    if result.get("status") != "error" and result.get("seller_credential"):
        if await _store_credential(db, account["bar_id"], result, replacing=used):
            return result["seller_credential"]
        # Superseded (disconnect, reconnect or a concurrent refresh) while in flight.
        return _same_seller_credential(await get_account(db, account["bar_id"]), account)
    code = result.get("error_code") or "UNKNOWN"
    if code in SELLER_ERRORS:
        # Refresh tokens rotate: a concurrent refresh may already have replaced
        # this one, in which case its result is the one to use.
        current = await get_account(db, account["bar_id"])
        if current and current["status"] == CONNECTED and current["sealed_credential"] not in (None, used):
            return _same_seller_credential(current, account)
        await mark_needs_reconnection(db, account["bar_id"], code, used)
        return None
    logger.warning("Mercado Pago refresh for bar %s deferred (%s)", account["bar_id"], code)
    expires_at = account["expires_at"]
    return used if expires_at is None or expires_at > _now() else None


async def usable_credential(db, dpe, account) -> Optional[str]:
    refresh_after = account["refresh_after"]
    if account["can_refresh"] and refresh_after is not None and refresh_after <= _now():
        return await _refresh(db, dpe, account)
    expires_at = account["expires_at"]
    if expires_at is not None and expires_at <= _now():
        await mark_needs_reconnection(db, account["bar_id"], "EXPIRED", account["sealed_credential"])
        return None
    return account["sealed_credential"]


async def ensure_venue_can_take_payments(db, bar_id: int, dpe=None) -> None:
    """Pre-checkout check. With ``dpe`` it also resolves credential usability
    (refreshing a due one), so an expired credential fails before any order is
    created instead of after the cart is cleared."""
    if not mercadopago_purchases_enabled():
        return
    account = await connected_account(db, bar_id)
    if account is None:
        raise venue_payments_unavailable()
    if dpe is not None and not await usable_credential(db, dpe, account):
        raise venue_payments_unavailable()


async def optional_seller_credential(db, dpe, bar_id: int) -> Optional[str]:
    """Credential for follow-up operations (refunds); None when not applicable."""
    account = await connected_account(db, bar_id)
    if account is None:
        return None
    return await usable_credential(db, dpe, account)


async def credential_for_seller(db, seller_user_id: str) -> Optional[str]:
    row = await db.fetch_one(_table().select().where(
        VenuePaymentAccount.provider == PROVIDER,
        VenuePaymentAccount.seller_user_id == str(seller_user_id),
        # A disconnected venue keeps read access for payments already taken.
        VenuePaymentAccount.status.in_([CONNECTED, DISCONNECTED]),
        VenuePaymentAccount.sealed_credential.isnot(None),
    ).order_by(VenuePaymentAccount.updated_at.desc()))
    return row["sealed_credential"] if row else None


async def refresh_due_accounts(db, dpe, now: Optional[datetime] = None) -> int:
    rows = await db.fetch_all(_table().select().where(
        VenuePaymentAccount.provider == PROVIDER,
        VenuePaymentAccount.status == CONNECTED,
        VenuePaymentAccount.can_refresh == True,  # noqa: E712
        VenuePaymentAccount.refresh_after <= (now or _now()),
    ))
    for account in rows:
        try:
            await _refresh(db, dpe, account)
        except Exception as exc:
            logger.warning("Mercado Pago refresh for bar %s failed (%s)", account["bar_id"], type(exc).__name__)
    return len(rows)


async def venue_account_refresh_worker(interval_seconds: int = 3600):
    from app.database import database

    from .card_saves import reconcile_card_saves
    from .dpe_client import get_dpe_client

    while True:
        try:
            await purge_settled_credentials(database)
            if mercadopago_purchases_enabled():
                await refresh_due_accounts(database, get_dpe_client())
                await reconcile_card_saves(database, get_dpe_client())
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.warning("Venue account refresh pass failed (%s)", type(exc).__name__)
        await asyncio.sleep(interval_seconds)
