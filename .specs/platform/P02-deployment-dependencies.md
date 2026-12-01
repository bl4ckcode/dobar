---
id: P02
title: Dependency-aware production deployments
owner: product
areas: [fe, be, dpe]
labels: [platform]
priority: P1
depends_on: []
source_requirements: [P02-R01, P02-R02, P02-R03, P02-R04]
planning_role: cross-repo-planner
implementation_roles: [backend, frontend, payments]
skills: [dobar-cross-repo-plan, dobar-validation]
delivery_status: ready
verification_status: unverified
checks: [foundation, workflow-e2e]
---

# P02: Dependency-aware production deployments

## Outcome and current evidence

Production GitHub Actions deploys each changed service when its actual prerequisites have succeeded, without an unrelated failure blocking it. This is planned behavior, not an implementation or deployment authorization. User direction on 2026-12-01 establishes the examples below; [workflow guidance](../../docs/AGENT_WORKFLOW.md) records the policy. P01 governs the future development/release lifecycle; this independent production capability must remain compatible with it.

Inspection: [production workflow](../../.github/workflows/deploy.yml) compares each area to its last successful deployment tag and always gates BE on DPE and FE on both DPE and BE. [Regression tests](../../tools/agent_workflow/tests/test_deployment_workflows.py) explicitly assert this ordering. The user's reported BE OOM is a runtime failure report; this source inspection alone does not establish the outcome of a particular GitHub run. [BE deploy](../../.github/workflows/deploy-be.yml) runs migrations as a Fly release command before deployment; a successful prerequisite includes its tests, contracts, release migration and deployment.

## Proposed dependency policy

- The deployment unit is the exact revision and all undeployed changes for each target, not only the latest commit or the latest push. Determine changed paths per commit, including both sides of moves and deletions; retain per-area successful deployment markers. Evaluate all outstanding relevant commits, including failed or skipped earlier work. Never advance a target marker for a failed, skipped or cancelled deployment.
- Classify an individual commit by its subject: `feat:` or `feat(scope):` is a feature; `fix:` or `fix(scope):` is a bugfix; `docs:` is documentation. An optional conventional breaking-change `!` is a breaking signal. Classification is case-sensitive. Commit type is a hint, not evidence of interface compatibility. Merge, squash, revert, unknown or missing subjects and missing/unavailable history are ambiguous unless reliable reviewed metadata establishes the original change and dependency. Do not guess that ambiguous cross-area changes are independent.
- A single-area change is independent of unrelated area failures, provided the target revision has no unresolved dependency from earlier undeployed work. Changes to FE or BE alone therefore deploy independently. Documentation outside service paths does not cause a service deploy by itself.
- A `feat:` touching FE and BE in the same change requires BE success, including migrations, before FE. A feature touching BE and DPE requires DPE before BE; when all three are involved, use DPE → BE → FE. A feature touching FE and DPE without BE needs an explicitly reviewed dependency decision; do not invent a direct relationship. Different commits in a single push are evaluated separately; combine their required edges without treating unrelated commits as one feature.
- A cross-area `fix:` may still alter a contract. Require an explicit, reviewed compatibility/dependency declaration before treating it as independent; otherwise conservatively gate the affected downstream targets in DPE → BE → FE order. Breaking changes and ambiguous cross-area commits follow the same conservative rule. A reviewed declaration must be durable, tied to the exact change/revision and validated by CI; define its concrete format in the planner handoff. It cannot bypass required tests or claim compatibility unsupported by evidence.
- Resolve transitive prerequisites across pending revisions. If the dependency graph is ambiguous, cyclic, lacks history/markers, or requires a prerequisite revision that cannot be identified, block only affected targets with a clear actionable reason; independent eligible targets may proceed. If a newer single-area change is bundled with an unresolved older dependency in the same deployable revision, it cannot bypass that dependency. No partial-commit deployment is implied.
- Serialize overlapping production runs or otherwise prove target-level ordering and marker consistency. Retrying deploys outstanding eligible revisions without duplicate side effects or silently discarding an earlier dependency. Keep GitHub Actions as the sole deployment mechanism; do not change Fly resources or deploy as part of this spec.

## Acceptance criteria

- **P02-AC01** — A FE-only or BE-only change with no unresolved earlier dependency deploys despite an unrelated target failing; unchanged targets do not deploy. Each target's own tests and deployment gates still apply.
- **P02-AC02** — A single `feat:` or `feat(scope):` touching FE and BE blocks FE until BE succeeds; DPE+BE and all-three features observe the corresponding upstream order, including BE migrations. Upstream failure, cancellation or skipped required work blocks only dependent targets.
- **P02-AC03** — Classification handles `fix`, `feat`, `docs`, scopes and breaking markers. Cross-area fixes, breaking or ambiguous subjects do not silently bypass compatibility; reviewed declarations are revision-bound and invalid or absent declarations block or conservatively order affected targets.
- **P02-AC04** — Mixed pushes, multiple commits, merges/squashes, renames, deletions, earlier failed deployments and target-specific deployed markers produce the correct dependency plan; unavailable history or ambiguity is visible and cannot produce an unsafe independent deployment.
- **P02-AC05** — Per-target success markers advance only for that target's successful exact revision; retry and overlapping runs preserve ordering and do not forget unresolved dependencies. Workflow-only and manual-trigger behavior is explicit and tested.
- **P02-AC06** — Logs explain changed targets, classification, relevant revisions, selected dependencies and block reasons. A maintainer can inspect and retry without claiming failed, skipped or cancelled work succeeded.
- **P02-AC07** — Independent verification covers graph/classification logic with temporary Git histories and failure/cancellation scenarios, plus a GitHub Actions exercise at a named revision before live behavior is claimed. Catalog validation alone is not deployment evidence.

## Planner and implementation handoff

First assign the cross-repo planner: inspect P01, the production workflow, per-area deployment/test/migration jobs and both current contracts. Define the exact declaration format, trust/review boundary, commit/merge ancestry rules, marker bootstrap and manual/workflow-only trigger behavior. Specify safe graph construction across target baselines and an actionable recovery for missing history; resolve FE+DPE-only changes and conflicting declarations without guessing. Preserve existing API/data compatibility and do not infer it from commit labels. Return precise examples and task boundaries before implementation.

Then assign the shared CI/tooling implementation to an owner with explicit `.github/workflows/` and `tools/agent_workflow/` scope. Replace outdated ordering tests with behavior-based temporary-Git and workflow tests for AC01–AC06; preserve individual area tests, migration success and target markers. Run `python -m unittest discover -s tools/agent_workflow/tests -p test_deployment_workflows.py -v` and both catalog validations. Route API compatibility questions to FE/BE/payments owners; no runtime contract change is authorized by this spec.

Finally assign an independent verifier to evaluate AC01–AC07 against the delivered revision, reporting deterministic, GitHub Actions and live evidence separately. GitHub exercise needs an authorized safe environment and revision; production deployment remains a separate authorized CI/CD action. No Linear publication, commit, push or deployment is authorized by this planning document.

Delivery: ready for planning; verification: unverified. No dependency-aware workflow has been implemented or exercised.
