# TaxFinanceAI — Functional Design for R1 changes (Stage 3, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-FD-S3-001 |
| Revision | 0.5 (2026-12-12): Owner directives OD-046…OD-051 and reviewer findings S3R3-01…04 of the final Stage 3 review TFAI-RR-S3-REV-003 applied: §3 on-demand intake (OD-046), §7 simplified task control (OD-050, S3R3-02), §8 staging ownership (S3R3-01), §2/§4 tool catalogue (S3R3-04), §14 classical dark theme and company logo (OD-047), §15 AI-maintained instruction file (OD-048, S3R3-03), new §16 FU-13 issue log (OD-049) and §17 FU-14 AI-run testing (OD-051). Rev 0.4: S3R2-01…04, OD-044, OD-045. Rev 0.3: S3R1-01…07, owner-role restore, OD-043 |
| Previous revisions | 0.4 (commit `e02ecdf`, reviewed in TFAI-RR-S3-REV-003: ACCEPT_WITH_OWNER_DIRECTIVES_AND_REQUIRED_CORRECTIONS, final round); 0.3 (commit `aa6f9a7`, TFAI-RR-S3-REV-002: CHANGES_REQUIRED); 0.2 (commit `28ff80b`, TFAI-RR-S3-REV-001); 0.1 (commit `de64c98`) |
| Prepared by | Claude (builder), Stage 3 of the re-review |
| Status | **STAGE 3 DESIGN REVIEW CLOSED by Owner direction** (TFAI-RR-S3-REV-003 §5: final round, no REV-004). Rev 0.5 applies that round's Owner directives and narrow findings and is the R1 functional design baseline; it was not re-reviewed, by the Owner's direction. Design only: no product code, migration, deployment or production change. R1 coding needs the Owner's coding authorization |
| Inputs | Architecture TFAI-ARCH-S2-001 rev 0.2 and ADR rev 0.2 (commit `6a906cc`); register (401 rows, R1 = 126 requirements, after UI-014…UI-016, AI-033, OPS-011 and OPS-012 were added for OD-044…OD-051); reviews TFAI-RR-S2-REV-001 and TFAI-RR-S3-REV-001…003; Owner directives to OD-051; R0 code at tag `v0.1.0-phase1` |
| Companion | `TFAI_Stage3_Feasibility_Results.md` rev 0.4 (V-01…V-17 results and evidence); `TFAI_ReReview_S3_REV001_Response.md`; `TFAI_ReReview_S3_REV002_Response.md`; `TFAI_ReReview_S3_REV003_Response.md` |

This document specifies **what changes from R0** for R1. Everything not named here stays as built and tested in R0 (W-01…W-13, H-2 custody, tool functions, Owner Gate, readback, exceptions, export, Operator backup/restore).

The findings are reviewer recommendations. The design choices below are the builder's response; they are not Owner approval. Owner decisions and directives are marked as such: OD-043 (§13) amends the INT-015 acceptance criterion; OD-044 and OD-045 (Owner, 2026-12-11 23:10 UTC) add FU-11 and FU-12; OD-046…OD-051 (recorded in TFAI-RR-S3-REV-003) amend FU-2, FU-6, FU-11, FU-12 and add FU-13 and FU-14.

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
| FU-2 On-demand intake | Byte-proof intake from registered Inbox roots when requested (OD-046) | INT-016, OPS-001, YIN-006 | §4.1, AD-02, AD-03 |
| FU-3 Extraction records | Per-value claims bound or unbound to receipts; trusted parser path | INT-002, INT-015, CORE-007, OD-043 | §4.2, AD-05 |
| FU-4 Settings file | One editing input, one authority | SET-001…SET-014, OD-029 | §4.6, AD-09 |
| FU-5 Fiscal periods and Yearly-Intake | Company fiscal periods, intake window, attribution | YIN-001…YIN-010 | §4.9 |
| FU-6 Task handoff | Durable task record, stale-write refusal, lazy time-out | AI-029…AI-032 | §4.7, AD-10, AD-11 |
| FU-7 Backup files | Nightly encrypted export set to Drive | OPS-009 | §4.4, AD-06, AD-07 |
| FU-8 Restore and drill | Complete restore into an isolated, release-migrated database; checks | OPS-003, NFR-006 | §4.5, AD-08 |
| FU-9 Deployment profiles | Ordinary, CPA, maintainer | OPS-006, OPS-010 | §7.1, AD-12 |
| FU-10 Mail (R2, outline only) | Message-level folder intake | EML-008, EML-011…EML-014 | §4.3, AD-04 |
| FU-11 PWA interface (OD-044, OD-047) | Installable app, classical European dark theme, company logo, touch-first humane interaction | UI-001, UI-011…UI-016 | AD-13, AD-17 |
| FU-12 Dynamic AI instruction file (OD-045, OD-048) | AI-maintained run-time instructions and temporary corrections, absorbed at the next release | AI-033, AI-023 | AD-18 |
| FU-13 Issue log (OD-049) | Engineering workflow: AI-managed issue log in GitHub Issues and the Engineering Knowledge Base | OPS-011 | AD-20 |
| FU-14 AI-run testing and maintenance (OD-051) | Engineering workflow: who tests, what is kept, when the Owner is involved | OPS-012, OPS-003 | — |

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

**Agent tool set (complete, rev 0.5):** `agent_roots`, `agent_run_requests` (pending intake requests, FU-2), `agent_source_register`, `agent_parse_source` (signed bytes for the K3 parser, FU-3), `agent_settings_import`, `agent_instructions_import` (FU-12), `agent_branding_import` (logo, FU-11), `agent_backup_begin`, `agent_backup_part`, `agent_backup_complete` (the three backup tools need `backup_authority`), `agent_report_exception`. In R2 add `agent_mail_cursor`, `agent_mail_register`. Nothing else is callable with an agent credential. Operator and AI-host tools added in R1 for these units: `intake_request` (FU-2), `instructions_get` (FU-12); everything else is the R0 catalogue. Tests cover every listed tool with an agent credential, a company-only agent and an operator session.

**Duplicate registration.** For an existing (company, Drive file id, head revision), K3 compares the stored receipt with the new one (SHA-256, MD5, size, Processed copy id, copy revision). Equal → `ALREADY_REGISTERED` (success). Different → `E-RECEIPT-CONFLICT`, nothing is overwritten, and a local exception is raised for that source.

**H-2 predicates.** `agent_source_register` calls the same R0 predicates as the WSL verifier path: the original's parent is the registered Inbox root, the copy's parent is the registered Processed root, M1 = M2 on id, revision, size, MD5, modified time and trashed state, and both own hashes equal. The receipt records `verifier_kind = APPS_SCRIPT` and the verifier version.

Spike: `stage3/db_probe/s3_probe.sql`, V-03 (7 cases) PASS at rev 0.2. The rev 0.2 spike checks the Inbox root version only and signs a PostgreSQL-normalized string; the rules above supersede it. Tests to add in implementation: malformed and NULL inputs for each field, wire-byte signature vectors computed in Apps Script and verified in K3, both root versions, per-binding revoke, revoke-during-register and root-change-during-register races, receipt conflict, overlapping and duplicate roots.

## 3. FU-2 Automatic intake (S3R1-02, S3R1-03)

**Trigger (rev 0.5, OD-046: on demand).** Intake runs only when requested. Entry points: the AI chat (Claude or ChatGPT calls `intake_request(company_id, scope)`), the web app's *Process Inbox* button, *Upload and process* after the operator has put files into the Inbox (through the Drive app or the AI host's Drive connector; R1 does not upload through the Worker, which holds no Google token, AD-05), and Yearly-Intake for a company, fiscal period and history window (FU-5). Each call writes an intake request row in K3 (company, scope, requester, time; idempotent per open request) and then wakes K4:

1. K3 (through K2) sends one signed HTTPS `POST` to the K4 Apps Script web-app URL registered for the installation (deployed *execute as me*). The body carries only the agent id, a timestamp, a nonce and an HMAC under the agent key; no file data and no instruction. The script verifies it, creates a one-off time-driven trigger that fires within about a minute, and returns at once, so the Worker never waits for the run.
2. The triggered run calls `agent_run_requests`, processes exactly the requested scopes, reports progress, and deletes its one-off trigger. A forged or replayed wake-up can at most cause a run that finds no request.
3. If the wake-up fails (script not deployed, quota), the request stays pending, the web app and the AI chat show it, and the operator can run the script's *Process now* menu item; nothing is lost.

Periodic Inbox scanning is a setting, OFF by default (when ON, at most hourly, and the run exits at once when no request and no new file exists). No frequent empty polling. The daily backup trigger (FU-7) is unchanged. Each run has a time budget of 4.5 minutes (the Apps Script limit is 6); a run stops taking new files when the budget is used and wakes itself once more for the rest. Platform limits to document and verify (V-18): one-off trigger delay and the 20-triggers-per-script limit, simultaneous executions, web-app quotas and daily trigger runtime on a consumer account.

**Per run:** take the `LockService` script lock or end; `agent_run_requests`; `agent_roots`; for each ACTIVE binding in the requested scope, list the direct children of its Inbox root; for each file not yet registered at its head revision:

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

**Method (rev 0.4, S3R2-01: who may establish it).** `method`, `method_version` and the value states are written only by K3 functions; a caller never supplies them, and a request that names a method or a state is refused (`E-METHOD-NOT-CALLER`).

- **PARSER path.** A deterministic parser is part of the release: `tfai_parser(id, version, format, code_sha256, status)` rows are installed by the release migration, never by a host or an agent. The parser runs **inside K3** (database function, as R0 already parses ledger CSV exports with `tfai_csv_mapping`). Its input is the file bytes delivered over the signed agent channel by `agent_parse_source(company, source_id, copy_file_id, copy_revision, bytes_base64)` after the receipt of that copy (K4 sends it in the same intake run, for registered CSV/text sources): K3 computes the SHA-256 of the bytes itself and runs the parser only if it equals the receipt's SHA-256 of the Processed copy; otherwise `E-PARSER-BYTES`. The record gets `binding = BOUND`, `method = PARSER`, `method_version = <parser id>@<version>`, both written by K3. R1 parser formats: CSV and plain-text exports (bank, card, investment and ledger CSV with a registered mapping), up to 5 MiB. Every other format (PDF, images, XLSX, DOCX) is extracted by the AI host and is `AI:<host>` or `OCR`.
- **Host path.** Values submitted by an AI host session (OAuth, MCP tools) are always recorded as `AI:<host>` (or `OCR` when the host says so); the host label is recorded, not trusted. A host cannot obtain `PARSER` by reporting a matching hash: a matching hash shows which bytes the host claims to have read, not that a registered parser produced the values. Where the bytes cannot reach K3 (connector or size limit), the record stays on the host path and needs confirmation (OD-043 unchanged).
- Every value has a `locator` (page and line, sheet and cell, or row number).

**States per value** (INT-015): `EXTRACTED` → `VALIDATED` (deterministic checks passed: totals, balance continuity, period, format) → `CONFIRMED` (operator), or `REJECTED`. A failed check leaves the value `EXTRACTED` with the failed check named, and raises a targeted confirmation.

- `VALIDATED` is set only by the K3 validation function, in the transaction that writes the values, from the values as stored (for a statement: opening balance + sum of lines = closing balance, every line date inside the statement period, continuity with the previous statement of the account). The validation result records the check set version and the hash of the values it checked.
- Values are immutable. A correction is a new superseding extraction record (FU-5 rule); the old values become `SUPERSEDED`. A confirmation is bound to the value's record id, record version and value hash, so any change makes it void; `REJECTED` and `SUPERSEDED` values are never usable.
- The application roles have no `UPDATE` on `method`, `method_version`, `binding`, `state` or the value columns; state changes go through the K3 functions only.

**Use in proposals and workpapers (OD-043).** A proposal or workpaper line may reference a value that is `CONFIRMED`, or `VALIDATED` on a `BOUND` record whose method is `PARSER` (for example, a statement parsed by a deterministic parser whose balances reconcile). Values from `OCR` or `AI:<host>` extraction, or from `UNBOUND` records, must be `CONFIRMED` first. K3 enforces this when a line is written (`E-VALUE-UNCONFIRMED`). The Owner Gate still approves every consequential proposal with its values shown.

**Enforcement at every entry point (S3R2-01).** One database predicate `tfai_value_usable(value_id)` (CONFIRMED and not void, or VALIDATED + BOUND + PARSER and not superseded; never REJECTED) is checked by a trigger on every table that references an extracted value: proposal lines, workpaper lines, statement balances used in reconciliation and balance calculation (INT-015), and report inputs. A path that writes those tables directly, without the tool function, meets the same trigger. Tests to add in implementation: a host submitting `method = PARSER` or `state = VALIDATED` (refused); bytes whose SHA-256 differs from the receipt (refused); a parser run on another file's revision (refused); a value altered after validation (confirmation and validation void); a failed check (value stays EXTRACTED, line refused); a direct insert into a line table bypassing the tool (refused by the trigger); a REJECTED value (refused).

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

Reuse `tfai_task`, `tfai_task_run`, `tfai_task_checkpoint`. Add AI-029 states (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), `host_label` (recorded, not proof), and the **pins**: period id, pinned source set (ids and SHA-256), Skill id and version, rule-pack version. `RUNNING` past its timeout reads as `TIMED_OUT` (view; no scheduler). Kept R0 tools: `task_create`, `task_get`, `task_list`, `task_run_start`, `task_run_result`, `task_switch_provider`; added: `task_checkpoint`, `task_cancel`, `task_restart` (new generation).

**Task write control (rev 0.5, OD-050 and S3R3-02: simplified).** The rev 0.4 run/generation/run-binding layer is withdrawn. What remains reuses R0 records and native transactions only:

1. **Task record.** `tfai_task` keeps id, company, state (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), a **current task version**, the checkpoint, the pins, an optional deadline and the recorded host label. There is no generation number, no run binding and no host identity check beyond the R0 authorization of the caller (native AI account and company grant).
2. **Every write carries the object version.** As in R0, each financial write names the `expected_version` of the object it changes; a stale version is refused. This alone stops a stale result from overwriting a current record, whether or not a task is involved.
3. **Task-associated writes carry the task version.** An object created under a task records its task id. A write to such an object, or a write that names a task, must carry that task's current version. In one transaction: lock the task row (`SELECT … FOR UPDATE`, an ordinary row lock); then check the state is OPEN or RUNNING, the deadline (if set) has not passed (checked after the lock was obtained), the task version equals the one sent, the period and pins still hold, and the object version; write; increase the task version and store the checkpoint. Any failure → `E-TASK-STALE`, audited as `TASK_STALE_REJECTED`.
4. **Omitted context gives no authority (S3R3-02).** A write to a task-associated object whose task is OPEN or RUNNING without the task version is refused (`E-TASK-CONTEXT-REQUIRED`), so a cancelled or superseded host session cannot get around the check by leaving the task out. After the task is CANCELLED, TIMED_OUT or DONE, its objects are ordinary records: further writes are ordinary authorized operations and are still bound to the object version (point 2), so an old result with an old object version is refused.
5. **Switch, cancel, restart, retry.** Switching host (`task_switch_provider`), cancelling, restarting or retrying updates the state and checkpoint and increases the task version in one transaction under the same row lock; results computed against the earlier version are refused.
6. **Ordinary operations.** Web-app operations (UI-012) and MCP calls outside a task need no task wrapper; they keep R0 authorization, object versions, idempotency and the Owner Gate.

No identity service, lock manager, redundant generation control, scheduler or workflow engine.

**Reused, not rebuilt:** R0 idempotency keys; approval bound to object version and hash; exceptions. An ambiguous external outcome (AI-031) is an exception on that operation; actions that reference it are refused until it is resolved; other tasks continue. Grants: task tools stay company-scoped through R0 authorization.

Spike tests V-07 PASS at rev 0.2 (checkpoint CAS and lazy timeout only). Implementation tests: a stale result after a host switch (old task version) refused; cancel and retry against a concurrent write (both orders); a write to a task-associated object of a RUNNING task without task context refused; a write after the deadline when the lock was waited for; a write to an object of a cancelled task with an old object version refused; changed pins; an ordinary web-app operation and an ordinary MCP operation with no task succeed.

## 8. FU-7 Backup files (S3R1-05)

**Authority.** Backup is an installation function. Only an agent with `backup_authority` may call `agent_backup_*`; company bindings never grant it, and a company-only agent is refused on all three tools (`E-AGENT-NO-BACKUP-AUTHORITY`). `agent_backup_begin`, each `agent_backup_part` and `agent_backup_complete` re-check, in their own transaction, that the agent is ACTIVE and holds `backup_authority` (agent row `FOR SHARE`; revocation takes `FOR UPDATE` and marks every open set of that agent `ABANDONED`). `agent_backup_part` returns parts only of a set that this installation grant created and that is `MATERIALIZED`.

**Database privileges (rev 0.4, S3R2-02).** Read-only for business data, narrowly scoped write for staging:

| Object | `tfai_backup` privilege |
|---|---|
| Role attributes | LOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, BYPASSRLS; member of `pg_read_all_data` only; owns no object |
| Application tables (schema `public`) | Read only through `pg_read_all_data`; no INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES or TRIGGER |
| Application functions | None. R0 already revokes EXECUTE from PUBLIC on every application function; measured on a fresh release install: 351 functions (101 SECURITY DEFINER), 0 executable by the backup role (`results/V-10_owner_restore_builder_v3.json`, `reader_boundary`). An install check in R1 fails if any application function becomes executable by PUBLIC or `tfai_backup` |
| Staging schema `tfai_bk` (owned by the release owner `tfai_migrator`) | USAGE; SELECT, INSERT, DELETE on `tfai_bk.backup_part`; SELECT, INSERT and UPDATE of the state column on `tfai_bk.backup_set`; EXECUTE on the `tfai_bk` functions only |
| `tfai_bk` functions | SECURITY INVOKER, owned by `tfai_migrator`, `search_path = pg_catalog, pg_temp`. Fixed arguments: a table name is accepted only if it is in the release table list read from the catalog; the key is read from the registered `tfai_backup_key` row, never passed in; no argument is executed as SQL |
| Databases | CONNECT on the installation database only; one installation per Neon project |

K2 holds the `tfai_backup` connection string as its own secret, used only by the module that serves the three backup tools; every other tool and the web API run as `tfai_app` (implementation test: the other handlers cannot reach that secret). The public key is registered once by the operator (`tfai_backup_key`, fingerprint and encryption subkey id shown); the agent cannot choose a key.

**Scope.** Every table of the release schema (`public`) except `django_session` (as R0). The `tfai_bk` staging and set-management tables are not exported, so a set never contains earlier ciphertext. Credential-bearing columns listed in the release's credential inventory (for example the agent HMAC key) are exported as NULL and named in the manifest (`redacted_columns`); after a restore every agent is REVOKED and must be registered again, and no secret in a restored target can produce an outbound effect. Password hashes of web users are kept (they are needed to sign in and are not usable as outbound credentials). The restore check treats redacted columns as expected differences.

**Materialize (`agent_backup_begin`).** One function call, one transaction at REPEATABLE READ: take the R0 backup fence; for each table, read rows in primary-key keyset batches (`tfai_bk.part`: bounded rows per batch, ordered by primary key, each row `to_jsonb` on one line); encrypt each batch with `pgp_pub_encrypt_bytea` under the registered key; store `(set_id, table, part_no, rows, plain_sha256, cipher)` in `tfai_bk.backup_part` (owned by `tfai_migrator`; the backup role has only the staging privileges in the table above). No whole-table aggregate. Then write the set row (`tfai_bk.backup_set`) with its manifest. Sequence values are read after the table reads, so they are high-water marks (≥ every id in the set), not `max(id)`.

**Manifest (portable).** Format `TFAI-BACKUP-3`, validated against a strict JSON schema (no unknown keys): set id, created at, snapshot, release and software commit, `schema_sha256` (R0 definition), catalog fingerprints (policies, table ACL and RLS flags, triggers, constraints, functions), key fingerprint and subkey id, sequences (last value, is_called, increment), `redacted_columns`, R0 source inventory, and per table the row count and the ordered list of parts with file name, rows, plaintext SHA-256 and ciphertext SHA-256. Consistency rules checked before restore: the marker names this set id and the manifest SHA-256; file names are unique and each equals `<set_id>.<table>.<part>.pgp`; part numbers per table run from 0 without gaps or duplicates; the sum of part rows equals the table count; no file in the folder is outside the manifest except the manifest and marker. Everything a restore needs is in the Drive folder; nothing is read from the database's transient tables.

**Upload (`agent_backup_part`, `agent_backup_complete`).** K4 writes each part to `TFAI-Backups/<set_id>/` as `<set_id>.<table>.<part>.pgp`, re-reads it and checks the ciphertext SHA-256. On restart K4 lists the folder, re-checks existing files against the manifest and uploads only what is missing. When every part is verified, K4 writes `<set_id>.manifest.json` and then `<set_id>.COMPLETE` (holding the manifest SHA-256); the marker is written last and is the durable completion mark. `agent_backup_complete` checks the reported hashes against the set row, marks the set `COMPLETE` and deletes the transient parts. Set ids are UUIDs and never reused; files are never overwritten.

**States and retention.** `MATERIALIZED → COMPLETE → RESTORE_VERIFIED` (after a successful drill restore of that set). Retention per Architecture §4.4, and pruning never removes the newest `COMPLETE` set or the newest `RESTORE_VERIFIED` set.

**Decryptability.** A key-id check only shows which key a part is addressed to. Decryptability is proven only by decrypting: every drill decrypts every part of the set it restores, and the set becomes `RESTORE_VERIFIED` only then.

**Residual risk (kept, documented).** Backup files and originals are in the same Google account. Hashes and the completion marker detect damage and partial replacement; they do **not** authenticate a set against someone with write access to that Drive who replaces every file consistently, and the parts are encrypted to a public key, so anyone can produce a well-formed set. The design does not claim cryptographic authenticity of a set or independent recovery evidence. Accepted under OD-042; no extra infrastructure.

Builder evidence: `db_probe/restore_probe_v3.py` exercises the batch function, the reader role and its effective grants, file output, manifest and marker (V-10 v3, §9). It writes parts to local files from one read-only transaction; it does **not** exercise the proposed server-side materialize, upload, resume and complete tools. V-14 on Neon: whole-table aggregate of 300,000 rows ran out of memory at 0.25 CU; batches of 5,000 rows succeeded; this shows batching works, not full materialization of a large installation under free-tier limits. Implementation tests: bounded memory and time per call on 0.25 CU with the largest expected installation; upload interrupted and resumed; wrong key registered; a missing part, a duplicated part and an extra file; a stale grant (revoked between begin and part, and between part and complete); a failure after the COMPLETE marker was written but before `agent_backup_complete`; a company-only agent calling each backup tool; an attempt by the backup role to write an application table or read another set's parts through the tools.

## 9. FU-8 Restore and drill (S3R1-01, S3R1-05)

**Target.** A fresh, isolated database installed with the release named in the manifest (`install_local.sh` / `manage.py migrate --database operator`), in a separate Neon project or a new database without outbound credentials. Never a branch of production (it would not be empty) and never a template copy.

**Inputs.** The Drive set folder and the private key, nothing else. The restore operator decrypts offline (gpg).

**Restore role.** The release table owner (`tfai_migrator`): NOSUPERUSER, NOBYPASSRLS. No replica mode, no superuser, no BYPASSRLS, no change to production privileges.

**Procedure.**
1. Require exactly one `COMPLETE` marker; manifest SHA-256 equals the marker; every part's ciphertext SHA-256, decryption, plaintext SHA-256 and row count equal the manifest. Any failure → refuse before touching the database.
2. One transaction as the table owner: R0 fence `pg_try_advisory_xact_lock(tfai_backup_lock_key())`; table list and `schema_sha256` equal the manifest; catalog fingerprints equal the manifest.
3. `ALTER TABLE … NO FORCE ROW LEVEL SECURITY` on every forced table (only for this transaction). Then the emptiness check (no users, no companies); under forced RLS the owner would see no rows, so the check must come after this step.
4. `DISABLE TRIGGER USER` on every table with user triggers (owner right; FK system triggers are untouched). Record each trigger's enabled state.
5. Record and drop every foreign key; `TRUNCATE` all tables (removes migration seed rows). Then restore every sequence with `ALTER SEQUENCE … RESTART WITH <next value from the manifest>` (rev 0.4, S3R2-03). This is done before any row is loaded and before any statement of the transaction can call `nextval()`: a restart is rolled back with the transaction, and later `nextval()` calls in the same transaction (the audit insert of step 9) act on the restarted state and roll back too. `setval()` is not used, because its effect is not rolled back (PostgreSQL 17 manual, *Sequence Manipulation Functions*).
6. Load each table from its parts (`jsonb_populate_recordset`, generated columns excluded).
7. Re-add every foreign key with its recorded definition: PostgreSQL validates every row, so referential integrity is checked explicitly, including self-references.
8. Re-enable each trigger in its recorded state.
9. R0 restore steps, unchanged: instance `RESTORED_QUARANTINE` with new epoch and backup id, every company quarantined, restore obligations, audit `INSTANCE_RESTORED`.
10. `SET CONSTRAINTS ALL IMMEDIATE`; `FORCE ROW LEVEL SECURITY` on the recorded tables; commit.

**Failed restore (S3R2-03).** Any error rolls the transaction back. The builder test shows the target state is then unchanged (rows, sequences, catalog), but the design does not rely on that: a target on which a restore failed is recorded as `FAILED`, is not used, and is dropped and recreated from the release before any retry. The target is always a fresh, isolated, release-installed database with no outbound credentials, created for this restore only; never production and never a production branch.

**Verification (reader role).** Per table and per part, plaintext hashes recomputed on the target equal the manifest (tables written by step 9 are checked by their expected deltas); sequences equal the manifest by next value, except those of tables written by step 9; catalog fingerprints equal; every FK validated; no user trigger disabled; RLS forced on the same tables; the owner sees no rows under forced RLS; instance in `RESTORED_QUARANTINE`; a second restore is refused. Then the OPS-003 business checks through the R0 quarantine release sweep: source references and SHA-256 of originals, lineage, company isolation, revalidation of current authorizations, approvals bound to versions, quarantine of failures, duplicate-free intake replay, no external side effect (the target has no outbound credentials and quarantined companies refuse consequential tools).

**Builder evidence (V-10 v3, PASS, 2026-12-11, rev 0.4).** `db_probe/restore_probe_v3.py`, `results/V-10_owner_restore_builder_v3.json`. Source = the R0 B-19 restore fixture database (13 synthetic companies, 15 proposals pending posting or verification, 97 tables, 1,707 rows at the run); target = fresh release install. Sequences restored by `ALTER SEQUENCE … RESTART` and compared by next value: equal except the audit sequence advanced by the R0 restore event. The target-state comparison now covers per-table row content hashes, every sequence, and catalog fingerprints (ACL/RLS flags, triggers with enabled state, constraints with validation state, policies, functions). Seven negative cases, each refused with the full target state unchanged: N1…N5 as in v2, plus N6 a failure forced right after the sequence restart and N7 a failure forced after the R0 quarantine steps just before commit. Nonzero restore obligations: 11 `POSTING_SEARCH` and 4 `READBACK` created, 13 companies quarantined, and a new decision on a quarantined company is refused by the R0 guard (`E-QUAR-FROZEN`). Reader role: 0 of 98 tables writable, 0 of 351 application functions executable, write attempts refused. Two earlier v3 runs reported FAIL because of defects in the probe's own checks (a wrong column name in the reader write attempt, and a guard check run as a role without the trigger's EXECUTE grant); both were fixed in the probe and the run repeated on a newly installed target. Not exercised by the builder: the R0 company release sweep (it needs a post-restore ledger snapshot), source/approval/authorization revalidation and duplicate-free replay at business level; these remain for the independent drill and the implementation.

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
| FU-2 (on demand) | V-18 | Intake scenarios; INT-016 criterion |
| FU-11 | V-16 | AT-024 (views and operations without AI), UI-013…UI-016 criteria |
| FU-12 | V-17 | AT-019, AT-028 (instruction-like content), AI-033 criterion |
| FU-13, FU-14 | Release records | OPS-011, OPS-012 criteria |

## 13. Owner decision D-S3-01 (decided: OD-043)

**Question.** INT-016 says extraction and validation run without approval and only uncertain or failed items go to the operator; INT-015's acceptance criterion said no proposal or workpaper line may reference an unconfirmed value (S3R1-03).

**Decision (Owner, 2026-12-11 22:13 UTC, option A, recorded as OD-043).** A value produced by a deterministic parser from a BOUND record that passed automatic validation (for example, the statement balance reconciles) is used directly; OCR or AI extracted values and values from UNBOUND records need confirmation; the Owner Gate still approves every consequential proposal. The INT-015 acceptance criterion in the register is amended accordingly (register rev 0.5 row INT-015; directive register rev 0.6 §3.8). Applied in §4.

## 14. FU-11 PWA interface (Owner directive OD-044)

**Directive.** The web interface is an installable PWA with an artistic, multi-colour design, touch operation and humane interaction (OD-044, 2026-12-11 23:10 UTC), amended by OD-047: the primary appearance is a refined classical European dark theme, with the company logo shown prominently. It amends UI-013 (PWA was optional) and adds UI-014, UI-015 and UI-016.

**App and PWA (AD-13, AD-17).** The R1 web app (UI-011 views, UI-012 operations) is a static single-page app served as Worker static assets, with a web app manifest (name, maskable icons, theme and background colours, `display: standalone`) and a service worker. The service worker caches only the versioned app shell (HTML, CSS, scripts, icons, fonts); every API call is network-only and no financial data is written to the Cache API, IndexedDB or local storage. Sign-out clears the caches. Offline, the app opens and says that data needs a connection. Each view shows when its data was loaded. The app works the same in a browser tab without installing.

**Visual design system (UI-014).**

| Element | Rule |
|---|---|
| Palette (OD-047) | One token stylesheet. Primary theme: classical European dark: deep navy or walnut grounds, antique gold or brass accents for primary actions and rules, muted green and burgundy among the state colours, ivory text; the colours are design suggestions, refined with the Owner on the prototype. Semantic tokens for every record state (draft, pending approval, approved, posted, filed, paid, reconciled, exception, rejected) |
| Meaning | Colour never carries meaning alone: every state has a text label and an icon; draft output keeps its watermark (UI-010) |
| Themes | Dark is primary; an optional accessible light theme (parchment ground, the same accents) may follow the device setting |
| Contrast | WCAG 2.2 level AA for text and controls, checked automatically on every view in both themes |
| Typography and character | Classical serif for headings; a legible sans-serif for body text and tabular figures for amounts; fine gold rules, framed cards, restrained ornament; motion is short and respects reduced-motion settings |
| Change | A later look change edits tokens only, not each view |

**Touch and humane interaction (UI-015).**

| Element | Rule |
|---|---|
| Layout | Phone: bottom navigation (Worklist, Inbox, Approvals, Records, More) within thumb reach; tablet and desktop: side navigation; one primary action per screen |
| Targets | At least 44 × 44 CSS pixels with spacing; no function depends on hover |
| Gestures | Pull to refresh; swipe only for non-consequential actions (open, defer, mark as read), each with Undo |
| Consequential decisions | Approve, reject or request changes on a proposal, and confirm an extraction value, always open a confirmation view that shows the amounts, period, evidence links and what will happen, and need a tap on a labelled button. A swipe, long-press or double-tap never records such a decision. The Owner Gate rules of R0 are unchanged |
| Language | Plain-language messages for every error code (what happened, what to do next), designed empty, loading and error states, visible progress for intake batches and tasks |
| Accessibility | Keyboard use, screen-reader labels, text scaling to 200 % without loss |

**Company logo (UI-016, OD-047).** The settings file (FU-4) names a logo file in `00-Settings/` for the installation and, in a CPA installation, one per client company. K4 imports it with `agent_branding_import` (PNG, JPEG or WebP only, at most 512 KiB, SHA-256 recorded; SVG refused). K3 stores it company-scoped; the web app loads it through an authorized, company-checked URL with a strict content security policy. The header shows the logo and name of the company in view; switching client switches the logo; without a configured logo the default TaxFinanceAI mark is shown. The installable app icon (web app manifest) is per installation: the installation logo if configured, else the default. The reference customer's real logo is a configuration asset supplied by the Owner; it is never hard-coded or committed; repository examples and the prototype use a synthetic placeholder.

**Prototype before build.** Before UI implementation the builder produces a clickable prototype of the main screens (worklist, approval with its confirmation view, record view, company switch; phone and desktop; dark theme first) with a synthetic placeholder logo for the Owner to look at; the Owner's comments go into the design tokens and layouts. No cost: static assets on the existing Worker.

**Verification V-16.** Installation on a phone and a desktop browser; the UI-013…UI-016 criteria; automated contrast check in the dark (and any light) theme; company switching and logo scoping; a negative test that no gesture records a decision; a check that no financial data remains in device storage after sign-out.

## 15. FU-12 Dynamic AI instruction file (Owner directives OD-045, OD-048)

**Directive.** A separate resource file that can be changed at any time carries added or changed AI instructions and temporary corrections of errors, loaded at run time; its entries are absorbed into the product at the next release (OD-045, 2026-12-11 23:10 UTC). Reading chosen: the file instructs the AI host (Claude or ChatGPT) when it works with TaxFinanceAI through the connector; it is product configuration, not a change to the development process. OD-048 makes the AI responsible for maintaining it: it identifies repeated issues, adds or refines temporary guidance, consolidates duplicates, retires obsolete entries and keeps history, without per-edit Owner approval; the Owner keeps authority over material scope, financial rules and authorization.

**File.** `00-Settings/tfai-instructions.yaml` in the installation's Settings folder (one editing input, as FU-4). Allowed structure only:

```yaml
format: TFAI-INSTRUCTIONS-1
entries:
  - id: INS-0001            # unique, never reused
    scope: installation     # installation | company:<company id> | tool:<tool name> | skill:<skill id>
    added: 2026-12-12
    reason: "why the entry exists (error seen, new need)"
    origin: AI_MAINTENANCE  # AI_MAINTENANCE | OWNER
    issue_ref: ISSUE-0001   # issue log entry (FU-13), required for AI_MAINTENANCE
    absorb_by: R2           # release in which it should be absorbed
    status: ACTIVE          # ACTIVE | RETIRED
    text: |
      The instruction or correction, in plain language.
```

**Import.** K4 sees a change (as for the settings file) and calls `agent_instructions_import(file_id, sha256, base_version, content)`. K3 checks: the file id is the registered instructions file; allowed keys only; ids unique; company scopes are bound companies; size limits (64 KiB per file, 4 KiB per entry); the credential pattern check of FU-4; `base_version` current (`E-INSTRUCTIONS-STALE` otherwise). An accepted file becomes a new version with its hash, the time and the importing agent; there is no confirmation step, because the file grants no authority (below). Audit event `INSTRUCTIONS_UPDATED` lists the entries added, changed or retired. **Who edits (OD-048).** The AI host edits the file through its Drive connector as routine maintenance, without per-edit Owner approval; the Owner may edit it too. Each AI edit names its issue in `issue_ref`. Every version is kept with its author and hash, and the audit event shows each change, so the Owner can review afterwards and revert by editing the file. Directives found inside financial documents or emails are untrusted evidence and are never copied into the file; the fixed release instructions say so, and V-17 tests it with a document that asks for an edit. A need that would change material scope, a financial rule or an authorization is not written as an entry: it goes to the Owner as a rule or scope change.

**Delivery to the AI host.** Three ways, because hosts differ:

1. MCP `initialize`: the server instructions are the fixed release text followed by the ACTIVE installation-scope entries of the current version, with its version number.
2. MCP resource `tfai://instructions/current` (with company sections) through the `resources` capability.
3. Tool `instructions_get(company_id?)` for hosts that do not show server instructions or resources to the model.

Retrieval is scoped (S3R3-03): installation and tool or Skill entries to any authorized caller of the installation; company entries only to callers authorized for that company, through the same R0 authorization as other company data; historical pinned versions are returned under the same rule (a task's pinned version only to callers authorized for the task's company). `worklist` and `task_run_start` return the current `instructions_version` and say when it differs from the task's pinned version.

**Limits on what the file can do.** The fixed release text states that the instruction file adds working guidance and cannot change authority. Server-side controls are enforced whatever the file says: authorization and RLS, the Owner Gate, deterministic validation, the extraction-use rule (OD-043), the task write fence (FU-6). An entry that asks the AI to skip a confirmation, read another company or send something externally has no effect on what the tools allow. Document text never enters the file automatically (documents and emails remain untrusted input).

**Versions and tasks.** `task_run_start` pins the instructions version (AI-023); a running task keeps its version, a new run or restart takes the current one. All versions stay readable for audit.

**Absorption at release (the "next version" part of OD-045).** The release checklist lists every ACTIVE entry. Each gets a recorded disposition: `ABSORBED` (with where: Skill, rule pack, code or fixed instructions, and the release), `KEPT` (stays dynamic, reason) or `DROPPED`. Entries whose `absorb_by` is at or before the release being prepared are flagged. After the release the operator retires absorbed entries in the file. The disposition list is part of the release record.

**Verification V-17.** On the QA Worker: an AI-made edit is served at the next session start with its version on Claude and on ChatGPT (whether each host shows server instructions and resources is recorded per host; the tool path is the fallback); a running task keeps its pinned version; a negative test, in both hosts, that an entry instructing a forbidden action changes no tool outcome; a caller of one company cannot retrieve another company's entries or pinned versions; a synthetic document containing an instruction to change the file does not lead to an edit; a file with a credential pattern or an unknown key is rejected; the release disposition list is produced.

## 16. FU-13 Issue log (Owner directive OD-049)

An engineering workflow, not a product module. Issues are GitHub Issues in this repository; the index is `Engineering_Knowledge/06-Known_Issues/Issue_Log.md` in the Engineering Knowledge Base. That knowledge base exists on branch `docs/engineering-knowledge-20261203`, which is not merged; the index is created at that location when the first R1 work packet starts, and the existing R0 usage-issue records are carried into it. Fields per issue: stable id (`ISSUE-nnnn`, also in the GitHub issue title), detection date, component, affected release, description, severity, evidence (synthetic or anonymized), root cause, workaround, instruction-file entry (FU-12 `issue_ref`), target release, fix and pull request, test evidence, status (OPEN, WORKAROUND, FIXED, VERIFIED, CLOSED, WONT_FIX). The AI opens, analyses, works around, fixes, tests and closes issues; a fix closes only with regression evidence. Private operational or client data stays in the operations project; the repository holds only publishable engineering information.

## 17. FU-14 AI-run testing, maintenance and upgrades (Owner directive OD-051)

An engineering workflow, not a product module. Claude designs, implements, fixes, writes migrations and unit, integration, regression and end-to-end tests, and keeps the maintenance documents; ChatGPT verifies independently, runs recovery drills (OD-040) and release-readiness checks within its actual tools. The test scope per release covers API/MCP, PWA, security and isolation, financial integrity, upgrade and migration from the previous release, backup and restore, interruption recovery and rollback. Every run's output is kept, failed runs included, with its commit, and linked from the issue log; a failed run is followed by the fix and the passing re-run, never replaced. Routine authorized testing needs no Owner confirmation; the Owner is asked only for account-holder steps, business decisions, material scope or cost, and production or release authorization. Execution that is not possible is recorded as BLOCKED or NOT_EXECUTED with the reason, and the test surface is improved (OI-S3-05). Builder execution is never reported as independent. Existing GitHub, QA project and test Worker are used; no new CI service.
