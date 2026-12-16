---
owner: product
---

# Payment provider specifications

Pagar.me declined to activate Dobar's account on 2026-12-14 without giving a reason. These specs replace it for customer purchases. They change the provider behind C08 (card), C09 (Pix) and the B02 receiving-account step without changing those journeys' IDs. Revise each spec in place, preserve acceptance IDs, and use Git/Linear for history.

| Spec | Capability | Status |
| --- | --- | --- |
| [M01](M01-mercadopago-marketplace.md) | Mercado Pago Split 1:1: venues connect their own account, purchases settle in the venue's account, optional Dobar fee | In progress / unverified |

```sh
python -m tools.agent_workflow --catalog payment-provider validate
python -m tools.agent_workflow --catalog payment-provider handoff --spec M01 --role cross-repo-planner
```
