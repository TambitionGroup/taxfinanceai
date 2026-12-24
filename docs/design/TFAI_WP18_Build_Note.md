# WP-18 build note: GST/HST return and refund

| Field | Value |
|---|---|
| Packet | WP-18 (R1b, update 3): the GST/HST requirements as `TFAI_R1B_Full_Acceptance_Criteria.csv` states them |
| Design | TFAI-FD-R1B2-001 section 5 (FU-55 to FU-59) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-18-gst-hst`, stacked on `feat/wp-17-office-vehicle` (schema head 53) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0040, schema head 54: `banking/sql/gst_base.sql` (tables, methods, remittance rates, periods), `gst_run.sql` (figures of a return, checks, records, the account with the CRA, instalments, problems), `gst_out.sql` (work papers and tools) and `gst_reverse.sql`. Three tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company by the reset.
- **Four tools**: `gst_prepare`, `gst_record`, `gst_method_set` and `gst_list`. The method and the records wait in Decisions when an AI host calls them; the web application acts at once.
- **Worker**: the page GST/HST (`worker/src/gst_view.js`) in English and Chinese.
- **Reports**: "GST-HST return to YYYY-MM-DD" in 40-CPA-Worksheets/YYYY and "12 HST continuity" in 50-Corp-Reports/YYYY, XLSX and PDF.
- **Agent** (K4): no change. An upgrade to head 54 needs the database and the Worker only.

## 2. Design choices

1. The register of WP-13 is the only source of a return. This packet keeps no second list of invoices.
2. A refund is a return whose net tax is below zero, under both methods. There is no separate refund process.
3. The regular method applies until the user records the answer of the CRA. An election that is only applied for changes no figure; the draft shows the other method beside it.
4. A credit counts by the document that supports it and the method in force on its day. A late document goes into the next return, and a credit held by a filed return is never used again.
5. A filed return keeps the figures of its draft. Later changes are shown as differences, and the user decides about a changed return.
6. What happened is a list of records. Nothing is overwritten; a wrong record is taken back with a reason.
7. The checks stop nothing. A draft says what it lacks, because the user or the CPA hands the return in.
8. The remittance rates are delivered with the CRA guide, its date and the day it was read.
9. The fields of the page are F-205 to F-214 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. A return prepared elsewhere is recorded with its net tax only. The system does not know its credits and adds none of its period to a later return.
2. The instalment threshold looks at the net tax of the year before. The choice to pay on the estimate of the current year is left to the CPA.
3. Relief for bad debts, self-assessed tax, tax on imports, and real property are not computed. The user adds them as an adjustment with a note.
4. The simplified method for credits and the special rules for charities, public service bodies and financial institutions are not supported.
5. The letters offered for the election are the files of folder 29. No real letter or statement of account was used; the tests use invented ones.
6. The interest the CRA charges is recorded from its assessment. The system does not compute it.
7. The sale of capital property under the Quick Method goes through the remittance rate with the other sales. Its tax belongs on line 103 in full (RC4058), so the user corrects it with an adjustment.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters: 1,857 passed, 1 failed, 3 skipped (two tests need a Docker daemon, one a readable server log).

| Test | Cause | Result |
|---|---|---|
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |

## 5. Builder review of update 3, round 1 (2026-12-24)

A second model read the six packets of update 3. This is part of the builder's work, not an independent review. Corrected in this packet, each with a test unless it says otherwise:

- **A credit claimed twice.** When the reading of a bill was corrected after its return was filed, the bill got a new number inside the system and its credit came into the next return again. A document now keeps one key through all corrections of its reading. The filed return shows a change only when the amounts changed.
