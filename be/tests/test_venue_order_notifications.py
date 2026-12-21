"""Venues hear of an order only once it is paid, exactly once (checkout no longer announces it)."""

import asyncio
import inspect

import pytest

from app.bars_and_restaurants.models.relational_models import Order
from app.bars_and_restaurants.routes import cart
from app.bars_and_restaurants.services import connection_manager
from app.payment import order_payments
from conftest import test_database

pytestmark = pytest.mark.asyncio


@pytest.fixture
def sent(monkeypatch):
    messages = {"bar": [], "order": []}

    async def notify_bar(bar_id, message):
        messages["bar"].append(message)

    async def notify_order(order_id, message):
        messages["order"].append(message)

    monkeypatch.setattr(connection_manager.manager, "notify_bar", notify_bar)
    monkeypatch.setattr(connection_manager.manager, "notify_order", notify_order)
    return messages


async def set_order(order_id, **values):
    await test_database.execute(Order.__table__.update().where(Order.id == order_id).values(**values))


async def announce(order_id):
    return await order_payments.announce_paid_order(order_id, db=test_database)


async def test_unpaid_order_is_never_announced(test_order_in_db, sent):
    for status in ("pending", "failed"):
        await set_order(test_order_in_db["id"], payment_status=status)
        assert await announce(test_order_in_db["id"]) is False
    assert sent["bar"] == []


async def test_paid_order_is_announced_once_with_its_current_status(test_order_in_db, sent):
    await set_order(test_order_in_db["id"], payment_status="paid", status="confirmed")
    results = await asyncio.gather(*(announce(test_order_in_db["id"]) for _ in range(3)))
    assert sorted(results) == [False, False, True]
    assert await announce(test_order_in_db["id"]) is False  # e.g. a webhook retry
    [event] = sent["bar"]
    assert (event["type"], event["order_id"], event["status"]) == ("new_order", test_order_in_db["id"], "confirmed")


async def test_failed_announcement_still_delivers_payment_status(monkeypatch, sent):
    async def broken(order, db):
        raise RuntimeError("database unavailable")

    async def paid_order(*args, **kwargs):
        return {"id": 41, "bar_id": 7, "user_id": 1, "payment_status": "paid"}

    class Db:
        fetch_one = staticmethod(paid_order)

        @staticmethod
        async def execute(*args, **kwargs):
            return 1

    monkeypatch.setattr(order_payments, "new_order_event", broken)
    assert await order_payments.announce_paid_order(41, db=Db()) is False

    real_announce = order_payments.announce_paid_order

    async def announce_stub(order_id, db=None):
        return await real_announce(order_id, db=Db())

    monkeypatch.setattr(order_payments, "announce_paid_order", announce_stub)
    await order_payments.publish_payment({"id": 41, "bar_id": 7}, "paid")
    assert [m["type"] for m in sent["bar"]] == ["payment_status_update"]
    assert [m["type"] for m in sent["order"]] == ["payment_status_update"]


def test_checkout_does_not_announce_unpaid_orders():
    assert "notify_bar" not in inspect.getsource(cart)
