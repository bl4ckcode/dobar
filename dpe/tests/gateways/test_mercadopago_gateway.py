"""Mercado Pago Split 1:1 adapter: mocked HTTP only, no provider calls."""

import hashlib
import hmac
import json
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from cryptography.fernet import Fernet

from dobar_payment.gateways.mercadopago import (
    MercadoPagoGateway,
    SellerCredentialError,
    verify_webhook_signature,
)

KEY = Fernet.generate_key().decode()
CUSTOMER = {"name": "Ana Souza Lima", "email": "ana@example.com", "document": "123.456.789-09"}


class Recorder:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        return self.responses.pop(0)


def make_gateway(responses=(), **overrides):
    recorder = Recorder(responses)
    config = {
        "MP_CLIENT_ID": "app-1",
        "MP_CLIENT_SECRET": "secret-1",
        "MP_REDIRECT_URI": "https://api.example.com/mp/callback",
        "MP_CREDENTIAL_KEYS": KEY,
        "MP_NOTIFICATION_URL": "https://dpe.example.com/webhooks/mercadopago",
        **overrides,
    }
    return MercadoPagoGateway(config, transport=httpx.MockTransport(recorder)), recorder


def sealed(gateway, **extra):
    return gateway.seal_credential(
        {"access_token": "APP_USR-seller", "refresh_token": "TG-r1", **extra}
    )


def body_of(request):
    return json.loads(request.content)


def test_unconfigured_without_encryption_key():
    gateway, _ = make_gateway(MP_CREDENTIAL_KEYS="")
    assert not gateway.is_configured


def test_authorization_url_carries_state_and_redirect():
    gateway, _ = make_gateway()
    query = parse_qs(urlparse(gateway.authorization_url("st-123", code_challenge="abc")).query)
    assert query["client_id"] == ["app-1"]
    assert query["state"] == ["st-123"]
    assert query["redirect_uri"] == ["https://api.example.com/mp/callback"]
    assert query["code_challenge_method"] == ["S256"]


async def test_exchange_code_returns_sealed_credential_only():
    token_body = {
        "access_token": "APP_USR-seller",
        "refresh_token": "TG-r1",
        "user_id": 998877,
        "public_key": "APP_USR-pk",
        "live_mode": False,
        "expires_in": 15552000,
        "scope": "offline_access payments read write",
    }
    gateway, rec = make_gateway([httpx.Response(200, json=token_body)])
    result = await gateway.exchange_code("TG-code", code_verifier="verifier")

    form = parse_qs(rec.requests[0].content.decode())
    assert rec.requests[0].url.path == "/oauth/token"
    assert form["grant_type"] == ["authorization_code"] and form["code_verifier"] == ["verifier"]
    assert result["status"] == "success"
    assert result["seller_user_id"] == "998877"
    assert result["can_refresh"] is True
    assert "APP_USR-seller" not in json.dumps(result)
    assert gateway.open_credential(result["seller_credential"])["access_token"] == "APP_USR-seller"


async def test_exchange_code_requests_sandbox_token_only_when_enabled():
    body = {"access_token": "APP_USR-seller", "refresh_token": "TG-r1", "expires_in": 100}
    off, rec_off = make_gateway([httpx.Response(200, json=body)])
    await off.exchange_code("TG-code")
    assert "test_token" not in parse_qs(rec_off.requests[0].content.decode())

    on, rec_on = make_gateway([httpx.Response(200, json=body)], MP_OAUTH_TEST_TOKEN="true")
    await on.exchange_code("TG-code")
    assert parse_qs(rec_on.requests[0].content.decode())["test_token"] == ["true"]


async def test_refresh_uses_rotating_refresh_token():
    gateway, rec = make_gateway(
        [
            httpx.Response(
                200,
                json={"access_token": "APP_USR-new", "refresh_token": "TG-r2", "expires_in": 100},
            )
        ]
    )
    result = await gateway.refresh_credential(sealed(gateway))
    assert parse_qs(rec.requests[0].content.decode())["refresh_token"] == ["TG-r1"]
    assert gateway.open_credential(result["seller_credential"])["refresh_token"] == "TG-r2"


async def test_rejected_oauth_is_seller_unauthorized():
    gateway, _ = make_gateway([httpx.Response(400, json={"error": "invalid_grant"})])
    result = await gateway.exchange_code("expired")
    assert result["error_code"] == "SELLER_UNAUTHORIZED"


def test_old_key_still_opens_after_rotation():
    old, _ = make_gateway()
    credential = sealed(old)
    rotated, _ = make_gateway(MP_CREDENTIAL_KEYS=f"{Fernet.generate_key().decode()},{KEY}")
    assert rotated.open_credential(credential)["access_token"] == "APP_USR-seller"
    stranger, _ = make_gateway(MP_CREDENTIAL_KEYS=Fernet.generate_key().decode())
    with pytest.raises(SellerCredentialError):
        stranger.open_credential(credential)


async def test_pix_charge_uses_seller_token_and_maps_qr():
    payment = {
        "id": 123456789,
        "status": "pending",
        "status_detail": "pending_waiting_transfer",
        "transaction_amount": 42.5,
        "currency_id": "BRL",
        "payment_method_id": "pix",
        "payment_type_id": "bank_transfer",
        "external_reference": "order-77",
        "collector_id": 998877,
        "date_of_expiration": "2026-12-14T12:30:00.000-03:00",
        "point_of_interaction": {
            "transaction_data": {
                "qr_code": "00020126...",
                "qr_code_base64": "iVBOR...",
                "ticket_url": "https://www.mercadopago.com.br/payments/123456789/ticket",
            }
        },
    }
    gateway, rec = make_gateway([httpx.Response(201, json=payment)])
    result = await gateway.create_charge(
        42.5,
        "BRL",
        CUSTOMER,
        {"type": "pix"},
        "idem-1",
        seller_credential=sealed(gateway),
        amount_cents=4250,
        order_id="order-77",
        metadata={"order_id": "order-77", "dpe_payment_id": "pay_1"},
    )

    request = rec.requests[0]
    body = body_of(request)
    assert request.headers["Authorization"] == "Bearer APP_USR-seller"
    assert request.headers["X-Idempotency-Key"] == "idem-1"
    assert body["transaction_amount"] == 42.5
    assert body["payment_method_id"] == "pix"
    assert "application_fee" not in body  # zero commission at launch
    assert body["payer"]["identification"] == {"type": "CPF", "number": "12345678909"}
    assert body["payer"]["first_name"] == "Ana" and body["payer"]["last_name"] == "Souza Lima"
    assert body["notification_url"].endswith("/webhooks/mercadopago")
    assert result["status"] == "pending"
    assert result["charge_id"] == "123456789"
    assert result["amount"] == 4250
    assert result["pix_copia_e_cola"] == "00020126..."
    assert result["seller_user_id"] == "998877"


async def test_card_charge_with_application_fee():
    payment = {
        "id": 1,
        "status": "approved",
        "transaction_amount": 100.0,
        "payment_method_id": "master",
        "payment_type_id": "credit_card",
        "card": {"last_four_digits": "4242"},
    }
    gateway, rec = make_gateway([httpx.Response(201, json=payment)], MP_APPLICATION_FEE_BPS="250")
    result = await gateway.create_charge(
        100,
        "BRL",
        CUSTOMER,
        {"type": "credit_card", "card_token": "tok_1", "payment_method_id": "master"},
        "idem-2",
        seller_credential=sealed(gateway),
        amount_cents=10000,
    )
    body = body_of(rec.requests[0])
    assert body["application_fee"] == 2.5
    assert body["installments"] == 1 and body["token"] == "tok_1"
    assert result["status"] == "succeeded"
    assert result["card_last_four"] == "4242"
    assert result["application_fee_cents"] == 250


@pytest.mark.parametrize(
    "kwargs, payment_method, code",
    [
        ({"seller_credential": None}, {"type": "pix"}, "SELLER_NOT_CONNECTED"),
        ({"seller_credential": "garbage"}, {"type": "pix"}, "SELLER_NOT_CONNECTED"),
        ({"amount_cents": 0}, {"type": "pix"}, "INVALID_AMOUNT"),
        ({"application_fee_cents": 1000}, {"type": "pix"}, "INVALID_AMOUNT"),
        ({}, {"type": "credit_card", "card_token": "tok"}, "INVALID_CARD"),
        ({}, {"type": "boleto"}, "INVALID_PAYMENT_METHOD"),
    ],
)
async def test_charge_validation_makes_no_request(kwargs, payment_method, code):
    gateway, rec = make_gateway()
    base = {"seller_credential": sealed(gateway), "amount_cents": 1000, **kwargs}
    result = await gateway.create_charge(10, "BRL", CUSTOMER, payment_method, "idem", **base)
    assert result["error_code"] == code
    assert rec.requests == []


async def test_provider_errors_are_mapped_without_payload():
    gateway, _ = make_gateway([httpx.Response(401, json={"message": "invalid token"})])
    result = await gateway.create_charge(
        10,
        "BRL",
        CUSTOMER,
        {"type": "pix"},
        "idem",
        seller_credential=sealed(gateway),
        amount_cents=1000,
    )
    assert result["error_code"] == "SELLER_UNAUTHORIZED"


async def test_timeout_is_gateway_timeout():
    def boom(request):
        raise httpx.ReadTimeout("slow", request=request)

    gateway = MercadoPagoGateway(make_gateway()[0]._config, transport=httpx.MockTransport(boom))
    result = await gateway.get_charge("1", seller_credential=sealed(gateway))
    assert result["error_code"] == "GATEWAY_TIMEOUT"


@pytest.mark.parametrize(
    "mp_status, expected",
    [
        ("approved", "succeeded"),
        ("in_process", "pending"),
        ("rejected", "failed"),
        ("refunded", "refunded"),
        ("charged_back", "disputed"),
    ],
)
async def test_get_charge_status_mapping(mp_status, expected):
    gateway, rec = make_gateway(
        [httpx.Response(200, json={"id": 5, "status": mp_status, "payment_method_id": "pix"})]
    )
    result = await gateway.get_charge("5", seller_credential=sealed(gateway))
    assert rec.requests[0].url.path == "/v1/payments/5"
    assert result["status"] == expected


async def test_partial_refund_in_cents():
    gateway, rec = make_gateway(
        [httpx.Response(201, json={"id": 9, "amount": 12.34, "status": "approved"})]
    )
    result = await gateway.refund_charge(
        "5", amount_cents=1234, idempotency_key="refund-1", seller_credential=sealed(gateway)
    )
    assert rec.requests[0].url.path == "/v1/payments/5/refunds"
    assert body_of(rec.requests[0]) == {"amount": 12.34}
    assert result["amount_refunded"] == 1234


def _signature(secret, data_id, request_id, ts):
    manifest = f"id:{data_id};request-id:{request_id};ts:{ts};"
    return hmac.new(secret.encode(), manifest.encode(), hashlib.sha256).hexdigest()


def test_webhook_signature():
    ts = "1765720000000"
    v1 = _signature("whsec", "123456", "req-1", ts)
    header = f"ts={ts},v1={v1}"
    assert verify_webhook_signature("whsec", header, "req-1", "123456")
    assert not verify_webhook_signature("other", header, "req-1", "123456")
    assert not verify_webhook_signature("whsec", header, "req-2", "123456")
    assert not verify_webhook_signature("whsec", f"ts=1765720000001,v1={v1}", "req-1", "123456")
    assert not verify_webhook_signature("whsec", None, "req-1", "123456")
    assert not verify_webhook_signature("", header, "req-1", "123456")


async def test_save_card_reuses_customer_found_by_email():
    card = {
        "id": "card-1",
        "last_four_digits": "6351",
        "expiration_month": 11,
        "expiration_year": 2030,
        "payment_method": {"id": "master"},
        "issuer": {"id": 24},
    }
    gateway, rec = make_gateway(
        [httpx.Response(200, json={"results": [{"id": "cust-9"}]}), httpx.Response(201, json=card)]
    )
    result = await gateway.save_card(
        "tok-1", customer=CUSTOMER, idempotency_key="save-1", seller_credential=sealed(gateway)
    )
    assert result["customer_id"] == "cust-9"
    assert result["card_id"] == "card-1"
    assert result["last_four"] == "6351"
    assert result["brand"] == "master"
    assert result["issuer_id"] == "24"
    assert rec.requests[0].url.path == "/v1/customers/search"
    assert rec.requests[1].url.path == "/v1/customers/cust-9/cards"
    assert body_of(rec.requests[1]) == {"token": "tok-1"}
    assert rec.requests[1].headers["Authorization"].endswith("-seller")


async def test_save_card_creates_customer_when_missing():
    gateway, rec = make_gateway(
        [
            httpx.Response(200, json={"results": []}),
            httpx.Response(201, json={"id": "cust-new"}),
            httpx.Response(201, json={"id": "card-2", "payment_method": {"id": "visa"}}),
        ]
    )
    result = await gateway.save_card(
        "tok-2", customer=CUSTOMER, idempotency_key="save-2", seller_credential=sealed(gateway)
    )
    assert result["customer_id"] == "cust-new"
    create = body_of(rec.requests[1])
    assert create["email"] == "ana@example.com"
    assert create["identification"] == {"type": "CPF", "number": "12345678909"}


async def test_save_card_provider_rejection_is_validation_error():
    gateway, _ = make_gateway([httpx.Response(400, json={"cause": [{"code": "205"}]})])
    result = await gateway.save_card(
        "tok-3",
        customer=CUSTOMER,
        idempotency_key="save-3",
        seller_credential=sealed(gateway),
        customer_id="cust-9",
    )
    assert result["status"] == "error"
    assert result["error_code"] == "VALIDATION_ERROR"


async def test_save_card_rejection_logs_the_refused_call_without_ids(caplog):
    gateway, _ = make_gateway([httpx.Response(400, json={"cause": [{"code": "150"}]})])
    await gateway.save_card(
        "tok-3",
        customer=CUSTOMER,
        idempotency_key="save-3",
        seller_credential=sealed(gateway),
        customer_id="cust-9",
    )
    assert "operation=POST /v1/customers/{id}/cards status=400" in caplog.text
    assert "causes=150" in caplog.text
    assert "cust-9" not in caplog.text


async def test_delete_card_treats_missing_card_as_deleted():
    gateway, rec = make_gateway([httpx.Response(404, json={})])
    result = await gateway.delete_card("cust-9", "card-1", seller_credential=sealed(gateway))
    assert result["success"] is True
    assert rec.requests[0].method == "DELETE"
    assert rec.requests[0].url.path == "/v1/customers/cust-9/cards/card-1"


async def test_delete_card_surfaces_revoked_seller():
    gateway, _ = make_gateway([httpx.Response(401, json={})])
    result = await gateway.delete_card("cust-9", "card-1", seller_credential=sealed(gateway))
    assert result["error_code"] == "SELLER_UNAUTHORIZED"


async def test_charge_with_saved_card_pays_as_customer():
    gateway, rec = make_gateway(
        [httpx.Response(201, json={"id": 1, "status": "approved", "transaction_amount": 10.0})]
    )
    await gateway.create_charge(
        10.0,
        "BRL",
        customer=CUSTOMER,
        payment_method={
            "type": "card",
            "token": "tok-9",
            "payment_method_id": "master",
            "customer_id": "cust-9",
        },
        idempotency_key="pay-1",
        seller_credential=sealed(gateway),
        amount_cents=1000,
    )
    assert body_of(rec.requests[0])["payer"] == {"type": "customer", "id": "cust-9"}


async def test_list_cards_finds_the_customer_by_email():
    gateway, rec = make_gateway([
        httpx.Response(200, json={"results": [{"id": "cust-9", "email": "ana@example.com"}]}),
        httpx.Response(200, json=[{"id": 5, "date_created": "2026-12-23T10:00:00.000-04:00"}]),
    ])
    result = await gateway.list_cards(
        customer={"email": "ana@example.com"}, seller_credential=sealed(gateway))
    assert result["customer_id"] == "cust-9"
    assert result["cards"] == [{"card_id": "5", "created_at": "2026-12-23T10:00:00.000-04:00"}]
    assert rec.requests[1].url.path == "/v1/customers/cust-9/cards"


async def test_list_cards_without_a_customer_is_empty():
    gateway, _ = make_gateway([httpx.Response(200, json={"results": []})])
    result = await gateway.list_cards(
        customer={"email": "ana@example.com"}, seller_credential=sealed(gateway))
    assert result == {"success": True, "customer_id": None, "cards": []}


@pytest.mark.parametrize(
    "token, card, email, fee, expected",
    [
        ("TEST-seller", {}, "buyer_1@testuser.com", 0,
         "seller=998877 seller_token=TEST payer=other application_fee=no"),
        ("APP_USR-seller", {}, "buyer_1@testuser.com", 100,
         "seller=998877 seller_token=APP_USR payer=test_buyer application_fee=yes"),
        ("TEST-seller", {"customer_id": "cus-1"}, "ana@example.com", 0,
         "seller=998877 seller_token=TEST payer=saved_customer application_fee=no"),
    ],
)
async def test_refused_charge_logs_the_accounts_involved(
    caplog, token, card, email, fee, expected
):
    refusal = {"error": "bad_request", "cause": [{"code": 2034}]}
    gateway, _ = make_gateway([httpx.Response(400, json=refusal)])
    result = await gateway.create_charge(
        amount=10.0, currency="BRL", customer={**CUSTOMER, "email": email},
        payment_method={"type": "card", "token": "tok", "payment_method_id": "master", **card},
        idempotency_key="k", application_fee_cents=fee,
        seller_credential=sealed(gateway, access_token=token, user_id=998877),
    )
    assert result["error_code"] == "VALIDATION_ERROR"
    assert expected in caplog.text
    assert email not in caplog.text and f"{token} " not in caplog.text.replace(expected, "")


@pytest.mark.parametrize("status, error, code", [
    (404, "not_found", 2002),  # the customer is gone
    (400, "bad_request", 2010),  # the card is gone
    (400, "bad_request", 2002),  # the cause alone is enough
])
async def test_missing_saved_card_asks_for_the_card_again(status, error, code):
    missing = {"error": error, "cause": [{"code": code}]}
    gateway, _ = make_gateway([httpx.Response(status, json=missing)])
    result = await gateway.create_charge(
        amount=10.0, currency="BRL", customer=CUSTOMER, idempotency_key="k",
        payment_method={"type": "card", "token": "tok", "payment_method_id": "master",
                        "customer_id": "cus-1"},
        seller_credential=sealed(gateway),
    )
    assert result["status"] == "error" and result["error_code"] == "VALIDATION_ERROR"
    assert "enter the card again" in result["message"]


@pytest.mark.parametrize("card, code", [({"customer_id": "cus-1"}, 2034), ({}, 2010)])
async def test_other_refusals_do_not_blame_the_saved_card(card, code):
    refusal = {"error": "bad_request", "cause": [{"code": code}]}
    gateway, _ = make_gateway([httpx.Response(400, json=refusal)])
    result = await gateway.create_charge(
        amount=10.0, currency="BRL", customer=CUSTOMER, idempotency_key="k",
        payment_method={"type": "card", "token": "tok", "payment_method_id": "master", **card},
        seller_credential=sealed(gateway),
    )
    assert result["message"] == "Mercado Pago rejected payment data"


async def test_cancel_charge_cancels_an_unpaid_payment():
    gateway, recorder = make_gateway([httpx.Response(200, json={
        "id": 123, "status": "cancelled", "payment_method_id": "pix"})])
    result = await gateway.cancel_charge("123", seller_credential=sealed(gateway))
    assert result["charge_status"] == "cancelled"
    request = recorder.requests[0]
    assert (request.method, request.url.path) == ("PUT", "/v1/payments/123")
    assert body_of(request) == {"status": "cancelled"}


async def test_cancel_charge_reports_a_payment_that_was_already_paid():
    gateway, _ = make_gateway([
        httpx.Response(400, json={"message": "cannot cancel"}),
        httpx.Response(200, json={"id": 123, "status": "approved", "payment_method_id": "pix"}),
    ])
    result = await gateway.cancel_charge("123", seller_credential=sealed(gateway))
    assert result["charge_status"] == "approved"
