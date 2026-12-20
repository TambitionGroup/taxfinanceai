# WP-05 build note: bank and card reconciliation, supplier documents

| Field | Value |
|---|---|
| Packet | WP-05 (release R1b part 1): BNK-002, BNK-004, BNK-005, BNK-006, BNK-008, BNK-009, BNK-010, BNK-011, BNK-013, BNK-014, AP-001, AP-002, AP-003, AP-006, PAY-010 (15 requirements). FSD 1.0 Part B FU-17 and FU-19; Annex B §20 and §22 |
| Authority | TFAI-DEC-R1B-001 (Owner, 2026-12-20 01:14 UTC; R1b split, WP-04, WP-05 and WP-06 authorized on D-13 terms: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1b/WP-05_Plan.md` (project files): increments A (rules and statement chain), B (line classification), C (reconciliation run), D (foreign currency), E (report and close checklist), F (supplier documents), G (Worker, AT-058 in builder form, regression) |
| Branch | `r1b/wp-05-reconciliation` from the WP-04 head `a2b9ebf`; draft PR #62, stacked on draft PR #61 |
| Acceptance | AT-058 and AT-060 in builder form. The full scenarios are executed for acceptance in the Owner QA run at the end of R1b part 1 (WP-06 head); BNK-014's correction request comes with WP-06 (LED-008) |
| Status | Increments A to G implemented and builder-tested. Not independently verified |

## 1. What was built

Each increment is one migration of the `banking` app with its SQL file and its reverse; every function is owned by the runtime role `tfai_svc`, every new table has forced RLS, is written only by K3 definer functions, is classed BUSINESS_HISTORY for backup and is cleared only by the Owner's reset. Nothing deletes a row. Each increment updated the enumeration tests (isolation, membership catalogue, tool inventory), the reset executor's table shapes, the scope guard and the release schema head (`worker/wrangler.toml`).

### 1A. Increment A: reconciliation rules and the statement chain (commit 49892b2, schema head 23)

Migration banking 0009, `banking/sql/wp05_chain.sql` (FU-17; BNK-002, BNK-004):

- `tfai_recon_rules`: the company's versioned reconciliation rules, set by the user with a reason and never changed: tolerance per currency (default 0), the materiality threshold in the functional currency, the confirmed FX rate rules (currency, rate, rate date, source) and the ledger account code of each bank and card account. Each run names the version it used. Builder choice (plan point 1): the field rule table has no rows for these, so they are a rules record, not settings fields. Tools `reconciliation_rules_set` (RECORD) and `reconciliation_rules_get` (READ).
- Statement chain: a statement whose account already has a statement for the same period from other bytes raises `STATEMENT_CHANGED`; one whose period overlaps another statement of the account raises `STATEMENT_OVERLAP`. Both are MEDIUM, are raised by an AFTER INSERT trigger on the statement table (the R0 import function is never patched: its parser code hash is checked, `E-PARSER-CODE`), keep both versions, and clear only by the user's disposition (`exception_resolve` with a reason). MEDIUM, not HIGH: several R0 statements of one account and month are valid inputs, and a HIGH exception would refuse every proposal built on them (`OPEN_HIGH_EXCEPTION`); while one is open, the reconciliation cannot be COMPLETE (increment E).
- Statement from a reading: a confirmed or parser-validated reading of a PDF bank or card statement becomes a statement with its lines (`statement_import` with `record_id`), so PDF statements reconcile like CSV statements. The account is named by id, or by the last four digits (and optionally the institution); two active accounts with the same digits are `E-ACCOUNT-AMBIGUOUS` and nothing is imported.
- Incomplete statement: an import without a closing balance is held: no statement is recorded, the source gets `INCOMPLETE_STATEMENT` (HIGH), and nothing of it can be reconciled.
- Tests: `tests/test_wp05_chain.py`.

### 1B. Increment B: line classification (commit e988687, schema head 24)

Migration banking 0010, `banking/sql/wp05_classify.sql` (FU-17; BNK-005, BNK-011):

- Classes: OPERATING_EXPENSE, REVENUE_RECEIPT, CARD_SETTLEMENT, TRANSFER, LOAN_PRINCIPAL, CAPITAL_EXPENDITURE, INVESTMENT_PURCHASE, TAX_INSTALMENT, and UNRESOLVED for a line no rule, pairing or confirmation classes.
- `tfai_class_rules`: versioned description rules (text contained, direction IN, OUT or ANY, account kind, class), set with a reason; a rule is named by its version and position (`v2 R3`).
- `tfai_line_class`: append-only versions per statement line with class, basis (RULE, PAIRING, CONFIRMATION, NONE), the rule or transfer pairing that set it, reason, user and time. Order: the user's confirmation wins; then a transfer or card settlement pairing (R0 `transfer_pair`); then exactly one matching class among the rules; otherwise UNRESOLVED (no match, or rules that disagree). A new version is written only when the result changes, so applying the rules again is idempotent. A reclassification by the user needs a reason (BNK-011).
- Builder choice: the R0 economic event kinds cannot hold the nine classes; the line class is the classification record and keeps the R0 transfer or card settlement event it was paired by.
- The worklist gains `classification` (unclassified and UNRESOLVED lines). Tools `classification_rule_set`, `classification_rules_get`, `line_classify`, `line_class_history`.
- Tests: `tests/test_wp05_classify.py`.

### 1C. Increment C: the reconciliation run (commit 66b61bf, schema head 25)

Migration banking 0011, `banking/sql/wp05_match.sql` (FU-17; BNK-006, BNK-008, BNK-009):

- Inputs: one bank or card account and one month: the statement lines posted in the month (not marked duplicate; of two statements with the same period only the one imported last), and the rows of the account's ledger account code in the newest `JOURNAL_LINES` snapshot of the current ledger designation that covers the month (plan point 2). Signed amounts: a line is + when it increases the account; a ledger row is debit − credit for a bank account and credit − debit for a card. A ledger row is known across snapshots by its fingerprint.
- Passes: 1 Exact (same amount, dates within 3 days); 2 Reference (same amount and a shared invoice, cheque or TFAI token); 3 One-to-many (sums equal, shared reference or ledger entry, dates within 3 days); 4 Transfers and card settlements (5 days); 5 Tolerance (a difference within the currency's tolerance and the materiality threshold; the difference is stored with a proposed reason class, BANK_FEE in the functional currency, FX_ROUNDING otherwise). Then MATCH_DIFFERENCE (a shared reference with a larger difference; plan point 3: the difference stays unexplained), TIMING_DIFFERENCE (the other side within the next 45 days), BANK_ONLY and LEDGER_ONLY.
- One match per row (BNK-008): a row or line is in one item of a run (unique member index), and a row confirmed in the current run of another account or month is not offered again.
- Decisions (append-only `tfai_recon_decision`, through the extended R0 `match_resolve`): CONFIRM (passes 1, 2 and 4 also in a batch; 3, 5 and manual items one by one), REJECT with a reason (the pair is never proposed again), DISPOSITION of an open unmatched item with a reason (BNK-009).
- Reruns: the same inputs return the current run unchanged; changed inputs (statement, class, snapshot, rules, a rejection) give a new run that carries the confirmed and dispositioned items whose members are unchanged. An item of a replaced run takes no decision (`E-RECON-STALE`).
- Tests: `tests/test_wp05_match.py`.

### 1D. Increment D: foreign currency (commit a0dc297, in the increment C migration, schema head 25)

`banking/sql/wp05_match.sql` (FU-17; BNK-013): each line's value in the functional currency has a basis: `STATEMENT_SETTLEMENT` (the card statement's CAD amount with the foreign amount in its text, such as `USD 100.00`, or recorded), `SETTLEMENT_EVIDENCE` (`line_fx_record` with a reason and evidence, or a transfer event's CAD line), `RATE_RULE` (the latest confirmed rule dated on or before the line; `FX_RATE_APPLIED` INFO with rate, date and source; the exchange difference is a tolerance item of class FX_ROUNDING, never netted into a match), or `NONE` (bank-only in its own currency, `FX_UNSUPPORTED` MEDIUM, never COMPLETE). `tfai_line_fx`: append-only versions; tool `line_fx_record`. Tests: `tests/test_wp05_fx.py`.

### 1E. Increment E: the reconciliation report and the close checklist (commit 7e87b16, schema head 26)

Migration banking 0012, `banking/sql/wp05_report.sql` (FU-17; BNK-010, BNK-014; CLS-001):

- `reconciliation_report(account_id, month)` (READ): the statement closing, the ledger balance at the same date with its snapshot (as-of and age), counts and amounts per class, timing differences, bank-only, ledger-only and match-difference items, the FX section (each line's basis, the exchange differences, the lines without a value, the closing translated at the month-end rule) and the unexplained difference.
- Unexplained = (statement closing − ledger balance) − the explained part of each item, where the explained part is the item's bank amount less its ledger amount dated by the month end; a tolerance difference counts only once confirmed or dispositioned, a MATCH_DIFFERENCE and a ledger-only item only once dispositioned; a timing difference is explained and never shown as unexplained. A foreign-currency account is compared item by item.
- State: STALE when the run's inputs changed since (never exportable as final); COMPLETE when the unexplained difference is 0.00, both balances are known and every line has a value in the functional currency; otherwise INCOMPLETE with its reasons.
- The WP-04 close checklist fills each account's RECONCILIATION item from these states month by month (SATISFIED when every month is COMPLETE). The WP-04 function is kept as `tfai_close_checklist_wp04` and the item replaced in its answer, so the reverse restores WP-04 exactly.
- A read-only tool and its K3 function are STABLE (the tool inventory test refuses a read-only tool that could write).
- Tests: `tests/test_wp05_report.py` (BNK-014: 5,000.00 against 5,020.00 shows 100.00 unexplained, STALE after the corrected ledger export until the rerun, then COMPLETE at 0.00).

### 1F. Increment F: supplier documents (schema head 27)

Migration banking 0013, `banking/sql/wp05_supplier.sql` (FU-19; AP-001, AP-002, AP-003, AP-006, PAY-010):

- `tfai_supplier_document` (AP-001): one per ACTIVE extraction record of kind BILL or RECEIPT, registered once every present value is usable (confirmed by the user or validated by a bound parser): supplier, number, issue and due dates, subtotal, tax, tax code, total, lines, payment status, payer marking, currency, card digits; each with its value id and locator. Immutable; registering the same record again returns it `UNCHANGED`.
- Totals: subtotal + tax = total and the lines = subtotal (or total − tax), else the document is MISMATCH, `DOCUMENT_TOTAL_MISMATCH` (HIGH) is open on its source and no proposal is made.
- Duplicates (AP-002): against earlier documents of other ACTIVE sources (same supplier and number; same supplier, currency and total within 3 days; same file SHA-256), against open proposals citing a source with the same SHA-256, and against an open proposal on the document's own payment line: `SUSPECTED_DUPLICATE` (HIGH) on the document's source, one per finding, never raised again once the user resolved it. A different supplier with the same amount and date is not a duplicate. HIGH on the source, so the R0 Owner Gate (`OPEN_HIGH_EXCEPTION`) refuses any proposal on it too.
- Classes and payer (AP-003): append-only `tfai_supplier_doc_class`. Automatic: UNRESOLVED for remuneration; PAID_CORPORATE_EXPENSE (payer COMPANY) when a statement line of a company account pays it (same currency and amount, a supplier word in the description, dated from 3 days before the issue date to 5 days after, a bill to 30 days after its due date; card digits first); OWNER_PAID_REIMBURSEMENT when no company line pays it and the document is marked paid by the owner or shows card digits of no company account; UNPAID_SUPPLIER_BILL for a bill read unpaid; otherwise UNRESOLVED. The user sets any of the nine classes with a reason (`supplier_document_classify`); the user's class stays until the user changes it.
- Proposal (AP-006): `supplier_document_propose` builds an R0 proposal through `proposal_create` (never posted): the expense, asset or prepaid account for the amount before tax, the tax account with the tax code, and the credit account (by default the paying account's ledger account from the reconciliation rules) for the total; each line cites its value; the source is linked. Kind by class: EXPENSE, BILL, REIMBURSEMENT, ASSET or NO_POSTING; ADJUSTMENT is refused (WP-06 adjusting entries). Each account must be in the newest trial balance (plan point 6), else `E-ACCOUNT-UNMAPPED`. Refused while the document is MISMATCH (`E-DOCUMENT-TOTALS`), has an open HIGH exception on its source (`E-EXC-OPEN`, listing the codes), is UNRESOLVED or remuneration without the user's class (`E-CLASS-UNRESOLVED`), or already has an open proposal (`E-CONFLICT`).
- Remuneration (PAY-010): payroll, salary, wage, contractor, remuneration, bonus, honorarium or stipend in a document, or in an outgoing statement line classed by a rule or by default: one `UNRESOLVED_REMUNERATION` (HIGH) on the source or the line, blocking until the user classes it with a reason and resolves it. R1 has no payroll register (R5).
- Tools `supplier_document_register`, `supplier_document_classify`, `supplier_document_propose` (RECORD) and `supplier_document_get` (READ).
- Tests: `tests/test_wp05_supplier.py` (AT-060 in builder form: company-paid against owner-paid by the payment evidence, every class, a total mismatch; a duplicate across a bill and a card line already proposed, by number, by amount and date, by the same file, a different supplier not flagged, a resolved finding not raised again; the proposal with mapped accounts, unmapped and missing accounts refused, the Owner Gate steps with nothing posted; remuneration unresolved and blocking; the migration reverses and reapplies).

### 1G. Increment G: Worker, AT-058 in builder form, regression

- Worker (K2): the Worker passes every catalogue tool through `tfai_api_call` unchanged (W-06), so the thirteen WP-05 tools needed no Worker code. `worker/test/worker.test.mjs` "WP-05 tools through the Worker" (run by `tests/test_worker.py`, now 31 node tests): each WP-05 tool is listed with the catalogue's description and read-only flag; rules set and read back unchanged, a missing reason refused, a supplier document list and an unknown document (`E-NOT-FOUND`), an unknown parameter (`E-PARAM-UNKNOWN`), and another user's call refused.
- `tests/test_wp05_at058.py`, AT-058 in builder form on one company and one month: two chequing accounts ending in 0042 at two institutions (the digits alone are `E-ACCOUNT-AMBIGUOUS` and import nothing, `42` is not four digits, the digits with the institution name the right account); every result class (exact, reference, split, transfer, tolerance with a bank fee, bank-only, ledger-only, timing) with the report's figures (statement 12,073.40 against ledger 12,430.90, unexplained 922.50); a reclassification refused without a reason and, with one, making the report STALE; the same inputs give the same run; the user's confirmation of the fee and dispositions of the two ledger-only rows bring the unexplained difference to 0.00 and the report to COMPLETE; a USD card purchase uses the CAD settlement on the statement; a USD line without settlement evidence is FX_UNSUPPORTED and INCOMPLETE until the bank's CAD debit is recorded, then COMPLETE.
- Full regression on the tree committed as increment G (local PostgreSQL 17, `ops/run_tests.sh`): 1167 passed, 3 skipped, 0 failed. Skipped: two `tests/test_c03_runtime_config.py` cases (no docker daemon in the builder container) and `tests/test_wp01_masking.py:440` (NOT_EXECUTED: no readable server log). RTM regenerated (`tools/id_consistency.py --write`, PASS); scope guard PASS. The history scan and the commit it covers are in the PR body.

## 2. Open points for the Owner's review

1. Bank-only items of earlier months are not carried forward into a later month's report; each month is reconciled on its own lines and rows.
2. No manual `match_create` extension: a match the passes do not propose is handled by a disposition with a reason; a manual bank-line-to-ledger-row match is left for the PWA packet.
3. A foreign-currency account is compared item by item (its balance is in its own currency); its unexplained difference is the sum of the items' unexplained parts.
4. The statement-text settlement pattern reads `USD` amounts; other currencies (for example JPY without decimals) need `line_fx_record`.
5. The supplier proposal uses one expense line for the amount before tax; the document's own lines are kept on the record, not split across accounts.
6. Remuneration is found by words only; a payment to an individual without those words is not detected. R5 replaces this with the payroll register.
7. The Owner Gate display of the WP-05 exceptions comes with the PWA (WP-08); in R1b part 1 the user sees them through the AI host and the worklist.
8. Until WP-06 delivers the chart of accounts (LED-009), the newest trial balance is the account map for supplier proposals.
9. BNK-014's correction request and its verification in the ledger are WP-06 (FU-18, LED-008).
