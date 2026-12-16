# TaxFinanceAI — Builder response to independent review TFAI-RR-RB-001

| Field | Value |
|---|---|
| Document ID | TFAI-RR-RB-001-RESP |
| Date | 2026-12-16 |
| Review answered | TFAI-RR-RB-001, functional design review of PR #19 at `7bd0fc77d481ecb00042390ad4aecf57e46973ab` (verdict CHANGES_REQUIRED: 6 BLOCKING, 5 MAJOR, 1 MINOR; generator `--check` not executed by the reviewer) |
| Scope | Functional design only (OD-071). Requirement texts, release assignments and the architecture are unchanged |
| Prepared by | Claude (builder). This is builder evidence, not independent verification. Every finding below is CORRECTED by the builder and OPEN for delta verification |
| Commit | The commit that adds this file on branch `docs/rebaseline-v1` (PR #19) |

## 1. Disposition per finding

| ID | Severity | Correction | Where |
|---|---|---|---|
| RB-REV-001 | BLOCKING | Masking becomes field-sensitive. Declared identifier fields (BN9 F-013, program accounts F-037 and F-042, BN15 F-076, invoice, bill or receipt number F-074) are typed columns with a format CHECK, stored in full and never masked. Every other text masks digit runs of 8 or more to `****` plus the last four, except a BN15 match. The NFR-020 oracle has three parts: a seeded leak test (bank numbers of 8 to 12 digits, Luhn-valid card numbers written plain, with spaces and with dashes), a run scan outside the declared fields, and a positive retention check of BN9 and BN15, including in the decrypted backup | FSD FU-3 item 5; criteria NFR-020, SET-004, INT-003, INT-005; field rules F-013, F-037, F-042, F-074, F-076 (Backend_Enforcement) |
| RB-REV-002 | BLOCKING | No K3 parser is added for DOCX or PDF. `PARSER` stays CSV, plain text and the CSV derived from an XLSX, parsed inside K3. DOCX, DOC, DOCM, every PDF, images, HTML and the EML body go on the host path (`AI:<host>` or `OCR`) and need confirmation. A request naming `PARSER` or `VALIDATED` is refused (`E-METHOD-NOT-CALLER`). INT-002's "where the format allows" is read as a design decision (§3) | FSD FU-3 item 4; criteria INT-002, INT-014, INT-015, DOC-013 |
| RB-REV-003 | BLOCKING | A native-source custody protocol separate from the H-2 byte-identical path: evidence class `NATIVE_EXPORT` set by K3; steps N1 to N6 (metadata and root checks, artifact lookup by `appProperties`, export with SHA-256 and MD5, `version` and `modifiedTime` recheck, artifact readback, `agent_native_source_register`); source version = (file id, `version`); derivation `DRIVE_EXPORT`; duplicate key (company, file id, `version`); orphan exports listed, never reused. `agent_source_register` refuses a Docs Editors MIME type (`E-NATIVE-PATH`). No H-2 equivalence is claimed | FSD FU-2, FU-25 item 3, FU-21 codes, FU-28 item 2, D.4; criteria INT-018, OPS-014 |
| RB-REV-004 | BLOCKING | The reset, archive and delete prerequisite is a backup set in format TFAI-BACKUP-3 (TFAI-BDR-S3-001), taken under one REPEATABLE READ snapshot with per-table counts and content hashes, coverage-checked (`E-BK-COVERAGE`), and marked `RESTORE_VERIFIED` only after `tfai-recover verify-company` restores it into a fresh isolated database on the recovery workstation and reproduces the counts and hashes. Without that within 24 hours the request aborts (`ABORTED_BACKUP_UNVERIFIED`). Execution refuses if the company changed since the snapshot (`E-RESET-STALE-BACKUP`). The R0 `full_export` ZIP is a readable copy only (FC-10.06) | FSD Part A FC-10.06, FU-7, FU-8, FU-33 (b) and (c); criteria OPS-015, OPS-016; field rules F-130, F-133, F-134 |
| RB-REV-005 | BLOCKING | No product function, tool, web operation or form offers installation scope. F-131 is fixed to COMPANY; any other value is refused by K3 (`E-FIELD-RULE` F-131) in any session. F-133 accepts only the company legal name; "RESET INSTALLATION" is removed. Installation reset or removal stays runbook-only with a separate Owner authorization (D-06) | FSD FU-33 scope; field rules F-131, F-132, F-133; criteria OPS-015, OPS-016 |
| RB-REV-006 | BLOCKING | The disposition "source statement defective" gives `DISPOSITIONED`, which is not a resolution. While a `BALANCE_MISMATCH` or `CONTINUITY_GAP` is `OPEN` or `DISPOSITIONED`, the reconciliation of that account and period is INCOMPLETE, its close item is BLOCKED and no output is labelled final, clean or reconciled; unrelated accounts proceed. `RESOLVED` only by a superseding extraction that passes (a corrected statement, or an institution balance confirmation registered as a source). BNK-003's word "clears" is read as "cleared from the open items" (§3) | FSD FU-17, FU-21 (state table and paragraph), FU-25 item 5, FU-31; criterion BNK-003 (negative: completion attempt after a note-only disposition is refused) |
| RB-REV-007 | MAJOR | A minimal R1a web UI is specified as FU-11 item 0, extending the existing `worker/src/web.js`: Settings (S02 to S05, F-090, SET-008 lists), Confirmation (R1a S06 fields), Worklist and exceptions, Trace, Status, and Reset, archive and delete (S12). R1a views validate on change and on submit from the same rule file; blocking as typed, install, theme, selector and the three-tap rule are R1b. "PWA" in an R1a criterion means these views. Requirement releases are unchanged | FSD Part A §8 row, FU-4, FU-11 item 0, FU-27 items 6 and 7, FU-28 item 1; criteria SET-004, SET-008, OPS-014, NFR-021 (R1a and R1b assertions separated), UI-017 |
| RB-REV-008 | MAJOR | Every one of the 145 R1a and R1b criteria now has a `Pass` statement and an explicit `Negative:` clause; the generator stops if one does not (FSD D.1). The 64 rows without such a clause at `7bd0fc7` were reviewed one by one (§2): rows whose adverse case was already present keep their test, restated; deficient rows, including every example the reviewer named, now have a fixture, a measurable oracle and an adverse case; shared or delegated criteria are replaced by row-specific ones. Oracles added for QA-tool unavailability (OPS-006, OPS-008), missing evidence (OPS-002, OPS-012) and UI authorization (CORE-011, UI-011, UI-012) | `tools/rebaseline/rebaseline_v1_data.py` (`CRITERIA_RB`, source `RB`), `tools/rebaseline/rebaseline_v1.py` (assertion, source row); FSD D.1 and criteria-sources block; criteria file; register column `Acceptance_Criteria` |
| RB-REV-009 | MAJOR | Todoist sync: a Cron Trigger of the installation's Worker, once a day, plus a manual run; advisory lock `tfai-todoist-sync`; token in the Worker secret `TODOIST_TOKEN` (set with `wrangler secret put`), never in Neon, Drive, Git, a log or a tool result; per-company RLS and one section per company; association states `PENDING_CREATE`, `LINKED`, `UNKNOWN`, `CLOSED` with readback recovery; duplicates commented, never deleted; failure reasons `AUTH`, `RATE_LIMIT`, `NETWORK`, `UNKNOWN_OUTCOME`. Endpoints are [TO VERIFY] (D.4) | FSD FU-30 item 4, D.4; criterion TAX-028 (interrupted create and update, three reruns, cross-company, lock, token revocation and token scan) |
| RB-REV-010 | MAJOR | The field rule table has a `Release` column (R1a 54, R1b 16, R2 16 rows). The rule file of a release holds only its rules and earlier ones; UI-017's coverage and invalid-input tests cover exactly those; later rows are reserved. F-143 is fixed On: the CPA package always contains every source document with its index; K3 refuses Off | FSD FU-27 items 1, 6, 7, FU-31; field rule table; criterion UI-017 |
| RB-REV-011 | MAJOR | EML conversion boundary: MIME bounds (25 MiB, nesting depth 5, 100 parts; `E-MIME-LIMIT`, `E-MIME-MALFORMED`); attachments decoded as member sources (`MIME_DECODE`); body text by a non-rendering tokenizer (`EML_TEXT`); evidence PDF only from HTML sanitized by an allow-list that removes active and embedding elements and every attribute, turning links and images into text, then converted by Apps Script blob conversion (`EML_HTML_PDF@<sanitizer version>`); tests for script, handlers, `javascript:` and `data:` URLs, CSS `url()` and `@import`, remote images, `iframe` and `object`, malformed MIME, bounds and hashes | FSD FU-25 item 2, FU-21 codes; criterion INT-017 |
| RB-REV-012 | MINOR | One canonical marker, `DRAFT - prepared for CPA review - not filed` (ASCII hyphen-minus U+002D, single spaces), compared byte-exact with no normalization, in content and at the start of the file name | FSD FU-24 item 3; criterion CORE-016 (negative: en or em dash, doubled space or case variants refused) |

Inference noted by the reviewer (FC-01.15): the sunset is now explicit. WP-01 removes `settings_change_propose` and `settings_change_decide` from the catalogue (`E-TOOL-UNKNOWN`); `settings_change_list` stays read-only with no role field (FSD Part A FC-01.15; criterion SET-008).

## 2. RB-REV-008 row-by-row check

The reviewer's lexical scan found 62 of 145 rows without a "Negative" clause. The builder's case-sensitive scan of `Negative` at `7bd0fc7` found 64; the difference is AI-033 and UI-015, which contained the words "negative test" in lower case. All 64 are listed.

Classes: **A** the adverse case was already present in the text; it is restated as an explicit `Negative:` clause and the test is kept (a fixture line may be added). **B** deficient: no reproducible fixture, oracle or adverse case; rewritten. **S** shared or delegated criterion ("as AI-032", one text for seven rows); replaced by a row-specific one. A finding number means the row was also changed for that finding.

| Row | Release | Class | Earlier adverse case, or what was missing | Action |
|---|---|---|---|---|
| CORE-007 | R1a | A | A line without an extraction record cannot feed a proposal | Fixture added; negative restated |
| CORE-011 | R1b | B | No adverse case (reviewer example) | Fixture (AT-024, AI revoked); negative: no session or other company refused, no change from the outage |
| CORE-015 | R1a | B | No adverse case | Negative: non-eligible proposal excluded from the batch; no approver, level or role configurable |
| SET-012 | R1a | A | Removed tool returns `E-TOOL-UNKNOWN`; second user refused | Restated; removed tools listed |
| SET-013 | R1a | A | No tool refuses because a record is absent or expired | Restated; code search for reads of the record (OD-070) |
| SET-014 | R1a | B | Only "no approval step exists" (reviewer example) | Fixture; negative: no approval or signature step; no permission change |
| SRC-009 | R1a | A | A file in the common parent is refused | Negative extended: common parent never a root; wrong binding `E-AGENT-COMPANY` |
| INT-014 | R1a | A, RB-REV-002 | A tampered total is rejected | Method by format per FU-3 item 4; negative restated with INCOMPLETE and `E-VALUE-UNCONFIRMED` |
| INT-015 | R1a | A, RB-REV-002 | `E-VALUE-UNCONFIRMED` on an unconfirmed OCR value | Fixture; negative adds the UNBOUND value and `E-METHOD-NOT-CALLER` |
| INT-016 | R1a | A | No run without a request; duplicate not registered | Fixture; negative restated with an observable run log |
| DOC-013 | R1a | A, RB-REV-002 | No macro runs | Host path per FU-3 item 4; negative adds no process start and no outbound request |
| BNK-014 | R1b | B | "Report shows each step" only (reviewer example) | Fixture with numbers (fee, outstanding cheque, ledger error); negative: unexplained 100.00 before correction, timing never unexplained |
| LED-004 | R1b | A | No automatic posting | Fixture; negative: one AJE missing stays IDENTIFIED |
| LED-008 | R1b | A | An unrequested change is reported | Fixture with two exports; negative restated |
| LED-009 | R1b | A | A proposal with an unmapped account is refused | Fixture with counts; `E-ACCOUNT-UNMAPPED` named |
| TAX-025 | R1b | B | No adverse case (reviewer example) | Fixture; negative: reference records never changed; no duplicate on reload |
| AI-012 | R1b | S | Shared text for AI-012, -013, -018, -021, -022, -023, -024 | Row-specific fixture and oracle; late result `E-TASK-STALE` |
| AI-013 | R1b | S | Shared text | Field-by-field checkpoint comparison; late write changes nothing |
| AI-018 | R1b | S | Shared text | Audit fields of the switch; rejected write audited |
| AI-021 | R1b | S | Shared text | Lease holder only; other host rejected |
| AI-022 | R1b | S | Shared text | In-flight result after switch rejected |
| AI-023 | R1b | S | Shared text | Pins listed; stale output refused (`E-DEP-STALE`) |
| AI-024 | R1b | S | Shared text | Retry budget survives the switch; fourth retry `E-BUDGET` |
| AI-026 | R1b | A | Revocation stops access; no provider setting | Fixture; `provider_policy_set` returns `E-TOOL-UNKNOWN` |
| AI-029 | R1b | A | Changed source tells the host to revalidate | Fixture; write after cancel `E-TASK-STALE` |
| AI-030 | R1b | A | Competing host and late result rejected | Fixture; codes named |
| AI-031 | R1b | A | No automatic retry; dependants blocked | Fixture; restated |
| AI-032 | R1b | A | Host label never grants access | Fixture; restated with not-found and revocation |
| AI-033 | R1b | A | Negative tests in parentheses | Restated as a clause; "user of one company" changed to company context (one user, OD-070) |
| SKL-002 | R1b | A | Cannot become Active without a passing run; AI version stays Draft | Fixture; restated |
| GATE-004 | R1b | A | A changed item is excluded from a batch | Fixture; `E-VER-STALE`; non-eligible item not offered |
| UI-001 | R1b | B | No adverse case (reviewer example) | Viewports named; negative: no AI needed, other company not found |
| UI-011 | R1b | A | Cross-company access denied | Fixture; negative adds no session (`E-AUTH-REQUIRED`) and no edit offered |
| UI-012 | R1b | B | No adverse case (reviewer example) | Fixture; negative: no session, stale version, other company refused with codes, no change |
| UI-013 | R1b | A | No financial record readable from device storage after sign-out | Storage kinds named |
| UI-014 | R1b | A | Every state distinguishable with colour removed | Restated as the negative; contrast failure fails the build |
| UI-015 | R1b | A | A swipe never records an approval (lower-case "negative test") | Restated as a clause |
| UI-017 | R1b | A, RB-REV-010 | Invalid values sent to the API refused | Per-release activation; R1a on-change validation; negative restated |
| NFR-006 | R1b | S | "As OPS-003 and OPS-009" (reviewer example) | Own oracle: lineage of 20 sampled records after recovery; independent drill (OD-040); tampered set refused |
| NFR-018 | R1b | S | "As AI-032" | Own oracle: no expansion on switching; revoked connection refused |
| NFR-019 | R1b | B | No adverse case (reviewer example) | Mutation test of the schema |
| NFR-020 | R1a | RB-REV-001 | Digit-run scan conflicted with BN9 and BN15 | Seeded leak test, run scan outside declared fields, retention check |
| YIN-001 | R1b | B | "Each mode runs and reports" (reviewer example) | Expected result per mode; negative: undelivered domains INCOMPLETE_CAPABILITY_NOT_DELIVERED; no year refused |
| YIN-002 | R1b | B | "Shows exactly those two gaps" without an adverse case (reviewer example) | Fixture; negative: no class complete while an item is missing; rerun clears exactly two |
| YIN-003 | R1b | A | No new records on a second run | Restated; approved fact version unchanged |
| YIN-004 | R1b | B | No adverse case (reviewer example) | Fixture with a 50.00 difference; negative: reported once; no tax recomputed in R1 |
| YIN-005 | R1b | A | Knowledge of A never visible from B | Fixture; restated |
| YIN-006 | R1a | A | "Without re-processing the year" | Restated with an observable run log; `E-VALUE-UNCONFIRMED` |
| YIN-007 | R1b | B | No adverse case (reviewer example) | Negative: no as-of refused (`E-SNAPSHOT-ASOF`); no second snapshot on reload |
| YIN-009 | R1b | B | No adverse case | Negative: June 1 never in the year ending May 31; another company keeps its own periods |
| YIN-010 | R1b | A | No duplicates on a second run | Restated; no prior-period item in the current year |
| OPS-001 | R1a | B | "Executed end to end" only (reviewer example) | Negative: no shell, WSL or copied identifier in the guide |
| OPS-002 | R1a | B | No adverse case (reviewer example) | Negative: evidence at another commit rejected as stale; missing evidence NOT_EXECUTED |
| OPS-003 | R1b | A | Tampered or incomplete sets refused | Fixture; restated |
| OPS-004 | R1a | B | "Shows exactly these steps" (reviewer example) | Negative: missing step or link, or acceptance before authorization, fails the check |
| OPS-005 | R1b | B | No adverse case (reviewer example) | Five seeded conditions; each flagged before it blocks work; good items not flagged |
| OPS-006 | R1a | B | No adverse case (reviewer example) | Negative: QA data scan; QA tools unavailable gives BLOCKED (OPS-008); no reach to production |
| OPS-007 | R1a | A | Missing PRE_DEPLOYMENT field blocks only deployment | Restated; ACCEPTED not from the Owner refused |
| OPS-008 | R1a | A | Only the affected step BLOCKED | Restated; BLOCKED never reported as passed |
| OPS-009 | R1a | A | Never two sets in Neon; wrong Drive report blocks release | Restated; "fallback export" named as the BDR zero-cost fallback |
| OPS-010 | R1a | B | No adverse case (reviewer example) | Negative: ordinary installation never needs a second database; recovery environment removal leaves production unchanged |
| OPS-011 | R1a | A | Scan finds no client data | Restated; closed issue without fix or regression evidence fails |
| OPS-012 | R1a | A | BLOCKED or NOT_EXECUTED recorded with reason | Restated; failed runs never removed |
| OPS-013 | R1a | A | Scan finds no Daily Log content or Drive identifier | Restated as clause (3) |

Rows that already had an explicit `Negative:` clause and were changed only for a finding: SET-004, INT-002, INT-003, INT-005, BNK-003, SET-008, OPS-014, OPS-015, OPS-016, NFR-021, TAX-028, INT-017, INT-018, CORE-016. The other 67 rows (57 NEW, 10 OR) are unchanged. Totals after correction: NEW 57, OR 10, RB 78.

Generated outputs changed by these criteria: the register column `Acceptance_Criteria` (78 rows) and `Text_Change` (4 amended rows whose criterion changed: SET-013, SET-014, INT-015, UI-014, where the earlier criterion is now kept in the note); the FSD 1.0 unit references in the RTM and the work-packet map (7 rows: SET-004, SET-008, BNK-003, UI-017, NFR-021, OPS-014, OPS-015). Requirement texts and releases are unchanged.

## 3. Points for the Owner

1. **INT-002 "where the format allows" [design decision].** R1 reads DOCX and PDF text layers on the host path, with confirmation, because a K3 parser for those formats inside PostgreSQL functions (H-1) is not specified. If the Owner reads INT-002 as requiring deterministic DOCX or PDF parsing in R1a, a separate parser unit and its byte-verification design are needed; that would change scope.
2. **BNK-003 "clears" [interpretation].** The approved requirement says the defective-source disposition clears the exception. The design reads this as "cleared from the open items" (`DISPOSITIONED`), not as a resolution, so the account and period stay INCOMPLETE. This follows OD-059, under which a balance mismatch is never silently accepted, as the review also notes.
3. **Builder inferences still open from PR #19:** FC-01.15 sunset in WP-01; the OD-058 consequence for AP-009, AR-007, PST-005, PST-006 and TAX-015.
4. **Facts to verify before coding (FSD D.4):** Drive API wording for `version`, `md5Checksum` and `headRevisionId` of Google-native files and the `files.export` size limit (read through a summary on 2026-12-16, not verbatim); the Todoist endpoints.

## 4. Builder checks at this commit

- `python3 tools/rebaseline/rebaseline_v1.py --check`: "all outputs up to date".
- The generator's new assertion passes for all 145 R1a and R1b rows (it stops the run otherwise).
- FSD relative links resolve.
- Annexes A and B are untouched (their GEN blocks are reproduced byte-identical by the generator from `09e0fac`).
- The stored copy `docs/rereview/rebaseline/TFAI_Rebaseline_02a_PWA_Field_Rule_Table.csv` is unchanged; only `docs/design/TFAI_PWA_Field_Rule_Table.csv` changed.
- Secret and private-data scan of the added lines: no hits.

## 5. Suggested delta verification

The 12 findings above, checked against the files and sections named in §1; the §2 table for RB-REV-008; and the generator `--check` at this commit, which the first review could not run. Out of scope per OD-071: requirements and architecture.
