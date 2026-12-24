# WP-15 build note: registers and the reports of 50-Corp-Reports

| Field | Value |
|---|---|
| Packet | WP-15 (R1b, update 4): the requirements that `TFAI_R1B_Full_Acceptance_Criteria.csv` lists for WP-15 |
| Design | TFAI-FD-R1B2-001 section 7 (FU-64 to FU-72) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-15-corp-reports`, stacked on `feat/wp-11-calendar` (schema head 55) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0042, schema head 56: `banking/sql/corp_base.sql` (one table of register entries with its kinds, fields and checks), `corp_run.sql` (depreciation, prepaid and accrued amounts, holdings, slips, loan schedules, accounts of the shareholders, CRA accounts, monthly results, cash forecast, open questions), `corp_out.sql` (fourteen reports and the tools) and `corp_reverse.sql`. The table has forced RLS, is written only by definer functions, is classed for the backup and is cleared for a company by the reset.
- **Two tools**: `register_set` and `register_list`. A batch waits in Decisions when an AI host calls `register_set`; the web application acts at once.
- **Fourteen reports** in 50-Corp-Reports/YYYY, XLSX and PDF: 01 to 07, 10, 11, 13, 16, 18, 19 and 20. A report without data for the company is answered as not applicable and no file is made. The other numbers came with update 3.
- **Worker**: the page Registers (`worker/src/register_view.js`) in English and Chinese.
- **Calendar**: a balance that a shareholder owes the company becomes a deadline without a name or an amount in its text.
- **Agent** (K4): no change. An upgrade to head 56 needs the database and the Worker only.

## 2. Design choices

1. One table holds all kinds of entries. The fields and rules of a kind stand in one place, so the page, the tools and the checks cannot differ.
2. An entry is never overwritten. A change is a new version, and a wrong entry is taken back with a reason.
3. The registers hold what the ledger does not know. Amounts that the ledger, the invoices or the statements hold are read from there, never typed again.
4. The system does not decide what the CPA decides: the tax class of an asset, the order of repayments, a deemed benefit, the treatment of interest not yet received. It lists them as questions.
5. A forecast states its assumptions. Reports 19 and 20 are marked as management estimates.
6. The fields of the page are F-219 to F-312 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. Without a general ledger export, the accounts of the shareholders, the monthly results and the comparison of assets have no figures. The reports say so.
2. The value of an investment is what the user states from a statement. There is no market price.
3. A slip covers a calendar year. Its share for another fiscal year is split by days and is an estimate.
4. The system does not know whether a supplier delivered goods or services. The user answers once per supplier.
5. A loan with a changing rate or an irregular payment is followed by stating the balance of the lender again.
6. The forecast covers accounts in CAD. Balances in another currency are listed and not converted.
7. No real slip, loan contract or broker statement was used. The tests use invented ones.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters: 1,911 passed, 2 failed, 3 skipped (two tests need a Docker daemon, one a readable server log).

| Test | Cause | Result |
|---|---|---|
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |
| `test_worker.py::test_the_two_languages_of_the_web_views` | The test counted 12 language checks; this packet adds a thirteenth, for the Registers page | Count corrected to 13, run again: passed |
