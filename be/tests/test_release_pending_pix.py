from datetime import datetime, timedelta
from unittest.mock import AsyncMock

import pytest

from app.bars_and_restaurants.models.relational_models import Order
from app.errors import APIError
from app.payment import order_payments, venue_accounts
from app.payment.models import IdempotencyKey
from app.payment.order_payments import is_superseded, release_pending_pix
from conftest import test_database

pytestmark = pytest.mark.asyncio

PIX = {"status": "pending", "gateway": "mercadopago", "gateway_id": "123",
       "payment_id": "pay_pix", "pix_copia_e_cola": "code"}


@pytest.fixture
async def pix_order(test_user_in_db, test_order_in_db, monkeypatch):
    monkeypatch.setattr(venue_accounts, "connected_account", AsyncMock(return_value={"bar_id": 1}))
    monkeypatch.setattr(venue_accounts, "usable_credential", AsyncMock(return_value="sealed"))
    path = f"/payments/v2/charge/{test_order_in_db['id']}"
    await test_database.execute(IdempotencyKey.__table__.insert().values(
        key="pix-key", user_id=test_user_in_db["id"], request_path=path, response_status=200,
        response_body={"fingerprint": "f", "result": PIX},
        created_at=datetime.utcnow(), expires_at=datetime.utcnow() + timedelta(days=1)))
    order = await test_database.fetch_one(Order.__table__.select().where(Order.id == test_order_in_db["id"]))
    return order, test_user_in_db["id"], path


def engine(charge_status):
    dpe = AsyncMock()
    dpe.mercadopago_cancel_payment.return_value = {"charge_status": charge_status}
    return dpe


async def test_switching_method_cancels_the_unpaid_pix(pix_order):
    order, user_id, path = pix_order
    dpe = engine("cancelled")
    await release_pending_pix(test_database, dpe, order, user_id, path, "card-key", "card")
    dpe.mercadopago_cancel_payment.assert_awaited_once_with("123", "sealed")
    attempt = await test_database.fetch_one(
        IdempotencyKey.__table__.select().where(IdempotencyKey.key == "pix-key"))
    assert order_payments.attempt_failed(attempt["response_body"]["result"])
    assert await is_superseded(test_database, order["id"], "pay_pix")


async def test_a_paid_pix_blocks_the_other_method(pix_order):
    order, user_id, path = pix_order
    with pytest.raises(APIError) as error:
        await release_pending_pix(test_database, engine("approved"), order, user_id, path, "card-key", "card")
    assert error.value.status_code == 409
    assert not await is_superseded(test_database, order["id"], "pay_pix")


async def test_reusing_the_pix_key_leaves_the_pix_alive(pix_order):
    order, user_id, path = pix_order
    dpe = engine("cancelled")
    await release_pending_pix(test_database, dpe, order, user_id, path, "pix-key", "card")
    dpe.mercadopago_cancel_payment.assert_not_awaited()


async def test_the_pix_is_protected_before_the_engine_is_asked(pix_order):
    order, user_id, path = pix_order
    seen = []

    async def cancel(*_):
        # A notification landing now must already be ignored.
        seen.append(await is_superseded(test_database, order["id"], "pay_pix"))
        return {"charge_status": "cancelled"}

    dpe = AsyncMock()
    dpe.mercadopago_cancel_payment.side_effect = cancel
    await release_pending_pix(test_database, dpe, order, user_id, path, "card-key", "card")
    assert seen == [True]


@pytest.mark.parametrize("outcome,protected", [({"charge_status": "approved"}, False), ({"status": "error"}, True)])
async def test_only_an_unknown_outcome_stays_marked(pix_order, outcome, protected):
    order, user_id, path = pix_order
    dpe = AsyncMock()
    dpe.mercadopago_cancel_payment.return_value = outcome
    with pytest.raises(APIError):
        await release_pending_pix(test_database, dpe, order, user_id, path, "card-key", "card")
    assert await is_superseded(test_database, order["id"], "pay_pix") is protected


async def test_replaying_a_declined_card_keeps_the_pix(pix_order):
    order, user_id, path = pix_order
    await test_database.execute(IdempotencyKey.__table__.insert().values(
        key="card-key", user_id=user_id, request_path=path, response_status=402,
        response_body={"fingerprint": "card", "result": {"status": "failed", "http_status": 402}},
        created_at=datetime.utcnow(), expires_at=datetime.utcnow() + timedelta(days=1)))
    dpe = engine("cancelled")
    await release_pending_pix(test_database, dpe, order, user_id, path, "card-key", "card")
    dpe.mercadopago_cancel_payment.assert_not_awaited()
