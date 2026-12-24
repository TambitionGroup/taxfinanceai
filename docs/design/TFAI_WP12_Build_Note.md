# WP-12 build note: output into Google Drive, folders, temporary requirements, event log

| Field | Value |
|---|---|
| Packet | WP-12 (R1b, update 3): parts of CLS-003, NFR-021, SRC-009, AI-033, OPS-008, OPS-013, OPS-014, OPS-016 as `TFAI_R1B_Full_Acceptance_Criteria.csv` states them |
| Design | TFAI-FD-R1B2-001 section 1 (FU-36 to FU-39) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-12-drive-output`, stacked on `feat/statement-auto-accept` (PR #84, schema head 49) |
| Status | Implemented, builder-tested. Not independently verified, not deployed. The run on real Google Drive is NOT_EXECUTED: the builder cannot reach it |

## 1. What was built

- **Database**, migration banking 0036, `banking/sql/drive_output.sql` with its reverse, schema head 50. Four tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company only by the Owner's reset: `tfai_drive_folder`, `tfai_output`, `tfai_requirement`, `tfai_event_log`.
  - A report is a structured specification with its trace and control totals, stored with its SHA-256. The first report is `MISSING_DOCUMENTS` (No. 17); later packets add theirs to `tfai_output_kinds`, which also states the file formats and whether a kind belongs to a fiscal year, a calendar year, no year or an event.
  - Two triggers write the log in the transaction of the event: one on the audit trail (registry `tfai_log_rule`), one on the closing of an intake request.
  - The agent gets two signed calls, `agent_desk_next` and `agent_desk_ack`. The Worker's wake-up for them is `tfai_bk.desk_wake`.
- **Nine tools**: `output_request`, `output_list`, `requirement_add`, `requirement_change`, `requirement_list`, `log_add`, `log_correct`, `log_close`, `log_list`.
- **Worker**: types for the nine tools, the two agent calls, a wake-up after a call that left something to write (at most one per web request), and a server instruction to read the active requirements before work.
- **Agent** (K4), new file `agent/k4/desk.js`, called at the end of an intake run and as step 11 of the night. No new Google permission.
- **Trace**: `tools/id_consistency.py` adds the rows of the R1b map to `TFAI_RTM_R1_Trace.csv`, so that `--pre-deployment R1b --work-packet WP-12` checks this packet.

## 2. Design choices

1. The orders are no intake requests: an intake request belongs to one company, folders and documents also belong to the installation.
2. The files of the earlier version are archived in the same step that writes the new one. K3 accepts the new version also when an earlier file could not be moved, and records why (`CHANGED`, `ELSEWHERE`, `GONE`).
3. The requirement and log texts are refused when they hold a valid social insurance number; the log also refuses an amount. The check is the number's own check digit, so a nine-digit business number can be refused when it happens to pass it; the AI then writes the text without it.
4. `log_correct` on an entry about a confirmed figure is an answer with `ok: false`, not an error: an error would undo the log entry about the refusal.
5. A log row of a company under a reset belongs to the installation, because the reset compares the company's rows with its preview.
6. The document `Event Log <year>` holds the log of all companies, each line with the company's name. The tools show one company only its own lines and those of the installation.

## 3. Known limits

1. A Google Doc grows by one line per event. No limit was reached in tests; the size of a real year is not known.
2. The Google Docs are copies. A line the Owner changes there does not change the record, and the agent does not write it again.
3. The PDF is a plain table without a logo; its layout was checked on synthetic data by the builder.
4. The list of missing documents covers what `coverage_report` covers today; WP-13, WP-14 and WP-17 add invoices, payroll and vehicle records.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

1. Whole suite before the last corrections, run in three parallel parts: 1,778 passed, 11 failed, 3 skipped. None of the 11 showed a defect of the product code:
   - Eight older tests held a pinned list or number that this packet changes (schema head 50, nine new tools, two agent calls, the new table that the audit trail feeds). The tests were changed: `test_wp01_no_self_delete`, `test_wp09a_backup`, `test_b08_exceptions`, `test_rel_r1_lbl`, `_nck`, `_rck`, `_tck` and `test_wp03_web`. The four `rel_r1` tests now compare the tools that existed before, and no longer the whole table.
   - Two tests of `test_wp00_upgrade` need a Python environment in the main checkout, which was missing on the builder's machine. They passed unchanged once it was there.
   - `test_ops_harness` (coverage declarations) needs the whole suite in one run. NOT_EXECUTED locally in that form; the continuous integration run covers it.
2. Every other failed test passed when it was run again after the correction. The packet's own tests, the reset, the scope guard, the identifiers, the Worker tests and the lock order passed again at the final content.
3. Skipped: two tests need a Docker daemon, one needs a readable server log.
4. NOT_EXECUTED: the run on real Google Drive, Google Docs and Apps Script; the tests use stand-ins for these services.

## 5. Builder review of update 3, round 1 (2026-12-24)

A second model read the six packets of update 3. This is part of the builder's work, not an independent review. Corrected in this packet, each with a test unless it says otherwise:

- The reverse of the migration dropped the requirements the user had written. It now stops with E-REQUIREMENT-HISTORY while there is one.
