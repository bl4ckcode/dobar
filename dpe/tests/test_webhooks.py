"""Pagar.me webhook route: authentication, provider re-read, BE forwarding."""

import base64
import hashlib
import hmac
import json
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi.testclient import TestClient

from dobar_payment.api.app import create_app

ENV = {
    "PAGARME_WEBHOOK_USER": "dobar-hook",
    "PAGARME_WEBHOOK_PASSWORD": "hook-pass",
    "PAGARME_WEBHOOK_SECRET": "my_stone_secret",
    "BARZ_BACKEND_URL": "http://backend.test",
    "DPE_SERVICE_SECRET": "svc",
}

# Shape of a delivered Core v5 webhook (docs "Exemplo de webhook").
ORDER_PAID = {
    "id": "hook_RyEKQO789TRpZjv5",
    "account": {"id": "acc_1", "name": "Dobar"},
    "type": "order.paid",
    "created_at": "2026-12-14T12:00:00",
    "data": {"id": "or_abc", "code": "1390", "amount": 999999, "status": "paid"},
}

PROVIDER_ORDER = {
    "status": "succeeded",
    "order_id": "or_abc",
    "order_code": "1390",
    "order_status": "paid",
    "amount": 4500,
    "charge_id": "ch_abc",
    "charge_ids": ["ch_abc"],
    "transaction_id": "tran_abc",
    "metadata": {"order_id": "1390", "dpe_payment_id": "pay_123"},
}


def _basic(user: str, password: str) -> dict:
    token = base64.b64encode(f"{user}:{password}".encode()).decode()
    return {"Authorization": f"Basic {token}"}


@pytest.fixture
def client():
    return TestClient(create_app(enable_auth=False))


@pytest.fixture
def gateway():
    gw = MagicMock()
    gw.get_order = AsyncMock(return_value=dict(PROVIDER_ORDER))
    gw.get_charge = AsyncMock(return_value={
        "status": "succeeded",
        "charge_id": "ch_456",
        "amount": 1000,
        "order_id": "or_456",
        "order_code": "order_789",
        "metadata": {"dpe_payment_id": "pay_456", "order_id": "order_789"},
    })
    with patch("dobar_payment.api.routes.gateway_registry.get", return_value=gw):
        yield gw


@pytest.fixture
def backend():
    with patch.dict("os.environ", ENV), patch(
        "httpx.AsyncClient.post", new_callable=AsyncMock
    ) as post:
        post.return_value = MagicMock(raise_for_status=MagicMock())
        yield post


def _post(client, body: dict, headers: dict):
    return client.post("/webhooks/stone", content=json.dumps(body).encode(), headers=headers)


def test_basic_auth_order_paid_forwards_provider_state(client, gateway, backend):
    response = _post(client, ORDER_PAID, _basic("dobar-hook", "hook-pass"))

    assert response.status_code == 200, response.text
    assert response.json()["status"] == "processed"
    gateway.get_order.assert_awaited_once_with("or_abc")
    sent = backend.call_args.kwargs["json"]
    assert backend.call_args.args[0] == "http://backend.test/payments/webhook"
    assert backend.call_args.kwargs["headers"]["X-Service-Auth"] == "svc"
    assert sent["event"] == "order.paid"
    assert sent["status"] == "succeeded"
    assert sent["order_id"] == "1390"
    assert sent["payment_id"] == "pay_123"
    # The provider amount wins over whatever the body claims.
    assert sent["amount_cents"] == 4500


def test_legacy_hmac_signature_still_accepted(client, gateway, backend):
    body = {
        "id": "hook_1",
        "type": "charge.paid",
        "created_at": "2026-03-05T00:00:00Z",
        "data": {"id": "ch_456", "amount": 1000, "status": "paid"},
    }
    raw = json.dumps(body).encode()
    signature = hmac.new(b"my_stone_secret", raw, hashlib.sha256).hexdigest()

    response = client.post(
        "/webhooks/stone", content=raw, headers={"x-hub-signature": f"sha256={signature}"}
    )

    assert response.status_code == 200, response.text
    gateway.get_charge.assert_awaited_once_with("ch_456")
    sent = backend.call_args.kwargs["json"]
    assert sent["event"] == "charge.paid"
    assert sent["order_id"] == "order_789"
    assert sent["payment_id"] == "pay_456"
    assert sent["amount_cents"] == 1000


@pytest.mark.parametrize(
    "headers",
    [
        {},
        {"Authorization": "Basic bm90LWJhc2U2NA=="},
        {"Authorization": "Bearer hook-pass"},
        {"x-hub-signature": "sha256=invalid_signature_123"},
    ],
)
def test_rejects_missing_or_wrong_credentials(client, gateway, backend, headers):
    if not headers:
        headers = _basic("dobar-hook", "wrong")
    response = _post(client, ORDER_PAID, headers)

    assert response.status_code == 401
    assert response.json()["error_code"] == "UNAUTHORIZED"
    gateway.get_order.assert_not_called()
    backend.assert_not_called()


def test_provider_disagreement_is_ignored(client, gateway, backend):
    gateway.get_order.return_value = {**PROVIDER_ORDER, "status": "pending"}

    response = _post(client, ORDER_PAID, _basic("dobar-hook", "hook-pass"))

    assert response.status_code == 200
    assert response.json() == {"status": "ignored", "reason": "provider_state_mismatch"}
    backend.assert_not_called()


def test_unreadable_provider_state_asks_for_retry(client, gateway, backend):
    gateway.get_order.return_value = {"status": "error", "error_code": "GATEWAY_UNAVAILABLE"}

    response = _post(client, ORDER_PAID, _basic("dobar-hook", "hook-pass"))

    assert response.status_code == 503
    backend.assert_not_called()


def test_unhandled_event_is_acknowledged(client, gateway, backend):
    body = {**ORDER_PAID, "type": "order.created"}

    response = _post(client, body, _basic("dobar-hook", "hook-pass"))

    assert response.status_code == 200
    assert response.json()["status"] == "ignored"
    gateway.get_order.assert_not_called()
