"""Exercise the real vendored SDK request path (serialization, auth, base URL).

Only requests.Session.request is stubbed, so the APIMATIC model serialization
and auth managers run exactly as in production; no network is used.
"""

import base64
import json
import unittest
from unittest.mock import patch

import requests

from dobar_payment.gateways.stone import (
    PAGARME_BASE_URL,
    StonePaymentGateway,
)

CUSTOMER = {
    "name": "Cliente Teste",
    "email": "cliente@example.com",
    "document": "12345678909",
    "type": "individual",
    "document_type": "CPF",
    "phone": "+5531999998888",
    "code": "dobar_user_6",
}

PIX_ORDER = {
    "id": "or_1",
    "code": "42",
    "amount": 1000,
    "currency": "BRL",
    "status": "pending",
    "closed": True,
    "items": [],
    "created_at": "2026-12-04T21:00:00Z",
    "updated_at": "2026-12-04T21:00:00Z",
    "charges": [
        {
            "id": "ch_1",
            "status": "pending",
            "last_transaction": {
                "id": "tran_1",
                "status": "waiting_payment",
                "transaction_type": "pix",
                "qr_code": "00020101",
                "qr_code_url": "https://example.com/qr.png",
                "expires_at": "2026-12-04T22:00:00Z",
            },
        }
    ],
}


class _Transport:
    """Returns the given bodies in order, repeating the last one."""

    def __init__(self, status: int, *bodies: dict):
        self.status, self.bodies, self.calls = status, list(bodies), []

    def __call__(self, session, method, url, **kwargs):
        self.calls.append({"method": method, "url": url, **kwargs})
        body = self.bodies[min(len(self.calls), len(self.bodies)) - 1]
        response = requests.models.Response()
        response.status_code = self.status
        response._content = json.dumps(body).encode()
        response.headers["Content-Type"] = "application/json"
        response.url = url
        response.request = requests.Request(method, url).prepare()
        return response


def _stub(transport: _Transport):
    def request(session, method, url, **kwargs):
        return transport(session, method, url, **kwargs)

    return patch.object(requests.Session, "request", request)


class TestStoneSdkTransport(unittest.IsolatedAsyncioTestCase):
    def _gateway(self, key: str, env: dict | None = None) -> StonePaymentGateway:
        with patch.dict("os.environ", {"PAGARME_PASSWORD": "", **(env or {})}, clear=False):
            return StonePaymentGateway({"PAGARME_USERNAME": key})

    async def _charge(self, gateway, transport, payment_method):
        with _stub(transport):
            return await gateway.create_charge(
                10.0, "BRL", customer=CUSTOMER, payment_method=payment_method,
                amount_cents=1000, order_id="42", idempotency_key="idem-1",
            )

    async def test_pix_without_address_reaches_provider_with_documented_auth(self):
        transport = _Transport(200, PIX_ORDER)
        result = await self._charge(
            self._gateway("sk_test_abc"), transport, {"type": "pix", "expires_in": 900}
        )

        self.assertEqual(result["status"], "pending")
        self.assertEqual(result["pix_copia_e_cola"], "00020101")
        call = transport.calls[0]
        self.assertEqual(call["url"], f"{PAGARME_BASE_URL}/orders")
        auth = call["headers"]["Authorization"].split()[1]
        self.assertEqual(base64.b64decode(auth).decode(), "sk_test_abc:")
        body = json.loads(call["data"])
        self.assertNotIn("address", body["customer"])
        self.assertEqual(body["payments"][0]["amount"], 1000)
        # Pagar.me rejects card charges (412) when the order item has no code.
        self.assertEqual(body["items"][0]["code"], "42")

    async def test_saved_card_charge_omits_inline_customer(self):
        transport = _Transport(
            200,
            {"data": [], "paging": {}},  # customer lookup by code: none yet
            {"id": "cus_1", "name": "Cliente Teste", "email": "cliente@example.com"},
            {**PIX_ORDER, "charges": []},
        )
        gateway = self._gateway("sk_test_abc")
        with _stub(transport):
            result = await gateway.create_charge(
                10.0, "BRL", customer=CUSTOMER,
                payment_method={"type": "credit_card", "card_id": "card_1"},
                amount_cents=1000, order_id="42",
            )
        self.assertEqual(len(transport.calls), 3, result)
        order_body = json.loads(transport.calls[-1]["data"])
        self.assertEqual(order_body["customer_id"], "cus_1")
        self.assertNotIn("customer", order_body)
        self.assertEqual(order_body["payments"][0]["credit_card"]["card_id"], "card_1")

    async def test_test_and_live_keys_share_the_orders_host(self):
        # sdx-api.pagar.me has no /orders route (404), so both key types use api.pagar.me.
        for key in ("sk_test_abc", "sk_live_abc"):
            transport = _Transport(200, PIX_ORDER)
            await self._charge(self._gateway(key), transport, {"type": "pix"})
            self.assertEqual(transport.calls[0]["url"], "https://api.pagar.me/core/v5/orders")

    async def test_base_url_override(self):
        transport = _Transport(200, PIX_ORDER)
        gateway = self._gateway("sk_test_abc", {"PAGARME_BASE_URL": "https://example.test/core/v5/"})
        await self._charge(gateway, transport, {"type": "pix"})
        self.assertEqual(transport.calls[0]["url"], "https://example.test/core/v5/orders")

    async def test_provider_validation_error_is_mapped(self):
        transport = _Transport(422, {"message": "The request is invalid.", "errors": {}})
        result = await self._charge(self._gateway("sk_test_abc"), transport, {"type": "pix"})
        self.assertEqual(result["error_code"], "VALIDATION_ERROR")

    async def test_unauthorized_logs_credential_shape_without_secret(self):
        transport = _Transport(401, {"message": "Authorization has been denied for this request."})
        gateway = self._gateway("sk_test_supersecretvalue", {"PAGARME_PASSWORD": "oops"})
        with self.assertLogs("dobar_payment.gateways.stone", "WARNING") as logs:
            with patch.dict("os.environ", {"PAGARME_PASSWORD": "oops"}):
                await self._charge(gateway, transport, {"type": "pix"})
        line = "\n".join(logs.output)
        self.assertIn("status=401", line)
        self.assertIn("password_set=True", line)
        self.assertNotIn("supersecretvalue", line)
        self.assertNotIn("oops", line)

    async def test_get_order_rereads_provider_state_for_webhooks(self):
        body = {
            **PIX_ORDER,
            "status": "paid",
            "metadata": {"order_id": "42", "dpe_payment_id": "pay_1"},
            "charges": [{**PIX_ORDER["charges"][0], "status": "paid"}],
        }
        transport = _Transport(200, body)
        with _stub(transport):
            result = await self._gateway("sk_test_abc").get_order("or_1")
        self.assertEqual(transport.calls[0]["method"], "GET")
        self.assertTrue(transport.calls[0]["url"].endswith("/orders/or_1"))
        self.assertEqual(result["status"], "succeeded")
        self.assertEqual(result["order_code"], "42")
        self.assertEqual(result["amount"], 1000)
        self.assertEqual(result["charge_ids"], ["ch_1"])
        self.assertEqual(result["metadata"], {"order_id": "42", "dpe_payment_id": "pay_1"})

    async def test_pix_response_dates_are_native_datetimes(self):
        # The SDK returns RFC3339DateTime wrappers; the DPE response model needs datetimes.
        from datetime import datetime

        transport = _Transport(200, PIX_ORDER)
        result = await self._charge(self._gateway("sk_test_abc"), transport, {"type": "pix"})
        self.assertIsInstance(result["pix_expires_at"], datetime)
        self.assertIsInstance(result["created_at"], datetime)

    async def test_pix_always_sends_an_expiry(self):
        # Pagar.me answers 422 on payments[0].pix.expires_at when none is sent.
        cases = [
            ({}, {}, {"expires_in": 3600}),
            ({}, {"PAGARME_PIX_EXPIRES_IN": "1800"}, {"expires_in": 1800}),
            ({}, {"PAGARME_PIX_EXPIRES_IN": "5"}, {"expires_in": 3600}),
            ({"expires_in": 900}, {"PAGARME_PIX_EXPIRES_IN": "1800"}, {"expires_in": 900}),
        ]
        for extra, env, expected in cases:
            transport = _Transport(200, PIX_ORDER)
            with patch.dict("os.environ", env):
                await self._charge(
                    self._gateway("sk_test_abc"), transport, {"type": "pix", **extra}
                )
            pix = json.loads(transport.calls[0]["data"])["payments"][0]["pix"]
            self.assertEqual(pix, expected)

    async def test_customer_without_phone_omits_phones(self):
        transport = _Transport(200, PIX_ORDER)
        customer = {k: v for k, v in CUSTOMER.items() if k != "phone"}
        with _stub(transport):
            await self._gateway("sk_test_abc").create_charge(
                10.0, "BRL", customer=customer, payment_method={"type": "pix"},
                amount_cents=1000, order_id="42",
            )
        self.assertNotIn("phones", json.loads(transport.calls[0]["data"])["customer"])

    async def test_validation_reason_logs_field_paths_without_provider_text(self):
        transport = _Transport(422, {
            "message": "The request is invalid for cliente@example.com.",
            "errors": {
                "order.customer.document": ["The document 123.456.789-09 is invalid"],
                "order.customer.phones.mobile_phone": ["Phone (31) 99999-8888 is required"],
                "order.customer.email": ["cliente@example.com must be valid"],
                "bad key 123.456.789-09": ["whatever"],
            },
        })
        with self.assertLogs("dobar_payment.gateways.stone", "WARNING") as logs:
            await self._charge(self._gateway("sk_test_abc"), transport, {"type": "pix"})
        line = "\n".join(logs.output)
        self.assertIn("order.customer.document=invalid", line)
        self.assertIn("order.customer.phones.mobile_phone=required", line)
        self.assertIn("<unsafe_field>=other", line)
        for leaked in ("123.456", "789-09", "99999", "8888", "cliente", "example.com"):
            self.assertNotIn(leaked, line)


if __name__ == "__main__":
    unittest.main()
