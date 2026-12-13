---
name: dobar-pagarme
description: Integrate, diagnose, and homologate Pagar.me (Core API v5) in the Dobar payment engine — credentials and environments, vendored SDK pitfalls, Pix/card orders, hosted Checkout links, and webhooks feeding order confirmation and push notifications.
metadata:
  owner: payments
---

# dobar-pagarme

Provider-specific companion to [dobar-payments](../dobar-payments/SKILL.md). Use it for any change, incident, or homologation step that touches Pagar.me. Follow dobar-payments for boundary rules (integer cents, idempotency, verified webhooks, no PAN/CVV in services or logs) and the DPE checks.

## Inputs and context

Read the [DPE instructions](../../../dpe/AGENTS.md), [BE/DPE contract](../../../docs/BE_DPE_COMMUNICATION.md), and the gateway [`stone.py`](../../../dpe/dobar_payment/gateways/stone.py). Official Pagar.me agent context, retrieved verbatim, is in `references/`:

- [llms-context.md](references/llms-context.md): environments, auth, charge models.
- [checkout-order-skill.md](references/checkout-order-skill.md): one-off hosted Checkout (`POST /paymentlinks`, `type: "order"`), test cards, and the production checklist.
- [webhooks-guide.md](references/webhooks-guide.md) and [webhook-events.md](references/webhook-events.md): the webhook object and its events.

Re-fetch from `https://docs.pagar.me/llms.txt` before you change provider assumptions. If the docs have moved on, refresh the reference file; never edit it by hand.

## Provider facts

| Topic | Rule |
| --- | --- |
| Core API v5 (`/orders`, `/customers`, ...) | `https://api.pagar.me/core/v5` for **both** `sk_test_...` and `sk_live_...` keys |
| Hosted Checkout (`/paymentlinks`) | The Checkout skill lists `https://sdx-api.pagar.me/core/v5` for test. That host has no `/orders` route (404 `no Route matched`); verified 2026-12-05 |
| Auth | HTTP Basic: secret key as the username, **empty password** (`base64("sk_...:")`) |
| Amounts | Integer cents (R$100,00 = `10000`) |
| Direct REST calls | Send `User-Agent: pagarme-skill-generated/1.0` (the Checkout skill requires it) |
| Test cards | `4000000000000010` approves, `4000000000000028` declines; any CVV, any future expiry |

## How Dobar calls Pagar.me today

Flutter → BE `POST /payments/v2/charge/{order_id}` ([order_payments.py](../../../be/app/payment/order_payments.py)) → DPE `POST /payments/charge` → `StonePaymentGateway.create_charge` → Core v5 `POST /orders` (closed order with one payment), using the vendored APIMATIC SDK.

- Secret key: `PAGARME_USERNAME` (`PAGARME_SECRET_KEY` and `PAGARME_API_KEY` are accepted aliases). `PAGARME_PASSWORD` stays empty or unset. Names like `PAGAR_ME_*` or `PAGAR_API_KEY` are **not read**.
- The host is always `api.pagar.me`; the key decides test vs live. `PAGARME_BASE_URL` overrides it. At startup the DPE logs `Pagar.me client configured: base=... key=test|live|unrecognized`, and each provider error logs `status=` and `base=`.
- `PAGARME_ACCOUNT_TYPE=psp` requires a customer address and phone plus a saved card (`card_id`).
- Hosted Checkout (`/paymentlinks`) is **not** implemented in Dobar. It is documented provider capability only; add it only through a spec.

## Vendored SDK pitfalls (do not modify `pagarme_sdk/`)

1. **`None` breaks serialization.** In the generated models, a field that defaults to `None` is required, and the SDK raises `ValueError("The value for <field> can not be None")` *before any HTTP call*. Absent optional fields must be `APIHelper.SKIP`. Every SDK call goes through `StonePaymentGateway._run_sync`, which applies `_sdk_omit_none`; keep new calls on that path.
2. **An empty password produces no auth header.** The SDK's `BasicAuth` emits `Authorization` only when the password is truthy, which surfaces as `AuthValidationException`. `_get_pagarme_client` installs a `HeaderAuth` manager with the documented `sk_...:` header.
3. **Hardcoded host.** The SDK pins `api.pagar.me`, which is correct for `/orders`. `_get_pagarme_client` still routes it through `client.config.environments` so `PAGARME_BASE_URL` can override it. Do not point the Orders API at sdx-api.
4. Mocks of `_client` skip all three. [test_stone_sdk_transport.py](../../../dpe/tests/gateways/test_stone_sdk_transport.py) stubs only `requests.Session.request`. Extend it for new SDK calls.

## Diagnosing DPE errors

| DPE log / response | Meaning | Action |
| --- | --- | --- |
| `Payment failed (ValidationError)`, then 502 | The DPE could not build its response model (an SDK value such as `RFC3339DateTime` is not a native type) after Pagar.me accepted the charge | Run `scripts/pagarme_smoke.py`; convert the value at the gateway boundary |
| `PagarMe charge failed (ValueError)`, then 502 | SDK serialization rejected a `None` field; no request was sent | Route the call through `_run_sync` and reproduce with the transport test |
| `PagarMe charge failed (AuthValidationException)` | No auth header was built | Check the key is present and the client was built by `_get_pagarme_client` |
| `PagarMe API error status=401` → `GATEWAY_UNAVAILABLE` | Wrong or revoked key | Compare the startup `key=` line with the dashboard key |
| `PagarMe API error status=404` | Wrong host or path; `sdx-api` has no `/orders` | Check `base=` is `https://api.pagar.me/core/v5` and `PAGARME_BASE_URL` is unset |
| `status=400/422` → `VALIDATION_ERROR` | Pagar.me rejected the payload (document, phone, address) | Read the `PagarMe rejection reason:` line (`field.path=invalid\|required\|not_enabled\|other`). It never contains provider text; never log the body (it contains PII) |
| `ERR_NOT_CONFIGURED` / gateway missing | No accepted secret name is set | Set `PAGARME_USERNAME` in Fly secrets for the DPE app |

Log exception types and status codes only. SDK exception messages and provider bodies include customer data.

## Webhooks → order confirmation → push

- Subscribe to the events Dobar acts on: `order.paid`, `order.payment_failed`, `order.canceled`, `charge.paid`, `charge.payment_failed`, `charge.refunded`, `charge.chargedback`, plus `checkout.*` if Checkout links are ever adopted. The payload is the webhook object (`id` `hook_...`, the event name, `data`, `account`). The reference names the event field `event`; confirm the delivered key against a sandbox delivery before parsing it. Use `id` as the dedupe key.
- **Authenticity:** the public v5 docs do not document a signature header. The current DPE `PagarmeWebhookValidator` expects `x-hub-signature` HMAC-SHA256, which does not match what the docs show. Before relying on it, confirm what the dashboard actually sends (secret, basic auth on the URL, or nothing) using a sandbox delivery. In every case, treat the body as a hint: fetch `GET /orders/{id}` or `GET /charges/{id}` with our key and act on that state.
- Pagar.me retries failed deliveries and exposes list/resend endpoints. Handlers must be idempotent and tolerate out-of-order events (never downgrade `paid`).
- Flow: Pagar.me → DPE webhook route (verify, re-fetch, normalize) → authenticated BE callback (`BARZ_BACKEND_URL`) → order/payment state transition → the existing BE push path ([push_notifications.py](../../../be/app/bars_and_restaurants/services/push_notifications.py), [push_worker.py](../../../be/app/push_worker.py)). Push follows the persisted state change; it never follows the raw webhook.

## Boundaries, checks, and evidence

- **Debug without Flutter or a deploy:** from `dpe`, `PAGARME_USERNAME=sk_test_... PAGARME_PUBLIC_KEY=pk_test_... python scripts/pagarme_smoke.py` runs the real DPE app (route → gateway → SDK → Pagar.me test environment) for Pix, token card, and save + charge saved card, with full tracebacks. It refuses non-`sk_test_` keys. `--offline` uses canned responses (no key, no network) and is a quick check that the DPE can build its response; it is not evidence that Pagar.me accepts the payload.

- From `dpe`: `pytest tests/gateways`, the full `pytest`, `ruff check`, and `mypy dobar_payment/` on changed modules. Deterministic tests use no network.
- Sandbox homologation uses `sk_test_` keys only. Record the order/charge IDs (`or_...`, `ch_...`) as evidence, never keys or customer data. Without credentials the step is blocked, not passed.
- Live keys, real charges, refunds, dashboard webhook changes, and deploys need explicit authorization. Deploy only through GitHub Actions.
- When you change the BE/DPE boundary, hand off with [dobar-communication-docs](../dobar-communication-docs/SKILL.md).
