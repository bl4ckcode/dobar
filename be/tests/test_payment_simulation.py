import pytest

from app.bars_and_restaurants.models.relational_models import Order
from app.errors import APIError
from app.payment import routes
from conftest import test_database

pytestmark = pytest.mark.asyncio


class _User:
    def __init__(self, user_id):
        self.id = user_id


@pytest.fixture
async def pending_order(test_order_in_db, monkeypatch):
    monkeypatch.setattr(routes, "database", test_database)
    await test_database.execute(Order.__table__.update().where(
        Order.id == test_order_in_db["id"]).values(payment_id="pay_sim", payment_status="pending"))
    return test_order_in_db


async def _status(order_id):
    row = await test_database.fetch_one(Order.__table__.select().where(Order.id == order_id))
    return row["payment_status"]


async def test_simulation_is_off_by_default(pending_order, test_user_in_db, monkeypatch):
    monkeypatch.delenv("PAYMENT_SIMULATION_ENABLED", raising=False)
    with pytest.raises(APIError) as error:
        await routes.simulate_payment_approval("pay_sim", _User(test_user_in_db["id"]))
    assert error.value.status_code == 404
    assert await _status(pending_order["id"]) == "pending"


async def test_simulation_refuses_another_users_payment(pending_order, test_user_in_db, monkeypatch):
    monkeypatch.setenv("PAYMENT_SIMULATION_ENABLED", "true")
    with pytest.raises(APIError) as error:
        await routes.simulate_payment_approval("pay_sim", _User(test_user_in_db["id"] + 999))
    assert error.value.status_code == 404
    assert await _status(pending_order["id"]) == "pending"


async def test_simulation_marks_own_order_paid(pending_order, test_user_in_db, monkeypatch):
    monkeypatch.setenv("PAYMENT_SIMULATION_ENABLED", "true")
    result = await routes.simulate_payment_approval("pay_sim", _User(test_user_in_db["id"]))
    assert result["payment_status"] == "paid"
    assert await _status(pending_order["id"]) == "paid"
