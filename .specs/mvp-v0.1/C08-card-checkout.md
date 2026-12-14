---
id: "C08"
title: "Brazilian card checkout"
owner: "payments"
areas: ["fe", "be", "dpe"]
priority: "P0"
depends_on: ["C07"]
source_requirements: ["MVP-C08-01", "LAUNCH-C08-01", "MVP-PRINCIPLE-01", "MVP-PRINCIPLE-03"]
planning_role: "cross-repo-planner"
implementation_roles: ["frontend", "backend", "payments"]
skills: ["dobar-spec", "dobar-frontend", "dobar-backend", "dobar-payments"]
delivery_status: "ready"
verification_status: "unverified"
checks: ["foundation", "product-e2e", "provider-sandbox", "native-device"]
---

# C08: Brazilian card checkout

## Intended behavior

Deliver the brazilian card checkout journey for the Belo Horizonte MVP. Customer validation includes Android and iOS. Acceptance criteria below define the required observable outcome.

A saved card carries a Brazilian billing address. When a customer adds a card, the app collects the billing address together with the card details (CEP, street, number, optional complement, neighborhood, city, state), so charges by saved card are accepted by the provider. A customer whose saved card has no billing address is asked to complete it instead of seeing a generic payment failure.

## Current implementation evidence and gaps

FE saved-card flow currently constructs tok_<timestamp> with a comment to tokenize via the gateway SDK; BE v2 charge delegates to DPE and Stone adapter accepts provider card token/id.

Fabricated tokens are a release blocker. Checkout currently serializes `PaymentType.credit` as `type: credit`, while the BE v2 schema accepts only `card|pix`; saved-card checkout sends `payment_method_id` with a null token, but that field is absent from the BE charge method schema. DPE forwards a card `token`, while the active Stone adapter reads `card_token` or `card_id`. Resolve these serialization and saved-card ownership/reference gaps together with provider token creation, BRL-to-cents conversion and confirmation. Repository claims about PCI scope are not proof.

Billing address gap. A sandbox card charge by saved-card reference failed at the provider with `validation_error | billing | "value" is required` (reported from the Pagar.me dashboard for a test-mode charge; not reproduced by an automated check), because the saved provider card was registered with the token only. Implemented, not yet verified against Pagar.me (inspection and local unit tests only): the add-card flows collect a billing address ([fe billing fields](../../fe/lib/features/payments/presentation/widgets/billing_address_fields.dart), validated against BE limits); `POST /me/cards` accepts and validates `billing_address` and forwards it to DPE (`be/app/payment/routes.py`, `be/app/payment/schemas.py`); DPE `POST /cards` passes it to `StonePaymentGateway.save_card`, which sets it on the provider card (`dpe/dobar_payment/gateways/stone.py`). Still open: the C08-AC08 prompt for legacy cards without an address; provider-side deletion of the address when a card or account is deleted, since BE removes only its local row and does not store the provider customer id needed to delete the card (C08-AC09); and whether Pagar.me accepts the address and a saved-card charge, which needs a sandbox run. Whether the account strictly requires billing (gateway or PSP, `PAGARME_ACCOUNT_TYPE`) is unconfirmed.

Observed source references (inspection only; no runtime or E2E validation):

- [fe/lib/features/payments/presentation/pages/payment_methods_page.dart](../../fe/lib/features/payments/presentation/pages/payment_methods_page.dart)
- [fe/lib/features/payments/presentation/pages/checkout_page.dart](../../fe/lib/features/payments/presentation/pages/checkout_page.dart)
- [FE payment serialization](../../fe/lib/features/payments/domain/models/payment_model.dart)
- [BE payment schemas](../../be/app/payment/schemas.py)
- [be/app/payment/routes.py](../../be/app/payment/routes.py)
- [be/app/payment/dpe_client.py](../../be/app/payment/dpe_client.py)
- [dpe/dobar_payment/api/routes.py](../../dpe/dobar_payment/api/routes.py)
- [dpe/dobar_payment/gateways/stone.py](../../dpe/dobar_payment/gateways/stone.py)
- [fe/lib/features/payments/presentation/widgets/add_new_card_workflow.dart](../../fe/lib/features/payments/presentation/widgets/add_new_card_workflow.dart)

## Contracts and compatibility

PagarMe provider tokenization at the frontend provider boundary; existing /payments/v2/charge -> DPE charge contract. Only provider tokens/card references cross FE->BE->DPE; provider secrets remain server-side. See [PagarMe tokenization](https://docs.pagar.me/reference/tokeniza%C3%A7%C3%A3o-1).

Billing address contract (additive, backward compatible): the card-save request carries an optional `billing_address` object (`zip_code`, `street`, `number`, `complement`, `neighborhood`, `city`, `state`, `country` = `BR`). BE validates it, forwards it to DPE `save_card`, and DPE sends it to Pagar.me as the card's `billing_address`. The address is personal data: it is stored only as needed to display and complete the saved card, is never written to logs, and follows card removal and account deletion (C04). Old clients that omit it keep working, but their cards may be rejected by the provider until completed. The CEP lookup that pre-fills street, neighborhood, city and state is a convenience; it sends only the CEP, and its failure never blocks manual entry.

Use [FE/BE contract](../../docs/FE_BE_COMMUNICATION.md) and [BE/DPE contract](../../docs/BE_DPE_COMMUNICATION.md) for durable interfaces; update canonical contracts in the implementing change. Preserve deployed callers and existing data.

## Acceptance criteria

- **C08-AC01** — A real PagarMe sandbox token or provider card reference reaches BE/DPE and the selected Brazilian gateway; fabricated tokens cannot appear successful.
- **C08-AC02** — Server derives payable amount, order ownership and BRL currency; decimal-to-integer cents conversion is exact and client tampering is rejected.
- **C08-AC03** — PAN/CVV never reach Dobar BE/DPE, persistence or logs; TLS, authenticated BE/DPE calls and redaction protect token-bearing requests without a proprietary security SDK.
- **C08-AC04** — Repeated submits/timeouts reuse one logical idempotency key and cannot create duplicate charges; declined/uncertain outcomes remain actionable and unpaid until authenticated confirmation.
- **C08-AC05** — Confirmed payment opens the matching order tracker and updates the venue cashier through S02; a client success animation alone cannot mark paid.
- **C08-AC06** — Adding a card collects a Brazilian billing address (CEP, street, number, neighborhood, city, state; complement optional) in the same flow, validates the formats before submit, and lets the customer correct fields. A CEP lookup may pre-fill fields, but lookup failure or timeout still allows manual entry.
- **C08-AC07** — The saved card is registered at Pagar.me with its billing address, and a sandbox charge by that saved card no longer fails with a billing validation error. The charge uses only the provider card reference, never raw address or card data in the charge request.
- **C08-AC08** — A saved card that has no billing address (created before this change or by an older client) is not silently charged and failed: the customer is prompted to complete the address on that card and can then pay without re-entering the card number. A provider billing rejection is shown as an actionable billing-address message, not as a generic payment failure or an approval.
- **C08-AC09** — The billing address never appears in logs, analytics or error payloads, is deleted with the card and with the account, and cannot be read or modified for another user's card.

## Validation scenarios and evidence

- Capture redacted FE/BE/DPE/provider identifiers for sandbox success, decline, invalid token, amount tamper, unauthorized call, timeout and retry; inspect logs for sensitive data.
- Billing sandbox scenarios: add a card with a valid address and pay by saved card (success); add a card with an invalid CEP or missing number (blocked before submit); CEP lookup failure with manual entry; legacy saved card without address (prompt, complete, pay); another user's card id (rejected); logs inspected for address fields. Record the Pagar.me account type and whether billing is enforced.
- Run configured foundation checks and affected-area contract/unit checks before product E2E. Record exact commit, command, environment, fixture/account roles, result and artifact references for each criterion.
- Use provider test mode only for sandbox verification; record provider IDs and redacted evidence. Missing provider access is blocked, not a passing mock.
- Record Android and iOS device/OS evidence for native journeys; unavailable device coverage remains blocked or skipped.

## Delivery and verification

Delivery: ready for planning/implementation, subject to listed dependencies. Verification: unverified. Source inspection is the only evidence so far; no product E2E/provider/device checks have run. A passing foundation check validates artifact structure only. Independent verifier must assess every criterion before changing verification status.

## Source requirements

See [requirement coverage](requirements.json) for MVP-C08-01, LAUNCH-C08-01. Source: [MVP](../../docs/q4_2026/Dobar_MVP_v0.1.md) and approved launch decisions in [workflow guide](../../docs/AGENT_WORKFLOW.md).
