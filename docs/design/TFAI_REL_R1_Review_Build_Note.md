# Release check TFAI-RR-REL-R1-001: builder corrections

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-001, ChatGPT, narrow independent release check of R1a + R1b part 1 at `a80a2cf`, posted on PR #65 on 2026-12-21 17:22 UTC: CHANGES_REQUIRED, findings REL-R1-REV-001 to -008 (3 BLOCKING, 4 MAJOR, 1 MINOR) |
| Authority | TFAI-DEC-REL-R1-001 (Owner release authorization, 2026-12-21 12:52 UTC) and the Owner's choice of this check as gate A-3 (14:54 UTC); one review round: the builder corrects and records each disposition here and in the pull request body, the Owner verifies (governance/DEVOPS.md) |
| Branch | `fix/rel-r1-review` from main `a80a2cf`; one draft pull request to main |
| Schema | Head 33 to 34 (banking migration 0020, reversible; no table changes) |
| Status | Implemented, Builder-tested. Not independently verified. REV-006's rehearsal on the QA project is the Owner's run (NOT_EXECUTED until then) |

## 1. Dispositions

| Finding | Severity | Disposition | Where | Builder evidence |
|---|---|---|---|---|
| REL-R1-REV-001 | BLOCKING | Fixed. Every open INCOMPLETE_STATEMENT hold is attributed when the report is made, from the hold and its reading only: OTHER_ACCOUNT (another account named, or the reading's last four digits, currency or kind differ), OTHER_PERIOD (usable period values do not meet the month), IMPORTED (the source has its statement now), THIS_ACCOUNT (reason `HELD_IMPORT`) or UNATTRIBUTED (reason `HELD_IMPORT_UNATTRIBUTED`, fail closed until the user resolves the hold). Either reason makes the run INCOMPLETE (or STALE) and not exportable as final; `gates.held_imports` lists every hold with its attribution and whether it blocks. A hold proven unrelated does not block | `banking/sql/rel_r1_review.sql` §1, migration `banking/0020` | Red (0020 moved aside): a balanced month with a hold of this account and one without account evidence was COMPLETE with both holds listed and not gating. Green: INCOMPLETE with `HELD_IMPORT` and `HELD_IMPORT_UNATTRIBUTED`; COMPLETE only after both are resolved; holds of another account or of a confirmed other period do not block, an unconfirmed period proves nothing (`tests/test_rel_r1_review.py`, 4 tests with reversibility) |
| REL-R1-REV-002 | MAJOR | Fixed. An outstanding ledger row of an earlier month that a later export no longer has stays an input row with `not_observed` (the snapshot last seen in, the export that omits it) and its origin month, as an open LEDGER_ONLY item that is never matched or paired, blocks the month (OPEN_ITEMS) and carries forward until the user dispositions it with a reason or a later run sees its row again. It is not part of the month-end ledger balance (the export no longer has it) | `rel_r1_review.sql` §2 | Red: the March run had no item for the February row its export omits (only BANK_ONLY -75.00). Green: the row stays visible with its February origin in March and April, is never matched or paired, blocks March, and closes once by the user's disposition |
| REL-R1-REV-003 | MAJOR | Fixed. An entry in both exports whose content differs is CHANGED only when every row date of it, in both exports, lies in the common coverage; an entry seen only in part is EXCLUDED (not observed whole), never CHANGED and never a correction verification. Genuine changes over complete coverage stay CHANGED | `rel_r1_review.sql` §3 | Red: full-year against month-only export with a boundary-spanning entry gave (changed, removed, added, unchanged, excluded) = (1,0,0,1,0). Green: (0,0,0,1,1); a real change inside the coverage is CHANGED |
| REL-R1-REV-004 | MAJOR | Fixed. The K4 workbook pre-conversion guards (formula, hidden sheet, external reference) use a namespace-safe tag test (`inXmlTag_`): any valid XML prefix, or none, matches; a workbook whose structure cannot be read stays out of conversion | `agent/k4/intake.js`, `governance/TFAI_Scope_Guard.json` (reviewed agent surface) | Red: the new prefix case in `worker/test/k4_untrusted.test.mjs` failed on the old intake.js (0 pass, 1 fail). Green: pass, with the R1A2-REV-006 cases; constant-value workbook still passes |
| REL-R1-REV-005 | MINOR | Accepted as a review limitation, no code change. The reviewer could not run `tools/release_evidence.py check-release`; the release record is rebuilt at the new release commit and the builder runs the check there and reports its output and exit code as builder evidence, never as independent execution | release record on PR #65 (rebuild after the merge) | NOT_EXECUTED independently, stated as such |
| REL-R1-REV-006 | BLOCKING | Fixed in the plan and given a rehearsal. Plan rev 0.3 (PR #65): a retained branch `pre-r1-upgrade` made from production just before the upgrade and kept until acceptance; R-2 restores production from it at its head with the Neon CLI (no history window), keeps the upgraded state as a named branch, puts the R0 Worker back and checks the R0 binding, `/healthz` and the connector. New mode `qa_run.sh --rollback-rehearsal` (`release/qa/README.md` §7) does the same on a QA child branch: upgrade, restore, R0 state, binding, an authorized R0 tool call through `tfai_api_call`, the R0 Worker's `/healthz`, and the preserved upgraded branch at head 34. Gate A-4 of the plan | `release/qa/qa_run.sh`, `release/qa/README.md`, plan rev 0.3 | Script syntax (`bash -n`), option guards and a structural test of the block's order and checks (`tests/test_wp01_qa_script.py`). The rehearsal itself needs Neon and Cloudflare: Owner run, NOT_EXECUTED until then |
| REL-R1-REV-007 | BLOCKING | Fixed. `upgrade.sh` counts, read-only through the backup reading role (row security does not limit it), active accounts, companies, setup rows and the rows of every business table: INVENTORY after ROLES and before the fence, FENCED_INVENTORY under the fence before MIGRATE. With `TFAI_UPGRADE_EXPECT_COMPANIES=n` it refuses with `E-UPGRADE-NOT-EMPTY` unless there are exactly n companies and no business row. The files hold counts only. Plan rev 0.3 sets n = 1 | `operations/management/commands/tfai_upgrade_migrate.py` (`--users`, `--inventory`), `release/upgrade.sh`, `release/upgrade.md` P-7 | `tests/test_wp00_upgrade.py`: an empty installation upgrades with its verified archive; a second company or one business row (no source document) stops before the fence, schema and data unchanged; the same under the fence stops before MIGRATE and rollback gives NOT_NEEDED. Red: these steps do not exist at `a80a2cf` (no separate red run) |
| REL-R1-REV-008 | MAJOR | Fixed. PREFLIGHT, before anything is written: the interpreter (`TFAI_PYTHON`, this checkout's `.venv`, else the main checkout's: a new worktree has none) must import psycopg and django; the tools (`git`, `age`, `psql` when used); one active account as `tfai_svc` (P-3); the production Worker configuration and its dry-run build (`release/worker_config.py check`: name, entry, compatibility, vars, `PUBLIC_ORIGIN`, schema head, data class, `OAUTH_KV` in `[[kv_namespaces]]`, a build newer than the sources); after the upgrade `worker_config.py fill` writes the three binding values. The plan keeps the R0 Worker version id for R-2. Configuration files are ignored by Git | `release/upgrade.sh`, `release/worker_config.py`, `.gitignore`, `release/upgrade.md` P-3, P-4 | `tests/test_wp00_upgrade.py`: each missing piece stops at PREFLIGHT with nothing changed; from a new detached worktree without `TFAI_PYTHON` the main `.venv` is found. Red: that worktree case failed on the old upgrade.sh (`.venv/bin/python: No such file or directory`) |

## 2. What is not changed

The approved documents keep their wording. No production step, deployment or cost. The QA run and the rollback rehearsal are the Owner's.

## 3. Owner verification

1. Read the dispositions (this note and the pull request body); merge the pull request when satisfied (one round, no second review).
2. Run `bash release/qa/qa_run.sh <merge commit>` (gate A-2) and `bash release/qa/qa_run.sh <merge commit> --rollback-rehearsal` (gate A-4) and paste both summary blocks into the project thread.
3. The builder then rebuilds the release record at the merge commit (REV-005) and amends TFAI-DEC-REL-R1-001's release commit and schema head.

## 4. Release verification TFAI-RR-REL-R1-002 (delta to `1a101a5`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-002, ChatGPT, narrow verification of the corrections above at release commit `1a101a5`, posted on PR #65 on 2026-12-21 21:27 UTC: CHANGES_REQUIRED, findings REL-R1-VER-001 to -005 (1 BLOCKING, 3 MAJOR, 1 MINOR) |
| Authority | TFAI-DEC-REL-R1-001; the Owner's choice of 2026-12-21 21:32 UTC: correct, the Owner verifies and merges, then one delta-only independent re-check at the merge commit; only MINOR left closes gate A-3, any BLOCKING goes back to the Owner |
| Branch | `fix/rel-r1-verify` from main `1a101a5`; draft pull request #67 to main |
| Schema | Head 34 to 35 (banking migration 0021, reversible; no table changes) |
| Status | Implemented, Builder-tested. Not independently verified |

| Finding | Severity | Disposition | Where | Builder evidence |
|---|---|---|---|---|
| REL-R1-VER-001 | BLOCKING | Fixed. A hold is set aside for an account's month only on established evidence: a statement imported from the source since (IMPORTED); a usable period (confirmed, or validated by the parser) that does not meet the month (OTHER_PERIOD); a usable `currency` or `account_last4` value of another account, or the account a system-raised hold names, with nothing established or claimed pointing to this account (OTHER_ACCOUNT). The reading's record-level currency (CAD when omitted), kind and last four digits are host claims and never set a hold aside; a contradiction keeps it blocking (THIS_ACCOUNT); claims alone give THIS_ACCOUNT (they point here) or UNATTRIBUTED. Each attribution shows `basis.account` and `basis.period` (ESTABLISHED, CLAIMED, NONE). The user clears a blocking hold by resolving it, confirming the reading's values, or importing a complete statement | `banking/sql/rel_r1_verify.sql`, migration 0021 | Red at `d9c1b9d`'s parent: a USD claim on a CAD account left the month COMPLETE. Green: `tests/test_rel_r1_review.py` (USD claim, wrong digits with the currency omitted, card kind, unconfirmed currency value: all block; a confirmed foreign currency or confirmed other digits: OTHER_ACCOUNT, not blocking; confirmed foreign currency with this account's digits: blocks; a USD account and an omitted currency: blocks; 0021 reversible) |
| REL-R1-VER-002 | MAJOR | Fixed. The K4 workbook guards decode XML entity and character references before they compare (`inXmlDecode_`); a malformed or unknown reference fails closed. A sheet is visible only with no `state` attribute or every `state` attribute decoding to exactly `visible`; the start tag is read whole even when an earlier attribute value holds `>`. A defined name whose decoded text holds `[`, or whose text cannot be decoded, is EXTERNAL_LINK | `agent/k4/intake.js` | Red: `state="&#104;idden"` passed as visible. Green: `worker/test/k4_untrusted.test.mjs` (decimal, hex, mixed, very hidden, spaced, unknown, malformed and bare `&` states, a `>` before `state`, a prefixed element; visible, encoded visible and no state pass; encoded and malformed external names refused; a constant and a local reference pass; formula control). The new regular expression is added to the reviewed K4 surface (`governance/TFAI_Scope_Guard.json`): it parses attributes and holds no host or path |
| REL-R1-VER-003 | MAJOR | Fixed. `release/python.sh` holds the one interpreter resolution that `upgrade.sh` and `rollback.sh` both source: `TFAI_PYTHON`, else the checkout's `.venv`, else the main checkout's from a detached worktree; absolute. `rollback.sh` checks it first (`E-ROLLBACK-PYTHON`, nothing changed) | `release/python.sh`, `release/upgrade.sh`, `release/rollback.sh` | Red: from a detached worktree without `.venv`, rollback failed with "the database state cannot be read". Green: `tests/test_wp00_upgrade.py` test 9 (upgrade stopped under the fence before the migration, rolled back from that worktree without `TFAI_PYTHON`: `ROLLBACK_NOT_NEEDED`, head 4, NORMAL) |
| REL-R1-VER-004 | MAJOR | Fixed. The retained branch is now made under the fence: new step RESTORE_POINT between FENCED_INVENTORY and MIGRATE (`release/upgrade.md` P-8). With `TFAI_UPGRADE_RESTORE_POINT=<branch>` (required for data class REAL) the script records the restore-point digest of every setup, binding and business table (`tfai_upgrade_migrate --fingerprint`, read-only through the backup reading role, digests only), waits while the Owner makes the branch in a second window and checks that it is listed, takes the typed name, digests again and goes on only when the name matches and nothing changed (`E-UPGRADE-RESTORE-POINT`, `E-UPGRADE-DRIFT`; fence on, R-1). Plan rev 0.4 (PR #65): step C moves into step D; R-2 adds R0's `tfai_maintenance --off` after the restore. The QA rehearsal follows the same order (`restore_point_made_under_the_fence`). Limit: the script cannot see Neon; that the branch exists with the right parent is the Owner's check of the branch list, and the rehearsal shows the restore from it | `release/upgrade.sh`, `operations/management/commands/tfai_upgrade_migrate.py`, `release/qa/qa_run.sh`, `release/upgrade.md`, `release/qa/README.md` | Red: the old script upgraded a REAL instance with no restore point and no wait. Green: `tests/test_wp00_upgrade.py` test 10 (no name: PREFLIGHT stop; wrong name: stop, R-1; a setup change while waiting: `E-UPGRADE-DRIFT` naming `tfai_account`, R-1; no change: completes with `restore_point.txt`); `tests/test_wp01_qa_script.py` |
| REL-R1-VER-005 | MINOR | Accepted as a review limitation, no code change. The builder rebuilds the release record at the merge commit and runs `check-release` there as builder evidence | release record on PR #65 | After the merge |

Owner verification: read the dispositions and merge #67 (merge commit); then `qa_run.sh <merge commit>` (A-2) and `qa_run.sh <merge commit> --rollback-rehearsal` (A-4, now with the restore point at RESTORE_POINT); the builder rebuilds the release record and writes the delta-only re-check prompt.

## 5. Release delta re-check TFAI-RR-REL-R1-003 (delta to `c690260`) and known issue REL-R1-KI-001

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-003, ChatGPT, delta-only re-check at release commit `c690260`, posted on PR #65 on 2026-12-22 00:34 UTC: CHANGES_REQUIRED. REL-R1-VER-002, -003 and -004 CLOSED; REL-R1-VER-001 stays open through REL-R1-DLT-001 (BLOCKING); REL-R1-DLT-002 (MINOR, review limitation) |
| Authority | TFAI-DEC-REL-R1-001. A BLOCKING finding goes back to the Owner: how to go on is the Owner's decision, open when this branch was made. The branch only prepares the correction; it merges, deploys and authorizes nothing |
| Branch | `fix/rel-r1-dlt` from main `c690260` |
| Schema | Head 35 to 36 (banking migration 0022, reversible; no table changes) |
| Status | Implemented, Builder-tested. Not independently verified |

| Finding | Severity | Disposition | Where | Builder evidence |
|---|---|---|---|---|
| REL-R1-DLT-001 | BLOCKING | Confirmed by a test at `c690260` and fixed. A currency value counts as evidence only when it is a code of `tfai_currency`; any other text, confirmed or not ("CDN", a misread code), names no currency and proves nothing. Digits the reading shows and the user has not rejected count as a claim even when they are unconfirmed or printed masked and the host left its record-level claim out: digits of this account keep the hold blocking. Found by the builder in the same check: a confirmed period that ends before it starts proved another period; it now proves nothing. Separate valid evidence of another account still sets the hold aside | `banking/sql/rel_r1_dlt.sql` (`tfai_recon_hold_attribution`) | Red at `c690260`: for "CDN", "zzz", unconfirmed and masked digits of this account beside a confirmed USD, and the reversed period, the month was COMPLETE and exportable as final. Green: `test_an_invalid_or_contradicted_identifier_never_sets_a_hold_aside`, `test_the_delta_migration_is_reversible` |
| REL-R1-DLT-002 | MINOR | Accepted as a review limitation, no code change. The builder runs `check-release` at the release commit as builder evidence | release record on PR #65 | After the merge |
| REL-R1-KI-001 | MINOR (builder; the re-check agrees) | Fixed here because the release commit changes anyway. `ledger_snapshot_status` and `intake_run_start` take the Ontario calendar day (`tfai_today`); a journal export's as-of day in the status is the Ontario day too, as in its ledger basis | `banking/sql/rel_r1_dlt.sql` | Red at `c690260`, green here, with the database clock on both sides of midnight in Ontario, winter and summer: `test_the_status_counts_ontario_days_in_the_evening_too`, `test_a_journal_exports_age_in_the_status_is_the_age_of_its_basis_at_any_hour`, `test_a_historical_run_waits_until_the_year_has_ended_in_ontario`. The test expectation that failed in the evening (`test_wp06_reports.py`, general ledger age) is corrected as on PR #65 |

## 6. Independent check TFAI-RR-REL-R1-004 (delta to `0c11ea8`)

ChatGPT, posted on PR #65 on 2026-12-22 02:06 UTC: PASS_WITH_FINDINGS. REL-R1-VER-001, REL-R1-DLT-001 and REL-R1-KI-001 CLOSED on static review; two MINOR findings.

| Finding | Severity | Disposition | Where | Builder evidence |
|---|---|---|---|---|
| REL-R1-CHK-001 | MINOR | Accepted. The boundary test for a June 30 fiscal year-end is added: refused at 03:59:59 UTC on July 1, accepted at 04:00:00 UTC. No product change; the test is on the release branch, after the release commit | `tests/test_wp04_intake_runs.py`, `test_a_historical_run_of_a_june_year_end_waits_for_ontario_midnight_in_daylight_time` | Green on the release branch, whose product code is that of `0c11ea8` |
| REL-R1-CHK-002 | MINOR | Accepted as a review limitation (formerly REL-R1-DLT-002), no code change. `check-release` was run by the builder only | release record on PR #65 | 15 of 15 PASS, builder evidence |

## 7. Defect found after the deployment: REL-R1-USE-001 (ledger exports from the Drive intake)

| Field | Value |
|---|---|
| Found | 2026-12-22, by the builder, while the first-use steps were checked against the deployed release `0c11ea8`, before any real data. Not found by the builder tests, the phase reviews or the release checks: every test registered its ledger file with a declared kind, which the Drive intake cannot do |
| Effect | Every ledger export that came in through the Drive intake is refused with `E-INPUT-KIND` by `snapshot_import`, `ledger_report_import` and `trial_balance_import`. The reconciliation against the ledger, the ledger reports and the trial balance cannot be done from the Inbox. Settings, intake and statement imports are not affected; nothing wrong is recorded |
| Cause | The agent knows only the media type, so K3 gives each of its CSV files the kind `STATEMENT_CSV` (`tfai_intake_kind`), and the kind of a source never changes. The three ledger imports took `LEDGER_SNAPSHOT` only |
| Authority | TFAI-DEC-REL-R1-001. The branch only prepares the correction; it merges, deploys and authorizes nothing |
| Branch | `fix/r1-intake-ledger-csv` from main `0c11ea8` |
| Schema | Head 36 to 37 (banking migration 0023, reversible; section 8 adds the table changes). The Worker accepts head 37 only |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Decision | Reason |
|---|---|
| The first import decides the use of a CSV the agent registered: the ledger imports take it when no statement was imported from it, and `statement_import` refuses a CSV that a ledger import has used. The kind stored with the source is not changed | One file is never both a statement and a ledger export, and the user does not have to declare a kind in Drive or by file name. The mapping, the columns and the balance checks of each import still decide whether the file can be read |
| A file whose kind the user declared (`source_candidate`, the Operator path) keeps the R0 rule | The declaration is the user's; it is not overridden |
| One advisory lock per source (`tfai-source-use`, before the account lines lock; `TFAI_Lock_Order.json`) | Two imports at the same time cannot both use one file |
| Parser `CSV@3` replaces `CSV@2` | The statement and snapshot import are code of the registered parser, and a parser version names one code (WP-03 D-33). What a file is read as does not change; records of `CSV@2` keep their name; the reverse makes `CSV@2` active again |

Builder evidence: `tests/test_rel_r1_use.py`. Red at `0c11ea8` (the reverse migration in the same file shows the refusal again), green here: one month reconciled to COMPLETE, after the user confirmed its matches, from a statement and a journal export that both came in through the agent; general ledger, chart of accounts and trial balance from the agent; one file never used twice, in both directions, also when two imports run at the same time; declared kinds unchanged; the function's grants and guard; reverse and forward twice.

## 8. Formats from the Inbox to the reconciliation: REL-R1-USE-002 to -005

Found on 2026-12-22 when the Owner stated how the product is used: the AI host reads the PDF files directly from Drive; ledger reports come as CSV and as PDF, from several accounting packages; statements are mainly PDF, and also CSV, HTML and email. These are approved requirements (INT-001, LED-001, LED-002, LED-010; FSD 1.0 FU-3 item 4, FU-18, FU-25), so the gaps below are defects of the release and are corrected on the same branch, before the first real data.

| Defect | Effect in the deployed release `0c11ea8` | Correction |
|---|---|---|
| REL-R1-USE-002 | A ledger report as PDF could be registered, read by the AI host and confirmed, but no import took the reading | `extraction_submit` takes a printed table (`table`, by page); `ledger_report_import` and `trial_balance_import` take `record_id`, a LEDGER_EXPORT reading, instead of `source_id` |
| REL-R1-USE-003 | `reconciliation_run` took a journal export with an entry number per row only. A general ledger report by account has none, so it could not be reconciled against, neither as CSV nor as PDF | A `GL_DETAIL` import also records its rows as a snapshot of form `ACCOUNT_LINES`, which the reconciliation of that account takes |
| REL-R1-USE-004 | A CSV report with other date forms, the account as a heading above its rows, a column without a name, or a title above the trial balance was refused | `ledger_report_import` takes `date_format`, `period_start` and `account_sections`; a column without a name is named by its position (`#1`); titles, footers and the total row of a trial balance are skipped |
| REL-R1-USE-005 | The Confirmation view took one value at a time. A statement or ledger PDF has one to several hundred values, so confirming a PDF was not practical | One form per document page confirms the values shown on that page together |

| Decision | Reason |
|---|---|
| FU-3 item 4 stands: K3 has no PDF parser. The host reads, K3 decides the binding, the user confirms every value | Approved design (RB-REV-002); product rule 3 |
| The figures of a ledger reading are checked before the confirmation is asked for: rows numbered without a gap, opening plus rows equal closing for every account of a GL detail, the total of an aging, debits equal to credits in a trial balance. A reading that does not add up is refused naming its row, and nothing is stored | The user does not confirm a page that is known to be misread, and a page left out is found |
| The rows of a reading go through the code of the CSV import | One set of rules for both formats |
| A corrected reading (`supersedes_record_id`) gives a new report; the earlier one stays and is no longer current | FU-18 snapshot rules; nothing is deleted |
| The ledger balance of an `ACCOUNT_LINES` snapshot is the report's opening balance plus its rows | The report prints both; the closing balance is checked |
| An account stays on one form of export from month to month (`E-SNAPSHOT-NONE`, reason `LEDGER_FORM`) | The rows of two forms cannot be told to be the same row, so an earlier open item could be counted twice |
| Entry compare, change requests and readback still need `JOURNAL_LINES` | They work on entries, which a report by account does not show |
| The page form carries the identifier and hash of every value shown. K3 checks each one and takes all or none; the form of page two or later also needs the page box (FU-3 item 2, `E-PAGE-NOT-SEEN`). Single confirmation and rejection stay | The confirmation is still the user's, still bound to what was shown, and still stored per value. The box stands under the page instead of beside each value |

Formats checked from the registered Inbox file to a COMPLETE reconciliation (`tests/test_rel_r1_formats.py`, `tests/test_rel_r1_pdf.py`; synthetic files):

| Document | Format | Read by |
|---|---|---|
| Statement | PDF, HTML, email body as text, email body as HTML, PDF attached to an email, CSV without column names | AI host, confirmed by the user |
| Statement | CSV, CSV attached to an email | K3 parser |
| Ledger report | PDF with debit and credit columns, PDF with one signed amount column | AI host, confirmed by the user |
| Ledger report | CSV with an account column, CSV with account headings, MM/DD/YYYY dates and an unnamed column | K3 |

Limits:

- The layouts in the tests are invented. No real export of Wave, QuickBooks, Xero or another package was used, and the AI host's reading of a real PDF is not part of these tests: they submit the reading a host would submit. NOT_EXECUTED: a run with a real host, a real Drive connector and a real PDF.
- Email means an `.eml` file in the Inbox (FU-25 item 2). Reading a mailbox directly is FU-10, release R2.
- A single signed amount column must be positive for a debit; otherwise the reading gives debit and credit columns.
- A whole account missing from a general ledger reading is found only when that account is reconciled.
- An account whose opening balance is not shown, or whose side the export does not settle, has no ledger balance in the reconciliation report; the report says so and the month stays incomplete (section 9, REL-R1-UPD-004).
- One reading holds at most 2,000 values, so a longer ledger PDF is exported per account or per period.
- `AI_DRIVE_CONNECTOR` is a compliance decision of the Owner. The host reads real documents through its Drive connector only after that decision is recorded as PERMITTED.

The tool catalogue changes: `extraction_submit` (`table`), `ledger_report_import` (`record_id`, `date_format`, `period_start`, `account_sections`) and `trial_balance_import` (`record_id`). The migration is reversible while no imported report depends on what is new here: no report from a reading, no `ACCOUNT_LINES` snapshot, no date format, opening balance, account heading or unnamed column (section 9, REL-R1-UPD-009); otherwise the reverse is refused with `E-REVERSE-DATA`, and the way back is the retained database branch of the release plan.

Builder evidence: the two test files above, `tests/test_rel_r1_use.py` and, for the page confirmation, `tests/test_wp03_web.py` with `worker/test/review_page.test.mjs`.

First CI run, at `cc105fe`: 1263 passed, 1 failed, 5 skipped. The failure was a test fixture, not the product: `tests/test_wp09a_reset_execute.py` writes one synthetic row into every company table and left out what the snapshot table now requires (one origin, and an entry identity unless the form needs none). The fixture names an `UNSUPPORTED` file with its mapping, as before. The reset itself clears all company tables in one statement, so the new reference from a snapshot to its report does not change its order. The file passes locally after the correction (6 tests).

## 9. Release check TFAI-RR-REL-R1-005 (update 1 at `00915ef`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-005, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, REL-R1-UPD-001 to -009 (three BLOCKING, five MAJOR, one MINOR). A static review; REL-R1-USE-005 closed by it |
| Reviewed target | main `00915ef` (schema head 37, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-22: correct all nine findings, then one independent check of this change only |
| Branch | `fix/rel-r1-use-review` from main `00915ef` |
| Schema | Head 37 to 38 (banking migration 0024, reversible). The Worker accepts head 38 only. Migration 0023 is unchanged forward; its reverse is corrected (UPD-009) |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-UPD-001 BLOCKING | Yes | `tfai_reading_use_do` applies the one-use rule of section 7 to every import that names a reading (`ledger_report_import`, `trial_balance_import`, and the statement made from a reading), under the same advisory lock and before the account lines lock. A file that gave a statement gives no ledger report, and the reverse; a kind the user declared is kept |
| REL-R1-UPD-002 BLOCKING | Yes | Every row of an account counts, with or without a running balance. Opening balance plus movements must be the closing balance wherever the account shows both, as debit less credit or as credit less debit, and the running balances shown must agree on the way. An opening balance below rows of its account and rows below its closing balance are refused. Each refusal names its row and stores nothing |
| REL-R1-UPD-003 BLOCKING | Yes | The reading states how many pages the report has (`page_count`); the pages must be 1 to n, each once and in order, and "pages a-b" is one of the values the user confirms. A trial balance reading needs its printed total row, and the total must be the sum of the debits and of the credits (a CSV that prints one is held to it too). The totals an account of a general ledger prints must be those of its rows |
| REL-R1-UPD-004 MAJOR | Yes | An opening balance that is not known stays unknown: the ledger balance is not available and the month stays incomplete (`LEDGER_BALANCE_UNAVAILABLE`). Where the running balances settle it, the opening balance is what they say. The requested monthly test found one more defect, corrected here: with exports that start each month, an outstanding row of an earlier month was reported as lost by the ledger, so the next month could not be completed; it now takes part in the matching, because its amount is in the opening balance |
| REL-R1-UPD-005 MAJOR | Yes | Dates that read both as day/month and as month/day are taken only when the file settles the order: one date that reads one way only, or a period printed above the rows that the other order would leave. The format or the period the caller names is no evidence. Otherwise the import is refused (`DATE_AMBIGUOUS`, with the row) and the way is a reading by the AI host, whose dates the user confirms. A heading that names two accounts of the chart, and a named column the export has twice, are refused |
| REL-R1-UPD-006 MAJOR | Yes | Release tooling and plan: corrected on PR #65 |
| REL-R1-UPD-007 MAJOR | Yes | Rehearsal evidence: corrected on PR #65 |
| REL-R1-UPD-008 MINOR | Yes | Plan and compliance input text: corrected on PR #65 |
| REL-R1-UPD-009 MAJOR | Yes | The reverse of migration 0023 is refused (`E-REVERSE-DATA`) also when a report has a date format, opening balances, account headings or an unnamed column, with or without a snapshot. The test compares the reversed database with one installed separately at head 36: functions, tools, constraints, indexes, columns, policies, privileges, triggers and parsers are equal |

Limits that remain:

- K3 has no PDF parser. A row the host leaves out of a page it did read, in a report whose printed totals are also left out or still agree, and a page count the host states wrongly, are found only by the user's confirmation against the document. The user confirms the page range with the values.
- A reading must show the opening and the closing balance of every account. A CSV need not: an account in it that prints neither a closing balance nor totals has nothing its rows can be checked against. When it is reconciled, the statement side shows the difference.
- A CSV whose dates all read two ways and that prints no usable period cannot be imported as a CSV.

Builder evidence: `tests/test_rel_r1_upd.py` (41 tests; with the corrections taken out of the migration 36 of them fail and 5 pass, the 5 being cases that were right before), `tests/test_rel_r1_use.py` (the reverse), and the changed cases of `tests/test_rel_r1_pdf.py`. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 10. Release check TFAI-RR-REL-R1-006 (update 1 at `da37cb6`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-006, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, REL-R1-FIX-001 to -005 (one BLOCKING, two MAJOR, two MINOR). A static review; REL-R1-UPD-001, -004, -006, -008, -009 and REL-R1-USE-001 closed by it |
| Reviewed target | main `da37cb6` (schema head 38, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-22: correct all five findings, then one independent check of this change only |
| Branch | `fix/rel-r1-upd-review` from main `da37cb6`; merged by the Owner as PR #71 (`a507248`). -004 and -005 on `release/r1-first` (PR #65) |
| Schema | Head 38 to 39 (banking migration 0025, reversible: functions and tool descriptions only). The Worker accepts head 39 only. Migrations 0023 and 0024 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-FIX-001 BLOCKING | Yes | Every total row of a reading that prints a figure is kept with its row, a printed 0.00 included, and checked where it stands: it must be the sum of the rows above it, from the beginning or from an earlier total (the total of a page or a section). The last total must count every row, and no row may follow it. A cell left blank beside a printed one is a zero; a total row without any figure is a heading. In a general ledger the rule holds for each account and for the whole report. A total belongs to the account its row names (also as "Total for ..."); one that names no account must be right for the account above it or for the report. An opening balance may be counted in it, on the side of its account only. The same rule holds for a trial balance (a CSV that prints totals too) and for the total and the age columns of an aging. A second closing balance of an account that differs from the first is refused |
| REL-R1-FIX-002 MINOR | Yes | `OPENING_PLUS_MOVEMENTS` and `PRINTED_TOTAL` name the row that prints the figure (`field`) and the account (`account`), in a multi-account report and in an export of one account |
| REL-R1-FIX-003 MAJOR | Yes | A date above the rows settles how dates read only when its line says nothing but the period: a range of two dates (with or without For, Period, Date range or From before it; two dates side by side only after such a label), or one date after its label (as of, as at, to, period ending; from, start date). Two lines that name different ends are no evidence. "Generated March 31, 2026", a date alone and any other sentence are none. One date that reads one way only still settles the file |
| REL-R1-FIX-004 MAJOR | Yes | `release/qa/qa_run.sh` (PR #65): both upgrades of the rehearsal, and the agent registration, count only when the program and every part of its output pipe end with exit status 0; the printed result and the step log are still checked. After the release's Worker was checked, the script puts the Worker of the base back with `wrangler rollback` before it asks for the branch restore, the order of plan step R-2; the health check follows when the fence is off. `tests/test_wp01_qa_script.py` runs the whole rehearsal block with stand-ins, once with each upgrade program ending in an error |
| REL-R1-FIX-005 MINOR | Yes | The build log of the release commit holds the full sha256 of the bundle, computed in the run that built it, and the record quotes it: `evidence/r1/update1/a507248/worker_build_a507248.log` (PR #65) |

Limits that remain, besides those of section 9:

- A general ledger or trial balance that prints totals in a way the rule does not know (for example a net movement in a row called total) is refused, not guessed. The reading then has to be corrected, or the export made in another form.
- A total of the whole general ledger that counts the opening balances is taken only when the side of every opening balance is known from the rows.
- When the call names no as-of date, the as-of date of a CSV is still the last date printed above its rows (LED-002), whatever that line says; the answer and the report show it. It settles nothing about how the dates of the rows read.
- The totals of a general ledger CSV are not checked: a CSV is complete by its bytes, and its running and closing balances are.

Builder evidence: `tests/test_rel_r1_fix.py` (59 tests; at `da37cb6` 31 of them fail and 28 pass, the 28 being cases that were right before) and the changed row numbers in `tests/test_rel_r1_upd.py` and `tests/test_rel_r1_pdf.py`. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 11. Release check TFAI-RR-REL-R1-007 (update 1 at `a507248`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-007, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, REL-R1-FCK-001 to -003 (one BLOCKING, one MINOR, one MAJOR). A static review; REL-R1-FIX-004 and -005, the plan, the scripts and the release record closed by it |
| Reviewed target | main `a507248` (schema head 39, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-22: correct all three findings, then one independent check of this change only |
| Branch | `fix/rel-r1-fck` from main `a507248`; merged by the Owner as PR #72 (`986e107`, the release commit of update 1) |
| Schema | Head 39 to 40 (banking migration 0026, reversible: functions and tool descriptions only). The Worker accepts head 40 only. Migrations 0023 to 0025 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-FCK-001 BLOCKING | Yes | What a printed total is the total of comes from the words of its row, no longer from a sum that fits. Grand total and report total: every row above it, and no row below it. Page total: the rows of its page. Total carried forward, to date, running total: every row above it. Section total: the rows since the last section. Subtotal: the same, or the account above it. "Total" with a name: the rows of the account or party of that name, else whole sections above it. "Total" alone: at the end of a page or of the report, every row above it or its page's own; in a trial balance row without an account also a section's. A total that does not fit its own words is refused with its row. As before the last total counts every row and no row follows it. In an aging every total row that prints any figure is checked, a blank cell in it is a zero, and figures in a row without a party are refused (`E-MAP-INVALID`) |
| REL-R1-FCK-002 MINOR | Yes | Every refusal of a closing balance names the row, the account and the rule (`OPENING_PLUS_MOVEMENTS`, `CLOSING_LAST`), with or without a running balance, for one account or several, for a CSV and a reading. Long digit runs in these two details are masked |
| REL-R1-FCK-003 MAJOR | Yes | Another line above the rows that speaks of an end, a start or a period and holds a date, a month or a year in any spelling must name the same day in a form that reads one way only. Otherwise the printed period settles nothing and ambiguous dates are refused (`DATE_AMBIGUOUS`), with or without dates in the call. "Generated 04/09/2026" and lines like it claim no period |

Limits that remain, besides those of sections 9 and 10:

- "Total" alone at the foot of a page may be the page's sum or the sum to date: both are taken, because the words do not say which. "Total" or "Subtotal" below an account may be that account's or, when it is not, the wider one.
- A total with the name of a group that leaves out an account printed inside the group is refused; the reading then has to be corrected or the export made in another form.
- The totals of a general ledger CSV and of an aging CSV are not checked: a CSV is complete by its bytes. Those of a trial balance CSV are.
- A date written as eight digits is stored masked (account number rule); a line that claims a period with one therefore settles nothing.

Builder evidence: `tests/test_rel_r1_fck.py` (66 tests; at `a507248` 49 of them fail and 17 pass, the 17 being cases that were right before) and one changed expectation in `tests/test_rel_r1_upd.py`, a refusal that now names its rule. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 12. Release check TFAI-RR-REL-R1-008 (update 1 at `986e107`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-008, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, REL-R1-RCK-001 (BLOCKING) and -002 (MAJOR). A static review; REL-R1-FCK-002, REL-R1-FIX-002, REL-R1-UPD-002, REL-R1-USE-003, the migration, the release record and the plan closed by it |
| Reviewed target | main `986e107` (schema head 40, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Branch | `fix/rel-r1-rck` from main `986e107`; merged by the Owner as PR #73 (`c6da0c5`) |
| Schema | Head 40 to 41 (banking migration 0027, reversible: functions only). The Worker accepts head 41 only. Migrations 0023 to 0026 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-RCK-001 BLOCKING | Yes, also for section totals, running totals and totals with another name | What the words of a total row say comes before the account in its row. A page's, a section's, a running and the report's total is never checked against one account. The account of the row counts only when the words leave it open: Total, Subtotal, or Total with the name of that account. The name must be the same words; either side may leave out the account number. A total with another name, or with a part of the account's name ("Total Expenses" in the row of Office Expenses), is checked as a section's. Every text cell of the row is read, also the date cell. Two cells that say different things (Page total and Section total; "Total A" in the row of B) are refused with their row (`PRINTED_TOTAL`) |
| REL-R1-RCK-002 MAJOR | Yes, for the end and for the start of a period | A line above the rows is read as a whole instead of by its last or first date. It names the period only as one label with one date, or one range, with nothing else in the line that could be a date or a limit. Every line that could hold a date must be such a line and agree with the period, or say that the report was printed (generated, prepared, run, report date, ...) on its only date. Any other line leaves the period open, and dates that read two ways are refused (`DATE_AMBIGUOUS`), with or without dates in the call |

The rule for the dates is now a list of what is accepted, no longer a list of what is excluded: an unknown wording is refused, not guessed.

Limits that remain, besides those of sections 9 to 11:

- A line above the rows with a number and a month or a word such as "to" or "period" that is no period (an address in "12 March Road", "Accounts 1000 to 5999") leaves the period open. It matters only when the dates of the rows read two ways; the export then has to be made with dates as YYYY-MM-DD.
- A year with two digits, or a day and month that read two ways ("As of 03/04/2026"), never settles a period, also when the other lines agree.
- A running total below one account's rows is that of every row above it, also when it was meant for the account only; such a report is refused.

Builder evidence: `tests/test_rel_r1_rck.py` (59 tests; at `986e107` 43 of them fail and 16 pass, the 16 being cases that were right before). Two expectations changed in `tests/test_rel_r1_fix.py`: a wrong page total is now refused as the page's, without an account, and a right one no longer stands in for the account's total. Besides the tests, 120,000 random lines made of labels, dates and print words were tried on the date rule: every line that settled the end or the start was one range or one label with its date. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 13. Release check TFAI-RR-REL-R1-009 (update 1 at `c6da0c5`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-009, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, REL-R1-NCK-001 (BLOCKING) and -002 (MAJOR). A static review; the migration, the update records and the release record closed by it |
| Reviewed target | main `c6da0c5` (schema head 41, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-22: correct both findings, then one independent check of this change only |
| Branch | `fix/rel-r1-nck` from main `c6da0c5`; merged by the Owner as PR #74 (`7de731c`) |
| Schema | Head 41 to 42 (banking migration 0028, reversible: functions only). The Worker accepts head 42 only. Migrations 0023 to 0027 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-NCK-001 BLOCKING | Yes, also with the name of the other account alone in a cell ("A" in the row of B), with a named subtotal, with two sections, and in the rows of an opening or closing balance | One function (`tfai_printed_total_claim`) reads every cell of a total row that is no figure, also one beyond the last column, and says what the row is the total of. Each cell must say the same or leave it open. Refused with the row (`PRINTED_TOTAL`), whatever the figure: cells that name two accounts, two sections, an account and a section, or two scopes (page, section, running, report); an account's or a section's name beside a page's, a running or the report's total; an account's name beside a section total; a subtotal beside the report's total. A name in the row of an account that is not that account's ("Total Expenses", or "Expenses" beside "Total") is checked as a section's, never against the account. A subtotal with a name counts as a total with that name, and a subtotal in the date cell is read (it was passed over). In a general ledger the row of an opening or closing balance may not name another account (`OPENING_AND_CLOSING`). The totals of an aging report and a trial balance are read by the same function |
| REL-R1-NCK-002 MAJOR | Yes, in the date rule and in the import of a CSV | A range names the period only when both its dates are days that read one way and stand in their order. A first date without a year takes the year of the end or the one before, less than a year back; when that is no day either (February 30), the line settles nothing. Such a line also leaves the period open beside a good line, in either order, and dates that read two ways are refused, with or without dates in the call |

Changes that accept more than before, each still checked against the account's own figures: an account whose name holds the word of a scope ("Marketing Group total" for the account Marketing Group), and an account's name that stands in two cells.

Limits that remain, besides those of sections 9 to 12:

- A cell without the word total that is neither an account nor a neutral word (a month, a number, "3 entries") counts as a part of the total's name. A remark in the row of an account's total ("Total", B, "paper and ink") therefore makes it a section's total, and the report is refused when the figure is the account's only.
- A number alone in a cell that is no account of the report says nothing.
- The balance column of a total row that does not say "closing balance" is not compared; every account must have its opening and closing balance rows, which are. (Corrected in section 15.)

Builder evidence: `tests/test_rel_r1_nck.py` (69 tests). One of them compares the function with a rule written separately on 6,516 combinations of three cells, another the date rule with the meaning of 840 ranges, alone and beside a good line in either order. An earlier state of the file with 68 tests was run against `c6da0c5`: 47 failed and 21 passed, the 21 being cases that were right before. No expectation of an earlier test changed except schema heads and the function that the reversal test of section 12 looks for. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 14. Release check TFAI-RR-REL-R1-010 (update 1 at `7de731c`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-010, ChatGPT, one comment on PR #65, 2026-12-22: CHANGES_REQUIRED, one finding, REL-R1-TCK-001 (BLOCKING). REL-R1-NCK-002, the migration, the update records and the release record closed by it. A static review |
| Reviewed target | main `7de731c` (schema head 42, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-22: a total row whose label is not completely understood is refused, instead of one more correction of single forms; then one independent check of this change only |
| Branch | `fix/rel-r1-tck` from main `7de731c`; merged by the Owner as PR #75 (`9f9dd93`) |
| Schema | Head 42 to 43 (banking migration 0029, reversible: functions only). The Worker accepts head 43 only. Migrations 0023 to 0028 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-TCK-001 BLOCKING | Yes, in a general ledger, an aging report and a trial balance: "Section total Expenses" beside "Section total Income", and "Grand total Page total" in one cell, were recorded when the figure was that of the rows (27.00). At 7.00 and 20.00 the general ledger was refused before too | The rule is turned round. `tfai_printed_total_read` takes a cell apart by a closed list of forms and answers "not understood" when anything is left over; `tfai_printed_total_claim` compares what all cells of the row say. A row with a cell that is not understood, or with two cells that do not agree, is refused with its row (`PRINTED_TOTAL`), whatever its figure |

What a cell may say (the forms; punctuation, case and words such as "for", "of", "the", "net", "ending balance", "CAD" do not count):

1. The word total or subtotal, once, or not at all in a cell that is a part of the label.
2. At most one scope: the report's ("grand", "report", "ledger", "overall", "final", "all accounts" or customers, suppliers, vendors, pages, sections, groups), a running one ("carried forward", "brought forward", "to date", "running", "cumulative"), a page's, with its number, or a section's ("section", "group", "category", "class", "type").
3. "This account" or "account total": the account in whose row it stands or the one above it, never a sum of several.
4. One name, on one side of the word total: an account (party) of the report, or a section's name. Beside a page's, a running or the report's total no name is understood; a month, a year or a number beside the report's or a running total is.
5. A word that changes what is added up ("excluding", "less", "before", "previous", "not", "pages") is not understood, except in the name of an account of the report.

Between the cells: one scope, one page number, one name (the same name twice agrees), one account, and the same months, years and currency. An account that is named outside its own column is a part of the label; the account's own column only says in whose row the total stands. A section's name may not be that of an account, nor made up of the names of several accounts. An account of the report may have any of these words in its name ("Marketing Group", "Loss carried forward").

Found by the builder in the same review of the rule, and corrected here: a row "Balance Change" or "Net movement" of a general ledger reading was passed over with any figure (999.00 was recorded). It is now compared with its account: the balance column with the closing less the opening balance, the debit and credit columns with the entries. Its row may name no other account and no section.

Labels that were accepted before and are refused now, on purpose:

- "Page total c/f", "Page total carried forward": a page's or a running total; the figure of the two differs from the second page on.
- A section's or an account's name beside a page's, a running or the report's total, also without the word total ("Page total" beside "Expenses").
- Two different names in two cells, or a section's name printed over several columns ("Cost of", "Total", "Sales"). An account's name over several columns is still read.
- A section's name that consists of the names of several accounts ("Total Bank and Cash" in a report with the accounts Bank and Cash).
- A net movement of the whole report without an account.

Limits that remain, besides those of sections 9 to 13:

- The names of sections cannot be compared with anything in the report. "Total Expenses" is accepted when its figure is that of a section that ends there, whichever its accounts are.
- The rule is stricter than real exports may be. A label that it does not know refuses the whole report and names the row; it is then a case for the usage issue log. No real export was available to measure how often this happens.
- The rule knows English labels. Another word beside the word total is read as a section's name.

Builder evidence: `tests/test_rel_r1_tck.py` (103 tests). One of them compares the function with a rule written separately on every pair of 100 generated labels, with and without an account in the row (19,838 rows); another tests 126 labels with a foreign word beside a scope. The same file run against `7de731c`: 80 failed and 23 passed, the 23 being cases that were right before. The generated test of section 13 follows the stricter rule for names outside the account's column; no other expectation of an earlier test changed except schema heads. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 15. Release check TFAI-RR-REL-R1-011 (update 1 at `9f9dd93`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-011, ChatGPT, 2026-12-23, given to the builder by the Owner (not posted on PR #65): CHANGES_REQUIRED, two findings, REL-R1-LBL-001 and -002 (both BLOCKING). The migration, ownership and privileges, the update records and the release record closed by it. A static review of an offline package |
| Reviewed target | main `9f9dd93` (schema head 43, never deployed). Production is at `0c11ea8`, head 36, without real data |
| Owner's decision | 2026-12-23: the review is completed first and everything it finds is corrected at once; further re-reviews are made by Claude, in another mode and depth, instead of ChatGPT |
| Branch | `fix/rel-r1-lbl` from main `9f9dd93`; merged by the Owner as PR #76 (`cf7cb65`, the release commit of update 1) |
| Schema | Head 43 to 44 (banking migration 0030, reversible: functions only). The Worker accepts head 44 only. Migrations 0023 to 0029 are unchanged |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Reproduced | Correction |
|---|---|---|
| REL-R1-LBL-001 BLOCKING | Yes: every one of 1,032 generated labels with two expressions of one scope was read, also those that contradict each other ("Total carried forward brought forward", "Year to date total" beside "Period to date"). They were recorded when the figure was that of the rows and refused otherwise | `tfai_printed_total_read` keeps what a label says beside its scope: its direction (brought or carried forward), its span (year or period to date) and whose totals it adds up (all accounts, customers, or suppliers). Two that differ refuse the row, in one cell (read as not understood) and in two (`tfai_printed_total_claim`), whatever the figure. Words of different kinds that strengthen each other stay valid ("Grand total all accounts", "Overall report total", "Running total to date") and are compared by their figure |
| REL-R1-LBL-002 BLOCKING | Yes: with entries of 20.00 and 5.00, a balance change of 30.00 and 15.00, and one of 120.00 and 105.00, were recorded | The debit and the credit of a balance change or a net movement are each compared with the entries of the account. 20.00 and 5.00 is accepted; 30.00 and 15.00 is refused with its row (`PRINTED_TOTAL`) and nothing is stored. The difference alone on one side (15.00 and blank or zero) is accepted, because reports print a net movement so |

Found by the builder in the same search, for printed figures of a reading that nothing was compared with, and corrected here. Each was recorded with 999.00:

- The balance column of a total row, of an account or of the report, alone or beside a right debit and credit.
- An opening or a closing balance row without an account, also with the word total.
- Debit and credit beside an opening or a closing balance.

A new function, `tfai_ledger_figure_doubt`, takes every undated row of a general ledger reading that prints a figure and compares each figure that `tfai_printed_total_doubt` does not: with the account's opening and closing balance, its entries, or those of the whole report. A figure that it cannot place refuses the row.

What the words now decide besides:

- "Carried forward from the previous page" is brought forward, "brought forward to the next page" is not understood.
- A total brought forward stands above the rows of its page, one carried forward not above further rows of its page. Without page numbers (a CSV) this is not checked. (Until section 16 this held only for totals that print a debit or a credit.)
- "All customers" is accepted in a receivables aging only, "all suppliers" or "all vendors" in a payables aging only; "all accounts" everywhere.

Labels that were accepted before and are refused now, on purpose: a scope word said twice in one cell ("Grand total grand", "Running total running"), "year to date" beside "to date" in one cell, and an opening balance row that names no account.

Limits that remain, besides those of sections 9 to 14:

- "Year to date" and "period to date" are compared with each other, not with the period of the report. The figure must be that of the rows above it.
- An account whose own name holds the words "opening balance" makes its undated rows read as opening balances, and the report is refused. This fails closed and is a case for the usage issue log. "Opening Balance Equity" is read rightly since section 16.
- In a trial balance a label in the account column must begin with the word total or a known scope; "Total assets" or "Total ytd" is read as an account there. Its figures then count twice and the report is refused by its total.
- In a report with one amount column the amount beside a closing balance of an account in credit may have either sign.
- The comparison of the undated rows is that of a reading (PDF). In a CSV export the totals of a trial balance are checked; those of a general ledger and of an aging report are not (sections 10 and 11; the owner's decision on this is asked for in section 16).

Builder evidence: `tests/test_rel_r1_lbl.py` (47 tests at `fd10c22`; more since section 16). One of them takes four reports that are right (a ledger with debit and credit, one with an amount column, an aging report, a trial balance) and changes every printed figure one after the other, by ten and to the other sign, then debit and credit by the same amount, and in the ledger with debit and credit also their sides: every changed report is refused. Another compares the reading of labels with a rule written separately, on every ordered pair of 30 expressions, in one cell in three positions and in two cells. The same file run against `9f9dd93`: 33 failed and 14 passed, the 14 being cases that were right before. No expectation of an earlier test changed except schema heads. Synthetic data, invented layouts. NOT_EXECUTED: a real AI host with a real Drive connector and a real PDF; a real export of an accounting package.

## 16. Review TFAI-RR-REL-R1-012 (this pull request at `fd10c22`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-012, 2026-12-23, round 1 of at most three: a separate Claude session that did not write the change, with its own checkout, by the Owner's decision of 2026-12-23 (section 15). It is not a ChatGPT review. CHANGES_REQUIRED, twelve findings, REL-R1-CLR-001 to -012. It ran about 11,900 inputs on a local database |
| Reviewed target | `fix/rel-r1-lbl` at `fd10c22` (schema head 44, not merged) |
| Correction | In the same migration (banking 0030, head 44), which was never merged or deployed |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

The builder ran the reviewer's 68 cases before the correction (57 failed) and after it. After it 61 give the answer that the reviewer expects; the seven others are the two limits named under CLR-006 and CLR-007.

| Finding | Correction |
|---|---|
| REL-R1-CLR-001 BLOCKING: the labels of LBL-001 are not read in the row of an opening or a closing balance | Read there as well: the cells that speak of a total, or of where a balance comes from or goes to. A total of something else, "brought forward" at a closing balance, "carried forward" at an opening one, and two words that differ refuse the row |
| REL-R1-CLR-002 MAJOR: the place of a total that prints only a balance is not checked | `tfai_printed_total_place` checks every total row that prints a figure, in a ledger, an aging report and a trial balance. A total carried forward as the first row of a page is refused too |
| REL-R1-CLR-003 BLOCKING: with the word total, "balance change" or "closing balance" does not decide the figure | They decide it with or without that word (`tfai_ledger_row_says`): a movement is compared with the movement only, a closing balance with the closing balances only. The movement of an account on one side is accepted in both forms, with the word total only when the row names the account. "Total net change", "Total activity" and "Total closing" are read in the same way |
| REL-R1-CLR-004 BLOCKING and MAJOR: other labels that contradict themselves | Refused: two currencies, page 3 of 2 or page 0, two different spans of time (year, quarter, month, week, period), in one cell and in two. Read as what they are: carry and bring forward, c/d, b/d, cfwd, bfwd, and all clients, debtors or creditors |
| REL-R1-CLR-005 MAJOR: a page number in a label is not compared | The page numbers of the totals must run with the pages, from any first number, and "of" the same number of pages. A currency in the label of a total of the whole report must be that of the report; in a section total, in the total of an account and beside a balance it is not compared |
| REL-R1-CLR-006 MAJOR: labels that are cut off | "Total to", "Total year to", "Total all" and "Total forward" are refused. A total row that prints no figure is still passed over: there is nothing in it to compare |
| REL-R1-CLR-007: totals, labels and balance changes in a general ledger or aging CSV | Not changed: the limit of sections 10 and 11. The rows of such a CSV are stored as they are and its totals are ignored, so a file that was cut short or edited is not noticed by its totals; an opening and a closing balance that it shows are compared. The Owner decides whether this stays |
| REL-R1-CLR-008 MINOR: statements of section 15 | Corrected there |
| REL-R1-CLR-009 MINOR: right reports refused by the first correction | Recorded again: a ledger without entries, an account's balance carried over a page break (without the account's name since section 17), a page total that prints only a balance. An account without a closing balance is again told so |
| REL-R1-CLR-010 MAJOR: "Opening Balance Equity" | Its rows are read like those of any account, also below a heading in a CSV |
| REL-R1-CLR-011 MINOR: further right layouts | The caption "Difference between starting and ending balances" is read as a balance change. The others stay refused, see below and section 17 |
| REL-R1-CLR-012 MINOR: time | Each label is read once. The reviewer's two larger readings, on the builder's machine: 1,962 rows in 2.6 s, 1,922 rows of 480 accounts in 6.7 s (the reviewer measured 3.1 s and 9.7 s at `fd10c22`, 1.7 s and 3.6 s at `9f9dd93`) |

Limits that remain, besides those of section 15. The first and the last let something pass that cannot be compared; the others refuse a report that may be right:

- A total row without a figure is passed over, whatever its label says.
- "Balance brought forward" without the word total, as a row of its own at a page break, is refused (`UNDATED_AMOUNT`).
- A section total that prints only a balance, two section totals without a total of the report, and a net movement printed with a minus sign for an account in credit are refused.
- An opening balance of all accounts together is refused.
- When the side of an account is not known (a balance and no entries), the total of all closing balances is accepted with that account on either side; with many such accounts it is refused.

Builder evidence: `tests/test_rel_r1_lbl.py` (70 tests at `722d768`; more since section 17). The report that is changed figure by figure now has a fifth form, with totals that print only a balance, a page break inside an account and net movements with the word total. One earlier expectation changed: `tests/test_rel_r1_fck.py` had the label "Page 2 of 3 totals" on two pages, which is now refused; it has the right numbers and keeps the old form as a refused case. Synthetic data, invented layouts. NOT_EXECUTED: as in section 15.

## 17. Review TFAI-RR-REL-R1-013 (this pull request at `722d768`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-013, 2026-12-23, round 2 of at most three: another separate Claude session, on another model than round 1 and the builder, with its own checkout, by the Owner's decision of 2026-12-23. It is not a ChatGPT review. CHANGES_REQUIRED, twelve findings, REL-R1-SNT-001 to -012, one of them BLOCKING and new, one BLOCKING by the wording of the brief and older, ten MINOR. It ran about 5,600 reports on a local database, most of them also at `fd10c22` and `9f9dd93` |
| Reviewed target | `fix/rel-r1-lbl` at `722d768` (schema head 44, not merged) |
| Correction | In the same migration (banking 0030, head 44), which was never merged or deployed |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

| Finding | Correction |
|---|---|
| REL-R1-SNT-001 BLOCKING, new in `722d768`: a row that says both closing balance and net movement ("Total net movement and closing balance") had its debit and credit compared with nothing | They are the movement of the account: both sides, or the difference on one side. The closing balance beside them is compared as before |
| REL-R1-SNT-002 BLOCKING by the brief, older, contrived: "Closing balance CAD USD", "this year this month", "page 3 of 2" at the right balance | Two currencies, two spans of time, two pages, a page that cannot be, and previous beside next refuse an opening or closing balance row too, in one cell and in two |
| REL-R1-SNT-003 MINOR: "Total for the three month period ended March 31, 2026" was refused | One span (`tfai_printed_total_spans`). "Period 3 of the year 2026" and "month end" are names, not a second span |
| REL-R1-SNT-004 MINOR: "Total all transactions", "Total all the accounts", "Total due to" were refused | "All transactions" and "all the accounts" are the total of the report; other nouns: section 18, REL-R1-FIN-005. A label that ends in to, from or by stays refused: the name is missing |
| REL-R1-SNT-005 MINOR: a closing balance of all accounts that prints a debit and a credit, but no balance | "Totals and ending balance" says what they are, and they are compared as totals. "Total closing balance" with the sums of the entries stays refused: that is not the closing balance |
| REL-R1-SNT-006 MINOR: the same row in a report with one amount column, without the account's name | Accepted for the account above it, when the amount is its movement and the balance its closing balance |
| REL-R1-SNT-007 MINOR: a section total with the sum of its closing balances | Not changed, see the limits |
| REL-R1-SNT-008 MINOR: the total of a report of accounts in credit, in their natural sign | Accepted for the report of one account (a card) under "Grand total", "Report total" and "Total ending balance"; other labels: section 18, REL-R1-FIN-008. Not for several accounts, see the limits |
| REL-R1-SNT-009 MINOR: an account's balance carried over a page break in a row that does not name the account | Compared with the balance so far of the account above it |
| REL-R1-SNT-010 MINOR: the balance change of the whole report on one side | Not changed. The sentence in section 16 is corrected |
| REL-R1-SNT-011 MINOR: a currency in a section total, an account's total or a balance row | Not compared: an account may have it in its name. The sentence in section 16 is corrected |
| REL-R1-SNT-012 MINOR: other names of a movement and of a closing balance | "Current period change", "period change" and "net change" are read as a balance change, in a reading also compared, when the cell says nothing else (since section 18). "Activity", "Balance" and "Current balance" stay refused (`UNDATED_AMOUNT`) |

Limits that remain, besides those of sections 15 and 16. Each refuses a report that may be right, and is a case for the usage issue log when a real report prints it:

- A section total whose balance column is the sum of its closing balances.
- The balance of a report total of several accounts in credit, printed without a sign.
- The balance change of the whole report on one side.
- A debit and a credit beside an account's balance carried over a page break, in a row that does not name the account.
- Undated rows with another name for a movement or a balance, such as "Activity", "Current period activity", "Change in period", "Balance", "Current balance", "Account balance", "Balance at end of period" or "Balance as at" a date.

Builder evidence: `tests/test_rel_r1_lbl.py` (73 tests at `53e10ff`; more since section 18). The reviewer's generated reports were run again on the corrected functions: of 4,104 with a wrong figure all are refused (28 were recorded at `722d768`), and in the other 1,511 the changed answers are those of the findings above. No earlier test changed its expectation. Synthetic data, invented layouts. NOT_EXECUTED: as in section 15.

## 18. Review TFAI-RR-REL-R1-014 (this pull request at `53e10ff`)

| Field | Value |
|---|---|
| Review | TFAI-RR-REL-R1-014, 2026-12-23, round 3 of three and the last one by the Owner's decision of 2026-12-23: a new separate Claude session with its own checkout, on the model of round 2. It is not a ChatGPT review. CHANGES_REQUIRED, nine findings, REL-R1-FIN-001 to -009: two BLOCKING and introduced by the correction of section 17, two BLOCKING by the wording of the brief with contrived labels, five MINOR. It found no wrong figure recorded under an ordinary total label |
| Reviewed target | `fix/rel-r1-lbl` at `53e10ff` (schema head 44, not merged) |
| Correction | REL-R1-FIN-001 to -004 and the statements of -009, in the same migration (banking 0030, head 44), which was never merged or deployed. REL-R1-FIN-005 to -008 are left open and went to the Owner with their effect; the Owner accepted them, and REL-R1-CLR-007, as known limits (decision card, 2026-12-23 12:56 UTC) |
| Status | Implemented, Builder-tested. **The correction of this section has not been reviewed by another session.** Not independently verified, not deployed |

| Finding | Result |
|---|---|
| REL-R1-FIN-001 BLOCKING, rare: a running total without an account ("Total year to date", "Total carried forward") as the last line of the report was compared with the balance of the last account; its debit and credit were compared with the report | Corrected. It is the balance of the account above it only when that account goes on below it, with an entry or its closing balance. Else it is the report's |
| REL-R1-FIN-002 BLOCKING, rare: in a CSV with account headings, the heading "4900 Net change in fair value" was read as a balance change, and the entries of that account were stored under the account above it | Corrected. "Net change" and "period change" are a balance change only when the cell says nothing else (a word total, "for the period", "in the account" and the like may stand beside them) |
| REL-R1-FIN-003 MINOR, rare: a reading with such an account name was refused, and no other reading of the document could be accepted | Corrected, by the same rule. Besides, the name of the row's own account no longer says what the row's figures are: the builder found the same refusal for total rows of accounts such as "Activity fees" and for "Net movement reserve" |
| REL-R1-FIN-004 MINOR, contrived: in a CSV, an entry "Net change order 5" that lost its date was skipped | Corrected, by the same rule: refused (`UNDATED_AMOUNT`) |
| REL-R1-FIN-005 BLOCKING by the brief, contrived: "Total all closing balances", "Total all amounts" and the like, without an account, are accepted with the figures of the last account. "Total all records", "items", "entries" or "lines" are refused with the right figures of the report | **Open.** Effect: a check of the report's total is missed. The entries and balances that are stored are right |
| REL-R1-FIN-006 MINOR, contrived: an opening balance row whose description holds two currencies or two spans ("Opening balance converted from USD to CAD") is refused | **Open.** Effect: a right report is refused with its row |
| REL-R1-FIN-007 BLOCKING by the brief, contrived: some labels with two spans of time ("Total year period to date", "Total quarter 1 month 2") are accepted at the right figure | **Open.** Effect: none on a figure, a wrong one is refused |
| REL-R1-FIN-008 MINOR, rare: "Grand total ending balance" in a report with one amount column, and "Total closing balance all accounts" or "Grand total ending balance" of one account in credit, are refused | **Open.** Effect: a right report is refused with its row |
| REL-R1-FIN-009 MINOR: statements of sections 16 and 17 | Corrected in section 17. The sentence of section 13 that a running total is never checked against one account holds except for a balance carried over a page break (sections 16 to 18) |

An older limit found on the way: a heading in a CSV with account headings that holds "balance change", "net movement", "opening balance" or the like, or the word total, is not read as a heading (sections 7 and 8).

Builder evidence: `tests/test_rel_r1_lbl.py` (80 tests, seven of them new and failing at `53e10ff`). The reports of the reviewers of rounds 2 and 3 were run again on the corrected functions: of 4,104 with a wrong figure all are refused, the 1,511 others of round 2 answer as at `53e10ff`, and of the 1,979 others of round 3 those of REL-R1-FIN-001 to -004 changed, each to the answer that the finding asks for, and no other. No earlier test changed its expectation. Synthetic data, invented layouts. NOT_EXECUTED: as in section 15.

The automatic CI run of `53e10ff` ended without a result: both jobs were stopped by the limit of 45 minutes, at 95 % of the suite and without a failure until then. The runners of that hour were slower in every part of the suite, also in those that this change does not touch. The limit in `ci.yml` is now 75 minutes; triggers, runner and cost are unchanged.

## 19. Defect found in the first real use: UL-023 (lists and objects sent as text)

| Field | Value |
|---|---|
| Found | 2026-12-23, first real bank statements, production at `cf7cb65`: every `extraction_submit` of the Claude host was refused with `E-INPUT-VALUES`. One further call that could record nothing showed that the list `values` arrived as JSON text |
| Cause | `tools/list` published an empty input schema for every tool (UL-001). A host that is told no type may send a list or an object as text. The tests did not find it because their client sends real lists |
| Authorization | Owner, 2026-12-23 21:08 UTC, choice "correct it separately first": interface tier only, no change of the database structure, tests with synthetic data; the Owner merges, and production needs a separate authorization |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Correction** (`worker/src/tools.js` only; no migration, schema head stays 44):

1. `tools/list` publishes the type of every argument that the database takes only as a list, an object, a number or a true/false: 30 arguments of 23 tools. All other arguments stay without a type, and no argument is marked as required.
2. `tools/call` reads the JSON text of exactly these arguments back into the list, object, number or true/false. Text that is not JSON, or JSON of another type, goes to the database unchanged and is refused there as before. No other argument is touched: a note such as `["a"]` stays text.

The database stays the only judge of the content. The web pages do not use this path.

**How the arguments were found:** the functions of the tools were searched for the arguments that they test or read as JSON, and the types were compared with those that the existing test suite sends.

**Not changed:** UL-024 (the refusal names neither the value nor the rule) needs a database change and stays with update 2, as does the full schema of UL-001. `settings_value_confirm` takes a `value` whose type depends on the field; it has no published type, and a number or true/false sent as text is refused as before.

**Builder evidence:** `worker/test/tool_inputs.test.mjs` (4 tests) and four tests in `worker/test/worker.test.mjs` against the real database: each of the 23 tools gives the same answer to the real form and to the text form; at the earlier `tools.js` these tests fail; a reading passes the check of the list; a settings version sent as text is stored with the same content; a mapping and the reconciliation rules sent as text are taken. NOT_EXECUTED: a call of a real AI host with the corrected Worker; it is the first check after the deployment.

## 20. Corrections of the walkthrough as the user, and the look of the web views (schema head 45)

| Field | Value |
|---|---|
| Found | 2026-12-23, first set-up of a real company at `cf7cb65` (findings of the operator, no real data here) and a walkthrough of every web view by the builder on a synthetic company |
| Authorization | Owner, 2026-12-23: 22:10 UTC "use it, look for errors from my point of view, then correct and QA"; 22:18, 22:27, 22:51 and 23:27 UTC for the look (OD-082). Builder's reading, told to the Owner: development and tests on a branch with synthetic data. It is not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Issues.** "Corrected" means in this change.

| ID | Observed | Result |
|---|---|---|
| UL-013 to UL-015, UL-017 | Settings fields refused one at a time, without an example, and the entries lost | Corrected: an example beside the field, the whole CRA account number may be pasted, the entries stay on the page after a refusal |
| UL-018 | The checks in the browser did not run in the deployed build | Corrected: every page script carries the build helper it calls |
| UL-019 | No look | Corrected: one style sheet for all pages (OD-078, OD-081, OD-082) |
| UL-027 | `checklist_ontario` for a finished year mixed the start of the current year with the end of the finished one | Corrected: start and end come from the same fiscal period |
| UL-028 | The checklist asked for tax facts already confirmed in the settings | Corrected: it takes them from the accepted settings |
| UL-029 | `statement_coverage` showed no gap where `coverage_report` showed twelve missing months | Corrected: `missing_periods` beside the gaps between statements |
| UL-030 | `coverage_report` counted no document while documents without a date were registered | Corrected: `documents_undated` |
| UL-031 | Home said that nothing waits while settings, statements and readings were open | Corrected: Home shows what to do next, the months received and missing, accounts and documents (`worklist`, `overview`) |
| UL-032 | Reconciliations and the CPA package were called "not yet available, WP-05, WP-06" after their delivery | Corrected: the number of reconciled months; the CPA package comes with R2 |
| UL-033 | Nothing compared the opening balance of the settings with the first statement | Corrected: statement check `OPENING_BASELINE`, when the first statement starts on the date in F-065. Its exception is resolved by the user as every balance check |
| UL-034 | The worklist read as "no backup" although the night backup was complete | Corrected: `overview.night_backup` |
| UL-035 | 14 of 17 refused submits of one set-up named one field each | Corrected: every field is checked at once, at the field, before anything is sent. The server still decides |
| UL-036 | Settings with an unanswered needed field left no reminder | Corrected: named on Home, on the Worklist and at the top of Settings, each with a link |
| UL-037 | `worklist` returns the list of all tool names | Open: an AI host may use it; no harm to the user |
| UL-038 | `knowledge_get` answered only E-NOT-FOUND before the first generation | Corrected: the refusal names the reason and the step |
| UL-039 | Sign-in, consent and refusal pages without a look and without a language choice | Look corrected. The language choice comes with WP-08 (OD-072) |
| UL-040 | The records location (F-024 to F-027) can be confirmed against the facts of the deployment | Open: the Owner decided to leave these settings until the CPA has answered |
| UL-041 | A trial company stood beside the real one with the same links | Corrected: Home opens one company, the others are one line each |
| UL-042 | Settings showed codes instead of field names, and Save only at the end of the page | Corrected |
| UL-043 | The Inbox showed Drive ids, tool names and raw times | Corrected: links, words and Toronto time. The folder names of the Owner's layout come with OD-079 |
| UL-044 | The Status page showed raw times and codes | Corrected |
| UL-045 | `settings_submit` with a new account refused the submit until the caller made an `account_id`, and no description said so | Corrected with section 23: the tool description says it |
| UL-046 | A telephone number of a merchant is stored as `****` and four digits, and the user is asked whether the value matches the document | Corrected with section 24: a note beside such a value on the Confirmation page. The masking rule itself is unchanged |

UL-016, UL-020, UL-022 and UL-024 to UL-026 (folders by year and kind, one-step company set-up, refusal text of a reading, GST/HST fiscal year) are not in this change.

**Database** (`banking/sql/wui_overview.sql`, migration `banking.0031_wui_overview`, head 45, with its reverse): functions, one evidence key and one parser version; no table and no stored record changes. The statement checks are code of the registered CSV parser, so it becomes `CSV@4`; the rules for reading a file are those of `CSV@3`.

**Look.** Colours come from the visual style guide of The Church of Jesus Christ of Latter-day Saints, section 2.5 (https://www.churchofjesuschrist.org/bc/content/ldsorg/style/GVSG_Complete.pdf, read 2026-12-23), as the Owner asked. Every text colour has a contrast of at least 4.5 to 1 on every ground, checked by a test. Pictures and typefaces are served by the Worker itself; no page loads anything from another host, except Google Drive's preview of a document on its Confirmation page as before. Sources and licences: `worker/licences/`. Pictures owned by the Church are not used, because its permission page asks for a request for use in a product or project.

**Scope guard.** The reviewed Worker surface was read line by line and updated for five new source files. No route, host, outbound call or forbidden effect was added.

**Tests.** New: `tests/test_wui_overview.py`, `worker/test/settings_check.test.mjs`, `worker/test/home_view.test.mjs`, `worker/test/look.test.mjs`. Changed expectations: the opening balance of the settings must now agree with the first statement (`test_wp04_coverage.py`, `test_wp04_at057.py`); words of pages. NOT_EXECUTED: production build in Cloudflare, a real AI host, the Owner's QA run and a rollback rehearsal with this head.

## 21. Folders of the Inbox (OD-079, schema head 46)

| Field | Value |
|---|---|
| Issue | UL-016: only files directly in the Inbox were registered; the Owner's files lie in `<year>/<kind>` folders |
| Authorization | As section 20. Not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Behaviour.** The agent (`agent/k4/intake.js`) lists the Inbox and every folder below it, at most 6 levels and 200 folders per request, and sends the folder path of each file with the listing. A folder beyond a limit is a failed item with the code `E-INTAKE-FOLDER-DEPTH` or `E-INTAKE-FOLDER-COUNT`; nothing is passed over without a word. A shortcut to a folder is not followed. A registered root of a company is not entered from another folder. The registration checks of a file are unchanged: its parent chain must lead to the company's Inbox root, which was always allowed at any depth.

**Hint.** The database reads a year (a folder named with four digits) and one of the nine kinds from the folder names. Capital letters, a number in front, plural forms and the order of the words do not matter: `27-Invoices-Income` is an invoice to a customer. Any other name gives no kind; its files are registered all the same. The hint decides nothing: the document itself decides its period and its type. `intake_status` returns `request.folders` and the folder of each item, `source_get` and `source_list` return `inbox_folder`, and the Inbox page shows the folders with their counts.

**Difference from design TFAI-DSN-U2-001 rev 0.9, section 3.** The design left files of an unknown folder unregistered until the Owner assigned the folder to a kind, and offered processing of one folder. Both are left out: an unknown folder is read and shown without a kind, so no file waits for an assignment, and registration of a file already registered costs nothing, so one button is enough.

**Database** (`banking/sql/inbox_folders.sql`, migration `banking.0032_inbox_folders`, with its reverse): one column `folder` on `tfai_intake_item`, one index, four functions and three changed functions. The reverse drops the folder names; sources and copies do not depend on them. Folder names of an ordinary company before real-data admission are not kept, like file names.

**Order of deployment.** Database and Worker first, then the agent script, which the Owner pastes once (`docs/runbook/TFAI_K4_Intake_Setup.md`, section 3).

**Tests.** `worker/test/k4_intake.test.mjs` (folders at every level, a folder too deep, a slash in a name, a second request), `tests/test_wui_folders.py` (names, reverse and forward). NOT_EXECUTED: a run on real Google Drive, the Owner's QA run and a rollback rehearsal with this head.

## 22. Set-up of a company in one step (OD-080, schema head 47)

| Field | Value |
|---|---|
| Issue | UL-020: before the first document could be read, the Owner had to connect the agent and hand over the links of two folders |
| Authorization | As section 20. Not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Behaviour.** One press on the Inbox page, or the tool `company_setup_request` in the AI chat, connects the installation's only active agent and opens an intake request with the scope `SETUP`. The agent reports the folders directly in `TaxFinanceAI` of My Drive with their Inbox and Processed folders. The database compares the names and orders one of three steps: make named folders, register the two folders, or end. The agent decides nothing. The registration itself is the existing one, with all its checks (R0 rules, overlap, compliance record). The user's steps and the questions are in `docs/runbook/TFAI_K4_Intake_Setup.md`, section 1a.

**Safeguards.** Nothing is made or registered while anything is unclear: no or several folders `TaxFinanceAI`, no folder of the company's name while others may be its own, several Inbox folders, a folder of another company. A registered folder is never replaced by a set-up. The agent makes folders only on the order of the database, and changes, moves or removes none.

**Differences from design TFAI-DSN-U2-001 rev 0.9, section 2.** Only the layout `TaxFinanceAI/<company>/20-Inbox` and `/30-Processed` is searched. A common Inbox with one folder per company is still named with `drive_root_request`.

**Database** (`banking/sql/company_setup.sql`, migration `banking.0033_company_setup`, with its reverse): one column `setup` on `tfai_intake_request`, one more scope, six functions, four changed functions, one tool. The reverse cancels an open set-up and keeps registered folders. The locks are in `docs/design/TFAI_Lock_Order.json`.

**Tests.** `worker/test/k4_intake.test.mjs` (found, made, registered, each question, another company's folder), `worker/test/intake.test.mjs` (button, choices, wake-up), `tests/test_wui_setup.py` (who may ask, one open set-up, reverse and forward). NOT_EXECUTED: a run on real Google Drive, the Owner's QA run and a rollback rehearsal with this head.

## 23. Payroll folders are left alone (OD-079, schema head 48)

| Field | Value |
|---|---|
| Issue | Section 21 registers every folder below the Inbox, also the Owner's timesheet and payroll folder. Its files can carry social insurance numbers, and no function of this release needs them. Two folder names of the Owner's layout were not recognised |
| Authorization | As section 20. Not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Behaviour.** The agent does not open a folder whose name says payroll, pay stubs, pay slips or timesheets, in any spelling with a space, hyphen, underscore or number in front. It reports the folder itself, and the Inbox page shows it as left alone, not as a failure. A second guard in the database, `tfai_intake_not_private`, refuses the registration of a file listed in such a folder with `E-INTAKE-FOLDER-PAYROLL`. A file with payroll content in another folder is not recognised by its name; keeping it out is the user's step.

**Later releases.** The names are in one function, `tfai_folder_private`, and one expression of the agent, `TFAI_IN.PRIVATE`. A payroll function opens the folder by changing these two; its files then need their own rule for social insurance numbers.

**Folder names.** `CPA-Worksheets` is a CPA report, `CRA-Notices` a CRA report, and `Company-Information` and `Corporate-Documents` are corporation documents. A new tenth kind, *Tax slips received*, is a folder named `Tax-Form` or `Tax-Slips` (the Owner, 2026-12-24 02:58 UTC: slips such as T5 that the company receives); a set-up that makes folders makes it too. Its files are registered like any other; no function reads the values of a slip yet. The hint still decides nothing.

**Database** (`banking/sql/inbox_private.sql`, migration `banking.0034_inbox_private`, with its reverse): two functions, six changed functions, one tool description. No table and no stored record changes.

**Tests.** `worker/test/k4_intake.test.mjs`, `tests/test_wui_folders.py`, `tests/test_wp02_intake.py`. NOT_EXECUTED: a run on real Google Drive, the Owner's QA run and a rollback rehearsal with this head.

## 24. A button for the style (OD-083)

| Field | Value |
|---|---|
| Authorization | Owner, 2026-12-24 02:18 UTC: one button that offers three styles, 1 the last one with religious pictures, 2 the first one, 3 in the manner of a picture he gave; the builder decides on the third and no review of the styles is needed. Not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Behaviour.** "Style" in the menu opens three names: *Temples, deep blue* (as section 20, the default), *Classical, walnut and gold* (the first look, OD-078, with lighter text and darker buttons because the first version was hard to read) and *Autumn town* (new, own drawings). A press changes every page and returns to the page it was made on. The choice is kept in a cookie of this browser for a year; it is not in the database and not in a backup. The Google sign-in consent page of an AI host keeps look 1.

**Readability.** All three looks pass the same test: text at least 4.5 to 1 on every ground, field edges at least 3 to 1 (`worker/test/look.test.mjs`).

**Scope guard.** One route, `POST /app/look`, with the same origin and form checks as every other form and no database call of its own. The return address must be a path below `/app/`.

## 25. A bank or card statement read twice alike is used (OD-109; UL-068, UL-069; schema head 49)

| Field | Value |
|---|---|
| Issue UL-069 | Every value of a statement read by an AI host waited for the user's confirmation, page by page. The bank's own arithmetic already shows whether a statement was read right, and the user asked for problems only, not for every document |
| Issue UL-068 | A bank may print the last day of one statement as the first day of the next. The checks read that as an overlapping period, and did not compare the two balances |
| Authorization | Owner, 2026-12-24 06:01 UTC, on the question how a statement reading is confirmed: "accept automatically when it checks out". For bank and card statements: used directly when balances, period and continuity hold and two readings agree; only a problem goes to the Owner. This amends OD-043 and product rule 3 for these two kinds (OD-109). Not an authorization to merge or to deploy |
| Status | Implemented, Builder-tested. Not independently verified, not deployed |

**Behaviour.** After `extraction_submit` the host calls the new tool `extraction_verify`. With the record alone it answers which keys to read, without their values. With the values of a second reading of the same verified copy, the database compares the two readings value by value: amounts and dates by value, text by its letters and digits. It keeps the keys that differ, never a value of the second reading. The reading is accepted when all of these hold:

| Condition | Reason kept when it does not hold |
|---|---|
| Both readings agree, also in kind, currency and last four digits | `READINGS_DIFFER` |
| The reading is proven to come from the verified copy | `COPY_NOT_PROVEN` |
| Opening balance plus lines gives the closing balance; every line is dated inside the period and has an amount | `CHECK_FAILED`, `LINE_INCOMPLETE`, `AMOUNT_FORMAT` |
| No check of the document is open; the user rejected no value | `SOURCE_EXCEPTION_OPEN`, `VALUE_REJECTED` |
| One active account has the last four digits, the kind and the currency | `ACCOUNT_UNKNOWN`, `ACCOUNT_AMBIGUOUS`, `ACCOUNT_KIND_DIFFERS`, `ACCOUNT_CURRENCY_DIFFERS` |
| No other statement covers a part of the period | `PERIOD_OVERLAPS` |
| The opening balance is the closing balance of the adjacent statement before it, or, for the first one, the opening balance of the settings (F-065, F-066); or a statement that follows directly opens with its closing balance | `PREVIOUS_STATEMENT_MISSING`, `OPENING_BALANCE_DIFFERS`, `CLOSING_BALANCE_DIFFERS` |

A statement that waits only for the one before it is checked again when it is imported, so statements imported in date order need nothing from the user. Each record has one second reading: readings that differ are settled by a corrected new reading or by the user, never by a third try.

**What stays.** `CONFIRMED` is only ever the user's own act on the Confirmation page; an accepted value stays `VALIDATED` and `tfai_value_usable` answers for both. The page shows why a statement is used or why it waits, and an accepted value can still be rejected there. An accepted reading is no longer used when a value is rejected, a newer reading replaces it, or a balance or continuity check of its statement opens later. It can be imported only into the account it was checked against. Readings by OCR, investment statements, invoices, receipts and ledger reports still need the user's confirmation. Matching and every other decision are unchanged.

**Limit.** The database cannot prove that the second reading was made independently of the first. The controls that do not depend on the reader are the arithmetic of the statement and the continuity of the balances. A wrong description, or two errors that cancel each other inside one statement and appear in both readings, would not be found by them.

**Shared day.** `tfai_statement_abuts` names the case: the later statement begins on the last day of the earlier one and opens with its closing balance. Such a pair is adjacent in the continuity check, the statement chain, the coverage checks and the coverage tool. At a month end that both cover, the reconciliation takes the later statement, which has the lines of that day. A shared day whose balances differ is still an overlap, and now also a continuity gap.

**Database** (`banking/sql/statement_accept.sql`, migration `banking.0035_statement_accept`, with its reverse): one table `tfai_second_reading` (company-isolated, in the backup, append-only but for the check result), ten functions, eleven changed functions, one tool, one changed tool description, parser version CSV@5 because the continuity check is part of its registered code. The reverse drops the second readings: statements already imported stay, and their values wait for the user again.

**Tests.** `tests/test_statement_accept.py`, `worker/test/home_view.test.mjs`, and the changed expectations of the earlier tests (schema head, CSV@5). NOT_EXECUTED: an independent review, the Owner's QA run and a rollback rehearsal with this head.
