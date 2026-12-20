# WP-04 build note: Yearly-Intake, fiscal periods and opening baseline

| Field | Value |
|---|---|
| Packet | WP-04 (release R1b part 1): YIN-001…YIN-005, YIN-009, YIN-010, TAX-002, TAX-003, TAX-025, SET-011, LED-003, CLS-001 (13 requirements). FSD 1.0 Part B FU-5, FU-16, FU-17 (TB kind), FU-20; Annex B §6, §19, §23 |
| Authority | TFAI-DEC-R1B-001 (Owner, 2026-12-20 01:14 UTC; R1b split, WP-04, WP-05 and WP-06 authorized on D-13 terms: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1b/WP-04_Plan.md` (project files): increments A (K3 fiscal periods and attribution), B (K3 intake runs, modes, reruns), C (K3 expected documents, coverage report, company knowledge), D (K3 reference documents, TRIAL_BALANCE snapshot kind, opening baseline), E (K3 year status and close checklist), F (K2 Worker tools), G (fixtures, regression, QA) |
| Branch | `r1b/wp-04-yearly-intake` from `main` `11e2f02`; draft PR #61 |
| Acceptance | AT-057 in builder form (the full run needs WP-05 and WP-06; WP-04 reports the rest NOT_EXECUTED until they land) |
| Status | Increment A implemented and builder-tested. Not independently verified |

## 1. What was built

Each increment adds its section here with its commit.

### 1A. Increment A: K3 fiscal periods and attribution

Migration banking 0003 (schema head 17, reversible while every period is OPEN), `banking/sql/wp04_periods.sql` (FU-5; TAX-002, YIN-009):

- Table `tfai_fiscal_period`: company, label `FY<end date>`, start, end, kind (`REGULAR`, `SHORT`, `SPECIAL`), status (`OPEN`, `FINALIZED`, `WITHDRAWN`), reason (`FIRST_YEAR`, `REGULAR`, `YEAR_END_CHANGE`, `SPECIAL`), the settings version it came from, and its times. At most 371 days (53 weeks, as the settings rule F-053). Periods of a company never overlap: an exclusion constraint over the company and the date range of every row that is not `WITHDRAWN` (extension `btree_gist`, a trusted extension, installed in its own schema `tfai_gist`). Forced RLS, written and read only by K3 definer functions; the runtime role has no grant. BUSINESS_HISTORY for backup; cleared only by the Owner's reset.
- Source of truth (build choice, plan point 1): the company settings (S04, WP-01, F-050…F-056) stay the only place where periods are entered and checked (overlap, length, REGULAR continuity, year-end rule, the FINALIZED lock). When a settings version becomes `ACCEPTED`, by confirmation, by a non-material change or by an R0 tool such as `profile_set`, a trigger derives the rows in the same transaction. A period's identity is its start date: while it is `OPEN`, a changed end, kind or status updates the row (same id, new settings version); an `OPEN` period that the accepted settings no longer list becomes `WITHDRAWN` (kept, product rule 5); a period listed again later is a new row. A `FINALIZED` row never changes and never reopens; a content that shows it otherwise leaves it as it is and the derivation says so (`kept_finalized`). The derivation is audited (`FISCAL_PERIODS_DERIVED`, with the labels created, updated, finalized, withdrawn or kept). Existing companies get their rows from their accepted settings at migration.
- Reason: `SPECIAL` for a SPECIAL period; `FIRST_YEAR` for a SHORT first period; `YEAR_END_CHANGE` for a SHORT later period or one that ends on another month and day than the period before; otherwise `REGULAR`.
- Attribution (TAX-002): `tfai_fiscal_period_at(company, date)` gives the one live period that contains the date, by the fact's own date only (no folder or file name is an input). `tfai_fiscal_period_require(company, dates)` gives the one period of a set of dates, or refuses: a date outside every period `E-PERIOD-NONE` (the date), dates in two periods `E-CROSS-PERIOD` (both labels and the date). `tfai_fiscal_period_writable(company, date)` refuses a date in a `FINALIZED` period (`E-PERIOD-FINALIZED`, the period and the date). The callers (intake runs, reconciliation, proposals) come with increment B and WP-05.
- Read tool `fiscal_period_list` (READ; scope guard entry): the selected company's periods with kind, reason, status, length in days and settings version; `include_withdrawn` shows withdrawn rows; `date` adds the period of that date (or none). Bad input is `E-INPUT` with the field.
- Release schema head 17 (`worker/wrangler.toml`); the enumeration tests (isolation, membership catalogue, tool inventory, extensions: `btree_gist` added to the allowed list), the reset executor's table shapes and the R1 trace file updated.
- Tests: `tests/test_wp04_periods.py` (June to May company with a short first year beside a December company; June 1 never in the year ending May 31; attribution by dates, `E-PERIOD-NONE`, `E-CROSS-PERIOD`; year-end change with its reason and the same row; a dropped period withdrawn and kept, a new row when listed again; overlap refused by the settings and by the constraint; the FINALIZED lock in the settings, in the row and in `tfai_fiscal_period_writable`; tool input and company isolation; the R0 `profile_set` path).
