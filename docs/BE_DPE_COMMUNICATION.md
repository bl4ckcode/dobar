# Backend ↔ payment engine communication

Last updated: 2026-12-30

Rolling handoff: one latest update per sender. Git and Linear own history. Local tests are separate from deployment, provider sandbox and settlement evidence.

## Contract references

- [BE client](../be/app/payment/dpe_client.py), [order payments](../be/app/payment/order_payments.py), [BE schemas](../be/app/payment/schemas.py), [DPE schemas](../dpe/dobar_payment/api/schemas.py), [DPE routes](../dpe/dobar_payment/api/routes.py), [PagarMe adapter](../dpe/dobar_payment/gateways/stone.py).
- BE owns authorization/pricing/entitlements; DPE owns provider interaction. HTTP DPE amounts remain integer `amount_cents`, converted once from BE currency units using decimal arithmetic. Internal calls require `X-Service-Auth`; preserve request and idempotency correlation.
- Intent: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md). Other [open findings](AGENT_CONTEXT.md) remain unresolved.

## Latest backend update

- Date: 2026-12-30. Scope: [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [M01](../.specs/payment-provider/M01-mercadopago-marketplace.md). Before a card charge, BE calls `POST /mercadopago/payments/cancel` for the order's pending Pix and charges only if `charge_status` is `cancelled` or `rejected`. Deploy DPE before BE.
- Carried forward: BE keeps each venue's opaque `seller_credential` and sends it on charge, refund and cancel for connected venues (`MERCADOPAGO_PURCHASES_ENABLED`); DPE reads it from `GET /payments/internal/mercadopago/sellers/{seller_user_id}/credential` and forwards events to `/payments/webhook`.
- Evidence: [cancel tests](../be/tests/test_release_pending_pix.py), local only; not deployed.

## Latest DPE update

- Date: 2026-12-30. Scope: [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [M01](../.specs/payment-provider/M01-mercadopago-marketplace.md). New service-auth route `POST /mercadopago/payments/cancel` takes `gateway_id` (the Mercado Pago payment id, digits) and `seller_credential`, returns `{charge_status}`: `cancelled`, or the payment's current status when Mercado Pago refuses. 502 means the outcome is unknown.
- Carried forward: `/payments/charge` and refunds of Mercado Pago payments take `seller_credential`; `POST /webhooks/mercadopago` verifies the signature and forwards only final states; payment storage is process-local. Secrets to set: `MP_CLIENT_ID`, `MP_CLIENT_SECRET`, `MP_REDIRECT_URI`, `MP_CREDENTIAL_KEYS`, `MP_WEBHOOK_SECRET`, `MP_NOTIFICATION_URL`, `MP_APPLICATION_FEE_BPS`.
- Evidence: [adapter tests](../dpe/tests/gateways/test_mercadopago_gateway.py), mocked; no real cancel made; not deployed.
