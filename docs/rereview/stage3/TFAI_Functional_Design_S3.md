# TaxFinanceAI — Functional Design for R1 changes (Stage 3, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-FD-S3-001 |
| Revision | 0.6 (2026-12-12): independent review TFAI-RR-S3-CODEX-001 (Codex, CHANGES_REQUIRED, BLOCKING CX-03…06, MAJOR CX-07…17, MINOR CX-18; CX-01/02 cancelled by the Owner) and Owner directives OD-052…OD-057 applied: §2 agent authority by advisory lock and separate secret table (CX-05); §3 intake requests and items (CX-09); §4 per-format rules and last-four account digits (CX-10, OD-054); §5 unified settings schema (CX-08); §7 detach bump and lazy timeout as a committed result (CX-04); §8/§9 replaced by `TFAI_Backup_Disaster_Recovery_Design.md` (CX-05, CX-06, CX-14, CX-15, OD-055, OD-056); §14 PWA operations (CX-16); §15 instruction scoping and provenance (CX-07); §16/§17 evidence records (CX-17); new §18…§26 FU-15…FU-23 (CX-03, CX-11, CX-12, CX-13, OD-052, OD-053) and §27 R1 coverage map. Rev 0.5: Owner directives OD-046…OD-051 and reviewer findings S3R3-01…04 of the final Stage 3 review TFAI-RR-S3-REV-003 applied: §3 on-demand intake (OD-046), §7 simplified task control (OD-050, S3R3-02), §8 staging ownership (S3R3-01), §2/§4 tool catalogue (S3R3-04), §14 classical dark theme and company logo (OD-047), §15 AI-maintained instruction file (OD-048, S3R3-03), new §16 FU-13 issue log (OD-049) and §17 FU-14 AI-run testing (OD-051). Rev 0.4: S3R2-01…04, OD-044, OD-045. Rev 0.3: S3R1-01…07, owner-role restore, OD-043 |
| Previous revisions | 0.5 (commit `06d23c0`, reviewed independently in TFAI-RR-S3-CODEX-001: CHANGES_REQUIRED); 0.4 (commit `e02ecdf`, reviewed in TFAI-RR-S3-REV-003: ACCEPT_WITH_OWNER_DIRECTIVES_AND_REQUIRED_CORRECTIONS, final round); 0.3 (commit `aa6f9a7`, TFAI-RR-S3-REV-002: CHANGES_REQUIRED); 0.2 (commit `28ff80b`, TFAI-RR-S3-REV-001); 0.1 (commit `de64c98`) |
| Prepared by | Claude (builder), Stage 3 of the re-review |
| Status | PROPOSED R1 functional design baseline. Rev 0.6 answers the independent Codex review; by Owner direction (OD-057) there is no new Stage 3 review round. Design only: no product code, migration, deployment or production change. R1 coding needs the Owner's coding authorization, which the Owner gives after moving the repository to its new organization |
| Inputs | Architecture TFAI-ARCH-S2-001 rev 0.3 and ADR rev 0.6; register rev 0.9 (402 rows, R1 = 127 requirements, NFR-020 added for OD-054); reviews TFAI-RR-S2-REV-001, TFAI-RR-S3-REV-001…003 and TFAI-RR-S3-CODEX-001; Owner directives to OD-057; R0 code at tag `v0.1.0-phase1` |
| Companion | `TFAI_Stage3_Feasibility_Results.md` rev 0.6 (V-01…V-19); `TFAI_Backup_Disaster_Recovery_Design.md` (TFAI-BDR-S3-001); `TFAI_ReReview_S3_CODEX001_Response.md`; `TFAI_R1_Work_Packet_Plan.md`; `TFAI_R1_Readiness_Statement.md`; `prototype/` (clickable PWA prototype); earlier responses `TFAI_ReReview_S3_REV00{1,2,3}_Response.md` |

This document specifies **what changes from R0** for R1. Everything not named here stays as built and tested in R0 (W-01…W-13, H-2 custody, tool functions, Owner Gate, readback, exceptions, export, Operator backup/restore).

The findings are reviewer recommendations. The design choices below are the builder's response; they are not Owner approval. Owner decisions and directives are marked as such: OD-043 (§13) amends the INT-015 acceptance criterion; OD-044 and OD-045 (Owner, 2026-12-11 23:10 UTC) add FU-11 and FU-12; OD-046…OD-051 (recorded in TFAI-RR-S3-REV-003) amend FU-2, FU-6, FU-11, FU-12 and add FU-13 and FU-14. OD-052…OD-057 (Owner, 2026-12-12 13:25 UTC, consolidated instructions on the Codex review) cancel CX-01 and CX-02 (FU-23), set the last-four account rule (FU-3, FU-17), the single Neon backup set with Drive retention and the full recovery from Drive (BDR document), and the scope of this revision. Codex findings are reviewer recommendations; their disposition is in `TFAI_ReReview_S3_CODEX001_Response.md`.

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
| FU-14 AI-run testing and maintenance (OD-051) | Engineering workflow: who tests, what is kept, when the Owner is involved | OPS-012, OPS-003, OPS-002, OPS-004, OPS-007, OPS-008, REL-005 | — |
| FU-15 Dependency invalidation (CX-03) | Producer–consumer edges; CURRENT, STALE, BLOCKED; revalidation at every use point | CORE-007, CORE-009, INT-015, EXC-008 | AD-21 |
| FU-16 Yearly-Intake coverage and opening balances (CX-11) | Expected documents, coverage report, opening baseline, year status and close checklist | YIN-001…YIN-010, SET-011, LED-003, CLS-001, TAX-002 | §4.9 |
| FU-17 Bank and card reconciliation (CX-11, OD-054) | Accounts by internal id and last four digits; statement chain; matching passes; tolerance; result classes; FX; report | BNK-002…BNK-014 (R1 set), NFR-020, DOC-005 | AD-22 |
| FU-18 External ledger (CX-11) | GL, trial balance, AR/AP aging, chart of accounts snapshots; opening comparison; direct-change detection; CPA adjustments; correction loop | LED-002…LED-009 (R1 set), YIN-007 | AD-16 |
| FU-19 Supplier documents and expenses (CX-12) | AP evidence, duplicate keys, AP-003 classes, payer | AP-001, AP-002, AP-003, AP-006, PAY-010 | — |
| FU-20 Historical tax information (CX-12) | Filed returns and assessments as reference; UNRESOLVED_REMUNERATION | TAX-002, TAX-003, TAX-025 | — |
| FU-21 Exceptions and local blocking (CX-12) | One exception model; blocks only its dependents | EXC-001…EXC-005, EXC-008, CORE-006 | — |
| FU-22 AI handoff, Skills and tool contract (CX-13) | External host handoff, checkpoint content, budget, one contract definition | AI-001…AI-033 (R1 set), SKL-001…SKL-009 (R1 set), NFR-019 | AD-10, AD-11 |
| FU-23 CPA authorization record and AI host access (OD-052, OD-053) | Record-only CPA authorization; supported hosts, no customer AI choice | SET-013, SET-014, GATE-006, AI-026, AI-032, NFR-018 | AD-11 |

## 2. FU-1 Agent registration and binding (S3R1-02)

**Actors:** Owner (or CPA) in the web app; K4.

1. The operator opens *Settings → Automation agent → Register*. K3 creates `tfai_agent(id, status=ACTIVE, backup_authority=false)` and the key in the separate table `tfai_agent_secret(agent, key)` (rev 0.6, CX-06: CREDENTIAL class, never exported, empty after a restore; BDR §9), and returns a one-time registration code (agent id and key). The web app shows it once.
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

**Races.** The registration transaction reads the binding and both roots `FOR SHARE` (the K3 functions run as their definer, which holds UPDATE on these tables); revoke and root change take `FOR UPDATE` on the same rows. Rev 0.6 (CX-05): the agent's own authority is checked under a transaction-scoped advisory lock instead of a row lock, `pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:'||agent_id, 0))`, which revocation takes exclusively; this needs no UPDATE privilege, so the backup functions use the same check (BDR §2; verified in V-19). A registration either commits before the revoke or root change, or waits and is then refused. Native locks only.

**Agent tool set (complete, rev 0.6; this list is the single tool list of the FD, CX-18):** `agent_roots`, `agent_run_requests` (pending intake requests, FU-2), `agent_intake_progress` (per-file progress, FU-2), `agent_source_register`, `agent_parse_source` (signed bytes for the K3 parser, FU-3), `agent_settings_import`, `agent_instructions_import` (FU-12), `agent_branding_import` (logo, FU-11), `agent_backup_begin`, `agent_backup_part`, `agent_backup_manifest`, `agent_backup_complete`, `agent_backup_release` (the five backup tools need `backup_authority`, BDR §4), `agent_report_exception`. In R2 add `agent_mail_cursor`, `agent_mail_register`. Nothing else is callable with an agent credential. Operator and AI-host tools added in R1: `intake_request`, `intake_status` (FU-2), `instructions_get` (FU-12), `task_checkpoint`, `task_cancel`, `task_restart` (FU-6), `dependency_status` (FU-15), `coverage_report`, `opening_baseline_record` (FU-16), `reconciliation_run`, `reconciliation_report` (FU-17), `ledger_compare`, `ledger_change_request`, `cpa_adjustment_record` (FU-18), `cpa_authorization_record` (FU-23). Extended R0 tools: `account_register` (last four digits, FU-17), `statement_import`, `match_create`, `match_resolve`, `transfer_pair` (FU-17), `snapshot_import` (trial balance, aging and chart-of-accounts kinds, FU-18), `exception_raise` (dependency scope, FU-21); everything else is the R0 catalogue. The generated contract (FU-22) is the authority; this list is checked against it in the release check. Tests cover every listed tool with an agent credential, a company-only agent and an operator session.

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

**Intake requests and items (rev 0.6, CX-09).** The wake-up only wakes K4; the request and its progress live in K3.

| Table | Columns | Rules |
|---|---|---|
| `tfai_intake_request` | id, company, scope (`INBOX`, `YEARLY:<period id>`, `INSTALLATION_UNASSIGNED`), `scope_hash`, state, requested_by, requested_at, wake_attempts, last_wake_at, last_progress_at, files_seen, files_done, files_failed, run_count | One open request per (company, `scope_hash`): a unique partial index on the open states makes a second click or a second AI call return the open request (`COALESCED`), not a new one |
| `tfai_intake_item` | request, Drive file id, head revision, step reached (`LISTED`, `COPIED`, `READ`, `REGISTERED`, `PARSED`), state (`PENDING`, `DONE`, `FAILED`, `SKIPPED_REGISTERED`), error code, attempts, updated_at | Unique (request, file id, revision). An item is DONE once; a later run skips it |

States of a request: `REQUESTED → WAKE_SENT → RUNNING → (PARTIAL ↔ RUNNING) → DONE`, or `FAILED` (every item failed, or an agent/binding refusal), or `CANCELLED` (operator). Transitions are written only by K3 functions (`intake_request`, `agent_run_requests`, `agent_intake_progress`).

| Situation | Handling |
|---|---|
| Two clicks, or a click and an AI call, for the same scope | Coalesced into the open request |
| Wake-up POST fails or is lost | Request stays `REQUESTED`; K3 retries the wake-up at the next operator or AI call that touches the company (no scheduler), at most every 5 minutes; after 3 attempts the worklist shows *Intake waiting: run Process now in the script menu* |
| K4 cannot take the script lock (another run holds it) | The run ends at once. The running instance calls `agent_run_requests` again before it ends (end-of-run recheck), so the new request is served by it |
| Time budget | Before each file K4 estimates the time from its size and the observed hashing rate of the run (V-01: about 1.9 s per MiB per byte stream, two streams) plus a 20 % margin; if the estimate exceeds the remaining budget it stops taking files, reports `PARTIAL`, creates one follow-up one-off trigger and ends |
| Lost response after copy, after read, after register | Copy found again by `appProperties`; read repeated; register answers `ALREADY_REGISTERED`. The item step makes the repeat visible |
| Root moved or replaced during a run | `E-ROOT-NOT-CURRENT` on register; the item fails with that code; the request ends `FAILED` for that binding; nothing registered under the old root version |
| Agent or binding revoked during a run | Every later call refused; open requests of that binding end `FAILED` with the refusal code |
| Common parent (CPA) | A request with scope `INSTALLATION_UNASSIGNED` makes K4 list the direct children of the common parent that are not inside any registered root and report each as `UNASSIGNED` through `agent_report_exception`; nothing is registered or copied |
| Status | `intake_status(company)` returns the open request, per-item progress and the last error; the PWA Inbox view shows it |

Each valid file revision is registered once (unique receipt key, R0). Tests: duplicate clicks, lost wake-up, lock conflict with end-of-run recheck, budget stop and continuation, lost responses at each step, root move, revoke during a run, common-parent report, cancel.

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

**Formats (rev 0.6, CX-10).** One rule per format. The original stays in the Inbox and its verified copy in Processed in every case; a derived file is a new byte stream with its own SHA-256 and a derivation record `tfai_derivation(source, derived_file_id, derived_revision, derived_sha256, method, method_version)`.

| Format | Readable by | Deterministic parse (PARSER) | Size limit | Locator | Failure |
|---|---|---|---|---|---|
| CSV, TXT (bank, card, investment, ledger exports) | K3 parser over signed bytes | Yes, with a registered mapping | 5 MiB per file (base64 body about 6.67 MiB) | row number | `E-PARSER-BYTES`, `E-PARSER-FORMAT` (named row and column) |
| XLSX | K4 converts each sheet to CSV through Drive conversion (Sheets → CSV export); the CSV is a derived stream registered with its derivation; K3 parses it | Yes, for the derived CSV (builder's choice within OD-043: the value is BOUND to the derived bytes, and the derivation names the original); formulas are read as their stored results, never evaluated | 5 MiB per derived CSV | sheet and cell | Conversion fails or has more than 1 sheet without a mapping → host path (AI, confirmation) |
| XLS (legacy) | As XLSX after Drive conversion | As XLSX | as XLSX | sheet and cell | as XLSX |
| DOCX, DOC | AI host reads the text (DOC converted by Drive to a Google Doc for reading; the original kept) | No | 20 MiB | page and paragraph | Values need confirmation |
| DOCM | Text only; macros are never run (conversion and AI reading do not execute them); the file is flagged `MACRO_PRESENT` | No | 20 MiB | page and paragraph | as DOCX |
| PDF with text layer, images (JPEG, PNG, HEIC) | AI host (`AI:<host>`) or OCR | No | 20 MiB | page and line or region | Values need confirmation (OD-043) |
| ZIP | K4 expands with `Utilities.unzip`; each member is registered as its own source with `container_source_id` and member path; the container is registered too | Per member format | depth ≤ 2, total ≤ 50 MiB uncompressed, ≤ 500 members; encrypted members refused | container, member path, then the member locator | Guard exceeded → whole container `E-CONTAINER-LIMIT`, nothing registered from it |
| Anything else | Not processed | — | — | — | `E-FORMAT-UNSUPPORTED`, local exception |

Cross-check test: one synthetic bank statement in CSV, XLSX and PDF gives the same amounts; the CSV and XLSX paths validate without confirmation, the PDF path needs confirmation; a DOCM with a macro is read without running it; a ZIP over each guard is refused.

**Account numbers (rev 0.6, OD-054, NFR-020).** Only the last four digits of a bank or card account number are kept.

- At extraction, the parser and the host path record `account_last4` (4 characters of text, digits, leading zeros kept, for example `0042`); a full or longer number is never written to a value, a description, a locator, an exception, an audit record or a log. Every text value written by an extraction or import function passes a masking step: any run of 8 or more digits (allowing spaces or dashes inside) is replaced by `****` followed by its last four digits; the original stays readable in Drive through the locator.
- K2 and K3 never log request bodies; error messages carry codes and ids, not values; `log_parameter_max_length_on_error = 0` is set for the application roles where the platform allows it (to be checked on Neon), so a failing statement never prints its parameters.
- Matching statements to accounts uses `(company, institution, currency, account_last4, kind)` plus the operator-given alias; the internal account id is the only key. Two accounts with the same last four digits are never merged: if a statement matches more than one account, it is held with `E-ACCOUNT-AMBIGUOUS` until the operator picks the account (FU-17).
- R0's `tfai_account.masked_identifier` is kept; R1 adds `account_last4 text CHECK (account_last4 ~ '^[0-9]{4}$')`. Existing rows are inventoried read-only first; nothing is cleaned automatically, and older backup sets are not rewritten.
- A release check scans business tables, exception and audit text, logs and a decrypted synthetic backup for digit runs of 8 or more (NFR-020 test).

## 5. FU-4 Settings file (S3R1-04)

File `00-Settings/tfai-company.yaml` (CPA: `00-Settings/<client>/tfai-company.yaml`). **Unified schema (rev 0.6, CX-08)**, allowed top-level keys only: `company` (profile: legal name, operating name, jurisdiction, business number, address, contacts), `fiscal_year` (start, end, short or special periods), `intake_window` (start date), `designated_ledger` (ledger product, ledger identity, readback key), `roots` (Inbox, Processed, Exports folder ids), `sources` (accounts: alias, kind, institution, currency, `last4`; expected documents per account and frequency, FU-16), `mail_folders` (R2), `rules` (rule pack id and version, tolerance settings, materiality thresholds), `skills` (enabled Skill ids and versions), `reports` (report templates and their options), `branding` (`logo` file name in `00-Settings/`, display name), `labels`, `notes`. The schema is published with the release as `tfai-company.schema.json` (strict: no unknown keys at any level). K4 parses it and calls `agent_settings_import(company, file_id, sha256, base_version, content)`.

**Validation before any state change:** unknown key → `REJECTED`; types and date formats; `company` equals the binding's company; `file_id` equals the settings file registered for that company at binding time; SHA-256 matches the content; dates and ranges consistent (fiscal periods per FU-5); roots exist and pass the root rules of FU-1. Secrets: values matching credential formats (private key blocks, OAuth tokens, `npg_…` and similar provider prefixes, connection strings with a password) → `REJECTED`. The allowed-key list is the main control; the pattern check is a second line.

**Impact classes:** *material* = `company`, `fiscal_year`, `intake_window`, `roots`, `designated_ledger`, `sources`, `rules`, `skills`, `reports`, `mail_folders`; *non-material* = `branding`, `labels`, `notes`. **Materiality is always computed against the ACCEPTED version** (rev 0.6, CX-08), never against a pending one: an import whose material keys differ from the accepted version is `PENDING_CONFIRMATION`, even if it only changes notes compared with the pending version. The pending version is only a concurrency control. The operator confirms that exact version (by its hash); roots are re-validated at confirmation. Non-material only → `ACCEPTED`.

**Impact list.** Before confirmation the operator sees what the change affects: the settings version is a producer in FU-15, so the list shows the periods, reconciliations, reports and open proposals that would become STALE, and the delivered reports that stay as delivered (historical reports keep the settings version and logo hash they were produced with). A logo change is non-material and changes only future output.

**Not settings.** CPA authorization documents are records (FU-23, OD-052), not settings; they never enter the settings confirmation flow.

**First import:** accepted only from an agent whose binding to that company the operator has authorized, and always `PENDING_CONFIRMATION` (one confirmation at setup, showing every value). It never auto-accepts. The rev 0.2 spike (`db_probe/s3_probe.sql`, which auto-accepted a first import) is superseded by this rule; the implementation tests replace V-08.

**Stale and conflicting imports:** `base_version` must equal the current version (accepted or pending); otherwise `E-SETTINGS-STALE` and nothing changes. A file whose hash equals an older, superseded version → `UNCHANGED_SUPERSEDED`, no reversion. At most one pending version per company; a new import replaces the pending one only when its `base_version` is that pending version.

Spike tests V-08 PASS at rev 0.2 (versioning, pending/accepted, basic credential rejection). Implementation tests (rev 0.6): first import pending; a pending material change followed by a notes-only import stays pending; stale `base_version`; unknown nested key; logo change; impact list contents; historical report keeps its settings version; a CPA authorization document never appears in settings.

## 6. FU-5 Fiscal periods and Yearly-Intake (S3R1-04)

- `tfai_fiscal_period(company, label, start, end, kind REGULAR|SHORT|SPECIAL, status OPEN|FINALIZED)`; month-end rule except SPECIAL; REGULAR at most one year; no overlap per company (exclusion constraint). Companies (CPA clients) have independent year-ends. Statutory reporting periods stay separate from the intake window (OD-039).
- `tfai_intake_run(company, period, retrieve_from, retrieve_to, mode)`; `retrieve_from` may be before the period start (YIN-010), without a fixed limit. Retrieval window and attribution are separate.
- Facts are attributed by their own date to the period that contains it; outside every period → `E-PERIOD-NONE` (local exception); a proposal uses facts of one period only (`E-CROSS-PERIOD`). Opening balances are kept as R0 records them.
- **Reruns and corrections:** a fact's key is (company, source SHA-256, locator). Same key and same content → no-op. Same key with a different amount, date or line mapping → `E-FACT-CONFLICT`: the existing fact is kept, a local exception names both versions, and a correction happens only through a superseding extraction record that the operator confirms. Nothing is silently discarded.
- A FINALIZED period refuses new or changed facts (`E-PERIOD-FINALIZED`).
- Every proposal id named in a request must exist and belong to the company and the period, or the request is refused.

Spike tests V-09 PASS at rev 0.2 (independent periods, historical window, exact retry, cross-period refusal). Conflict, finalized period and opening-balance cases are implementation tests. Rev 0.6 (CX-11): coverage, expected documents, opening baselines and year status are specified in FU-16 (§19); "opening balances are kept as R0 records them" is replaced by the opening baseline of FU-16.

## 7. FU-6 Task handoff (S3R1-06)

Reuse `tfai_task`, `tfai_task_run`, `tfai_task_checkpoint`. Add AI-029 states (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), `host_label` (recorded, not proof), and the **pins**: period id, pinned source set (ids and SHA-256), Skill id and version, rule-pack version. `RUNNING` past its timeout reads as `TIMED_OUT` (view; no scheduler). Kept R0 tools: `task_create`, `task_get`, `task_list`, `task_run_start`, `task_run_result`, `task_switch_provider`; added: `task_checkpoint`, `task_cancel`, `task_restart` (restart increases the task version; there is no generation number, rev 0.6 CX-18).

**Task write control (rev 0.5, OD-050 and S3R3-02: simplified).** The rev 0.4 run/generation/run-binding layer is withdrawn. What remains reuses R0 records and native transactions only:

1. **Task record.** `tfai_task` keeps id, company, state (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), a **current task version**, the checkpoint, the pins, an optional deadline and the recorded host label. There is no generation number, no run binding and no host identity check beyond the R0 authorization of the caller (native AI account and company grant).
2. **Every write carries the object version.** As in R0, each financial write names the `expected_version` of the object it changes; a stale version is refused. This alone stops a stale result from overwriting a current record, whether or not a task is involved.
3. **Task-associated writes carry the task version.** An object created under a task records its task id. A write to such an object, or a write that names a task, must carry that task's current version. In one transaction: lock the task row (`SELECT … FOR UPDATE`, an ordinary row lock); then check the state is OPEN or RUNNING, the deadline (if set) has not passed (checked after the lock was obtained), the task version equals the one sent, the period and pins still hold, and the object version; write; increase the task version and store the checkpoint. Any failure → `E-TASK-STALE`, audited as `TASK_STALE_REJECTED`.
4. **Omitted context gives no authority (S3R3-02).** A write to a task-associated object whose task is OPEN or RUNNING without the task version is refused (`E-TASK-CONTEXT-REQUIRED`), so a cancelled or superseded host session cannot get around the check by leaving the task out. After the task is CANCELLED, TIMED_OUT or DONE, its objects are ordinary records: further writes are ordinary authorized operations and are still bound to the object version (point 2), so an old result with an old object version is refused.
5. **Switch, cancel, restart, retry.** Switching host (`task_switch_provider`), cancelling, restarting or retrying updates the state and checkpoint and increases the task version in one transaction under the same row lock; results computed against the earlier version are refused.
6. **Ordinary operations.** Web-app operations (UI-012) and MCP calls outside a task need no task wrapper; they keep R0 authorization, object versions, idempotency and the Owner Gate.

No identity service, lock manager, redundant generation control, scheduler or workflow engine.

**Termination closes every open object of the task (rev 0.6, CX-04).**

*Root cause found by the review.* Rev 0.5 raised the task version on cancel, but the objects created under the task kept their object version, and after termination they became ordinary records. A host request computed before the cancel, naming object version 3 and leaving out the task, still matched object version 3 and passed point 4.

*Correction (native transaction, no new mechanism).*

1. **Detach bump.** In the same transaction that moves a task to CANCELLED, TIMED_OUT or DONE, or switches its host (`task_switch_provider`), K3 increases the object version of every object of that task that is still open (draft proposals, unconfirmed extraction records, draft reconciliations, draft workpaper lines) and records `detached_task_version` on each. Any request computed before that point carries the old object version and is refused by point 2 (`E-STALE-VERSION`); an operator who re-reads the object gets the new version and can edit it. Closed objects (approved, rejected, superseded) are not touched.
2. **Lazy timeout as a committed result.** The first operation that touches a RUNNING task locks the task row; if the deadline has passed (checked after the lock is obtained), the function writes `TIMED_OUT`, the detach bump and the audit event, and **returns** `{"result":"E-TASK-STALE","reason":"TIMED_OUT"}` as a normal result, so the transaction commits the transition. An exception would roll the transition back and every later call would repeat it.
3. **New objects under a task** need the task id, the current task version and an idempotency key; refused unless the task is RUNNING (`E-TASK-STALE`). A repeat with the same idempotency key returns the first result.
4. **WAITING_OPERATOR** accepts only operator operations (answer, confirm a value, cancel, resume). Any AI-host write to the task's objects is refused with `E-TASK-WAITING`.
5. **Order of checks** under the task row lock: state, deadline, task version, pins (period, source set, Skill, rule pack, instructions version), dependencies (FU-15), object version. First failure wins; each refusal is audited `TASK_STALE_REJECTED` with the reason.

*Data model additions:* object tables with task association get `task_id`, `detached_task_version` (NULL while attached). *Limitation:* a host that re-reads after a cancel and writes with the new object version is an ordinary authorized write; that is intended (the operator may continue the work by hand or by AI outside the task).

*Tests (both orders for each race):* cancel then stale submit (refused); stale submit holding the task lock then cancel (submit commits first, cancel bumps afterwards; the result stays and is visible as written before the cancel); submit without task context after cancel with the old object version (refused); re-read and edit after cancel (succeeds); timeout while waiting for the lock (transition committed, `E-TASK-STALE` returned); host switch then old host submit (refused); duplicate submit with the same idempotency key (one object); AI write during WAITING_OPERATOR (refused); every refusal audited.

**Reused, not rebuilt:** R0 idempotency keys; approval bound to object version and hash; exceptions. An ambiguous external outcome (AI-031) is an exception on that operation; actions that reference it are refused until it is resolved; other tasks continue. Grants: task tools stay company-scoped through R0 authorization.

Spike tests V-07 PASS at rev 0.2 (checkpoint CAS and lazy timeout only). Implementation tests: a stale result after a host switch (old task version) refused; cancel and retry against a concurrent write (both orders); a write to a task-associated object of a RUNNING task without task context refused; a write after the deadline when the lock was waited for; a write to an object of a cancelled task with an old object version refused; changed pins; an ordinary web-app operation and an ordinary MCP operation with no task succeed.

## 8. FU-7 Backup files (S3R1-05; rev 0.6: CX-05, CX-14, CX-15, OD-055)

Rev 0.6 moves the backup design into `TFAI_Backup_Disaster_Recovery_Design.md` (TFAI-BDR-S3-001), which is the authority for FU-7. Summary of what changed from rev 0.5:

| Topic | Rev 0.5 | Rev 0.6 (BDR section) |
|---|---|---|
| Roles | One login role `tfai_backup` with staging writes and SECURITY INVOKER functions | Two roles: NOLOGIN definer owner `tfai_bk_owner` (BYPASSRLS, `pg_read_all_data` WITH INHERIT TRUE, CONNECT, EXECUTE on the R0 fence key) owns SECURITY DEFINER functions; the login `tfai_backup` (NOBYPASSRLS) has only EXECUTE on five functions and no table privilege (§2; V-19 run 7: 0/104 tables, 0/351 functions) |
| Agent authority | Agent row `FOR SHARE` (needs UPDATE privilege, CX-05) | Shared advisory lock per agent; revocation exclusive (§2) |
| Neon copies | Parts deleted after COMPLETE | At most one staged set; kept until Drive re-verification before the next set; `release` truncates (§3, §4, OD-055) |
| States | MATERIALIZED → COMPLETE → RESTORE_VERIFIED | MATERIALIZED → UPLOADING → COMPLETE → RELEASED; ABANDONED; RESTORE_VERIFIED flag (§3, CX-14) |
| Lost completion | Not specified | Reconciled from the Drive marker by set id and manifest digest; repeat returns ALREADY_COMPLETE (§4 step 8) |
| Capacity | Not specified | Pre-check `E-BK-CAPACITY` against the measured limit with headroom; skip when unchanged; egress budget; zero-cost fallback (§6, §7, CX-15) |
| Excluded data | `django_session` and redacted columns | Table classes BUSINESS_HISTORY, REINIT, sessions, nonces, CREDENTIAL, STAGING (§9, CX-06) |
| Drive retention | Architecture §4.4 | 14 daily, 8 weekly, 12 monthly, 7 yearly; one set may count for several; newest COMPLETE and newest RESTORE_VERIFIED protected; trash, not permanent delete (§5) |
| Tools | `agent_backup_begin`, `_part`, `_complete` | adds `agent_backup_manifest`, `agent_backup_release` |

Retained from rev 0.5: one REPEATABLE READ transaction for materialization; primary-key keyset batches; `pgp_pub_encrypt_bytea` under the registered key; sequence high-water marks; manifest format `TFAI-BACKUP-3` with the strict consistency rules; files `<set_id>.<table>.<part>.pgp`, manifest, marker written last; decryptability proven only by a drill; the residual risk of a consistent forgery in the same Google account (accepted under OD-042).

Rev 0.5 text of this section is in Git history at commit `06d23c0`.

## 9. FU-8 Restore and drill (S3R1-01, S3R1-05)

**Rev 0.6 (CX-06, OD-056).** The recovery runbook with its 18 steps, the table classes and the reinitialization after load are in the BDR document §9–§12; this section keeps the database transaction. Between step 9 (R0 quarantine) and step 10 (FORCE RLS, commit) the reinitialization runs: connections revoked, unconsumed invitations expired, `deploy_epoch + 1`, new `instance_epoch`; excluded tables stay empty; every agent stays REVOKED until registered again. Builder evidence V-19 run 7 (BDR §10).

**Target.** A fresh, isolated database installed with the release named in the manifest (`install_local.sh` / `manage.py migrate --database operator`), in a separate Neon project or a new database without outbound credentials. Never a branch of production (it would not be empty) and never a template copy.

**Inputs.** The Drive set folder, the release package named in the manifest (with its migrations) and the offline private key; nothing from the lost database. The restore operator (or the AI runbook) decrypts offline (gpg).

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
| FU-7, FU-8 (rev 0.6) | V-19 (builder), WP-09a/b drills | AT-053…AT-055 (backup rotation, DR from Drive, last-four digits) |
| FU-15 | WP-03 tests | AT-056 (dependency invalidation) |
| FU-16…FU-18 | WP-04…WP-06 tests; WP-10 cross-year fixture | AT-057 (Yearly-Intake coverage and opening comparison), AT-058 (bank reconciliation classes), AT-059 (ledger correction loop) |
| FU-19…FU-21 | WP-05, WP-03 tests | AT-060 (AP duplicates and payer), AT-061 (local blocking) |
| FU-22 | WP-07 tests | AT-062 (handoff without chat history) |
| FU-23 | WP-01 tests | AT-063 (CPA authorization record only) |
| FU-6 (rev 0.6) | WP-07 tests | AT-064 (stale write after cancel, both orders) |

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

**Operations and views (rev 0.6, CX-16).** The R0 web app supports approve and reject only (`worker/src/web.js`). R1 adds, without AI: views Home (company status), Worklist, Inbox (intake requests and progress, FU-2), Approvals, Banking (accounts by alias and last four digits, statement chain, reconciliation results, FU-17), Ledger (snapshots, comparisons, change requests, CPA adjustments, FU-18), Records and reports (workpapers, coverage report, exports), Exceptions, Tasks, Settings and status (settings version, agent and backup status, storage and egress estimate). Operations: approve, reject, request changes, defer with a date, batch decision on a filtered list (each item still opens its confirmation view in sequence or is shown in one table with an explicit per-row tick and one labelled confirm button; nothing is decided by a gesture), confirm or reject an extraction value, resolve or accept an exception, start, cancel or resume intake, cancel or restart a task, pick the account for an ambiguous statement, decide reconciliation items. Every operation calls the same K3 function as the MCP tool.

**Company switch.** Switching company clears the in-memory view state, aborts in-flight requests (`AbortController`) and drops any response whose company id differs from the current one (each API response carries its company id and the view checks it), closes an open decision view, and reloads the logo. A decision view is bound to the company and object version it opened with; submitting after a switch is refused by K3 anyway (company check and object version).

**Prototype.** `stage3/prototype/index.html` (static, synthetic data, placeholder mark) covers Home, Worklist, Inbox, Approval with its confirmation view, Banking, Ledger, Records and reports, Settings and status, and company switching, in phone, tablet and desktop widths and the dark theme. It is for the Owner's look before UI implementation (WP-08); it is not product code.

**Verification V-16.** Installation on a phone and a desktop browser; the UI-013…UI-016 criteria; automated contrast check in the dark (and any light) theme; company switching and logo scoping; a negative test that no gesture records a decision; a check that no financial data remains in device storage after sign-out; rev 0.6: every R1 operation above works with the AI host disconnected; a company switch during a slow request shows no data of the previous company; logout leaves no financial data in any cache.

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

**Scoping and provenance (rev 0.6, CX-07).** OD-048 (AI edits without per-edit approval) is kept. Added controls:

- *Shared entries hold working methods only.* An entry with scope `installation`, `tool:` or `skill:` must not contain company data: K3 refuses it (`E-INSTRUCTIONS-COMPANY-DATA`) if it names any bound company's id, legal or operating name, or contains a digit run of 6 or more, an amount pattern with a currency, or an email address. Company-specific guidance goes into a `company:` entry, served only to callers authorized for that company.
- *Real import identity.* Each version records the importing agent, the Drive file revision, the Drive `lastModifyingUser` reported by K4 (as the editor's display identity) and the K4 run id, the previous version, the issue references and the entry-level diff (added, changed, retired). The audit event carries the same.
- *Withdrawal.* Setting `status: RETIRED` withdraws an entry at the next session or task start; reverting the file to an older content creates a new version (no silent reversion).
- *Financial rules and permissions stay server-side.* An entry cannot change a rule pack, tolerance, materiality, authorization or the Owner Gate; such a need goes to the Owner (unchanged).

Tests added to V-17: shared entry with a company name or account-like digits refused; company entry not served to another company in both hosts; a pinned old version served to an authorized caller only; a retired entry no longer served at the next start; the provenance fields filled from a real K4 import.

**Versions and tasks.** `task_run_start` pins the instructions version (AI-023); a running task keeps its version, a new run or restart takes the current one. All versions stay readable for audit.

**Absorption at release (the "next version" part of OD-045).** The release checklist lists every ACTIVE entry. Each gets a recorded disposition: `ABSORBED` (with where: Skill, rule pack, code or fixed instructions, and the release), `KEPT` (stays dynamic, reason) or `DROPPED`. Entries whose `absorb_by` is at or before the release being prepared are flagged. After the release the operator retires absorbed entries in the file. The disposition list is part of the release record.

**Verification V-17.** On the QA Worker: an AI-made edit is served at the next session start with its version on Claude and on ChatGPT (whether each host shows server instructions and resources is recorded per host; the tool path is the fallback); a running task keeps its pinned version; a negative test, in both hosts, that an entry instructing a forbidden action changes no tool outcome; a caller of one company cannot retrieve another company's entries or pinned versions; a synthetic document containing an instruction to change the file does not lead to an edit; a file with a credential pattern or an unknown key is rejected; the release disposition list is produced.

## 16. FU-13 Issue log (Owner directive OD-049)

An engineering workflow, not a product module. Issues are GitHub Issues in this repository; the index is `Engineering_Knowledge/06-Known_Issues/Issue_Log.md` in the Engineering Knowledge Base. That knowledge base exists on branch `docs/engineering-knowledge-20261203`, which is not merged; the index is created at that location when the first R1 work packet starts, and the existing R0 usage-issue records are carried into it. Fields per issue: stable id (`ISSUE-nnnn`, also in the GitHub issue title), detection date, component, affected release, description, severity, evidence (synthetic or anonymized), root cause, workaround, instruction-file entry (FU-12 `issue_ref`), target release, fix and pull request, test evidence, status (OPEN, WORKAROUND, FIXED, VERIFIED, CLOSED, WONT_FIX). The AI opens, analyses, works around, fixes, tests and closes issues; a fix closes only with regression evidence. Private operational or client data stays in the operations project; the repository holds only publishable engineering information.

## 17. FU-14 AI-run testing, maintenance and upgrades (Owner directive OD-051)

An engineering workflow, not a product module. Claude designs, implements, fixes, writes migrations and unit, integration, regression and end-to-end tests, and keeps the maintenance documents; ChatGPT verifies independently, runs recovery drills (OD-040) and release-readiness checks within its actual tools. The test scope per release covers API/MCP, PWA, security and isolation, financial integrity, upgrade and migration from the previous release, backup and restore, interruption recovery and rollback. Every run's output is kept, failed runs included, with its commit, and linked from the issue log; a failed run is followed by the fix and the passing re-run, never replaced. Routine authorized testing needs no Owner confirmation; the Owner is asked only for account-holder steps, business decisions, material scope or cost, and production or release authorization. Execution that is not possible is recorded as BLOCKED or NOT_EXECUTED with the reason, and the test surface is improved (OI-S3-05). Builder execution is never reported as independent. Existing GitHub, QA project and test Worker are used; no new CI service.

**Evidence record (rev 0.6, CX-17).** GitHub Issues are the primary record of defects; the knowledge-base index is generated from them. Every test or drill execution produces one record (JSON beside its raw output, linked from the issue or PR) with: commit SHA, requirement ids, work packet, executor (builder or independent, with name), environment (local cluster, QA Neon project, QA Worker; versions), command, expected result, actual result, status (`PASS`, `FAIL`, `BLOCKED`, `NOT_EXECUTED`), output location, and the issue and retest links. A FAIL is followed by a fix and a new record; the FAIL record stays. A result without such a record is not counted.

**QA entry, upgrade and rollback (OPS-002, OPS-004, OPS-007, OPS-008, REL-005).** The maintainer profile has a QA entry: the QA Neon project and the QA Worker (`stage3/test_worker/deploy_qa_worker.sh`). Each release ships `release/upgrade.md` and two scripts: `upgrade.sh` (fence on, backup set taken or the newest COMPLETE set confirmed less than 24 h old, migrations applied in one transaction where possible, smoke checks, fence off) and `rollback.sh` (before the migration commit: transaction rollback; after it: restore of the pre-upgrade set into a fresh database by the BDR runbook and switch back, Owner-authorized in production). WP-00 tests upgrade from R0 synthetic data and an interrupted upgrade with rollback on the QA project.

**R0 baseline record.** `results/R0_baseline.txt` (755 passed, 5 skipped, 4 failed at the tag) stays an open builder record. The 28 passes at another commit explain the failures but do not close the record; WP-00 repairs the review-chain evidence and records a clean run at the R1 base commit.

## 18. FU-15 Dependency invalidation (CX-03; CORE-007, CORE-009, INT-015, EXC-004, EXC-008, SKL-009, YIN-003)

**Evidence and root cause (review CX-03).** Rev 0.5 checks `tfai_value_usable` when a line is written (§4). Nothing marks results that were already computed when a producer is replaced later: an adopted balance corrected from CAD 10,000 to 9,500 leaves the reconciliation and report built on 10,000 looking valid. The check happens at write time only; there is no record of which results used which inputs.

**Data model.**

| Table | Columns | Notes |
|---|---|---|
| `tfai_dependency` | company, consumer_kind, consumer_id, consumer_version, producer_kind, producer_id, producer_version, producer_hash, created_at | Written by the K3 function that creates the consumer, in the same transaction; primary key (company, consumer_kind, consumer_id, consumer_version, producer_kind, producer_id) |
| consumer tables (proposal, proposal line, workpaper, workpaper line, reconciliation result, report, coverage report, opening baseline, ledger comparison) | `dep_state` CURRENT, STALE, BLOCKED; `dep_reason`; `superseded_by` | `dep_state` written only by K3 |

Producer kinds: source receipt, extracted value, statement, statement line, financial event, ledger snapshot, opening baseline, settings version, rule pack version, Skill version, instructions version, exception (when an exception blocks a result, FU-21). A consumer may itself be a producer (a reconciliation feeds a report), so edges form a graph per company.

**Propagation (same transaction as the producer change).** When a producer is superseded (new version), voided, rejected, or blocked (its source receipt conflicts, its evidence is missing after a restore, its company is quarantined), a K3 trigger walks the graph from that producer with a recursive query bounded to the company and marks every transitive consumer: STALE if the producer has a newer usable version, BLOCKED if the producer is no longer usable at all. A failure in the walk rolls the producer change back. Unrelated consumers (no path in the graph) are untouched.

**Revalidation at every use point (defence in depth).** `tfai_dep_check(kind, id, version)` re-reads every producer edge of the consumer and requires: producer version still current, producer hash equal, producer usable (`tfai_value_usable` for values), no blocking exception. It runs in the transaction of: proposal approval and batch approval, formal export (workpaper, report, CPA package), reconciliation completion, year-status finalization, and posting instructions. Failure → `E-DEP-STALE` or `E-DEP-BLOCKED` with the producer named.

**Recompute.** A recomputation creates a new consumer version with new edges; the old version keeps its edges, gets `superseded_by`, and stays readable. Recompute is run by the AI host or by the operator from the PWA (*Recompute*), never automatically for approved items.

**Approved and delivered history.** An already APPROVED proposal whose producer changes gets `dep_state = STALE` and a flag `APPROVED_STALE`: the decision is kept as made; a correction proposal is drafted against it; if it was posted to the ledger, the correction goes through the ledger correction loop (FU-18). Delivered reports keep their content and edges; the impact list (FU-4, `dependency_status`) names them so the operator can re-issue.

**Finalized periods.** A FINALIZED period is never recomputed. A producer change that reaches a consumer of a finalized period raises a HIGH exception `POST_FINALIZATION_CHANGE` for the operator and CPA; the correction is made in an open period or by an amended filing outside the system.

**Failure handling and limits.** Edges are written only by K3 functions; an install check fails if a consumer table accepts a row without edges (a trigger refuses an insert into a consumer table when no edge was written in the transaction for consumer kinds that require inputs). Graph size per company in R1 is small (thousands of edges per year); the walk's cost is measured in WP-03 on the cross-year fixture. Limitation: a dependency on information outside TaxFinanceAI (for example a CPA's memory) is not tracked.

**States.** `CURRENT → STALE → (recompute) new version CURRENT`; `CURRENT → BLOCKED → (producer restored or replaced) STALE → recompute`. A STALE or BLOCKED consumer cannot be approved, exported as final, or used as a producer of a new CURRENT consumer.

**Tests (AT-056).** Replace one statement balance (10,000 → 9,500): its reconciliation and the report become STALE; an open proposal using it is refused at approval (`E-DEP-STALE`); a reconciliation of another account stays CURRENT; recompute restores CURRENT; history shows the original evidence, the original decision and the correction. Reject a source: dependents BLOCKED. Approved proposal: APPROVED_STALE plus correction draft. Finalized period: exception, no recompute. Direct insert without edges refused.

## 19. FU-16 Yearly-Intake coverage, opening balances and close (CX-11; YIN-001…YIN-010, SET-011, LED-003, CLS-001, TAX-002)

**Modes.** HISTORICAL_FILED, CURRENT_YEAR, INCREMENTAL and RE_INTAKE share one pipeline and the company's fiscal periods (FU-5). HISTORICAL_FILED takes a closed year whose CPA-final statements and filed returns exist; CURRENT_YEAR the open year; INCREMENTAL one document or month (YIN-006); RE_INTAKE re-runs a year after a correction and relies on idempotency (same key, same content → no-op, FU-5).

**Expected documents.** `tfai_expected_document(company, period, kind, account_id, frequency, due_rule)` is derived from the settings `sources` (per account: statement frequency monthly, quarterly or as issued, BNK-004) and fixed kinds per year: ledger exports (GL detail, trial balance, AR and AP aging, chart of accounts; LED-002), CPA-final statements and filed returns for filed years, payroll documents where payroll exists. Each expected item has a state: `RECEIVED` (a registered source matches by account, kind and period), `MISSING`, `DUPLICATE` (two sources for the same slot with different hashes), `OVERLAP` (period overlap), `NOT_APPLICABLE` (operator marks with reason), `CAPABILITY_NOT_DELIVERED` (format or kind outside R1, YIN-006).

**Coverage report** (`coverage_report(company, period)`; extends R0 `statement_coverage`): per account and month, the slot state; per kind, the count expected, received, missing; then the pipeline counts (YIN-005): documents received, extractions confirmed or validated, proposals approved, posted, verified by readback, reconciliations complete, workpapers and CPA package ready. Date attribution alone does not make a year complete; the report is complete only when every expected slot is RECEIVED or NOT_APPLICABLE.

**Opening baseline (SET-011, LED-003, YIN-004).** `tfai_opening_baseline(company, period, account_code, cpa_final_minor, cpa_source_id, ledger_opening_minor, ledger_snapshot_id, difference_minor, state)` where state is `AGREED`, `DIFFERENCE` (HIGH exception), `UNVERIFIED` (one side missing). The CPA-final side comes from the prior year's CPA-final statements (confirmed values); the ledger side from the opening trial balance snapshot (FU-18). Statutory reporting periods are kept separately from the intake window (OD-039). The baseline is a producer (FU-15).

**Year status and close checklist (CLS-001).** `tfai_year_status(company, period, state)` with `OPEN → INTAKE_COMPLETE → RECONCILED → CPA_PACKAGE_READY → FINALIZED`. Each transition needs its checklist: coverage complete; every bank and card account reconciled for every month (FU-17); AR, AP aging and trial balance snapshots at year end; opening baseline AGREED or differences explained; CPA adjustments recorded and verified in ledger (FU-18); no open HIGH or CRITICAL exception for the period (FU-21). FINALIZED is an operator decision with the checklist shown; it locks the period (`E-PERIOD-FINALIZED`).

**Knowledge per company.** Regenerable company knowledge (YIN-005) is derived only from that company's evidence and stored company-scoped; it never crosses companies.

**Tests (AT-057).** Fiscal year June to May, a short first year, two client companies with different year ends, two bank accounts and a card: missing month, duplicate statement, overlap, NOT_APPLICABLE with reason, opening difference, RE_INTAKE with no new facts, knowledge isolation.

## 20. FU-17 Bank and card reconciliation (CX-11, OD-054; BNK-002…BNK-014, DOC-005, NFR-020)

**Accounts.** R0 `tfai_account` plus `account_last4` (FU-3), alias, statement frequency. The internal account id is the only key. A statement is assigned to an account by (institution, currency, kind, last four digits) and the alias; more than one candidate → `E-ACCOUNT-AMBIGUOUS`, the statement waits for the operator's choice in the PWA Banking view; nothing is merged automatically.

**Statement chain (BNK-002, BNK-004).** R0 statement import keeps opening, closing and computed closing (`BALANCED`/`BALANCE_FAILED`). R1 adds continuity per account: opening of statement n = closing of statement n−1 (else `E-STATEMENT-GAP` or `E-STATEMENT-OVERLAP`, local exception), and a changed historical file (same account and period, different hash) → `E-STATEMENT-CHANGED` with both kept.

**Classification (BNK-005, BNK-011).** Each line is classified (operating expense, revenue receipt, card settlement, transfer, loan principal, capital expenditure, investment purchase, tax instalment, uncertain) as a financial event (R0 `tfai_economic_event`); a reclassification is a new version with reason (no silent edit).

**Matching passes (BNK-006, BNK-008).** `reconciliation_run(company, account, period)` runs deterministic passes in order; each match records its pass and evidence.

| Pass | Rule | Result class |
|---|---|---|
| 1 Exact | Same amount, currency, date within ±3 days, one bank line ↔ one ledger row of the mapped ledger account | MATCHED_EXACT |
| 2 Reference | Same amount and an invoice number, cheque number or TFAI memo token in both descriptions | MATCHED_REFERENCE |
| 3 One-to-many | One bank line ↔ several ledger rows (or the reverse) whose sum equals exactly, same counterparty or reference, within the period; uses R0 event membership | MATCHED_SPLIT |
| 4 Transfers and card settlements | Opposite lines in two registered accounts of the company, same amount, within ±5 days (R0 `transfer_pair`) | MATCHED_TRANSFER |
| 5 Tolerance | Amount difference ≤ the configured tolerance (settings `rules`: default 0 for CAD; FX settlement tolerance per currency) and a stated reason class (bank fee, FX rounding); the difference is recorded, never hidden; a difference above the materiality threshold is never matched by tolerance | MATCHED_TOLERANCE (with difference) |
| — | Remaining bank lines | BANK_ONLY |
| — | Remaining ledger rows | LEDGER_ONLY |
| — | Bank line in the next period's statement that matches a ledger row of this period (or the reverse) | TIMING_DIFFERENCE |

Passes 1, 2 and 4 are accepted as proposed matches that the operator can confirm in batch; 3 and 5 need individual confirmation (`match_resolve`). Re-running is idempotent (same inputs → same matches; confirmed matches are kept).

**Foreign currency (BNK-013).** Each line keeps its transaction currency. CAD settlement comes from evidence (the bank's CAD line or the card statement); without settlement evidence, the rate source and date named in the settings rule (approved by the operator) is used and the result is marked `FX_RATE_APPLIED`; exchange differences are reported separately, never netted into matches.

**Report (BNK-010, BNK-014).** `reconciliation_report(company, account, period)`: statement closing balance, ledger balance at the same date (from a snapshot whose `as_of` is shown), the counts and amounts per result class, timing differences, unexplained difference, correction requests raised (FU-18), snapshot age, and state `COMPLETE` (unexplained difference 0, every item classed) or `INCOMPLETE`. The report is a consumer in FU-15.

**Tests (AT-058).** Two accounts with the same last four digits (one with leading zero `0042`): no mis-assignment; exact, reference, split, transfer, tolerance with fee, bank-only, ledger-only, timing, USD card line with and without settlement evidence; a reclassification with reason; rerun idempotency.

## 21. FU-18 External ledger: snapshots, comparison and correction (CX-11; LED-002…LED-009, YIN-007)

**Authority.** Wave (or another designated ledger) stays the authoritative book (OD-005, OD-027). TaxFinanceAI never posts; it prepares instructions, and the operator changes the ledger and re-imports.

**Snapshots (LED-002, YIN-007).** R0 `tfai_ledger_snapshot` (JOURNAL_LINES, INVOICE_LIST) is extended with kinds `TRIAL_BALANCE`, `AR_AGING`, `AP_AGING`, `CHART_OF_ACCOUNTS` (each with a registered CSV mapping; XLSX through FU-3 conversion). Every snapshot keeps `as_of`, coverage and the source receipt. The snapshot age is shown wherever a ledger figure is used (LED-006); an older snapshot never replaces a newer one for the same period.

**Chart of accounts (LED-009).** `tfai_coa_map(company, account_code, name, type, gifi_code, active)` from the CHART_OF_ACCOUNTS snapshot; GIFI codes optional and operator-entered. Proposals and posting instructions may use only mapped, active accounts (`E-ACCOUNT-UNMAPPED`).

**Comparison and direct-change detection (LED-005).** `ledger_compare(snapshot_old, snapshot_new)`: rows are keyed by the ledger's entry identity (R0 `entry_identity`); output: added, removed, changed (field list) entries. Each difference is explained by an open correction request (expected change) or an R0 posting attestation; anything else is `UNEXPECTED_LEDGER_CHANGE` (exception, MEDIUM), shown for the operator to accept or investigate. Accepted unexpected changes become facts; they are never duplicated or overwritten.

**Opening comparison (LED-003).** FU-16 opening baseline uses the opening trial balance against the prior CPA-final balance sheet.

**CPA adjustments (LED-004, OD-027).** `tfai_cpa_adjustment(company, period, cpa_source_id, locator, kind BOOK|TAX_ONLY, lines, state)`: taken from the CPA's reports (confirmed values). BOOK adjustments must be made in the ledger: each produces a correction request. TAX_ONLY adjustments (for example non-deductible portions, CCA versus book depreciation) are not booked; they go to the tax workpapers and are reported as book–tax differences.

**Correction loop (LED-008).** `ledger_change_request(company, period, reason, expected_lines)` produces exact ledger instructions with a memo token `TFAI-<short id>`; states `OPEN → INSTRUCTED → OBSERVED → VERIFIED_IN_LEDGER` or `MISMATCH` or `CANCELLED`. After the operator changes the ledger and re-imports, `ledger_compare` looks for the token (R0 readback `TFAI_REFERENCE_IN_MEMO`) and checks the expected lines exactly (accounts, amounts, date, period). Only an exact match sets `VERIFIED_IN_LEDGER`; extra or different changes are reported as `UNEXPECTED_LEDGER_CHANGE`. The originating discrepancy (bank or CPA) closes only after VERIFIED_IN_LEDGER.

**Tests (AT-059).** Missing revenue found by reconciliation → correction request → re-import with the token → VERIFIED; one BOOK and one TAX_ONLY CPA adjustment; an extra direct edit detected; a re-import of the same file (no duplicate); COA unmapped account refused.

## 22. FU-19 Supplier documents and expenses (CX-12; AP-001, AP-002, AP-003, AP-006, PAY-010)

Supplier bills and receipts are extracted (FU-3) into financial events with supplier, document number, issue and due dates, lines, taxes (HST/GST, QST), amount, currency, payer and payment status (AP-001); evidence links are kept. **Duplicate check (AP-002)** before a proposal: same supplier and document number; or same supplier, amount and date ±3 days; or same source SHA-256; against existing bills, expenses, bank and card lines, asset entries and reimbursements → `SUSPECTED_DUPLICATE` exception, no proposal. **Classification (AP-003)**: `UNPAID_SUPPLIER_BILL`, `PAID_CORPORATE_EXPENSE`, `OWNER_PAID_REIMBURSEMENT` (payer is the owner personally: card or account not registered to the company), `SHAREHOLDER_PAYABLE`, `ASSET_ACQUISITION`, `PREPAYMENT`, `ADJUSTMENT`, `NO_POSTING_REQUIRED`, `UNRESOLVED`. The payer is decided by the payment evidence (bank or card line of a company account → company; none and an owner-paid receipt → owner). **Proposal (AP-006)** uses mapped accounts only (FU-18) and carries taxes, source link and exceptions; the Owner Gate approves. Payments to individuals labelled salary, payroll or contractor outside a payroll register are `UNRESOLVED_REMUNERATION` (PAY-010) and block slips until classified. Tests (AT-060): company-paid versus owner-paid, duplicate across a bill and a card line, unresolved remuneration.

## 23. FU-20 Historical tax information (CX-12; TAX-002, TAX-003, TAX-025)

Filed returns, notices of assessment and reassessment, and CPA-final statements of prior years are registered sources (HISTORICAL_FILED intake) with extraction records; their values are reference facts: they feed comparisons, carryforwards and opening baselines and are never overwritten (TAX-003). A filed year is FINALIZED; a later difference raises `POST_FINALIZATION_CHANGE` (FU-15) and never rewrites the filed figures. Historic fiscal-year starts and ends, including changed periods, come from the fiscal periods (FU-5), not folder names (TAX-002). Tests: a filed year cannot be changed silently; a reassessment links to the original return.

## 24. FU-21 Exceptions and local blocking (CX-12; EXC-001…EXC-005, EXC-008, CORE-006, CORE-009, OPS-008)

R0 exceptions (`tfai_exception`, subjects SOURCE, STATEMENT, TXN_LINE, MATCH) are reused and extended with subjects for the R1 objects and with a **dependency scope**: an exception names its subject; its blocking effect reaches exactly the consumers of that subject in the FU-15 graph. Risk levels INFO, LOW, MEDIUM, HIGH, CRITICAL (EXC-002) with operator thresholds above fixed floors (a balance failure, a receipt conflict and a cross-company reference are at least HIGH). HIGH and CRITICAL block their dependents (approval, final export, period finalization); LOW and MEDIUM allow `COMPLETED_WITH_EXCEPTIONS` (EXC-003) with the list shown. Each exception has owner (the operator), status, evidence references, risk and next-review date (EXC-005). Deterministic checks (EXC-001) raise them; stale-report detection (EXC-008) is FU-15. Distinguishable states for entries, facts, estimates, proposals and verified amounts (CORE-006) are the existing state columns shown with labels (UI-010). Test (AT-061): one HIGH exception on one statement blocks only that account's reconciliation and the proposals that use it; another account and another company continue.

## 25. FU-22 AI handoff, Skills and tool contract (CX-13; AI-001…AI-024 R1 set, AI-029…AI-031, SKL-001…SKL-009 R1 set, NFR-019)

**Two AI paths, kept apart.** The external AI host (Claude or ChatGPT through the MCP connector) is the R1 AI. The R0 internal provider runtime stays frozen; its paid execution path stays refused (`skills/sql/b23_manual_provider.sql`), as R0 built it.

**Handoff without chat history (AI-010, AI-012…AI-014, AI-018, AI-021…AI-024).** The task checkpoint (FU-6) holds: company, period, Skill id and version, rule-pack version, instructions version, pinned sources (ids and SHA-256), progress (items done and pending), assumptions, evidence references, open exceptions, pending external operations (with their AI-031 state), and the **cumulative budget** (tool calls, items processed, retries, and the host-reported cost if any) that a new host continues from and cannot reset. `task_get` returns all of it; a new host resumes from it alone and revalidates unconfirmed intermediate conclusions (AI-014). Switching records who, when, task, checkpoint version and outcome (AI-018). An operation with an UNKNOWN outcome is never retried automatically (AI-031).

**Skills (SKL-001, SKL-002, SKL-005, SKL-008).** A Skill is a versioned package: instructions document for both hosts, input and output schemas, the K3 validators it relies on, permissions, dependencies. Lifecycle Draft → Test → Approve → Active (R0 `skill_draft`, `skill_activate`); an AI-made or externally updated Skill never becomes Active without the operator's activation. Executions store Skill version, sources, completion status and exceptions.

**One contract definition (NFR-019).** Each tool's input schema is defined once (a JSON Schema file per tool in the release, `contracts/tools/<name>.json`); from it the build generates the MCP `tools/list` schemas (R0 currently publishes generic object schemas, `worker/src/tools.js`), the web API validation, and a release check that compares each schema with the database function signature and its CHECK constraints. MCP `initialize` declares `tools`, `resources` (instructions, FU-12) and the server instructions.

**Tests (AT-062).** Host A runs a task half way; host B, with no chat history, resumes from `task_get` and finishes; the budget is not reset; an UNKNOWN operation is not retried; a Skill updated by the AI stays Draft; every published tool schema equals the database contract.

## 26. FU-23 CPA authorization record and AI host access (Owner directives OD-052, OD-053)

**CPA authorization (OD-052; cancels CX-01; amends SET-013, SET-014, GATE-006, OD-025, OD-028).** The authorization is a record, not a control. `cpa_authorization_record(company, document_source_id, reference, effective_from, effective_to?, note)` stores the signed document's source reference (Inbox, registered as a source), a reference text and history (each change a new version). There is no approval, activation or per-transaction scope check, and nothing waits for it. SET-014 drafting from a template stays. Financial confirmations and the Owner Gate are unchanged: a CPA operator confirms and approves as the operator. Test (AT-063): registering, replacing and listing authorization records; no tool refuses because a record is absent.

**AI host access (OD-053; cancels CX-02; amends AI-026, AI-032, NFR-018, AD-11).** The customer does not choose an AI provider. The operator uses the supported hosts (Claude, ChatGPT). Kept: each host connects through its own authenticated grant; revocation per connection; company isolation by R0 authorization and RLS; switching host never widens data access (the new host's grant has the same company scope as before or less). No provider-selection page, per-client provider flow or provider-admission test.

## 27. R1 coverage map (rev 0.6, CX-18 and review §3)

Every R1 requirement (127, including NFR-020) has a design reference in this document and a work packet in `TFAI_R1_Work_Packet_Plan.md`. "R0" means the requirement is met by the R0 mechanism named in §0 or the R0 catalogue and R1 only regression-tests it.

| Requirement | Design reference (this document unless named) | Work packet |
|---|---|---|
| CORE-006 | §18 FU-15; §24 FU-21 | WP-03 |
| CORE-007 | §18 FU-15; §24 FU-21 | WP-03 |
| CORE-009 | §18 FU-15; §24 FU-21 | WP-03 |
| CORE-011 | §14 FU-11 | WP-08 |
| CORE-015 | §1; §7 FU-6; §26 FU-23 (single operator) | WP-01 |
| SET-001 | §10 FU-9; §26 FU-23 | WP-01 |
| SET-004 | §5 FU-4 (unified schema, materiality vs ACCEPTED, impact list) | WP-01 |
| SET-005 | §5 FU-4 (unified schema, materiality vs ACCEPTED, impact list) | WP-01 |
| SET-006 | §5 FU-4 (unified schema, materiality vs ACCEPTED, impact list) | WP-01 |
| SET-008 | §5 FU-4 (unified schema, materiality vs ACCEPTED, impact list) | WP-01 |
| SET-011 | §19 FU-16; §21 FU-18 | WP-04 |
| SET-012 | §10 FU-9; §26 FU-23 | WP-01 |
| SET-013 | §26 FU-23 (OD-052 record only) | WP-01 |
| SET-014 | §26 FU-23 (OD-052 record only) | WP-01 |
| SRC-007 | §2 FU-1; §3 FU-2 (common parent) | WP-02 |
| SRC-009 | §2 FU-1; §3 FU-2 (common parent) | WP-02 |
| INT-001 | §4 FU-3 formats | WP-03 |
| INT-002 | §4 FU-3 formats | WP-03 |
| INT-003 | §4 FU-3 | WP-03 |
| INT-004 | §4 FU-3 | WP-03 |
| INT-005 | §4 FU-3 | WP-03 |
| INT-006 | §4 FU-3 | WP-03 |
| INT-007 | §4 FU-3 formats | WP-03 |
| INT-014 | §4 FU-3 | WP-03 |
| INT-015 | §4 FU-3 | WP-03 |
| INT-016 | §3 FU-2 (requests and items) | WP-02 |
| DOC-005 | §4 FU-3; §18 FU-15 (lineage) | WP-03 |
| DOC-006 | §4 FU-3; §18 FU-15 (lineage) | WP-03 |
| DOC-013 | §4 FU-3 formats | WP-03 |
| BNK-002 | §20 FU-17 | WP-05 |
| BNK-004 | §20 FU-17 | WP-05 |
| BNK-005 | §20 FU-17 | WP-05 |
| BNK-006 | §20 FU-17 | WP-05 |
| BNK-008 | §20 FU-17 | WP-05 |
| BNK-009 | §20 FU-17 | WP-05 |
| BNK-010 | §20 FU-17 | WP-05 |
| BNK-011 | §20 FU-17 | WP-05 |
| BNK-013 | §20 FU-17 | WP-05 |
| BNK-014 | §20 FU-17 | WP-05 |
| LED-002 | §21 FU-18 | WP-06 |
| LED-003 | §19 FU-16; §21 FU-18 | WP-04 |
| LED-004 | §21 FU-18 | WP-06 |
| LED-005 | §21 FU-18 | WP-06 |
| LED-006 | §21 FU-18 | WP-06 |
| LED-008 | §21 FU-18 | WP-06 |
| LED-009 | §21 FU-18 | WP-06 |
| CLS-001 | §19 FU-16; §21 FU-18 | WP-04 |
| AP-001 | §22 FU-19 | WP-05 |
| AP-002 | §22 FU-19 | WP-05 |
| AP-003 | §22 FU-19 | WP-05 |
| AP-006 | §22 FU-19 | WP-05 |
| TAX-002 | §23 FU-20; §19 FU-16 | WP-04 |
| TAX-003 | §23 FU-20; §19 FU-16 | WP-04 |
| TAX-025 | §23 FU-20; §19 FU-16 | WP-04 |
| PAY-010 | §22 FU-19 | WP-05 |
| AI-001 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-010 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-012 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-013 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-014 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-018 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-019 | §14 FU-11 | WP-08 |
| AI-021 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-022 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-023 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-024 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-026 | §26 FU-23 (OD-053) | WP-07 |
| AI-029 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-030 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-031 | §7 FU-6; §25 FU-22 | WP-07 |
| AI-032 | §26 FU-23 (OD-053) | WP-07 |
| AI-033 | §15 FU-12 | WP-07 |
| SKL-001 | §25 FU-22 | WP-07 |
| SKL-002 | §25 FU-22 | WP-07 |
| SKL-005 | §25 FU-22 | WP-07 |
| SKL-008 | §25 FU-22 | WP-07 |
| SKL-009 | §18 FU-15 | WP-03 |
| GATE-004 | §14 FU-11 | WP-08 |
| GATE-006 | §26 FU-23 (OD-052 record only) | WP-01 |
| EXC-001 | §24 FU-21; §18 FU-15 | WP-03 |
| EXC-002 | §24 FU-21; §18 FU-15 | WP-03 |
| EXC-003 | §24 FU-21; §18 FU-15 | WP-03 |
| EXC-004 | §24 FU-21; §18 FU-15 | WP-03 |
| EXC-005 | §24 FU-21; §18 FU-15 | WP-03 |
| EXC-008 | §24 FU-21; §18 FU-15 | WP-03 |
| UI-001 | §14 FU-11 | WP-08 |
| UI-002 | §14 FU-11 | WP-08 |
| UI-005 | §14 FU-11 | WP-08 |
| UI-007 | §14 FU-11 | WP-08 |
| UI-008 | §14 FU-11 | WP-08 |
| UI-010 | §14 FU-11 | WP-08 |
| UI-011 | §14 FU-11 | WP-08 |
| UI-012 | §14 FU-11 | WP-08 |
| UI-013 | §14 FU-11 | WP-08 |
| UI-014 | §14 FU-11 | WP-08 |
| UI-015 | §14 FU-11 | WP-08 |
| UI-016 | §14 FU-11 | WP-08 |
| NFR-006 | §8 FU-7, §9 FU-8; BDR (all) | WP-09a/WP-09b |
| NFR-007 | §18 FU-15 | WP-03 |
| NFR-013 | §0 R0; §23 FU-20 (records location kept in settings `company` profile) | WP-01 |
| NFR-015 | BDR §6, §12 (RPO/RTO, region, free-tier facts) | WP-01 |
| NFR-017 | §0 R0; §23 FU-20 (records location kept in settings `company` profile) | WP-01 |
| NFR-018 | §26 FU-23 (OD-053) | WP-07 |
| NFR-019 | §25 FU-22 | WP-07 |
| REL-005 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| YIN-001 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-002 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-003 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-004 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-005 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-006 | §3 FU-2 (requests and items) | WP-02 |
| YIN-007 | §21 FU-18 | WP-06 |
| YIN-009 | §6 FU-5; §19 FU-16 | WP-04 |
| YIN-010 | §6 FU-5; §19 FU-16 | WP-04 |
| OPS-001 | §3 FU-2 (requests and items) | WP-02 |
| OPS-002 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| OPS-003 | §8 FU-7, §9 FU-8; BDR (all) | WP-09a/WP-09b |
| OPS-004 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| OPS-005 | §14 FU-11 (Settings and status); BDR §6 | WP-08 |
| OPS-006 | §10 FU-9 | WP-01 |
| OPS-007 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| OPS-008 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| OPS-009 | §8 FU-7, §9 FU-8; BDR (all) | WP-09a/WP-09b |
| OPS-010 | §10 FU-9 | WP-01 |
| OPS-011 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| OPS-012 | §16 FU-13; §17 FU-14 (evidence record, QA entry, upgrade/rollback) | WP-00 |
| NFR-020 | §4 FU-3 account numbers; §20 FU-17; BDR §1 | WP-01 |
