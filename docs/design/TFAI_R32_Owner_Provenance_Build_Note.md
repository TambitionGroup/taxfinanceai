# After REV-032: Owner provenance confirmation, completed review list (R32-N01), stable list check

| Field | Value |
|---|---|
| Review | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-032.md` (APPROVE at `30ad793`; R31-B01 CLOSED; no new finding; advice R32-N01; reviewer tests NOT EXECUTED) |
| Owner instruction | 2026-12-04 07:19 America/Toronto: "你认为确认来源，就是确认来源" (the builder confirms provenance on the Owner's behalf) and continue automatically after each review |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; nothing deployed; synthetic data only |
| Commits | `158b3fc` (provenance confirmed; the saved-list test no longer asserts unconfirmed flags), `3c93f10` (REV-032 stored), the commit to review (list completion, request copies, stable list check) |
| Configuration | `governance/admission/REQUIRED_REVIEWS.json`: `provenance_confirmed` true for every record; REV-031 (REQUEST_CHANGES) and REV-032 (APPROVE) appended in comment order; REV-032 the final implementation review for now; `R31-B01` added to the findings. `REQUIRED_REVIEWS.proposed.json` marked SUPERSEDED |
| Docs | `docs/reviews/requests/TFAI-MVP-REV-CHATGPT-031.request.md`, `-032.request.md` (the real request comments, D-16 header) |
| Tests | `tests/test_d15_corrections.py` (`test_r31_n01_the_saved_owner_list_itself_passes_every_review_check` made generic); `tests/test_h2_i5_admission.py` (`real_request` also reads `docs/reviews/requests/`) |

## 1. Provenance

Before setting each flag, the builder checked every listed record live against PR #10:
- The 15 D-16 records: the request and record comments' first lines, the record body byte-identical to the stored copy and its header SHA-256, the request before the record, both comments never edited, and the PR #10 link.
- The 2 pre-D-16 records: the pinned files carry their record ids.

REV-031 and REV-032 got the same check before they were appended. Approval of the list is still the Owner's typed SHA-256 at admission.

## 2. Why another review is needed, and why it is the last change of this kind

`158b3fc` changes a test: the REV-031 version asserted the flags false. That is a change after REV-032's reviewed commit, so REV-032 cannot be the final implementation review for admission. This commit is reviewed as REV-033.

To stop every later list update from needing a review:
- Request comments are now stored under `docs/reviews/requests/`, a successor path.
- The saved-list test no longer pins a record number. It verifies the saved list as it stands: every record, exactly one final implementation review, last. It does so in the admission situation: the final review's reviewed commit, plus only the stored records and the list.

After REV-033 is recorded, completing the list needs no code or test change. It means appending REV-033, storing its record and request under `docs/reviews/`, and confirming its provenance by the same live check.

## 3. Tests and evidence

Full suite and builder FULL run: see the evidence commit named in the review request. There is no failing-first log: no defect is corrected; the change is configuration plus a test that is now more general.
