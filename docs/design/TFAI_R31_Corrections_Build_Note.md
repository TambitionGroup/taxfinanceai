# REV-031 corrections: R31-B01 lossless changed-path checks; advice R31-N01

| Field | Value |
|---|---|
| Review | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-031.md` (REQUEST_CHANGES at `f09049f`; the reviewer executed isolated synthetic Git path cases and the pinned `check_reviews`; the repository suite was not executed by the reviewer): H2I-B04 NOT REOPENED; R14-B01, R14-B02, R16-B01 and D06D-R01 CLOSED; new R31-B01 OPEN; advice R31-N01 |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; no finding is closed by the builder; nothing deployed; synthetic data only |
| Code | `operations/admission.py` (`changed_paths`, used by the unreviewed-change check); `ops/release_record.py` (`_git_paths`, used by the code-change check; a failed comparison refuses) |
| Tests | `tests/test_d15_corrections.py` (`R31-B01`, `R31-N01`, traced with `@finding`); `tests/test_b22_release.py` (T12-05: rename onto the list, whitespace sibling, modification control, failed diff); `tests/coverage_declarations.csv` |
| Docs | runbook §8.3 step 1 and §9 step 2 |

## 1. Corrections

| Finding | Cause | Correction | Regression cases |
|---|---|---|---|
| R31-B01 | Both checks used `git diff --name-only` with rename detection on. A tracked file moved onto the absent list path was reported only as the exempt destination. The release helper also stripped the whole output, so a first path differing from the list only by leading whitespace became the exempt path. A failed diff in the release record raised an exception instead of a refusal. | Both checks list paths with `git -c core.quotePath=false diff --no-renames --no-ext-diff --name-only -z`, split on NUL, and decode each path losslessly with nothing stripped. A rename appears as the deletion of its old path plus the addition of its new path. The exemption is still exactly one literal path, and the prefixes are unchanged. A failed comparison refuses the release record (`the paths changed after the tested commit cannot be listed`) and the admission (`<unknown ...>` stray path, as before). | Admission, on a shared clone of this repository at `2575567` with the real chain through REV-030: `governance/decisions/TFAI-DEC-MVP-DEV-06G.md` moved onto the list path is refused naming the old path, as is `operations/admission.py` moved onto it. A leading space, a trailing space and a trailing tab sibling are each refused by exact name. Controls: the list added and then modified passes; a failed diff refuses. Release record: `app.py` moved onto the list path is refused naming `app.py`; list added and modified builds the record; a leading-space sibling directory is refused; a failed diff refuses. |
| R31-N01 (advice) | The tests reconstructed the real chain (with REV-012), not the saved list. | `test_r31_n01_the_saved_owner_list_itself_passes_every_review_check` reads the actual `governance/admission/REQUIRED_REVIEWS.json` up to REV-030. Provenance is assumed true only in memory, in this synthetic verification. A fake GitHub serves the real request and record comments, and the list is added at a commit after REV-030. Every check passes; H2M-B01, which is discovered from the records and not listed, is CLOSED; H2-B06 is EXEMPT. The difference is now stated in the test and here: REV-012 is not in the saved list because it is not a D-15 record, and its restore findings are disposed by REV-016 and REV-030. The saved file's provenance flags are asserted to be still false. Runbook §9 step 2 now matches §8.3. | as stated |

## 2. Remaining limitations

`provenance_confirmed` stays false until the Owner confirms it. Admission still needs, after an APPROVE of this correction: the REV-032 entry appended to the list, a release evidence run descending from the reviewed commit without skips (Docker), the compliance decision, the drill with tested backup restore, the deployment record and `tfai_real_data_admit`. Builder evidence only.

## 3. Tests and evidence

The new cases were run first on `0e6b450` (REV-031 stored, before the correction): `evidence/r31/R31_failing_first_0e6b450.log`. 3 failed: the admission rename/whitespace case (no refusal), the release rename/whitespace case (no refusal), and the release failed-diff case (a `CalledProcessError` instead of a refusal). 2 passed: the saved-list case (no defect, coverage of the advice) and the traceability case. Full suite and builder FULL run: see the evidence commit named in the review request.
