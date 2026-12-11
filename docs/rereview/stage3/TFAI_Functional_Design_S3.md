# TaxFinanceAI — Functional Design for R1 changes (Stage 3, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-FD-S3-001 |
| Revision | 0.3 PROPOSED (2026-12-11): findings S3R1-01…07 of TFAI-RR-S3-REV-001 processed; restore method replaced (owner-role restore, no replica mode); R0 backup module reused; Owner decision OD-043 (D-S3-01 = A) applied in §4 and §13 |
| Previous revisions | 0.2 (commit `28ff80b`, independently reviewed in TFAI-RR-S3-REV-001); 0.1 (commit `de64c98`) |
| Prepared by | Claude (builder), Stage 3 of the re-review |
| Status | **PROPOSED.** Documents and verification spikes only. No product code, schema migration, deployment or production change |
| Inputs | Architecture TFAI-ARCH-S2-001 rev 0.2 and ADR rev 0.2 (commit `6a906cc`); register rev 0.5 (R1 = 120 requirements); reviews TFAI-RR-S2-REV-001 and TFAI-RR-S3-REV-001; Owner directives to OD-042; R0 code at tag `v0.1.0-phase1` |
| Companion | `TFAI_Stage3_Feasibility_Results.md` rev 0.3 (V-01…V-15 results and evidence); `TFAI_ReReview_S3_REV001_Response.md` |

This document specifies **what changes from R0** for R1. Everything not named here stays as built and tested in R0 (W-01…W-13, H-2 custody, tool functions, Owner Gate, readback, exceptions, export, Operator backup/restore).

The findings are reviewer recommendations. The design choices below are the builder's response; they are not Owner approval. The one Owner question (D-S3-01) was decided by the Owner as OD-043 (§13), which amends the INT-015 acceptance criterion.

## 0. R0 mechanisms reused (correction to rev 0.2)

Rev 0.2 designed backup and restore without naming the R0 module that already does most of it. That was an omission in the builder's analysis. R1 reuses, and does not duplicate:

| R0 mechanism | Where | Reused by |
|---|---|---|
| Operator backup / verify / restore, format TFAI-BACKUP-2 (age-encrypted tar, manifest with schema fingerprint, sequences, source inventory, per-member SHA-256) | `operations/backup.py` (FC-10.01…10.03) | FU-7 manifest content and schema fingerprint definition; FU-8 restore steps |
| Backup fence `tfai_backup_lock_key()` (exclusive for backup, try-lock for restore) | `operations/backup.py`, SQL | FU-7, FU-8 |
| Restore quarantine: `tfai_instance` RESTORED_QUARANTINE with new epoch, `tfai_company_quarantine`, `tfai_restore_obligation`, audit `INSTANCE_RESTORED`, release sweep | `operations/backup.py`, `operations/sql/b19_quarantine.sql` | FU-8, unchanged |
| H-2 custody receipts, bindings, recovery observations and their predicates | R0 custody functions | FU-1, FU-2 (the agent path calls the same predicates as the WSL verifier path) |
| Task, run and checkpoint records; idempotency keys; approval bound to object version and hash; exceptions | R0 tool functions | FU-6 |

The R0 Operator CLI path (age, superuser or BYPASSRLS operator role) stays available for the Operator. Its restore uses `session_replication_role = replica`, which is not available on Neon (S3R1-01); FU-8 replaces that step for every R1 restore.

## 1. Functional units

| Unit | Purpose | Requirements | Architecture |
|---|---|---|---|
| FU-1 Agent registration and binding | Register the K4 agent of an installation, bind it to companies, revoke it | INT-016, SRC-009 | §4.1.1, AD-15 |
| FU-2 Automatic intake | Scheduled byte-proof intake from registered Inbox roots | INT-016, OPS-001, YIN-006 | §4.1, AD-02, AD-03 |
| FU-3 Extraction records | Per-value claims bound or unbound to receipts | INT-002, INT-015, CORE-007 | §4.2, AD-05 |
| FU-4 Settings file | One editing input, one authority | SET-001…SET-014, OD-029 | §4.6, AD-09 |
| FU-5 Fiscal periods and Yearly-Intake | Company fiscal periods, intake window, attribution | YIN-001…YIN-010 | §4.9 |
| FU-6 Task handoff | Durable task record, stale-write refusal, lazy time-out | AI-029…AI-032 | §4.7, AD-10, AD-11 |
| FU-7 Backup files | Nightly encrypted export set to Drive | OPS-009 | §4.4, AD-06, AD-07 |
| FU-8 Restore and drill | Complete restore into an isolated, release-migrated database; checks | OPS-003, NFR-006 | §4.5, AD-08 |
| FU-9 Deployment profiles | Ordinary, CPA, maintainer | OPS-006, OPS-010 | §7.1, AD-12 |
| FU-10 Mail (R2, outline only) | Message-level folder intake | EML-008, EML-011…EML-014 | §4.3, AD-04 |

## 2. FU-1 Agent registration and binding (S3R1-02)

**Actors:** Owner (or CPA) in the web app; K4.

1. The operator opens *Settings → Automation agent → Register*. K3 creates `tfai_agent(id, key, status=ACTIVE, backup_authority=false)` and returns a one-time registration code (agent id and key). The web app shows it once.
2. The operator pastes the code into the K4 setup function, which stores it in Script Properties.
3. The operator binds the agent to companies. One row per company: `tfai_agent_binding(agent, company, status ACTIVE|REVOKED, inbox_root, inbox_root_version, processed_root, processed_root_version)`. A binding can be revoked alone; *Revoke agent* revokes the agent and every binding.
4. Backup authority is a separate, installation-level grant (`backup_authority=true`), set only by the installation operator, never implied by company bindings (FU-7).

**Root registration.** A Drive folder id is registered as a root at most once per installation (unique), and no registered root may be an ancestor or descendant of another (CPA client roots are disjoint; an unassigned common parent is allowed but is not itself a root). K4 reports the parent chain of each root; K3 checks it against the chains of the other registered roots when a root is registered or changed. A root change increments its version.

**Canonical signed bytes.** The signature covers the exact bytes K4 sends, not a database re-serialization:

```
string_to_sign = "TFAI-AGENT-1\n" + method + "\n" + agent_id + "\n" + company_id_or_dash + "\n"
                 + ts + "\n" + nonce + "\n" + hex(SHA-256(body_bytes))
sig = hex(HMAC-SHA256(agent_key, UTF-8(string_to_sign)))
```

`method` is the tool name (for example `agent_source_register`); `ts` is integer Unix seconds as decimal text; `nonce` is 32 lower-case hex characters; `body_bytes` is the HTTP request body exactly as sent. K2 passes the body to K3 as text, unparsed; K3 computes the digest over that text before parsing it. The tool name and company in the envelope must equal the called tool and the company in the body.

**Check order** (first failure wins; every refusal is audited): `E-AGENT-MALFORMED` (any field NULL, empty, wrong format, body not valid JSON, method or company mismatch), `E-AGENT-UNKNOWN`, `E-AGENT-SIGNATURE`, `E-AGENT-STALE-REQUEST` (±5 min), `E-AGENT-REPLAY` (nonce unique per agent), `E-AGENT-REVOKED`, `E-AGENT-COMPANY` (no ACTIVE binding for that company), `E-ROOT-NOT-CURRENT` (the receipt names an Inbox **or** Processed root version that is not current). Every comparison is written NULL-safe (`IS DISTINCT FROM`, explicit NOT NULL checks), so a NULL cannot skip a refusal.

**Races.** The registration transaction reads the agent, the binding and both roots `FOR SHARE`; revoke and root change take `FOR UPDATE` on the same rows. A registration either commits before the revoke or root change, or waits and is then refused. Native row locks only.

**Agent tool set (complete):** `agent_roots`, `agent_source_register`, `agent_run_requests`, `agent_settings_import`, `agent_backup_begin`, `agent_backup_part`, `agent_backup_complete` (the three backup tools need `backup_authority`), `agent_report_exception`. In R2 add `agent_mail_cursor`, `agent_mail_register`. Nothing else is callable with an agent credential.

**Duplicate registration.** For an existing (company, Drive file id, head revision), K3 compares the stored receipt with the new one (SHA-256, MD5, size, Processed copy id, copy revision). Equal → `ALREADY_REGISTERED` (success). Different → `E-RECEIPT-CONFLICT`, nothing is overwritten, and a local exception is raised for that source.

**H-2 predicates.** `agent_source_register` calls the same R0 predicates as the WSL verifier path: the original's parent is the registered Inbox root, the copy's parent is the registered Processed root, M1 = M2 on id, revision, size, MD5, modified time and trashed state, and both own hashes equal. The receipt records `verifier_kind = APPS_SCRIPT` and the verifier version.

Spike: `stage3/db_probe/s3_probe.sql`, V-03 (7 cases) PASS at rev 0.2. The rev 0.2 spike checks the Inbox root version only and signs a PostgreSQL-normalized string; the rules above supersede it. Tests to add in implementation: malformed and NULL inputs for each field, wire-byte signature vectors computed in Apps Script and verified in K3, both root versions, per-binding revoke, revoke-during-register and root-change-during-register races, receipt conflict, overlapping and duplicate roots.

## 3. FU-2 Automatic intake (S3R1-02, S3R1-03)

**Trigger:** K4 every 15 minutes; earlier when `agent_run_requests` returns a request. Each run has a time budget of 4.5 minutes (the Apps Script limit is 6); a run stops taking new files when the budget is used and the next run continues.

**Per run:** take the `LockService` script lock or end; `agent_roots`; for each ACTIVE binding, list the direct children of its Inbox root; for each file not yet registered at its head revision:

| Step | Action | Failure handling |
|---|---|---|
| 1 | M1 metadata and parent chain (as R0 `metadata`, `Chains.of`) | Not found or forbidden → `agent_source_register` with reject reason `E-VERIFY-UNREADABLE` |
| 2 | Find an existing copy in the Processed root by Drive `appProperties` `tfai_src = <file id>`, `tfai_rev = <head revision>`; if none, make a server-side copy with those `appProperties` | If more than one copy matches: use the oldest, raise a local exception naming the others; never delete |
| 3 | Read the bytes of the Inbox file and of the copy; SHA-256 and MD5 of each; compare with Drive `md5Checksum` | Mismatch → receipt with reject reason |
| 4 | M2 metadata; M1 = M2 required | Changed during read → retry next run |
| 5 | `agent_source_register` with the receipt (`verifier_kind=APPS_SCRIPT`, both root versions, copy id and revision) | `ALREADY_REGISTERED` is success; `E-RECEIPT-CONFLICT` is a local exception |

Step 2 makes the copy mapping durable in Drive itself: an interruption between copy creation and registration leaves a copy that the next run finds by its `appProperties`, so no orphan or duplicate copy is created by a restart. V-05 must test interruption after step 2, during step 3, after step 5 with the response lost, and a retry of each.

**Hashing (Q3):** full own hashing of both byte streams stays the R1 default. The Drive SHA-256 shortcut is not adopted in R1.

**Outcome for the operator:** registered sources appear in the worklist and go to extraction without a confirmation step. Targeted confirmation is raised only for: unknown company (file in an unbound root), suspected duplicate (same SHA-256 as an existing source of the company under another file id), rejected receipt, receipt conflict, size over 20 MiB. Batch confirmation (INT-016) remains available as an optional action. An exception concerns one source only.

**How extraction starts (S3R1-03).** K4 runs unattended; the AI host (K1) does not. Registration puts each source on the worklist as `EXTRACTION_PENDING`. Extraction runs when an AI host session works the worklist: the operator opens a session and asks to process the Inbox, or a scheduled task of the AI host product runs, where the operator's plan offers one (not assumed). Interrupted extraction resumes from the worklist and the task checkpoint (FU-6). The automation limit is stated in the installation guide: intake is unattended; extraction is unattended only while an AI host session runs. No AI scheduler is added.

**Verifier-side text (Q2).** K4 records the byte proof only; CSV/TXT text may be decoded by K4 (strict UTF-8). Text and figures come from K1 through FU-3. The WSL verifier remains a recovery path. Drive OCR output is an aid, not evidence.

## 4. FU-3 Extraction records (S3R1-03)

`tfai_extraction_record(id, company, source_id, copy_file_id, copy_revision, observed_sha256, observed_md5, observed_revision, binding, method, method_version, state, created_by_task)` and `tfai_extracted_value(record_id, key, value, locator, validation, state)`.

**Binding.** K3 decides it; the host only reports what it read.

- The record must name a source of the caller's company (RLS) and that source's Processed copy (`copy_file_id` equal to the receipt's copy id). Any other file → refused.
- `BOUND` when `observed_sha256` equals the receipt's SHA-256 of that copy.
- Without an observed SHA-256: `BOUND` only when `observed_revision` equals the receipt's copy revision **and** `observed_md5`, if given, equals the receipt's MD5.
- Any contradiction (SHA-256 differs, revision of another file, MD5 differs) → `UNBOUND` with reason `CONFLICT`; missing metadata → `UNBOUND` with reason `UNKNOWN`. MD5 never overrides SHA-256 or revision.
- A binding says which bytes were read. It says nothing about the accuracy of the extracted values.

**Method.** Deterministic parser first where the format allows (CSV, XLSX, DOCX, PDF text layer): `method = PARSER`, `method_version` = parser and version. Otherwise `OCR` or `AI:<host>` with the host's version label. Every value has a `locator` (page and line, sheet and cell, or row number).

**States per value** (INT-015): `EXTRACTED` → `VALIDATED` (deterministic checks passed: totals, balance continuity, period, format) → `CONFIRMED` (operator), or `REJECTED`. A failed check leaves the value `EXTRACTED` with the failed check named, and raises a targeted confirmation.

**Use in proposals and workpapers (OD-043).** A proposal or workpaper line may reference a value that is `CONFIRMED`, or `VALIDATED` on a `BOUND` record whose method is `PARSER` (for example, a statement parsed by a deterministic parser whose balances reconcile). Values from `OCR` or `AI:<host>` extraction, or from `UNBOUND` records, must be `CONFIRMED` first. K3 enforces this when a line is written (`E-VALUE-UNCONFIRMED`). The Owner Gate still approves every consequential proposal with its values shown.

## 5. FU-4 Settings file (S3R1-04)

File `00-Settings/tfai-company.yaml` (CPA: `00-Settings/<client>/tfai-company.yaml`). Allowed keys only: `company`, `fiscal_year` (start, end, short or special periods), `intake_window` (start date), `designated_ledger`, `roots` (Inbox, Processed, Exports folder ids), `sources`, `mail_folders` (R2), `rules`, `labels`, `notes`. K4 parses it and calls `agent_settings_import(company, file_id, sha256, base_version, content)`.

**Validation before any state change:** unknown key → `REJECTED`; types and date formats; `company` equals the binding's company; `file_id` equals the settings file registered for that company at binding time; SHA-256 matches the content; dates and ranges consistent (fiscal periods per FU-5); roots exist and pass the root rules of FU-1. Secrets: values matching credential formats (private key blocks, OAuth tokens, `npg_…` and similar provider prefixes, connection strings with a password) → `REJECTED`. The allowed-key list is the main control; the pattern check is a second line.

**Impact classes:** *material* = `company`, `fiscal_year`, `intake_window`, `roots`, `designated_ledger`, `sources`, `rules`, `mail_folders`; *non-material* = `labels`, `notes`. A material change → `PENDING_CONFIRMATION`; the operator confirms that exact version (by its hash), and roots are re-validated at confirmation. Non-material only → `ACCEPTED`.

**First import:** accepted only from an agent whose binding to that company the operator has authorized, and always `PENDING_CONFIRMATION` (one confirmation at setup, showing every value). It never auto-accepts.

**Stale and conflicting imports:** `base_version` must equal the current version (accepted or pending); otherwise `E-SETTINGS-STALE` and nothing changes. A file whose hash equals an older, superseded version → `UNCHANGED_SUPERSEDED`, no reversion. At most one pending version per company; a new import replaces the pending one only when its `base_version` is that pending version.

Spike tests V-08 PASS at rev 0.2 (versioning, pending/accepted, basic credential rejection). Authorization, schema validation, staleness and concurrency are implementation tests.

## 6. FU-5 Fiscal periods and Yearly-Intake (S3R1-04)

- `tfai_fiscal_period(company, label, start, end, kind REGULAR|SHORT|SPECIAL, status OPEN|FINALIZED)`; month-end rule except SPECIAL; REGULAR at most one year; no overlap per company (exclusion constraint). Companies (CPA clients) have independent year-ends. Statutory reporting periods stay separate from the intake window (OD-039).
- `tfai_intake_run(company, period, retrieve_from, retrieve_to, mode)`; `retrieve_from` may be before the period start (YIN-010), without a fixed limit. Retrieval window and attribution are separate.
- Facts are attributed by their own date to the period that contains it; outside every period → `E-PERIOD-NONE` (local exception); a proposal uses facts of one period only (`E-CROSS-PERIOD`). Opening balances are kept as R0 records them.
- **Reruns and corrections:** a fact's key is (company, source SHA-256, locator). Same key and same content → no-op. Same key with a different amount, date or line mapping → `E-FACT-CONFLICT`: the existing fact is kept, a local exception names both versions, and a correction happens only through a superseding extraction record that the operator confirms. Nothing is silently discarded.
- A FINALIZED period refuses new or changed facts (`E-PERIOD-FINALIZED`).
- Every proposal id named in a request must exist and belong to the company and the period, or the request is refused.

Spike tests V-09 PASS at rev 0.2 (independent periods, historical window, exact retry, cross-period refusal). Conflict, finalized period and opening-balance cases are implementation tests.

## 7. FU-6 Task handoff (S3R1-06)

Reuse `tfai_task`, `tfai_task_run`, `tfai_task_checkpoint`. Add `generation` and AI-029 states (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), `host_label` (recorded, not proof), and the **pins**: period id, pinned source set (ids and SHA-256), Skill id and version, rule-pack version. `RUNNING` past its timeout reads as `TIMED_OUT` (view; no scheduler). Kept R0 tools: `task_create`, `task_get`, `task_list`, `task_run_start`, `task_run_result`, `task_switch_provider`; added: `task_checkpoint`, `task_cancel`, `task_restart` (new generation).

**Financial write check.** Every task-scoped financial write runs one transaction that checks together: task generation current; object `expected_version`; period OPEN and equal to the pin; each pinned source still registered with the pinned SHA-256; Skill and rule-pack versions equal to the pins. Any failure → `E-TASK-STALE` with the failing item, written to the audit log as `TASK_STALE_REJECTED`; nothing else changes.

**Reused, not rebuilt:** R0 idempotency keys; approval bound to object version and hash; exceptions. An ambiguous external outcome (AI-031) is an exception on that operation; actions that reference it are refused until it is resolved; other tasks continue. Grants: task tools stay company-scoped through R0 authorization.

Spike tests V-07 PASS at rev 0.2 (checkpoint CAS and lazy timeout only). The combined write check, cancel/restart, stale-rejection audit and quarantine are implementation tests.

## 8. FU-7 Backup files (S3R1-05)

**Authority.** Backup is an installation function. Only an agent with `backup_authority` may call `agent_backup_*`; company bindings never grant it. The database side runs as a dedicated role `tfai_backup`: LOGIN, NOSUPERUSER, BYPASSRLS, member of `pg_read_all_data` only, created with SQL by the Neon project owner role (checked on the QA project, `results/V-10_neon_owner_method.md`). K2 holds its connection secret and uses it only for the backup tools. The backup functions are owned by `tfai_backup`, have `search_path = pg_catalog, pg_temp`, and `EXECUTE` is granted to no other role. The public key is registered once by the operator (`tfai_backup_key`, fingerprint and encryption subkey id shown); the agent cannot choose a key.

**Scope.** Every table of the release schema except `django_session` (as R0), all columns.

**Materialize (`agent_backup_begin`).** One function call, one transaction at REPEATABLE READ: take the R0 backup fence; for each table, read rows in primary-key keyset batches (`tfai_bk.part`: bounded rows per batch, ordered by primary key, each row `to_jsonb` on one line); encrypt each batch with `pgp_pub_encrypt_bytea` under the registered key; store `(set_id, table, part_no, rows, plain_sha256, cipher)` in `tfai_backup_part` (owned by `tfai_backup`, no other grants). No whole-table aggregate. Then write the set row with its manifest. Sequence values are read after the table reads, so they are high-water marks (≥ every id in the set), not `max(id)`.

**Manifest (portable).** Format `TFAI-BACKUP-3`: set id, created at, snapshot, release and software commit, `schema_sha256` (R0 definition), catalog fingerprints (policies, table ACL and RLS flags, triggers, constraints, functions), key fingerprint and subkey id, sequences, R0 source inventory, and per table the row count and the ordered list of parts with file name, rows, plaintext SHA-256 and ciphertext SHA-256. Everything a restore needs is in the Drive folder; nothing is read from the database's transient tables.

**Upload (`agent_backup_part`, `agent_backup_complete`).** K4 writes each part to `TFAI-Backups/<set_id>/` as `<set_id>.<table>.<part>.pgp`, re-reads it and checks the ciphertext SHA-256. On restart K4 lists the folder, re-checks existing files against the manifest and uploads only what is missing. When every part is verified, K4 writes `<set_id>.manifest.json` and then `<set_id>.COMPLETE` (holding the manifest SHA-256); the marker is written last and is the durable completion mark. `agent_backup_complete` checks the reported hashes against the set row, marks the set `COMPLETE` and deletes the transient parts. Set ids are UUIDs and never reused; files are never overwritten.

**States and retention.** `MATERIALIZED → COMPLETE → RESTORE_VERIFIED` (after a successful drill restore of that set). Retention per Architecture §4.4, and pruning never removes the newest `COMPLETE` set or the newest `RESTORE_VERIFIED` set.

**Decryptability.** A key-id check only shows which key a part is addressed to. Decryptability is proven only by decrypting: every drill decrypts every part of the set it restores, and the set becomes `RESTORE_VERIFIED` only then.

**Residual risk (kept, documented).** Backup files and originals are in the same Google account; an attacker with write access to that Drive can replace a whole set consistently. Accepted under OD-042; no extra infrastructure.

Builder evidence: `db_probe/restore_probe_v2.py` exercises the batch function, the reader role, file output, manifest and marker (V-10 v2, §9). V-14 on Neon: whole-table aggregate of 300,000 rows ran out of memory at 0.25 CU; batches of 5,000 rows succeeded.

## 9. FU-8 Restore and drill (S3R1-01, S3R1-05)

**Target.** A fresh, isolated database installed with the release named in the manifest (`install_local.sh` / `manage.py migrate --database operator`), in a separate Neon project or a new database without outbound credentials. Never a branch of production (it would not be empty) and never a template copy.

**Inputs.** The Drive set folder and the private key, nothing else. The restore operator decrypts offline (gpg).

**Restore role.** The release table owner (`tfai_migrator`): NOSUPERUSER, NOBYPASSRLS. No replica mode, no superuser, no BYPASSRLS, no change to production privileges.

**Procedure.**
1. Require exactly one `COMPLETE` marker; manifest SHA-256 equals the marker; every part's ciphertext SHA-256, decryption, plaintext SHA-256 and row count equal the manifest. Any failure → refuse before touching the database.
2. One transaction as the table owner: R0 fence `pg_try_advisory_xact_lock(tfai_backup_lock_key())`; table list and `schema_sha256` equal the manifest; catalog fingerprints equal the manifest.
3. `ALTER TABLE … NO FORCE ROW LEVEL SECURITY` on every forced table (only for this transaction). Then the emptiness check (no users, no companies); under forced RLS the owner would see no rows, so the check must come after this step.
4. `DISABLE TRIGGER USER` on every table with user triggers (owner right; FK system triggers are untouched). Record each trigger's enabled state.
5. Record and drop every foreign key; `TRUNCATE` all tables (removes migration seed rows).
6. Load each table from its parts (`jsonb_populate_recordset`, generated columns excluded).
7. Re-add every foreign key with its recorded definition: PostgreSQL validates every row, so referential integrity is checked explicitly, including self-references.
8. Re-enable each trigger in its recorded state; `setval` each sequence from the manifest.
9. R0 restore steps, unchanged: instance `RESTORED_QUARANTINE` with new epoch and backup id, every company quarantined, restore obligations, audit `INSTANCE_RESTORED`.
10. `SET CONSTRAINTS ALL IMMEDIATE`; `FORCE ROW LEVEL SECURITY` on the recorded tables; commit. Any error rolls the whole transaction back and the target is unchanged.

**Verification (reader role).** Per table and per part, plaintext hashes recomputed on the target equal the manifest (tables written by step 9 are checked by their expected deltas); sequences equal the manifest except those of tables written by step 9; catalog fingerprints equal; every FK validated; no user trigger disabled; RLS forced on the same tables; the owner sees no rows under forced RLS; instance in `RESTORED_QUARANTINE`; a second restore is refused. Then the OPS-003 business checks through the R0 quarantine release sweep: source references and SHA-256 of originals, lineage, company isolation, revalidation of current authorizations, approvals bound to versions, quarantine of failures, duplicate-free intake replay, no external side effect (the target has no outbound credentials and quarantined companies refuse consequential tools).

**Builder evidence (V-10 v2, PASS, 2026-12-11).** Local PostgreSQL 17.12; source = the R0 test database (97 tables, 1,646 synthetic rows); target = fresh release install. Export as `tfai_s3_backup` (NOSUPERUSER, BYPASSRLS, read-only) in 73 parts of at most 50 rows while 183 concurrent writes changed the source; the set held exactly the snapshot rows. Restore as `tfai_migrator` (NOSUPERUSER, NOBYPASSRLS, cannot set `session_replication_role`): 1,646 rows, 207 FKs re-validated, 97 triggers restored, 61 forced-RLS tables restored; 93/93 unchanged tables hash-equal per part; catalog fingerprints equal in all five categories. Five negative cases refused with the target unchanged: no marker, edited manifest, tampered ciphertext, orphan FK in a self-consistent set, second restore. The same owner method was run on Neon in a scratch schema (`results/V-10_neon_owner_method.md`). Builder evidence only; ChatGPT's independent drill (OD-040) is pending and S2R1-03 stays OPEN.

**Independent drill surface.** For ChatGPT: the probe script, a reproducible fixture step (fresh release install as source, R0 suite or a fixture loader to populate it, fresh install as target) and a disposable test key generated per run. Setup and the test steps are separate functions. Open item OI-S3-05: provide the same surface on the Neon QA project (release-migrated source and target databases), so the drill can run without a local PostgreSQL server.

## 10. FU-9 Deployment profiles

Configuration item `deployment_profile = ORDINARY | CPA | MAINTAINER`. Ordinary and CPA keep one persistent database. Only MAINTAINER provisions K9 (a separate Neon QA project and a second Worker). A temporary isolated restore target is created only for a drill or a real restore. Installation documentation has one path per profile. A Neon project `tfai-stage3-qa-synthetic` was created for Stage 3 as the maintainer QA database (synthetic only).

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

## 13. Owner decision D-S3-01 (decided: OD-043)

**Question.** INT-016 says extraction and validation run without approval and only uncertain or failed items go to the operator; INT-015's acceptance criterion said no proposal or workpaper line may reference an unconfirmed value (S3R1-03).

**Decision (Owner, 2026-12-11 22:13 UTC, option A, recorded as OD-043).** A value produced by a deterministic parser from a BOUND record that passed automatic validation (for example, the statement balance reconciles) is used directly; OCR or AI extracted values and values from UNBOUND records need confirmation; the Owner Gate still approves every consequential proposal. The INT-015 acceptance criterion in the register is amended accordingly (register rev 0.5 row INT-015; directive register rev 0.6 §3.8). Applied in §4.
