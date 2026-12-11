# TFAI-MVP-REV-REQ-R31: blocking-only implementation review of the saved Owner review list and the post-REV-030 commits

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-031` PR comment |
| Range | `9e2eaa5` (reviewed by REV-030) to the commit to review |
| Prior record | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-030.md` (APPROVE: R14-B01, R14-B02, R16-B01, D06D-R01 CLOSED; H2I-B04 NOT REOPENED) |
| Build note | `docs/design/TFAI_Owner_Review_List_Build_Note.md` |
| Evidence | Builder FULL run named in the REVIEW-REQUEST comment; failing-first `evidence/owner_list/OL_failing_first_821bed4.log`. Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-031, posted on PR #10 (D-16). Intended as the final implementation review of `governance/admission/REQUIRED_REVIEWS.json` |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: the exemption of exactly the Owner review list from the post-review change checks; the saved list; the test and configuration changes since `9e2eaa5`; anything they make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-031` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-031: a BLOCKING-ONLY implementation review of the commits after your record
TFAI-MVP-REV-CHATGPT-030 (APPROVE at 9e2eaa5: R14-B01, R14-B02, R16-B01 and D06D-R01 CLOSED; H2I-B04 NOT REOPENED).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the changes are the range 9e2eaa5..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-030.md and the builder's REVIEW-RESPONSE comment to it.
2. docs/design/TFAI_Owner_Review_List_Build_Note.md.
3. The code: operations/admission.py (OWNER_CONFIG_FILES and the unreviewed-change check in check_reviews);
   ops/release_record.py (OWNER_CONFIG_FILES and the code-change check); docs/runbook/TFAI_Runbook.md §8.3;
   governance/admission/REQUIRED_REVIEWS.json (saved at the Owner's instruction) and REQUIRED_REVIEWS.proposed.json.
4. The tests: tests/test_d15_corrections.py (OWNER-LIST and the D15-LIST real chain through REV-030),
   tests/test_b22_release.py (T12-05), tests/coverage_declarations.csv, tests/data/review_requests/ (REV-030 request).

Decide whether exempting exactly governance/admission/REQUIRED_REVIEWS.json from the admission unreviewed-change
check and from the release record's code-change check is sound: the list is approved by the Owner's typed SHA-256 at
admission and must name the final implementation review, so it can only be completed after that review. Check that
no other path is exempted (a sibling file, another governance file, code), that the list content cannot weaken
admission (mandatory D-15 records, all fetched blockers reconciled, final APPROVE last, stored-copy and designation
checks), and that the saved list matches the records and review order. Confirm or reopen H2I-B04 and the REV-030
dispositions. Report any new blocking defect (tenant isolation, evidence integrity, authorization, admission or
deployment gates).

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-031
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row, no extra pipe):
| Record ID | TFAI-MVP-REV-CHATGPT-031 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent implementation review of the Owner review list exemption, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B04, R14-B01, R14-B02, R16-B01 and D06D-R01, ID in the first column and, in the second column, a
   state that is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. New blocking findings only if any, IDs R31-B01, ..., state OPEN, each with location, failure scenario and
   required change.
3. Non-blocking advice only where it prevents a likely defect, IDs R31-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```
