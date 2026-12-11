# TFAI-MVP-REV-REQ-DEV06D2: blocking-only delta review of the REV-012 corrections

| Field | Value |
|---|---|
| PR / branch | #10, `dev/sprint-04` |
| Code head under review | see the PR comment (corrections commit after `cc87a0b`) |
| Builder evidence | `evidence/runs/<run_id>/` named in the PR comment. BUILDER evidence only |
| Items | D06D-R01 to D06D-R05 (REV-012 §2), regression tests REV-012 §6 |
| Record to produce | TFAI-MVP-REV-CHATGPT-016 |

The corrections are recorded in `docs/design/TFAI_DEV06D_REV012_Corrections_Note.md`. That note also maps each REV-012 §6 regression ID to a test and a TEST ID.

This branch also merges the S03R / REV-013 corrections from `dev/sprint-03` (PR #9, under REV-015). That merge required these ports:
- `api/migrations/0003_b19_quarantine_call.py` depends on `api/0003_s03r_connection`;
- `api/sql/b19_quarantine_call.sql` sets `app.connection_id`;
- the B-17/B-19 run start and run result carry the connection binding.

## Prompt for ChatGPT

```text
You are the independent reviewer for TaxFinanceAI (walter-luo/taxfinanceai). Produce record TFAI-MVP-REV-CHATGPT-016:
a blocking-only delta review of PR #10 (dev/sprint-04) at the code head named in the latest builder PR comment, against
your REV-012 findings D06D-R01 to D06D-R05. Read docs/reviews/TFAI-MVP-REV-REQ-DEV06D2_Delta_Review_Request.md,
docs/design/TFAI_DEV06D_REV012_Corrections_Note.md, operations/sql/rev012_corrections.sql, operations/backup.py
(verify_into, _reconcile_inventory, _restore_fence, restore), operations/integrity.py, and
tests/test_rev012_corrections.py. Evidence: the run named in the PR comment (builder only).
Also check that the REV-013 ports in this branch (api/sql/b19_quarantine_call.sql connection binding; B-17/B-19 run
start and result) do not regress tenant isolation.
Report blocking findings only (tenant isolation, financial data integrity, authorization) with file:line, failure
scenario and required correction; state CLOSED / PARTIALLY_CLOSED / OPEN per item. Do not modify the repository or
mark anything accepted.
```
