# TaxFinanceAI — Target Architecture for the Revised Baseline (Stage 2, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ARCH-S2-001 |
| Revision | 0.3 PROPOSED (2026-12-12): consistency corrections for TFAI-RR-S3-CODEX-001 CX-18 and Owner directives OD-054…OD-056: §4.1 on-demand wake-up replaces polling (OD-046, AD-19), §4.2 binding decided by K3 (AD-05 rev 0.3/0.4), §4.4 single Neon backup set, Drive history and recovery from Drive (AD-06, AD-23, TFAI-BDR-S3-001); the detailed design is FD-S3-001 rev 0.6. Rev 0.2 (2026-12-11): rev 0.1 corrected for review TFAI-RR-S2-REV-001 (S2R1-01…S2R1-08) and Owner directives OD-035…OD-042. Builder revision, not independently re-reviewed |
| Prepared by | Claude (builder), Stage 2 of the re-review |
| Status | **PROPOSED.** Documents only. Changes no code, schema, configuration or production. Each architecture decision becomes controlling only through the release authorization that uses it |
| Inputs | Product Master BRS rev 0.5 and register (395 rows); Stage 1 Completion Record (commit `88db64e`); review TFAI-RR-S2-REV-001 (on commit `afb1e5a`); ARCH-H1; Worker Design (W-01…W-13); H-2 design rev 6; Known Issues KI-01…KI-20; Owner directives OD-001…OD-042 |
| Companions | `TFAI_Architecture_Decision_Register_S2.md` (AD-01…AD-16), `TFAI_R1_Component_Allocation.csv` (every R1 requirement → component), `TFAI_ReReview_S2_REV001_Response.md` (finding-by-finding disposition) |
| Verification | Platform facts in §9 were read from the vendors' current documentation on 2026-12-11. Everything else marked "Stage 3" is an assumption until tested |

## 0. Design rules applied (OD-041, OD-042)

1. Native platform controls first: Google account and Drive permissions, Apps Script `LockService` and Script Properties, PostgreSQL transactions, unique constraints, row-level security and version checks, Neon branches, GitHub. Custom control code only where no native control exists.
2. No new identity service, lock service, lease manager, scheduler, queue or workflow engine. No paid service. Any new material cost goes to the Owner with figures first.
3. Routine work runs automatically. The operator confirms only uncertain items and consequential actions. A problem in one company, period or task stays local to it.
4. Limits are stated honestly. Where a control cannot prove something (for example which AI provider is calling), the document says so.

## 1. What changes and why

The deployed release (R0) has a sound core: a thin Cloudflare Worker, business rules in PostgreSQL functions under forced row-level security, Google sign-in, and byte-proven custody of originals. Stage 1 found five architectural gaps against the revised baseline:

| Gap | Cause in R0 | Requirement |
|---|---|---|
| G1 Intake needs the Owner's command line | H-2 puts all Google Drive access in an Owner-run WSL verifier (KI-01…KI-05, KI-14, KI-15, KI-20) | INT-016, OPS-001, CORE-015 |
| G2 Nothing runs on a schedule outside a chat | The Worker is request-driven; no scheduled component exists | EML-012, OPS-009, YIN-006 |
| G3 No email path | No mail adapter; the Worker makes no Google or Microsoft call by design | EML-001, EML-008, EML-011…EML-014, VEH-018 |
| G4 Recovery is not proven and backups are not files | Phase-1 waiver (KI-09); no file backup | OPS-003, OPS-009, NFR-006 |
| G5 AI-host execution control is implicit | Frozen in-product runtime; host switching relies on database state without a task record | AI-029…AI-032, CORE-015 |

The proposal keeps the R0 core unchanged and adds **one** new runtime component: a Google-side automation agent running in the Owner's own Google account (Google Apps Script). It closes G1–G4 without a server-side Google credential in the Worker and without a paid plan. G5 is closed inside the database by reusing the existing task tables with ordinary version checks.

## 2. Components

```
            Owner / CPA (single operator)
             │ browser            │ chat
             ▼                    ▼
   ┌──────────────────┐   ┌───────────────────────────┐
   │ Web app (/app/)  │   │ AI hosts: Claude, ChatGPT │  separate accounts, separate OAuth grants
   │ static + JSON    │   │ (untrusted clients)       │
   └────────┬─────────┘   └────────────┬──────────────┘
            │ HTTPS                    │ MCP (OAuth 2.1)
            ▼                          ▼
   ┌─────────────────────────────────────────────────┐
   │ K2 Cloudflare Worker (thin adapter, Free plan)  │
   │ OAuth server, MCP, web API, agent API           │
   └────────────────────────┬────────────────────────┘
                            │ SQL over HTTPS (tfai_app)
                            ▼
   ┌─────────────────────────────────────────────────┐
   │ K3 Neon PostgreSQL 17: all business rules,      │
   │ forced RLS, task records, audit, settings,      │
   │ encrypted backup export sets                    │
   └─────────────────────────────────────────────────┘
            ▲ agent API (narrow tool set, signed)
            │
   ┌─────────────────────────────────────────────────┐
   │ K4 Google-side agent (Apps Script, Owner's      │
   │ account, time-driven triggers, LockService)     │
   │ Inbox intake + byte proof │ Gmail API by label │ │
   │ Outlook.com via Graph delta │ Drive backups    │ │
   └────────────┬─────────────────────┬──────────────┘
                ▼                     ▼
      K5 Google Drive          K6 Mailboxes (Gmail, Outlook.com)
      Inbox, Processed,        @Corp/Banking, CPA, CRA, Invoice
      Exports, Backups,        (+ Client for CPA, OD-036)
      Settings files           read-only (OD-024)
```

| ID | Component | Responsibility | Status |
|---|---|---|---|
| K1 | AI hosts (Claude, ChatGPT) with TaxFinanceAI Skills | Read originals, extract, classify, draft proposals and workpapers through company-scoped tools. No authority of their own (AI-001) | R0, kept |
| K2 | Cloudflare Worker | OAuth 2.1 server and Google sign-in; MCP endpoint; JSON API for the web app; **new** agent API for K4. Business logic stays out (W-01…W-13 kept) | R0, extended |
| K3 | Neon PostgreSQL 17 | Every business, financial and authorization rule; forced RLS; audit; **new** task fields, settings versions, agent binding, backup export sets | R0, extended |
| K4 | Google-side agent | **New.** Scheduled intake from the Drive Inbox with byte proof, mail retrieval from mapped folders, invoice-to-Drive, settings-file import, encrypted backup files to Drive | New in R1 (mail in R2) |
| K5 | Google Drive | Evidence of record (originals); Processed copies; Exports; **new** Backups and Settings folders | R0, extended |
| K6 | Mailboxes | Gmail and Outlook.com, read-only, only the mapped folders | R2 |
| K7 | Ledger (Wave or other) | Book of record, outside TaxFinanceAI; posting by the operator; exports come back as snapshots (CORE-003) | Unchanged |
| K8 | GitHub | Code, reviews, release records (OPS-007). Not used for production operations | Unchanged |
| K9 | Development/QA environment | **Maintainer profile only** (OD-037, §7.1): a separate Neon branch or project and a second Worker with synthetic data, for builder tests, ChatGPT's independent tests and recovery drills | New in R1, maintainer only |

What is **not** added: no server, no container runtime, no queue, no workflow engine, no lock or lease service, no paid service, no custom mailbox infrastructure, no extension of the frozen in-product AI runtime.

## 3. Trust boundaries and identities

| Boundary | Identity | Control |
|---|---|---|
| Operator → K2 (browser) | Google sign-in bound to a provisioned account (W-03, W-04) | Every call rechecked in K3 (W-05) |
| AI host → K2 | One OAuth 2.1 grant per AI account; the Owner signs in to each host separately | Every tool call is authorized in K3 for the signed-in account and the company (RLS). The host label recorded at client registration is **client-supplied** and is not proof of the provider (§4.7, AI-032) |
| K4 → K2 | Agent registration per installation, bound in K3 to an explicit set of companies and their current registered roots (§4.1.1). Signing key in Apps Script Script Properties | `agent_*` tools only; request signature with timestamp and single-use nonce; refused when the agent is revoked, the company is outside its binding, or the root is not current. Cannot approve, post, change policy or read business data in clear |
| K4 → Google APIs | Runs as the Owner, with the Owner's own consent to the script; scopes declared explicitly in the manifest (`drive`, `gmail.readonly` via the Gmail API advanced service, `script.external_request`) | No third-party server holds Google data or tokens. Whether the "only user of the app" exemption applies to a script that declares a restricted scope is a Stage 3 check (§9) |
| K4 → Microsoft Graph | Delegated OAuth for the Owner's personal Microsoft account, least permission that returns the needed content (Stage 3: Mail.ReadBasic vs Mail.Read) | Refresh token in Script Properties; only mapped folder ids are queried (EML-008) |
| K2 → K3 | Role `tfai_app` over Neon HTTPS | Unchanged |
| Backups | Encrypted in K3 with the Owner's backup **public** key (pgcrypto `pgp_pub_encrypt`) before they leave the database | K4 and Drive only ever hold ciphertext; the private key is never stored in K2, K3, K4 or Git (AD-07) |

Content from documents, emails and AI output remains untrusted data everywhere (CORE rules).

## 4. Key flows

### 4.1 Inbox intake without a command line (INT-016, OPS-001, SRC-009; AD-02, AD-03, AD-15)

1. The operator drops files into the company's Inbox folder. For a CPA installation this is the client's own subfolder `20-Inbox/<client>/` (OD-035, §4.1.2).
2. *Rev 0.3 (OD-046, AD-19; supersedes the rev 0.2 15-minute polling):* intake runs on demand. K3 records an intake request (AI chat, *Process Inbox*, upload, Yearly-Intake) and sends one signed wake-up to the K4 web app, which schedules a one-off trigger; an optional hourly scan is OFF by default (FD-S3-001 rev 0.6 FU-2). The run takes the script lock (`LockService.getScriptLock()`); if another run holds it, the new run ends without work. It then lists new files in each **registered** Inbox root.
3. For each file K4 runs the H-2 verifier protocol itself: metadata and head revision (M1); server-side copy into the matching `30-Processed/` folder; bytes of both files read; SHA-256 computed and Drive's MD5 checked; metadata re-read (M2); root-chain rule checked.
4. K4 calls `agent_source_register` with the receipt. K3 applies the same predicates as today, plus the binding checks of §4.1.1, and writes the immutable receipt and custody binding. The receipt schema gains `verifier_kind` (`WSL_CLI`, `APPS_SCRIPT`) and the root version it was checked against.
5. Registration is automatic. Clear items go straight to extraction (K1) and draft production. Only uncertain items (unknown company, suspected duplicate, unreadable file, failed predicate) are put in front of the operator as targeted confirmations or local exceptions. The operator may still confirm a whole batch in one action (INT-016), but no batch waits indefinitely for it, and an exception in one company does not hold up another (S2R1-06).

The H-2 principle "no Google API in the Worker" is kept. The WSL verifier stays available for exceptional recovery.

#### 4.1.1 Agent binding, replay and revocation (S2R1-01)

All controls below are database constraints or Apps Script built-ins, not a new module:

| Concern | Control |
|---|---|
| Company scope | `tfai_agent_binding(agent_id, company_id, status)`; every agent call names the company; K3 refuses a company outside the binding |
| Current roots | Each registered root carries a version; a receipt is accepted only if the Inbox/Processed folder ids are the company's current roots. A root change in settings (§4.6) bumps the version; receipts already written keep the version they were checked against |
| Replay | Signature over timestamp, nonce and body; nonce kept in a table with a unique constraint and a short time window; a replayed call fails on the constraint |
| Overlapping triggers | `LockService` script lock in K4; in K3 a unique constraint on (company, Drive file id, head revision) for receipts, so a second run of the same file is an idempotent no-op |
| Partial failure | Every step is restartable: K3 records what is registered; the next run re-observes the file and either completes or raises a recovery observation (H-2 §7 semantics kept) |
| Revocation | Setting the binding to `REVOKED` refuses all further calls at once. The Owner can also remove the script's access in the Google account (native control). Re-registration issues a new key |

#### 4.1.2 CPA client folders (OD-035; SRC-009)

```
<CPA Drive>/TaxFinanceAI/
  00-Settings/<client>/tfai-company.yaml
  20-Inbox/<client>/          ← registered root of that client company
  30-Processed/<client>/      ← registered Processed root of that client company
  40-Exports/<client>/
  TFAI-Backups/
```

Each client subfolder is registered as that company's root by its stable Drive folder id. The common parent (`20-Inbox/`) is never a root, so a file can belong to one company only. Drive permissions and RLS stay as they are. Existing single-company installations keep their layout; nothing is migrated in bulk.

### 4.2 AI host reads an original, bound to the receipt (INT-002, INT-015; AD-05; S2R1-05)

The AI host reads the verified copy in `30-Processed/` through its own Drive connector, by the file id that K3 stores in the custody binding. Every extraction is recorded as a **claim** (INT-015) that names the source id, the Drive file id and, when the connector exposes them, the MD5 checksum or revision the host read.

- *Rev 0.3:* K3, not the host, decides the binding (AD-05): `BOUND` when the SHA-256 of the bytes read equals the receipt of that exact Processed copy, or, without a SHA-256, when the copy revision and any MD5 both match; any contradiction or missing metadata gives `UNBOUND`. Method `PARSER` and state `VALIDATED` are written only by K3 (FD-S3-001 FU-3). The rev 0.2 wording "MD5 or revision equals the receipt" is superseded.
- An `UNBOUND` extraction stays unverified. Its figures are not treated as verified data: drafts built from it carry the flag, and the operator confirms the specific values before anything consequential uses them.

TaxFinanceAI cannot govern what the host's own connector can read elsewhere; it governs only what it accepts. Stage 3 checks, for both hosts, which file types are readable (PDF text, scanned PDF, image, DOCX, XLSX, ZIP) and whether the connector returns MD5 or revision.

### 4.3 Mail (R2; EML-008, EML-011…EML-014, VEH-018; AD-04; S2R1-04)

- The folder map lives in the company settings (§4.6): @Corp/Banking, CPA, CRA, Invoice, and for a CPA installation @Corp/Client (OD-036). There is no web editor for the map in R1. K4 resolves each mapped folder to a provider id once and stores the id.
- **Gmail:** K4 uses the Gmail API advanced service with the declared `gmail.readonly` scope, not `GmailApp` (which needs the broad `https://mail.google.com/` scope). It lists **messages** (not threads) by `labelIds` of the mapped labels, so a message is in scope only if that message carries the label. Incremental reading uses the history id with a label filter; if the history id has expired, K4 re-lists the label and relies on idempotent registration.
- **Outlook.com:** K4 calls Microsoft Graph `mailFolders/{id}/messages/delta` for each mapped folder only, follows `nextLink` pages to the end, and keeps the `deltaLink` as the cursor. If the delta token is rejected as expired, K4 runs a full resync of that folder; registration stays idempotent. A message moved out of a folder is not deleted from TaxFinanceAI; a message moved in later is picked up by the next delta.
- Each message is registered by provider message id under a unique constraint, so retries, resyncs and late mail cannot create duplicates. Attachments and rendered invoice bodies are written to Drive and go through the §4.1 byte-proof path. A cursor advances only after K3 acknowledges every registration in that page (EML-012).
- **Client folder (CPA):** a message in @Corp/Client is routed to a client company by configured mapping (sender address or domain, client reference) and evidence. If the client cannot be determined, it becomes a local exception for that message only (EML-014).
- K4 never sends, moves, deletes, labels or marks messages. Sending (EML-009) is a separate script with its own consent, used only with an approved send ticket from K3.

Mail is R2 work. Nothing in this section blocks R1.

### 4.4 Backups as Drive files (OD-030; OPS-009; AD-06, AD-07; S2R1-03)

1. A nightly K4 trigger calls `agent_backup_begin`. In **one** database transaction K3 reads every table in the backup scope, serializes it, encrypts it with the Owner's backup public key, and writes the encrypted chunks and the manifest into an export-set table. When the transaction commits, the export set is complete and immutable; it represents a single snapshot. K4 then fetches the chunks one by one over separate HTTP calls. Because the chunks no longer change, the set stays consistent however long the fetching takes. (A `REPEATABLE READ` transaction cannot be held open across HTTP calls on Neon's HTTP driver; rev 0.1 was wrong to imply it.)
2. Scope: business data, settings versions, lineage, approvals, audit, custody receipts and bindings, task records. Original documents are referenced by Drive id and SHA-256; they are not copied (see 5 below).
3. The manifest records: export-set id, snapshot time, schema version, application release, the encryption key fingerprint, and per table the row count and per chunk the SHA-256 of the ciphertext.
4. K4 writes the chunks and manifest to `TFAI-Backups/<date>/`, re-reads each file, checks the hash and calls `agent_backup_complete`. *Rev 0.3 (OD-055, CX-14; supersedes `VERIFIED` and the immediate deletion):* K3 compares the reported hashes and marks the set `COMPLETE`; a key-id check proves nothing about decryptability, which only a drill proves (`RESTORE_VERIFIED`). Neon keeps that one set until the next night, when K4 re-verifies it in Drive and K3 releases its storage before the next set is made; Neon never holds two sets (TFAI-BDR-S3-001 §3–§4). A failed or missing night raises an exception, not a silent skip.
5. **Originals:** H-2 already keeps two copies of each original (Inbox and the verified Processed copy) and their SHA-256 in the receipts. Both are in the same Google account, so they are **not** independent of that account. The residual risk is loss of the Google account itself; it is recorded, not hidden. A no-cost mitigation is the Owner's own periodic Google Takeout of the TaxFinanceAI folder; it is optional and outside the product.
6. Retention (OD-055): 14 daily, 8 weekly, 12 monthly, 7 yearly sets (one set may count for several), pruned by K4 only inside `TFAI-Backups/`, to the Drive trash. The newest complete set and the **most recent restore-verified set** (§4.5) are never pruned, whatever their age. Full recovery from Drive alone into a fresh Neon database follows the 18-step runbook (OD-056, TFAI-BDR-S3-001 §11). Neon point-in-time restore supplements but never replaces the files.
7. Key custody: the Owner generates the key pair once and keeps the private key offline (AD-07). It is never stored in K2, K3, K4, Drive or Git. Losing it makes the backup files unusable; this is stated in the Owner setup note.

### 4.5 Restore drill (OPS-003; AD-08; OD-040; S2R1-03)

| Drill | Where | Who executes | What it proves |
|---|---|---|---|
| Release drill | K9 (maintainer profile) with synthetic data and a test key pair | Claude as builder test; **ChatGPT independently executes and verifies** within its authorized tools (OD-040) | The complete restore path: a full export set restored into a fresh, isolated Neon branch or database with no outbound credentials; then the OPS-003 checks: row counts and hashes against the manifest, schema/version compatibility, source references and SHA-256 of originals, lineage, company isolation, revalidation of current authorizations, approvals still bound to their versions, quarantine of anything that fails, and duplicate-free replay of intake |
| Nightly integrity | Production | K4 and K3 automatically | Every set is complete, unchanged and encrypted to the right key. It does **not** prove that production data restores |
| Production restore | Production | Only with the Owner's authorization (NFR-006) | The real restore, if ever needed |

If ChatGPT's tools cannot run the release drill, the record says `BLOCKED` or `NOT_EXECUTED`; builder evidence is not presented as independent proof (OD-040). A missing independent drill gates the recovery part of release readiness only, not unrelated work (S2R1-03).

### 4.6 Settings and profile files (OD-029; SET-008, EML-011; AD-09; S2R1-08)

- **One editing input:** each company has `00-Settings/tfai-company.yaml` (for a CPA, `00-Settings/<client>/`): profile, fiscal year (YIN-009), historical intake window (YIN-010), designated ledger, sources and roots, connector references (names, not secrets), mail folder map, processing rules.
- **One authority:** the accepted settings version in K3 is what the product uses. The file is the only place to edit; there is no second editable copy.
- **Synchronization is one-way:** K4 imports a changed file (new hash) as a pending version. K3 validates it. Non-material changes are accepted automatically; material changes (new mail folder, changed root, changed fiscal year) wait for one confirmation in the Owner Gate. Until then the previous accepted version stays in force. The accepted version records the file hash, so drift is visible.
- Secrets never appear in the file; the validator rejects anything that looks like a credential.

### 4.7 AI-host task control (AI-029…AI-032, CORE-015; AD-10, AD-11; OD-041; S2R1-02)

Kept deliberately small for one operator:
- The existing `tfai_task`, `tfai_task_run` and `tfai_task_checkpoint` tables are the durable handoff record. A host that stops can be replaced by another host, which reads the task and its last checkpoint and continues.
- Each task-scoped write passes the task's `expected_version`; K3 refuses a stale write in the same transaction (ordinary optimistic concurrency). Financial writes keep their existing idempotency keys and Owner Gate.
- Time-outs are evaluated lazily when the task is read; an idle `RUNNING` task past its limit reads as `TIMED_OUT` and can be restarted. Cancel, restart and retry are tools and web actions.
- **Provider identity, honest limit:** the host label is taken from the OAuth client registration, which the client supplies. It is a useful record and catches mistakes, but it does not prove which provider is calling. The real controls are that each AI account signs in separately, the Owner can revoke each grant, and every call is authorized for the account and company in K3. Provider policy (AI-032) is documented as a best-effort control on that basis.
- No lease, lock, scheduler, identity service or workflow engine is added.

### 4.8 CPA adjusting entries (OD-027; LED-004, LED-008)

CPA report imported as a source → K1 extracts AJEs as claims → operator confirms → K3 compares with the latest ledger snapshot and lists differences (`IDENTIFIED`) → operator adjusts the external ledger offline → new ledger export dropped in the Inbox → K4 intake → snapshot import → K3 marks matched AJEs `VERIFIED_IN_LEDGER`. Tax-only differences stay in tax workpapers. No component posts to the ledger.

### 4.9 Yearly-Intake responsibilities (YIN-001…YIN-010; OD-038, OD-039; S2R1-08)

| Step | Responsible component |
|---|---|
| Fiscal year per company, any month-end, short or special periods; statutory periods kept separate | K3 company fiscal-period table, from settings (YIN-009) |
| Retrieval window: configurable start before the fiscal-year start; no fixed lookback | Settings (YIN-010) → K4 retrieves Drive and mail items in the window |
| Byte proof, registration, duplicate prevention | K4 + K3 (§4.1) |
| Reading, classification, extraction, Skill execution | K1 with TaxFinanceAI Skills, bound to receipts (§4.2) |
| Attribution to a fiscal period (separate from retrieval date); refusal of cross-period posting proposals | K3 |
| Ledger reconciliation against snapshots; posting | K3 compares; operator posts in K7 |
| Reports, workpapers, instalments | K3 data, K1 drafting, operator confirmation |
| Progress view and local exceptions | Web app via K2, K3 worklist |

## 5. Data architecture changes (summary)

| Area | Change | Requirement |
|---|---|---|
| Custody | `verifier_kind` and root version on receipts; unique (company, Drive file id, head revision); agent identity on custody events | INT-016 |
| Agent | `tfai_agent_binding` (agent, company, status), nonce table with unique constraint | INT-016, S2R1-01 |
| Roots | Root version per registered root; client subfolder roots for CPA | SRC-009 |
| Extraction | `tfai_extraction_record` (source, Drive file id, revision or MD5 read, BOUND/UNBOUND, fields/lines, confidence, confirmation state) | INT-015, CORE-007 |
| Tasks | AI-029 state model and `expected_version` check on `tfai_task` | AI-029…AI-031 |
| Grants | Client-supplied host label on OAuth grants, documented as a record, not proof | AI-032 |
| Settings | `tfai_settings_version` (company, file hash, parsed content, PENDING/ACCEPTED/REJECTED) | SET-008, OD-029 |
| Fiscal period | Company fiscal-period table (start, end, type: regular, short, special); intake window separate | YIN-009, YIN-010 |
| Mail (R2) | `tfai_mail_item` (provider, folder id, message id unique, received time, routed company), cursor per folder | EML-008, EML-012, EML-014 |
| Backups | `tfai_backup_set` (manifest, key fingerprint, status, restore-verified flag), transient chunk table | OPS-009 |
| Release record | Stored in Git (OPS-007), not in the database | OPS-007 |

All new tables are company-scoped with forced RLS, except instance-level backup, agent and nonce tables, which no MCP tool can read.

## 6. Security and control summary

Kept unchanged: forced RLS per company; Owner Gate bound to version and hash; append-only audit; idempotency; untrusted content as data; no automatic posting, payment, filing or sending; secrets only in platform secret stores (Worker secrets, Apps Script Script Properties).

New risks and their controls:

| Risk | Control |
|---|---|
| K4's agent key leaks | Narrow tool set; signature with timestamp and single-use nonce; company binding and current-root check; immediate revocation; agent calls audited; no read of business data in clear |
| Apps Script consent is broad (the Owner's whole Drive) | Code restricted to registered roots; Stage 3 checks whether a narrower scope works for files the Owner drops in (`drive.file` cannot see them, §9) |
| Mail scope too broad | Gmail API with `gmail.readonly`, message-level label filter; Graph per-folder delta; never `GmailApp` |
| AI reads a different version than the verified one | Extraction bound to receipt or kept UNBOUND (§4.2) |
| Backup files expose data | Encrypted in the database with the Owner's public key; private key offline with the Owner |
| Backups exist but do not restore | Complete restore drill per release, executed independently by ChatGPT (OD-040); last verified set never pruned |
| Loss of the Google account | Residual risk, recorded; optional Owner Takeout |
| Settings file tampering | Versioned import with hash; material changes need confirmation; credentials rejected |
| A host label is spoofed | Not prevented; limited by per-account grants, revocation and company authorization (§4.7) |

## 7. Recovery, release and deployment profiles (OD-030, OD-033, OD-037; OPS-003, OPS-006…OPS-010)

- RPO 24 hours (nightly file backup; Neon PITR as supplement), RTO 2 business days. Proposed, to be confirmed with the first drill.
- Release record in Git, stages PRE_DEPLOYMENT → DEPLOYED → ACCEPTED (OPS-007). Rollback: database migrations are additive and backward compatible within a release; a release that cannot be rolled back by redeploying the previous Worker must carry a tested reverse migration.
- Local BLOCKED states only (OPS-008): a failed nightly backup raises an exception and blocks the next deployment's PRE_DEPLOYMENT stage, not the operator's daily work. A missing independent recovery drill blocks the recovery part of release readiness only.

### 7.1 Deployment profiles (OD-037; OPS-010)

| Profile | Persistent databases | Extra |
|---|---|---|
| Ordinary Owner/User | One production database | A temporary isolated branch only when a restore is needed |
| CPA | One production database; clients are companies under RLS | Same |
| Maintainer who also uses the product | Production and development/QA (K9), separated by Neon project or branch; QA holds synthetic data only | K9 hosts builder tests, ChatGPT's independent tests and release drills |

Installation scripts and documentation do not assume the maintainer topology. Neon-native isolation is preferred, subject to the free-tier capacity check in Stage 3.

## 8. Cost

Target: zero additional cost. All components should stay within free tiers on the stated volume (one operator, a few companies, documents up to 20 MiB), but this is a target, not a demonstrated capacity. Moving byte hashing out of the Worker removes its largest CPU cost (§9). If Stage 3 measures that a K2, K3 or K4 quota is exceeded, the option and its cost go to the Owner with figures before any change.

## 9. Platform facts used (read 2026-12-11) and what Stage 3 must still verify

| Fact | Source | Consequence |
|---|---|---|
| Workers Free: 10 ms CPU per HTTP request and per Cron Trigger; 100,000 requests per day; 50 subrequests per invocation | [Cloudflare Workers limits](https://developers.cloudflare.com/workers/platform/limits/) | Hashing, mail processing and backup chunking cannot run in the Worker on Free; they go to K4 and K3 |
| `gmail.readonly` and `gmail.metadata` are restricted scopes | [Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes) | A server-side Gmail integration would need restricted-scope verification; K4 runs as the Owner |
| `GmailApp` requires the `https://mail.google.com/` scope; the Gmail API lists messages by `labelIds` | [GmailApp](https://developers.google.com/apps-script/reference/gmail/gmail-app), [users.messages.list](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages/list) (cited by the reviewer) | K4 uses the Gmail API advanced service with `gmail.readonly` |
| `drive.file` is non-sensitive; `drive.readonly` and `drive` are restricted | [Drive API scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) | A Worker-held Drive token would either need a restricted scope or could not see files the Owner drops in the Inbox |
| Verification is not required when "you are the only user of your app" or for apps in testing; the security assessment applies to apps that store or transmit restricted data through a third-party server | [Restricted scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification), [OAuth FAQ](https://support.google.com/cloud/answer/13463817?hl=en) | Explains KI-02 (token expiry in Testing). A script running as the Owner holds no refresh token of its own |
| Graph `mailFolder: delta` and `message: delta` support personal Microsoft accounts | [mailFolder: delta](https://learn.microsoft.com/en-us/graph/api/mailfolder-delta?view=graph-rest-1.0), [message: delta](https://learn.microsoft.com/en-us/graph/api/message-delta?view=graph-rest-1.0) | Folder-scoped incremental retrieval for Outlook.com is available |

### 9.1 Stage 3 verification list (S2R1-07)

Each item is run with native tools and existing test surfaces on synthetic data, and the actual result, limitation and any cost alternative are recorded. No item needs a separate Owner approval per test; any new cost or production action does.

| # | Item | Pass condition |
|---|---|---|
| V-01 | Apps Script quotas on a consumer account: run time, daily trigger time, URL fetch count, 20 MiB blobs, SHA-256 speed | A 20 MiB file is proven within one run; daily volume fits the quota |
| V-02 | Trigger persistence and re-consent; behaviour when a restricted scope is declared by a personal script | Triggers keep running after first consent; no verification wall |
| V-03 | Agent binding: wrong company, stale root, revoked agent, replayed call, two overlapping runs | Each is refused or is an idempotent no-op; no duplicate receipt |
| V-04 | H-2-equivalent receipts: same synthetic set through K4 and through the WSL verifier | Equal hashes and receipt fields except `verifier_kind` |
| V-05 | Interrupted-run recovery: kill a run mid-copy and mid-registration | Next run completes or raises a recovery observation; nothing lost or doubled |
| V-06 | Host reading and extraction binding: both hosts, six file types; MD5/revision exposure | Readable types listed; BOUND/UNBOUND behaves as §4.2 |
| V-07 | AI handoff: host A stops, host B continues; stale write from host A | Continuation from checkpoint; stale write refused |
| V-08 | Settings: one file, pending → accepted; material change waits; credential rejected | As §4.6 |
| V-09 | Fiscal periods and historical window: non-calendar year-end, short period, window starting before the year, re-run | Correct attribution; no duplicates; no cross-period proposal |
| V-10 | Full backup and restore: consistent export set, manifest, key check, complete restore into an isolated branch, OPS-003 checks; ChatGPT executes independently (OD-040) | All checks pass, or the gap is recorded |
| V-11 | QA isolation (maintainer profile): K9 cannot reach production data or keys | Confirmed by configuration and a refused access test |
| V-12 | Ordinary web authorization: each web action rechecked in K3 | Refusals for wrong company or role |
| V-13 | Mail (R2): Gmail message-level label scope, history expiry; Graph paging, delta expiry and resync, moved and late mail; Client folder routing | No out-of-folder message read; no duplicate; ambiguous client is a local exception |
| V-14 | Neon Free: pgcrypto availability, export time and transient storage for one company; branch for drills | Fits the free allowance or an option with cost is reported |
| V-15 | Worker CPU of the web and agent APIs on Free | Under 10 ms per call, or an option is reported |

## 10. Reuse and non-redevelopment

Kept as built: the Worker's OAuth, MCP and refusal design (W-01…W-13), the H-2 receipt and custody model, all database tool functions and their tests, the Owner Gate, readback, exceptions, export. Retired from routine operation (kept for exceptional recovery): the WSL verifier and CLI helpers. Frozen: the in-product AI runtime's leases and provider adapters. Superseded in R1: R2 object storage paths already removed by H-2 (no change).
