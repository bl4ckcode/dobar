import hashlib
import json
from datetime import datetime, timezone
from decimal import Decimal
from unittest.mock import AsyncMock

import httpx
import pytest

from app.auth.rbac_models import UserProfile
from app.bars_and_restaurants.models.relational_models import UserDocument, Order, Menu, MenuItem, Bar
from app.bars_and_restaurants.models.cart_models import Cart, CartItem
from app.bars_and_restaurants.schemas.cart import CheckoutRequest
from app.payment import routes
from app.payment.models import PaymentCard, IdempotencyKey
from app.payment.order_payments import charge_order, customer_for_payment
from app.errors import APIError
from conftest import test_database

pytestmark = pytest.mark.asyncio


@pytest.fixture
async def payer(test_user_in_db):
    user_id = test_user_in_db["id"]
    await test_database.execute(UserProfile.__table__.insert().values(user_id=user_id, display_name="Cliente Teste"))
    await test_database.execute(UserDocument.__table__.insert().values(user_id=user_id, type="cpf", number="529.982.247-25"))
    return user_id


@pytest.fixture
def dpe(monkeypatch):
    provider = AsyncMock()
    provider.charge.return_value = {"status": "pending", "payment_id": "pay_opaque", "gateway": "stone",
        "gateway_id": "ch_provider", "amount": 25.0, "currency": "BRL", "created_at": "2026-11-02T12:00:00",
        "pix_copia_e_cola": "sandbox_payload"}
    monkeypatch.setattr(routes, "database", test_database)
    monkeypatch.setattr(routes, "get_dpe_client", lambda: provider)
    return provider


async def test_missing_customer_stops_before_provider(test_user_in_db, test_order_in_db, dpe):
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, test_user_in_db["id"], test_order_in_db["id"], {"type": "pix"})
    assert error.value.status_code == 422
    assert "document" in error.value.details
    dpe.charge.assert_not_called()


async def test_customer_uses_real_profile_and_normalized_cpf(payer):
    result = await customer_for_payment(test_database, payer)
    assert result["name"] == "Cliente Teste"
    assert result["document"] == "52998224725"
    assert result["email"] == "test@example.com"


async def test_charge_replay_one_provider_call(payer, test_order_in_db, dpe):
    args = (test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    first = await charge_order(*args, key="one-attempt")
    assert await charge_order(*args, key="one-attempt") == first
    assert dpe.charge.await_count == 1
    assert dpe.charge.call_args.kwargs["amount"] == Decimal("25.00")
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    assert order["payment_id"] == "pay_opaque"


@pytest.mark.parametrize("overrides", [{"expected_amount": 0.01}, {"expected_bar_id": 999999}, {"currency": "USD"}])
async def test_charge_rejects_client_tampering(payer, test_order_in_db, dpe, overrides):
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"}, **overrides)
    assert error.value.status_code == 422
    dpe.charge.assert_not_called()


async def test_charge_rejects_another_users_order(payer, test_order_in_db, dpe):
    await test_database.execute(Order.__table__.update().where(Order.id == test_order_in_db["id"]).values(user_id=999))
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    assert error.value.status_code == 404
    dpe.charge.assert_not_called()


async def test_unknown_outcome_retries_same_provider_key(payer, test_order_in_db, dpe):
    result = dpe.charge.return_value
    dpe.charge.side_effect = [httpx.ReadTimeout("unknown"), result]
    args = (test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    with pytest.raises(APIError) as error:
        await charge_order(*args, key="same")
    assert error.value.status_code == 504
    await charge_order(*args, key="same")
    assert dpe.charge.call_args_list[0].kwargs["idempotency_key"] == dpe.charge.call_args_list[1].kwargs["idempotency_key"]


async def test_unresolved_attempt_resumes_under_a_new_client_key(payer, test_order_in_db, dpe):
    """An app that lost its key after a provider 5xx resumes the same attempt, not a 409."""
    result = dpe.charge.return_value
    dpe.charge.side_effect = [{"status": "error", "http_status": 503, "error_code": "GATEWAY_UNAVAILABLE",
                               "message": "Mercado Pago is temporarily unavailable"}, result]
    args = (test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    with pytest.raises(APIError) as error:
        await charge_order(*args, key="lost")
    assert error.value.status_code == 503
    # A different method is a different payment: still refused while the first is unresolved.
    with pytest.raises(APIError) as conflict:
        await charge_order(test_database, dpe, payer, test_order_in_db["id"],
                           {"type": "card", "token": "token_1"}, key="card")
    assert conflict.value.status_code == 409
    resumed = await charge_order(*args, key="new-key")
    assert resumed["payment_id"] == "pay_opaque"
    first, second = dpe.charge.call_args_list
    assert first.kwargs["idempotency_key"] == second.kwargs["idempotency_key"]
    attempts = await test_database.fetch_all(IdempotencyKey.__table__.select().where(
        IdempotencyKey.request_path == f"/payments/v2/charge/{test_order_in_db['id']}"))
    assert len(attempts) == 1


async def test_saved_card_resolves_owned_durable_reference(payer, test_order_in_db, dpe):
    card_id = await test_database.execute(PaymentCard.__table__.insert().values(user_id=payer, card_token="card_real",
        last_four="4242", brand="Visa", exp_month=12, exp_year=2030, is_default=0))
    await charge_order(test_database, dpe, payer, test_order_in_db["id"], {"type": "card", "payment_method_id": card_id})
    assert dpe.charge.call_args.kwargs["payment_method"]["card_id"] == "card_real"
    assert "token" not in dpe.charge.call_args.kwargs["payment_method"]


async def test_status_does_not_disclose_unowned_payment(client, auth_headers, dpe):
    response = await client.get("/payments/v2/pay_other", headers=auth_headers)
    assert response.status_code == 404
    dpe.get_payment.assert_not_called()


async def test_confirmed_failure_allows_new_attempt_after_status_refresh(client, auth_headers, payer, test_order_in_db, dpe):
    args = (test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    await charge_order(*args, key="attempt-one")
    dpe.get_payment.return_value = {"status": "found", "payment_status": "failed", "payment_id": "pay_opaque",
        "amount": 25, "currency": "BRL", "gateway": "stone", "created_at": "2026-11-03T00:00:00"}
    response = await client.get("/payments/v2/pay_opaque", headers=auth_headers)
    assert response.status_code == 200, response.text
    assert response.json()["status"] == "failed"
    await charge_order(*args, key="attempt-two")
    assert dpe.charge.await_count == 2


@pytest.fixture
async def cart_ready(payer, test_bar_in_db, monkeypatch):
    from app.bars_and_restaurants.routes import cart
    from app.bars_and_restaurants.services import discounts, pro_coupon_service
    monkeypatch.setattr(cart, "database", test_database)
    monkeypatch.setattr(cart, "require_active_checkin", AsyncMock(return_value={"table_number": "5"}))
    monkeypatch.setattr(discounts, "calculate_progressive_discount", AsyncMock(return_value={"percentage": 0}))
    monkeypatch.setattr(pro_coupon_service, "validate_and_partition_promotions", AsyncMock(return_value={
        "discount_amount": Decimal(0), "cashback_amount": Decimal(0), "accepted_promotion_ids": []}))
    monkeypatch.setattr(pro_coupon_service, "reserve_coupons_for_order", AsyncMock())
    menu_id = await test_database.execute(Menu.__table__.insert().values(bar_id=test_bar_in_db["id"], name="Menu", is_active=True))
    item_id = await test_database.execute(MenuItem.__table__.insert().values(menu_id=menu_id, name="Real price", price=20, available=True))
    cart_id = await test_database.execute(Cart.__table__.insert().values(user_id=payer, created_at=datetime.utcnow(), updated_at=datetime.utcnow()))
    await test_database.execute(CartItem.__table__.insert().values(cart_id=cart_id, menu_item_id=item_id,
        bar_id=test_bar_in_db["id"], menu_item_name="Client name", quantity=1, unit_price=0.01))
    return cart_id


async def test_checkout_rounds_discount_and_total_to_cents(client, auth_headers, payer, cart_ready, dpe, monkeypatch):
    from app.bars_and_restaurants.routes import cart
    from app.bars_and_restaurants.services import discounts
    monkeypatch.setattr(cart, "get_dpe_client", lambda: dpe)
    monkeypatch.setattr(discounts, "calculate_progressive_discount", AsyncMock(return_value={"percentage": 0.0333}))
    body = {"order_type": "dine_in", "payment_method": "pix", "defer_payment": True}
    response = await client.post("/cart/checkout", json=body, headers={**auth_headers, "X-Idempotency-Key": "round-cents"})
    assert response.status_code == 201, response.text
    data = response.json()
    assert data["discount"] == 0.67
    assert data["total"] == 19.33


async def test_deferred_checkout_resume_and_retry_preserve_one_order(client, auth_headers, payer, cart_ready, dpe, monkeypatch):
    from app.bars_and_restaurants.routes import cart
    monkeypatch.setattr(cart, "get_dpe_client", lambda: dpe)
    body = {"order_type": "dine_in", "payment_method": "pix", "defer_payment": True}
    headers = {**auth_headers, "X-Idempotency-Key": "checkout-one"}
    first = await client.post("/cart/checkout", json=body, headers=headers)
    assert first.status_code == 201, first.text
    data = first.json()
    assert data["total"] == 20.0
    assert data["items"][0]["menu_item_name"] == "Real price"
    dpe.charge.assert_not_called()
    replay = await client.post("/cart/checkout", json=body, headers=headers)
    assert replay.status_code == 201, replay.text
    assert replay.json()["order_id"] == data["order_id"]
    pending = await client.get("/cart/checkout/pending", headers=auth_headers)
    assert pending.json()["order_id"] == data["order_id"]
    assert pending.json()["bar_id"] == data["bar_id"]
    assert len(await test_database.fetch_all(Order.__table__.select())) == 1


async def test_paid_checkout_hides_older_unpaid_checkout(client, auth_headers, payer, cart_ready, dpe, monkeypatch):
    from app.bars_and_restaurants.routes import cart
    monkeypatch.setattr(cart, "get_dpe_client", lambda: dpe)
    item = dict(await test_database.fetch_one(CartItem.__table__.select()))
    body = {"order_type": "dine_in", "payment_method": "pix", "defer_payment": True}
    order_ids = []
    for key in ("abandoned", "paid"):
        if order_ids:
            await test_database.execute(CartItem.__table__.insert().values(**item))
        response = await client.post("/cart/checkout", json=body, headers={**auth_headers, "X-Idempotency-Key": key})
        assert response.status_code == 201, response.text
        order_ids.append(response.json()["order_id"])
    pending = await client.get("/cart/checkout/pending", headers=auth_headers)
    assert pending.json()["order_id"] == order_ids[1]
    await test_database.execute(Order.__table__.update().where(Order.id == order_ids[1]).values(
        payment_status="paid", status="confirmed"))
    pending = await client.get("/cart/checkout/pending", headers=auth_headers)
    assert pending.status_code == 200
    assert pending.json() is None


async def test_customer_checkin_to_pix_confirmation(
    client, auth_headers, payer, test_bar_in_db, cart_ready, dpe, monkeypatch,
):
    from app.bars_and_restaurants.routes import cart
    from app.bars_and_restaurants.services import checkin
    from app.payment.dpe_client import DPE_SERVICE_SECRET

    monkeypatch.setattr(checkin, "database", test_database)
    monkeypatch.setattr(cart, "require_active_checkin", checkin.require_active_checkin)
    bar_id = test_bar_in_db["id"]
    await test_database.execute(
        Bar.__table__.update().where(Bar.id == bar_id)
        .values(latitude=-19.9395582, longitude=-43.9356845, location_method="table_number")
    )
    checkout = {"order_type": "dine_in", "payment_method": "pix", "defer_payment": True}
    headers = {**auth_headers, "X-Idempotency-Key": "journey-checkout"}
    denied = await client.post("/cart/checkout", json=checkout, headers=headers)
    assert denied.status_code == 422, denied.text
    assert denied.json()["details"]["checkin"] == ["required"]
    dpe.charge.assert_not_called()

    confirmed = await client.post(
        "/checkins",
        json={
            "bar_id": bar_id,
            "latitude": -19.9395582,
            "longitude": -43.9356845,
            "measured_at": datetime.now(timezone.utc).isoformat(),
            "table_number": "5",
        },
        headers=auth_headers,
    )
    assert confirmed.status_code == 200, confirmed.text
    order = await client.post(
        "/cart/checkout",
        json=checkout,
        headers=headers,
    )
    assert order.status_code == 201, order.text
    order_id = order.json()["order_id"]
    dpe.charge.return_value = {**dpe.charge.return_value, "amount": 20.0}
    charge = await client.post(
        "/payments/v2/charge",
        json={
            "order_id": order_id,
            "bar_id": bar_id,
            "amount": 20.0,
            "currency": "BRL",
            "payment_method": {"type": "pix"},
        },
        headers={**auth_headers, "X-Idempotency-Key": "journey-payment"},
    )
    assert charge.status_code == 200, charge.text
    assert charge.json()["status"] == "pending"
    assert charge.json()["pix_copia_e_cola"] == "sandbox_payload"
    query = Order.__table__.select().where(Order.id == order_id)
    stored = await test_database.fetch_one(query)
    assert stored["payment_status"] == "pending"
    assert stored["location_identifier"] == "5"

    event = {
        "event": "payment.succeeded",
        "payment_id": charge.json()["payment_id"],
        "order_id": str(order_id),
        "status": "succeeded",
        "amount_cents": 2000,
        "currency": "BRL",
    }
    for _ in range(2):
        webhook = await client.post(
            "/payments/webhook", json=event, headers={"X-Service-Auth": DPE_SERVICE_SECRET},
        )
        assert webhook.status_code == 200, webhook.text
    assert (await test_database.fetch_one(query))["payment_status"] == "paid"
    assert dpe.charge.await_count == 1


async def test_missing_document_keeps_cart_and_creates_no_order(client, auth_headers, payer, cart_ready, dpe):
    await test_database.execute(UserDocument.__table__.delete().where(UserDocument.user_id == payer))
    response = await client.post("/cart/checkout", json={"order_type": "dine_in", "payment_method": "pix", "defer_payment": True},
        headers={**auth_headers, "X-Idempotency-Key": "missing-profile"})
    assert response.status_code == 422
    assert await test_database.fetch_all(CartItem.__table__.select())
    assert not await test_database.fetch_all(Order.__table__.select())
    assert not await test_database.fetch_all(IdempotencyKey.__table__.select())
    dpe.charge.assert_not_called()


async def test_checkout_preserves_location_selected_after_checkin(client, auth_headers, payer, cart_ready, dpe, monkeypatch):
    from app.bars_and_restaurants.routes import cart
    monkeypatch.setattr(cart, "require_active_checkin", AsyncMock(return_value={"table_number": None}))
    response = await client.post("/cart/checkout", json={"order_type": "dine_in", "payment_method": "pix",
        "defer_payment": True, "location_identifier": " 7 "},
        headers={**auth_headers, "X-Idempotency-Key": "late-table"})
    assert response.status_code == 201, response.text
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == response.json()["order_id"]))
    assert order["location_identifier"] == "7"


@pytest.mark.parametrize("incoming,expected", [("pending", "pending"), ("authorized", "pending"), ("succeeded", "paid")])
async def test_webhook_preserves_payment_states(client, test_order_in_db, dpe, incoming, expected):
    from app.payment.dpe_client import DPE_SERVICE_SECRET
    await test_database.execute(Order.__table__.update().where(Order.id == test_order_in_db["id"]).values(
        payment_id="pay_bound", payment_status="pending"))
    response = await client.post("/payments/webhook", json={"event": "payment.updated", "payment_id": "pay_bound",
        "order_id": str(test_order_in_db["id"]), "status": incoming, "amount_cents": 2500, "currency": "BRL"},
        headers={"X-Service-Auth": DPE_SERVICE_SECRET})
    assert response.status_code == 200, response.text
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    assert order["payment_status"] == expected


async def test_webhook_recovers_success_after_failed_and_preserves_paid(client, test_order_in_db, dpe):
    from app.payment.dpe_client import DPE_SERVICE_SECRET
    await test_database.execute(Order.__table__.update().where(Order.id == test_order_in_db["id"]).values(
        payment_id="pay_bound", payment_status="failed", status="preparing"))
    body = {"event": "payment.updated", "payment_id": "pay_bound", "order_id": str(test_order_in_db["id"]), "status": "succeeded"}
    headers = {"X-Service-Auth": DPE_SERVICE_SECRET}
    assert (await client.post("/payments/webhook", json=body, headers=headers)).status_code == 200
    body["status"] = "failed"
    await client.post("/payments/webhook", json=body, headers=headers)
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    assert order["payment_status"] == "paid"
    assert order["status"] == "preparing"


async def test_webhook_rejects_cross_payment_confirmation(client, test_order_in_db, dpe):
    from app.payment.dpe_client import DPE_SERVICE_SECRET
    await test_database.execute(Order.__table__.update().where(Order.id == test_order_in_db["id"]).values(
        payment_id="pay_bound", payment_status="pending"))
    response = await client.post("/payments/webhook", json={"event": "payment.succeeded", "payment_id": "pay_other",
        "order_id": str(test_order_in_db["id"]), "status": "succeeded"}, headers={"X-Service-Auth": DPE_SERVICE_SECRET})
    assert response.status_code == 409
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    assert order["payment_status"] == "pending"


async def test_immediate_payment_rewards_reconcile_once(payer, test_order_in_db, dpe):
    from app.bars_and_restaurants.models.wallet_models import ProCouponUsage, ProCouponStatus, CashbackLedger, UserWallet
    from app.payment.order_payments import settle_order_rewards
    now = datetime.utcnow()
    await test_database.execute(ProCouponUsage.__table__.insert().values(user_id=payer,
        bar_id=test_order_in_db["bar_id"], order_id=test_order_in_db["id"], period_key="2026-11",
        status=ProCouponStatus.RESERVED, cashback_amount=Decimal("2.50"), created_at=now, updated_at=now))
    dpe.charge.return_value = {**dpe.charge.return_value, "status": "succeeded"}
    await charge_order(test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    await settle_order_rewards(test_database, test_order_in_db)
    entries = await test_database.fetch_all(CashbackLedger.__table__.select())
    assert len(entries) == 1
    wallet = await test_database.fetch_one(UserWallet.__table__.select().where(UserWallet.user_id == payer))
    assert Decimal(str(wallet["pending_balance"])) == Decimal("2.50")
    reservation = await test_database.fetch_one(ProCouponUsage.__table__.select())
    assert reservation["status"] == ProCouponStatus.REDEEMED


async def test_successful_sync_charge_confirms_pending_order(payer, test_order_in_db, dpe):
    dpe.charge.return_value = {**dpe.charge.return_value, "status": "succeeded"}
    await charge_order(test_database, dpe, payer, test_order_in_db["id"], {"type": "pix"})
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    assert order["payment_status"] == "paid"
    assert order["status"] == "confirmed"


DEFERRED_PIX = {"order_type": "dine_in", "payment_method": "pix", "defer_payment": True}


@pytest.mark.parametrize("shown", [9.5, 19.5, 40.0])
async def test_checkout_refuses_a_total_the_customer_did_not_see(
    client, auth_headers, payer, cart_ready, dpe, shown,
):
    response = await client.post(
        "/cart/checkout", json={**DEFERRED_PIX, "expected_total": shown},
        headers={**auth_headers, "X-Idempotency-Key": "shown-total"},
    )
    assert response.status_code == 409, response.text
    assert response.json()["error_code"] == "CART_TOTAL_CHANGED"
    assert not await test_database.fetch_all(Order.__table__.select())
    assert await test_database.fetch_all(CartItem.__table__.select())
    retry = await client.post(
        "/cart/checkout", json={**DEFERRED_PIX, "expected_total": 20.0},
        headers={**auth_headers, "X-Idempotency-Key": "shown-total"},
    )
    assert retry.status_code == 201, retry.text


async def test_checkout_accepts_the_total_before_the_progressive_discount(
    client, auth_headers, payer, cart_ready, dpe, monkeypatch,
):
    from app.bars_and_restaurants.services import discounts
    monkeypatch.setattr(
        discounts, "calculate_progressive_discount", AsyncMock(return_value={"percentage": 0.1})
    )
    response = await client.post(
        "/cart/checkout", json={**DEFERRED_PIX, "expected_total": 20.0},
        headers={**auth_headers, "X-Idempotency-Key": "progressive"},
    )
    assert response.status_code == 201, response.text
    assert response.json()["total"] == 18.0


async def test_cart_prices_match_the_promotional_price_charged(
    client, auth_headers, payer, cart_ready, dpe, test_bar_in_db, monkeypatch,
):
    from app.bars_and_restaurants.services import cart_service
    monkeypatch.setattr(cart_service, "database", test_database)
    monkeypatch.setattr(cart_service.CacheService, "get", AsyncMock(return_value=None))
    monkeypatch.setattr(cart_service.CacheService, "set", AsyncMock())
    await test_database.execute(MenuItem.__table__.update().values(promotional_price=15))
    prices = await cart_service.CartService.get_menu_items_from_cache(test_bar_in_db["id"])
    assert [item["price"] for item in prices.values()] == [15.0]
    response = await client.post(
        "/cart/checkout", json={**DEFERRED_PIX, "expected_total": 15.0},
        headers={**auth_headers, "X-Idempotency-Key": "promotional"},
    )
    assert response.status_code == 201, response.text
    assert response.json()["total"] == 15.0


@pytest.mark.parametrize("stored_total,retry_total,expected_status", [
    (None, None, 201), (20.0, 20.0, 201), (None, 20.0, 409), (20.0, None, 409), (20.0, 21.0, 409),
])
async def test_checkout_replays_orders_across_versions(
    client, auth_headers, payer, cart_ready, dpe, stored_total, retry_total, expected_status,
):
    def body(total):
        return DEFERRED_PIX if total is None else {**DEFERRED_PIX, "expected_total": total}

    headers = {**auth_headers, "X-Idempotency-Key": "across-versions"}
    first = await client.post("/cart/checkout", json=body(stored_total), headers=headers)
    assert first.status_code == 201, first.text
    if stored_total is None:
        legacy = CheckoutRequest(**DEFERRED_PIX).model_dump(mode="json", exclude={"expected_total"})
        stored = await test_database.fetch_one(IdempotencyKey.__table__.select())
        assert stored["response_body"]["fingerprint"] == hashlib.sha256(
            json.dumps(legacy, sort_keys=True).encode()
        ).hexdigest()
    retry = await client.post("/cart/checkout", json=body(retry_total), headers=headers)
    assert retry.status_code == expected_status, retry.text
    if expected_status == 201:
        assert retry.json()["order_id"] == first.json()["order_id"]
    assert len(await test_database.fetch_all(Order.__table__.select())) == 1
