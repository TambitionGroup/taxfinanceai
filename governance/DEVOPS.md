# TaxFinanceAI — GitHub-based dual-AI DEVOPS

## Authority and scope

TFAI-DEC-DEVOPS-001 V1.0–V1.2 approves infrastructure migration only. [TFAI-DEC-DEVOPS-002 V1.0](decisions/TFAI-DEC-DEVOPS-002.md) records the subsequent Owner-approved separation of integration and acceptance, including the specific PR #1 integration disposition; it does not establish prior merge authority or enlarge development scope. Development baseline MVP 0.2; DEV-06A, B-01 through B-03. FSD/RTM/TEST are candidates until independently accepted. Product Owner controls scope, costs, acceptance, merge and release. No paid APIs, production data, deployment or public release. Use synthetic data only.

## Branches and handoff

- main: controlled integration branch for governance, approved design baselines and explicitly Owner-authorized product integration commits. Initial README history preserved. Integration before CP-06 is permitted only in the private synthetic-data development environment with explicit Owner authorization. Product code in main is not automatically accepted, released or deployable.
- dev/sprint-NN (currently dev/sprint-01): Claude builder history, implementation and corrections.
- qa/sprint-NN (currently qa/sprint-01): independent review/test evidence of the Sprint 01 period; no builder-code modifications.
- PR: exact dev head under review. Issues carry defect ID, severity, requirement, evidence, reproduction and required correction; link retest evidence and closure.
- Three-way commit mapping identifies original, sanitized and API-replayed revisions. The original and sanitized bundles remain in private custody outside GitHub. API replay changes author/committer metadata, signatures and SHA; corresponding product trees are identical.

## Checkpoint protocol

Default CHECKPOINT mode. MANUAL is a procedural one-stage selection. AUTO is disabled, not implemented and not authorized. This is a durable handoff protocol, not an unattended AI orchestration engine.

| ID | Stage | Executor |
|---|---|---|
| CP-01 | Development | Claude |
| CP-02 | Independent code/design review | Claude Sonnet 5.6 at effort high, in a fresh session ([TFAI-DEC-DEVOPS-005](decisions/TFAI-DEC-DEVOPS-005.md)) |
| CP-03 | Independent testing | The same reviewer with runs on GitHub ([TFAI-DEC-DEVOPS-006](decisions/TFAI-DEC-DEVOPS-006.md)), or separately authorized manual CI |
| CP-04 | Correction | Claude |
| CP-05 | Independent retest | The same reviewer with runs on GitHub ([TFAI-DEC-DEVOPS-006](decisions/TFAI-DEC-DEVOPS-006.md)), or separately authorized manual CI |
| CP-06 | Acceptance | Product Owner |

The authoritative active checkpoint is on the QA branch after migration; main contains the initialization record. Each update records sprint, authorized scope, source/target SHA, mode, executor, test scope, evidence references, status, open defects, authorization reference, and next eligible checkpoint. Read the latest record and verify current branch/PR head before resuming. A changed SHA invalidates prior approval/evidence for the changed revision; independently determine necessary regression. Never skip prerequisites merely by selecting a later checkpoint.

## Independent review by phase (Owner rule, 2026-12-18)

The Owner's standing rule (project thread, 2026-12-18 05:01 UTC) sets when CP-02 happens. Since 2026-12-25 the reviewer is Claude Sonnet 5.6 at effort high, in a fresh session that does not know the builder's conclusions, and no longer ChatGPT ([TFAI-DEC-DEVOPS-005](decisions/TFAI-DEC-DEVOPS-005.md)); the Owner copies nothing between hosts. The review is by phase, normally once per phase. Claude, the builder, decides when a phase is ready and writes the review prompt, which names the exact commit. The reviewer works on a copy, changes no builder code and reports its findings; the builder records each finding and its disposition in the pull request body and the build note, not in GitHub comments. At most three rounds. Only findings that lose data, give wrong amounts or results, or open a security hole are corrected; the rest is recorded for the next version, with its real impact. Every merge needs an explicit instruction from Claude to the Owner that names the pull request, its head commit and the merge method (a merge commit, one pull request at a time); the Owner merges. This rule sets the timing of independent review only: builder evidence stays builder evidence, and the Owner still authorizes every merge and accepts.

## Testing and cost

All tests run on GitHub, none in the environment of an AI, also those of an independent review ([TFAI-DEC-DEVOPS-006](decisions/TFAI-DEC-DEVOPS-006.md), 2026-12-25, which also lists what GitHub cannot run). Automatic CI ([TFAI-DEC-DEVOPS-004](decisions/TFAI-DEC-DEVOPS-004.md), 2026-12-25, which changes the triggers of TFAI-DEC-DEVOPS-003): `.github/workflows/ci.yml` runs only the tests related to a push while a pull request is a draft (`quick`), and the full test suite (`full`) when the pull request is marked ready for review, on every push while it is ready, each night on main when main has changed, and by hand (`workflow_dispatch`); a run by hand can also be limited to tests given by name (`named`), which never counts as a full run. The full suite must have passed on the exact head commit before a merge. It uses standard GitHub-hosted runners, free for this public repository; its results are builder evidence only, never independent testing or acceptance. The Owner's checkpoint workflow (`manual-ci.yml`) is on main and has only workflow_dispatch; the rest of this paragraph and the next describe it. Owner selects CP-03 or CP-05, exact current dev/QA SHA, unique execution reference, test scope and bounded runtime. The workflow checks the target against fetched branch tips, uses official PostgreSQL 17 service, locked Python dependencies, pinned action commit SHAs, read-only repository permissions, no persisted checkout credentials and seven-day evidence retention. PostgreSQL image tag and Python patch are not digest/exact-patch pinned; capture actual versions. The checkpoint workflow has not run (0 runs, checked 2026-12-18). The test scopes map to existing Sprint 01 tests: unit_scaffold and targeted_b01 run B-01 (includes real DB tests); targeted_b02/security run isolation and membership tests; targeted_b03 runs membership; integration runs full pytest suite; installation_smoke runs fresh install; full_regression runs both. No claim of separate pure unit or broader security suites. Only GitHub-hosted is enabled. No self-hosted runner configured.

Concurrency prevents simultaneous CI jobs; it is not a persistent duplicate-run registry. Owner must avoid duplicate execution references and check account-wide Actions allowance/storage before dispatch. The execution reference is recorded, not cryptographically validated as Owner approval. Additional spending CAD 0; account budget was previously reported blocked at zero but must be verified in Billing by Owner. No workflow execution authorized in this migration. No auto merge or auto deploy; the automatic test runs of TFAI-DEC-DEVOPS-004 are the only automatic workflow execution. GitHub Free private branch protection is not assumed; branch and Owner approval controls are procedural, not enforced against a privileged user.

## Review by the Claude API

[TFAI-DEC-DEVOPS-008](decisions/TFAI-DEC-DEVOPS-008.md) (2027-01-02): `.github/workflows/api-review.yml` lets the Claude API do one review round of a pull request. It is started by hand, from main only, and names the pull request, its exact head commit and the round. It does round 2 and 3, which look only at the corrections, and round 1 when ChatGPT gives no result. It reviews and runs no test. No blocking finding ends the review; round 3 is the last. An incomplete round never counts as passed, and no other model takes over inside it.

In the full pass the same workflow reviews a block, a named list of files that is read whole, at effort extra high and without the limit of three rounds ([TFAI-DEC-DEVOPS-009](decisions/TFAI-DEC-DEVOPS-009.md), 2027-01-02).

## Acceptance and traceability

Requirement -> design -> code -> test -> acceptance. Distinguish builder-reported tests from independently executed tests. Evidence records exact commit, environment, commands, outcomes, blockers and artifact links. Never mark blocked/unrun cases as PASS. Record implementation, builder testing, integration, independent review, independent testing, acceptance and release status separately. Every product merge requires explicit Owner authorization for the exact revision; integration cannot skip CP-02/CP-03 or required CP-04/CP-05. CP-06 is an explicit Owner acceptance of an exact commit with corresponding independent verification and defect disposition evidence. Only an explicitly accepted and separately release-authorized revision may be released or deployed. The existing prohibition on production data, deployment and public release remains in force until separately authorized. Do not change license or visibility without separate approval.
