### 1. Secure menu and item mutations

**Spec:** [C06: Live menu](../../.specs/mvp-v0.1/C06-live-menu.md), with server authorization as a prerequisite for reliable business-side updates.

**Concrete starting point:** Several mutation routes in [menus.py](../../be/app/bars_and_restaurants/routes/menus.py#L48), including menu creation and item updates, have no authentication dependency. The bulk item route authenticates a user but does not visibly check that user’s permission for the menu’s venue.

**Task:** Apply venue-scoped menu permissions to every menu and item mutation while preserving customer menu browsing and existing API shapes.

The agent can work through:

1. Inventory creation, update, delete, bulk and availability routes, including legacy paths.
2. Map each operation to the existing `MENU_CREATE`, `MENU_EDIT` or `MENU_DELETE` permission.
3. Resolve the venue from the target menu or item and reject unauthenticated, unauthorized and cross-venue requests.
4. Cover custom permissions and mismatched menu/item IDs.
5. Preserve read-only customer access, response shapes and existing mutation behavior.
6. Add route-level tests proving rejected requests do not change data.

This task does not require a menu provider or live credentials. Real-time propagation and customer-device behavior remain separate C06 verification.

### 2. Secure the legacy global order-change WebSocket

**Spec:** [C11: Customer order tracking](../../.specs/mvp-v0.1/C11-order-tracking.md), especially authenticated order visibility.

**Resolved by removal (2026-12-24):** `/orders/ws/orders` accepted any client and forwarded every change in the MongoDB `orders` collection. The route and its change-stream service were deleted instead of secured: no client in this repository connects to it and no backend code writes to that collection. A [test](../../be/tests/test_logging_redaction.py) requires every WebSocket route to take a token.

**Client migration:** a client outside this repository that used it must move to `/ws/orders/{order_id}/status` (customer, own order) or `/ws/bar/{bar_id}/orders` (venue), both with `?token=`.

For either task, the filtered backend currently includes the shared test fixture but not the original menu or order-tracking test suites. The sandbox agent can create focused tests, or you can review and include sanitized copies of relevant quarantined tests.