# WP-17 build note: office at home, vehicle, tolls and parking

| Field | Value |
|---|---|
| Packet | WP-17 (R1b, update 3): OFC-001 to OFC-015, VEH-001 to VEH-018 as `TFAI_R1B_Full_Acceptance_Criteria.csv` states them |
| Design | TFAI-FD-R1B2-001 section 4 (FU-51 to FU-54) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-17-office-vehicle`, stacked on `feat/wp-13-invoices` (schema head 51) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0038, schema head 52: `banking/sql/office_base.sql` (what a bill is for, settings of home and vehicle, rates), `office_mileage.sql` (the reader of mileage reports, trips, the allowance of each month), `office_run.sql` (rent and allowance of a month, problems, the entry of a month), `office_out.sql` (work papers, tools, the places in WP-13 it extends) and `office_reverse.sql`. Two tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company by the reset.
- **Six tools**: `office_set`, `vehicle_set`, `vehicle_rate_set`, `mileage_record`, `cost_entry`, `cost_list`. The first five wait in Decisions when an AI host calls them; the web application acts at once.
- **Worker**: the page Office and vehicle (`worker/src/costs_view.js`) and the new questions on the page Invoices, in English and Chinese.
- **Reports**: 21 Office rent, 22 Utilities, 23 Vehicle parking and tolls, by fiscal year, XLSX and PDF.
- **Agent** (K4): no change. An upgrade to head 52 needs the database and the Worker only.

## 2. Design choices

1. Bills of the home and the vehicle are ordinary expense invoices of WP-13. This packet adds what they are for, the share and the payer; register, checks, matching and the one list of problems stay the same.
2. Rent and the vehicle allowance have no monthly document. The system makes one for each month with a fixed identity, so that no month is proposed twice; a rent invoice takes its place.
3. A share belongs to days. A bill across a change of the areas takes the average of its days, and a day without a setting gives no share.
4. A mileage report is read only by its column titles. What it leaves open is a question; no unit, day order or class of a trip is assumed.
5. The rate and the 5,000 km step follow the calendar year, the cost follows the fiscal year. A month waits until every day before it in its calendar year is known.
6. The rates are delivered with the official page and the day it was read. A later year needs a page of the government and the confirmation of the user.
7. The work papers state arithmetic. Conditions of deductibility and taxable benefits are notes for the CPA.
8. The fields of the page are F-191 to F-204 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. Only a rented home is supported (Owner, 2026-12-24). Mortgage interest, property tax and capital cost of an owned home are not.
2. No mailbox is read. Parking and toll documents come as files into folder 28, so AT-004 and AT-005 are covered only for files.
3. The mileage reader takes CSV, directly or in a ZIP. A PDF, an Excel file or a paper report goes through an AI host and `mileage_record`, and the user confirms the rows. The layout of a real TripLog export was not available; the tests use an invented one. If its titles differ, the column names can be told with `mileage_record`.
4. One vehicle at a time. Costs of a vehicle of the company are ordinary expense invoices, without a comparison of the two methods.
5. The use of a bill is read from its words. A provider the system does not know stays an ordinary invoice until the user answers USE.
6. The rates cover the provinces, not the territories.
7. A month counts by the vehicle setting of its last day. After a change of the vehicle inside a month the user enters the difference as a cost.
8. Kilometres driven with a vehicle of the company count towards the first 5,000 kilometres when the owner's vehicle is used again in the same calendar year, and the next allowance then pays for them. The case needs two changes of vehicle in one year.
9. Two equal trips on one day in a file without times are counted once; the report on the mileage says so.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.


`ops/run_tests.sh`, in three parallel parts on three database clusters: 1,843 passed, 3 failed, 3 skipped (two tests need a Docker daemon, one a readable server log). Each failure was looked at:

| Test | Cause | Result |
|---|---|---|
| `test_wp13_invoices.py` and `test_wp17_costs.py`: the migration goes back and forward | The tests named the wrong schema head after the reverse (52 instead of 51); the migration itself was right | The number is corrected; both modules passed when run again |
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |

## 5. Builder review of update 3, round 1 (2026-12-24)

A second model read the six packets of update 3. This is part of the builder's work, not an independent review. Corrected in this packet, each with a test unless it says otherwise:

- **Tax in the allowance.** With less than 90 percent of the driving in Ontario the allowance gave no credit, although 5/105 of it counts as GST (CRA, GST/HST Memorandum 9-3). It now does, as the page Office and vehicle says.
