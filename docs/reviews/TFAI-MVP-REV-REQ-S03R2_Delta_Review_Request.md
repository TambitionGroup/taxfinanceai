# TFAI-MVP-REV-REQ-S03R2: blocking-only delta review of the REV-013 corrections

| Field | Value |
|---|---|
| PR / branch | #9, `dev/sprint-03` |
| Code head under review | `546e6e0`. The corrections are in `f6797b5`; `546e6e0` only removes `worker/node_modules`, which entered `f6797b5` by mistake (third-party packages, no project code). Reviews the delta from `baf7dfa`, including the S03R-02 follow-up `8e83869` |
| Builder evidence | `evidence/runs/20261127T034147Z-0ab3aa/` on `546e6e0`. FULL scope, 441/441 passed, clean tree, SMOKE_OK, 0 outbound attempts. Also `evidence/runs/20261127T033510Z-4eb8e1/` on `f6797b5`. BUILDER evidence only |
| Items | S03R-01 and D01, S03R-02 and D02, S03R-06, S03R-07 (REV-013 §8). S03R-03/04/05 are not reopened |
| Record to produce | TFAI-MVP-REV-CHATGPT-015 |

## What changed

The corrections are recorded in `docs/design/TFAI_S03R_Corrections_Note.md`, section "REV-013 corrections". The code is in these files:

- `proposals/sql/s03r_corrections.sql`:
  - `tfai_check_i13`;
  - `tfai_readback_compute`;
  - the run start and run result functions;
  - the new column `tfai_task_run.initiated_connection`.
- `api/sql/s03r_api_call.sql`: a new reviewed boundary file (call contract plus `app.connection_id`). Migration `api/0003_s03r_connection`.
- `tests/test_s03r_corrections.py`: the `test_rev013_*` regressions and `test_s03r02_designation_that_waited_for_a_profile_change_keeps_that_change`.

On S03R-07, the original rule is kept: the live-run relay is bound to the initiating logical connection (session). No Owner approval of the user rule is needed.

## Prompt for ChatGPT

```text
You are the independent reviewer for TaxFinanceAI (walter-luo/taxfinanceai). Produce record TFAI-MVP-REV-CHATGPT-015:
a blocking-only delta review of PR #9 (dev/sprint-03) at code head 546e6e0 (corrections in f6797b5; 546e6e0 only removes mistakenly committed worker/node_modules) against your REV-013 remaining items:
S03R-01 with D01 (I-13 exit state and approval binding), S03R-02 with D02 (verify follow-up 8e83869 and the
designation/attestation serialization), S03R-06 (identity namespace) and S03R-07 (session relay). Read
docs/reviews/TFAI-MVP-REV-REQ-S03R2_Delta_Review_Request.md, docs/design/TFAI_S03R_Corrections_Note.md
("REV-013 corrections"), proposals/sql/s03r_corrections.sql, api/sql/s03r_api_call.sql and the test_rev013_* tests in
tests/test_s03r_corrections.py. Evidence: evidence/runs/20261127T034147Z-0ab3aa/ (builder only).
Report blocking findings only (tenant isolation, financial data integrity, authorization) with file:line, failure
scenario and required correction; state CLOSED / PARTIALLY_CLOSED / OPEN per item; do not reopen S03R-03/04/05
unless a regression is introduced. Do not modify the repository or mark anything accepted.
```
