# Backend ↔ payment engine communication

Last updated: 2027-01-01

Rolling handoff: one latest update per sender. Git and Linear own history. Local tests are separate from deployment, provider sandbox and settlement evidence.

## Contract references

- [BE client](../be/app/payment/dpe_client.py), [order payments](../be/app/payment/order_payments.py), [BE schemas](../be/app/payment/schemas.py), [DPE schemas](../dpe/dobar_payment/api/schemas.py), [DPE routes](../dpe/dobar_payment/api/routes.py), [PagarMe adapter](../dpe/dobar_payment/gateways/stone.py).
- BE owns authorization/pricing/entitlements; DPE owns provider interaction. HTTP DPE amounts remain integer `amount_cents`, converted once from BE currency units using decimal arithmetic. Internal calls require `X-Service-Auth`; preserve request and idempotency correlation.
- Intent: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md). Other [open findings](AGENT_CONTEXT.md) remain unresolved.

## Latest backend update

- Date: 2027-01-01. Scope: [B11](../.specs/mvp-v0.1/B11-subscription-purchase.md), [B12](../.specs/mvp-v0.1/B12-subscription-management.md). [Client](../be/app/payment/dpe_client.py) calls `POST /mercadopago/plans/checkout` with reference (UUID), plan (pro/master/vip), cycle (monthly/annual), amount_cents (BRL) and the reference as idempotency key. Response contains checkout_url. No venue credentials or split.
- [Internal callback](../be/app/advertising/business_plan_routes.py) accepts `POST /payments/internal/mercadopago/plans` with reference, payment_id (string), status, amount_cents and currency. Require a non-default shared service secret. [BE tests](../be/tests/test_business_plans.py) use a mock DPE. Deploy DPE before enabling checkout in BE. Review business_plan_purchases.review_payment_ids for overlapping or duplicate approved payments. Reconcile these manually with the provider. No automatic refund is issued.

## Latest DPE update

- Date: 2027-01-01. Scope: B11/B12. [Gateway](../dpe/dobar_payment/gateways/mercadopago.py) creates a 30-minute preference on Dobar’s account with up to 12 installments. [Routes](../dpe/dobar_payment/api/routes.py) verify signed payment notifications, re-read the payment and isolate platform references from seller orders. Partial refunds map to in_mediation for review. [Tests](../dpe/tests/test_mercadopago_routes.py) are mocked.
- Configure MP_PLATFORM_ACCESS_TOKEN, MP_PLATFORM_COLLECTOR_ID, MP_PLAN_RETURN_URL (HTTPS dashboard /business/subscription-plans), MP_NOTIFICATION_URL (HTTPS /webhooks/mercadopago), MP_WEBHOOK_SECRET, BARZ_BACKEND_URL and DPE_SERVICE_SECRET alongside existing gateway settings. If BE requires API_KEYS, configure BARZ_BACKEND_API_KEY on DPE. MP_PLATFORM_TEST_MODE=true accepts only test-mode payment events. Use separate test credentials and URLs. The default accepts only live events. Confirm account ownership, Pix, installment eligibility, settlement and replay in an isolated sandbox before launch.
- Existing venue checkout, seller credentials, cancel-before-card and order callbacks remain separate. See [M01](../.specs/payment-provider/M01-mercadopago-marketplace.md) and [cancel tests](../be/tests/test_release_pending_pix.py). No deployment evidence.
