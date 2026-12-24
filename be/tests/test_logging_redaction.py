import logging

import pytest

from app.logging_redaction import WebSocketQueryRedactionFilter, configure_invitation_log_redaction

CLIENT = ("172.16.0.1", 5000)


# uvicorn's three handshake lines: accepted, closed before accept, custom response.
@pytest.mark.parametrize("message, extra, ending", [
    ('%s - "WebSocket %s" [accepted]', (), "[accepted]"),
    ('%s - "WebSocket %s" 403', (), "403"),
    ('%s - "WebSocket %s" %d', (401,), "401"),
])
def test_websocket_handshake_logs_hide_the_token(caplog, message, extra, ending):
    configure_invitation_log_redaction()
    with caplog.at_level(logging.INFO):
        logger = logging.getLogger("uvicorn.error")
        logger.addHandler(caplog.handler)
        try:
            logger.info(message, CLIENT, "/ws/orders/1405/status?token=secret.jwt", *extra)
        finally:
            logger.removeHandler(caplog.handler)
    assert "secret.jwt" not in caplog.text
    assert f'"WebSocket /ws/orders/1405/status?[REDACTED]" {ending}' in caplog.text


@pytest.mark.parametrize("message, args", [
    ('%s - "WebSocket %s" [accepted]', (CLIENT, "/ws/orders")),
    ("Started server process [%d]", (595,)),
    ("connection open", ()),
])
def test_other_server_lines_are_unchanged(message, args):
    record = logging.LogRecord("uvicorn.error", logging.INFO, __file__, 1, message, args, None)
    before = record.getMessage()
    assert WebSocketQueryRedactionFilter().filter(record)
    assert record.getMessage() == before


def test_filter_is_installed_once():
    configure_invitation_log_redaction()
    configure_invitation_log_redaction()
    filters = logging.getLogger("uvicorn.error").filters
    assert sum(isinstance(f, WebSocketQueryRedactionFilter) for f in filters) == 1


def test_every_order_socket_requires_a_token():
    from app.main import app

    sockets = {r.path: r for r in app.routes if type(r).__name__ == "APIWebSocketRoute"}
    assert "/orders/ws/orders" not in sockets  # streamed every order change without a login
    assert "/ws/orders/{order_id}/status" in sockets
    for path, route in sockets.items():
        assert "token" in {p.name for p in route.dependant.query_params}, path
