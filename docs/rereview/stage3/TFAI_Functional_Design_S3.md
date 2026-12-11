# TaxFinanceAI — Functional Design for R1 changes (Stage 3, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-FD-S3-001 |
| Revision | 0.2 PROPOSED (2026-12-11): FU-3 binding by content hash after V-06 |
| Prepared by | Claude (builder), Stage 3 of the re-review |
| Status | **PROPOSED.** Documents and verification spikes only. No product code, schema migration, deployment or production change |
| Inputs | Architecture TFAI-ARCH-S2-001 rev 0.2 and ADR rev 0.2 (commit `6a906cc`); register rev 0.5 (R1 = 120 requirements); review TFAI-RR-S2-REV-001; Owner directives to OD-042; R0 code at tag `v0.1.0-phase1` |
| Companion | `TFAI_Stage3_Feasibility_Results.md` (V-01…V-15 results and evidence) |

This document specifies **what changes from R0** for R1. Everything not named here stays as built and tested in R0 (W-01…W-13, H-2 custody, tool functions, Owner Gate, readback, exceptions, export).

## 1. Functional units

| Unit | Purpose | Requirements | Architecture |
|---|---|---|---|
| FU-1 Agent registration and binding | Register the K4 agent of an installation, bind it to companies, revoke it | INT-016, SRC-009 | §4.1.1, AD-15 |
| FU-2 Automatic intake | Scheduled byte-proof intake from registered Inbox roots | INT-016, OPS-001, YIN-006 | §4.1, AD-02, AD-03 |
| FU-3 Extraction records | Claims bound or unbound to receipts | INT-002, INT-015, CORE-007 | §4.2, AD-05 |
| FU-4 Settings file | One editing input, one authority | SET-001…SET-014, OD-029 | §4.6, AD-09 |
| FU-5 Fiscal periods and Yearly-Intake | Company fiscal periods, intake window, attribution | YIN-001…YIN-010 | §4.9 |
| FU-6 Task handoff | Durable task record, stale-write refusal, lazy time-out | AI-029…AI-032 | §4.7, AD-10, AD-11 |
| FU-7 Backup files | Nightly encrypted export set to Drive | OPS-009 | §4.4, AD-06, AD-07 |
| FU-8 Restore and drill | Complete restore into an isolated database; checks | OPS-003, NFR-006 | §4.5, AD-08 |
| FU-9 Deployment profiles | Ordinary, CPA, maintainer | OPS-006, OPS-010 | §7.1, AD-12 |
| FU-10 Mail (R2, outline only) | Message-level folder intake | EML-008, EML-011…EML-014 | §4.3, AD-04 |

## 2. FU-1 Agent registration and binding

**Actors:** Owner (or CPA) in the web app; K4.

1. The operator opens *Settings → Automation agent → Register*. K3 creates `tfai_agent(id, key, status=ACTIVE)` and returns a one-time registration code containing the agent id and key. The web app shows it once.
2. The operator pastes the code into the K4 setup function, which stores it in Script Properties.
3. The operator binds the agent to companies (*all my companies* or a selection). One row per company in `tfai_agent_binding`.
4. *Revoke* sets `status=REVOKED`; every later call fails with `E-AGENT-REVOKED`. *Re-register* issues a new agent and key.

**Agent call envelope** (every `agent_*` tool through K2): `agent_id`, `ts`, `nonce`, `sig = HMAC-SHA256(key, ts|nonce|body)`, `body`. K3 checks in this order and refuses with the first failing code: `E-AGENT-UNKNOWN`, `E-AGENT-SIGNATURE`, `E-AGENT-STALE-REQUEST` (±5 min), `E-AGENT-REPLAY` (unique nonce), `E-AGENT-REVOKED`, `E-AGENT-COMPANY`, `E-ROOT-NOT-CURRENT`.

**Agent tool set (complete):** `agent_roots` (registered roots and versions of bound companies), `agent_source_register`, `agent_run_requests` (pending "run now"), `agent_settings_import`, `agent_backup_begin`, `agent_backup_chunk`, `agent_backup_complete`, `agent_report_exception`. In R2 add `agent_mail_cursor`, `agent_mail_register`. Nothing else is callable with an agent credential.

Spike: `stage3/db_probe/s3_probe.sql` (`agent_source_register`), tests V-03 (7 cases) PASS.

## 3. FU-2 Automatic intake

**Trigger:** K4 every 15 minutes; earlier when `agent_run_requests` returns a request.

**Per run:** take `LockService` script lock or end; `agent_roots`; for each bound company, list files in the Inbox root (direct children; for a CPA the client subfolder is that company's root); for each file not yet registered at its head revision:

| Step | Action | Failure handling |
|---|---|---|
| 1 | M1 metadata and parent chain (as R0 `metadata`, `Chains.of`) | Not found or forbidden → `agent_source_register` with reject reason `E-VERIFY-UNREADABLE` |
| 2 | Server-side copy into the Processed root, remembered by (file id, head revision) so a restart reuses it | Retry next run |
| 3 | Read bytes of Inbox file and copy; SHA-256 and MD5; compare with Drive `md5Checksum` | Mismatch → receipt with reject reason |
| 4 | M2 metadata; M1 = M2 required | Changed during read → retry next run |
| 5 | `agent_source_register` with the receipt (`verifier_kind=APPS_SCRIPT`, root versions) | `ALREADY_REGISTERED` is success |

**Outcome for the operator:** registered sources appear in the worklist and go to extraction without a confirmation step. Targeted confirmation is raised only for: unknown company (file in an unbound root), suspected duplicate (same SHA-256 as an existing source of the company under another file id), rejected receipt, size over 20 MiB. Batch confirmation (INT-016) remains available as an optional action. An exception concerns one source only.

**Difference from R0 that needs a decision in implementation:** the R0 verifier also extracts a text layer locally (strict UTF-8 for CSV/TXT, `pypdf` for PDF) and stores it with the receipt. Apps Script has no PDF text library. FU-2 therefore records the **byte proof only**; text and figures come from FU-3 (AI host, bound to the receipt). CSV/TXT text can still be produced by K4 (UTF-8 decode is native). Drive's OCR conversion is measured by the probe as an optional aid; it is not evidence.

## 4. FU-3 Extraction records

`tfai_extraction_record(source_id, drive_file_id, observed_sha256, observed_md5, observed_revision, binding, method, fields jsonb, lines jsonb, confidence, state)`.

- `binding = BOUND` when the SHA-256 of the bytes the host read (`observed_sha256`; the Claude Drive connector can download bytes, V-06) equals the custody receipt of the source's Processed copy, or, where a connector exposes them instead, `observed_md5` or `observed_revision` match; otherwise `UNBOUND`.
- `state`: `DRAFT` → `CONFIRMED` (operator) or `SUPERSEDED`. For a BOUND record whose validation passes (totals, balance continuity, period), confirmation is not required for draft production; for UNBOUND, the specific values used by a consequential action are shown for confirmation.
- The host tool call `extraction_record` must name the source id; K3 refuses a source of another company (RLS).

## 5. FU-4 Settings file

File `00-Settings/tfai-company.yaml` (CPA: `00-Settings/<client>/tfai-company.yaml`). Keys: `company`, `fiscal_year` (start, end, short or special periods), `intake_window` (start date), `designated_ledger`, `roots` (Inbox, Processed, Exports folder ids), `sources`, `mail_folders` (R2), `rules`. K4 parses YAML (a small parser in the script, or the file is JSON-compatible YAML; decided in implementation) and calls `agent_settings_import(company, sha256, content)`.

States and rules as spiked: identical hash → `UNCHANGED`; credential-like content → `REJECTED`; first version or only non-material changes → `ACCEPTED`; a change to `fiscal_year`, `roots`, `mail_folders` or `designated_ledger` → `PENDING_CONFIRMATION`, previous version stays in force until the operator confirms. One ACCEPTED and at most one PENDING per company (partial unique indexes). Spike tests V-08 PASS.

## 6. FU-5 Fiscal periods and Yearly-Intake

- `tfai_fiscal_period(company, label, start, end, kind REGULAR|SHORT|SPECIAL)`; month-end rule except SPECIAL; REGULAR at most one year; no overlap per company (exclusion constraint). Different companies (CPA clients) have independent year-ends.
- `tfai_intake_run(company, period, retrieve_from, retrieve_to, mode)`; `retrieve_from` may be before the period start (YIN-010), without a fixed limit.
- Facts are attributed by their own date to the period that contains it; a fact outside every period is refused (`E-PERIOD-NONE`) and becomes a local exception; a proposal may use facts of one period only (`E-CROSS-PERIOD`). Re-runs are idempotent on (company, source SHA-256, line).
- Responsibilities per step: Architecture §4.9. Spike tests V-09 PASS.

## 7. FU-6 Task handoff

Reuse `tfai_task`, `tfai_task_run`, `tfai_task_checkpoint`. Add `version` (if absent), AI-029 states, `host_label` (recorded, not proof). Every task-scoped write carries `expected_version`; mismatch → `E-TASK-STALE`. `RUNNING` past its timeout reads as `TIMED_OUT` (view; no scheduler). Existing R0 tools `task_create`, `task_get`, `task_list`, `task_run_start`, `task_run_result`, `task_switch_provider` are kept; added: `task_checkpoint`, `task_cancel`, `task_restart`. Spike tests V-07 PASS.

## 8. FU-7 Backup files

1. `agent_backup_begin` (nightly): one transaction at REPEATABLE READ; for each table in scope, rows serialized **in keyset batches** (5,000 rows per batch in the spike) to JSON, each batch encrypted with the Owner's public key and stored as an immutable chunk; manifest (set id, snapshot time, schema version, release, key fingerprint, per table rows and content hash, per chunk SHA-256). Whole-table serialization ran out of memory on Neon 0.25 CU at 300,000 rows (V-14); batching is mandatory.
2. `agent_backup_chunk(set, seq)` returns one ciphertext chunk; K4 writes it to `TFAI-Backups/<date>/`, re-reads, checks SHA-256.
3. `agent_backup_complete(set, written hashes)`: K3 checks every hash and `pgp_key_id` of every chunk against the registered key, marks the set `VERIFIED`, deletes the transient chunks.
4. Retention per Architecture §4.4; the newest restore-verified set is never pruned.
5. The export runs as a SECURITY DEFINER function owned by a role with BYPASSRLS (Neon `neondb_owner` has it); no tool can read the chunk table.

## 9. FU-8 Restore and drill

Restore procedure (used by the release drill and, with Owner authorization, for production): create an isolated Neon branch or project with no outbound credentials → apply the schema of the release named in the manifest → decrypt chunks with the private key → load with triggers not re-fired (`session_replication_role = replica`) inside one transaction → reset sequences → verify. Verification: per-table row counts and content hashes equal the manifest; RLS still forced on every table; then the OPS-003 business checks (source references and SHA-256 of originals, lineage, company isolation, revalidation of current authorizations, approvals bound to versions, quarantine of failures, duplicate-free intake replay).

Builder spike on the R0 test database (99 tables, 28,241 synthetic rows): consistent set under 10,686 concurrent writes, keys checked, full restore, 0 mismatches, 61 forced-RLS tables preserved (V-10 builder PASS). The OPS-003 business checks are specified here and not yet automated; ChatGPT's independent execution (OD-040) is pending.

## 10. FU-9 Deployment profiles

Configuration item `deployment_profile = ORDINARY | CPA | MAINTAINER`. Only MAINTAINER provisions K9 (a separate Neon project and a second Worker). Installation documentation has one path per profile. A Neon project `tfai-stage3-qa-synthetic` was created for Stage 3 as the maintainer QA database (synthetic only).

## 11. FU-10 Mail (R2 outline)

Gmail API `users.messages.list(labelIds=[mapped])`, history id cursor per label; Graph `mailFolders/{id}/messages/delta` per folder, `deltaLink` cursor, full resync on expiry; registration unique on provider message id; Client folder routing by mapping with local exception. Specified fully when R2 is authorized; V-13 stays NOT_EXECUTED until then.

## 12. Acceptance mapping

| Unit | Verification | Acceptance scenarios (inventory) |
|---|---|---|
| FU-1, FU-2 | V-01…V-05 | Intake scenarios of R1 in `TFAI_Acceptance_Scenario_Inventory.csv` |
| FU-3 | V-06 | Extraction scenarios |
| FU-4 | V-08 | Settings scenarios |
| FU-5 | V-09 | Yearly-Intake scenarios |
| FU-6 | V-07 | AI handoff scenarios |
| FU-7, FU-8 | V-10, V-14 | Backup and restore scenarios |
| FU-9 | V-11 | Deployment scenarios |
