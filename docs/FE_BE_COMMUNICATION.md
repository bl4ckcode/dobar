# Frontend ↔ backend communication

Last updated: 2027-01-01

Rolling handoff: one latest update per sender. Git and Linear own history. Implementation and local checks do not establish deployment, provider or native-device E2E acceptance.

## Contract references

- [Checkout schemas](../be/app/bars_and_restaurants/schemas/cart.py), [checkout routes](../be/app/bars_and_restaurants/routes/cart.py), [order payments](../be/app/payment/order_payments.py), [payment schemas/routes](../be/app/payment/routes.py), [API errors](../fe/.docs/API_ERROR_CONTRACT.md).
- [Check-in schemas](../be/app/bars_and_restaurants/schemas/checkin.py), [routes](../be/app/bars_and_restaurants/routes/checkin.py), [service](../be/app/bars_and_restaurants/services/checkin.py). Intent: [C05](../.specs/mvp-v0.1/C05-check-in.md), [C07](../.specs/mvp-v0.1/C07-cart-revalidation.md), [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md), [B03](../.specs/mvp-v0.1/B03-ai-menu-import.md).
- Profile dependencies: [benefits](../be/app/auth/benefits.py), [contact change](../be/app/auth/contact_change.py), [profile/deletion](../be/app/auth/profile.py), shared [wire fixture](../tools/agent_workflow/fixtures/profile-benefits.json); intent [C04](../.specs/mvp-v0.1/C04-profile-privacy.md), [C10](../.specs/mvp-v0.1/C10-native-wallets.md).
- Order status: [routes](../be/app/bars_and_restaurants/routes/orders.py), [transition service](../be/app/bars_and_restaurants/services/order_status.py), [live sockets](../be/app/bars_and_restaurants/services/connection_manager.py), [event worker](../be/app/order_worker.py); intent [B05](../.specs/mvp-v0.1/B05-cashier-live-orders.md), [C11](../.specs/mvp-v0.1/C11-order-tracking.md).
- Menus: [routes](../be/app/bars_and_restaurants/routes/menus.py), [tests](../be/tests/test_menu_authorization.py); intent [C06](../.specs/mvp-v0.1/C06-live-menu.md). Invitations: [issuance service](../be/app/bars_and_restaurants/services/staff_invitations.py), [tests](../be/tests/test_staff_invite_authorization.py); intent [B07](../.specs/mvp-v0.1/B07-staff-invitation.md).
- Earlier additive venue-draft and invitation APIs remain: [onboarding](../be/app/bars_and_restaurants/routes/onboarding.py), [staff](../be/app/bars_and_restaurants/routes/staff.py), [entry coordinator](../fe/lib/features/session/presentation/entry_coordinator.dart). [Open findings](AGENT_CONTEXT.md) retain other unresolved contracts.

## Latest frontend update

- Date: 2027-01-01. Scope: [C07](../.specs/mvp-v0.1/C07-cart-revalidation.md). Cart validation matches the optional `menu_item_id` on item issues; older name-only responses are matched only when the name is unique. Deploy the backend change for reliable duplicate-name identification. Evidence: [cart model](../fe/lib/features/cart/domain/models/cart_model.dart); local implementation, not deployed.
- Date: 2026-12-31. Scope: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C11](../.specs/mvp-v0.1/C11-order-tracking.md). The app reloads `GET /cart/checkout/pending` when the order it is waiting on becomes active; it relies on the backend change below to stop showing older unpaid orders.
- Carried forward: after a Pix sheet is closed or times out unpaid, the next `POST /payments/v2/charge` carries a new idempotency key. Debug builds add a "simulate payment" button calling `POST /payments/v2/{payment_id}/simulate-approval`. Nubank Pay is no longer offered.
- Recipient action: deploy BE and DPE; the app alone still gets 409 when switching from Pix to card.
- Carried forward: Pix status polling runs until `pix_expires_at`; checkout sends `expected_total`; tracking falls back to 20 s polling. With sandbox credentials no Pix has been confirmed by the provider.
- Evidence: [checkout tests](../fe/test/features/payments/mercadopago_checkout_page_test.dart), local only; not deployed.

## Latest backend update

- Date: 2027-01-01. Scope: [C07](../.specs/mvp-v0.1/C07-cart-revalidation.md). Cart sync item validation issues now include optional `menu_item_id`; existing fields and messages are unchanged, so older clients remain compatible. Evidence: [cart schema](../be/app/bars_and_restaurants/schemas/cart.py), [service](../be/app/bars_and_restaurants/services/cart_service.py); local implementation, not deployed.
- Date: 2026-12-31. Scope: [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md).
- `GET /cart/checkout/pending` now considers only the customer's latest checkout and returns `null` once it is paid or closed; older unpaid orders are no longer offered for payment. Response schema unchanged.
- Carried forward: a card `POST /payments/v2/charge` first cancels the order's unpaid Mercado Pago Pix. `409 CONFLICT` can mean the Pix could not be cancelled (for example, already paid), or, with no cancellation attempted, that the key was reused with another method or another attempt is unresolved.
- Checkout responses return a fresh `payment_attempt_key` while the latest attempt is a pending Pix; choosing Pix again resumes that charge.
- New: `POST /payments/v2/{payment_id}/simulate-approval` marks the caller's own order paid without money. 404 unless `PAYMENT_SIMULATION_ENABLED=true`; never set it where real venues take orders.
- Carried forward: venues see only paid orders; `MERCADOPAGO_PURCHASES_ENABLED` gates Mercado Pago; `STAFF_INVITE_SMTP_PASSWORD` and `STAFF_INVITE_APP_URL` configure invitations. Open conflicts are in [agent context](AGENT_CONTEXT.md).
- Evidence: [pending checkout tests](../be/tests/test_checkout_payment_regressions.py), [cancel tests](../be/tests/test_release_pending_pix.py), [simulation tests](../be/tests/test_payment_simulation.py), local only; not deployed.
