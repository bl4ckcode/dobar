import asyncio
import hashlib
import json
import re
import logging
from datetime import datetime, timedelta
from decimal import Decimal, ROUND_HALF_UP

import httpx
from sqlalchemy import func, select

from app.auth.auth_models import User
from app.auth.rbac_models import UserProfile
from app.auth.user_documents import validate_cpf
from app.bars_and_restaurants.models.relational_models import Order, UserDocument
from app.errors import APIError, ErrorCode
from .models import IdempotencyKey, PaymentCard
from . import venue_accounts


def operation_key(user_id, operation, key):
    return hashlib.sha256(f"{user_id}:{operation}:{key}".encode()).hexdigest()


def money(value):
    return Decimal(str(value)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


async def customer_for_payment(db, user_id):
    user = await db.fetch_one(User.__table__.select().where(User.id == user_id))
    profile = await db.fetch_one(UserProfile.__table__.select().where(UserProfile.user_id == user_id))
    document = await db.fetch_one(UserDocument.__table__.select().where(
        UserDocument.user_id == user_id, UserDocument.type == "cpf"
    ).order_by(UserDocument.updated_at.desc(), UserDocument.id.desc()))
    name = (profile["display_name"] or "").strip() if profile else ""
    email = (user["email"] or "").strip() if user else ""
    cpf = re.sub(r"\D", "", document["number"]) if document else ""
    missing = {}
    if not name:
        missing["name"] = ["Complete your name before payment"]
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
        missing["email"] = ["Complete your email before payment"]
    if not validate_cpf(cpf):
        missing["document"] = ["Save a valid CPF before payment"]
    if missing:
        raise APIError.validation_error("Complete your payment profile", details=missing)
    result = {"name": name, "email": email, "document": cpf}
    if user["phone_number"]:
        result["phone"] = user["phone_number"]
    return result


async def resolve_payment_method(db, user_id, method, provider=None, bar_id=None, check_seller=True):
    result = {"type": method["type"], "installments": method.get("installments", 1)}
    if result["type"] == "pix":
        return result
    if result["type"] != "card":
        raise APIError.validation_error("Unsupported payment method")
    if (provider or venue_accounts.purchase_provider()) == venue_accounts.PROVIDER:
        result, saved = await _mercadopago_card(db, user_id, method, bar_id)
        if saved and check_seller:
            require_current_seller(saved, await venue_accounts.get_account(db, saved["bar_id"]))
        return result
    saved_id = method.get("payment_method_id")
    if saved_id:
        card = await db.fetch_one(PaymentCard.__table__.select().where(
            PaymentCard.id == saved_id, PaymentCard.user_id == user_id
        ))
        if not card:
            raise APIError.not_found("Saved card")
        reference = card["card_token"] or ""
        if not reference.startswith("card_"):
            raise APIError.validation_error("Add this card again before paying", details={"payment_method_id": ["Card must be added again"]})
        result["card_id"] = reference
    else:
        token = (method.get("token") or "").strip()
        if not token.startswith("token_"):
            raise APIError.validation_error("A fresh provider card token or saved card is required")
        result["token"] = token
    return result


def require_current_seller(saved, account):
    """A saved card can only be charged by the seller whose account holds it."""
    if account and account["seller_user_id"] != saved["provider_seller_id"]:
        raise APIError.validation_error(
            "This card was saved with the venue's previous payment account",
            details={"payment_method_id": ["Enter the card details again"]})


async def _mercadopago_card(db, user_id, method, bar_id):
    """Returns (method for DPE, saved card row or None).

    Mercado Pago card: token and method id come from app-side tokenization.

    A saved card is paid with a fresh token the app builds from the card id plus
    the CVV; it only works at the venue whose account holds the card.
    """
    token, provider_method_id = method.get("token"), method.get("provider_method_id")
    saved_id = method.get("payment_method_id")
    saved = None
    if saved_id:
        saved = await db.fetch_one(PaymentCard.__table__.select().where(
            PaymentCard.id == saved_id, PaymentCard.user_id == user_id))
        if not saved:
            raise APIError.not_found("Saved card")
        if saved["provider"] != venue_accounts.PROVIDER or not saved["provider_customer_id"] \
                or (bar_id is not None and saved["bar_id"] != bar_id):
            raise APIError.validation_error(
                "This card is not saved for this venue",
                details={"payment_method_id": ["Enter the card details again"]})
        provider_method_id = provider_method_id or saved["brand"]
    if not isinstance(token, str) or not isinstance(provider_method_id, str):
        raise APIError.validation_error("A fresh Mercado Pago card token is required")
    token, provider_method_id = token.strip(), provider_method_id.strip()
    if not token or not provider_method_id:
        raise APIError.validation_error("A fresh Mercado Pago card token is required")
    result = {"type": "card", "installments": 1, "token": token, "provider_method_id": provider_method_id}
    if saved:
        result["customer_id"] = saved["provider_customer_id"]
        if saved["issuer_id"]:
            result["issuer_id"] = saved["issuer_id"]
    if method.get("issuer_id") and "issuer_id" not in result:
        result["issuer_id"] = str(method["issuer_id"])
    return result, saved


def raise_payment_error(result):
    if result.get("status") != "error":
        return
    status = result.get("http_status", 502)
    code = result.get("error_code", "SERVER_UNAVAILABLE")
    message = result.get("message", "Payment service unavailable")
    if code in venue_accounts.SELLER_ERRORS:
        raise venue_accounts.venue_payments_unavailable()
    if status in (400, 422):
        raise APIError.validation_error(message)
    if status == 409:
        raise APIError.conflict(message)
    if status == 402:
        raise APIError.payment_declined(message=message, gateway_code=code)
    if status == 504:
        raise APIError(status_code=504, error_code=ErrorCode.NETWORK_TIMEOUT, message=message)
    raise APIError(status_code=503, error_code=ErrorCode.SERVER_UNAVAILABLE, message=message)


def attempt_failed(previous):
    """True when a recorded charge ended in a definitive rejection.

    Timeouts, 5xx and a provider "already processing" answer are unresolved: the
    payment may still complete, so a different attempt must not be started.
    """
    previous = previous or {}
    return previous.get("status") in ("error", "failed", "declined") \
        and previous.get("http_status", 200) < 500 \
        and previous.get("error_code") != "IDEMPOTENCY_CONFLICT"


async def owned_order(db, user_id, order_id, lock=False):
    query = Order.__table__.select().where(Order.id == order_id, Order.user_id == user_id)
    if lock:
        query = query.with_for_update()
    order = await db.fetch_one(query)
    if not order:
        raise APIError.not_found("Order")
    return order


def _check_request(order, bar_id, amount, currency, country):
    if bar_id is not None and bar_id != order["bar_id"]:
        raise APIError.validation_error("Order venue does not match")
    if amount is not None and money(amount) != money(order["total_price"]):
        raise APIError.validation_error("Order amount has changed")
    if currency != "BRL" or country != "BR":
        raise APIError.validation_error("Brazilian orders require BRL")


def pending_pix(result):
    """True for a recorded Mercado Pago Pix that can still be paid."""
    result = result or {}
    return result.get("status") == "pending" and result.get("gateway") == venue_accounts.PROVIDER \
        and bool(result.get("pix_copia_e_cola")) and bool(result.get("gateway_id"))


async def _mark_attempt(db, attempt_id, **changes):
    """Set (or, with None, remove) fields of an attempt's latest recorded result."""
    row = await db.fetch_one(IdempotencyKey.__table__.select().where(IdempotencyKey.id == attempt_id))
    body = dict(row["response_body"] or {})
    result = {**(body.get("result") or {}), **changes}
    body["result"] = {name: value for name, value in result.items() if value is not None}
    await db.execute(IdempotencyKey.__table__.update().where(
        IdempotencyKey.id == attempt_id).values(response_body=body))


async def release_pending_pix(db, dpe, order, user_id, path, current_key, fingerprint, saved_id=None):
    """Cancel this order's unpaid Pix so the customer can pay another way.

    Only when a new charge will really follow. Mercado Pago must confirm the
    cancellation first: otherwise the Pix could still be paid on top of it.
    """
    attempts = await db.fetch_all(IdempotencyKey.__table__.select().where(
        IdempotencyKey.user_id == user_id, IdempotencyKey.request_path == path
    ))
    pending = []
    for attempt in attempts:
        body = attempt["response_body"] or {}
        result = body.get("result") or {}
        if attempt["key"] == current_key:
            # A different request under this key is refused and a recorded answer
            # is replayed: neither charges anything, so the Pix stays.
            if body.get("fingerprint") != fingerprint or (
                    result and result.get("http_status", 200) < 500
                    and result.get("error_code") not in venue_accounts.SELLER_ERRORS):
                return
        elif pending_pix(result):
            pending.append(attempt)
        elif not attempt_failed(result):
            return  # Another unresolved attempt refuses the new charge anyway.
    if not pending:
        return
    account = await venue_accounts.connected_account(db, order["bar_id"])
    if account is None:
        raise venue_accounts.venue_payments_unavailable()
    if saved_id:
        saved = await db.fetch_one(PaymentCard.__table__.select().where(
            PaymentCard.id == saved_id, PaymentCard.user_id == user_id))
        if not saved:
            raise APIError.not_found("Saved card")
        require_current_seller(saved, account)
    credential = await venue_accounts.usable_credential(db, dpe, account)
    if not credential:
        raise venue_accounts.venue_payments_unavailable()
    for attempt in pending:
        gateway_id = attempt["response_body"]["result"]["gateway_id"]
        # Recorded first: Mercado Pago's notice can arrive before the answer does.
        await _mark_attempt(db, attempt["id"], cancelling=True)
        cancelled = await dpe.mercadopago_cancel_payment(gateway_id, credential)
        charge_status = cancelled.get("charge_status")
        if charge_status not in ("cancelled", "rejected"):
            # Known to be alive: unmark it. An unknown outcome stays marked, and
            # the next try asks Mercado Pago again.
            if charge_status:
                await _mark_attempt(db, attempt["id"], cancelling=None)
            raise APIError.conflict(
                "The Pix for this order could not be cancelled. If you paid it, wait for confirmation.")
        await _mark_attempt(db, attempt["id"], status="failed", superseded=True, cancelling=None)


async def is_superseded(db, order_id, payment_id):
    """True for a Pix cancelled, or being cancelled, to pay another way."""
    attempts = await db.fetch_all(IdempotencyKey.__table__.select().where(
        IdempotencyKey.request_path == f"/payments/v2/charge/{order_id}"
    ))
    results = [(attempt["response_body"] or {}).get("result") or {} for attempt in attempts]
    return any((r.get("superseded") or r.get("cancelling")) and r.get("payment_id") == payment_id
               for r in results)


def _fingerprint(method, total):
    return hashlib.sha256(json.dumps(
        {"method": method, "amount": str(money(total))}, sort_keys=True).encode()).hexdigest()


async def charge_order(db, dpe, user_id, order_id, method, key=None, expected_bar_id=None, expected_amount=None, currency="BRL", country="BR"):
    # Saved Mercado Pago cards are venue-bound, so the order's venue is needed first.
    path = f"/payments/v2/charge/{order_id}"
    client_key = key or f"order-{order_id}"
    key = operation_key(user_id, path, client_key)
    request_hash = hashlib.sha256(json.dumps(method, sort_keys=True, default=str).encode()).hexdigest()
    order_row = await owned_order(db, user_id, order_id)
    try:
        saved_id = method.get("payment_method_id")
        # The seller is checked below, only when a charge is really about to be sent:
        # a recorded result stays readable after the venue changes accounts.
        method = await resolve_payment_method(
            db, user_id, method, bar_id=order_row["bar_id"], check_seller=False)
    except APIError as exc:
        if exc.status_code != 404 or not method.get("payment_method_id"):
            raise
        # The saved card was removed after a completed charge: replay the recorded
        # result for the identical request instead of reporting the card missing.
        _check_request(order_row, expected_bar_id, expected_amount, currency, country)
        cached = await db.fetch_one(IdempotencyKey.__table__.select().where(IdempotencyKey.key == key))
        body = (cached["response_body"] if cached else None) or {}
        previous = body.get("result") or {}
        if body.get("request_hash") != request_hash or not previous \
                or previous.get("http_status", 200) >= 500 \
                or previous.get("error_code") in venue_accounts.SELLER_ERRORS:
            raise
        raise_payment_error(previous)
        result = dict(previous)
        if order_row["payment_status"] == "paid":
            result["status"] = "succeeded"
        return result
    customer = await customer_for_payment(db, user_id)
    if method["type"] != "pix" and order_row["payment_status"] != "paid" \
            and order_row["status"] not in ("cancelled", "expired"):
        _check_request(order_row, expected_bar_id, expected_amount, currency, country)
        await release_pending_pix(
            db, dpe, order_row, user_id, path, key,
            _fingerprint(method, order_row["total_price"]), saved_id)
    async with db.transaction():
        order = await owned_order(db, user_id, order_id, lock=True)
        _check_request(order, expected_bar_id, expected_amount, currency, country)
        fingerprint = _fingerprint(method, order["total_price"])
        cached = await db.fetch_one(IdempotencyKey.__table__.select().where(IdempotencyKey.key == key))
        if cached:
            body = cached["response_body"]
            if body.get("fingerprint") != fingerprint:
                raise APIError.conflict("Payment retry differs from the original attempt")
            previous = body.get("result") or {}
            # A seller-authorization rejection happens before any charge, so it is
            # not replayed: the owner may have reconnected since.
            if previous and previous.get("http_status", 200) < 500 \
                    and previous.get("error_code") not in venue_accounts.SELLER_ERRORS:
                raise_payment_error(body["result"])
                result = dict(body["result"])
                if order["payment_status"] == "paid":
                    result["status"] = "succeeded"
                return result
        if order["payment_status"] == "paid":
            raise APIError(status_code=409, error_code=ErrorCode.ORDER_ALREADY_PAID)
        if order["status"] in ("cancelled", "expired"):
            raise APIError.conflict("Order is no longer payable")
        attempts = await db.fetch_all(IdempotencyKey.__table__.select().where(
            IdempotencyKey.user_id == user_id, IdempotencyKey.request_path == path,
            IdempotencyKey.key != key
        ))
        for attempt in attempts:
            attempt_body = attempt["response_body"] or {}
            previous = attempt_body.get("result", {})
            if attempt_failed(previous):
                continue
            # An attempt with no recorded result is still in flight: never charge
            # alongside it.
            if cached or not previous or attempt_body.get("fingerprint") != fingerprint:
                raise APIError.conflict("Resume the existing payment attempt before starting another")
            # The same payment under a new client key (e.g. the app lost the key after
            # a provider 5xx): resume the unresolved attempt with its own key, so the
            # provider's idempotency still prevents a second charge.
            key, cached = attempt["key"], attempt
            client_key = attempt_body.get("client_key") or client_key
            if previous and previous.get("http_status", 200) < 500 \
                    and previous.get("error_code") not in venue_accounts.SELLER_ERRORS:
                raise_payment_error(previous)
                result = dict(previous)
                if order["payment_status"] == "paid":
                    result["status"] = "succeeded"
                return result
            break
        account = None
        if venue_accounts.mercadopago_purchases_enabled():
            # Checked before the attempt is recorded, so an unconnected venue
            # leaves no attempt behind to block a later one.
            account = await venue_accounts.connected_account(db, order["bar_id"])
            if account is None:
                raise venue_accounts.venue_payments_unavailable()
            if saved_id:
                saved = await db.fetch_one(PaymentCard.__table__.select().where(
                    PaymentCard.id == saved_id, PaymentCard.user_id == user_id))
                if not saved:
                    raise APIError.not_found("Saved card")
                require_current_seller(saved, account)
        if not cached:
            await db.execute(IdempotencyKey.__table__.insert().values(
                key=key, user_id=user_id, request_path=path, response_status=202,
                response_body={"fingerprint": fingerprint, "client_key": client_key, "request_hash": request_hash},
                created_at=datetime.utcnow(), expires_at=datetime.utcnow() + timedelta(days=1)
            ))
    try:
        seller_credential = None
        if account is not None:
            seller_credential = await venue_accounts.usable_credential(db, dpe, account)
        if account is not None and not seller_credential:
            # Authorization lapsed while refreshing: recorded as a provider-side
            # rejection so it does not block a later attempt.
            result = {"status": "error", "http_status": 409, "error_code": "SELLER_UNAUTHORIZED",
                      "message": "Venue payment account needs reconnection"}
        else:
            result = await dpe.charge(
                order_id=order_id, user_id=user_id, bar_id=order["bar_id"],
                amount=money(order["total_price"]), currency="BRL", country="BR",
                payment_method=method, customer_info=customer, idempotency_key=key,
                metadata={"order_id": str(order_id), "bar_id": str(order["bar_id"])},
                **({"seller_credential": seller_credential} if seller_credential else {}),
            )
            if account is not None and result.get("error_code") in venue_accounts.SELLER_ERRORS:
                await venue_accounts.mark_needs_reconnection(
                    db, order["bar_id"], result["error_code"], seller_credential)
    except httpx.TimeoutException:
        raise APIError(status_code=504, error_code=ErrorCode.NETWORK_TIMEOUT,
                       message="Payment outcome is unknown; retry this payment attempt")
    except httpx.HTTPError:
        raise APIError(status_code=503, error_code=ErrorCode.SERVER_UNAVAILABLE,
                       message="Payment service unavailable; retry this payment attempt")
    async with db.transaction():
        current = await owned_order(db, user_id, order_id, lock=True)
        await db.execute(IdempotencyKey.__table__.update().where(IdempotencyKey.key == key).values(
            response_status=result.get("http_status", 200),
            response_body={"fingerprint": fingerprint, "client_key": client_key, "request_hash": request_hash, "result": result}
        ))
        if current["payment_status"] != "paid":
            payment_status = "paid" if result.get("status") == "succeeded" else (
                "failed" if result.get("status") in ("failed", "declined") or result.get("http_status") == 402 else "pending")
            values = {"payment_status": payment_status, "updated_at": datetime.utcnow()}
            if result.get("payment_id"):
                values["payment_id"] = result["payment_id"]
            await db.execute(Order.__table__.update().where(Order.id == order_id).values(**values))
    raise_payment_error(result)
    if result.get("status") == "succeeded":
        await settle_order_rewards(db, order)
        await publish_payment(order, "paid")
        await confirm_paid_order(db, order_id, "card charge")
    return result


async def confirm_paid_order(db, order_id, source):
    """Move a paid order that is still ``pending`` to ``confirmed``.

    Safe to call more than once (sync charge result, ``order.paid`` and
    ``charge.paid`` webhooks all race for the same order): only the first call
    that finds ``paid`` + ``pending`` changes anything. Returns True when it
    moved the order.
    """
    from app.bars_and_restaurants.models.cart_models import OrderStatusHistory
    async with db.transaction():
        current = await db.fetch_one(
            Order.__table__.select().where(Order.id == order_id).with_for_update()
        )
        if not current or current["payment_status"] != "paid" or current["status"] != "pending":
            return False
        now = datetime.utcnow()
        await db.execute(Order.__table__.update().where(Order.id == order_id).values(
            status="confirmed", updated_at=now
        ))
        await db.execute(OrderStatusHistory.__table__.insert().values(
            order_id=order_id, status="confirmed", updated_by_user_id=current["user_id"],
            notes=f"System confirmed paid order ({source})",
            # Explicit: `databases` does not apply SQLAlchemy Python-side defaults.
            timestamp=now,
        ))
    try:
        from app.order_queue import OrderQueue
        await OrderQueue.publish_status_change(
            order_id=order_id, bar_id=current["bar_id"],
            old_status="pending", new_status="confirmed",
        )
    except Exception as exc:
        logging.getLogger(__name__).warning(
            "Order %s confirmed but status event failed (%s)", order_id, type(exc).__name__
        )
    return True


async def settle_order_rewards(db, order):
    from app.bars_and_restaurants.models.wallet_models import (
        ProCouponUsage, ProCouponStatus, CashbackLedger, CashbackType,
        CashbackStatus, FundingSource, UserWallet,
    )
    async with db.transaction():
        current_order = await owned_order(db, order["user_id"], order["id"], lock=True)
        if current_order["payment_status"] != "paid":
            return
        reservations = await db.fetch_all(ProCouponUsage.__table__.select().where(
            ProCouponUsage.order_id == order["id"], ProCouponUsage.status == ProCouponStatus.RESERVED
        ))
        if not reservations:
            return
        amount = sum((Decimal(str(row["cashback_amount"] or 0)) for row in reservations), Decimal(0))
        ledger_id = None
        if amount > 0:
            await db.fetch_one(User.__table__.select().where(User.id == order["user_id"]).with_for_update())
            existing = await db.fetch_one(CashbackLedger.__table__.select().where(
                CashbackLedger.order_id == order["id"], CashbackLedger.type == CashbackType.EARN
            ))
            if existing:
                ledger_id = existing["id"]
            else:
                now = datetime.utcnow()
                ledger_id = await db.execute(CashbackLedger.__table__.insert().values(
                    user_id=order["user_id"], order_id=order["id"], bar_id=order["bar_id"],
                    amount=amount, type=CashbackType.EARN, funded_by=FundingSource.BAR,
                    status=CashbackStatus.PENDING, created_at=now, expires_at=now + timedelta(days=90),
                ))
                wallet = await db.fetch_one(UserWallet.__table__.select().where(UserWallet.user_id == order["user_id"]))
                if wallet:
                    await db.execute(UserWallet.__table__.update().where(UserWallet.user_id == order["user_id"]).values(
                        pending_balance=UserWallet.pending_balance + amount, last_updated=now
                    ))
                else:
                    await db.execute(UserWallet.__table__.insert().values(user_id=order["user_id"],
                        available_balance=0, pending_balance=amount, last_updated=now))
        await db.execute(ProCouponUsage.__table__.update().where(
            ProCouponUsage.id.in_([row["id"] for row in reservations])
        ).values(status=ProCouponStatus.REDEEMED, cashback_ledger_id=ledger_id, updated_at=datetime.utcnow()))


async def update_attempt_status(db, order_id, payment_id, provider_status):
    attempts = await db.fetch_all(IdempotencyKey.__table__.select().where(
        IdempotencyKey.request_path == f"/payments/v2/charge/{order_id}"
    ))
    for attempt in attempts:
        body = dict(attempt["response_body"] or {})
        result = dict(body.get("result") or {})
        if result.get("payment_id") != payment_id or result.get("status") == "succeeded":
            continue
        result["status"] = provider_status
        body["result"] = result
        await db.execute(IdempotencyKey.__table__.update().where(IdempotencyKey.id == attempt["id"]).values(response_body=body))


async def publish_payment(order, status):
    from app.bars_and_restaurants.services.connection_manager import manager
    if status == "paid":
        # Checkout no longer announces orders: the venue first hears of one here.
        await announce_paid_order(order["id"])
    event = {"type": "payment_status_update", "order_id": order["id"], "bar_id": order["bar_id"], "payment_status": status}
    try:
        await manager.notify_bar(order["bar_id"], event)
        await manager.notify_order(order["id"], event)
    except Exception:
        logging.getLogger(__name__).warning("Payment notification failed for order %s", order["id"])


def _announcement_key(order_id):
    return f"venue-new-order-{order_id}"


async def announce_paid_order(order_id, db=None):
    """Tell the venue about a paid order, once.

    Safe to call from every paid path (sync charge, webhooks and their retries,
    status refresh): an insert into the unique idempotency key claims the
    announcement atomically, so concurrent callers send it only once. Never
    raises: a failed announcement must not stop payment-status delivery.
    """
    from app.bars_and_restaurants.services.connection_manager import manager
    if db is None:
        from app.database import database as db
    log = logging.getLogger(__name__)
    try:
        order = await db.fetch_one(Order.__table__.select().where(Order.id == order_id))
        if not order or order["payment_status"] != "paid":
            return False
        try:
            await db.execute(IdempotencyKey.__table__.insert().values(
                key=_announcement_key(order_id), user_id=order["user_id"],
                request_path=f"/internal/venue-new-order/{order_id}", response_status=200,
                response_body={"bar_id": order["bar_id"]}, created_at=datetime.utcnow(),
                # Kept: it is the durable record that this order was announced.
                expires_at=datetime(9999, 12, 31),
            ))
        except Exception:
            return False  # Already claimed by another caller.
        event = await new_order_event(order, db)
    except Exception:
        log.warning("New order announcement failed for order %s", order_id)
        return False
    try:
        await manager.notify_bar(event["bar_id"], event)
    except Exception:
        log.warning("New order announcement could not be delivered for order %s", order_id)
    return True


async def new_order_event(order, db):
    """The venue's "new order" notice, from the order as it is stored now."""
    from app.bars_and_restaurants.models.cart_models import OrderItem
    row = dict(order)
    items_count = await db.fetch_val(
        select(func.coalesce(func.sum(OrderItem.quantity), 0)).where(OrderItem.order_id == row["id"])
    )
    return {
        "type": "new_order",
        "order_id": row["id"],
        "bar_id": row["bar_id"],
        "status": row.get("status") or "pending",
        "total_price": float(row.get("total_price") or 0),
        "items_count": int(items_count or 0),
        "timestamp": datetime.utcnow().isoformat(),
        "is_priority": bool(row.get("is_priority")),
        "message": "🔔 New order received! Awaiting your confirmation",
    }


async def refundable_order(db, user_id, payment_id):
    """The order paid by ``payment_id``, if ``user_id`` may refund it.

    A payment may be refunded by:
    * the consumer who paid it (the order is theirs), or
    * the venue it was paid to: an active member of the order's bar holding
      ``order:refund`` there (role defaults + custom permissions).

    Anyone else gets the same 404 as a payment that does not exist, so payment
    ids cannot be probed - except members of the venue without the refund
    permission, who can already see the order and get a 403 instead.
    Payments that do not belong to an order cannot be refunded here.
    """
    from app.auth.rbac_middleware import get_active_bar_permissions
    from app.auth.rbac_models import Permission

    order = await db.fetch_one(Order.__table__.select().where(Order.payment_id == payment_id))
    if order is None:
        raise APIError.not_found("Payment")
    if order["user_id"] is not None and order["user_id"] == user_id:
        return order
    permissions = await get_active_bar_permissions(user_id, order["bar_id"])
    if Permission.ORDER_REFUND.value in permissions:
        return order
    if permissions:
        raise APIError.forbidden(f"Missing permission: {Permission.ORDER_REFUND.value}")
    raise APIError.not_found("Payment")


REFUND_OPERATION = "/payments/v2/refund"
# Refund states that reduce venue revenue. Pending counts: the money may
# already have moved even though the outcome was never recorded.
REFUND_COUNTED_STATUSES = ("pending", "succeeded")
REFUND_RECONCILE_AFTER = timedelta(minutes=10)
_HALF_CENT = Decimal("0.005")


def _refunds_table():
    from app.bars_and_restaurants.models.financial_models import OrderRefund
    return OrderRefund.__table__


async def begin_order_refund(db, order, idempotency_key, amount=None, reason=None, requested_by_user_id=None):
    """Record a refund as ``pending`` *before* DPE is asked to move money.

    If this fails, the caller must not call DPE - so no refund can happen
    without a row. ``amount`` defaults to what is left to refund on the order
    (a full refund). Returns ``(row, created)``; ``created`` is False when the
    idempotency key was already used (a retry), in which case the existing row
    is returned unchanged. A key already used for another order is a conflict.
    """
    refunds = _refunds_table()
    if amount is None:
        already = await db.fetch_val(
            select(func.coalesce(func.sum(refunds.c.amount), 0.0)).where(
                refunds.c.order_id == order["id"],
                refunds.c.status.in_(REFUND_COUNTED_STATUSES),
            )
        )
        amount = max(money(order["total_price"] or 0) - money(already or 0), Decimal(0))
    now = datetime.utcnow()
    inserted = await db.fetch_one(
        """
        INSERT INTO order_refunds (
            order_id, bar_id, payment_id, idempotency_key, status, amount,
            currency, reason, requested_by_user_id, created_at, updated_at
        ) VALUES (
            :order_id, :bar_id, :payment_id, :idempotency_key, 'pending', :amount,
            'BRL', :reason, :requested_by_user_id, :now, :now
        )
        ON CONFLICT (idempotency_key) DO NOTHING
        RETURNING id
        """,
        {
            "order_id": order["id"],
            "bar_id": order["bar_id"],
            "payment_id": order["payment_id"],
            "idempotency_key": idempotency_key,
            "amount": float(money(amount)),
            "reason": reason[:500] if reason else None,
            "requested_by_user_id": requested_by_user_id,
            "now": now,
        },
    )
    row = await db.fetch_one(refunds.select().where(refunds.c.idempotency_key == idempotency_key))
    if row is None or row["order_id"] != order["id"]:
        raise APIError.conflict("This idempotency key was already used for another refund")
    return row, inserted is not None


async def complete_order_refund(db, idempotency_key, refund):
    """DPE confirmed the refund: store the confirmed amount and refund id.
    Applies from any state - money that moved is always counted."""
    refunds = _refunds_table()
    await db.execute(refunds.update().where(refunds.c.idempotency_key == idempotency_key).values(
        status="succeeded",
        amount=float(money(refund["amount"])),
        gateway_refund_id=refund.get("refund_id"),
        updated_at=datetime.utcnow(),
    ))


async def fail_order_refund(db, idempotency_key):
    """DPE definitively rejected the refund. Only a pending row can fail; a
    confirmed refund is never un-counted."""
    refunds = _refunds_table()
    await db.execute(refunds.update().where(
        refunds.c.idempotency_key == idempotency_key, refunds.c.status == "pending"
    ).values(status="failed", updated_at=datetime.utcnow()))


async def reconcile_pending_refunds(db, dpe, older_than=REFUND_RECONCILE_AFTER, now=None):
    """Settle refunds left ``pending`` (DPE timeout/5xx, or the outcome could
    not be recorded) using the refunded total DPE reports for the payment.

    Read-only towards DPE: it never issues a refund. For each payment, the
    amount DPE refunded beyond our confirmed refunds is attributed to its
    pending refunds oldest first; those it covers become ``succeeded``, the
    rest ``failed``. Payments with a pending refund newer than ``older_than``
    are skipped (possibly still in flight), as are payments DPE cannot report
    on - those stay pending, i.e. still subtracted from revenue.

    Returns ``{"succeeded": n, "failed": n}``.
    """
    refunds = _refunds_table()
    cutoff = (now or datetime.utcnow()) - older_than
    pending = await db.fetch_all(select(
        refunds.c.payment_id, func.max(refunds.c.created_at).label("newest")
    ).where(refunds.c.status == "pending").group_by(refunds.c.payment_id))
    settled = {"succeeded": 0, "failed": 0}
    for payment in pending:
        if payment["newest"] is None or payment["newest"] > cutoff:
            continue
        try:
            info = await dpe.get_payment(payment["payment_id"])
        except Exception:
            logging.getLogger(__name__).warning("Refund reconciliation: payment %s unavailable", payment["payment_id"])
            continue
        if info.get("status") != "found":
            continue
        async with db.transaction():
            rows = await db.fetch_all(refunds.select().where(
                refunds.c.payment_id == payment["payment_id"]
            ).order_by(refunds.c.created_at, refunds.c.id))
            confirmed = sum((money(r["amount"]) for r in rows if r["status"] == "succeeded"), Decimal(0))
            unaccounted = money(info.get("refunded_amount") or 0) - confirmed
            for row in rows:
                if row["status"] != "pending":
                    continue
                if unaccounted + _HALF_CENT >= money(row["amount"]):
                    unaccounted -= money(row["amount"])
                    new_status = "succeeded"
                else:
                    new_status = "failed"
                await db.execute(refunds.update().where(
                    refunds.c.id == row["id"], refunds.c.status == "pending"
                ).values(status=new_status, updated_at=datetime.utcnow()))
                settled[new_status] += 1
            if unaccounted > _HALF_CENT:
                logging.getLogger(__name__).warning(
                    "Refund reconciliation: payment %s has %s refunded outside this service",
                    payment["payment_id"], unaccounted,
                )
    return settled


async def refund_reconciliation_worker(interval_seconds=60):
    from app.database import database
    from .dpe_client import get_dpe_client
    while True:
        try:
            await reconcile_pending_refunds(database, get_dpe_client())
        except Exception:
            logging.getLogger(__name__).warning("Refund reconciliation worker unavailable")
        await asyncio.sleep(interval_seconds)
