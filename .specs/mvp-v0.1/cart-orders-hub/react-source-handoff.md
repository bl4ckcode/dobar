---
owner: heavy-ui
spec: C07
artifact: react-source-handoff
status: translated
---

# Cart and orders React → Flutter source handoff

The React export below was translated to Flutter on 2027-01-01. Device checks are still pending.

| Required field | Current value |
|---|---|
| Prompt | [lovable-prompt.md](lovable-prompt.md) |
| Repository URL or local path | https://github.com/bl4ckcode/golden-cart.git |
| Immutable revision (full commit SHA) | `7dc04f0e6eb7b3308a5406d2172828c174af066e` |
| Entrypoints and shared components | `src/App.tsx` (`CartRoute`); `src/components/dobar/`: `CartHubPage`, `CartComponents`, `OrderComponents`, `SwitchVenueSheet`; styles in `src/index.css` |
| Reviewed screenshots and approval scope | The product owner supplied one dark hub screenshot with the translation request. The agent compared hub, other venue and focused (dark) and cart failure (light) with the running export. No per-scenario approval is recorded |
| Asset provenance | No image assets. Lucide icons and the Inter and Space Grotesk fonts, all already in the app |
| Flutter target | [CartPage](../../../fe/lib/features/cart/presentation/pages/cart_page.dart) |

## Deviations from the export

- Cart lines show a generic icon and no description: the cart contract carries neither.
- The toolbar caption ("Carrinho & seus pedidos") also shows on phones from 351px wide, scaled to fit one line. The export hides it at 420px and below.
- Light mode keeps the app's warm page background instead of pure white.
- Refreshing shows the "updated" message only after the cart and orders really reload.
- The focused cart omits the second "Carrinho" heading, because the page title and venue line already say it.
- The shell keeps its existing navigation bar and check-in button.
- Coupon entry says it is not available yet instead of simulating a discount.

## Product decisions

1. **Decided 2027-01-01: the Cart tab opens without a check-in**, showing only the last three orders and "Ver todos". The cart and active order card need a check-in. [C05-AC02](../C05-check-in.md) is revised to match.
2. **Decided 2027-01-01: one venue per cart.** Adding an item from another venue opens a bottom sheet saying the cart will be emptied. Nothing changes unless the customer confirms.
3. **Decided 2027-01-01: an unpaid order expires with its check-in.** Without an active check-in at its venue it is not shown or resumable. Paid orders are unaffected and stay visible until and after they finish.
4. **Approved 2027-01-01: new acceptance criteria**, now C07-AC06 to C07-AC08 in [C07](../C07-cart-revalidation.md) and C11-AC05 in [C11](../C11-order-tracking.md). C07-AC05 is revised for decision 3.

## State and criterion map

| Surface | Criteria |
|---|---|
| Cart items, coupon, notices, checkout bar | C07-AC01, C07-AC02 |
| Check-in line, no check-in, other venue | C05-AC02, C07-AC03, C07-AC06, C07-AC07 |
| Switch venue sheet | C07-AC08 |
| Unpaid order card | C07-AC04, C07-AC05 |
| Active order card and strip | C11-AC01–AC05 |
| Recent orders | C04-AC06, C07-AC06 |
| Empty, loading, partial failure, offline | C07-AC06, C11-AC04 |

## Why the tab was wrong before the translation

- [`_onItemTapped`](../../../fe/lib/ui/shell/wireframe_shell.dart) runs `CheckinGate.ensure` before switching tabs, so a cart without a matching check-in redirects to check-in or does nothing.
- The tab builds `CartPage` without a `barId`, and `LoadCart` never reads the active check-in, so the cart is not resolved against the checked-in venue.
- `CheckoutSuccess` (an unpaid order) replaces the whole page, and an empty cart shows only the empty state. Neither shows orders.

## Flutter translation map

| React surface | Flutter source of truth |
|---|---|
| `mode` | Explicit `CartPage` parameter: hub from `WireframeShell`, focused from `AppRoute.cart`. Do not infer it from `showBackButton` |
| Check-in line | `CheckinBloc.state.activeCheckin` (`barName`, `tableNumber`, `isActive`) |
| Active order card, strip | Shared `ActiveOrderCubit`, which already owns `OrderTrackingService` and polling. Do not open a second socket from the page |
| Live hint, unseen count | `ActiveOrderState.isLive`, `unseenUpdates`; call `markSeen` before opening |
| Open an order | `AppRoute.pushOrder` → `OrderTrackingPage` |
| Recent orders, "Ver todos" | A page-owned `OrderBloc` with `LoadMyOrders`; `AppRoute.orders` → `OrdersPage` |
| Unpaid order card | `CheckoutSuccess.result`, shown only when `activeCheckin` is active and its `barId` matches `result.barId`; resumed through `CheckinGate.ensure` and `CheckoutArguments(pendingResult:)` |
| Status copy | `orderStatusLabel` and `orderStatusNotificationText`; `OrderStatus.fromString` for legacy values |
| No check-in in hub mode | Remove the `CheckinGate.ensure` call for `_cartTab` in `_onItemTapped`; choose the content from `CheckinState.isCheckedIn`. Hide the badge in the same state |
| Switch venue sheet | `_MenuItem.onAdd` in [bar_detail_page.dart](../../../fe/lib/features/bars/presentation/pages/bar_detail_page.dart), shown before `CheckinGate.ensure`. Dispatch `AddToCart` only after both succeed, so a cancelled check-in keeps the old cart |
| Cart section | Existing `CartBloc` events and cart widgets, with semantic `dobarColors` |

## Contract and translation notes

- `ActiveOrderCubit` tracks one order. Other in-progress orders come from the fetched list and are not live; filter them with `isActiveOrder`.
- `GET /orders/user/me` has no venue filter and returns unpaid orders. Leave out orders whose `payment_status` is pending or failed, unless they are cancelled, and keep loading pages until three remain or history ends. Treat a missing value as unknown and keep the order.
- The backend does not expire unpaid orders with the check-in: `GET /cart/checkout/pending` ignores check-ins, which last 12 hours by default. Hiding them in the app satisfies the screen; expiring them on the server is separate work and must handle a Pix paid after the check-in ends. Such an order becomes paid and must appear normally.
- Orders do not expose a table number, and `CheckoutResult` has a venue ID but no name. Omit them or resolve them from real data.
- `AddToCart` silently discards the existing cart when the customer adds from another venue. The sheet must come first. The replacement itself can stay in `AddToCart`, but it currently carries the old venue's selected promotions and discount over until the next sync; clear them too.
- The sheet depends on knowing the current cart. Before `CartBloc` has loaded, wait for it instead of assuming the cart is empty.
- Coupon entry is not connected in the app. Do not port the mocked "applied" state as if it worked.
