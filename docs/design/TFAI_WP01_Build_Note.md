# WP-01 build note: company settings, single-user model, CPA authorization record, account-number rule

| Field | Value |
|---|---|
| Packet | WP-01 (release R1a), FSD 1.0 FU-3 item 5, FU-4, FU-9, FU-11 item 0, FU-23, FU-27, FU-28, FU-33 (a), FU-35 |
| Authority | D-13 (TFAI-DEC-REBASELINE-001; TFAI-DEC-BASELINE-V1-001 §4). Owner instructions 2026-12-16 15:40 UTC ("你能在local做，就在local做": build and test locally) and 15:41 UTC ("QA环境也做": QA Neon project and QA Worker only) |
| Plan | `/mnt/project-files/r1a/WP-01_Plan.md` (project files). The plan's decision card on the CORE-015 batch clause is unanswered; the build follows its recommended option (batch clause tested with GATE-004 in R1b, NOT_EXECUTED here) |
| Branch | `r1a/wp-01-settings`, stacked on the WP-00 branch (`r1a/wp-00-engineering-base`, PR #46) |
| Status | IMPLEMENTED and builder-TESTED on the local PostgreSQL 17 cluster (§9); with the #54 corrections from `main` merged, builder-TESTED at `d8c41f7` (§9, §10). Independent review TFAI-RR-R1A-WP01-001 (ChatGPT, 2026-12-17) was partial and not published; its three findings and their handling are in §4.1. Not independently verified; not accepted. Production untouched |

## 1. What was built

| # | Plan item | Built | Main files |
|---|---|---|---|
| 1 | Field rule file | Generator from `docs/design/TFAI_PWA_Field_Rule_Table.csv` to one rule file with the 75 R1a rules (the 4 generic types included); the same file feeds K3 (`tfai_field_rule`, `tfai_field_require`, refusal `E-FIELD-RULE` with the rule ID and no state change) and the Worker; `--check` fails the build on drift. Test vectors shared by K3 and the Worker | `tools/field_rules.py`, `proposals/rules/tfai_field_rules.json`, `worker/src/field_rules.js`, `worker/src/field_check.js`, `proposals/sql/wp01_field_rules*.sql`, `tests/data/wp01_field_vectors.json` |
| 2 | Settings versions | `tfai_settings_version` (PENDING_CONFIRMATION, ACCEPTED, SUPERSEDED; nothing deleted), materiality against ACCEPTED, at most one pending, `E-SETTINGS-STALE`, first version always pending, credential values refused, provenance per value (ENTERED, USER_CONFIRMED, SOURCE_VERIFIED, CPA_CONFIRMED), unresolved fields listed in `settings_get` and the worklist, `E-SETTING-UNCONFIRMED`. Installation-wide uniqueness of short code and BN9 (`tfai_company_key`) | `proposals/sql/wp01_settings.sql`, migration `proposals/0004` |
| 3 | Impact list and staleness | Impact list before confirmation; after confirmation the affected periods, proposals, workpapers and checklists are STALE (`tfai_settings_stale`), an APPROVED proposal becomes APPROVED_STALE with a correction draft through the R0 mechanism; a change to a FINALIZED period is refused (`E-PERIOD-FINALIZED`) | same |
| 4 | Tools | `settings_get`, `settings_submit`, `settings_confirm` (binds version number and content hash), `settings_value_confirm`; `settings_change_propose` and `settings_change_decide` removed (`E-TOOL-UNKNOWN`); `settings_change_list` read-only; R0 `profile_set`, `account_register` and `ledger_designate` now submit a settings version; an unknown parameter such as `capacity` is refused; scope guard updated | same; `api/sql/wp01_api_call.sql` (migration `api/0012`), `governance/TFAI_Scope_Guard.json` |
| 5 | Web views | `/app/c/<company>/settings`: forms S02 to S05 and S08 (F-090, F-096…F-098) with the SET-008 lists; each input carries its rule ID and is checked on change and on submit by the Worker's copy of the rule file; the confirm view shows every value, the version number, the content hash and the impact list; the status view shows the books-and-records location (NFR-017) | `worker/src/settings_view.js`, `worker/src/web.js` |
| 6 | Google Doc rendition | K3 builds the rendition of the ACCEPTED version; the Owner-run command `tfai_settings_render` writes it as a Google Doc into the company's EXPORTS root with the export writer (`drive.file`) and records file id and version; pending versions produce none; the Doc is never read back | `proposals/sql/wp01_settings_rendition.sql` (migration `proposals/0006`), `sources/custody.py` `settings_render`, `sources/management/commands/tfai_settings_render.py`, `sources/drive.py` |
| 7 | CPA authorization record | `cpa_authorization_record`, `cpa_authorization_list` (versions with history, document source, reference, dates) and `cpa_authorization_draft` (draft from the template with the profile values and the CPA name and firm given in the call). No K3 function or tool reads the record when deciding | `proposals/sql/wp01_cpa_authorization.sql` (migration `proposals/0005`) |
| 8 | Account-number rule | `last4` only (F-064); `statement_import` by `account_last4` (with optional institution): no match `E-NOT-FOUND`, more than one `E-ACCOUNT-AMBIGUOUS`; masking v2 (§3.3) of free text before it is written: statement descriptions and file names (R0 path), exception notes and resolution text, the settings note F-029, the CPA note F-154; an alias (F-060) or reference (F-150) holding a run is refused | `sources/sql/wp01_masking.sql` (migration `sources/0007`) |
| 9 | Single user at scale | One user with 100 companies, sampled cross-company reads empty; `tfai_account --reactivate` refused with `E-SECOND-USER` while another account is active (the WP-00 residual, WP-00 build note §2 item 8; since the merge of the WP-00 review corrections, §10, the rule is the database function's own and also covers another account's `ACTIVE` membership); text scan of tool names and descriptions, Worker strings, templates and the CPA template for role, invitation, member, approver, reviewer and approval-level wording | `tests/test_wp01_settings.py`, `tenancy/sql/wp00_one_account.sql` (from `main`), `tests/test_wp01_profiles.py` |
| 10 | No self-deletion check | Static check over installed functions and forward migrations for DELETE, TRUNCATE, DROP TABLE/SCHEMA/DATABASE/OWNED, DROP COLUMN, DeleteModel and RemoveField, against an allow-list; planted cases fail; no scheduled job | `tests/test_wp01_no_self_delete.py` |
| 11 | Profiles and documents | Installation guide with one path per profile; hosting locations and recovery targets in the architecture companion and the runbook; `hosting` in the release record and its PRE_DEPLOYMENT check; QA test script; runbook entry for the rendition command; field rule verification | `docs/runbook/TFAI_Installation_Guide.md`, `docs/architecture/TFAI_Hosting_and_Recovery_Targets.md`, `docs/runbook/TFAI_Runbook.md` §0 and §8.1a, `tools/release_evidence.py`, `governance/templates/TFAI_Release_Record_Template.json`, `docs/runbook/TFAI_QA_Test_Script.md`, `docs/design/TFAI_WP01_Rule_Verification.md` |

## 2. Builder additions to the PWA field rule table

The settings content needs fields the approved table did not list. They are added as rows marked "WP-01 builder addition (TFAI_WP01_Build_Note §2)", status PROPOSED, for the reviewer to accept or reject:

| Rows | Why |
|---|---|
| F-023 functional currency | An R0 profile field (B-06) carried into the settings |
| F-024…F-027 records locations, F-028 CRA arrangement | NFR-017: where the ledger data, the Drive folder, the backup and the hosting are kept; any `OUTSIDE_CANADA` shows "CRA records arrangement required" until F-028 is recorded |
| F-029 settings note | FU-4 non-material change class; masked (§3.3) |
| F-055 first Yearly-Intake fiscal year, F-056 period status | SET-004 and SET-006 (FINALIZED periods) |
| F-068 Skill activation, F-069 report choice | SET-008 lists |
| F-150…F-156 CPA authorization record and draft | SET-013, SET-014; F-155 and F-156 fill the draft only and are not stored |

Four rules were checked against primary sources (`TFAI_WP01_Rule_Verification.md`): F-013 nine digits (no check digit published), F-020 form and first letters (the D F I O Q U exclusion is not stated by Canada Post and is not coded), F-022 NANP form, F-053 at most 371 days (Income Tax Act s. 249.1(1)(a); the earlier CRA citation was replaced).

## 3. Readings (stated for the reviewer)

### 3.1 Settings

1. R0 profile versions become ACCEPTED settings version 1 of their company (R0 data was in use). "First version always pending" applies to companies created from WP-01 on.
2. `profile_get` keeps working and reads the accepted version; `profile_set`, `account_register` and `ledger_designate` keep their names for the AI hosts and submit a settings version that the user confirms.
3. SOURCE_VERIFIED and CPA_CONFIRMED need a registered source that the user marked VERIFIED and whose verified text contains the value; the per-value match with extraction records comes with WP-03.
4. The impact list and staleness reuse the R0 profile-staleness mechanism for the settings producer only; the general FU-15 graph is WP-03.
5. Known limitation carried from R0: R0 stale flags on proposals are kept as R0 sets them; the settings stale table adds the WP-01 consumers.

### 3.2 CPA record and rendition

1. The CPA authorization record is tools only in R1a (no web view); the draft takes the CPA name and firm in the call (F-155, F-156) and does not store them.
2. The rendition is written only by an Owner-run Operator command (H-2: the runtime never calls Drive), uploaded as a Google Doc by the multipart upload's metadata MIME type. The real Drive write is Owner-run (§6).

### 3.3 Account numbers (masking v2)

1. A run of 8 or more digits, with single spaces or dashes between them, becomes `****` plus its last four digits. A run is always taken whole and is masked wherever it stands, also right after a full stop or a comma (`No.12345678`, `acct,12345678`). The only run kept is the integer part of a decimal amount (as in R0, tightened by review finding WP01-REV-002): 8 to 12 digits, plain or grouped by thousands with single spaces, followed by a decimal separator and one or two decimals that end the number (`12345678.90`, `12 345 678,90`). A longer run, a run grouped otherwise, three decimals, or a fraction of 8 or more digits is masked (`4111111111111111.00` → `****1111.00`, `1234 5678 9012.50` → `****9012.50`, `1.23456789` → `1.****6789`).
2. Kept as written: UUIDs, ISO dates, BN15 (nine digits, RT, four digits) and lower-case hex digests of exactly 40 or 64 characters. Phone numbers and compact dates (YYYYMMDD) are masked.
3. Masked before the write: statement descriptions and file names, the settings note (F-029), the CPA note (F-154). Exception text is masked by triggers on the tables that hold it (`tfai_exception`: the note and reason in `evidence_refs`, the resolution reason and evidence; `tfai_manual_match`: the resolution reason and evidence), so every writer is covered whatever its call path (WP01-REV-003): the R0 exception tools, the R0 match resolution, which stored its reason and evidence as typed, and a direct statement. An update masks only a value it changes, so rows written before WP-01 are not rewritten (Annex B §4); a restore loads rows with user triggers disabled. An alias (F-060) or reference (F-150) holding a run is refused by K3 (`E-FIELD-RULE`); the browser's format check accepts it and K3 decides.
4. Not masked: legal and operating names and address fields (a numbered company's name is a run of digits by design); declared identifier fields (F-013 BN9, F-014, F-037, F-042 program accounts) are stored in full.
5. `company_list` keeps its R0 `role` field (always `OWNER`) for R0 client compatibility; it is not user-visible text.
6. The leak scan skips identifier, locator, digest and credential fields by key name (`id`, `sha256`, `md5`, `hash`, `revision`, `commit`, `digest`, `password`), Drive folder chains, the BN9 in the profile and in `tfai_company_key`, and the secret sentinel. In `tfai_source_text` it skips only the rows that are the verbatim original of a source (the row's key is the source file's SHA-256: WP01-F1); every other row, such as the masked text derived from a PDF, is scanned.
7. Server log: `log_parameter_max_length_on_error` is 0 by default, so a failing statement's bound parameters are not logged; refused tool calls return through `tfai_api_call` and are not logged at all. Pinning the setting per role is an installation step to confirm on Neon (§6). The Worker logs only an error's name.

### 3.4 Deletion and profiles

1. NFR-013 allow-list: `tfai_op_truncate` (B-19 restore into a fresh install; owned by `tfai_svc`, no application role can execute it), the tool-catalogue rewrites in `sources/0005`, `tenancy/0013` and `proposals/0004`, the empty-table drop of `tfai_source_blob` in `sources/0005`, and the web-login cleanup in `operations/0006`. Technical tables that expire by design (call entries, channel nonces, web logins, operation transactions) are not business tables. WP-09a adds reset, archive, delete and backup rotation to the allow-list. Reverse migrations are not read.
2. Deployment profiles are an installation choice recorded in the instance notes. ORDINARY and CPA behave identically and MAINTAINER differs only by its QA resources, so no code reads a `deployment_profile` setting (FSD 1.0 FU-9 names it a configuration item; nothing depends on it in R1a).

## 4. Findings

| # | Finding | Handling |
|---|---|---|
| WP01-F1 | R0 keeps the verbatim text of a text source (CSV) in `tfai_source_text`, unmasked, for parsing; it is also in the backup. This conflicts with NFR-020 (a) and FU-3 ("the original stays in Drive"). | **Deviation recorded by the Owner on 2026-12-17** (review finding WP01-REV-001, §4.1): NFR-020 is met only in part by WP-01; the verbatim text goes with the WP-03 parser over signed bytes (FSD 1.0 FU-3 item 4), and R1a cannot be accepted before WP-03 closes it. The leak scan skips only the verbatim original rows (§3.3 item 6), and the test asserts the seeds are there so the deviation stays visible |
| WP01-F2 | The production and QA Neon projects are in AWS US East 2 (Ohio); Neon offers this account no Canadian region. | Stated in the hosting documents; F-027 should be `OUTSIDE_CANADA` for this installation, which shows "CRA records arrangement required" until F-028 is recorded. Owner decision, not a builder one |
| WP01-F3 | The R0 Operator backup cannot run on Neon (ISSUE-0027, from WP-00). | Unchanged; WP-09a |

### 4.1 Independent review TFAI-RR-R1A-WP01-001 (partial)

ChatGPT reviewed head `a788acf` on 2026-12-17 from the repository text only: its sandbox could not resolve github.com, so every shell and database check of the review prompt is NOT_EXECUTED, and the review was not published on the pull request. The Owner passed its findings to the builder (one review round, no second review). The handling below is the builder's; it is not independently verified.

| Finding | Severity (reviewer) | Builder assessment | Handling |
|---|---|---|---|
| WP01-REV-001 | BLOCKING (NFR-020) | Valid. NFR-020 is a WP-01 requirement and FU-3 masks every text an import function writes; the verbatim CSV text in `tfai_source_text` (and in the backup) is not masked, and deferring it does not establish compliance. Masking that text in place is not possible: the R0 statement and ledger imports parse it later, and masking breaks the `YYYYMMDD` and `DD-MM-YYYY` date formats and integer amounts. The correction is the WP-03 parser over signed bytes (FSD 1.0 FU-3 item 4), which reads the bytes at parse time and keeps no original text | Owner decision 2026-12-17 (decision card in the project thread): recorded deviation, closed by WP-03 before R1a acceptance (§4 WP01-F1, §6). The leak scan exclusion is narrowed from the whole table to the verbatim original rows; a PDF's derived text is now seeded and scanned |
| WP01-REV-002 | MAJOR (potential; NFR-020) | Valid. The run pattern skipped a run right after `.` or `,` (`No.12345678`, `acct,12345678`) and could shorten a run to fit the amount rule (`1234 5678 9012.50` left `5678 9012`); a 16-digit card number with `.00` passed as an amount | Masking takes whole runs and masks them wherever they stand; the amount exception is limited to 8 to 12 digits (plain or space-grouped thousands) with one or two decimals (§3.3 item 1). `tfai_digit_runs` and the Python scan use the same rule; 13 planted vectors (`test_wp01_masking.py`) |
| WP01-REV-003 | MAJOR (potential; NFR-020, authorization) | Valid in part. The renamed R0 functions keep `tfai_app` EXECUTE because the wrappers run as the caller. They are not reachable as tools: the dispatcher runs only the function named in the `tfai_tool` catalogue, and no entry names a `tfai_r0_` function. A caller with direct SQL as `tfai_app` already holds INSERT on `tfai_exception` and `tfai_source_text`, so masking that depends on a wrapper cannot hold at that level. Two related gaps found while checking: the R0 match resolution wrote its reason and evidence unmasked, and a note sent as a JSON number skipped the wrapper's masking | Exception text is masked by table triggers for every writer (§3.3 item 3); the exception wrappers and their `tfai_r0_exception_*` functions are removed. `tfai_r0_statement_import` stays: it makes the same permission check and masks its lines itself, so a direct call bypasses only the last-four lookup. Test `test_exception_and_match_text_is_masked_by_the_tables_whatever_the_call_path` (catalogue, triggers, numeric note, match resolution, direct insert). The nine R0 settings functions renamed by `wp01_settings.sql` follow the same catalogue rule |

## 5. Requirement to test map

| Requirement | Tests |
|---|---|
| UI-017 | `test_wp01_field_rules.py` (6), `test_wp01_settings.py::test_every_settings_view_input_maps_to_one_r1a_rule_and_k3_agrees`, Worker node tests |
| SET-004, SET-005, SET-006, SET-008, GATE-006, NFR-017 | `test_wp01_settings.py` |
| SET-001 | `test_wp00_single_user.py`; `test_wp01_profiles.py` (guide; reactivation refused) |
| SET-012 | `test_wp00_single_user.py`; `test_wp01_settings.py` (100 companies, text scan) |
| CORE-015 | `test_wp01_settings.py` text scan (negative clause only) |
| SET-013, SET-014 | `test_wp01_cpa.py` |
| OPS-014 | `test_wp01_rendition.py`; `test_wp01_profiles.py` (README_DOCS) |
| NFR-020 | `test_wp01_masking.py` |
| NFR-013 | `test_wp01_no_self_delete.py`; `test_b20_export.py` (4) |
| NFR-015, OPS-010 | `test_wp01_profiles.py` |
| OPS-006 | `test_wp01_qa_script.py` (the QA script's refusals: MSYS2, unknown option, pooled URL, another database, a project without the QA markers; nothing created). The QA run itself is Owner-run (§8) |

## 6. Not executed in WP-01, with the packet that completes it

| Item | Status | Reason |
|---|---|---|
| CORE-015 batch approval clause | NOT_EXECUTED | Batch approval is GATE-004 (R1b); intake and extraction runs are WP-02/WP-03 |
| SET-005 SOURCE_VERIFIED from an extracted value | NOT_EXECUTED | WP-03 extraction records |
| NFR-020 PDF and image documents; BN15 field F-076; TFAI-BACKUP-3 backup | NOT_EXECUTED | WP-03; R1b; WP-09a |
| NFR-020 (a) and (b) for the verbatim text of a text source (`tfai_source_text`, and its copy in backups) | DEVIATION, recorded by the Owner on 2026-12-17; builder correction in WP-03 increment B (2026-12-19, `docs/design/TFAI_WP03_Build_Note.md` §1B, D-7): new text is stored masked, the leak scan now excludes nothing; independent review pending | WP-03 parser (WP01-F1, WP01-REV-001); R1a acceptance waits for the review |
| NFR-013 (3) after a company reset | NOT_EXECUTED | WP-09a |
| NFR-015 measured RPO and RTO | NOT_EXECUTED | WP-09b drill (R1b) |
| OPS-006 tester run through tools | NOT_EXECUTED | Needs a QA OAuth client and the independent tester; the QA environment run is Owner-run (`release/qa/README.md`) |
| OPS-014 real Drive write of the rendition | NOT_EXECUTED by the builder | Owner-run command (`tfai_settings_render`) |
| `log_parameter_max_length_on_error` on Neon | Read-only check on the QA project | §8 |

## 7. Changed R0 tests

| Test | Change |
|---|---|
| `test_b05_banking.py`, `test_b10_skills.py`, `test_h1_sources.py`, `test_h2_i1_custody.py` | Expected masked text follows masking v2 (`****` plus the last four digits); `test_h1_sources.py` also asserts an ISO date stays, and its kept amount is `150000000000.00` (12 integer digits) instead of `15000000000000.00`, which the amount rule of WP01-REV-002 masks |
| `test_b03_membership.py` | The WP-01 tables are tenant tables with forced row-level security; `tfai_field_rule` is global design data. T01-27: the reactivation command is refused while the harness's other accounts are active; the test re-enables the account through a direct harness update (since WP00-REV-001 the R0 SQL step refuses as well) and keeps its sign-in and revoked-membership checks |
| `test_b11_inventory.py`, `test_static_inventory.py` and others | New tools and commands registered; retired settings tools removed; descriptions without role wording |
| `test_b20_export.py` | Custody status test marked NFR-013 (4) |
| `test_wp00_release_evidence.py` | Release records carry `hosting` (NFR-015) |

## 8. QA environment

Per the Owner's instruction, the QA steps use the QA Neon project and the QA Worker only. The builder reads the QA project through the Neon connector (read-only checks such as `SHOW log_parameter_max_length_on_error`); the upgrade and Worker deployment of the commit run in the Owner's WSL with `release/qa/qa_run.sh <commit>` (README `release/qa/README.md`).

The Owner's first QA attempt of the WP-00 commit (2026-12-16 18:15 UTC) ran in MSYS2 UCRT64 and stopped at the precheck (`missing tool: psql`) before any connection. MSYS2 is not the WSL environment (Known issue KI-05), so `qa_run.sh` now stops at once with a message naming the Ubuntu-24.04 terminal when `uname -s` is MINGW, MSYS or CYGWIN, and the README adds `jq`, which the go-live tool list did not include.

The Owner's second attempt (Ubuntu terminal, 20:08 UTC) stopped at the guard with psql's `extra key/value separator "=" in URI query parameter: "channel_binding"`, before any change. Reproduced locally only by the same URL pasted twice into the hidden prompt (a quoted URL or a `psql ` prefix stops one step earlier with another message). The script now normalizes the pasted text (Console `psql '…'` line, quotes, a `NAME=` prefix, surrounding blanks), keeps only known URL parameters, and stops without connecting or printing the URL on a doubled paste or an unknown or malformed parameter (`tests/test_wp01_qa_script.py`).

## 9. Builder test results

Recorded in `evidence/r1a/wp01/` with the commit each run used.

| Run | Commit | Result | Use |
|---|---|---|---|
| `qa_dry_run_1.log` | c5e5283 | QA script dry run on the local cluster set up like the QA project (`--database-only`): GUARD, UPGRADE and INTERRUPT PASS | Builder dry run, not the QA run |
| `full_suite_c5e5283_tree_changed.log` | c5e5283 with a changed working tree | 1 failed, 883 passed, 5 skipped. The builder changed `tfai_account` and its tests while the run was in progress; `test_every_cited_id_exists_and_the_trace_file_is_current` read the changed test file | Not evidence for any commit: kept to show why the run was repeated |
| `full_suite_8cb7a9d.log` | 8cb7a9d | 1 failed, 884 passed, 5 skipped. `test_no_seeded_number_in_tables_log_output_or_the_decrypted_backup_and_identifiers_are_kept` read a random synthetic Drive file id in the backup manifest's binding list (`SYNcp…54086767`) as free text with an 8-digit run. The binding list is the key-less copy of identifier columns; the scan now skips it like the table columns, with a planted test | FAIL record (test defect, intermittent) |
| `full_suite_769a9fe.log` | 769a9fe | 886 passed, 5 skipped, 0 failed | PASS record, retest of the 8cb7a9d FAIL record |
| `checks_769a9fe.log` | 769a9fe | `id_consistency.py --pre-deployment R1a --work-packet WP-01`: FAIL (five rows without a reference, below); field rules up to date; ISSUE_LOG PASS | FAIL record |
| `full_suite_dee9e41.log` | **dee9e41** | **889 passed, 5 skipped, 0 failed** (skips: no Docker daemon 2, no throwaway-cluster binaries 3) | PASS record: the tested commit |
| `checks_dee9e41.log` | dee9e41 | ID_CONSISTENCY PASS (pre-deployment, WP-01); field rules up to date; ISSUE_LOG PASS (27) | PASS record, retest of the 769a9fe FAIL record |
| `qa_neon_log_settings.log` | 769a9fe | QA Neon project, read only: `log_parameter_max_length_on_error` 0, `log_statement` none, `log_min_error_statement` panic | PASS record (QA_NEON, SECURITY) |
| none | dee9e41 | QA Neon upgrade and interruption, QA Worker deployment | NOT_EXECUTED records; superseded by the run of 70ebd09 |
| `full_suite_2a74984.log` | 2a74984 | 890 passed, 5 skipped, 0 failed (pasted-URL handling and its tests) | PASS record |
| `full_suite_70ebd09.log` | **70ebd09** (merge of the WP-00 branch at 341dee8: the signed-out `/app` QA check and the Owner QA record of 3cf6a4c) | **890 passed, 5 skipped, 0 failed** | PASS record: the tested commit |
| `checks_70ebd09.log` | 70ebd09 | ID_CONSISTENCY PASS (pre-deployment, WP-01); field rules up to date; ISSUE_LOG PASS (27) | PASS record |
| none | 70ebd09 | QA Neon upgrade and interruption, QA Worker deployment | NOT_EXECUTED records; superseded by the Owner's run of 70ebd09 (next row) |
| `qa_run_owner_20261216T203737Z.log` | **70ebd09** | Owner-run `release/qa/qa_run.sh 70ebd09` (2026-12-16 20:37 UTC, WSL Ubuntu-24.04): UPGRADE_MIGRATION PASS, INTERRUPTION_RECOVERY PASS, QA_DEPLOYMENT PASS; all 26 checks true at schema head 6 | PASS records (QA_NEON, QA_WORKER); executor "Owner-run (Walter) with the builder's QA script; recorded by Claude (builder)"; not independent |
| `qa_neon_check_70ebd09.log` | 70ebd09 | Builder's read-only check of both QA databases: schema head 6, NORMAL, SYNTHETIC, OWNER only; the R0 profile is settings version 1 ACCEPTED (origin R0_PROFILE); 75 field rules; no temporary conversion policy or grant left; the removed settings_change tools absent; the upgrade database also holds version 2 PENDING_CONFIRMATION from the script's profile_set write check | PASS record |
| `ci_tests_beb1908_excerpt.log` | beb1908 (WP-09a branch, which holds this packet) | Automatic CI (`ci.yml`, not independent QA): 1 failed, 937 passed, 5 skipped. `test_no_seeded_number_in_tables_log_output_or_the_decrypted_backup_and_identifiers_are_kept` read the synthetic sign-in e-mail `owner-nfr20-8d7328-0392d3@synthetic.invalid` (random hex label and session suffix) in `auth_user` and in the backup's `db/auth_user.jsonl` as free text with the 8-digit run `7328-0392`; the second CI run of the same commit passed. The sign-in name (e-mail and username) is an account identifier, not business text: the run scan now skips it like the declared identifier fields, the seeded exact search still reads it; planted test added. Reproduced with digit-only synthetic tokens: only those two fields were hit | Finding (test defect, intermittent); no record (CI is not a recorded environment) |
| `full_suite_f1e8d95.log` | **f1e8d95** | **891 passed, 5 skipped, 0 failed** (skips: no Docker daemon 2, no throwaway-cluster binaries 3); the leak test also passed with digit-only synthetic tokens (builder repro); ID_CONSISTENCY PASS (pre-deployment, WP-01) | PASS record `EV-20261217T021406Z-4d210b` |
| `full_suite_7d83b31.log` | **7d83b31** (the corrections for review TFAI-RR-R1A-WP01-001, §4.1) | **895 passed, 2 skipped, 0 failed** (skips: no Docker daemon 2; the throwaway-cluster binaries are now on the builder's path, so those three tests ran); `checks_7d83b31.log`: ID_CONSISTENCY PASS (pre-deployment, WP-01), field rules up to date, ISSUE_LOG PASS (27) | PASS records `EV-20261217T151906Z-1c9872` (tests) and `EV-20261217T151906Z-713126` (checks): the tested commit. The Owner-run QA of `70ebd09` does not cover the masking changes (migration `sources/0007` changed in place); the QA script's UPGRADE phase applies it on the next run |
| `full_suite_d8c41f7.log` | d8c41f7 (`main` with the #54 corrections merged, §10) | 1 failed, 921 passed, 2 skipped (no Docker daemon). The failure, `test_wp01_masking::test_the_server_log_holds_no_seeded_number`, read an empty server log: after the container resume the local cluster was restarted with its log in another file than the one the test wrapper named in `TFAI_PG_LOG` | FAIL record `EV-20261217T183147Z-d12a44` (test environment) |
| `masking_retest_d8c41f7.log` | **d8c41f7** | The failed test by name with `TFAI_PG_LOG` naming the file the cluster writes: 1 passed. With the full run's 921, every test passes at `d8c41f7` | PASS record `EV-20261217T183147Z-825714`, retest of `-d12a44` |
| `checks_d8c41f7.log` | **d8c41f7** | ID_CONSISTENCY PASS (pre-deployment, WP-01, and the full trace); field rules up to date; ISSUE_LOG PASS (27); `tools/scope_guard.py` PASS | PASS record `EV-20261217T183147Z-82e86e` |
| `ci_tests_8972d55_excerpt.log` | 8972d55 (PR #57, `r1a/post-merge-records`) | Automatic CI (`ci.yml`, push event; not independent QA): 1 failed. `test_no_seeded_number_in_tables_log_output_or_the_decrypted_backup_and_identifiers_are_kept` read the seeded world's random synthetic company short code (F-012) `S25537620`, whose eight hex characters were all digits (about 2.3 % of runs), as a kept 8-digit run in `tfai_company_key`, `tfai_settings_version` and the backup; the pull_request run of the same commit passed. `short_code()` (`tests/test_wp01_settings.py`) now puts a letter in the middle (`S` + 4 hex + `X` + 4 hex: 32 random bits, within the F-012 pattern); the field stays in the scan; new test `test_the_synthetic_short_code_never_forms_a_digit_run_and_the_scan_still_reads_the_field` | Finding (test defect, intermittent); no record (CI is not a recorded environment) |
| `wp01_modules_fd8165a.log` | **fd8165a** | The four WP-01 modules that use the changed helper (settings, masking, CPA, rendition): **30 passed, 0 failed** | PASS record `EV-20261218T035422Z-1267e3` |
| `checks_fd8165a.log` | **fd8165a** | ID_CONSISTENCY PASS (pre-deployment WP-01 and WP-09a, full trace; NFR-020 row lists the new test); field rules up to date; ISSUE_LOG PASS (27); `tools/scope_guard.py` PASS | PASS record `EV-20261218T035416Z-f24c51` |

The PRE_DEPLOYMENT trace check at 769a9fe (`tools/id_consistency.py --pre-deployment R1a --work-packet WP-01`) found five WP-01 rows without a code or test reference: CORE-015, SET-001, NFR-013 and OPS-010 had tests but no code file citing them, and OPS-006 had no test. The citations now stand where each is implemented (`proposals/sql/wp01_settings.sql` header: CORE-015, SET-001, NFR-013 (a); `tfai_account`: SET-001; `ops/install_local.sh`: OPS-010) and `tests/test_wp01_qa_script.py` tests the QA script's refusals (OPS-006).

## 10. Merge of the WP-00 review corrections (#54)

The Owner merged #54 (review TFAI-RR-R1A-WP00-001 corrections) into `main` on 2026-12-17 (`287c524`); `main` is merged into this branch at `40e465e`.

| Item | Handling |
|---|---|
| Reactivation rule | Conflict in `tenancy/management/commands/tfai_account.py`. WP-01 had added an unlocked count of the other active accounts in the command (§1 row 9). The rule is now the database function's own (migration tenancy 0014, WP00-REV-001: every account row locked, another active account or another account's `ACTIVE` membership refused, nothing changed), so the command's check is removed as redundant. `tests/test_wp01_profiles.py` passes unchanged against the function's rule |
| T01-27 | Conflict in `tests/test_b03_membership.py`: main's harness step (a direct update) is kept, because the R0 SQL step now refuses the second account too |
| Closed scope guard | The three WP-01 Worker files (`field_check.js`, `field_rules.js`, `settings_view.js`) and the new imports and Settings links of `web.js` were reviewed from their derived surfaces (no outbound call, no read of the request path, no construct the analysis cannot follow) and pinned in `governance/TFAI_Scope_Guard.json` `worker_surface`. WP-01 adds no Python network capability and no Operator host, so `product_network` and the Operator egress allowlist are unchanged |
| Guard correction | The guard counted `form.addEventListener('change' / 'submit')` in `settings_view.js`, browser code the Worker serves as text, as Worker event handlers. A Worker registers a handler only on its global scope, by a bare call (`self` and `globalThis` are refused outside `egress.js`), so only a bare `addEventListener` now registers a handler; every call stays counted among the pinned watched names. New test `test_only_a_global_event_listener_is_a_worker_handler` |


## 11. Phase-end review TFAI-RR-R1A-PHASE-001 (the QA script, OPS-006)

Finding R1A-REV-003 (MAJOR) concerned `release/qa/qa_run.sh`: the QA project's owner URL, with its password, was an argument of psql and reached the release scripts in `TFAI_PG_ADMIN_URL`. Corrected at `36744f2`: the script takes `TFAI_QA_OWNER_URL` out of its environment before any program starts, splits the password off the pasted URL at once, and gives it only as `PGPASSWORD` in the environment of psql, its seed tool and the release scripts; R0's frozen install script, which gives psql the role passwords as `-v` switches, is checked byte for byte and replayed with `\getenv`. New test `tests/test_wp01_qa_script.py::test_no_program_the_qa_script_starts_gets_the_owner_password_as_an_argument`; the role-password step's test checks psql's arguments and `PGPASSWORD`. Dispositions of all four findings, the traced dry run and the residual risks: WP-09a build note §15.
