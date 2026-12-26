import asyncio
from contextlib import asynccontextmanager
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from app.bars_and_restaurants.routes import cart
from app.bars_and_restaurants.services.cart_service import CartService


class RowLockingDatabase:
    def __init__(self):
        self.items = []
        self.row = asyncio.Lock()
        self.holders = set()

    @asynccontextmanager
    async def transaction(self):
        try:
            yield
        finally:
            task = asyncio.current_task()
            if task in self.holders:
                self.holders.discard(task)
                self.row.release()

    async def fetch_one(self, query):
        await asyncio.sleep(0)
        if query._for_update_arg is not None:
            await self.row.acquire()
            self.holders.add(asyncio.current_task())
        return {"id": 1, "menu_id": 1, "bar_id": 17}

    async def execute(self, query):
        await asyncio.sleep(0)
        if query.is_delete:
            self.items.clear()
        else:
            self.items.append(query.compile().params["unit_price"])


@pytest.mark.asyncio
async def test_overlapping_syncs_keep_only_one_cart(monkeypatch):
    database = RowLockingDatabase()
    monkeypatch.setattr(cart, "database", database)
    monkeypatch.setattr(CartService, "sync_cart", AsyncMock(side_effect=lambda _, request: request))

    def request(price):
        item = SimpleNamespace(menu_item_id=1, name="Item", quantity=1, unit_price=price)
        return SimpleNamespace(validation_issues=[], items=[item])

    user = SimpleNamespace(id=8)
    await asyncio.gather(
        cart.sync_cart(request(71.9), user), cart.sync_cart(request(91.8), user)
    )
    assert database.items in ([71.9], [91.8])
