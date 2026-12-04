# REV-028 corrections: H2I-B04 residual; advice H2O-N01

| Field | Value |
|---|---|
| Work packet | DEV-06G (H-2 implementation), corrections to the independent delta review TFAI-MVP-REV-CHATGPT-028 |
| Review | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-028.md` (REQUEST_CHANGES at `8f8c96d`; tests NOT EXECUTED by the reviewer): H2I-B01, B02, B03, B05, B06, B07, B08, H2J-B01 and H2M-B01 CLOSED; H2I-B04 PARTIALLY_CLOSED (H2R3-B05 OPEN with it); no new finding; advice H2O-N01 |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; no finding is closed by the builder; nothing deployed; synthetic data only |
| Code | `operations/admission.py` (`_is_table_row`) |
| Tests | `tests/test_h2_r28_corrections.py` (cases traced with `@finding`; the H2O-N01 case), `tests/test_h2_i5_admission.py` (REV-028 added to the real records), `tests/data/review_requests/TFAI-MVP-REV-CHATGPT-028.request.md` (the real REV-028 request comment, stored verbatim with a D-16 header) |
| Closed by REV-028 | Every other finding: untouched; covered by the full suite |

## 1. Corrections

| Finding | Cause | Correction | Regression cases (`tests/test_h2_r28_corrections.py`) |
|---|---|---|---|
| H2I-B04 | The fallback header-row recognizer took only rows that start with a pipe or contain a tab, while the label patterns and `_row_cells` accept pipe rows without framing pipes; an unframed row whose label is not in the first cell (`Extra \| Verdict \| REQUEST_CHANGES`) was recognized by neither and skipped. | One table-row rule for the header check, the same as `_row_cells` and the label patterns: any line with a pipe or a tab is a table row. A table row with a cell exactly equal to `Verdict` or `Commit reviewed` is that header row and must be exactly two cells, label first, non-empty value; a second one is `more than one '<label>' row`. A sentence is a header only if one of its pipe-separated parts is exactly the label, which ordinary prose is not. The stored records REV-012 to REV-028 parse unchanged. | `check_reviews` with a final implementation review that has a valid row plus a conflicting row with a non-empty extra cell: unframed pipe rows with a leading cell (with and without the trailing pipe; `Verdict` and `Commit reviewed`), framed pipe rows with a leading, interior and trailing cell, and tab rows with a leading, interior and trailing cell. Control: a sentence containing a pipe that names both labels is accepted. Real records REV-022 to REV-028 with their real requests: every parser and linkage check passes; admission is refused only by D-15, H2I-B04 / H2R3-B05 and the final REQUEST_CHANGES |
| H2O-N01 (advice) | | READ UNCOMMITTED is in the isolation regression: refused with `E-CHANNEL-ISOLATION`, nonce untouched. | `test_the_entry_step_also_refuses_read_uncommitted` |

## 2. Builder interpretations (for the reviewer)

1. **Row rule.** The header check, the cell splitter and the label patterns now share one notion of a table row (a pipe or a tab anywhere in the line). Finding rows are unaffected: `dispositions()` already used the same splitter.

## 3. Remaining limitations

Unchanged from REV-027: external Drive state is not atomic with the database; the grant itself is verified by the Worker; the clock assumptions of the MCP proof are operational (runbook §3). Real-data admission remains refused by D-15 (REV-014, REV-015 and REV-016 do not exist); `governance/admission/REQUIRED_REVIEWS.proposed.json` is still PROPOSED (REV-028 comment ids added; REV-029 is the implementation-review placeholder). Builder evidence only.

## 4. Tests and evidence

The new cases were run first against `187d74e` (REV-028 stored, before the correction): `evidence/h2/R28_failing_first_187d74e.log`. 3 failed: the three unframed-pipe-row cases. 12 passed: the framed and tab cases in every position (already refused by R27), the prose control, the real-record case, the READ UNCOMMITTED case (already refused by the R27 guard) and the traceability case. Builder FULL run `evidence/runs/20261204T033428Z-691ccb` on the clean tree at implementation commit `3cd1accc6157dc3517509ee89fa5c1b5a6968995`: 731 passed, 2 skipped (docker daemon unavailable), fresh-install smoke OK, post-run tree clean. Builder evidence only; not independent verification.
