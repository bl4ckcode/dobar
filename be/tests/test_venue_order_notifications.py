"""Venues hear of an order only once it is paid (checkout no longer announces it)."""

import inspect

import pytest

from app.bars_and_restaurants.routes import cart
from app.bars_and_restaurants.services import connection_manager
from app.payment import order_payments

ORDER = {"id": 41, "bar_id": 7, "status": "pending", "total_price": 25.5, "is_priority": True}


@pytest.fixture
def sent(monkeypatch):
    messages = {"bar": [], "order": []}

    async def notify_bar(bar_id, message):
        messages["bar"].append((bar_id, message))

    async def notify_order(order_id, message):
        messages["order"].append((order_id, message))

    async def new_order_event(order):
        return {"type": "new_order", "order_id": order["id"], "bar_id": order["bar_id"]}

    monkeypatch.setattr(connection_manager.manager, "notify_bar", notify_bar)
    monkeypatch.setattr(connection_manager.manager, "notify_order", notify_order)
    monkeypatch.setattr(order_payments, "new_order_event", new_order_event)
    return messages


@pytest.mark.asyncio
async def test_paid_order_is_announced_to_the_venue(sent):
    await order_payments.publish_payment(ORDER, "paid")
    types = [message["type"] for _, message in sent["bar"]]
    assert types == ["new_order", "payment_status_update"]
    assert all(bar_id == 7 for bar_id, _ in sent["bar"])


@pytest.mark.asyncio
@pytest.mark.parametrize("status", ["pending", "failed"])
async def test_unpaid_order_is_not_announced(sent, status):
    await order_payments.publish_payment(ORDER, status)
    assert [message["type"] for _, message in sent["bar"]] == ["payment_status_update"]


def test_checkout_does_not_announce_unpaid_orders():
    assert "notify_bar" not in inspect.getsource(cart)
