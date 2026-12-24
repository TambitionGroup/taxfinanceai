# WP-11 build note: tax calendar, reminders and Todoist

| Field | Value |
|---|---|
| Packet | WP-11 (R1b, update 3): TAX-026, TAX-027, TAX-028 as the acceptance criteria file of FSD 1.0 states them |
| Design | FU-30 of FSD 1.0, detailed in TFAI-FD-R1B2-001 section 6 (FU-60 to FU-63) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-11-calendar`, stacked on `feat/wp-18-gst-hst` (schema head 54) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0041, schema head 55: `banking/sql/calendar_base.sql` (tables, rules, dates, changes, reminders), `calendar_run.sql` (list, marks, settings and the steps of the daily run and of the Todoist sync), `calendar_out.sql` (tools and the entry of the Worker) and `calendar_reverse.sql`. Six company tables with forced RLS, written only by definer functions, classed for the backup and cleared for a company by the reset; one table for the state of the last run, which is not in a backup.
- **Four tools**: `calendar_list`, `calendar_update`, `calendar_mark` and `calendar_set`. The last two wait in Decisions when an AI host calls them; the web application acts at once.
- **Worker**: the daily run (`triggers.crons` in `wrangler.toml`, `scheduled` in `app.js`), the Todoist client (`worker/src/todoist.js`) and the page Calendar (`worker/src/calendar_view.js`) in English and Chinese. `https://api.todoist.com` is on the egress allowlist and in the scope guard.
- **Home page**: three matters more, for deadlines, payroll steps and open invoice questions (FU-62). The overview of the tool `worklist` carries the first and the last (`tfai_home_waits`).
- **Agent** (K4): no change. An upgrade to head 55 needs the database and the Worker only.

## 2. Design choices

1. A fact that the settings do not hold gives a gap, not a date.
2. A day is never moved. The next business day is a remark for the person who reads it.
3. What is done stays as it was. A later change of the settings touches only open deadlines.
4. The database decides every change in Todoist from what the Worker read there. The Worker holds no rule and no state, so a run can stop at any point and the next one goes on.
5. A new task keeps its command number until its outcome is known. Two safeguards work together: Todoist does not carry out the same number twice, and the next run reads back before it asks again.
6. Nothing in Todoist is removed, and a task of another company is never changed.
7. The project has a fixed name, TaxFinanceAI, so the user has nothing to choose (F-121 of the field rule table of FSD 1.0).
8. Payroll remittances are not deadlines of this calendar (FU-30). The open ones are shown on the page and get reminders.
9. The daily run also wakes the automation agent, so that log lines of a day without other work reach Google Drive.
10. The fields of the page are F-215 to F-218 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. Instalments follow the settings (F-035, F-040). The system says when a figure speaks against them; it does not work out the amounts of corporate instalments.
2. The three conditions for the third month of the corporate tax balance are taken from the settings. They change from year to year, and the note of the deadline asks to check them.
3. A period of 100 days or less counts as a quarter or a month for the GST/HST return, also after the reporting period was changed.
4. The Ontario annual return and deadlines of other provinces are not generated (FU-30).
5. The rules are read from the CRA pages by the builder. A change of a CRA page needs a new rule version in an update.
6. Todoist was not contacted. The tests use a stand-in that follows the documentation of the Todoist API v1 read on 2026-12-24.

## 4. Before the first run with Todoist (Owner)

The page and the reminders work without Todoist. For the sync the Owner sets the token once with `wrangler secret put TODOIST_TOKEN` and turns the sync on for the company on the page Calendar. The QA installation needs a token and a project of its own.

## 5. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

`ops/run_tests.sh`, in three parallel parts on three database clusters: 1,875 passed, 3 failed, 3 skipped (two tests need a Docker daemon, one a readable server log).

| Test | Cause | Result |
|---|---|---|
| `test_wp01_no_self_delete.py::test_the_only_scheduled_jobs_...` | An older test held the list of scheduled jobs without the daily run of this packet | The test now names the one daily run, its three calls and the commands it may send to Todoist, none of which removes anything. Passed |
| `test_wp12_k4.py::test_k4_desk_module_against_k2_and_k3` | A test of WP-14 expected one employee list. The list names the second in which a number was recorded, so two recordings in different seconds give two versions | The product is right. The test, corrected in WP-14, now always covers two versions. Passed |
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | Covered by the continuous integration run, which is one piece |

That run was made before the corrections of the builder review of update 3 were merged into this branch. After the merge the tests of WP-11, WP-12 (folders and reports), WP-13, WP-14, WP-17 and WP-18 were run again: 101 passed.

The six packets of update 3 were then merged onto PR #84 (statement acceptance, banking 0035, head 49) and each migration moved up by one. Second run of the whole suite at `7ebc634`, again in three parts: 1,889 passed, 1 failed, 3 skipped. The failure is the marker comparison of the table above. Two small changes came after it: the tables of the packets in the row counts of an upgrade (`tfai_upgrade_migrate`), and a test of WP-12 that refused the made-up name of its own file when the random name held seven digits in a row. The tests of the upgrade, the inventory, the scope guard and the log were run again for them.

## 6. Builder review of update 3 (2026-12-24)

A second model read the six packets of update 3 in round 1 and the corrections in round 2. This is part of the builder's work, not an independent review. Round 1 had no finding that must be corrected in this packet. Round 2 had none at all. One remark stays open: a payroll remittance for a period that has not ended can appear on the Home page and the page Calendar when its pay is already drafted.
