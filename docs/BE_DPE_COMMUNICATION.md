# Backend ↔ payment engine communication

Last updated: 2026-12-24

Rolling handoff: one latest update per sender. Git and Linear own history. Local tests are separate from deployment, provider sandbox and settlement evidence.

## Contract references

- [BE client](../be/app/payment/dpe_client.py), [order payments](../be/app/payment/order_payments.py), [BE schemas](../be/app/payment/schemas.py), [DPE schemas](../dpe/dobar_payment/api/schemas.py), [DPE routes](../dpe/dobar_payment/api/routes.py), [PagarMe adapter](../dpe/dobar_payment/gateways/stone.py).
- BE owns authorization/pricing/entitlements; DPE owns provider interaction. HTTP DPE amounts remain integer `amount_cents`, converted once from BE currency units using decimal arithmetic. Internal calls require `X-Service-Auth`; preserve request and idempotency correlation.
- Intent: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md). Other [open findings](AGENT_CONTEXT.md) remain unresolved.

## Latest backend update

- Date: 2026-12-24. Scope: [M01](../.specs/payment-provider/M01-mercadopago-marketplace.md) venue Mercado Pago accounts. BE stores each venue's opaque `seller_credential` (never decrypted, logged or returned to clients) in `venue_payment_accounts` (migration `dob_98`) and calls `POST /mercadopago/oauth/authorize-url` (with PKCE challenge), `/exchange` and `/refresh` (storing every refreshed credential; refresh tokens rotate). A refresh worker renews credentials after `refresh_after`; `SELLER_*` errors move the venue to `needs_reconnection`.
- With `MERCADOPAGO_PURCHASES_ENABLED=true`, `/payments/charge` and `/payments/refund` carry `seller_credential` for connected venues; card methods send `token`, `provider_method_id`, `issuer_id`. With the flag off, requests are byte-for-byte as before.
- New for DPE: `GET /payments/internal/mercadopago/sellers/{seller_user_id}/credential` (`X-Service-Auth`) → `{seller_credential}` or 404. DPE-forwarded `payment.succeeded|failed|refunded|disputed` events use the existing `/payments/webhook`.
- Carried forward ([C11](../.specs/mvp-v0.1/C11-order-tracking.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md)): paid orders confirm once, from the charge result or the webhook.
- Evidence: [venue account tests](../be/tests/test_venue_payment_accounts.py); full BE suite passes locally (1329). Not deployed.
- Saved cards: BE records each save in `card_save_attempts` (migration `dob_100`) before calling DPE. A save with an unknown outcome is reconciled hourly: BE lists the customer's cards through DPE and deletes the ones created by that attempt and never registered. Each card also records the seller that holds it (migration `dob_101`): after a venue connects another seller, BE never sends an earlier seller's customer or card to DPE. If Mercado Pago no longer knows a saved customer, `/payments/charge` answers `VALIDATION_ERROR` instead of `NOT_FOUND`. Tests: [saved cards](../be/tests/test_mercadopago_saved_cards.py).

## Latest DPE update

- Date: 2026-12-24. Scope: [M01](../.specs/payment-provider/M01-mercadopago-marketplace.md). New service-auth routes `POST /mercadopago/oauth/authorize-url|exchange|refresh` return a Fernet-sealed `seller_credential` (`MP_CREDENTIAL_KEYS`, newest first) plus `seller_user_id`, `public_key`, `live_mode`, `can_refresh`, `expires_at`, `refresh_after`. `/payments/charge` with `seller_credential` goes to the `mercadopago` gateway (excluded from the idempotency fingerprint); the response adds `pix_qr_code_url`, `pix_qr_code_base64`, `seller_user_id`. Refunds of Mercado Pago payments require `seller_credential`. New errors: 409 `SELLER_NOT_CONNECTED`, `SELLER_UNAUTHORIZED`.
- New, additive: `POST /mercadopago/cards/list` (service auth) takes `seller_credential` and `customer_id` or `email`, returns `{customer_id, cards: [{card_id, created_at}]}`. Deploy DPE before BE.
- `POST /webhooks/mercadopago` verifies `x-signature` (HMAC-SHA256, `MP_WEBHOOK_SECRET`; no age limit, since Mercado Pago retries for about a day), fetches the seller credential from BE, re-reads the payment and forwards only final states; an unreadable provider state or BE (transport error, non-404 failure) returns 503 for a retry. Not retried (HTTP 200, acknowledged): BE credential lookup 404 → `ignored/unknown_seller`; provider `NOT_FOUND` → `ignored/payment_not_found`. Disputed payments are forwarded as `dispute.opened` with `dispute_id` and `metadata.bar_id`. Notifications for one payment are serialized in DPE.
- Action: set `MP_CLIENT_ID`, `MP_CLIENT_SECRET`, `MP_REDIRECT_URI` (= BE callback), `MP_CREDENTIAL_KEYS`, `MP_WEBHOOK_SECRET`, `MP_NOTIFICATION_URL`, `MP_APPLICATION_FEE_BPS=0` on the DPE Fly app. Sandbox only (2026-12-23): `@testuser.com` payers are rewritten to `@example.com` when the seller token is `TEST-` (Mercado Pago refuses them with 2034); optional `MP_REWRITE_TEST_BUYER_EMAIL=true|false` overrides that choice. Stored sandbox customers use a separate per-buyer `test.payer.<digits>@example.com` identity (Mercado Pago refuses `@testuser.com` customers under a real seller's `TEST-` token with 150). Carried forward: Pagar.me webhook secrets (`PAGARME_WEBHOOK_USER`/`_PASSWORD`) and process-local payment storage limitation.
- Evidence: [adapter tests](../dpe/tests/gateways/test_mercadopago_gateway.py), [route tests](../dpe/tests/test_mercadopago_routes.py); DPE suite passes locally (288). No sandbox delivery yet; not deployed.
