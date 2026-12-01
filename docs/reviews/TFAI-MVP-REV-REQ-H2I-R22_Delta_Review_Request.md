# TFAI-MVP-REV-REQ-H2I-R22: blocking-only delta review of the REV-022 corrections

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-023` PR comment |
| Range | `c27ed11` (REV-022 stored) to the commit to review; the full H-2 implementation is `aa5aecf..` that commit |
| Prior record | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-022.md` (REQUEST_CHANGES, H2I-B01 to H2I-B08 OPEN) |
| Builder response | the `REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-022` PR comment; build note `docs/design/TFAI_H2_R22_Corrections_Build_Note.md` |
| Evidence | Builder FULL run `evidence/runs/20261201T155320Z-1b4de8` at `691b243` (638 passed, 2 skipped); failing-first `evidence/h2/R22_failing_first_c27ed11.log`. Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-023, posted on PR #10 (D-16) |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether H2I-B01 to H2I-B08 are closed, and anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-023` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-023: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-022 (H-2 implementation, REQUEST_CHANGES, H2I-B01 to H2I-B08 OPEN).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the corrections are the range c27ed11..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-022.md and the builder's
   REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-022 comment on PR #10.
2. docs/design/TFAI_H2_R22_Corrections_Build_Note.md (section 1: correction and regression cases per finding;
   section 2: builder interpretations).
3. The code: operations/sql/h2_r22_corrections.sql, api/sql/r22_api_dispatch.sql, operations/admission.py,
   sources/custody.py, sources/management/_custody_cli.py and the custody commands, worker/src/web.js, db.js,
   app.js; tests/test_h2_r22_corrections.py (cases traced to findings with @finding), the changed
   tests/test_h2_i5_admission.py and worker/test/worker.test.mjs.
4. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) and the H-2 design revision 6 with amendment A-1
   where a correction depends on them.

For each of H2I-B01 to H2I-B08 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required correction, and
whether the cited regression cases exercise the stated failure scenario. Report any new blocking defect the
corrections introduce (tenant isolation, evidence integrity, authorization, admission or deployment gates).
Check in particular: the dispatcher copy of the reviewed call contract (api/sql/r22_api_dispatch.sql) against
the B-19 contract; the synthetic-drill compliance exception; the lock ordering (backup, compliance, registry,
session, export, identity locks); D-15 enforcement; that sign-out is not fenced by maintenance.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-023
then a header table with exactly these rows (one row per line, "| Field | Value |" format):
| Record ID | TFAI-MVP-REV-CHATGPT-023 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent delta review of the REV-022 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B01 to H2I-B08, ID in the first column and CLOSED, PARTIALLY_CLOSED — <reason> or
   OPEN — <reason> in the second.
2. A table of the earlier H-2 findings that REV-022 reopened (H2-B01, H2-B02, H2-B04, H2-B05, H2-B07, H2-B09,
   H2-B10, H2-B11, H2R3-B01, H2R3-B03, H2R3-B05, H2R4-B01, H2R4-B03, H2R4-B04), ID in the first column and
   CLOSED or OPEN — <reason> in the second; and the ones REV-022 left NOT REOPENED with NOT REOPENED unless a
   correction affects them.
3. New blocking findings only if any, IDs H2J-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs H2J-N01, ...
Do not modify any repository except posting this one comment on PR #10; do not merge; do not mark anything
accepted. Only the Owner accepts work.
```

## Expected output format

As in the prompt. The first line, the `Commit reviewed` and `Verdict` rows and the finding tables (ID in the first column, disposition in the second) are machine-read by the admission check (`operations/admission.py`). After the record is posted, the builder stores it verbatim under `docs/reviews/independent/` with the D-16 header and replies with the storing commit.
