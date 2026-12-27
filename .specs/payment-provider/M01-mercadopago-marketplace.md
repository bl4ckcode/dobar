---
id: "M01"
title: "Mercado Pago marketplace purchases"
owner: "product"
areas: ["fe", "be", "dpe"]
priority: "P0"
depends_on: []
source_requirements: ["M01-R01", "M01-R02", "M01-R03", "M01-R04"]
planning_role: "cross-repo-planner"
implementation_roles: ["payments", "backend", "frontend"]
skills: ["dobar-spec", "dobar-cross-repo-plan", "dobar-payments", "dobar-backend", "dobar-frontend"]
delivery_status: "in_progress"
verification_status: "unverified"
checks: ["foundation", "product-e2e", "provider-sandbox"]
---

# M01: Mercado Pago marketplace purchases

## Intended behavior

Customers pay for drinks and food in the app; the money lands in the venue's own Mercado Pago account, never in Dobar's.

- **Venue connection.** During onboarding (B02 "receiving account" step) or later in settings, an owner connects the venue's Mercado Pago account through OAuth. A venue without a connected account cannot take in-app payments; the menu still works.
- **Purchases.** Pix (C09) and single-installment card payments (C08) are created with the venue's access token (Split 1:1). Mercado Pago deducts its fee from the venue's amount; payout timing follows the venue's own Mercado Pago settings.
- **Dobar fee.** Zero at launch. The integration carries an optional `application_fee` so a fee can be enabled later by configuration, not code.
- **Confirmation, refunds, disputes.** Same rules as today (S02, R01): only an authenticated provider read confirms payment; refunds come out of the venue's balance.

## Product decisions

- **D1 (2026-12-14):** Pagar.me declined Dobar's account without a reason. Mercado Pago Split 1:1 replaces it for customer purchases. Asaas is not adopted now.
- **D2:** No per-order Dobar fee at launch (`MP_APPLICATION_FEE_BPS=0`). The 15% `commission_rate` in the advertising model is **not** applied to orders.
- **D3:** Business subscriptions stay on Stripe (B11/B12). Campaign installments are a separate decision, taken only if Stripe cannot serve them.
- **D4:** Launch with Pix and one-off card payments. Saved cards across venues are deferred until Mercado Pago confirms how customer cards work with per-seller tokens.

## Open provider questions (block go-live, not development)

1. **Pix in Split 1:1.** Mercado Pago's Split 1:1 page says it allows payments "com saldo disponível entre contas Mercado Pago" and not "transferências de instituições financeiras externas"; it never names Pix. Confirm by sandbox payment or with Mercado Pago before cutover.
2. **Dobar's own account approval.** The reason for Pagar.me's refusal is unknown, and Mercado Pago will review the same CNPJ. Open the developer application early.
3. **Card tokenization key and endpoint.** The Checkout API marketplace page says to use the seller's public key and access token, so the app tokenizes with the venue's `public_key` from OAuth. App-side tokenization calls the endpoints Mercado Pago's JS SDK uses (`GET /v1/payment_methods/search`, `POST /v1/card_tokens?public_key=`); Mercado Pago documents REST tokenization only for PCI-certified merchants (with an access token). Confirm both in sandbox.
5. **Saved cards.** Mercado Pago customers and cards belong to the account that created them (here, each venue), and every payment needs the CVV again. Launch with one-off cards; decide later between per-venue saved cards or asking Mercado Pago about cross-seller use.
4. **Venue prerequisites.** Sellers need Mercado Pago identity verification (KYC level 6) and the Mercado Pago app. Onboarding copy must say so.

## Current implementation evidence and gaps

- **DPE (implemented, mocked tests only):** [Mercado Pago adapter](../../dpe/dobar_payment/gateways/mercadopago.py) and [routes](../../dpe/dobar_payment/api/routes.py): `POST /mercadopago/oauth/authorize-url|exchange|refresh`, seller-bound `/payments/charge` and `/payments/refund`, `POST /webhooks/mercadopago`. Tests: [adapter](../../dpe/tests/gateways/test_mercadopago_gateway.py), [routes](../../dpe/tests/test_mercadopago_routes.py).
- **BE (implemented, local tests only):** [venue accounts](../../be/app/payment/venue_accounts.py) and [routes](../../be/app/payment/venue_account_routes.py), migration `dob_98_venue_payment_accounts`, charge/refund/checkout routing behind `MERCADOPAGO_PURCHASES_ENABLED` (default off), credential refresh worker. Tests: [venue accounts](../../be/tests/test_venue_payment_accounts.py).
- **FE (implemented, unit/widget tests only):** [venue_payments](../../fe/lib/features/venue_payments) connect card in business settings and on the B02 "venue created" screen, B02 receiving-step notice, return notice on `/business/settings?mercadopago=…`, `VENUE_PAYMENTS_UNAVAILABLE` error code. Checkout reads `GET /bars/{bar_id}/payment-config`; at Mercado Pago venues it tokenizes one-off cards with the venue's public key ([tokenizer](../../fe/lib/features/payments/data/services/mercadopago_card_tokenizer.dart)), hides saved cards, skips billing address and blocks unavailable venues. Tests: [venue payments](../../fe/test/features/venue_payments), [checkout](../../fe/test/features/payments/mercadopago_card_checkout_test.dart).
- **Not started:** Mercado Pago app, sandbox and browser/device evidence; saved cards at Mercado Pago venues.
- **Sandbox accounts (2026-12-23):** Dobar uses the Payments API, for which Mercado Pago documents the `TEST-` credentials of a real (production) seller plus a payer email other than the seller's. A test account's own `APP_USR-` token is refused (401, cause 7). `TEST-` with an `@testuser.com` payer gives 2034; any other address was approved ([smoke script](../../dpe/scripts/mercadopago_smoke.py)). OAuth with `test_token=true` from a real seller is not yet proven. Saving cards (2026-12-24, smoke script only): under the same `TEST-` token, creating a `@testuser.com` customer is refused with 150 and an `@example.com` one is accepted; test cards `…3311` and `…5682` save, the older `…6351` is refused with 132. Paying with a saved card (2026-12-27, smoke script only): Visa `…5682` was approved through the gateway's own request; Mastercard `…3311` was refused with `cc_rejected_other_reason` for every request shape, including Mercado Pago's documented one. Typed cards stayed `in_process` (`pending_contingency`) in the same runs. Saving a card twice returns the same card id, and paying with a deleted one gives 400, cause 2010 "Card not found". Not yet proven from the app.
- **Known limits:** the DPE payment store is process-local, so refunds of payments created before a DPE restart fail with 404 (same as Pagar.me today). Disconnecting in Dobar does not revoke the app on Mercado Pago; the owner does that in their Mercado Pago account.
- Pagar.me code stays in place until cutover; removing it is a separate change.

## Contracts and compatibility

- **Seller credential custody.** The DPE has no durable storage. It encrypts the seller's tokens (Fernet, `MP_CREDENTIAL_KEYS`, newest key first for rotation) and returns an opaque `seller_credential`. BE stores that ciphertext per venue and sends it with every charge, read and refund. BE never sees a plaintext token, and neither service logs one. Refresh rotates the refresh token: BE must persist the credential returned by every refresh.
- **Token lifetime.** Access tokens last 180 days and need the `offline_access` scope to refresh. BE refreshes after `refresh_after` (expiry minus 15 days). If refresh fails with `SELLER_UNAUTHORIZED`, the venue is marked `needs_reconnection` and the owner is asked to reconnect (an owner-initiated disconnect stores `disconnected` instead).
- **OAuth `state`.** BE generates an unguessable state (stored only as a SHA-256 hash) bound to venue and owner, valid 10 minutes, single use, with a PKCE verifier. Mercado Pago redirects the browser to the BE callback (`MP_REDIRECT_URI`), which re-checks that the user is still the venue's owner, asks DPE to exchange the code and redirects to the fixed `MP_CONNECT_RETURN_URL`.
- **Charges.** BE → DPE keeps integer `amount_cents` and idempotency keys; DPE converts to reais once. New request field: `seller_credential` (required for `mercadopago`). New result fields: `seller_user_id`, `pix_qr_code_base64`, `application_fee_cents`, `status_detail`. Existing Pix fields (`pix_copia_e_cola`, `pix_qr_code`, `pix_expires_at`) keep their meaning.
- **Webhooks.** Mercado Pago sends `x-signature` (`ts`, `v1`) and `x-request-id`. DPE verifies the HMAC with `MP_WEBHOOK_SECRET` and rejects stale timestamps. The body is only a hint: DPE fetches the seller's sealed credential from BE (`GET /payments/internal/mercadopago/sellers/{user_id}/credential`, service auth), re-reads the payment and forwards final states to the existing `/payments/webhook`.
- **Error codes added:** `SELLER_NOT_CONNECTED` (no or unreadable credential), `SELLER_UNAUTHORIZED` (token revoked or expired).
- New BE environment: `MERCADOPAGO_PURCHASES_ENABLED`, `MP_CONNECT_RETURN_URL`. New DPE environment: `MP_CLIENT_ID`, `MP_CLIENT_SECRET`, `MP_REDIRECT_URI`, `MP_CREDENTIAL_KEYS`, `MP_WEBHOOK_SECRET`, `MP_NOTIFICATION_URL`, `MP_APPLICATION_FEE_BPS`; sandbox only: `MP_OAUTH_TEST_TOKEN`, `MP_REWRITE_TEST_BUYER_EMAIL` (override; unset rewrites `@testuser.com` payers only for `TEST-` seller tokens).

## Acceptance criteria

- **M01-AC01** — An owner can start the Mercado Pago connection for a venue they own, approve it on Mercado Pago and return connected; another user's or a replayed `state` is rejected.
- **M01-AC02** — A venue's connection status (connected, needs reconnection, not connected) is visible to its owner; a venue that is not connected cannot start in-app payment, and the customer sees a clear message.
- **M01-AC03** — A Pix purchase creates a provider-backed payment in the venue's Mercado Pago account with valid Copia e Cola, a decodable QR and an expiry.
- **M01-AC04** — A card purchase is tokenized by Mercado Pago in the app, charged once in the venue's account, and no PAN/CVV reaches BE or DPE.
- **M01-AC05** — With the fee set to zero no `application_fee` is sent; with a configured fee the venue's settlement shows it deducted and Dobar's account receives it.
- **M01-AC06** — An order becomes paid only after an authenticated provider read of the payment; forged, stale or replayed webhooks change nothing, and duplicates are idempotent.
- **M01-AC07** — Full and partial refunds run against the venue's account with idempotency keys; a refund the venue's balance cannot cover is reported, not shown as complete.
- **M01-AC08** — Seller tokens are refreshed before expiry, stored only encrypted, never logged, and a revoked authorization moves the venue to "needs reconnection" without losing order data.

## Remaining work and handoffs

1. **Owner / product:** create the Mercado Pago developer application on Dobar's account, enable `offline_access`, register the redirect URI and webhook, and create sandbox test users (seller and buyer). Answer open question 1 with a sandbox Pix payment.
2. **Payments (DPE) and backend:** done locally (see evidence above). Remaining: sandbox runs and deployment config.
3. **Frontend:** connect step and checkout tokenization done locally. Remaining: sandbox card payment from web and a device; B02 bank fields removed (2026-12-18: Mercado Pago is the only purchase provider); saved cards (open question 5).
4. **Docs:** update the approved launch decisions in [AGENT_WORKFLOW](../../docs/AGENT_WORKFLOW.md) and root/DPE `AGENTS.md` ("PagarMe handles purchases") at cutover; BE/DPE contract handoff when the routes land.

## Validation scenarios and evidence

- Mocked DPE tests: `pytest tests/gateways/test_mercadopago_gateway.py` from `dpe`.
- Sandbox (blocked until the application and test users exist): connect a test seller, Pix payment approved by the test buyer, card payment, partial refund, signed webhook delivery, token refresh, revoked authorization.
- Product E2E: onboarding connect → order → Pix and card payment → cashier sees paid → refund.

## Delivery and verification

Delivery: in progress; DPE, BE, the FE connect step and FE card tokenization implemented. Verification: unverified. Mocked tests prove request shape and error mapping, not Mercado Pago behavior, settlement or approval.

## Source requirements

See [requirement coverage](requirements.json) for M01-R01 to M01-R04.
