# WP-03 build note: extraction, dependencies and exceptions

| Field | Value |
|---|---|
| Packet | WP-03 (release R1a): INT-001…INT-007, INT-014, INT-015, INT-017, DOC-005, DOC-006, DOC-013, BNK-003, CORE-006, CORE-007, CORE-009, SKL-009, EXC-001…EXC-005, EXC-008, NFR-007, NFR-021 (26 requirements). FSD 1.0 Part B FU-3, FU-15, FU-21, FU-25 (2)(4)(5), FU-32, FU-11 item 0; Annex B §4, §18, §24 |
| Authority | TFAI-DEC-R1A-002 (Owner, 2026-12-18 13:14 UTC; same terms as D-13: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1a/WP-03_Plan.md` (project files): increments A (K3 extraction core), B (K3 parser over signed bytes, statement checks, WP01-REV-001), C (K3 dependencies), D (K3 exceptions and trace), E (K4 formats, ZIP, EML, DOCM), F (K2 Worker and web views), G (fixtures, regression, QA) |
| Branch | `r1a/wp-03-extraction`, stacked on `r1a/wp-02-intake` (`5836881`, PR #59 not merged); the draft PR is retargeted to `main` when #59 merges |
| Closes | WP01-REV-001 (Owner-recorded deviation, NFR-020: verbatim CSV text in `tfai_source_text`), in increment B; R1a cannot be accepted before it |
| Acceptance | AT-056, AT-061, AT-066, AT-074 (R1a milestone); cross-format statement test; DOCM and ZIP guard tests |
| Status | Increment A implemented and builder-tested. Increments B to G not started. Not independently verified |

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

## 2. Design decisions and deviations

| # | Decision | Why |
|---|---|---|
| D-1 | A host-read value is never usable before the user confirms it, even when every check passed (`VALIDATED`); only a BOUND `PARSER` value (increment B) is usable when `VALIDATED` | OD-043 and product rule 3: amounts read by AI or OCR need the user's confirmation |
| D-2 | `extraction_submit` lists the forbidden names (method, method version, binding, state, validation, values hash, processor) among its parameters, so that the dispatcher lets them through and K3 refuses them with `E-METHOD-NOT-CALLER` | FSD 1.0 FU-3 names that code; without it the dispatcher would answer the generic `E-PARAM-UNKNOWN` |
| D-3 | The reverse migration is refused while any extraction record exists (`E-EXTRACTION-HISTORY`) | Product rule 5: the schema never drops business history on its own |
| D-4 | The K3 role reads the currency list (`GRANT SELECT ON tfai_currency TO tfai_svc`) | The submit checks the record currency in the definer function |
| D-5 | `tfai_account.account_last4` is not added; the record carries the reported last four digits checked by F-064 | WP-01 already matches statements to accounts by masked identifier (`E-ACCOUNT-AMBIGUOUS`) |
| D-6 | Plan deviation: the parser registry (`tfai_parser`) moves from increment A to B, with the parser it registers | A registry with no parser would be an empty table to test; the `PARSER` method and the usable rule for it are already in A |

## 3. Builder evidence

Status words follow the project rule: Implemented, Builder-tested; never Independently verified by the builder.

| Increment | Commit | Evidence |
|---|---|---|
| A | this commit | `tests/test_wp03_extraction.py` (13 tests) and the full local suite on PostgreSQL 17; the result is in the commit message |
