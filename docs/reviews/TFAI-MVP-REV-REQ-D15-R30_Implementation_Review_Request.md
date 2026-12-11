# TFAI-MVP-REV-REQ-D15-R30: blocking-only implementation review of the D-15 corrections (REV-014, REV-016)

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-030` PR comment |
| Range | `38c8a93` (REV-014, REV-015 and REV-016 stored) to the commit to review |
| Prior records | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-014.md` (REQUEST_CHANGES: R14-B01, R14-B02 OPEN), `-015.md` (APPROVE), `-016.md` (REQUEST_CHANGES: R16-B01 OPEN; D06D-R01 OPEN through R16-B01); `-029.md` (APPROVE; every H-2 finding CLOSED) |
| Builder responses | the `REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-014`, `-015` and `-016` PR comments; build note `docs/design/TFAI_D15_Corrections_Build_Note.md` |
| Evidence | Builder FULL run named in the REVIEW-REQUEST comment; failing-first `evidence/d15/D15_failing_first_38c8a93.log`. Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-030, posted on PR #10 (D-16). Proposed as the implementation review of the required-review list (`governance/admission/REQUIRED_REVIEWS.proposed.json`, still PROPOSED) |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether R14-B01, R14-B02 and R16-B01 are closed; that the admission review-order change (D-16 records by record comment id) does not reopen H2I-B04; that the REV-014/015/016 and REV-029 closures still hold; anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-030` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-030: a BLOCKING-ONLY implementation review of the corrections to your D-15 records
TFAI-MVP-REV-CHATGPT-014 (REQUEST_CHANGES: R14-B01, R14-B02 OPEN) and TFAI-MVP-REV-CHATGPT-016 (REQUEST_CHANGES:
R16-B01 OPEN; D06D-R01 OPEN through R16-B01). TFAI-MVP-REV-CHATGPT-015 was APPROVE and TFAI-MVP-REV-CHATGPT-029 was
APPROVE with every H-2 finding CLOSED.

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the corrections are the range 38c8a93..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your records docs/reviews/independent/TFAI-MVP-REV-CHATGPT-014.md, -015.md and -016.md and the builder's
   REVIEW-RESPONSE comments for each on PR #10.
2. docs/design/TFAI_D15_Corrections_Build_Note.md (section 1: cause, correction and regression cases per finding;
   section 2: builder interpretations; section 3: remaining limitations).
3. The code: skills/sql/r14_manual_result.sql (migration skills/0005_r14_manual_result); ops/release_record.py and
   tools/derive_test_status.py (derive, render); operations/sql/r16_release_gate.sql (migration
   operations/0009_r16_release_gate); operations/admission.py (sequence_problems); docs/runbook/TFAI_Runbook.md §8.3;
   governance/admission/REQUIRED_REVIEWS.proposed.json.
4. The tests: tests/test_d15_corrections.py (cases traced with @finding), tests/test_b22_release.py (T12-05),
   tests/test_b23_manual_provider.py, tests/test_rev012_corrections.py, tests/b19_world.py (company RBX),
   tests/test_h2_r23_corrections.py (review-order cases) and tests/data/review_requests/ (the real REVIEW-REQUEST
   comments of REV-019 to REV-029 and REV-014 to REV-016, stored with a D-16 header).
5. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) where a correction depends on it.

For R14-B01, R14-B02 and R16-B01 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required correction, and
whether the cited regression cases exercise the stated failure scenario with the actual code. Check in particular:
- R14-B01: no response association or RUN_MANUAL_RESPONSE audit unless the initiating user on the initiating
  connection relays a live run with an active initiator; expiry recovery and the inactive-initiator rejection leave
  the evidence unbound; a direct call of tfai_run_result_core cannot bind an ineligible source or supply an output
  other than the source text.
- R14-B02: the complete prescribed evidence set is required; run_validation.json must equal a fresh validation;
  the derived TEST/RTM files and derived_status.json must equal a fresh derivation; builder status only for IDs the
  run executed; independent status never read from builder evidence.
- R16-B01: the release gate covers every snapshot named by the release checks of the company and backup, in the
  release transaction; the fallback still works when its evidence is recoverable.
- The review-order change: D-16 records ordered by record comment id (requests may precede the record of a review
  running beside them; each request before its own record; reviewed-commit ancestry unchanged); pre-D-16 records by
  number. State whether H2I-B04 is reopened.
Confirm or reopen D06D-R01 and the REV-014/015/016 and REV-029 dispositions. Report any new blocking defect the
corrections introduce (tenant isolation, evidence integrity, authorization, admission or deployment gates).

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-030
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row, no extra pipe):
| Record ID | TFAI-MVP-REV-CHATGPT-030 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent implementation review of the D-15 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of R14-B01, R14-B02, R16-B01 and D06D-R01, ID in the first column and, in the second column, a state
   that is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. A table of H2I-B04 and any other earlier finding you reopen, ID in the first column and a state that is exactly
   CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>", in the second.
3. New blocking findings only if any, IDs R30-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs R30-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```
