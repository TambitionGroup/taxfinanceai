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
8. Two equal entries (same kind, same values) are kept once. The second needs a note or serial number that makes it different.
9. The answers to the movements of a shareholder are proposed in the form; saving the form records every proposal that was not changed.
10. A ledger account typed in an entry is not checked for a social insurance number, as free text is.
11. With several cards, a payment that names no card is taken off a balance only when it is exactly that balance.
12. A loan whose day of repayment has passed before it is first entered is shown on the Registers page, but gives no deadline in the calendar.
13. When the bank shows a lease payment with HST on top, the forecast takes the payment of the entry. Enter the payment with HST.
14. A payment to a card that the card shows before its statement day and the bank after it is taken off twice.
15. A dividend that the statement shows, but whose stated day of payment is later than the statement, stands in the forecast again.
16. The report on dividends adds up every dividend account of the ledger. A dividend that passes through an account "Dividends payable" gives a ledger total of zero, shown as a difference.
17. The 20 percent on top of a payment holds for every loan, not only for a lease. A second recurring payment to the same lender of up to 20 percent more than the loan payment is left out of the forecast.
18. The remark on a lease without an end also stands when its first payment falls after the 13 weeks.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters: 1,911 passed, 2 failed, 3 skipped (two tests need a Docker daemon, one a readable server log).

| Test | Cause | Result |
|---|---|---|
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |
| `test_worker.py::test_the_two_languages_of_the_web_views` | The test counted 12 language checks; this packet adds a thirteenth, for the Registers page | Count corrected to 13, run again: passed |

## 5. Corrections after the first review round (2026-12-24)

A second model read the whole difference of this packet inside Claude (not an independent review in the sense of `governance/DEVOPS.md`). Six findings were wrong results, all confirmed in the code and corrected in the same migration, which is not deployed anywhere:

| Finding | Correction |
|---|---|
| An invoice in a foreign currency paid in parts counted its whole value for each part (T4A question, exchange difference) | `tfai_register_paid`: each payment counts for its part |
| The forecast took the balance of a card out again after it was paid | What the bank shows as paid to the card since its statement is taken off |
| One old account made months of paid items come back in the first week | The day is that of the account the payment comes from; an account that stopped two months before the others does not count otherwise |
| One open bill, or any loan entry, removed all recurring payments to that party | A bill covers one payment; a loan covers a series of about its own payment |
| A lease without a rate showed interest of zero and a balance | Payments only |
| A disputed invoice was shown as not open | It stays open; the forecast leaves it out and says so |

Tests: `test_the_forecast_counts_nothing_twice_and_loses_nothing` (new) and `test_foreign_amounts_have_a_rate_with_its_day_and_a_missing_rate_is_listed` (extended).

**Second round** (only the corrections were read). Three findings, all in the forecast and the schedule, confirmed and corrected:

| Finding | Correction |
|---|---|
| A lease without a rate and without a number of payments never ended | It ends with a stated balance of zero; until then the forecast names the assumption |
| A small bill took the place of a large recurring payment of the same supplier | A bill covers a payment only when the two differ by less than half, and only a bill inside the 13 weeks |
| A lease and its bank debit with HST on top were both counted | A loan covers a series of up to 20% above its payment |
