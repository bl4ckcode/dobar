import asyncio
from unittest.mock import AsyncMock

import pytest

from app.bars_and_restaurants.services import connection_manager as cm


@pytest.mark.asyncio
async def test_subscriber_resubscribes_after_a_redis_error(monkeypatch):
    """Without this, one dropped Redis connection silences other machines' events."""
    real_get_redis = cm.get_redis
    calls = 0

    async def flaky_get_redis():
        nonlocal calls
        calls += 1
        if calls == 1:
            raise ConnectionError("redis went away")
        return await real_get_redis()

    monkeypatch.setattr(cm, "get_redis", flaky_get_redis)
    manager = cm.ConnectionManager()
    manager._local_notify_bar = AsyncMock()
    pubsub = cm.RedisPubSub()
    pubsub.retry_delay = 0.01
    await pubsub.start(manager)
    try:
        redis = await real_get_redis()
        for _ in range(100):
            await redis.publish("ws:bar:17", '{"type": "new_order"}')
            await asyncio.sleep(0.01)
            if manager._local_notify_bar.await_count:
                break
        manager._local_notify_bar.assert_awaited_with(17, {"type": "new_order"})
    finally:
        await pubsub.stop()
