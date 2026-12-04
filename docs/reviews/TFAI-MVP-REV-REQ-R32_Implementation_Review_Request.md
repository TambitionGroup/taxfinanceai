# TFAI-MVP-REV-REQ-R32: blocking-only implementation review of the REV-031 corrections (R31-B01, R31-N01)

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-032` PR comment |
| Range | `9e2eaa5` (reviewed by REV-030) to the commit to review; the REV-031 corrections are `0e6b450..` that commit |
| Prior records | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-031.md` (REQUEST_CHANGES at `f09049f`: R31-B01 OPEN; advice R31-N01); `-030.md` (APPROVE) |
| Build notes | `docs/design/TFAI_R31_Corrections_Build_Note.md`; `docs/design/TFAI_Owner_Review_List_Build_Note.md` |
| Evidence | Builder FULL run named in the REVIEW-REQUEST comment; failing-first `evidence/r31/R31_failing_first_0e6b450.log` and `evidence/owner_list/OL_failing_first_821bed4.log`. Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-032, posted on PR #10 (D-16). Intended as the final implementation review of `governance/admission/REQUIRED_REVIEWS.json` |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether R31-B01 is closed and R31-N01 addressed; the exemption of exactly the Owner review list; the saved list; everything since `9e2eaa5`; anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-032` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-032: a BLOCKING-ONLY implementation review of the corrections to your record
TFAI-MVP-REV-CHATGPT-031 (REQUEST_CHANGES at f09049f: R31-B01 OPEN; advice R31-N01), covering all commits after
TFAI-MVP-REV-CHATGPT-030 (APPROVE at 9e2eaa5).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the changes are the range 9e2eaa5..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your records docs/reviews/independent/TFAI-MVP-REV-CHATGPT-031.md and -030.md and the builder's REVIEW-RESPONSE
   comment to REV-031.
2. docs/design/TFAI_R31_Corrections_Build_Note.md and docs/design/TFAI_Owner_Review_List_Build_Note.md.
3. The code: operations/admission.py (OWNER_CONFIG_FILES, changed_paths and the unreviewed-change check in
   check_reviews); ops/release_record.py (OWNER_CONFIG_FILES, _git_paths and the code-change check);
   docs/runbook/TFAI_Runbook.md §8.3 and §9;
   governance/admission/REQUIRED_REVIEWS.json (saved at the Owner's instruction) and REQUIRED_REVIEWS.proposed.json.
4. The tests: tests/test_d15_corrections.py (R31-B01, R31-N01, OWNER-LIST and the D15-LIST real chain),
   tests/test_b22_release.py (T12-05), tests/coverage_declarations.csv, tests/data/review_requests/ (REV-030 request).

For R31-B01 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required correction: both gates must list every
added, deleted, modified or type-changed path losslessly (no rename detection, NUL-delimited, nothing stripped),
keep the exact one-file exemption and the existing prefixes, and refuse on a failed diff; check whether the cited
regressions (a governance file and a code file moved onto the absent list path, whitespace-bearing siblings, list
addition/modification controls, failed diff) exercise the failure with the actual check_reviews and build_record.
Say whether R31-N01 is addressed (the exact saved list tested; the REV-012 difference stated; runbook §9 aligned).
Confirm or reopen H2I-B04 and the REV-030 dispositions. Report any new blocking defect (tenant isolation, evidence integrity, authorization, admission or
deployment gates).

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-032
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row, no extra pipe):
| Record ID | TFAI-MVP-REV-CHATGPT-032 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent implementation review of the REV-031 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of R31-B01, H2I-B04, R14-B01, R14-B02, R16-B01 and D06D-R01, ID in the first column and, in the second column, a
   state that is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. New blocking findings only if any, IDs R32-B01, ..., state OPEN, each with location, failure scenario and
   required change.
3. Non-blocking advice only where it prevents a likely defect, IDs R32-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```
