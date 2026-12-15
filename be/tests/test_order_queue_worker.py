"""Order event delivery: the Redis stream consumer that feeds customer
WebSocket/push notifications (app/order_queue.py, app/order_worker.py)."""
import asyncio
import json
from datetime import datetime, timedelta

import fakeredis.aioredis
import pytest

import app.order_queue as order_queue
import app.order_worker as order_worker
from app.order_queue import OrderQueue, OrderQueueConsumer, _is_stale


@pytest.fixture
def redis(monkeypatch):
    client = fakeredis.aioredis.FakeRedis(decode_responses=True)
    xreadgroup = client.xreadgroup

    async def polling_xreadgroup(*args, block=None, **kwargs):
        # fakeredis 2.23 returns nothing from XREADGROUP when BLOCK is set.
        result = await xreadgroup(*args, **kwargs)
        if not result:
            await asyncio.sleep(0.01)
        return result

    client.xreadgroup = polling_xreadgroup

    async def get_redis():
        return client

    monkeypatch.setattr(order_queue, "get_redis", get_redis)
    return client


async def run_until(consumer, condition, timeout=3.0):
    task = asyncio.create_task(consumer.start())
    try:
        deadline = asyncio.get_running_loop().time() + timeout
        while not condition():
            if asyncio.get_running_loop().time() > deadline:
                break
            await asyncio.sleep(0.02)
    finally:
        consumer._running = False
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task


async def ready_group(redis, consumer):
    # fakeredis resolves a "$" group id at read time (Redis resolves it at
    # creation), so start these groups at "0"; the start position itself is
    # covered by test_new_group_does_not_replay_backlog.
    await redis.xgroup_create(OrderQueue.STREAM_NAME, OrderQueue.GROUP_NAME, id="0", mkstream=True)


def event(event_type, order_id, published_at):
    return {
        "type": event_type,
        "order_id": str(order_id),
        "data": json.dumps({"bar_id": 7, "new_status": "preparing"}),
        "timestamp": published_at.isoformat(),
    }


def test_is_stale():
    now = datetime(2026, 12, 14, 12, 0, 0)
    assert not _is_stale({"timestamp": (now - timedelta(minutes=1)).isoformat()}, now)
    assert _is_stale({"timestamp": (now - timedelta(hours=1)).isoformat()}, now)
    assert not _is_stale({}, now)
    assert not _is_stale({"timestamp": "not-a-date"}, now)


async def test_new_group_does_not_replay_backlog(redis):
    """Events published while no worker ran must not become fresh pushes."""
    await redis.xadd(OrderQueue.STREAM_NAME, event("order.status_changed", 1, datetime.utcnow()))

    handled = []
    consumer = OrderQueueConsumer("test-consumer")

    async def handler(order_id, data):
        handled.append(order_id)

    consumer.on("order.status_changed", handler)

    started = asyncio.create_task(consumer.start())
    await asyncio.sleep(0.2)  # group created at "$" by now
    await OrderQueue.publish_status_change(order_id=2, bar_id=7, old_status="pending", new_status="preparing")
    deadline = asyncio.get_running_loop().time() + 3
    while not handled and asyncio.get_running_loop().time() < deadline:
        await asyncio.sleep(0.02)
    consumer._running = False
    started.cancel()
    with pytest.raises(asyncio.CancelledError):
        await started

    assert handled == [2]


async def test_stale_event_is_acked_without_handling(redis):
    consumer = OrderQueueConsumer("test-consumer")
    handled = []

    async def handler(order_id, data):
        handled.append(order_id)

    consumer.on("order.status_changed", handler)
    await ready_group(redis, consumer)
    await redis.xadd(OrderQueue.STREAM_NAME,
                     event("order.status_changed", 3, datetime.utcnow() - timedelta(hours=2)))
    await redis.xadd(OrderQueue.STREAM_NAME,
                     event("order.status_changed", 4, datetime.utcnow()))

    await run_until(consumer, lambda: handled)

    assert handled == [4]
    pending = await redis.xpending(OrderQueue.STREAM_NAME, OrderQueue.GROUP_NAME)
    assert pending["pending"] == 0


async def test_failing_handler_does_not_stop_the_consumer(redis):
    consumer = OrderQueueConsumer("test-consumer")
    handled = []

    async def handler(order_id, data):
        if order_id == 5:
            raise RuntimeError("push provider down")
        handled.append(order_id)

    consumer.on("order.status_changed", handler)
    await ready_group(redis, consumer)
    await redis.xadd(OrderQueue.STREAM_NAME, event("order.status_changed", 5, datetime.utcnow()))
    await redis.xadd(OrderQueue.STREAM_NAME, event("order.status_changed", 6, datetime.utcnow()))

    await run_until(consumer, lambda: handled)

    assert handled == [6]


async def test_status_change_notifies_customer_channel(monkeypatch):
    sent = []

    async def notify(order_id, bar_id, status):
        sent.append((order_id, bar_id, status))

    async def no_token(order_id):
        return None, None

    monkeypatch.setattr(order_worker, "notify_order_status_change", notify)
    monkeypatch.setattr(order_worker, "_get_order_user_token", no_token)

    await order_worker.handle_status_change(9, {"bar_id": 7, "new_status": "ready"})

    assert sent == [(9, 7, "ready")]


async def test_run_order_worker_restarts_after_failure(monkeypatch):
    calls = []

    async def flaky(name):
        calls.append(name)
        if len(calls) == 1:
            raise ConnectionError("redis unavailable")
        await asyncio.sleep(3600)

    monkeypatch.setattr(order_worker, "start_order_worker", flaky)
    task = asyncio.create_task(order_worker.run_order_worker("m1", retry_delay=0.01))
    deadline = asyncio.get_running_loop().time() + 2
    while len(calls) < 2 and asyncio.get_running_loop().time() < deadline:
        await asyncio.sleep(0.01)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task

    assert calls == ["m1", "m1"]
