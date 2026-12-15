# Frontend ↔ backend communication

Last updated: 2026-12-01

Rolling handoff: one latest update per sender. Git and Linear own history. Implementation and local checks do not establish deployment, provider or native-device E2E acceptance.

## Contract references

- [Checkout schemas](../be/app/bars_and_restaurants/schemas/cart.py), [checkout routes](../be/app/bars_and_restaurants/routes/cart.py), [order payments](../be/app/payment/order_payments.py), [payment schemas/routes](../be/app/payment/routes.py), [API errors](../fe/.docs/API_ERROR_CONTRACT.md).
- [Check-in schemas](../be/app/bars_and_restaurants/schemas/checkin.py), [routes](../be/app/bars_and_restaurants/routes/checkin.py), [service](../be/app/bars_and_restaurants/services/checkin.py). Intent: [C05](../.specs/mvp-v0.1/C05-check-in.md), [C07](../.specs/mvp-v0.1/C07-cart-revalidation.md), [C08](../.specs/mvp-v0.1/C08-card-checkout.md), [C09](../.specs/mvp-v0.1/C09-pix-checkout.md), [S02](../.specs/mvp-v0.1/S02-payment-reconciliation.md), [B03](../.specs/mvp-v0.1/B03-ai-menu-import.md).
- Profile dependencies: [benefits](../be/app/auth/benefits.py), [contact change](../be/app/auth/contact_change.py), [profile/deletion](../be/app/auth/profile.py), shared [wire fixture](../tools/agent_workflow/fixtures/profile-benefits.json); intent [C04](../.specs/mvp-v0.1/C04-profile-privacy.md), [C10](../.specs/mvp-v0.1/C10-native-wallets.md).
- Order status: [routes](../be/app/bars_and_restaurants/routes/orders.py), [transition service](../be/app/bars_and_restaurants/services/order_status.py), [live sockets](../be/app/bars_and_restaurants/services/connection_manager.py), [event worker](../be/app/order_worker.py); intent [B05](../.specs/mvp-v0.1/B05-cashier-live-orders.md), [C11](../.specs/mvp-v0.1/C11-order-tracking.md).
- Menus: [routes](../be/app/bars_and_restaurants/routes/menus.py), [tests](../be/tests/test_menu_authorization.py); intent [C06](../.specs/mvp-v0.1/C06-live-menu.md). Invitations: [issuance service](../be/app/bars_and_restaurants/services/staff_invitations.py), [tests](../be/tests/test_staff_invite_authorization.py); intent [B07](../.specs/mvp-v0.1/B07-staff-invitation.md).
- Earlier additive venue-draft and invitation APIs remain: [onboarding](../be/app/bars_and_restaurants/routes/onboarding.py), [staff](../be/app/bars_and_restaurants/routes/staff.py), [entry coordinator](../fe/lib/features/session/presentation/entry_coordinator.dart). [Open findings](AGENT_CONTEXT.md) retain other unresolved contracts.

## Latest frontend update

- Date: 2026-12-14. Scope: [C11](../.specs/mvp-v0.1/C11-order-tracking.md) order tracking. Implemented and tested locally; not deployed. Offset-less BE datetimes are read as UTC; order tracking uses `WS /ws/orders/{id}/status` with 20 s polling fallback; statuses never move backwards. Tests: [orders](../fe/test/features/orders).

## Latest backend update

- Date: 2026-12-14. Scope: [C11](../.specs/mvp-v0.1/C11-order-tracking.md) order tracking. Implemented and tested locally; not deployed. The order event worker runs in the API lifespan (`ORDER_WORKER_ENABLED`); `dob_97` backfills `order_status_history.timestamp`; timeline adds `bar_name`; a succeeded payment confirms a `pending` order. B07 invitation email config (`STAFF_INVITE_SMTP_PASSWORD`, `STAFF_INVITE_APP_URL`) is unchanged. Open conflicts remain in [agent context](AGENT_CONTEXT.md).
- Configuration: set `STAFF_INVITE_SMTP_PASSWORD` as a secret and `STAFF_INVITE_APP_URL` to the HTTPS Flutter app origin; optional `STAFF_INVITE_SMTP_USER` defaults to `contato@dobar.app`, `STAFF_INVITE_SMTP_HOST` to `smtp.hostinger.com`. TLS SMTP uses port 465. Deployment through CI/CD and provider delivery remain unverified. A failed send may leave a pending invitation; retry the same contact and role. Sources: [delivery](../be/app/bars_and_restaurants/services/staff_invitation_delivery.py), [tests](../be/tests/test_staff_invitation_delivery.py).
