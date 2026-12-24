# WP-13 build note: invoices against the rules, the ledger and the bank

| Field | Value |
|---|---|
| Packet | WP-13 (R1b, update 3): AR-001, AR-004, AR-005, AR-008 to AR-011, AP-005, AP-010 to AP-012 as `TFAI_R1B_Full_Acceptance_Criteria.csv` states them |
| Design | TFAI-FD-R1B2-001 section 3 (FU-47 to FU-50) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-13-invoices`, stacked on `feat/wp-14-payroll` (schema head 51) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0038, schema head 52: `banking/sql/invoice_base.sql` (register of the company's own invoices, kinds of the accounts, answers, the check of each document), `invoice_match.sql` (postings, bank lines, the matching), `invoice_run.sql` (the result of a side and a year, answers, corrections), `invoice_out.sql` (reports, tools) and `invoice_reverse.sql`. Four tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company by the reset. Expense documents stay in the supplier register of WP-05.
- **Five tools**: `invoice_reconcile`, `invoice_list`, `invoice_answer`, `invoice_correct`, `invoice_settings_set`. Answers, corrections and kinds of the accounts of an AI host wait in Decisions; the web application acts at once.
- **Worker**: the Invoices page of a company (`worker/src/invoice_view.js`), in English and Chinese.
- **Reports**: 08 Income invoice register and 09 Expense invoice register, by fiscal year, XLSX and PDF.
- **Agent** (K4): no change. An upgrade to head 51 needs the database and the Worker only.

## 2. Design choices

1. One command does the whole year. The user gets one list of problems, not questions one by one, and answers up to 200 of them with one confirmation.
2. A run is computed from the records alone. The same records give the same bytes, and a new run is kept only when they changed. `invoice_list` says STALE when they changed since.
3. The matching is a fixed order of passes. A match that rests on an amount alone is never taken as sure; it waits as PROPOSED.
4. The classes of all postings are added up and compared with a second, separate sum of the export. A run that does not agree is refused.
5. Tax is supported only by what the document shows. Accepting a finding takes it from the list and does not bring the credit back.
6. The bank and card lines are the proof of payment. An invoice is OVERDUE only when the statements of that time are there.
7. A correction is an instruction for the user to enter in the ledger. It is closed only by the next export that shows its reference.
8. The fields of the page are F-180 to F-190 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. An invoice that is settled in several parts and booked as one posting for each part is not matched with the several postings. It shows as MISSING, and its postings as LEDGER_ONLY.
2. The CRA registry of GST/HST numbers has no interface for programs. The system lists each new supplier number once; the user looks it up and records the answer.
3. Provincial sales taxes are read and kept as part of the total. Their rates are not checked.
4. Whether a cost is personal, a meal or an asset is proposed from the words of the document and decided by the user.
5. The delivery of an invoice to the customer is not recorded. Credit notes are not supported: a reading with a negative amount is not registered and appears in the list as NOT_REGISTERED.
6. The rates of the provinces and the ITC information levels are those of the CRA pages read on 2026-12-23. A change needs a new version of the table in `invoice_base.sql`.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters, over the branch before the last corrections: 1,826 passed, 6 failed, 3 skipped (two tests need a Docker daemon, one a readable server log). Each failure was corrected and run again:

| Test | Cause | Result |
|---|---|---|
| `test_rel_r1_rck.py`, `test_rel_r1_tck.py`, `test_rel_r1_nck.py`, `test_rel_r1_lbl.py`: the corrections are reversible | The tests compare the text of all tools after a reverse; WP-13 adds the invoice keys to the text of `extraction_submit` | The tool is named among those a later packet changes; the four tests passed when run again |
| `test_wp01_settings.py::test_no_user_visible_text_mentions_roles_invitations_or_members` | The kinds of the ledger accounts were called "roles" in a tool argument and on the page; the word is reserved for users | Renamed to "kinds" in the tool, the page and the result; passed when run again, with `test_wp13_invoices.py`, `test_wp13_invoices_web.py`, `test_worker.py` and `test_b11_inventory.py` |
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |

Time with 410 documents and about 370 postings of one year: the check 2.6 seconds, the list 2.5 seconds.

## 5. Builder review of update 3, round 1 (2026-12-24)

A second model read the six packets of update 3. This is part of the builder's work, not an independent review. Corrected in this packet, each with a test unless it says otherwise:

- **Parts above the invoice.** A second payment of the same customer that belonged to something else was added to an invoice paid in parts, and its value and tax rose above the invoice. A part that takes the sum past the total is now left alone, and money above the total that the user assigned does not raise the value.
