import asyncio
import logging
from unittest.mock import AsyncMock

import pytest
from databases.backends.common.records import Record, create_column_maps
from fastapi import WebSocketDisconnect
from sqlalchemy.dialects.postgresql import dialect

from app.bars_and_restaurants.models.relational_models import Order
from app.bars_and_restaurants.services import connection_manager as sockets

ORDER = {"id": 1406, "user_id": 8, "status": "preparing"}


def postgres_row(values):
    compiled = Order.__table__.select().compile(dialect=dialect())
    columns = compiled._result_columns
    row = [values.get(column.key) for column in Order.__table__.columns]
    return Record(row, columns, dialect(), create_column_maps(columns))


@pytest.fixture
def tracking(monkeypatch):
    socket = AsyncMock()
    fetch = AsyncMock(return_value=postgres_row(ORDER))
    monkeypatch.setattr(sockets.database, "fetch_one", fetch)
    monkeypatch.setattr(sockets, "verify_token_and_get_user_id", AsyncMock(return_value=8))
    monkeypatch.setattr(sockets.manager, "_ensure_pubsub", AsyncMock())
    return socket, fetch


def sent_types(socket):
    return [call.args[0]["type"] for call in socket.send_json.await_args_list]


@pytest.mark.asyncio
async def test_socket_stays_open_past_the_heartbeat_with_postgres_rows(tracking):
    socket, _ = tracking
    socket.receive_text.side_effect = ["ping", asyncio.TimeoutError(), WebSocketDisconnect()]
    await sockets.websocket_order_status_tracking(socket, 1406, token="secret.jwt")
    assert sent_types(socket) == ["connected", "heartbeat"]
    first = socket.send_json.await_args_list[0].args[0]
    assert first["status"] == "preparing"
    assert first["estimated_ready_time"] is None
    socket.close.assert_not_awaited()
    assert 1406 not in sockets.manager.order_connections


@pytest.mark.asyncio
async def test_status_updates_reach_the_open_socket(tracking):
    socket, _ = tracking

    async def receive():
        await sockets.manager._local_notify_order(1406, {"type": "status_update", "status": "ready"})
        raise WebSocketDisconnect()

    socket.receive_text.side_effect = receive
    await sockets.websocket_order_status_tracking(socket, 1406, token="secret.jwt")
    assert sent_types(socket) == ["connected", "status_update"]


@pytest.mark.asyncio
async def test_unexpected_failure_is_logged_without_leaking_details(tracking, caplog):
    socket, fetch = tracking
    fetch.side_effect = RuntimeError("customer@example.com secret.jwt")
    with caplog.at_level(logging.ERROR):
        await sockets.websocket_order_status_tracking(socket, 1406, token="secret.jwt")
    socket.close.assert_awaited_once_with(code=1011, reason="Internal error")
    assert "order 1406: RuntimeError at " in caplog.text
    assert "customer@example.com" not in caplog.text
    assert "secret.jwt" not in caplog.text
