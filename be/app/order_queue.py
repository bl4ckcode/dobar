import json
import asyncio
import logging
from typing import Optional, Callable, Dict, Any
from datetime import datetime, timedelta
from app.redis_client import get_redis

logger = logging.getLogger(__name__)

# Events older than this are acknowledged without being handled: a customer
# should never receive a push for a status change that happened long ago
# (e.g. after a worker outage or when the consumer group is first created).
STALE_EVENT_AGE = timedelta(minutes=10)


def _is_stale(fields: dict, now: Optional[datetime] = None) -> bool:
    raw = fields.get("timestamp")
    if not raw:
        return False
    try:
        published = datetime.fromisoformat(raw)
    except ValueError:
        return False
    return (now or datetime.utcnow()) - published > STALE_EVENT_AGE

class OrderQueue:
    STREAM_NAME = "orders:events"
    GROUP_NAME = "order-processors"
    MAX_LEN = 10000
    
    @staticmethod
    async def publish(event_type: str, order_id: int, data: dict) -> str:
        client = await get_redis()
        try:
            message = {
                "type": event_type,
                "order_id": str(order_id),
                "data": json.dumps(data, default=str),
                "timestamp": datetime.utcnow().isoformat(),
            }
            msg_id = await client.xadd(
                OrderQueue.STREAM_NAME,
                message,
                maxlen=OrderQueue.MAX_LEN,
                approximate=True
            )
            return msg_id
        except Exception as e:
            print(f"Queue publish error: {e}")
            return None
    
    @staticmethod
    async def publish_new_order(order_id: int, bar_id: int, user_id: int, total: float, is_priority: bool = False):
        return await OrderQueue.publish("order.created", order_id, {
            "bar_id": bar_id,
            "user_id": user_id,
            "total_price": total,
            "is_priority": is_priority,
        })
    
    @staticmethod
    async def publish_status_change(order_id: int, bar_id: int, old_status: str, new_status: str):
        return await OrderQueue.publish("order.status_changed", order_id, {
            "bar_id": bar_id,
            "old_status": old_status,
            "new_status": new_status,
        })
    
    @staticmethod
    async def publish_cancellation(order_id: int, bar_id: int, user_id: int, reason: str = None):
        return await OrderQueue.publish("order.cancelled", order_id, {
            "bar_id": bar_id,
            "user_id": user_id,
            "reason": reason,
        })


class OrderQueueConsumer:
    def __init__(self, consumer_name: str = "worker-1"):
        self.consumer_name = consumer_name
        self._running = False
        self._handlers: Dict[str, Callable] = {}
    
    def on(self, event_type: str, handler: Callable):
        self._handlers[event_type] = handler
    
    async def _ensure_group(self, client):
        # "$": a new group starts at the end of the stream, so events published
        # while no worker was running are not replayed as fresh notifications.
        try:
            await client.xgroup_create(
                OrderQueue.STREAM_NAME,
                OrderQueue.GROUP_NAME,
                id="$",
                mkstream=True
            )
        except Exception:
            pass  # BUSYGROUP: the group already exists
    
    async def start(self):
        self._running = True
        client = await get_redis()
        await self._ensure_group(client)
        
        while self._running:
            try:
                messages = await client.xreadgroup(
                    OrderQueue.GROUP_NAME,
                    self.consumer_name,
                    {OrderQueue.STREAM_NAME: ">"},
                    count=10,
                    block=5000
                )
                
                if not messages:
                    continue
                
                for stream, entries in messages:
                    for msg_id, fields in entries:
                        try:
                            event_type = fields.get("type")
                            order_id = int(fields.get("order_id", 0))
                            data = json.loads(fields.get("data", "{}"))
                            
                            handler = self._handlers.get(event_type)
                            if handler and not _is_stale(fields):
                                await handler(order_id, data)
                        except Exception:
                            logger.exception("Order queue handler failed for %s", msg_id)
                        # Ack even when the handler failed: notifications are
                        # best-effort and must not be retried forever.
                        try:
                            await client.xack(OrderQueue.STREAM_NAME, OrderQueue.GROUP_NAME, msg_id)
                        except Exception:
                            logger.warning("Order queue ack failed for %s", msg_id)

            except asyncio.CancelledError:
                raise
            except Exception:
                logger.warning("Order queue loop error", exc_info=True)
                await asyncio.sleep(1)
    
    async def stop(self):
        self._running = False
