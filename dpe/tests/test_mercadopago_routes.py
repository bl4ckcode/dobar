"""Mercado Pago HTTP routes: OAuth, seller-bound charge/refund, webhooks. Mocked HTTP only."""

import hashlib
import hmac
import json
import re
import time
import uuid
from unittest.mock import AsyncMock, MagicMock, patch
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient

from dobar_payment.api.app import create_app
from dobar_payment.api.dependencies import gateway_registry, payment_store
from dobar_payment.gateways.mercadopago import MercadoPagoGateway

KEY = Fernet.generate_key().decode()
WEBHOOK_SECRET = "mp-whsec"
ENV = {"BARZ_BACKEND_URL": "http://backend.test", "DPE_SERVICE_SECRET": "svc"}
CUSTOMER = {"name": "Ana Souza", "email": "ana@example.com", "document": "12345678909"}


class Provider:
    """Programmable Mercado Pago API (seen through httpx.MockTransport)."""

    def __init__(self):
        self.requests = []
        self.payments = {}
        # Real ids are unique; the DPE payment store outlives a single test.
        self.base_id = uuid.uuid4().int % 10**12
        self.token_response = httpx.Response(
            200,
            json={
                "access_token": "APP_USR-seller",
                "refresh_token": "TG-r1",
                "user_id": 998877,
                "public_key": "APP_USR-pk",
                "live_mode": False,
                "expires_in": 15552000,
            },
        )

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        path = request.url.path
        if path == "/checkout/preferences":
            return httpx.Response(
                201,
                json={
                    "collector_id": 6655,
                    "init_point": "https://www.mercadopago.com.br/checkout/v1/redirect?pref_id=1",
                },
            )
        if path == "/oauth/token":
            return self.token_response
        if path == "/v1/payments" and request.method == "POST":
            body = json.loads(request.content)
            payment_id = self.base_id + len(self.payments)
            payment = {
                "id": payment_id,
                "status": "pending",
                "transaction_amount": body["transaction_amount"],
                "payment_method_id": body["payment_method_id"],
                "external_reference": body["external_reference"],
                "metadata": body["metadata"],
                "collector_id": 998877,
                "point_of_interaction": {
                    "transaction_data": {"qr_code": "000201...", "qr_code_base64": "iVBOR"}
                },
            }
            self.payments[str(payment_id)] = payment
            return httpx.Response(201, json=payment)
        if path.endswith("/refunds"):
            return httpx.Response(
                201, json={"id": 77, "amount": json.loads(request.content).get("amount")}
            )
        if path.startswith("/v1/payments/"):
            payment = self.payments.get(path.rsplit("/", 1)[-1])
            return httpx.Response(200, json=payment) if payment else httpx.Response(404, json={})
        return httpx.Response(500)


@pytest.fixture
def provider():
    return Provider()


@pytest.fixture
def gateway(provider):
    gw = MercadoPagoGateway(
        {
            "MP_CLIENT_ID": "app-1",
            "MP_CLIENT_SECRET": "secret-1",
            "MP_REDIRECT_URI": "https://api.example.com/payments/mercadopago/callback",
            "MP_CREDENTIAL_KEYS": KEY,
            "MP_WEBHOOK_SECRET": WEBHOOK_SECRET,
            "MP_PLATFORM_ACCESS_TOKEN": "platform",
            "MP_PLATFORM_COLLECTOR_ID": "6655",
            "MP_NOTIFICATION_URL": "https://dpe.test/webhooks/mercadopago",
            "MP_PLAN_RETURN_URL": "https://dashboard.test/business",
        },
        transport=httpx.MockTransport(provider),
    )
    previous = gateway_registry.get("mercadopago")
    gateway_registry.register("mercadopago", gw)
    yield gw
    if previous is not None:
        gateway_registry.register("mercadopago", previous)
    else:
        gateway_registry._gateways.pop("mercadopago", None)


@pytest.fixture
def client(gateway):
    return TestClient(create_app(enable_auth=False, gateways={}))


def credential(gateway):
    return gateway.seal_credential({"access_token": "APP_USR-seller", "refresh_token": "TG-r1"})


def charge_body(gateway, key, **overrides):
    return {
        "order_id": "77",
        "user_id": "5",
        "bar_id": "9",
        "amount_cents": 4250,
        "payment_method": {"type": "pix"},
        "customer_info": CUSTOMER,
        "idempotency_key": key,
        "seller_credential": credential(gateway),
        **overrides,
    }


def test_authorize_url(client):
    response = client.post("/mercadopago/oauth/authorize-url", json={"state": "s" * 32})
    assert response.status_code == 200
    assert "state=" + "s" * 32 in response.json()["authorization_url"]


def test_exchange_returns_only_sealed_credential(client, gateway):
    response = client.post("/mercadopago/oauth/exchange", json={"code": "TG-code"})
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["seller_user_id"] == "998877"
    assert body["public_key"] == "APP_USR-pk"
    assert "APP_USR-seller" not in response.text
    assert gateway.open_credential(body["seller_credential"])["access_token"] == "APP_USR-seller"


def test_exchange_rejection_is_409(client, provider):
    provider.token_response = httpx.Response(400, json={"error": "invalid_grant"})
    response = client.post("/mercadopago/oauth/exchange", json={"code": "used"})
    assert response.status_code == 409
    assert response.json()["error_code"] == "SELLER_UNAUTHORIZED"


def test_seller_charge_goes_to_mercadopago_and_retry_survives_refresh(client, gateway, provider):
    key = f"idem-{uuid.uuid4()}"
    first = client.post("/payments/charge", json=charge_body(gateway, key))
    assert first.status_code == 200, first.text
    body = first.json()
    assert body["gateway"] == "mercadopago"
    assert body["pix_copia_e_cola"] == "000201..."
    assert body["pix_qr_code_base64"] == "iVBOR"
    assert body["seller_user_id"] == "998877"
    sent = json.loads(provider.requests[-1].content)
    assert provider.requests[-1].headers["Authorization"] == "Bearer APP_USR-seller"
    assert sent["metadata"]["dpe_payment_id"] == body["payment_id"]

    # A retry after a token refresh carries a freshly sealed credential.
    retry = client.post("/payments/charge", json=charge_body(gateway, key))
    assert retry.status_code == 200
    assert retry.json()["payment_id"] == body["payment_id"]
    assert len(provider.requests) == 1


def test_seller_charge_with_unreadable_credential_is_409(client, gateway):
    response = client.post(
        "/payments/charge",
        json=charge_body(gateway, f"idem-{uuid.uuid4()}", seller_credential="garbage"),
    )
    assert response.status_code == 409
    assert response.json()["error_code"] == "SELLER_NOT_CONNECTED"


def test_refund_requires_seller_credential(client, gateway, provider):
    charge = client.post(
        "/payments/charge", json=charge_body(gateway, f"idem-{uuid.uuid4()}")
    ).json()
    payment_store.update_payment(charge["payment_id"], {"status": "succeeded"})

    missing = client.post(
        "/payments/refund",
        json={
            "payment_id": charge["payment_id"],
            "amount_cents": 1000,
            "idempotency_key": f"r-{uuid.uuid4()}",
        },
    )
    assert missing.status_code == 409
    assert missing.json()["error_code"] == "SELLER_NOT_CONNECTED"

    refund = client.post(
        "/payments/refund",
        json={
            "payment_id": charge["payment_id"],
            "amount_cents": 1000,
            "idempotency_key": f"r-{uuid.uuid4()}",
            "seller_credential": credential(gateway),
        },
    )
    assert refund.status_code == 200, refund.text
    assert provider.requests[-1].url.path == f"/v1/payments/{charge['gateway_id']}/refunds"
    assert json.loads(provider.requests[-1].content) == {"amount": 10.0}


# ------------------------------------------------------------------- webhooks


def signed_headers(data_id, request_id="req-1", secret=WEBHOOK_SECRET, ts=None):
    ts = ts or str(int(time.time() * 1000))
    manifest = f"id:{data_id};request-id:{request_id};ts:{ts};"
    v1 = hmac.new(secret.encode(), manifest.encode(), hashlib.sha256).hexdigest()
    return {"x-signature": f"ts={ts},v1={v1}", "x-request-id": request_id}


def notify(client, data_id, headers, user_id=998877):
    body = {
        "action": "payment.updated",
        "type": "payment",
        "data": {"id": data_id},
        "user_id": user_id,
    }
    return client.post(
        f"/webhooks/mercadopago?data.id={data_id}&type=payment",
        content=json.dumps(body).encode(),
        headers=headers,
    )


@pytest.fixture
def backend(gateway):
    lookup = MagicMock(status_code=200)
    lookup.json.return_value = {"seller_credential": credential(gateway)}
    with (
        patch.dict("os.environ", ENV),
        patch("httpx.AsyncClient.get", new_callable=AsyncMock, return_value=lookup) as get,
        patch("httpx.AsyncClient.post", new_callable=AsyncMock) as post,
    ):
        post.return_value = MagicMock(raise_for_status=MagicMock())
        yield get, post


def paid_payment(client, gateway, provider):
    charge = client.post(
        "/payments/charge", json=charge_body(gateway, f"idem-{uuid.uuid4()}")
    ).json()
    provider.payments[charge["gateway_id"]]["status"] = "approved"
    return charge


def test_webhook_rereads_with_seller_credential_and_forwards(client, gateway, provider, backend):
    get, post = backend
    charge = paid_payment(client, gateway, provider)

    response = notify(client, charge["gateway_id"], signed_headers(charge["gateway_id"]))

    assert response.status_code == 200, response.text
    assert response.json() == {"status": "processed"}
    assert get.call_args.args[0] == (
        "http://backend.test/payments/internal/mercadopago/sellers/998877/credential"
    )
    assert get.call_args.kwargs["headers"]["X-Service-Auth"] == "svc"
    sent = post.call_args.kwargs["json"]
    assert post.call_args.args[0] == "http://backend.test/payments/webhook"
    assert sent["event"] == "payment.succeeded"
    assert sent["status"] == "succeeded"
    assert sent["payment_id"] == charge["payment_id"]
    assert sent["order_id"] == "77"
    assert sent["amount_cents"] == 4250
    assert sent["gateway"] == "mercadopago"


@pytest.mark.parametrize(
    "headers",
    [{}, {"x-signature": "ts=1,v1=deadbeef", "x-request-id": "req-1"}, "wrong-secret"],
)
def test_webhook_rejects_bad_signature(client, gateway, provider, backend, headers):
    get, post = backend
    if headers == "wrong-secret":
        headers = signed_headers("5000", secret="other")
    response = notify(client, "5000", headers)
    assert response.status_code == 401
    get.assert_not_called()
    post.assert_not_called()


@pytest.mark.parametrize("unit, age", [(1000, 20 * 3600), (1, 0)])
def test_webhook_accepts_late_retries_and_either_timestamp_unit(
    client, gateway, provider, backend, unit, age
):
    charge = paid_payment(client, gateway, provider)
    ts = str(int((time.time() - age) * unit))
    response = notify(client, charge["gateway_id"], signed_headers(charge["gateway_id"], ts=ts))
    assert response.status_code == 200 and response.json() == {"status": "processed"}


def test_webhook_ignores_pending_payment(client, gateway, provider, backend):
    _, post = backend
    charge = client.post(
        "/payments/charge", json=charge_body(gateway, f"idem-{uuid.uuid4()}")
    ).json()
    response = notify(client, charge["gateway_id"], signed_headers(charge["gateway_id"]))
    assert response.status_code == 200
    assert response.json()["reason"].startswith("not_final")
    post.assert_not_called()


def test_webhook_unknown_seller_is_ignored(client, gateway, provider, backend):
    get, post = backend
    get.return_value = MagicMock(status_code=404)
    response = notify(client, "5000", signed_headers("5000"))
    assert response.json() == {"status": "ignored", "reason": "unknown_seller"}
    post.assert_not_called()


def test_webhook_backend_lookup_failure_asks_for_retry(client, gateway, provider, backend):
    get, post = backend
    get.return_value = MagicMock(status_code=500)
    response = notify(client, "5000", signed_headers("5000"))
    assert response.status_code == 503
    post.assert_not_called()


def test_webhook_backend_rejection_asks_for_retry(client, gateway, provider, backend):
    _, post = backend
    charge = paid_payment(client, gateway, provider)
    post.return_value = MagicMock(
        raise_for_status=MagicMock(
            side_effect=httpx.HTTPStatusError("boom", request=None, response=None)
        )
    )
    response = notify(client, charge["gateway_id"], signed_headers(charge["gateway_id"]))
    assert response.status_code == 503


TEST_BUYER = {"email": "test_user_1685351084628373342@testuser.com", "name": "Teste Comprador",
              "document": "12345678909"}
REWRITTEN = "test.user.1685351084628373342@example.com"


@pytest.mark.parametrize("override,token,expected", [
    (None, "TEST-seller", REWRITTEN),  # the smoke matrix: 2034 with the original address
    (None, "APP_USR-seller", TEST_BUYER["email"]),
    ("true", "APP_USR-seller", REWRITTEN),
    ("false", "TEST-seller", TEST_BUYER["email"]),
])
def test_payer_email_for_mercadopago_test_buyers(override, token, expected):
    gateway = MercadoPagoGateway({"MP_REWRITE_TEST_BUYER_EMAIL": override})
    payer = gateway._payer(TEST_BUYER, token)
    assert payer["email"] == expected
    assert payer["identification"] == {"type": "CPF", "number": "12345678909"}
    assert gateway._payer({"email": "ana@gmail.com"}, token)["email"] == "ana@gmail.com"


def test_rewrite_override_reaches_the_gateway_from_the_environment(monkeypatch):
    from dobar_payment.api import app as api_app
    from dobar_payment.factory import GatewayRegistry

    for key, value in {"MP_CLIENT_ID": "a", "MP_CLIENT_SECRET": "b", "MP_CREDENTIAL_KEYS": KEY,
                       "MP_REDIRECT_URI": "https://x", "MP_REWRITE_TEST_BUYER_EMAIL": "true"}.items():
        monkeypatch.setenv(key, value)
    loaded = api_app._load_gateways_from_env()["mercadopago"]
    assert loaded._rewrite_test_buyer_email is True
    assert GatewayRegistry()._configs["mercadopago"]["MP_REWRITE_TEST_BUYER_EMAIL"] == "true"


def test_stored_customers_never_share_an_identity():
    # Both payment aliases collapse to a.b@example.com; the stored customers must not.
    gateway = MercadoPagoGateway({})
    one, two = {"email": "a_b@testuser.com"}, {"email": "a.b@testuser.com"}
    assert gateway._payer_email(one, "TEST-x") == gateway._payer_email(two, "TEST-x")
    emails = {gateway._customer_email(c, "TEST-x") for c in (one, two)}
    assert len(emails) == 2
    assert all(re.fullmatch(r"test\.payer\.[0-9]{1,10}@example\.com", e) for e in emails)
    assert gateway._customer_email({"email": "ana@gmail.com"}, "TEST-x") == "ana@gmail.com"
    assert gateway._customer_email(one, "APP_USR-x") == "a_b@testuser.com"


@pytest.mark.asyncio
async def test_customer_lookup_tries_own_identity_then_original_email():
    gateway = MercadoPagoGateway({})
    searched = []

    async def call(method, path, token, **kw):
        assert method == "GET", "must reuse the customer stored under the original email"
        email = parse_qs(urlparse(path).query)["email"][0]
        searched.append(email)
        # The first answer is somebody else's customer and must be ignored.
        found = {"id": 7, "email": email} if email == "test_user_1@testuser.com" else {
            "id": 9, "email": "someone.else@example.com"}
        return MagicMock(status_code=200, json=lambda: {"results": [found]}), None

    gateway._call = call
    customer = {"email": "test_user_1@testuser.com"}
    assert await gateway._find_or_create_customer("TEST-x", customer, "k") == ("7", None)
    assert searched == [gateway._customer_email(customer, "TEST-x"), "test_user_1@testuser.com"]


def test_list_cards_route_returns_ids_and_dates(client, gateway):
    gateway.list_cards = AsyncMock(return_value={"success": True, "customer_id": "c1", "cards": [
        {"card_id": "k1", "created_at": "2026-12-23T19:00:00.000-04:00"}]})
    response = client.post("/mercadopago/cards/list",
                           json={"seller_credential": "sealed", "email": "ana@example.com"})
    assert response.status_code == 200, response.text
    assert response.json()["cards"][0]["card_id"] == "k1"
    assert gateway.list_cards.await_args.kwargs["customer"] == {"email": "ana@example.com"}


def test_plan_preference_uses_platform_and_replays_once(gateway, provider, monkeypatch):
    monkeypatch.setenv("DPE_SERVICE_SECRET", "svc")
    client = TestClient(create_app(enable_auth=True, gateways={}))
    path = "/mercadopago/plans/checkout"
    body = {
        "reference": str(uuid.uuid4()),
        "cycle": "annual",
        "plan": "master",
        "amount_cents": 199000,
    }
    assert client.post(path, json=body).status_code == 401
    client.headers["X-Service-Auth"] = "svc"
    assert client.post(path, json={**body, "seller_credential": "x"}).status_code == 422
    first = client.post(path, json=body)
    assert first.status_code == 200
    assert first.json()["checkout_url"].startswith("https://www.mercadopago.com.br/")
    assert client.post(path, json=body).json() == first.json()
    assert client.post(path, json={**body, "amount_cents": 1}).status_code == 409
    (request,) = provider.requests
    assert request.headers["Authorization"] == "Bearer platform"
    assert request.headers["X-Idempotency-Key"] == body["reference"]
    preference = json.loads(request.content)
    assert preference["external_reference"] == "dobar-plan:" + body["reference"]
    assert preference["items"][0]["unit_price"] == 1990
    assert preference["payment_methods"]["installments"] == 12
    assert "application_fee" not in preference and "marketplace_fee" not in preference


def test_plan_checkout_fails_closed(client, gateway, provider, monkeypatch):
    body = {"reference": str(uuid.uuid4()), "cycle": "monthly", "plan": "pro", "amount_cents": 4900}
    path = "/mercadopago/plans/checkout"
    monkeypatch.delenv("DPE_SERVICE_SECRET", raising=False)
    assert client.post(path, json=body).status_code == 401
    monkeypatch.setenv("DPE_SERVICE_SECRET", "dev-secret")
    client.headers["X-Service-Auth"] = "dev-secret"
    assert client.post(path, json=body).status_code == 401
    monkeypatch.setenv("DPE_SERVICE_SECRET", "svc")
    assert client.post(path, json=body).status_code == 401
    client.headers["X-Service-Auth"] = "svc"
    gateway.platform_collector = "777"
    assert client.post("/mercadopago/plans/checkout", json=body).status_code == 503
    gateway._platform_token = ""
    assert client.post("/mercadopago/plans/checkout", json=body).status_code == 503
    assert len(provider.requests) == 1


@pytest.mark.parametrize("status", ["approved", "refunded", "charged_back", "rejected"])
def test_plan_webhook_uses_verified_platform_state(provider, client, backend, status, monkeypatch):
    monkeypatch.setenv("BARZ_BACKEND_API_KEY", "test-api-key")
    lookup, post = backend
    reference = str(uuid.uuid4())
    provider.payments["42"] = {
        "id": 42,
        "live_mode": True,
        "status": status,
        "collector_id": 6655,
        "external_reference": f"dobar-plan:{reference}",
        "transaction_amount": 49.01,
        "currency_id": "BRL",
    }
    assert notify(client, 42, {}, user_id=6655).status_code == 401
    assert not provider.requests
    assert notify(client, 42, signed_headers(42), user_id=6655).status_code == 200
    assert provider.requests[0].headers["Authorization"] == "Bearer platform"
    lookup.assert_not_called()
    post.assert_awaited_once()
    assert post.call_args.args[0] == "http://backend.test/payments/internal/mercadopago/plans"
    assert post.call_args.kwargs["headers"]["X-Service-Auth"] == "svc"
    assert post.call_args.kwargs["headers"]["X-API-Key"] == "test-api-key"
    assert post.call_args.kwargs["json"] == {
        "reference": reference,
        "payment_id": "42",
        "status": status,
        "amount_cents": 4901,
        "currency": "BRL",
    }
    if status == "approved":
        provider.payments["42"]["transaction_amount_refunded"] = 1
        assert notify(client, 42, signed_headers(42), user_id=6655).status_code == 200
        assert post.call_args.kwargs["json"]["status"] == "in_mediation"
    post.side_effect = httpx.ConnectError("offline")
    assert notify(client, 42, signed_headers(42), user_id=6655).status_code == 503


def test_plan_webhook_rejects_forged_seller(provider, client, backend):
    lookup, post = backend
    provider.payments["42"] = {
        "id": 42,
        "live_mode": True,
        "status": "approved",
        "collector_id": 998877,
        "external_reference": f"dobar-plan:{uuid.uuid4()}",
        "transaction_amount": 49,
        "currency_id": "BRL",
        "metadata": {"dpe_payment_id": "spoof"},
    }
    assert notify(client, 42, signed_headers(42), user_id=6655).json()["status"] == "ignored"
    lookup.assert_not_called()
    provider.payments["42"]["collector_id"] = 6655
    provider.payments["42"]["live_mode"] = False
    assert notify(client, 42, signed_headers(42), user_id=6655).json()["status"] == "ignored"
    provider.payments["42"]["live_mode"] = True
    assert notify(client, 42, signed_headers(42), user_id=998877).json()["status"] == "ignored"
    post.assert_not_called()
