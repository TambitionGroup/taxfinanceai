# WP-14 build note: payroll, from the timesheet to the T4 draft

| Field | Value |
|---|---|
| Packet | WP-14 (R1b, update 3): PAY-001 to PAY-004, PAY-006, PAY-008, PAY-009, PAY-011 to PAY-015 as `TFAI_R1B_Full_Acceptance_Criteria.csv` states them |
| Design | TFAI-FD-R1B2-001 section 2 (FU-40 to FU-46) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-14-payroll`, stacked on `feat/wp-12-drive-output` (schema head 50) |
| Status | Implemented, builder-tested. Not independently verified, not deployed. The run on real Google Drive is NOT_EXECUTED: the builder cannot reach it |

## 1. What was built

- **Database**, migration banking 0037, schema head 51: `banking/sql/payroll_base.sql` (employees, encrypted number, rate packs, holidays, periods, timesheets), `payroll_calc.sql` (the calculation), `payroll_out.sql` (pay slips, remittances, ledger entry, reports, T4 drafts, tools) and `payroll_reverse.sql`. Twelve tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company only by the Owner's reset.
- **Fourteen tools**: `employee_set`, `payroll_settings_set`, `payroll_rates_confirm`, `payroll_period_open`, `timesheet_record`, `payroll_amount_set`, `payroll_opening_set`, `payroll_calculate`, `payslip_return`, `payroll_reopen`, `payroll_remittance_match`, `payroll_entry_propose`, `payroll_status`, and `employee_sin_set`, which only the web application can call. A call of an AI host that changes payroll waits in Decisions for the user.
- **Worker**: the Payroll page of a company, the page of one pay period (`worker/src/payroll_view.js`) and the encryption of the number (`worker/src/sin.js`).
- **Agent** (K4): the folder `26-Timesheet-Payroll` is read; a report that needs the number gets it in the signed answer, in memory only. No new Google permission.
- **Reports**: timesheet, pay slip, period summary, Payroll register (No. 14), Payroll remittances (No. 15), employee list and T4 drafts.
- **Rate packs**: CRA publication T4127, 122nd and 123rd edition (2026) and 124th edition (2027), each with its address and the date it was read.

## 2. Design choices

1. The number is encrypted in the Worker with AES-256-GCM, bound to the company and the employee. The key is the Worker secret `SIN_KEY` and never reaches the database; the database holds a mark of the key, so that a wrong key is named (`E-SIN-KEY`) instead of giving wrong text.
2. A report that shows the number keeps a placeholder in its stored specification. The Worker adds the opened numbers beside it in the answer to the agent, so the specification, its hash and the audit never hold one.
3. Text the system keeps from the folders 25 and 26 shows only the last three digits of any number that passes the check digit. The file in Google Drive is not changed.
4. The calculation is T4127 Option 1 in database functions. Every intermediate figure is kept with the pay line and shown on the page and the pay slip.
5. What the system cannot know is asked for, never guessed: opening figures of the year, the base of public holiday pay, the CPA's answer about a related person, code 45.
6. The pay slip that comes back unchanged is recognised by its bytes; no reading takes part. Another document is compared figure by figure. The order in which pay slips come back does not matter.
7. The fields of the Payroll page use the constraints of the browser while typing and the checks of the database. They are listed as F-158 to F-179 in the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`. The approved table and the rule file generated from it for R1a (`tools/field_rules.py`) keep their bytes, because their hash is loaded by a migration that production has already run.
8. The coverage row for reports of another payroll provider (`tfai_expected_kinds`, PAYROLL) stays undelivered: this packet calculates the payroll itself.

## 3. Known limits

1. Ontario only. No pension plan, union dues, garnishment, commission employee, tax reduction for dependants, Employer Health Tax or WSIB. The page, the period summary and the T4 draft say so.
2. The Ontario minimum wage is not checked: the builder found no official figure for the time after October 1, 2026 in the sources it could read.
3. Three rows of the CRA's 2027 tables (T4032-ON, 26 pay periods, claim code 1) differ from the formula by up to 1.20 dollars, because a table row stands for a range of pay: 160.82 against 160.85, 335.06 against 334.75, 540.45 against 539.25. The worked bonus example of T4127 agrees to the cent (324.21).
4. The 2027 packs hold for the edition of January 1. After each new edition of the CRA a new pack must be delivered and confirmed; without one the calculation refuses the pay date.
5. Accelerated remitter threshold 2 is not supported.
6. No oracle of a CPA was available: AT-043 and AT-044 are run against figures published by the CRA and against the packet's own arithmetic. They are not executed for acceptance.
7. A loss of `SIN_KEY` means typing the numbers again; there is no rotation command.
8. `cpp_months` stays on the employee record until it is changed. A part year, such as the year of the 18th birthday, needs 12 again from January 1; the T4 draft points it out, the calculation does not.
9. `output_request` for the employee list and the T4 drafts needs no confirmation. Its answer holds no number, but an AI host that can also open Google Drive can open the file.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters, over the branch before the last correction: 1,816 passed, 3 failed, 3 skipped.

| Failed test | Cause | Result |
|---|---|---|
| `test_worker.py::test_the_two_languages_of_the_web_views` | The pinned number of language tests did not include the new payroll test | Number changed; passed when run again |
| `test_wp03_extraction.py::test_the_wp03_definer_helpers_refuse_a_runtime_call_outside_its_verified_call` | Eight payroll functions read their input before they checked the caller. A direct call without a verified session was refused, but with an input error in place of the context error | The caller is now checked first in all eight; passed when run again, with the whole of `test_wp03_extraction.py` (16) and the payroll tests (28) |
| `test_wp14_payroll.py::test_a_workbook_is_read_through_the_csv_made_from_it` (one of about 47 later runs of the file) | The masking of social insurance numbers also changed the reference of a timesheet when its identifier held nine digits that pass the check digit (about 1 of 460). The timesheet that came back was then not recognised | The mask leaves identifiers as they are; a test with such an identifier was added. With the former code it fails in the same way, with the new one it passes |
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares with the tests collected in one run, so it cannot pass in a run in parts | Covered by the CI run |

The complete suite was not run again locally after the correction of the eight functions; the CI run of the pull request is that run.

## 5. Builder review of update 3, round 1 (2026-12-24)

A second model read the six packets of update 3. This is part of the builder's work, not an independent review. Corrected in this packet, each with a test unless it says otherwise:

- **A number in the wrong report.** Text of a document that looked like the place for an employee's number, `{{SIN:<employee id>}}`, was filled in when that text stood in any report, for example in the description of a ledger row. Now the place works in the employee list and the T4 drafts only, and such text in every other report stays text.
- **CPP after an exemption.** An employee who was exempt and contributes again kept 0 months, so no CPP was deducted. The months are now 12.
- The reverse of the migration also stops while an employee is recorded.

## 6. Payroll by fiscal year (2026-12-24)

| Field | Value |
|---|---|
| Authority | Owner, 2026-12-24: every report made at one click goes by the fiscal year. TFAI-DEC-R1B-002, same terms |
| Branch | `feat/payroll-fiscal-year`, stacked on `feat/wp-10-end-to-end` (schema head 60) |
| Migration | banking 0047, schema head 61: `banking/sql/payroll_fiscal.sql`, `banking/sql/payroll_fiscal_reverse.sql`. No table, no data |

All 44 kinds of output were checked against the rule. Only payroll did not follow it: the register, the remittances and the folder of timesheets, pay slips and period summaries went by calendar year.

- **Now by fiscal year**: these three, the Payroll page, and with them the CPA package, which takes both reports once for its fiscal year.
- **Still by calendar year**, because the CRA prescribes it: year to date, maximum CPP and EI, rates, opening figures and the T4, T4A and T5 drafts.
- **Opening figures** are added to the register only when the time they cover lies wholly in the fiscal year. Otherwise a note names employee and dates.
- **A remitting period** stands in the fiscal year in which it ends. A quarter that reaches over the year end is named in the notes of both years.
- **Usage issue UL-049**: the first pay of a year asked for opening figures although the pay before it was one regular period earlier. The gap allowed is now one period of the pay frequency.
- **A bank line at the edge of two years** proves one pay only: pay of the 31 days before and after a fiscal year takes part when bank lines are assigned.

Limits of this change:

1. Files made before this change stay in the folder of the calendar year. If payroll is used in production before this change is deployed, the reports are made again; timesheets and pay slips keep their place.
2. An employee whose opening figures reach over the start of the fiscal year has a register that does not hold the pay from before this system. The note says so; the user adds it from the earlier payroll records.
3. The remittances report cannot be tied to the ledger of the fiscal year without the quarter or month at its edge. The notes name that period.

Points of the internal review (one round by a second model, nothing that blocks; not an independent review), left for the next version:

1. The page offers both reports for a fiscal year that is not recorded on Settings yet; the order is refused with `E-OUTPUT-YEAR` until the year is recorded.
2. Pay in no fiscal year of the company is on no year of the page; its open periods are reached from "What to do now".
3. After the year end, the link of a late remittance of the old year opens the new year; the user goes back one year.
4. Paid twice a month, a pay dated exactly January 1 outside this system and the first pay here on January 15: opening figures are not asked for, so the year to date misses the pay of January 1. The user enters the opening figures.
5. Without a fiscal year the page has no button for the T4 drafts.
6. When all pay of a fiscal year lies in a quarter that ends after it, the remittance report says that there is no payroll in the year.

Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17; not independent testing): `test_payroll_fiscal.py` (10) and `test_wp14_payroll.py` (30) passed with the final SQL; `test_wp14_payroll_web.py`, `test_wp12_desk.py`, `test_wp15_registers.py`, `test_wp16_cpa.py`, `test_wp10_end_to_end.py` and `test_worker.py` passed before the change of the bank rule above. The CI run of the pull request is the run of the whole suite.
