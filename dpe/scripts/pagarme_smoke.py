#!/usr/bin/env python3
"""Pagar.me smoke test through the real DPE app, no Flutter or deploy needed.

Runs the DPE FastAPI app in-process (route -> StonePaymentGateway -> vendored SDK ->
Pagar.me) and exercises the same calls the backend makes:

  pix    POST /payments/charge  (Pix)
  card   POST /payments/charge  (card, fresh provider token)
  saved  POST /cards, then POST /payments/charge (saved card_id)

Usage (from dpe/):
  PAGARME_USERNAME=sk_test_...  PAGARME_PUBLIC_KEY=pk_test_...  \
      python scripts/pagarme_smoke.py [--only pix,card,saved] [--verbose]
  python scripts/pagarme_smoke.py --offline          # canned responses, no key, no network

Safety: online runs refuse any key that is not a sk_test_ key, so this can never create
a live charge. Output never prints keys, tokens or full customer data; the script's own
tracebacks are shown because they are the point of the tool.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import uuid
from pathlib import Path
from typing import Any, Callable, Dict, List, Tuple

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

TOKENS_URL = "https://api.pagar.me/core/v5/tokens"
TEST_CARD = {"number": "4000000000000010", "holder_name": "Dobar Smoke", "cvv": "123"}  # approved
# Valid test CPF (checksum-correct, not a real person's).
CUSTOMER = {
    "name": "Dobar Smoke Test",
    "email": "smoke.test@example.com",
    "document": "52998224725",
    "type": "individual",
    "phone": "+5531999998888",
}
AMOUNT_CENTS = 1930


# --- offline stub -----------------------------------------------------------------

def _card_tx() -> Dict[str, Any]:
    return {
        "id": "tran_offline", "status": "captured", "transaction_type": "credit_card",
        "acquirer_message": "Simulator|Transação aprovada com sucesso",
        "acquirer_return_code": "0000", "installments": 1,
        "card": {"id": "card_offline", "brand": "Visa", "last_four_digits": "0010",
                 "exp_month": 12, "exp_year": 2030, "status": "active"},
    }


def _offline_response(method: str, url: str, body: Any) -> Tuple[int, Dict[str, Any]]:
    path = url.split("/core/v5", 1)[-1].split("?")[0]
    if path == "/tokens":
        return 200, {"id": "token_offline", "type": "card"}
    if path == "/customers" and method == "GET":
        return 200, {"data": [], "paging": {"total": 0}}
    if path == "/customers" and method == "POST":
        return 200, {"id": "cus_offline", "name": CUSTOMER["name"], "email": CUSTOMER["email"]}
    if path.endswith("/cards") and method == "POST":
        return 200, {"id": "card_offline", "brand": "Visa", "last_four_digits": "0010",
                     "exp_month": 12, "exp_year": 2030, "status": "active"}
    if path == "/orders" and method == "POST":
        pay = json.loads(body)["payments"][0]
        if pay["payment_method"] == "pix":
            tx: Dict[str, Any] = {
                "id": "tran_offline", "status": "waiting_payment", "transaction_type": "pix",
                "qr_code": "00020101021226offline", "qr_code_url": "https://example.test/qr.png",
                "expires_at": "2026-12-06T22:00:00Z",
            }
            charge_status = "pending"
        else:
            tx, charge_status = _card_tx(), "paid"
        return 200, {
            "id": "or_offline", "code": "1", "amount": AMOUNT_CENTS, "currency": "BRL",
            "status": "paid" if charge_status == "paid" else "pending", "closed": True,
            "items": [], "created_at": "2026-12-06T21:00:00Z", "updated_at": "2026-12-06T21:00:00Z",
            "charges": [{"id": "ch_offline", "status": charge_status, "amount": AMOUNT_CENTS,
                         "payment_method": pay["payment_method"], "last_transaction": tx}],
        }
    return 404, {"message": f"offline stub has no route for {method} {path}"}


def install_offline_stub() -> None:
    import requests

    def fake(self, method, url, **kw):
        status, payload = _offline_response(method, url, kw.get("data") or "{}")
        response = requests.models.Response()
        response.status_code = status
        response._content = json.dumps(payload).encode()
        response.headers["Content-Type"] = "application/json"
        response.url = url
        response.request = requests.Request(method, url).prepare()
        return response

    requests.Session.request = fake


# --- steps --------------------------------------------------------------------------

def tokenize_test_card(public_key: str) -> str:
    """Provider-side tokenization, exactly what the Flutter app does with the public key."""
    import requests

    now_year = __import__("datetime").date.today().year
    response = requests.post(
        TOKENS_URL,
        params={"appId": public_key},
        json={"type": "card", "card": {**TEST_CARD, "exp_month": 12, "exp_year": now_year + 2}},
        timeout=20,
    )
    if response.status_code != 200 or not str(response.json().get("id", "")).startswith("token_"):
        raise RuntimeError(f"tokenization failed: HTTP {response.status_code}")
    return response.json()["id"]


def explain_charge(secret: str, charge_id: str) -> None:
    """Print why Pagar.me failed a charge (gateway_response / acquirer / antifraud).

    Reads the charge straight from Pagar.me. Safe to print: this script only ever sends
    the fake customer above. Production code never logs this text (it can echo PII).
    """
    import requests

    response = requests.get(
        f"https://api.pagar.me/core/v5/charges/{charge_id}", auth=(secret, ""), timeout=20
    )
    if response.status_code != 200:
        print(f"    could not read charge {charge_id}: HTTP {response.status_code}")
        return
    charge = response.json()
    tx = charge.get("last_transaction") or {}
    print(f"    why: charge.status={charge.get('status')} tx.status={tx.get('status')} "
          f"tx.type={tx.get('transaction_type')}")
    for key in ("gateway_response", "acquirer_message", "acquirer_return_code",
                "acquirer_name", "antifraud_response"):
        if tx.get(key):
            print(f"    {key}: {json.dumps(tx[key], ensure_ascii=False)[:600]}")
    if not tx:
        print("    no last_transaction on the charge (refused before reaching an acquirer)")
    print(f"    customer: {json.dumps({k: bool(v) for k, v in (charge.get('customer') or {}).items() if k in ('address', 'phones', 'document')})}")


def redact(payload: Any) -> Any:
    if isinstance(payload, dict):
        out = {}
        for key, value in payload.items():
            if key in ("pix_qr_code", "pix_copia_e_cola") and isinstance(value, str):
                out[key] = value[:18] + "..." if len(value) > 18 else value
            else:
                out[key] = redact(value)
        return out
    return payload


class Runner:
    def __init__(self, client: Any, get_token: Callable[[], str], verbose: bool,
                 secret: str = ""):
        self.client, self.get_token, self.verbose = client, get_token, verbose
        self.secret = secret
        self.results: List[Tuple[str, bool, str]] = []

    def _charge(self, payment_method: Dict[str, Any]) -> Any:
        return self.client.post("/payments/charge", json={
            "order_id": f"smoke-{uuid.uuid4().hex[:8]}",
            "user_id": "smoke-user",
            "bar_id": "smoke-bar",
            "amount_cents": AMOUNT_CENTS,
            "currency": "BRL",
            "country": "BR",
            "payment_method": payment_method,
            "customer_info": CUSTOMER,
            "idempotency_key": f"smoke-{uuid.uuid4()}",
        })

    def record(self, name: str, ok: bool, detail: str, response: Any = None) -> None:
        self.results.append((name, ok, detail))
        print(f"\n[{'PASS' if ok else 'FAIL'}] {name}: {detail}")
        if not ok and self.secret and response is not None:
            try:
                charge_id = response.json().get("gateway_id")
            except ValueError:
                charge_id = None
            if charge_id and charge_id.startswith("ch_"):
                explain_charge(self.secret, charge_id)
        if response is not None and (self.verbose or not ok):
            try:
                print(json.dumps(redact(response.json()), indent=2, default=str))
            except ValueError:
                print(response.text[:500])

    def pix(self) -> None:
        response = self._charge({"type": "pix"})
        body = response.json() if response.status_code == 200 else {}
        ok = response.status_code == 200 and bool(body.get("pix_copia_e_cola"))
        self.record("pix", ok, f"HTTP {response.status_code}, status={body.get('status')}, "
                    f"copia_e_cola={'yes' if body.get('pix_copia_e_cola') else 'no'}, "
                    f"expires={body.get('pix_expires_at')}", response)

    def card(self) -> None:
        response = self._charge({"type": "card", "token": self.get_token()})
        body = response.json() if response.status_code == 200 else {}
        ok = response.status_code == 200 and body.get("status") == "succeeded"
        self.record("card (token)", ok, f"HTTP {response.status_code}, status={body.get('status')}, "
                    f"last4={body.get('card_last_four')}", response)

    def saved(self) -> None:
        saved = self.client.post("/cards", json={
            "user_id": "smoke-user", "token": self.get_token(), "customer_info": CUSTOMER,
            "idempotency_key": f"smoke-card-{uuid.uuid4()}",
        })
        card_id = saved.json().get("card_id") if saved.status_code == 200 else None
        self.record("save card", bool(card_id), f"HTTP {saved.status_code}, "
                    f"card_id={'yes' if card_id else 'no'}", saved)
        if not card_id:
            return
        response = self._charge({"type": "card", "card_id": card_id})
        body = response.json() if response.status_code == 200 else {}
        ok = response.status_code == 200 and body.get("status") == "succeeded"
        self.record("charge saved card", ok, f"HTTP {response.status_code}, "
                    f"status={body.get('status')}", response)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("--offline", action="store_true", help="canned Pagar.me responses, no key")
    parser.add_argument("--only", default="pix,card,saved", help="comma list of: pix,card,saved")
    parser.add_argument("--verbose", action="store_true", help="print every response")
    args = parser.parse_args()

    if args.offline:
        os.environ.setdefault("PAGARME_USERNAME", "sk_test_offline")
        install_offline_stub()
        public_key = "pk_test_offline"
    else:
        secret = os.getenv("PAGARME_USERNAME") or os.getenv("PAGARME_SECRET_KEY") or ""
        public_key = os.getenv("PAGARME_PUBLIC_KEY", "")
        if not secret.startswith("sk_test_"):
            sys.exit("Refusing to run: PAGARME_USERNAME must be a sk_test_ key (never a live key).")
        if not public_key.startswith("pk_test_") and {"card", "saved"} & set(args.only.split(",")):
            sys.exit("card/saved steps need PAGARME_PUBLIC_KEY=pk_test_... (or use --only pix).")
        os.environ["PAGARME_USERNAME"] = secret

    from fastapi.testclient import TestClient

    from dobar_payment.api.app import create_app
    from dobar_payment.gateways.stone import StonePaymentGateway

    # Show the real traceback for failures the app deliberately reduces to a type name.
    for name in ("dobar.payment.api", "dobar_payment.gateways.stone"):
        target = logging.getLogger(name)
        original = target.error
        target.error = lambda msg, *a, _o=original, **k: _o(msg, *a, exc_info=True, **k)
    logging.basicConfig(level=logging.WARNING, format="  dpe-log %(levelname)s %(name)s: %(message)s")

    gateway = StonePaymentGateway({"PAGARME_USERNAME": os.environ["PAGARME_USERNAME"]})
    if not gateway.is_configured:
        sys.exit("Pagar.me gateway is not configured")
    client = TestClient(create_app(enable_auth=False, gateways={"stone": gateway}))
    tokenizer = (lambda: "token_offline") if args.offline else (lambda: tokenize_test_card(public_key))
    runner = Runner(client, tokenizer, args.verbose, "" if args.offline else os.environ["PAGARME_USERNAME"])

    steps = {"pix": runner.pix, "card": runner.card, "saved": runner.saved}
    wanted = [s.strip() for s in args.only.split(",") if s.strip()]
    unknown = [s for s in wanted if s not in steps]
    if unknown:
        sys.exit(f"unknown step(s): {', '.join(unknown)}")
    print(f"mode={'offline' if args.offline else 'pagar.me test environment'} steps={wanted}")
    for step in wanted:
        steps[step]()

    failed = [name for name, ok, _ in runner.results if not ok]
    print(f"\n{len(runner.results) - len(failed)}/{len(runner.results)} passed"
          + (f"; failed: {', '.join(failed)}" if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
