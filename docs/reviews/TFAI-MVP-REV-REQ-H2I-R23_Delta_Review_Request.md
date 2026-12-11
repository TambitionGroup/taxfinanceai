# TFAI-MVP-REV-REQ-H2I-R23: blocking-only delta review of the REV-023 corrections

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-024` PR comment |
| Range | `3bf01bb` (REV-023 stored) to the commit to review; the full H-2 implementation is `aa5aecf..` that commit |
| Prior record | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-023.md` (REQUEST_CHANGES: H2I-B01 CLOSED; H2I-B02 to H2I-B08 PARTIALLY_CLOSED; H2J-B01 OPEN; advice H2J-N01) |
| Builder response | the `REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-023` PR comment; build note `docs/design/TFAI_H2_R23_Corrections_Build_Note.md` |
| Evidence | Builder FULL run `evidence/runs/20261201T181450Z-8377bf` at `929abb0` (660 passed, 2 skipped, smoke OK); failing-first `evidence/h2/R23_failing_first_3bf01bb.log` (17 of the new cases failed at `3bf01bb`). Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-024, posted on PR #10 (D-16) |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether H2I-B02 to H2I-B08 and H2J-B01 are closed, that H2I-B01 and the earlier closures still hold, and anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-024` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-024: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-023 (REQUEST_CHANGES: H2I-B01 CLOSED; H2I-B02 to H2I-B08 PARTIALLY_CLOSED; H2J-B01 OPEN).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the corrections are the range 3bf01bb..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-023.md and the builder's
   REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-023 comment on PR #10.
2. docs/design/TFAI_H2_R23_Corrections_Build_Note.md (section 1: the four underlying causes; section 2: correction
   and regression cases per finding; section 3: builder interpretations; section 4: remaining limitations).
3. The code: api/sql/r23_api_dispatch.sql (the one dispatcher tfai_api_call, the channel entry steps and the
   protected entry table), operations/sql/h2_r23_corrections.sql (fence-first bound writers, Operator operation
   binding, bound EXPORTS generation, drill execution, admission), sources/custody.py (OperatorDB.operation_open,
   OperatorDB.fenced, custody.operation), sources/management/_custody_cli.py (gate), operations/admission.py
   (sequence_problems, designated_commit, dispositions, is_ancestor), docs/design/TFAI_Lock_Order.json;
   tests/test_h2_r23_corrections.py (cases traced with @finding; the concurrency cases block a real lock or Drive
   call and wait for PostgreSQL to report the full operation waiting), tests/test_lock_order.py, and the changed
   tests/test_h2_r22_corrections.py, tests/test_h2_i5_admission.py, tests/test_h2_i3_export.py,
   tests/test_h2_i1_custody.py, tests/conftest.py and tests/h2.py.
4. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) and the H-2 design revision 6 with amendment A-1
   where a correction depends on them.

For each of H2I-B02 to H2I-B08 and H2J-B01 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required
correction, and whether the cited regression cases exercise the stated failure scenario with the actual
operations. Confirm or reopen H2I-B01. Report any new blocking defect the corrections introduce (tenant
isolation, evidence integrity, authorization, admission or deployment gates). Check in particular: the
dispatcher in api/sql/r23_api_dispatch.sql against the reviewed B-19 contract; that no runtime-callable function
accepts a channel or client label as an argument and that tfai_call_entry_open cannot be used to obtain more than
its own entry point; the linearization point (checks after every lock, again after the tool); that the bound
writers take the fence before validating the binding; the operation binding of every custody commit and its
interaction with the compliance lock; the locks held across an upload (OperatorDB.fenced) and the lock order;
the review-order rules and D-15 enforcement; that health and sign-out stay available in maintenance.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-024
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format):
| Record ID | TFAI-MVP-REV-CHATGPT-024 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent delta review of the REV-023 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B01 to H2I-B08 and H2J-B01, ID in the first column and, in the second column, a state that
   starts with CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED (followed by " — <reason>" where useful).
2. A table of the earlier H-2 findings (H2-B01 to H2-B11, H2R3-B01 to H2R3-B05, H2R4-B01 to H2R4-B04,
   H2R5-B01), ID in the first column and a state that starts with CLOSED, OPEN or NOT REOPENED in the second.
3. New blocking findings only if any, IDs H2K-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs H2K-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```

## Expected output format

As in the prompt. The first line, the `Commit reviewed` and `Verdict` rows (each exactly once) and the finding tables (ID in the first column, a state starting with a known disposition in the second) are machine-read by the admission check (`operations/admission.py`), which now refuses a repeated row or an unknown state for a blocking finding. After the record is posted, the builder stores it verbatim under `docs/reviews/independent/` with the D-16 header and replies with the storing commit.
