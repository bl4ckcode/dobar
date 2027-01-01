---
id: "C11"
title: "Customer order tracking"
owner: "frontend"
areas: ["fe", "be"]
priority: "P0"
depends_on: ["C07"]
source_requirements: ["MVP-C11-01", "MVP-C11-02", "LAUNCH-C11-01"]
planning_role: "cross-repo-planner"
implementation_roles: ["frontend", "backend"]
skills: ["dobar-spec", "dobar-frontend", "dobar-backend"]
delivery_status: "in_progress"
verification_status: "unverified"
checks: ["foundation", "product-e2e", "native-device"]
---

# C11: Customer order tracking

## Intended behavior

Deliver the customer order tracking journey for the Belo Horizonte MVP. Customer validation includes Android and iOS. Acceptance criteria below define the required observable outcome.

## Current implementation evidence and gaps

Implemented 2026-12-14 (local checks only; not deployed, no product E2E or device runs):

- Tracking page uses the route's `OrderBloc` (the old page polled a different bloc instance, so updates never rendered) and derives elapsed time from `created_at`; back returns Home when checkout replaced the stack. Venue name comes from the timeline's additive `bar_name`. Cancelled orders show a cancelled notice instead of a completed tracker.
- Live updates: app-wide [ActiveOrderCubit](../../fe/lib/features/orders/presentation/cubit/active_order_cubit.dart) subscribes to `WS /ws/orders/{id}/status`, polls `GET /orders/{id}` while disconnected, re-reads on reconnect and app resume, and ignores stale/backward statuses. [ActiveOrderHost](../../fe/lib/features/orders/presentation/widgets/active_order_host.dart) reloads a cart still waiting on that order; the Home [badge](../../fe/lib/features/orders/presentation/widgets/active_order_banner.dart), below the toolbar, shows every status change, counts the unseen ones and keeps a delivered or cancelled order until it is opened. There is no in-app snackbar. Pushes navigate only when tapped.
- Backend: `order_worker` (stream `orders:events` → customer socket + FCM) was never started; it now runs in the API lifespan, starts new consumer groups at `$` and skips events older than 10 minutes. `order_status_history.timestamp` was always NULL (the `databases` library ignores Python-side defaults), which crashed the timeline parse; writers set it and migration `dob_97` backfills it.
- Backend timestamps are naive UTC without an offset; FE parses them as UTC ([api_date_time](../../fe/lib/core/utils/api_date_time.dart)), which also fixes negative/3h-shifted ages on the cashier and dashboard.
- Status mapping: `pending` and `confirmed` share the first stage ("Ordered"); legacy `done`/`delivered`/`served` read as completed (C11-AC03).
- UI follows the Lovable export [bar-track-live@6ad0e1f](https://github.com/bl4ckcode/bar-track-live) (glass cards, horizontal tracker from 768 px / vertical timeline below, gold shimmer and pulse, status pill, receipt with real items and payment state, table/call waiter/directions, gold confetti + haptics on Ready, light/dark toggle, reduced motion honoured). The demo auto-advance button is not ported; Call waiter and Directions keep their existing toast-only behaviour.
- Payment: a succeeded charge (sync result or webhook) moves `pending` → `confirmed`; the DPE Pagar.me webhook accepts dashboard Basic auth and re-reads the order/charge before forwarding.

Gaps: the receipt shows paid/pending/failed payment but no card brand or last digits (the timeline does not expose them); Call waiter/Directions do not call staff or open maps; the Pagar.me dashboard webhook is not configured yet and no sandbox delivery was received. Evidence: [FE tests](../../fe/test/features/orders), [BE payment webhook tests](../../be/tests/test_payment_webhooks.py), [DPE webhook tests](../../dpe/tests/test_webhooks.py), [BE worker tests](../../be/tests/test_order_queue_worker.py), [status tests](../../be/tests/test_order_status_updates.py).

## Contracts and compatibility

Canonical order states Pending -> Preparing -> Ready -> Completed with payment status separate; existing timeline/live socket contracts and fallback snapshot retrieval.

Use [FE/BE contract](../../docs/FE_BE_COMMUNICATION.md) for durable interfaces; update canonical contracts in the implementing change. Preserve deployed callers and existing data.

## Acceptance criteria

- **C11-AC01** — Confirmed checkout opens the correct order; customer sees Pending, Preparing, Ready and Completed with localized meaning, venue/table and order summary.
- **C11-AC02** — Authorized cashier changes update an already-open customer tracker through events, and reconnect/resume refreshes an authoritative timeline without regressing state.
- **C11-AC03** — Legacy confirmed/done/delivered representations map compatibly where still received; new UI does not create extra workflow steps.
- **C11-AC04** — Unknown/unauthorized orders, payment pending/failure, socket loss and terminal states show accurate feedback; elapsed time derives from order timestamps after reload.
- **C11-AC05** — The active order card in the Cart tab follows the live status feed with polling fallback, opens tracking for that order, and keeps a finished order until it is opened. Unpaid orders are never shown as in progress.

## Validation scenarios and evidence

- Drive all four states from a separate cashier session, reload midway, replay duplicate/stale events, interrupt network and attempt another customer order ID.
- Run configured foundation checks and affected-area contract/unit checks before product E2E. Record exact commit, command, environment, fixture/account roles, result and artifact references for each criterion.
- Record Android and iOS device/OS evidence for native journeys; unavailable device coverage remains blocked or skipped.

## Delivery and verification

Delivery: ready for planning/implementation, subject to listed dependencies. Verification: unverified. Source inspection is the only evidence so far; no product E2E/provider/device checks have run. A passing foundation check validates artifact structure only. Independent verifier must assess every criterion before changing verification status.

## Source requirements

See [requirement coverage](requirements.json) for MVP-C11-01, MVP-C11-02, LAUNCH-C11-01. Source: [MVP](../../docs/q4_2026/Dobar_MVP_v0.1.md) and approved launch decisions in [workflow guide](../../docs/AGENT_WORKFLOW.md).
