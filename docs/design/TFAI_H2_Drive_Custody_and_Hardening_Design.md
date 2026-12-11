# TFAI H-2: original custody in the Owner's Google Drive, deployment hardening, dual-channel approval

| Field | Value |
|---|---|
| Status | Design **revision 6** (2026-11-30), the consolidated specification of revision 5 with the REV-020 corrections applied in place. Independently reviewed: TFAI-MVP-REV-CHATGPT-021, **APPROVE** at design level (stored at `aa5aecf`). Implementation authorized by TFAI-DEC-MVP-DEV-06G (parts I-1 to I-5); part I-1 implemented, see `docs/design/TFAI_H2_I1_Build_Note.md`. The normative text below is unchanged |
| Decisions | `governance/decisions/TFAI-DEC-MVP-DEV-06F.md` D-01 to D-16 (fixed) |
| Reviews answered | REV-017 (rev 2), REV-018 (rev 3), REV-019 (rev 4), REV-020 (rev 5). Dispositions in §14 |
| Amends | ARCH-H1 §1–§2 (R2); `docs/design/TFAI_Worker_Design.md` W-06 to W-12; FSD FC-02.01, FC-10.03/04, FC-10.07 |
| References (read-only, D-11) | Balnexa `eea42d5`; zos-agent-MPBSDP `4c5394e`; personal-ai-assistant `71ce6a7` |
| Data | Targets real data (D-14), admitted only through §11. Repository, tests and fixtures stay synthetic. No payment method on any service (D-01) |

Normative words: **must**, **must not**, **may**. Where this text and an older revision differ, this text applies.

## 1. Principles

1. **Claims vs evidence.** The AI (Claude, through its Google Drive connector) produces *claims*: file ids, names, batch plans, proposals. Only the **Owner-run verifier** (§4) turns a claim into *evidence*. PostgreSQL enforces every financial and authorization invariant. The Worker is an interface only.
2. **No Google API in the runtime.** The Worker and the database make no Google Drive call and hold no Google Drive credential. Google sign-in in the Worker uses `openid email` only.
3. **No card (D-01).** Workers Free, Workers KV Free, Neon Free, Google Drive and Google Cloud (installed-app OAuth in the mode selected by the Owner's compliance decision, Personal or External/Testing: §4.2, §11.2; H2R6-N01) are used without a payment method. Any step that asks for billing details, a paid plan, a paid AI call, a second Claude custom connector beyond the plan's allowance, or quota beyond a free tier **stops** for the Owner. R2 is removed (§12).
4. **History is never rewritten.** Verification receipts, custody events, admission and compliance records are append-only.

## 2. Folders and roots

### 2.1 Folders per company (D-02, D-03)

| Folder | Registered role | Written by |
|---|---|---|
| `20-Inbox/` | `INBOX` | **Owner only**. Nothing else renames, moves, edits, trashes or cleans it |
| `30-Processed/` | `PROCESSED` | AI (Claude Drive connector, server-side copy) and the Owner for recovery (§7) |
| `TFAI-Exports-<company>/` (at the top of My Drive, created by the export writer, §8.1) | `EXPORTS` | Export writer only, one sub-folder per export |
| `00-Governance/` | — | AI; the Owner publishes |

Inbox separation is procedural (the AI acts with the Owner's Google identity) and is backed by detection: the verifier and the sweep check the Inbox original on every observation.

### 2.2 Root registry (H2-B04, H2R3-B03)

Table `tfai_drive_root(company_id, role, folder_id, root_version, valid_from, valid_to, registered_by)`, written only by the Operator CLI, never readable or writable by MCP tools.

- `tfai_root_register` runs under one transaction-level advisory lock `tfai_root_lock_key()` (registrations are serialized).
- A folder id appears at most once across all companies and roles (unique index on current rows). One current root per (company, role).
- At registration the CLI reads the folder (`mimeType = application/vnd.google-apps.folder`, not trashed) and its full ancestor chain. It refuses if any current registered root of any company is an ancestor or a descendant of it.
- **Complete chain.** For any file or folder, its *complete chain* is the list of folder ids from its parent up to the top of the Owner's Drive (the `My Drive` root folder), read live (`files.get` on each ancestor). Shared-drive items and items with more than one parent are refused.
- **Chain rule (every observation).** The complete chain of an accepted file must contain **exactly one** current registered root, and it must be the claimed company's current root of the required role. A claimed root that was later moved beneath another registered root therefore fails (two registered roots in the chain), and so does a file under a nested foreign root. The complete chain is read at M1 and at M2 (§4.2). The commit transaction receives the observed complete chain and re-checks the rule and every `root_version` against the registry. The database transaction does not make the Drive observation atomic; the claim is limited to the M1–M2 observations (§4.2).
- **Registration overlap.** Under the registration lock, `tfai_root_register` reads the complete chain of the new folder and, live, the complete chains of all current roots, and refuses if the new folder is in any existing root's chain or any existing root is in the new folder's chain (both directions).
- A root change (new version) sets the custody of every source of that company bound under the old root to `UNCONFIRMED` (audited) until the sweep confirms it under the new root.

## 3. Data model

| Object | Content | Mutability |
|---|---|---|
| `tfai_source_record` | company, kind, name, `batch_id`, `integrity_state`, `sha256`, `size_bytes`, text (via `tfai_source_text`), extraction state | `integrity_state` changes only `PENDING → VERIFIED | REJECTED`; `sha256`/`size_bytes` set once |
| `tfai_verification_receipt` | source, inbox and copy file ids, observed head revisions, M1/M2 times, chain folder ids, `root_version`, SHA-256, MD5, size, provider-checksum presence and comparison per file (H2R4-N01), verifier version, release digest, receipt schema version, execution id | append-only, immutable |
| `tfai_custody_binding` | source, binding no., kind `ORIGINAL | RECOVERED`, per file (copy; and Inbox original for `ORIGINAL`): file id, observed head revision, size, SHA-256; root versions; receipt id; created | append-only; the **active binding** is the highest binding no.; an initial `AVAILABLE` observation is inserted in the same transaction as the binding (H2R5-N02) |
| `tfai_custody_observation` | binding, observation time, result (§6), complete chain ids, root versions, sweep run id | append-only; ordered by (binding no., observed_at, id); an observation of a superseded binding never changes the derived state (H2R5-N02) |
| `tfai_custody_state` (derived view) | per source: active binding, `custody_state`, `custody_confirmed_at` | derived from the two tables above, never stored by hand |

**Integrity** answers "were these exact bytes proven?" and is immutable once `VERIFIED`. **Custody** answers "is a copy of these exact bytes recoverable now, where we registered it?" and refers only to the active binding. The states `MISSING` and integrity-`CHANGED` of earlier revisions do not exist.

`custody_state` of the active binding, from its latest observation:

| State | Condition |
|---|---|
| `AVAILABLE` | Latest observation found the binding's object with the bound head revision (and, for the original binding, the Inbox original likewise), not trashed, chain rule satisfied, current root version |
| `CHANGED` | Head revision or checksum of the bound object differs from the binding |
| `RELOCATED` | Same revision, chain rule fails (moved) |
| `UNAVAILABLE` | `403`/`404` or other access failure (a 404 never means deleted) |
| `DELETED` | `trashed = true` observed, or an audited Owner disposition |
| `UNCONFIRMED` | No `AVAILABLE` observation within the freshness window `W` (default 7 days, Operator-set), or the root version changed |

A new binding (recovery, §7) starts `AVAILABLE` with `custody_confirmed_at` = its verification time.

## 4. Registration

### 4.1 Flow

1. **Plan (AI).** List `20-Inbox`, compare with `source_list` by `inbox_file_id`, show the Owner the batch plan, and wait for explicit confirmation; then `source_batch_open` (idempotent by `batch_id`).
2. **Copy (AI).** Server-side copy into `30-Processed`; `source_candidate(batch_id, inbox_file_id, copy_file_id, name, kind)` creates a `PENDING` source. A candidate is a claim; nothing can use it.
3. **Verify (Owner).** `tfai_source_verify --batch <id>` on the Owner's computer (§4.2).
4. **Orphans.** `tfai_source_verify --batch <id> --report` lists copies without candidates and candidates without copies; nothing is deleted.

### 4.2 Verifier protocol (H2-B01, H2R3-B01)

The verifier is a deterministic Operator command on the Owner's computer: installed-app OAuth client in the Owner's own Google Cloud project, scope `drive.readonly`. The OAuth mode (Google *Personal* mode, available only when the project is created and limited to the creator's account, or *External / Testing* with the Owner as sole test user, whose refresh tokens expire after 7 days) is part of the Owner's compliance decision (§11.2). On an expired or revoked token every command stops with `E-DRIVE-REAUTH` and asks the Owner to sign in again (H2R5-N01); credentials in the OS credential store (`keyring`; owner-only file fallback); credentials and document bytes never logged (H2R3-N01). It writes through the Operator role.

For the Inbox original and the copy, independently:
1. **M1:** `files.get` metadata (`headRevisionId`, `size`, `md5Checksum`, `sha256Checksum`, `mimeType`, `trashed`) and the ancestor chain (§2.2).
2. **Media:** `files.get?alt=media` streamed into SHA-256 and MD5, counting bytes, limit 20 MiB.
3. **M2:** same as M1.
4. Accept only if: M1 = M2 on every field and chain; byte count = `size`; SHA-256 (and MD5) equal the provider checksums where Drive returns them (presence and comparison recorded); type is `text/csv`, `text/plain` or `application/pdf` (Google-native types and shortcuts refused); chain rule holds.

The receipt claims only that the bytes read between M1 and M2 had that hash while the head revision was the one observed; it never claims a pinned revision or an atomic Drive snapshot (H2R4-N01).

Then: both files' SHA-256 and size must be equal. For `STATEMENT_CSV` and `LEDGER_SNAPSHOT`: strict UTF-8 decoding of the verified bytes, no line-ending normalisation, BOM kept in the bytes; the database re-runs `tfai_source_csv_check` (S03R-05). PDFs: local text extraction with `pypdf`, stored as evidence-only text linked to the hash; parser failure gives `extraction = FAILED`, bytes still verified.

**Commit (one transaction per candidate):** check actor (Owner; Owner amendment A-1 below), company, candidate still `PENDING`, root versions current and the chain rule on the observed complete chains; **data-class gate**: while `data_class = synthetic`, only companies with `purpose = RECOVERY_DRILL` accept a commit (no real evidence before admission, §11); insert the receipt and binding no. 1 (`ORIGINAL`); set `VERIFIED`, hash, size, text. Any failure → `REJECTED` with the reason (terminal; the AI must propose a new copy). The receipt id is generated before the media read and the commit is idempotent on it (uncertain commit, duplicate submission: H2R3-N04).

**Owner amendment A-1 (TFAI-DEC-MVP-DEV-06G D-G1, 2026-11-30).** The actor of the verifier commit and of the recovery commit (§7) is an active account with an active membership of the company whose role is `OWNER` or `CPA`: the Owner for the Owner's companies, the CPA for a client company (also while it is `OWNER_PENDING`). The actor is checked at the start of the commit and again under the identity lock. Not independently reviewed yet: it is submitted with the implementation review.

## 5. Consumers (one predicate, H2-B02, H2R4-B02)

| Predicate | Definition |
|---|---|
| `P_BYTES(s)` | `integrity_state = VERIFIED` |
| `P_RECOVERABLE(s)` | `P_BYTES(s)` and the active binding's `custody_state = AVAILABLE` and `custody_confirmed_at > now() − W`, with the binding's root version current |

| Action | Requires, for every source in its lineage |
|---|---|
| `statement_import`, `snapshot_import`, `manual_record_create`, `delivery_prepare`, workpaper citation, `task_run_result_manual` | `P_BYTES` |
| `proposal_decide`, `posting_attest`, `proposal_reconcile`, `company_release`, `full_export` (evidence package), `custody_record`, `company_offboard` | `P_RECOVERABLE` |

Checked by the database in the same transaction as the action (`E-SOURCE-NOT-VERIFIED`, `E-EVIDENCE-NOT-RECOVERABLE`). `worklist` shows historical verification and current recoverability separately, with the oldest `custody_confirmed_at` (H2R4-N02).

## 6. Sweep

`tfai_source_sweep [--company …] [--max N] [--restore <backup_id>]` (Owner-run, read-only) observes the **active binding** of each source, oldest confirmation first: M1 of the copy (and of the Inbox original for an `ORIGINAL` binding), chain rule, comparison with the binding.

| Drive answer | Observation result |
|---|---|
| Same head revision, not trashed, chain rule holds | `AVAILABLE` (refreshes `custody_confirmed_at`) |
| Different head revision or checksum | `CHANGED` + HIGH `SOURCE_INTEGRITY` exception |
| Same revision, chain rule fails | `RELOCATED` + HIGH exception |
| `trashed = true` | `DELETED` + HIGH exception |
| `403`, `404` | `UNAVAILABLE` (no exception on the first; HIGH after `W`) |
| `401`, expired token | run stops: `E-DRIVE-REAUTH`; no observation written |
| `429`, `5xx`, timeout | no observation written for that file |

Observations and exceptions are written in their own transaction. Each run writes a sweep record: checked, unchanged, changed, unavailable, deleted, skipped, and the time window covered.

With `--restore`, the sweep must cover the **complete** restored source inventory of the company and must **download and hash** (§4.2) the active binding of every source that a REV-012 restore obligation depends on; metadata alone is not enough for those (H2R4-B02).

## 7. Recovery (H2R3-B04, H2R4-B02)

`tfai_source_recover --source <id> --file <path from the independent backup>`:
1. Hash the file locally; it must equal the source's `sha256` and `size_bytes`.
2. The Owner places the bytes into `30-Processed` through the Drive UI.
3. The verifier verifies the new copy with §4.2 (M1/media/M2, chain rule, type) and requires the same SHA-256. The Inbox original is not required for a recovery binding (it may be lost).
4. One transaction appends a receipt and binding no. *n+1* (`RECOVERED`). The original receipt, original ids and earlier bindings are unchanged. `integrity_state` stays `VERIFIED` (the historical bytes were already proven; recovery re-proves the same bytes). The new binding is active, `AVAILABLE`, confirmed now. Later sweeps observe this binding (its Inbox field is null). A failed hash match leaves the previous binding active.

## 8. Export (H2-B10, H2R3-B02, H2R4-B03, H2R5-B01)

### 8.1 Writer and EXPORTS root bootstrap (H2R5-B01)

- **Writer.** `tfai_export_write`: a separate installed-app credential with scope `drive.file`. Google's `drive.file` covers files the app created or files opened or shared with it; the writer creates its own folders and opens nothing else.
- **Bootstrap (once per company, controlled setup).** `tfai_export_root_init --company …` makes the **writer** create `TFAI-Exports-<company>` at the top of My Drive (so the writer has access because it created it). The **read-only verifier** then registers that folder as the company's `EXPORTS` root (§2.2: identity, folder type, complete chain, overlap, company). A pre-existing folder that the writer did not create is never used.
- **Access check.** Before every export the writer reads the registered `EXPORTS` root with its own credential; missing permission or a revoked grant → `E-EXPORT-WRITER-ACCESS`, nothing written. The verifier never uses the writer's credential and the writer never reads Inbox or Processed.

### 8.2 Snapshot, destinations and entries

- `tfai_export_open` freezes, in **one** database snapshot, the database package (company-scoped tables, secret scan, `SHA256SUMS`, non-executable approvals) and the complete source inventory (integrity state, active binding, expected SHA-256 and size). Retries never change it. Offboarding serialization (REV-012 R04) is unchanged.
- **Destination binding.** `tfai_export_destination(company_id, export_id, folder_id, exports_root_version)`: the sub-folder the writer creates directly under the `EXPORTS` root, registered once, immutable; retries use it, never a newer one; folder ids are unique across exports and companies.
- **Entries.** `tfai_export_entry(company_id, export_id, source_id, expected_sha256, expected_size, dest_file_id, dest_binding, root_version, upload_receipt, readback_receipt)`. For each source with `P_RECOVERABLE` the verifier reads the active binding (§4.2), the writer uploads those bytes into the destination folder and records `dest_file_id`.
- **Readback.** The read-only verifier reads **that `dest_file_id`** (§4.2 M1/media/M2): its only parent must be the bound destination folder, whose only parent must be the company's current `EXPORTS` root (complete chain rule); bytes must match the entry's expected SHA-256 and size. The readback receipt must be later than the entry's last upload; a stale receipt is ignored.

### 8.3 Completion

One **completion manifest** per export covers the database package and the evidence entries. `tfai_export_finalize` reconciles every inventory item of the frozen snapshot against its entry and current readback receipt:
- `INVENTORY_REPORT_COMPLETE`: every inventory item has a recorded result (read back, or not exportable with its state).
- `EVIDENCE_PACKAGE_COMPLETE`: additionally, every source referenced by a retained financial record has a current, matching readback receipt for its entry in the bound destination.

`custody_record` (custody transfer) requires `EVIDENCE_PACKAGE_COMPLETE`; a disposition or report never satisfies it.

## 9. Deployment hardening

| ID | Specification |
|---|---|
| H-01 | Every database action (`tfai_api_call`, `/register` reservation, web-app actions) first runs `tfai_binding_check(instance_uid, contract_digest, schema_head_min, schema_head_max)` against `tfai_instance` (uid, contract digest, data class, maintenance, epoch, head). Mismatch → `E-BINDING-MISMATCH`, nothing written. `/healthz` may cache for 60 s for readiness only |
| H-02 upgrade | Maintenance on (drains writers) → Neon backup branch, verified to exist with head = main → migrate → epoch bump → deploy the Worker built for the new contract → verify that the old deployment's grants are refused → maintenance off. Worker-first only when both schema heads are in the tested range |
| H-02 rollback (H2-B07) | Maintenance on for **both** the current and the target branch. Rename the abandoned branch `abandoned-<ts>`; never delete it before reconciliation. Point `DATABASE_URL` at the target; set `instance_epoch = floor + 1` (Operator-held floor from the release/rollback record); render a new OAuth KV namespace; set today's DCR `used = 20`; deploy; verify the new epoch and that the old deployment and old grants are refused. Then the reconciliation inventory lists, from the abandoned branch's audit after the branch point: (a) company financial writes and membership changes, and (b) **instance-level** authorization and security changes: account activation and deactivation, identity bindings (Google subjects), entitlements, connection revocations, data-class, compliance and configuration changes. Every company with an (a) item **stays quarantined** (B-19 quarantine) until `tfai_rollback_reconcile` records the Owner's disposition for each item. If any (b) item exists, the **whole instance stays in maintenance** until every (b) item is reconciled (re-applied or explicitly dispositioned). Before any company reopens, the current effective authorization is enforced: revoked accounts, bindings and connections from the abandoned branch are re-applied, all connections are re-validated against the new epoch |
| H-03 | `GET /healthz` → `{ok, schema_head, schema_range, bindings_ok, data_class}` only; `503` with a generic body when not ready |
| H-04 | DCR: `INSERT … ON CONFLICT (day) DO UPDATE SET used = used + 1 WHERE used < 20 RETURNING used` on the UTC day; no row → `429`; error or timeout → `503`, no registration. Behind H-01 |
| H-05 | First Google identity binding only by `tfai_identity_bind --email … --sub …` (Owner, Operator CLI) after the signer sees their own subject; then the subject is the only key. E-mail syntax validated (`E-INPUT-EMAIL`) |
| H-06 | The Worker performs no hashing or download. Measured after deployment: CPU and subrequests per tool call, sign-in and `/register`; KV writes per sign-in; Neon compute per idle day. Fault tests: KV failure after reservation, Neon unavailable, 21st registration under concurrency, UTC rollover |
| H-07 | New Claude conversation after a release that changes tools; the release record lists Worker release and tool-catalogue digest; retired tools answer `E-TOOL-UNKNOWN` |

## 10. Backup and restore (H2-B09)

Two separate outcomes, never merged:
1. **Database archive verified**: age-encrypted archive, manifest, member hashes; REV-012 R03 reconciliation of the `tfai_source_record`/receipt/binding copies against the manifest inventory from the same snapshot; exclusive restore fence and unknown-commit handling (R02); restore-time obligations (R01); Operator/runtime separation (R05).
2. **Evidence recoverable**: after restore every company stays quarantined until `tfai_source_sweep --restore <backup_id>` (§6) has covered its complete inventory and byte-verified every source that an obligation depends on; `company_release` requires `P_RECOVERABLE` for those sources. Sources that are not recoverable are recovered with §7 or remain blocking.

**Independent backup coverage.** The Owner's independent backup (D-13) is recorded per run by `tfai_backup_attest --manifest <file>`: the manifest lists the source ids and SHA-256 it contains (produced by the verifier from the backup files). Each source carries `backup_covered_at` (latest attested manifest containing it). `worklist` shows sources not yet covered; the Owner's backup cadence covers new real evidence.

## 11. Real-data admission (D-14, D-15; H2R3-B05, H2R4-B01, H2R4-B04)

### 11.1 Technical recovery drill (H2R4-B01)

Before admission, the drill runs on **representative synthetic evidence** in a fenced context: a dedicated company with `purpose = RECOVERY_DRILL`, created by the Operator, invisible to MCP tools and excluded from real-data reports, on the production instance. The drill: verify synthetic sources (§4), make an independent backup with the Owner's real backup method, attest its manifest, delete or trash the drill copies, recover the bytes from the backup with §7, and record `tfai_drill_receipt` (backup manifest hash, recovery receipt ids, procedure version, instance uid, release, expected hashes). This is a technical acceptance test of the recovery procedure, not a business trial, and it creates no real source.

### 11.2 Compliance decision (H2R4-B04, H2-B11)

`tfai_compliance_decide` records an Owner decision (append-only) with: the access paths in use (Claude Drive connector; verifier; export writer; database retention; independent backup; disconnection handling); for each, `PERMITTED | NOT_USED | PROHIBITED | UNRESOLVED`; the Google account and Cloud project ids; the documents relied on with their URL, version or last-modified date and the SHA-256 of the text the Owner read; the retained-data lifecycle (accounting retention, behaviour on disconnection). The factual input for the Owner is `docs/design/TFAI_H2_Compliance_Decision_Input.md` (Workspace AI Tools Addendum of 2026-11-24 and Google's roadmap dates 2027-02-01 / 2027-04-01; Google API Services User Data Policy; Workspace user-data policy; Drive scope classification of `drive.readonly` as restricted). The builder and the reviewer make no legal determination. A material change (terms version, account or project, enabled path) is recorded with `tfai_compliance_reopen`. From then on every operation of an affected path refuses **before any Google access or evidence entry**: the verifier, sweep and export writer check the latest compliance state for their path at start and in their commit transaction (`E-COMPLIANCE-REOPENED`); real-data imports refuse. The Claude Drive connector cannot be disabled by the system: the runbook requires the Owner to disconnect it in Claude, and the reopen record stores the Owner's confirmation. Unaffected permitted accounting operations continue under the recorded lifecycle; finalized accounting records are never deleted automatically. Owner acceptance of uncertainty is recorded as `UNRESOLVED`, never as `PERMITTED`.

### 11.3 Admission record

`tfai_real_data_admit` writes an append-only `tfai_admission` row and sets `data_class = real` in the same transaction only if all checks pass. The command **fetches the evidence itself**; nothing is accepted as a typed claim.

| Predicate | Evidence the command obtains and checks |
|---|---|
| H-2 implemented and deployed | Release record from the deployed release: tested commit, evidence run, contract digest = `tfai_instance`, deployed Worker release id |
| Independent closure | **Trust anchor:** `governance/admission/REQUIRED_REVIEWS.json`, an Owner-approved list of every required record (id; for pre-D-16 records the repository path and pinned commit; for D-16 records the repository `walter-luo/taxfinanceai`, PR number, `REVIEW-REQUEST` comment id and `REVIEW-RECORD` comment id) and of every required finding id. The Owner approves the list by its SHA-256 in the typed authorization. The command fetches each record itself and checks: repository, PR, comment ids, first line = record id, the request comment's commit = the record's reviewed commit, body SHA-256 = stored copy; it rejects a missing record, a duplicate or conflicting record id, and any finding in the list whose latest disposition is not `CLOSED` (except H2-B06, D-12). Findings are reconciled against the list, not against whatever was fetched. It also rejects an unreviewed successor change: the release's tested commit must equal the reviewed commit of the last implementation review record, or differ from it only in `evidence/`, `release/` and `docs/reviews/`. Provenance: GitHub cannot distinguish the reviewer from the Owner's unchanged relay (D-16); the Owner confirms, per record, that the body is the reviewer's unchanged output. A builder-written summary is never accepted |
| Independent backup | Latest backup manifest attestation (§10) |
| Tested recovery | `tfai_drill_receipt` (§11.1) whose manifest and procedure match the current release |
| Compliance | Latest `tfai_compliance_decide` record: every enabled path `PERMITTED`, configuration ids equal the live configuration, not reopened |
| Deployment | Instance uid, contract digest, epoch |
| Owner authorization | The Owner types `ADMIT REAL DATA <instance uid> <evidence bundle sha256>` |

The admission row stores the SHA-256 of the evidence bundle (all fetched records and receipts, the required-review list, and the versions of release, instance epoch, backup attestation, drill receipt and compliance decision). **In the admission transaction** the database re-checks that each of those versions is still the current one (no newer backup or compliance reopen, same epoch and release); a stale bundle is refused.

## 12. Removal of R2 (trace)

Worker: `BLOBS`, `blobs.js`, `aws4fetch`, R2 secrets, `source_upload_begin`, `source_upload_complete`, `source_download_link`; `fetch` inventory becomes Google token endpoint (sign-in) and Neon only. Database: `tfai_source_blob`, `tfai_blob_store_check`, `tfai_op_blob_inventory`, `source_upload_authorize`, their grants. Django/CLI: `operations/integrity.py` blob check and `tfai_integrity_check` → sweep; `backup.py` blob members (the R02 fence remains). Migration: the drop refuses unless `tfai_source_blob` is empty; a non-empty table is quarantined, not dropped. Runbook: R2 steps and the Workers Paid mention removed. Tests and TEST/RTM replaced in the same change.

## 13. Approval (D-06, D-12)

- **Web application** under `/app/`: Google sign-in (`openid email`); OAuth callback with single-use `state`, `nonce`, PKCE; server-side sessions in PostgreSQL (8 h, revocable, invalidated by epoch); cookie `__Host-tfai_s` (`Secure`, `HttpOnly`, `SameSite=Strict`), rotated after sign-in; POST only with same-origin check and session-bound CSRF token; HTML-escaped untrusted content; `Content-Security-Policy: default-src 'self'`; `Cache-Control: no-store`. Actions call the same database tools; role, membership, exact version and hash checked in PostgreSQL.
- **Conversation**: kept (D-12, Owner risk acceptance of H2-B06). Exact version and hash; summary shown and explicit approval obtained before the call (tool description and skill); audit channel `APP`/`MCP` with client id.

## 14. Review dispositions

| Finding | Where answered |
|---|---|
| H2-B01, H2R3-B01 | §4.2 |
| H2-B02, H2R4-B02 | §3, §5, §6, §7 |
| H2-B03 | §4.2 |
| H2-B04, H2R3-B03 | §2.2 (complete chain to the top of My Drive, exactly one registered root, both-direction overlap at registration) |
| H2-B05 | §9 H-05, §13 |
| H2-B06 | D-12 (Owner risk acceptance) |
| H2-B07 | §9 H-02 (company and instance-level reconciliation inventory; instance-wide fence for instance-level changes; current authorization enforced before reopening) |
| H2-B08 | §9 H-04, H-06 |
| H2-B09, H2R3-B04 | §7, §10 |
| H2-B10, H2R3-B02, H2R4-B03, H2R5-B01 | §8 (writer-created EXPORTS root, entry table with destination file ids, readback of the exact file, one completion manifest) |
| H2-B11, H2R4-B04 | §11.2 (reopen refuses every affected path before access) and the decision input document (OAuth verification exceptions and Personal mode added) |
| H2R3-B05 | §11.3 (Owner-approved required-review list as trust anchor; comment linkage; successor-change rule; transactional re-check) |
| H2R4-B01 | §11.1 |
| H2R3-N01..N04, H2R4-N01..N03, H2R5-N01..N03 | §3, §4.2, §5, §15 |

## 15. Tests (written failing first, after design acceptance)

Verifier: unpinned file; M1 ≠ M2; partial read; size or checksum mismatch; provider checksum absent; Google-native; shortcut; wrong root; chain through another company's root; root moved after registration; concurrent root registrations; 20 MiB boundary; invalid UTF-8; CRLF/BOM preserved; PDF parser failure; interruption after media read; uncertain commit; credential expiry mid-run; duplicate receipt.
Custody: every observation result; repeated sweep; freshness expiry; root version change; recovery after `CHANGED`; recovered copy later relocates or disappears; failed recovery hash; stale recovery receipt.
Consumers: each action class against each predicate.
Restore: incomplete inventory; byte verification of obligation sources; release blocked until recoverable.
Export: two simultaneous exports of one company; two companies; E1 interrupted, E2, E1 resumed on its own binding; moved or wrong-company destination; duplicate destination; missing item; report-complete vs package-complete; custody transfer refused on an incomplete package.
Deployment: binding mismatch on every write path including `/register`; rollback leaves affected companies quarantined; old grants refused after epoch; DCR concurrency and rollover; measured budget.
Chain: claimed root moved beneath a foreign root; foreign root moved beneath the claimed root; multi-parent and shared-drive items refused.
Export writer: pre-existing root not created by the writer refused; writer-created root allows the sub-folder; revoked writer grant refused; wrong-company root refused; same-hash file outside the bound destination not accepted; stale readback ignored.
Rollback: an instance-level change after the branch point keeps the whole instance in maintenance until reconciled.
Compliance: after reopen, verifier, sweep and writer refuse before any Google call.
Carried-forward controls (H2R5-N03): web session revocation, CSRF, exact approval checks, recovery-drill isolation, refusal of non-drill evidence while `synthetic`.
Admission: empty instance passes after the drill; missing, failed or mismatched drill; missing, unresolved, prohibited or mismatched compliance decision; a review record with a wrong hash or commit; an open blocking finding in a successor record; wrong typed phrase.

## 16. Revision history

| Rev | Commit | Change |
|---|---|---|
| 1 | `d040de7` | Drive custody, AI-supplied checksum |
| 2 | `b148cbe` | Worker reads Drive with the user's token (REV-017: REQUEST_CHANGES) |
| 3 | `af6e077` | Owner-run verifier, no Google API in the runtime (REV-018: REQUEST_CHANGES) |
| 4 | `359bd05` | REV-018 corrections as §12 (REV-019: REQUEST_CHANGES) |
| 5 | `a51a1f4` | Consolidated normative specification; REV-019 corrections (REV-020: REQUEST_CHANGES) |
| 6 | `25f6473` | REV-020 corrections in place (REV-021: APPROVE) |
| 6 + A-1 | DEV-06G I-2 | Owner amendment A-1 (verifier actor OWNER or CPA); §1 OAuth mode wording aligned with §4.2 (H2R6-N01); no other normative change |
