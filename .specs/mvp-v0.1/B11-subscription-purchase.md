---
id: "B11"
title: "Pro, Master and VIP subscription purchase"
owner: "payments"
areas: ["fe", "be", "dpe"]
priority: "P0"
depends_on: ["B01"]
source_requirements: ["MVP-B11-01", "LAUNCH-B11-01"]
planning_role: "cross-repo-planner"
implementation_roles: ["frontend", "backend", "payments"]
skills: ["dobar-spec", "dobar-frontend", "dobar-backend", "dobar-payments"]
delivery_status: "ready"
verification_status: "unverified"
checks: ["foundation", "product-e2e", "provider-sandbox"]
---

# B11: Pro, Master and VIP subscription purchase

## Intended behavior

An owner or admin compares plans in Portuguese and pays Dobar Marketplace for a prepaid venue term. Pro is independent of consumer benefits and campaign tiers. Regular retains its existing limits.

Each Pro month, counted from the purchase date, includes 10 AI menu scans (2 per calendar month without Pro), 2 campaigns on Home or the map (one placement each) and 1 highlight on the map and in a drink category. Included campaigns and highlights cost nothing, reach up to 35 km and run up to 7 days. Publishing uses the allowance; cancelling does not return it. Failed scans are not counted. The Pro price applies when Pro covers the purchased term: any active Pro for a monthly plan, at least 11 remaining months for an annual plan. The scan limits are a product default, not derived from measured menu-change frequency.

| Plan | Monthly | Monthly with Pro | Annual | Annual with Pro |
| --- | ---: | ---: | ---: | ---: |
| Regular | R$ 0 | R$ 0 | R$ 0 | R$ 0 |
| Dobar Pro | R$ 49 | — | R$ 588 | — |
| Master | R$ 249 | R$ 199 | R$ 2.988 | R$ 2.388 |
| VIP | R$ 749 | R$ 599 | R$ 8.988 | R$ 7.188 |

## Current implementation evidence and gaps

[BusinessPlansSheet](../../fe/lib/features/advertising/presentation/widgets/plans/business_plans_sheet.dart) translates the [approved export](../../fe/.docs/lovable_stitch_prompts.md) and replaces the trial and legacy plan sheets. [Allowances](../../be/app/advertising/services/plan_allowances.py) are enforced by the backend. Highlights appear on customer [Home](../../fe/lib/features/advertising/presentation/widgets/home_highlights.dart) and as gold map pins. Customer search, banner, promotion boost and push campaigns still have no live surface, and campaign budgets and credits are not charged. Sandbox, settlement and browser checks are open. Keep purchase disabled until they pass.

## Contracts and compatibility

Use [FE/BE](../../docs/FE_BE_COMMUNICATION.md) and [BE/DPE](../../docs/BE_DPE_COMMUNICATION.md). Preserve venue order routing. Migrate data first, deploy DPE and BE with checkout off, connect Flutter and verify sandbox before enabling. Preserve existing paid records and prevent parallel legacy purchases.

### Release sequence

1. Backend applies the additive migration and checks BR venues, regional credit settings and outstanding legacy billing. Payments configures isolated test credentials and callback targets. Run BE plan and advertising tests and DPE Mercado Pago route and gateway tests.
2. Frontend runs Flutter analysis and widget tests, then checks narrow and wide screens in both themes against the recorded export revision.
3. In staging enable prepaid plans and verify a test seller order and a platform purchase side by side. Confirm separate collectors, BRL amounts, return venue, signed notification, entitlement readback, retry and refund. Repeat with monthly Pro and annual Master. Pro must be active at quote time. An annual discount survives subsequent Pro expiry.
4. Resolve legacy transactions and duplicate payment reviews before production cutover via CI/CD. Keep webhook processing available if new sales are paused. Retain purchase data and reconcile outstanding payments before reverting routes.

## Acceptance criteria

- **B11-AC01** — Owners/admins open Pro from the dashboard card, profile or reusable badge and campaign plans from the campaigns page. Compare all plans inside the same sheet. Active members see usage and highlight controls instead of a purchase. Show BRL total, cycle, crossed list price and active Pro price, one-time payment and up to 12 installments subject to eligibility.
- **B11-AC02** — Reject arbitrary amounts, stale Pro pricing, cross-venue access and overlapping terms. Retry the same pending selection safely.
- **B11-AC03** — Return to the correct venue, refresh status, support cancellation and retry. Ignore URL claims of success.
- **B11-AC04** — Only a verified matching BRL payment to Dobar grants access once. Pro plus Regular unlocks the monthly allowances and pricing. Other paid placements stay locked. The backend enforces limits, reach and duration. Reject duplicate grants and delayed failures.
- **B11-AC05** — Sandbox evidence must show payment and entitlement readback, preserved customer order routing and safe handling of legacy trial/setup/capture callers.

## Validation scenarios and evidence

Exercise monthly and annual checkout, Pro expiry during selection, Pix and card outcomes, account mismatch, timeout, duplicate and delayed events. Compare narrow and wide browsers in both themes.
- Run configured foundation checks and affected-area contract/unit checks before product E2E. Record exact commit, command, environment, fixture/account roles, result and artifact references for each criterion.
- Use provider test mode only for sandbox verification; record provider IDs and redacted evidence. Missing provider access is blocked, not a passing mock.

## Delivery and verification

Delivery: ready for planning/implementation, subject to listed dependencies. Verification: unverified. Local checks do not establish provider or browser acceptance. A passing foundation check validates artifact structure only. Independent verifier must assess every criterion before changing verification status.

## Source requirements

See [requirement coverage](requirements.json) for MVP-B11-01, LAUNCH-B11-01. Source: [MVP](../../docs/q4_2026/Dobar_MVP_v0.1.md) and approved launch decisions in [workflow guide](../../docs/AGENT_WORKFLOW.md).
