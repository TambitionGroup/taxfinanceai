# TaxFinanceAI — Target Architecture for the Revised Baseline (Stage 2, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ARCH-S2-001 |
| Revision | 0.1 PROPOSED (2026-12-11) |
| Prepared by | Claude (builder), Stage 2 of the re-review |
| Status | **PROPOSED.** Documents only. Changes no code, schema, configuration or production. Each architecture decision becomes controlling only through the release authorization that uses it |
| Inputs | Product Master BRS rev 0.4 and register (391 rows), Stage 1 Completion Record (commit `88db64e`); ARCH-H1; Worker Design (W-01…W-13); H-2 design rev 6; Known Issues KI-01…KI-20; Owner directives OD-001…OD-034 |
| Companions | `TFAI_Architecture_Decision_Register_S2.md` (decisions AD-01…AD-14), `TFAI_R1_Component_Allocation.csv` (every R1 requirement → component) |
| Verification | Platform facts in §9 were read from the vendors' current documentation on 2026-12-11. Everything else marked "Stage 3" is an assumption until tested |

## 1. What changes and why

The deployed release (R0) has a sound core: a thin Cloudflare Worker, business rules in PostgreSQL functions under forced row-level security, Google sign-in, and byte-proven custody of originals. Stage 1 found five architectural gaps against the revised baseline:

| Gap | Cause in R0 | Requirement |
|---|---|---|
| G1 Intake needs the Owner's command line | H-2 puts all Google Drive access in an Owner-run WSL verifier (KI-01…KI-05, KI-14, KI-15, KI-20) | INT-016, OPS-001, CORE-015 |
| G2 Nothing runs on a schedule outside a chat | The Worker is request-driven; no scheduled component exists | EML-012, OPS-009, YIN-006 |
| G3 No email path | No mail adapter; the Worker makes no Google or Microsoft call by design | EML-001, EML-008, EML-011…EML-013, VEH-018 |
| G4 Recovery is not proven and backups are not files | Phase-1 waiver (KI-09); no file backup | OPS-003, OPS-009, NFR-006 |
| G5 AI-host execution control is implicit | Frozen in-product runtime; host switching relies on database state without a task record | AI-029…AI-032, CORE-015 |

The proposal keeps the R0 core unchanged and adds **one** new runtime component: a Google-side automation agent running in the Owner's own Google account (Google Apps Script). It closes G1–G4 without a server-side Google credential in the Worker and without a paid plan. G5 is closed inside the database by reusing the existing task tables.

## 2. Components

```
            Owner / CPA (single operator)
             │ browser            │ chat
             ▼                    ▼
   ┌──────────────────┐   ┌───────────────────────────┐
   │ Web app (/app/)  │   │ AI hosts: Claude, ChatGPT │  each a separate OAuth client (AI-032)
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
   │ encrypted backup export                         │
   └─────────────────────────────────────────────────┘
            ▲ agent API (narrow tool set, HMAC)
            │
   ┌─────────────────────────────────────────────────┐
   │ K4 Google-side agent (Apps Script, Owner's      │
   │ account, time-driven triggers)                  │
   │ Inbox intake + byte proof │ Gmail labels │      │
   │ Outlook.com via Graph │ Drive backup files      │
   └────────────┬─────────────────────┬──────────────┘
                ▼                     ▼
      K5 Google Drive          K6 Mailboxes (Gmail, Outlook.com)
      Inbox, Processed,        @Corp/Banking, CPA, CRA, Invoice
      Exports, Backups,        (read-only, OD-024)
      Settings files
```

| ID | Component | Responsibility | Status |
|---|---|---|---|
| K1 | AI hosts (Claude, ChatGPT) | Read originals, extract, draft proposals and workpapers through company-scoped tools. No authority of their own (AI-001) | R0, kept |
| K2 | Cloudflare Worker | OAuth 2.1 server and Google sign-in; MCP endpoint; JSON API for the web app; **new** agent API for K4. Business logic stays out (W-01…W-13 kept) | R0, extended |
| K3 | Neon PostgreSQL 17 | Every business, financial and authorization rule; forced RLS; audit; **new** task record, settings versions, backup export | R0, extended |
| K4 | Google-side agent | **New.** Scheduled intake from the Drive Inbox with byte proof, mail retrieval from mapped folders, invoice-to-Drive, settings-file import, encrypted backup files to Drive | New in R1 (mail in R2) |
| K5 | Google Drive | Evidence of record (originals); Processed copies; Exports; **new** Backups and Settings folders | R0, extended |
| K6 | Mailboxes | Gmail and Outlook.com, read-only, only the mapped folders | R2 |
| K7 | Ledger (Wave or other) | Book of record, outside TaxFinanceAI; posting by the operator; exports come back as snapshots (CORE-003) | Unchanged |
| K8 | GitHub | Code, reviews, release records (OPS-007). Not used for production operations | Unchanged |
| K9 | Review environment | **New.** A second Neon branch and a second Worker on workers.dev with synthetic data, for ChatGPT's independent tests through tools (OPS-006) and release restore drills | New in R1 |

What is **not** added: no server, no container runtime, no queue, no workflow engine, no paid service, no custom mailbox integration, no extension of the frozen in-product AI runtime.

## 3. Trust boundaries and identities

| Boundary | Identity | Control |
|---|---|---|
| Operator → K2 (browser) | Google sign-in bound to a provisioned account (W-03, W-04) | Every call rechecked in K3 (W-05) |
| AI host → K2 | OAuth 2.1 grant per host; the client registration records the host (Claude or ChatGPT) | AI-032: the company provider policy is checked in K3 on every tool call, using the host recorded on the grant |
| K4 → K2 | Agent credential per company: an HMAC key held in Apps Script Script Properties, registered in K3 with a fixed narrow tool set (`agent_*` tools only) | Agent tools can register sources, mail items, settings files and fetch encrypted backup chunks. They cannot approve, post, change policy or read business data in clear |
| K4 → Google APIs | Runs as the Owner, with the Owner's own consent to the script (Drive, Gmail, external requests) | Expected to fall under the personal-use exemption from verification (Stage 3 to confirm); no third-party server holds Google data or tokens (§9) |
| K4 → Microsoft Graph | Delegated OAuth for the Owner's personal Microsoft account, least privilege for reading message content (Mail.Read; Mail.ReadBasic does not return bodies or attachments — Stage 3) | Refresh token kept in Script Properties; only mapped folder ids are queried (EML-008) |
| K2 → K3 | Role `tfai_app` over Neon HTTPS | Unchanged |
| Backups | Encrypted in K3 with the Owner's backup **public** key (pgcrypto `pgp_pub_encrypt`) before they leave the database | K4 and Drive only ever hold ciphertext; the private key is never stored in K2, K3, K4 or Git (AD-07) |

Content from documents, emails and AI output remains untrusted data everywhere (CORE rules).

## 4. Key flows

### 4.1 Inbox intake without a command line (INT-016, OPS-001; AD-02, AD-03)

1. The operator drops files into the company's `20-Inbox/`.
2. K4's trigger (every 15 minutes, or on demand from the web app through a "run now" request that K4 picks up on its next poll) lists new Inbox files.
3. For each file K4 performs the H-2 verifier protocol (§4.2 of the H-2 design) itself: it reads metadata and head revision (M1), copies the file into `30-Processed/` server-side, reads the bytes of both files, computes SHA-256 (and checks Drive's MD5), re-reads metadata (M2), and checks the root chain rule.
4. K4 calls `agent_source_register` with the receipt. K3 applies the same predicates as today and writes the verification receipt and custody binding.
5. The operator sees the batch in the web app or chat and confirms it with **one** action (INT-016). Extraction follows (K1).

This replaces the Owner-run WSL verifier with the same protocol run under the same Owner identity, automatically. The H-2 principle "no Google API in the Worker" is kept. The receipt schema gains a `verifier_kind` (`WSL_CLI`, `APPS_SCRIPT`) so history stays comparable.

### 4.2 AI host reads an original (INT-002; AD-05)

The AI host reads the file through its own Google Drive connector, identified by the Drive file id that K3 stores in the custody binding, or through a K2 tool that returns the verified text layer. Whatever the AI extracts is a **claim**: it becomes an extraction record (INT-015) that the operator confirms. Stage 3 tests both hosts on PDF text, scanned PDF, image, DOCX, XLSX and ZIP.

### 4.3 Mail (R2; EML-008, EML-011…EML-013, VEH-018; AD-04)

- The folder map lives in the company settings file (OD-029, §4.6). K4 resolves each mapped folder to a provider id once.
- **Gmail:** K4 searches only by the mapped labels; message content is fetched only for those results.
- **Outlook.com:** K4 calls Microsoft Graph `mailFolders/{id}/messages/delta` per mapped folder only; the delta link is the cursor.
- Each message is registered by provider message id (idempotent, restart-safe); attachments and rendered invoice bodies are written to Drive and pass through the §4.1 byte-proof path; the cursor advances only after K3 acknowledges the registration (EML-012).
- K4 never sends, moves, deletes, labels or marks messages in these folders. Sending (EML-009) is a separate script with its own consent, invoked only with an approved send ticket from K3.

### 4.4 Backups as Drive files (OD-030; OPS-009, OPS-003; AD-06, AD-07)

1. A nightly K4 trigger calls `agent_backup_begin`. K3 creates a consistent snapshot (one `REPEATABLE READ` transaction per export run) of business data, lineage, approvals, audit and settings; original documents are referenced by hash and Drive id, not copied.
2. K3 returns the export in chunks, each encrypted with the Owner's backup public key. K4 writes the chunks and a manifest (chunk hashes, row counts per table, schema version, export time) to `TFAI-Backups-<company or instance>/<date>/`.
3. K4 re-reads each written file, checks its hash against the manifest and reports the result to K3 (`agent_backup_complete`). A failed or missing night is raised as an exception, not silently skipped.
4. Retention (proposed): 14 daily, 8 weekly, 12 monthly, 7 yearly sets, pruned by K4 only within the Backups folder. Neon point-in-time restore supplements but never replaces these files.

### 4.5 Restore drill (OPS-003; AD-08)

- **Per release:** Claude restores the review environment's latest backup files (same code path, review key pair) into a fresh, isolated Neon branch with no outbound credentials, and runs the OPS-003 checks (counts, hashes, source references, lineage, tenant isolation, approval validity, duplicate-free replay). Evidence goes into the release record PRE_DEPLOYMENT stage.
- **Production backups:** integrity is checked automatically every night (manifest). Restorability of production ciphertext is proven by the Owner decrypting one chunk header with the private key once at setup and after any key change (one short step, AD-08 option B). A full production restore happens only with the Owner's authorization (NFR-006).

### 4.6 Settings and profile files (OD-029; SET-008, EML-011; AD-09)

Each company has `00-Settings/tfai-company.yaml` in Drive: profile, fiscal year (YIN-009), designated ledger, sources, connector references (names, not secrets), mail folder map, processing rules. K4 imports a changed file as a new settings version (hash, author, time). K3 validates it; material changes (for example a new mail folder or a changed fiscal year) wait for the operator's confirmation in the Owner Gate. Secrets never appear in the file; the validator rejects anything that looks like a credential.

### 4.7 AI-host task control (AI-029…AI-032, CORE-015; AD-10)

The existing `tfai_task`, `tfai_task_run` and `tfai_task_checkpoint` tables are reused without the frozen lease machinery:
- the task carries the state model of AI-029 and a `generation` (the existing epoch concept);
- every task-scoped write passes `(task_id, generation, expected_version)` and is fenced in K3 (AI-030);
- external operations reuse the existing idempotency keys;
- time-outs are evaluated lazily when the task is read (no scheduler needed): an idle `RUNNING` task past its limit reads as `TIMED_OUT` and can be restarted, which bumps the generation;
- cancel, restart and retry are tools and web actions; nothing needs database intervention.

### 4.8 CPA adjusting entries (OD-027; LED-004, LED-008)

CPA report imported as a source → K1 extracts AJEs as claims → operator confirms → K3 compares with the latest ledger snapshot and lists differences (`IDENTIFIED`) → operator adjusts the external ledger offline → new ledger export dropped in the Inbox → K4 intake → snapshot import → K3 marks matched AJEs `VERIFIED_IN_LEDGER`. Tax-only differences stay in tax workpapers. No component posts to the ledger.

## 5. Data architecture changes (summary)

| Area | Change | Requirement |
|---|---|---|
| Custody | `verifier_kind` on receipts; agent identity on custody events | INT-016 |
| Extraction | `tfai_extraction_record` (source, method, version, fields/lines, confidence, confirmation state) | INT-015, CORE-007 |
| Tasks | AI-029 state model and generation on `tfai_task`; fenced write helper | AI-029…AI-031 |
| Grants | Host label on OAuth grants; provider policy check in `tfai_api_call` | AI-032 |
| Settings | `tfai_settings_version` (company, file hash, parsed content, status) | SET-008, OD-029 |
| Fiscal period | Company fiscal-year table with start and end dates, short periods; statutory periods separate | YIN-009 |
| Mail (R2) | `tfai_mail_item` (provider, folder id, message id, received time, cursor run), unique on provider message id | EML-008, EML-012 |
| Backups | `tfai_backup_run`, manifest, encryption key fingerprint | OPS-009 |
| Release record | Stored in Git (OPS-007), not in the database | OPS-007 |

All new tables are company-scoped with forced RLS, except instance-level backup and agent registration tables, which no MCP tool can read.

## 6. Security and control summary

Kept unchanged: forced RLS per company; Owner Gate bound to version and hash; append-only audit; idempotency; untrusted content as data; no automatic posting, payment, filing or sending; secrets only in platform secret stores (Worker secrets, Apps Script Script Properties).

New risks and their controls:

| Risk | Control |
|---|---|
| K4's agent key leaks | Narrow tool set; HMAC with timestamp and nonce; per-company key; rotation by re-registering; agent calls audited; no read of business data in clear |
| Apps Script consent is broad (the Owner's whole Drive and mailbox) | Scope used is narrowed in code to registered roots and mapped folders; Stage 3 checks whether the script can declare narrower OAuth scopes (`drive.file` is non-sensitive but cannot see files the Owner drops into the Inbox, see §9) |
| Backup files expose data | Encrypted in the database with the Owner's public key; private key never stored with any component |
| Settings file tampering | Versioned import with hash; material changes need confirmation; credentials rejected |
| A host not allowed for the company | AI-032 check on every call |

## 7. Recovery and release (OD-030, OD-033; OPS-007, OPS-008)

- RPO 24 hours (nightly file backup; Neon PITR as supplement), RTO 2 business days. Proposed, to be confirmed with the first drill.
- Release record in Git, stages PRE_DEPLOYMENT → DEPLOYED → ACCEPTED (OPS-007). Rollback: database migrations are additive and backward compatible within a release; a release that cannot be rolled back by redeploying the previous Worker must carry a tested reverse migration.
- The review environment K9 gives ChatGPT a tool-level test target without production access.
- Local BLOCKED states only (OPS-008): a failed nightly backup raises an exception and blocks the next deployment's PRE_DEPLOYMENT stage, not the operator's daily work.

## 8. Cost

All components stay within free tiers on the stated volume (one operator, a few companies, documents up to 20 MiB). Moving byte hashing out of the Worker removes its largest CPU cost (§9: 10 ms CPU per Free invocation). If Stage 3 measures that a K2 or K4 quota is exceeded, the option and its cost go to the Owner with figures before any change.

## 9. Platform facts used (read 2026-12-11) and what Stage 3 must still verify

| Fact | Source | Consequence |
|---|---|---|
| Workers Free: 10 ms CPU per HTTP request and per Cron Trigger; 100,000 requests per day; 50 subrequests per invocation | [Cloudflare Workers limits](https://developers.cloudflare.com/workers/platform/limits/) | Hashing, mail processing and backup chunking cannot run in the Worker on Free; they go to K4 and K3 |
| `gmail.readonly` and `gmail.metadata` are restricted scopes | [Gmail API scopes](https://developers.google.com/workspace/gmail/api/auth/scopes) | A server-side Gmail integration would need restricted-scope verification; K4 avoids this as a personal-use script |
| `drive.file` is non-sensitive; `drive.readonly` and `drive` are restricted | [Drive API scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) | A Worker-held Drive token would either need a restricted scope or could not see files the Owner drops in the Inbox |
| Verification is not required when "you are the only user of your app" or for apps in testing; testing apps have a user cap and a limited refresh-token lifetime; the security assessment applies to apps that store or transmit restricted data through a third-party server | [Restricted scope verification](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification), [OAuth FAQ](https://support.google.com/cloud/answer/13463817?hl=en) | Explains KI-02 (token expiry in Testing). A script running as the Owner holds no refresh token of its own |
| Graph `mailFolder: delta` supports personal Microsoft accounts (least privileged delegated permission Mail.ReadBasic) | [mailFolder: delta](https://learn.microsoft.com/en-us/graph/api/mailfolder-delta?view=graph-rest-1.0) | Folder-scoped incremental retrieval for Outlook.com is available |

**Stage 3 must verify** (assumptions until tested): Apps Script quotas for a consumer Google account (execution time per run, total trigger time per day, URL fetch calls, blob size for 20 MiB files); whether Apps Script triggers keep running without re-consent; whether the script's OAuth scopes can be narrowed; whether Mail.Read is needed for message bodies and attachments on personal accounts and how a personal-account refresh token is kept from Apps Script; whether ChatGPT and Claude can read originals through their Drive connectors or through image results from an MCP tool; pgcrypto availability and export speed on the Neon Free plan; Worker CPU use of the web API.

## 10. Reuse and non-redevelopment

Kept as built: the Worker's OAuth, MCP and refusal design (W-01…W-13), the H-2 receipt and custody model, all database tool functions and their tests, the Owner Gate, readback, exceptions, export. Retired from routine operation (kept for exceptional recovery): the WSL verifier and CLI helpers. Frozen: the in-product AI runtime's leases and provider adapters. Superseded in R1: R2 object storage paths already removed by H-2 (no change).
