# Owner review list saved; list exempt from the post-review change checks

| Field | Value |
|---|---|
| Work packet | DEV-06G follow-up after TFAI-MVP-REV-CHATGPT-030 (APPROVE at `9e2eaa5`) |
| Owner instruction | 2026-12-04 06:03 America/Toronto: put the required-review list in the repository and request the implementation review |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; nothing deployed; synthetic data only |
| Range | `9e2eaa5..` the commit to review: `2575567` (REV-030 stored), `821bed4` (REV-030 ids in the proposed list, REV-030 request test data, real-chain case), this change |
| Code | `operations/admission.py` (`OWNER_CONFIG_FILES`, unreviewed-change check); `ops/release_record.py` (`OWNER_CONFIG_FILES`, code-change check) |
| Configuration | `governance/admission/REQUIRED_REVIEWS.json` (new; saved at the Owner's instruction; `provenance_confirmed` false everywhere; REV-030 last as the implementation review) |
| Tests | `tests/test_d15_corrections.py` (`OWNER-LIST`, `D15-LIST` real chain through REV-030); `tests/test_b22_release.py` (T12-05: the list may change after the tested commit); `tests/coverage_declarations.csv` (T12-05 case) |
| Docs | runbook §8.3 step 1 |

## 1. Problem

The required-review list must name the final implementation review as its last record, and the admission check refuses any change after that review's commit outside `evidence/`, `release/` and `docs/reviews/`. The list sits in `governance/admission/`. Saving or completing the list after the review that it names was therefore itself an unreviewed change: a circular requirement that no sequence of commits could satisfy. REV-029's dry run showed it (`unreviewed change after TFAI-MVP-REV-CHATGPT-029: REQUIRED_REVIEWS.proposed.json`). The release record had the same rule for the list.

## 2. Change

Exactly `governance/admission/REQUIRED_REVIEWS.json` is exempt from the admission unreviewed-change check and from the release record's code-change check. The list is configuration, not code. Its integrity comes from the Owner typing its SHA-256 at admission (`--approve-review-list`), and every record it names is still fetched and checked against its stored copy. No other path is exempt: `REQUIRED_REVIEWS.json.bak`, any other file under `governance/`, and any code file still refuse. The proposed file is not exempt.

## 3. Regression cases

- `test_the_owner_review_list_may_be_saved_after_the_final_review`. Setup: a shared clone of this repository with one commit on `2575567`, run against the real chain REV-019..029, REV-014..016 and REV-030, with provenance assumed.
  - Adding `REQUIRED_REVIEWS.json`: every check passes.
  - Adding `REQUIRED_REVIEWS.json.bak`, `governance/admission/OTHER.json` or changing `operations/admission.py`: refused as an unreviewed change.
- `test_the_owner_review_list_may_change_after_the_tested_commit` (T12-05):
  - The list committed after the evidence: the record is built.
  - Another governance file: refused.
- Run first before the code change (tests only, on `821bed4`): `evidence/owner_list/OL_failing_first_821bed4.log`. The two cases failed with exactly the circular refusals; the traceability case passed.

## 4. Remaining limitations

`provenance_confirmed` is false for every record until the Owner confirms it; editing it later needs no further review. When REV-031 is recorded, it is appended to the list as the implementation review. Admission also needs a release evidence run descending from the final reviewed commit, without skipped tests (Docker available), plus the compliance decision, drill with tested backup restore and deployment record (runbook §8.3). Builder evidence only.
