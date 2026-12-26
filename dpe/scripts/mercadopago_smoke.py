#!/usr/bin/env python3
"""Mercado Pago sandbox checks straight against Mercado Pago: no app, backend or deploy.

Charges go through the DPE's own MercadoPagoGateway.create_charge, so the request body
is byte-for-byte what production sends. Mercado Pago's full answer (status_detail,
every cause code *and* description) is printed, which production logs never do.

Steps:
  whoami    GET /users/me with the seller token: who is charging, and is it a test user
  matrix    one card payment per variant below, each with a fresh card token,
            to isolate error 2034 ("Invalid users involved"):
              app        what the app sends (payer email, application fee). The gateway
                         rewrites @testuser.com payers for TEST- tokens, as production does
              no-fee     without application_fee (fee goes to the marketplace owner)
              email      payer email replaced with a non-@testuser.com address
              bare       both changes
  pix       one Pix payment with the app's payer data
  save-card saves each of SAVE_CARDS through MercadoPagoGateway.save_card, printing every
            call, then deletes them (the sandbox customer stays). Opt-in: --only save-card
  saved-pay pays with a typed card, saves it, then pays with the saved card as the app does
            and with one change at a time. Creates sandbox payments and deletes the card.
            Opt-in: --only saved-pay

Credentials (env, never printed):
  MP_SELLER_ACCESS_TOKEN   TEST-... access token of a real (production) seller account: its
                           application -> Credenciais de teste. Mercado Pago documents this
                           setup for the Payments API and says not to substitute a test
                           account's own APP_USR- token (it answers 401, cause 7).
  MP_SELLER_CREDENTIAL     alternative: the sealed credential the backend stores for the
  MP_CREDENTIAL_KEYS         venue (venue_payment_accounts), opened with the DPE keys.
  MP_PUBLIC_KEY            the public key of the same credentials (TEST-...), used to tokenize
                           the card (the app uses GET /bars/{id}/payment-config's).
  MP_APPLICATION_FEE_BPS   fee as production computes it (default 0: no fee at all).
  MP_REWRITE_TEST_BUYER_EMAIL  same override as production (true/false; unset = automatic).
  MP_PAYER_EMAIL           payer email the app sends (default: test buyer 3946426854's).
  MP_EXPECTED_SELLER_ID    optional: refuse a token that belongs to any other account.

Usage (from dpe/):
  MP_SELLER_ACCESS_TOKEN=... MP_PUBLIC_KEY=... MP_APPLICATION_FEE_BPS=... \\
      python scripts/mercadopago_smoke.py [--only whoami,matrix,pix] [--amount 24.73]
  python scripts/mercadopago_smoke.py --offline     # canned answers, no keys, no network

Safety: refuses a real account's production token. A test account's APP_USR- token is only
accepted through MP_SELLER_CREDENTIAL, to reproduce what a connected venue really sends.
Keys and card tokens are never printed; payer data is the fake buyer below.
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import sys
import uuid
from datetime import date
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import httpx
from cryptography.fernet import Fernet

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from dobar_payment.gateways.mercadopago import API_BASE, MercadoPagoGateway  # noqa: E402

# Mercado Pago's Brazil test Mastercard; the holder name picks the outcome (APRO = approved).
TEST_CARD = {"number": "5031433215406351", "cvv": "123", "holder": "APRO"}
# Cards save-card uses, from Mercado Pago's current Brazil guide. The older one above can
# pay but not be saved: 132 "payment method not available for this card" (2026-12-24).
SAVE_CARDS = [("master-3311", "5480832801033311"), ("visa-5682", "4235647728025682")]
# The CPF Mercado Pago's test guides use for Brazilian test buyers.
TEST_CPF = "12345678909"
# The homologation test buyer (user 3946426854), whose address the app sends. A payment names
# its buyer by email; Mercado Pago takes no user id there.
APP_EMAIL = "test_user_1685351084628373342@testuser.com"
CLEAN_EMAIL = "dobar.smoke.buyer@example.com"


# --- transport ----------------------------------------------------------------------

class Recorder(httpx.AsyncBaseTransport):
    """Keeps Mercado Pago's last answer so failures can be printed in full."""

    def __init__(self, inner: httpx.AsyncBaseTransport):
        self.inner = inner
        self.last: Optional[Tuple[int, Any, str]] = None
        self.calls: List[str] = []

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        response = await self.inner.handle_async_request(request)
        await response.aread()
        try:
            body: Any = response.json()
        except ValueError:
            body = response.text[:500]
        self.last = (response.status_code, body, response.headers.get("x-request-id", "-"))
        call = f"{request.method} {request.url.path} -> HTTP {response.status_code}"
        if response.status_code >= 400 and isinstance(body, dict):
            causes = [c for c in body.get("cause") or [] if isinstance(c, dict)]
            call += f" {body.get('message') or '-'}" + "".join(
                f" | {c.get('code')}: {c.get('description')}" for c in causes)
        self.calls.append(call)
        return response


def offline_transport() -> httpx.MockTransport:
    def handle(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        if path == "/users/me":
            return httpx.Response(200, json={"id": 1, "nickname": "TESTOFFLINE", "site_id": "MLB",
                                             "tags": ["normal"]})
        if path == "/v1/payment_methods/search":
            return httpx.Response(200, json={"results": [
                {"id": "master", "payment_type_id": "credit_card", "issuer": {"id": 24}}]})
        if path == "/v1/card_tokens":
            return httpx.Response(201, json={"id": uuid.uuid4().hex})
        if path == "/v1/customers/search":
            return httpx.Response(200, json={"results": []})
        if path == "/v1/customers":
            return httpx.Response(201, json={"id": "1-offline"})
        if path == "/v1/customers/1-offline/cards":
            return httpx.Response(201, json={"id": "9", "last_four_digits": "6351",
                                             "payment_method": {"id": "master"}})
        if path == "/v1/customers/1-offline/cards/9":
            return httpx.Response(200, json={"id": "9", "cardholder": {"name": "APRO"}})
        if path == "/v1/payments":
            body = json.loads(request.content)
            if body.get("application_fee") or body["payer"].get("email", "").endswith("@testuser.com"):
                return httpx.Response(400, json={
                    "message": "Invalid users involved", "error": "bad_request", "status": 400,
                    "cause": [{"code": 2034, "description": "Invalid users involved"}]})
            if body["payment_method_id"] == "pix":
                return httpx.Response(201, json={"id": 2, "status": "pending", "status_detail":
                                                 "pending_waiting_transfer",
                                                 "point_of_interaction": {"transaction_data": {}}})
            return httpx.Response(201, json={"id": 1, "status": "approved",
                                             "status_detail": "accredited"})
        return httpx.Response(404, json={"message": "offline: unknown path"})

    return httpx.MockTransport(handle)


# --- steps --------------------------------------------------------------------------

class Smoke:
    def __init__(self, transport: httpx.AsyncBaseTransport, seller_token: str, public_key: str,
                 fee_bps: int, payer_email: str, amount: float):
        self.recorder = Recorder(transport)
        self.seller_token, self.public_key = seller_token, public_key
        self.fee_bps, self.payer_email, self.amount = fee_bps, payer_email, amount
        key = Fernet.generate_key().decode()  # throwaway: only seals the token for this run
        self.gateway = MercadoPagoGateway(
            {"MP_CLIENT_ID": "smoke", "MP_CLIENT_SECRET": "smoke", "MP_REDIRECT_URI": "https://x",
             "MP_CREDENTIAL_KEYS": key, "MP_APPLICATION_FEE_BPS": str(fee_bps),
             "MP_REWRITE_TEST_BUYER_EMAIL": os.getenv("MP_REWRITE_TEST_BUYER_EMAIL")},
            transport=self.recorder,
        )
        self.credential = self.gateway.seal_credential({"access_token": seller_token})
        self.results: List[Tuple[str, bool, str]] = []

    def _client(self) -> httpx.AsyncClient:
        return httpx.AsyncClient(base_url=API_BASE, timeout=20, transport=self.recorder)

    async def whoami(self) -> Dict[str, Any]:
        async with self._client() as client:
            response = await client.get(
                "/users/me", headers={"Authorization": f"Bearer {self.seller_token}"})
        if response.status_code != 200:
            sys.exit(f"Seller token rejected by /users/me: HTTP {response.status_code}")
        me = response.json()
        tags = me.get("tags") or []
        print(f"seller: id={me.get('id')} nickname={me.get('nickname')} site={me.get('site_id')} "
              f"tags={tags}")
        return me

    async def card_token(self, number: str = TEST_CARD["number"],
                         expiry: Optional[Tuple[int, int]] = None) -> Dict[str, Any]:
        """What the app does: brand from the BIN, then POST /v1/card_tokens with the public key."""
        month, year = expiry or (11, date.today().year + 2)
        async with self._client() as client:
            search = await client.get("/v1/payment_methods/search", params={
                "public_key": self.public_key, "bins": number[:8]})
            methods = [m for m in (search.json().get("results") or [])
                       if m.get("payment_type_id") == "credit_card"]
            if search.status_code != 200 or not methods:
                raise RuntimeError(f"BIN lookup failed: HTTP {search.status_code}")
            response = await client.post("/v1/card_tokens", params={"public_key": self.public_key},
                                         json={
                "card_number": number, "security_code": TEST_CARD["cvv"],
                "expiration_month": month, "expiration_year": year,
                "cardholder": {"name": TEST_CARD["holder"],
                               "identification": {"type": "CPF", "number": TEST_CPF}},
            })
        if response.status_code not in (200, 201) or not response.json().get("id"):
            raise RuntimeError(f"card tokenization failed: HTTP {response.status_code} "
                               f"{json.dumps(response.json())[:400]}")
        method = methods[0]
        return {"token": response.json()["id"], "payment_method_id": method["id"],
                "issuer_id": str((method.get("issuer") or {}).get("id") or "") or None}

    async def charge(self, name: str, payment_method: Dict[str, Any], *, email: str,
                     fee: bool, amount: Optional[float] = None) -> None:
        customer = {"name": "Teste Comprador", "email": email, "document": TEST_CPF}
        kwargs: Dict[str, Any] = {"seller_credential": self.credential,
                                  "order_id": f"smoke-{uuid.uuid4().hex[:8]}"}
        if not fee:
            kwargs["application_fee_cents"] = 0
        self.recorder.last = None
        result = await self.gateway.create_charge(
            amount=amount or self.amount, currency="BRL", customer=customer,
            payment_method=payment_method, idempotency_key=f"smoke-{uuid.uuid4()}", **kwargs)
        status, body, request_id = self.recorder.last or (0, {}, "-")
        mp = body if isinstance(body, dict) else {}
        ok = result.get("status") != "error" and mp.get("status") in ("approved", "pending")
        causes = "; ".join(f"{c.get('code')}: {c.get('description')}"
                           for c in mp.get("cause") or [] if isinstance(c, dict))
        detail = f"HTTP {status} status={mp.get('status')} detail={mp.get('status_detail')}"
        if mp.get("message") or mp.get("error"):
            detail += f" | {mp.get('error') or '-'}: {mp.get('message') or '-'}"
        if causes:
            detail += f" | causes: {causes}"
        self.results.append((name, ok, detail))
        sent_email = self.gateway._payer_email(customer, self.seller_token)
        payer = email if sent_email == email else f"{email} (sent as {sent_email})"
        if payment_method.get("customer_id"):
            payer = "saved customer"
        sent_fee = "yes" if fee and self.fee_bps else "no"
        print(f"\n[{'PASS' if ok else 'FAIL'}] {name}: {detail}\n"
              f"    payer={payer} application_fee={sent_fee} request_id={request_id}")

    async def matrix(self) -> None:
        variants = [("app", self.payer_email, True), ("no-fee", self.payer_email, False),
                    ("email", CLEAN_EMAIL, True), ("bare", CLEAN_EMAIL, False)]
        for name, email, fee in variants:
            try:
                card = await self.card_token()  # tokens are single-use
            except RuntimeError as exc:
                self.results.append((name, False, str(exc)))
                print(f"\n[FAIL] {name}: {exc}")
                continue
            await self.charge(f"card/{name}", {"type": "card", **card}, email=email, fee=fee)

    async def pix(self) -> None:
        await self.charge("pix/app", {"type": "pix"}, email=self.payer_email, fee=True)

    async def save_card(self) -> None:
        """Find or create the buyer once, then save each card through the gateway."""
        customer = {"name": "Teste Comprador", "email": self.payer_email, "document": TEST_CPF}
        self.recorder.calls.clear()
        customer_id, error = await self.gateway._find_or_create_customer(
            self.seller_token, customer, f"smoke-{uuid.uuid4()}")
        print(f"\n[{'FAIL' if error else 'PASS'}] customer "
              f"({self.gateway._customer_email(customer, self.seller_token)})")
        for call in self.recorder.calls:
            print(f"    {call}")
        if error:
            self.results.append(("customer", False, str(error.get("message"))))
            if self.recorder.calls and "POST /v1/customers ->" in self.recorder.calls[-1]:
                await self.diagnose_customer()
            return
        for label, number in SAVE_CARDS:
            await self.save_one_card(f"save/{label}", number, customer, customer_id)

    async def save_one_card(self, name: str, number: str, customer: Dict[str, Any],
                            customer_id: str) -> None:
        try:
            card = await self.card_token(number, (11, 2030))
        except RuntimeError as exc:
            self.results.append((name, False, str(exc)))
            print(f"\n[FAIL] {name}: {exc}")
            return
        self.recorder.calls.clear()
        result = await self.gateway.save_card(
            card["token"], customer=customer, customer_id=customer_id,
            idempotency_key=f"smoke-{uuid.uuid4()}", seller_credential=self.credential)
        ok = bool(result.get("success"))
        outcome = self.recorder.calls[-1] if self.recorder.calls else str(result.get("message"))
        self.results.append((name, ok, "saved" if ok else outcome))
        print(f"\n[{'PASS' if ok else 'FAIL'}] {name} "
              f"(method={card['payment_method_id']} issuer={card['issuer_id']})\n    {outcome}")
        if ok:
            await self.remove_card(customer_id, result["card_id"])

    async def saved_pay(self) -> None:
        """Save a card, then pay with it through the gateway and with one change at a time."""
        customer = {"name": "Teste Comprador", "email": self.payer_email, "document": TEST_CPF}
        customer_id, error = await self.gateway._find_or_create_customer(
            self.seller_token, customer, f"smoke-{uuid.uuid4()}")
        if error:
            self.results.append(("customer", False, str(error.get("message"))))
            return
        label, number = SAVE_CARDS[0]
        try:
            typed = await self.card_token(number, (11, 2030))
            await self.charge(f"typed/{label}", {"type": "card", **typed},
                              email=self.payer_email, fee=True)
            to_save = await self.card_token(number, (11, 2030))
        except RuntimeError as exc:
            self.results.append(("tokenize", False, str(exc)))
            return
        saved = await self.gateway.save_card(
            to_save["token"], customer=customer, customer_id=customer_id,
            idempotency_key=f"smoke-{uuid.uuid4()}", seller_credential=self.credential)
        if not saved.get("success"):
            self.results.append(("save", False, str(saved.get("message"))))
            return
        try:
            await self.pay_variants(customer_id, saved)
        finally:
            await self.remove_card(customer_id, saved["card_id"])

    async def pay_variants(self, customer_id: str, saved: Dict[str, Any]) -> None:
        identification = {"type": "CPF", "number": TEST_CPF}
        holder = {"name": TEST_CARD["holder"], "identification": identification}
        payer = {"type": "customer", "id": customer_id}
        full_payer = {**payer, "identification": identification,
                      "email": self.gateway._customer_email(
                          {"email": self.payer_email}, self.seller_token)}
        headers = {"Authorization": f"Bearer {self.seller_token}"}
        async with self._client() as client:
            card = (await client.get(f"/v1/customers/{customer_id}/cards/{saved['card_id']}",
                                     headers=headers)).json()
            owner = card.get("cardholder") or {}
            print(f"\nsaved card: holder={owner.get('name')!r} "
                  f"has_document={bool((owner.get('identification') or {}).get('number'))} "
                  f"issuer={saved.get('issuer_id')}")
            variants = [
                ("app", None, payer, True, True),
                ("holder", holder, payer, True, True),
                ("payer", None, full_payer, True, True),
                ("no-issuer", None, payer, False, True),
                ("holder+payer", holder, full_payer, True, True),
            ]
            if self.fee_bps:
                variants.append(("no-fee", None, payer, True, False))
            for index, (name, cardholder, sent_payer, issuer, fee) in enumerate(variants):
                # A different amount each time, so none looks like a duplicate.
                amount = round(self.amount + 1 + index, 2)
                token_body: Dict[str, Any] = {"card_id": saved["card_id"],
                                              "security_code": TEST_CARD["cvv"]}
                if cardholder:
                    token_body["cardholder"] = cardholder
                token = await client.post("/v1/card_tokens", json=token_body,
                                          params={"public_key": self.public_key})
                if token.status_code not in (200, 201):
                    self.report_saved(name, token, "token refused")
                    continue
                if name == "app":
                    # The baseline is the gateway's own request, not a copy of it.
                    await self.charge("saved/app", {
                        "type": "card", "token": token.json()["id"],
                        "payment_method_id": saved["brand"], "customer_id": customer_id,
                        "issuer_id": saved.get("issuer_id"),
                    }, email=self.payer_email, fee=True, amount=amount)
                    continue
                token_holder = (token.json().get("cardholder") or {}).get("name")
                body: Dict[str, Any] = {
                    "transaction_amount": amount,
                    "token": token.json()["id"], "payment_method_id": saved["brand"],
                    "installments": 1, "description": "Dobar smoke", "payer": sent_payer,
                    "external_reference": f"smoke-{uuid.uuid4().hex[:8]}",
                }
                if issuer and saved.get("issuer_id"):
                    body["issuer_id"] = saved["issuer_id"]
                fee_cents = self.gateway._application_fee_cents(round(amount * 100), {})
                if fee and fee_cents:
                    body["application_fee"] = round(fee_cents / 100, 2)
                response = await client.post("/v1/payments", json=body, headers={
                    **headers, "X-Idempotency-Key": f"smoke-{uuid.uuid4()}"})
                self.report_saved(name, response, f"token holder={token_holder!r}")

    def report_saved(self, name: str, response: httpx.Response, note: str) -> None:
        body = response.json()
        ok = body.get("status") == "approved"
        causes = "; ".join(f"{c.get('code')}: {c.get('description')}"
                           for c in body.get("cause") or [] if isinstance(c, dict))
        detail = (f"HTTP {response.status_code} status={body.get('status')} "
                  f"detail={body.get('status_detail') or body.get('message')}")
        if causes:
            detail += f" | causes: {causes}"
        self.results.append((f"saved/{name}", ok, detail))
        print(f"\n[{'PASS' if ok else 'FAIL'}] saved/{name}: {detail}\n    {note} "
              f"request_id={response.headers.get('x-request-id', '-')}")

    async def remove_card(self, customer_id: str, card_id: str) -> None:
        removed = await self.gateway.delete_card(
            customer_id, card_id, seller_credential=self.credential)
        if not removed.get("success"):
            self.results.append(("cleanup", False, f"test card not deleted: {removed.get('message')}"))
            print("\n[FAIL] cleanup: the test card could not be deleted")

    async def diagnose_customer(self) -> None:
        """Customer creation refused: is it the address or the CPF? Created ones are deleted."""
        digits = str(uuid.uuid4().int)[:10]
        cpf = {"identification": {"type": "CPF", "number": TEST_CPF}}
        variants = [("example.com, no CPF", {"email": f"smoke.{digits}@example.com"}),
                    ("test_payer, no CPF", {"email": f"test_payer_{digits}@testuser.com"}),
                    ("test_payer + CPF", {"email": f"test_payer_{digits}@testuser.com", **cpf})]
        headers = {"Authorization": f"Bearer {self.seller_token}"}
        print("    customer creation variants:")
        async with self._client() as client:
            for name, body in variants:
                response = await client.post("/v1/customers", json=body, headers={
                    **headers, "X-Idempotency-Key": f"smoke-{uuid.uuid4()}"})
                print(f"      {name}: {self.recorder.calls[-1]}")
                if response.status_code < 400:
                    await client.delete(f"/v1/customers/{response.json()['id']}", headers=headers)


async def run(args: argparse.Namespace) -> int:
    stored_credential = False
    if args.offline:
        transport: httpx.AsyncBaseTransport = offline_transport()
        token, public_key, fee_bps = "TEST-offline", "TEST-offline", 1000
    else:
        transport = httpx.AsyncHTTPTransport()
        token = os.getenv("MP_SELLER_ACCESS_TOKEN", "")
        if not token and os.getenv("MP_SELLER_CREDENTIAL"):
            opener = MercadoPagoGateway({"MP_CREDENTIAL_KEYS": os.getenv("MP_CREDENTIAL_KEYS", "")})
            token = str(opener.open_credential(os.getenv("MP_SELLER_CREDENTIAL"))["access_token"])
            stored_credential = True
        public_key = os.getenv("MP_PUBLIC_KEY", "")
        fee_bps = int(os.getenv("MP_APPLICATION_FEE_BPS") or 0)
        if not token:
            sys.exit("Set MP_SELLER_ACCESS_TOKEN (or MP_SELLER_CREDENTIAL + MP_CREDENTIAL_KEYS).")
        if {"matrix", "save-card", "saved-pay"} & args.only and not public_key:
            sys.exit("Card checks need MP_PUBLIC_KEY (the seller's public key).")

    smoke = Smoke(transport, token, public_key, fee_bps,
                  os.getenv("MP_PAYER_EMAIL") or APP_EMAIL, args.amount)
    me = await smoke.whoami()
    expected = os.getenv("MP_EXPECTED_SELLER_ID")
    if not args.offline and expected and str(me.get("id")) != expected:
        sys.exit(f"Refusing to charge: the token belongs to {me.get('id')}, not {expected}.")
    if not token.startswith("TEST-"):
        if "test_user" not in (me.get("tags") or []):
            sys.exit("Refusing to charge: this is a real account's production token.")
        if not stored_credential:
            sys.exit(
                "This is a test account's own APP_USR- token, which the Payments API refuses "
                "(401, cause 7). Use the TEST- credentials of the real seller account: "
                "Suas integracoes -> application -> Credenciais de teste."
            )
        print("note: this venue is connected with a test account's APP_USR- token; "
              "the Payments API is expected to refuse it. Reconnect it with a real account.")
    print(f"application fee: {fee_bps} bps of R$ {args.amount:.2f}")
    if not ({"matrix", "pix", "save-card", "saved-pay"} & args.only):
        print("\nSeller identified; no payment checks selected.")
    if "matrix" in args.only:
        await smoke.matrix()
    if "pix" in args.only:
        await smoke.pix()
    if "save-card" in args.only:
        await smoke.save_card()
    if "saved-pay" in args.only:
        await smoke.saved_pay()

    print("\nSummary")
    for name, ok, detail in smoke.results:
        print(f"  {'PASS' if ok else 'FAIL'}  {name:12} {detail}")
    return 0 if all(ok for _, ok, _ in smoke.results) else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("--offline", action="store_true", help="canned answers, no keys")
    parser.add_argument("--only", default="whoami,matrix,pix",
                        help="comma list of: whoami,matrix,pix,save-card,saved-pay (whoami always runs)")
    parser.add_argument("--amount", type=float, default=24.73, help="reais, default 24.73")
    args = parser.parse_args()
    args.only = set(args.only.split(","))
    return asyncio.run(run(args))


if __name__ == "__main__":
    sys.exit(main())
