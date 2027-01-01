---
id: "B12"
title: "Business subscription management"
owner: "payments"
areas: ["fe", "be", "dpe"]
priority: "P0"
depends_on: ["B11"]
source_requirements: ["MVP-B12-01", "LAUNCH-B12-01"]
planning_role: "cross-repo-planner"
implementation_roles: ["frontend", "backend", "payments"]
skills: ["dobar-spec", "dobar-frontend", "dobar-backend", "dobar-payments"]
delivery_status: "ready"
verification_status: "unverified"
checks: ["foundation", "product-e2e", "provider-sandbox"]
---

# B12: Business subscription management

## Intended behavior

Managers see the selected venue’s independent Pro and advertising terms and can buy again after expiry. Manual renewal carries no recurring debit. Card installments finance a single purchase.

## Current implementation evidence and gaps

The [plans page](../../fe/lib/features/advertising/presentation/pages/subscription_plans_page.dart) shows both terms, restores the paying venue after return or login and refreshes its status. The [sheet](../../fe/lib/features/advertising/presentation/widgets/plans/pro_plan_view.dart) shows allowance usage. Provider and browser verification remain open.

## Contracts and compatibility

Use [FE/BE](../../docs/FE_BE_COMMUNICATION.md) and [BE/DPE](../../docs/BE_DPE_COMMUNICATION.md). Re-read backend state on return or venue change. Retain legacy paid records for separate migration review.

## Acceptance criteria

- **B12-AC01** — Owner/admin can view Pro and campaign status and validity separately for the selected venue.
- **B12-AC02** — Deny other venues and unauthorized users. Permit manual repurchase after expiry. Pro expiry preserves an already paid campaign term.
- **B12-AC03** — Refresh on return. Verified approval, rejection, dispute, refund and chargeback update the matching purchase idempotently. Restore Regular on expiry and refresh annual campaign credits monthly.
- **B12-AC04** — Show Portuguese empty, pending, expired, unavailable and retry outcomes without leaking checkout URLs.

## Validation scenarios and evidence

Test two venues, switching during checkout, month-end and leap-year boundaries, refund replay and cancellation without payment.
- Run configured foundation checks and affected-area contract/unit checks before product E2E. Record exact commit, command, environment, fixture/account roles, result and artifact references for each criterion.
- Use provider test mode only for sandbox verification; record provider IDs and redacted evidence. Missing provider access is blocked, not a passing mock.

## Delivery and verification

Delivery: ready for planning/implementation, subject to listed dependencies. Verification: unverified. Local checks do not establish provider or browser acceptance. A passing foundation check validates artifact structure only. Independent verifier must assess every criterion before changing verification status.

## Source requirements

See [requirement coverage](requirements.json) for MVP-B12-01, LAUNCH-B12-01. Source: [MVP](../../docs/q4_2026/Dobar_MVP_v0.1.md) and approved launch decisions in [workflow guide](../../docs/AGENT_WORKFLOW.md).
