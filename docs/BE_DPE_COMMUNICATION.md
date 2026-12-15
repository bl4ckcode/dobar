# Backend ↔ payment engine communication

Last updated: 2026-12-13

Rolling handoff: one latest update per sender. Git and Linear own history. Local tests are separate from deployment, provider sandbox and settlement evidence.

## Contract references

- [BE client](../be/app/payment/dpe_client.py), [order payments](../be/app/payment/order_payments.py), [BE schemas](../be/app/payment/schemas.py), [DPE schemas](../dpe/dobar_payment/api/schemas.py), [DPE routes](../dpe/dobar_payment/api/routes.py), [PagarMe adapter](../dpe/dobar_payment/gateways/stone.py).
- BE owns authorization/pricing/entitlements; DPE owns provider interaction. HTTP DPE amounts remain integer `amount_cents`, converted once from BE currency units using decimal arithmetic. Internal calls require `X-Service-Auth`; preserve request and idempotency correlation.
- Intent: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md). Other [open findings](AGENT_CONTEXT.md) remain unresolved.

## Latest backend update

- Date: 2026-12-13. Scope: [C08](../.specs/mvp-v0.1/C08-card-checkout.md) billing address (C08-AC06/AC07). `POST /me/cards` accepts an optional `billing_address` (`zip_code` 8 digits, `street`, `number`, optional `complement`, `neighborhood`, `city`, `state` UF, `country` `BR`; [schema](../be/app/payment/schemas.py)). BE validates it and sends DPE `POST /cards` the DPE shape `billing_address: {line_1 "number, street, neighborhood", line_2, zip_code, city, state, country}` only when present. BE does not store the address and never logs it; it stays on the provider card. Cards saved without it keep working with older clients but may be rejected by Pagar.me until completed (C08-AC08 prompt is not built).
- Carried forward: shared order charging validates ownership, canonical amount/venue/BRL and persisted customer name/email/CPF before `/payments/charge`, with stable attempt keys, retrying unknown outcomes on the same attempt; checkout rounds `discount` and `total` to cents and adds no tax. Charge methods carry `card_id` for saved cards or fresh `token`. Confirmation is provider-backed and idempotent; paid never regresses.
- Action: release DPE before BE and FE through CI/CD. Evidence: [card tests](../be/tests/test_cards.py) (inspected; BE suite not run locally). No provider sandbox, deployment or settlement claimed.
- Carried forward ([C11](../.specs/mvp-v0.1/C11-order-tracking.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md)): paid orders confirm once, from the charge result or the webhook.

## Latest DPE update

- Date: 2026-12-13. Scope: saved-card billing address. `POST /cards` accepts optional `billing_address` ([schema](../dpe/dobar_payment/api/schemas.py), same fields as `CustomerAddressAPI`) and [PagarMe adapter](../dpe/dobar_payment/gateways/stone.py) sets it as the provider card's `billing_address`; it is omitted entirely when absent or without `line_1`/`zip_code`. This addresses the sandbox rejection `validation_error | billing | "value" is required` seen on a saved-card charge (dashboard report, not reproduced by a check).
- Failed Pagar.me charges now log status and return codes only (`order_status`, `charge_status`, `transaction_status`, `acquirer_return_code`, `gateway_code`, error count, antifraud status), never provider text or customer data.
- Carried forward: `/cards` exchanges a short-lived `token_` through the real provider customer/card APIs and returns `card_id` and masked metadata; HTTP amounts stay exact integer cents; provider idempotency is forwarded; request logging does not expose bodies. Process-local DPE storage remains a limitation. Standalone `/pix/generate` is unchanged; Pix needs Pagar.me account enablement.
- Evidence: [adapter and API tests](../dpe/tests/test_checkout_recovery.py) pass locally (243). Not tested against Pagar.me after this change.
