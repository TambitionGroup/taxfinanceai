# WP-03 build note: extraction, dependencies and exceptions

| Field | Value |
|---|---|
| Packet | WP-03 (release R1a): INT-001…INT-007, INT-014, INT-015, INT-017, DOC-005, DOC-006, DOC-013, BNK-003, CORE-006, CORE-007, CORE-009, SKL-009, EXC-001…EXC-005, EXC-008, NFR-007, NFR-021 (26 requirements). FSD 1.0 Part B FU-3, FU-15, FU-21, FU-25 (2)(4)(5), FU-32, FU-11 item 0; Annex B §4, §18, §24 |
| Authority | TFAI-DEC-R1A-002 (Owner, 2026-12-18 13:14 UTC; same terms as D-13: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1a/WP-03_Plan.md` (project files): increments A (K3 extraction core), B (K3 parser over signed bytes, statement checks, WP01-REV-001), C (K3 dependencies), D (K3 exceptions and trace), E (K4 formats, ZIP, EML, DOCM), F (K2 Worker and web views), G (fixtures, regression, QA) |
| Branch | `r1a/wp-03-extraction`, stacked on `r1a/wp-02-intake` (`5836881`, PR #59 not merged); the draft PR is retargeted to `main` when #59 merges |
| Closes | WP01-REV-001 (Owner-recorded deviation, NFR-020: verbatim CSV text in `tfai_source_text`), in increment B (closed by the builder at increment B, see §1B; independent review pending) |
| Acceptance | AT-056, AT-061, AT-066, AT-074 (R1a milestone); cross-format statement test; DOCM and ZIP guard tests |
| Status | Increments A and B implemented and builder-tested. Increments C to G not started. Not independently verified |

## 1. What was built

Each increment adds its section here with its commit.

### 1A. Increment A: K3 extraction core

Migration sources 0009 (schema head 11, reversible while no extraction record exists), `sources/sql/wp03_extraction.sql`:

- Tables `tfai_extraction_record` and `tfai_extracted_value` (forced RLS; written and read only by the K3 definer functions; the runtime role has no grant). Both are BUSINESS_HISTORY for backup and are cleared only by the Owner's reset.
- The host path (FU-3 item 4, Annex B §4) as the tool `extraction_submit`: an AI host reports what it read from a verified source's Processed copy. K3 decides:
  - the binding from the latest custody binding and its verification receipt (SHA-256 decides alone; otherwise revision, and MD5 when given, must match; a contradiction is `UNBOUND/CONFLICT`, missing data `UNBOUND/UNKNOWN`; another file than the Processed copy is refused, `E-EXTRACT-COPY`);
  - the method (`AI:<host>` or `OCR`) and method version (the host's model label, recorded, not trusted); a request that names a method, method version, binding, state, validation, values hash or processor, or a value that names a state, is refused (`E-METHOD-NOT-CALLER`); DOC-006: no record without method and version (`E-INPUT-METHOD`);
  - the kind with its content evidence (INT-004; the file name is kept as a hint only); `UNCLASSIFIED` raises the exception `EXTRACTION_UNCLASSIFIED`;
  - masking (NFR-020): every value, locator text and reason is masked by `tfai_mask_digits`, except the declared identifier fields F-013, F-037, F-042, F-074 (invoice, bill or receipt only) and F-076, which are kept in full in their format or refused (`E-FIELD-RULE` with the rule);
  - locators (page, line, paragraph, image region as page fractions, sheet, cell, row, column, container member) and a confidence or its reason for each present value (DOC-006); an absent field is `NOT_PRESENT`, never guessed (INT-003);
  - the deterministic check set TFAI-CHK-1 over the values as stored: FORMAT (amounts F-070, dates), and for statements REQUIRED, TOTALS (opening plus the line amounts equals closing) and PERIOD; for invoices TOTALS (subtotal plus tax equals total within 0.01). Every check passed gives `VALIDATED`, otherwise `EXTRACTED` with the failed checks named on each value.
- `extraction_confirm` (INT-015): the user confirms or rejects values; each decision names the value hash the user saw (`E-VALUE-CHANGED` otherwise); a confirmation binds the value hash and the record's values hash; a rejection needs a reason; a decision is taken once.
- `extraction_get`: one record, or the records of a source, newest first, with each value's `usable` flag and the record's review state.
- A correction supersedes the source's ACTIVE record (`supersedes_record_id`); its open and confirmed values end `SUPERSEDED`, rejected values stay `REJECTED`; a superseded record takes no decision and no second successor.
- The usable-value predicate `tfai_value_usable`: an ACTIVE record, a present value whose stored text still has its hash, and either a confirmation bound to the current value and record hashes, or `VALIDATED` on a BOUND `PARSER` record (increment B). Guards keep content immutable and states moving forward only.
- Consumers: a workpaper line may cite an extracted value (`source_type = EXTRACTED_VALUE`) and a proposal line may name the value it rests on (`value_id`); triggers on both tables refuse a value that is not usable (`E-VALUE-UNCONFIRMED`), also for a direct insert.
- Release schema head 11 (`worker/wrangler.toml`); scope guard entries for the three tools (RECORD, DECISION, READ); enumeration tests, the reset executor's table shapes and the R1 trace file updated.

### 1B. Increment B: K3 parser, statement checks, WP01-REV-001

Migration sources 0010 (schema head 12, reversible while no parser record, masked text, text basis or source row exists), `sources/sql/wp03_parser.sql`:

- Stored text (NFR-020, closes WP01-REV-001). Registration (`tfai_op_source_verify_commit`) now scans the text unmasked in memory and stores only the masked text (`tfai_mask_digits`), never the verbatim CSV. A new column `tfai_source_record.text_basis` records what the stored text was masked from: `ORIGINAL_MASKED` (the text is the original's own bytes, hash equal to the receipt) or `DERIVED_MASKED` (text derived from another format). It is written once, at verification; a trigger refuses any other write. `tfai_source_csv_check` accepts a masked text only when it is `ORIGINAL_MASKED` and holds no digit run left to mask; rows stored before this migration keep the R0 rule (text hash equals the original's hash) and are not touched (product rule 5).
- Masking keeps a TaxFinanceAI reference (`TFAI-<uuid>-v<n>`) whole, so a ledger memo still names the record it came from.
- Line identity (S03R-04) stays exact on masked text: at verification K3 keeps, for each line that masking changed, the SHA-256 of the unmasked line with the company id (`tfai_source_record.line_digests`, written once with `text_basis`, never the line itself). The statement import adds it to the identity of such a line (`tfai-line-v2`); a line masking left alone keeps the R0 identity (`tfai-line-v1`). Two lines that differ only in masked digits stay distinct; the same row in another file is still a duplicate candidate.
- The parser (FU-3, PARSER path). The R0 statement and ledger imports parse the masked text with the user's mapping, as before. A cell that the parse needs and that masking changed (a period label, a date such as `DD-MM-YYYY` or `YYYYMMDD`, an amount or key with eight or more digits) is refused, `E-PARSER-FORMAT` with `reason MASKED`, the row and the column; nothing is imported. Description and memo cells are not needed and pass masked. The full-bytes path for such files (`agent_parse_source`) is increment E.
- Each import writes a `PARSER` extraction record in the same transaction: K3 computes the hashes; the binding is `BOUND` from the custody binding of the Processed copy (no record when there is none, or when the copy's hash differs from the original's); kind `BANK_STATEMENT`, `CARD_STATEMENT` or `LEDGER_EXPORT`; method version `CSV@1`. Values: each statement line's date and signed amount (`line.N.*`), each ledger row's date and amount or total (`row.N.*`), with the row of the file as locator (`tfai_txn_line.source_row`, `tfai_ledger_row.source_row`). A source is parsed once (`E-STATE-TRANSITION`).
- Parser registry `tfai_parser`: id, version, format and the ordered list of functions it runs, with the SHA-256 of their definitions taken at install. The imports check it before parsing; a function changed after install is refused (`E-PARSER-CODE`).
- Statement checks (BNK-003, FU-25 item 5), check set TFAI-CHK-1 on every statement import: TOTALS (opening plus lines equals closing), PERIOD (every line inside the period) and CONTINUITY (the previous statement's closing equals this opening, and this closing equals the next statement's opening, for the same account and currency). A failed TOTALS or PERIOD raises `BALANCE_MISMATCH` on the statement, with the check and the amounts; a continuity break raises `CONTINUITY_GAP` on the later statement, naming the other statement and the difference. A statement imported later into a gap raises it on the statement after it. Exceptions are HIGH, deduplicated while open, and audited. A host or OCR reading of a statement whose TOTALS or PERIOD failed raises `BALANCE_MISMATCH` on the source.
- Usable rule: a `VALIDATED` parser value is usable only while its statement has no open `BALANCE_MISMATCH`, `CONTINUITY_GAP` or R0 `BALANCE_FAILED` exception. Confirming a value does not clear the exception; how an exception is resolved (a superseding statement that passes) is increment D.
- Release schema head 12; the enumeration tests, the R0 banking test (new exception code) and the R1 trace file updated.
- R0 tests changed by this increment (builder record): the B-05 range test now expects `E-PARSER-FORMAT` (`MASKED`) for line amounts of 8 or more integer digits and keeps `E-AMT-RANGE` for a balance; the B-05 unbalanced test and the B-19 world fixture import statements whose balances chain, since a break now raises `CONTINUITY_GAP`, which blocks a proposal that rests on the statement like any open HIGH exception; the B-20 secret-sentinel test writes the sentinel row directly, because a registered text is now stored masked and the random sentinel may lose digits on that path.

## 2. Design decisions and deviations

| # | Decision | Why |
|---|---|---|
| D-1 | A host-read value is never usable before the user confirms it, even when every check passed (`VALIDATED`); only a BOUND `PARSER` value (increment B) is usable when `VALIDATED` | OD-043 and product rule 3: amounts read by AI or OCR need the user's confirmation |
| D-2 | `extraction_submit` lists the forbidden names (method, method version, binding, state, validation, values hash, processor) among its parameters, so that the dispatcher lets them through and K3 refuses them with `E-METHOD-NOT-CALLER` | FSD 1.0 FU-3 names that code; without it the dispatcher would answer the generic `E-PARAM-UNKNOWN` |
| D-3 | The reverse migration is refused while any extraction record exists (`E-EXTRACTION-HISTORY`) | Product rule 5: the schema never drops business history on its own |
| D-4 | The K3 role reads the currency list (`GRANT SELECT ON tfai_currency TO tfai_svc`) | The submit checks the record currency in the definer function |
| D-5 | `tfai_account.account_last4` is not added; the record carries the reported last four digits checked by F-064 | WP-01 already matches statements to accounts by masked identifier (`E-ACCOUNT-AMBIGUOUS`) |
| D-6 | Plan deviation: the parser registry (`tfai_parser`) moves from increment A to B, with the parser it registers | A registry with no parser would be an empty table to test; the `PARSER` method and the usable rule for it are already in A |
| D-7 | K3 stores the masked text of a text original, never the verbatim text, and parses that. The scan reads the text unmasked in memory before masking. A cell that masking changed and that the parse needs is refused, never guessed; such a file waits for the full-bytes path (increment E) | NFR-020 and WP01-REV-001; parsing the masked text gives the same result as the original in every cell masking left alone, so the refusal is exact |
| D-8 | The `PARSER` record is written inside the R0 imports, not by a separate tool, and the parser is a registered set of functions checked by code hash | A direct call of an import cannot skip the record or the checks; FU-3 requires the parser identity and version on every parsed value |
| D-9 | R0's `BALANCE_FAILED` exception is raised as `BALANCE_MISMATCH` for new imports (FU-25 item 5). Existing `BALANCE_FAILED` exceptions are kept and still block use; `tfai_statement.balance_state` keeps the value `BALANCE_FAILED` | One code for the mismatch, as FSD 1.0 names it; no rewrite of existing records (rule 5) |
| D-10 | Masking a line keeps a hash of its unmasked form for the line identity (`line_digests`), salted with the company id like the R0 identity hash | Without it, S03R-04 (two lines that differ only in an account number are distinct) would regress on masked text; the hash is no weaker than the R0 identity hash already stored on every line |

Known limitations of increment B (builder record, for the independent review):

- A line that masking changed has a new identity form (`tfai-line-v2`). The same line imported before this migration and again after it is not recognized as a duplicate; lines that masking leaves alone are.
- A line amount of 8 or more integer digits written without separators (10,000,000.00 or more) is refused as masked; it waits for the full-bytes path. R0's sum overflow check cannot be reached on that path; the balance range check still applies.
- A key column whose real value contains `****dddd` is refused as masked (a false refusal, never a wrong value).
- Continuity uses the account and currency of the statement. Linking accounts across hosts comes with R1b.
- The verification commit is the only function that writes `tfai_source_text` (checked in the catalogue at head 12), so no other path stores a text unmasked. The WP-02 agent registrations store no text until the full-bytes path of increment E.
- Existing verbatim rows in `tfai_source_text` (R0 data) are not changed by the migration. What the R1a upgrade does with them is an Owner deployment decision (no deletion without the Owner's command, rule 5).

## 3. Builder evidence

Status words follow the project rule: Implemented, Builder-tested; never Independently verified by the builder.

| Increment | Commit | Evidence |
|---|---|---|
| A | `143704b` | `tests/test_wp03_extraction.py` (13 tests) and the full local suite on PostgreSQL 17 (1050 passed); the result is in the commit message |
| B | this commit | `tests/test_wp03_parser.py` (9 tests), `tests/test_wp01_masking.py` (stored text masked, text basis recorded; WP01-REV-001), `tests/test_wp03_extraction.py` (statement exceptions), `tests/test_s03r_corrections.py` (S03R-04 on masked text) and the full local suite on PostgreSQL 17; the result is in the commit message |
