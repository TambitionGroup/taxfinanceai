# WP-06 build note: the external ledger

| Field | Value |
|---|---|
| Packet | WP-06 (release R1b part 1): LED-002, LED-004, LED-005, LED-006, LED-008, LED-009, LED-010, YIN-007 (8 requirements). FSD 1.0 Part B FU-18 (§21); CLS-001 items of FU-16 |
| Authority | TFAI-DEC-R1B-001 (Owner, 2026-12-20 01:14 UTC; R1b split, WP-04, WP-05 and WP-06 authorized on D-13 terms: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1b/WP-06_Plan.md` (project files): increments A (report exports), B (account map), C (ledger compare), D (correction requests), E (CPA adjustments, close items), F (ledger basis), G (Worker, AT-059, AT-077 fixture, regression) |
| Branch | `r1b/wp-06-external-ledger` from the WP-05 head `b55105b`; draft PR #63, stacked on draft PR #62 |
| Acceptance | AT-059 in builder form; the AT-077 input fixture. The full scenarios are executed for acceptance in the Owner QA run at the end of R1b part 1 |
| Status | Increments A to G implemented and builder-tested. Not independently verified |

## 1. What was built

Each increment is one migration of the `banking` app with its SQL file and its reverse; every function is owned by the runtime role `tfai_svc`; every new table has forced RLS, is written only by K3 definer functions, is classed BUSINESS_HISTORY for backup and is cleared only by the Owner's reset. Nothing deletes a row. A reverse that would drop business history is refused (`E-LEDGER-HISTORY`). No Wave API is called: every ledger input is a file export the user registers.

### 1A. Report exports (commit 8db0588, schema head 28)

Migration banking 0014, `banking/sql/wp06_reports.sql` (LED-002, LED-010, YIN-007): `ledger_report_import` reads GL_DETAIL, AR_AGING, AP_AGING and CHART_OF_ACCOUNTS exports with the columns named in the call (the registered column mapping of LED-010 is the call's column list, kept on the report). The as-of comes from the export heading or the call (`E-SNAPSHOT-ASOF` when neither gives one, nothing loaded); missing columns are named; GL detail keeps every row with the running balance and checks it against the export's closing per account; aging keeps the buckets; the chart keeps code, name, type, status and GIFI. The same export again is `UNCHANGED`. The current report of a kind is the newest as-of; an older one never replaces it and both are kept. `ledger_snapshot_status`: the current report per kind with as-of, age and coverage, and the warnings SNAPSHOT_OLD (older than the configured age, default 31 days) and YEAR_END_SNAPSHOT_MISSING. The four kinds are delivered coverage slots of WP-04.

### 1B. Account map (commit 6227515, schema head 29)

Migration banking 0015, `banking/sql/wp06_coa.sql` (LED-009): the account map is the newest chart-of-accounts export with GIFI codes (the export's, or the user's through `coa_gifi_set` with a reason, append-only); `coa_map_get` shows it with the GIFI coverage and the accounts without one. Once a map exists, every proposal version (trigger on the version table) and every posting instruction names only mapped, active accounts, else `E-ACCOUNT-UNMAPPED` and nothing is created. Before the first chart export there is no map and the check stays as WP-05 left it (the trial balance for supplier proposals). The trigger calls the unguarded check directly: a trigger never calls a call-guarded function (fixed in D after the CI failure on a4d5699).

### 1C. Ledger compare (commit a4d5699, schema head 30)

Migration banking 0016, `banking/sql/wp06_compare.sql` (LED-005): `ledger_compare` diffs two JOURNAL_LINES snapshots of one ledger by entry identity (group column or external key): added, removed and changed entries with the fields, accounts and amount. An entry carrying a posting attestation is explained (ATTESTATION); anything else raises `UNEXPECTED_LEDGER_CHANGE` (MEDIUM) naming the entry, accounts, amount and both snapshots. Accepting it is `exception_resolve` with a reason: the change is then a fact of the newer snapshot, nothing is copied or rewritten. The same pair again is `UNCHANGED`; a change seen again keeps its exception.

### 1D. Correction requests (commit f22267c, schema head 31)

Migration banking 0017, `banking/sql/wp06_change.sql` (LED-008): `ledger_change_request` (CREATE, CANCEL with a reason) and `ledger_change_list`. A request is the exact entry to make (balanced lines, mapped accounts once a map exists, date, currency) with a letters-only memo token `TFAI-<8 letters>` (digits would be masked). States OPEN, INSTRUCTED, OBSERVED, VERIFIED_IN_LEDGER, MISMATCH, CANCELLED, append-only. `ledger_compare` verifies a request only when the next export's entry carrying the token is exactly the requested one; otherwise `CORRECTION_MISMATCH` (MEDIUM). A verified request dispositions its open reconciliation item with the comparison as evidence; the month's report lists its correction requests and is not COMPLETE while one is live (`CORRECTION_REQUEST_OPEN`). Origins: RECONCILIATION_ITEM, CPA_ADJUSTMENT, USER.

### 1E. CPA adjustments and the ledger items of the close checklist (commit 208b4b8, schema head 32)

Migration banking 0018, `banking/sql/wp06_cpa.sql` (LED-004, CLS-001): `cpa_adjustment_record` takes one adjustment of a CPA report from the confirmed values of its reading (an ACTIVE, BOUND extraction record), named by its locator (`aje_1.date`, `aje_1.line.N.account_code`, `.debit`, `.credit`; a tax-only one `.amount` and `.description`). Unconfirmed or missing values are named; unbalanced entries, FINALIZED years and dates of no period are refused. BOOK (the user's classification): a correction request (origin CPA_ADJUSTMENT), IDENTIFIED until an export shows the entry exactly (VERIFIED_IN_LEDGER). TAX_ONLY: a BOOK_TAX_DIFFERENCE line of the R0 tax workpaper the user names (CPA confirmation required, sourced to the CPA's report), never booked. `cpa_adjustment_list`. The close checklist's AR_AGING and AP_AGING items come from the year-end export slots (received, not applicable, missing) and CPA_ADJUSTMENTS is SATISFIED when the period has adjustments and every BOOK one is verified or cancelled (NONE_RECORDED, NOT_VERIFIED_IN_LEDGER otherwise).

### 1F. The ledger basis of every ledger figure (commit 4841f34, schema head 33)

Migration banking 0019, `banking/sql/wp06_basis.sql` (LED-006, NFR-021): one `ledger_basis` object for the export a ledger figure comes from: `{source: LEDGER_EXPORT, snapshot_id, form, ledger_identity, as_of, age_days, coverage: {from, to, basis}}` for a journal export, `{source: LEDGER_REPORT, report_id, kind, account_code, as_of, age_days, coverage}` for a report export. `age_days` is the Ontario calendar day (`tfai_today`) less the as-of day, the same everywhere (before F the reconciliation report used the server date, the compare and the report status the Ontario day). A report at one date (trial balance, aging, chart) has coverage `{to: as-of, basis: POINT_IN_TIME}`. `tfai_ledger_basis_check` refuses an output whose basis lacks the export, the as-of, the age or the coverage with `E-TRACE-MISSING` (field = the output, rule LED-006). The outputs: the reconciliation report (ledger block) and run, the opening baseline as `opening_baseline_get` shows it (each row with a trial-balance figure; the stored rows the evaluation compares are unchanged, so a re-evaluation is not seen as a change), the ledger compare (both snapshots), the ledger report as the tools show it (report import, snapshot status, account map), the correction request history (each state observed in a compare names the export it was observed in), the R0 snapshot (`snapshot_get`, `readback_list`) and the R0 readback results (each names its snapshot). Each is the earlier function renamed with the suffix of the packet that made it and a wrapper under the old name, so every caller gets the basis without a change of its own and the reverse restores the earlier functions exactly; the opening baseline tool is patched at one anchor. Tests: `tests/test_wp06_basis.py` (every output above; with the basis made to omit the as-of, the reconciliation report and `snapshot_get` are refused with E-TRACE-MISSING; the check refuses each missing part; the migration reverses and reapplies), plus assertions in `test_wp04_reference.py` and `test_wp06_change.py`.

### 1G. Worker, AT-059 in builder form, the AT-077 input fixture, regression

- Worker (K2): the Worker passes every catalogue tool through `tfai_api_call` unchanged (W-06), so the nine WP-06 tools needed no Worker code. `worker/test/worker.test.mjs` "WP-06 tools through the Worker" (run by `tests/test_worker.py`, now 33 node tests): each WP-06 tool is listed with the catalogue's description and read-only flag; the snapshot status, account map, correction requests and CPA adjustments pass through; a request without a reason (`E-INPUT`, field `reason`), an unknown snapshot (`E-NOT-FOUND`), an unknown parameter (`E-PARAM-UNKNOWN`) and another user's call are refused.
- `tests/test_wp06_at059.py`, AT-059 in builder form on one company: the reconciliation finds a deposit of 800.00 missing from the ledger (BANK_ONLY); accounts outside the chart of accounts are refused for the request and for a proposal (`E-ACCOUNT-UNMAPPED`, nothing created); the correction request with its token; the next export carries the entry with the token (VERIFIED_IN_LEDGER, the item dispositioned with the comparison as evidence) and a rent amount changed directly in the ledger (`UNEXPECTED_LEDGER_CHANGE`, MEDIUM, naming accounts, amount and both exports); the same export imported again adds no difference or exception; one BOOK CPA adjustment verified by the export after it and one TAX_ONLY adjustment as a workpaper line, never booked; nothing attested as posted by TaxFinanceAI; every ledger figure on the way carries its basis.
- `tests/test_wp06_at077_fixture.py`: the AT-077 input (R2 scenario), a synthetic general ledger export of a credit-normal shareholder loan account for one year, read as GL_DETAIL and checked against hand-computed running balances (12,000.00 to 8,500.00), coverage and basis. Nothing of R2 is built.
- Full regression on the tree committed as increment G (local PostgreSQL 17, `ops/run_tests.sh`): 1194 passed, 3 skipped, 0 failed. Skipped: two `tests/test_c03_runtime_config.py` cases (no docker daemon in the builder container) and `tests/test_wp01_masking.py:440` (NOT_EXECUTED: no readable server log). RTM regenerated (`tools/id_consistency.py --write`, PASS); scope guard PASS. The history scan and the commit it covers are in the PR body.

## 2. Design choices made inside the packet

1. One import tool for the report kinds (`ledger_report_import`, as WP-04's `trial_balance_import`); the R0 `snapshot_import` is unchanged and keeps JOURNAL_LINES and INVOICE_LIST. GL detail is a report (running balance, no entry identity); readback and `ledger_compare` keep using journal snapshots.
2. The account check applies only once a map exists.
3. Accepting an unexpected ledger change is `exception_resolve` with a reason.
4. TAX_ONLY adjustments use the R0 workpaper; the T2 schedules come in R4.
5. No Wave API; every ledger input is a file export.
6. CPA adjustment values are taken by locator from a confirmed reading; nothing is typed in again.
7. The ledger basis is added by wrappers, not by editing the earlier functions.

## 3. Known limits for the Owner's review

1. No explicit "no CPA adjustments this year" action: CPA_ADJUSTMENTS stays UNSATISFIED (NONE_RECORDED) for a year without adjustments.
2. A correction request adds or changes one entry; removing an entry is not requested through it.
3. A CORRECTION_MISMATCH exception stays open after the later verification until the user resolves it.
4. A GL export whose starting-balance row has no balance cell is read as debit minus credit; a credit-normal account exported that way is refused (E-LEDGER-BALANCE) rather than misread.
5. The BOOK or TAX_ONLY kind of a CPA adjustment is the user's classification.
6. The PWA has no ledger figure view in R1b part 1 (WP-08); the basis is in every K3 output the AI host and the later PWA read. The close checklist items name documents and states, not ledger amounts, and keep their as-of only. The R0 invoice delivery's ledger fields are named by their MATCH readback, whose snapshot the readback list shows with its basis.
