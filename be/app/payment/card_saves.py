"""Recovery for card saves whose outcome was never recorded locally.

Mercado Pago can accept a card while its answer is lost, or before our row is
committed. The customer could then neither see nor remove that card. So every save
is recorded before the provider is called and cleared together with the local card
row; whatever is left is reconciled here by removing the unregistered provider copy.
"""

import logging
from datetime import datetime, timedelta

from app.auth.auth_models import User

from . import venue_accounts
from .models import CardSaveAttempt, PaymentCard

logger = logging.getLogger(__name__)

# Longer than any save request can run, so an unsettled attempt is not in flight.
GRACE = timedelta(minutes=5)
CLOCK_SKEW = timedelta(minutes=1)
# Answers that prove the provider stored nothing. Timeouts and 5xx prove nothing.
REJECTIONS = ("VALIDATION_ERROR", "INVALID_CARD", "RATE_LIMITED", "NOT_FOUND", *venue_accounts.SELLER_ERRORS)

_table = CardSaveAttempt.__table__


def card_reference(bar_id: int, provider_card_id: str) -> str:
    return f"mp:{bar_id}:{provider_card_id}"


async def begin(db, user_id: int, bar_id: int, customer_id=None) -> int:
    now = datetime.utcnow()
    return await db.execute(_table.insert().values(
        user_id=user_id, bar_id=bar_id, provider_customer_id=customer_id, started_at=now, updated_at=now))


async def settle(db, attempt_id: int) -> None:
    await db.execute(_table.delete().where(_table.c.id == attempt_id))


def was_rejected(result: dict) -> bool:
    return result.get("status") == "error" and result.get("error_code") in REJECTIONS


async def _save_in_flight(db, attempt, cutoff) -> bool:
    return await db.fetch_one(_table.select().where(
        _table.c.user_id == attempt["user_id"], _table.c.bar_id == attempt["bar_id"],
        _table.c.started_at > cutoff)) is not None


async def _reconcile(db, dpe, attempt, cutoff) -> bool:
    """True when nothing unregistered from this attempt remains at the provider."""
    if await _save_in_flight(db, attempt, cutoff):
        return False
    bar_id = attempt["bar_id"]
    account = await venue_accounts.connected_account(db, bar_id)
    credential = await venue_accounts.usable_credential(db, dpe, account) if account else None
    if not credential:
        return False
    customer_id, email = attempt["provider_customer_id"], None
    if not customer_id:
        user = await db.fetch_one(User.__table__.select().where(User.id == attempt["user_id"]))
        email = user["email"] if user else None
        if not email:
            logger.warning("Card save attempt %s dropped: its customer cannot be identified", attempt["id"])
            return True
    listed = await dpe.mercadopago_list_cards(credential, customer_id=customer_id, email=email)
    code = listed.get("error_code")
    if listed.get("status") == "error":
        if code in venue_accounts.SELLER_ERRORS:
            await venue_accounts.mark_needs_reconnection(db, bar_id, code, credential)
        return code == "NOT_FOUND"
    settled = True
    for card in listed.get("cards") or []:
        created = venue_accounts._naive_utc(card.get("created_at"))
        # Only cards from this attempt: the venue may store others for this customer.
        if created is None or not (
            attempt["started_at"] - CLOCK_SKEW <= created <= attempt["started_at"] + GRACE
        ):
            continue
        if await db.fetch_one(PaymentCard.__table__.select().where(
                PaymentCard.card_token == card_reference(bar_id, card["card_id"]))):
            continue
        if await _save_in_flight(db, attempt, cutoff):
            return False
        removed = await dpe.mercadopago_delete_card(credential, listed["customer_id"], card["card_id"])
        if removed.get("status") == "error" and removed.get("error_code") != "NOT_FOUND":
            settled = False
        else:
            logger.info("Removed an unregistered saved card (attempt %s)", attempt["id"])
    return settled


async def reconcile_card_saves(db, dpe, limit: int = 50) -> int:
    cutoff = datetime.utcnow() - GRACE
    attempts = await db.fetch_all(_table.select().where(
        _table.c.started_at <= cutoff).order_by(_table.c.updated_at).limit(limit))
    settled = 0
    for attempt in attempts:
        try:
            done = await _reconcile(db, dpe, attempt, cutoff)
        except Exception as exc:
            logger.warning("Card save attempt %s not reconciled (%s)", attempt["id"], type(exc).__name__)
            done = False
        if done:
            await settle(db, attempt["id"])
            settled += 1
        else:
            await db.execute(_table.update().where(_table.c.id == attempt["id"]).values(
                updated_at=datetime.utcnow()))
    return settled
