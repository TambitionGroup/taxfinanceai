# TFAI H-2: original custody in the Owner's Google Drive, deployment hardening, dual-channel approval

| Field | Value |
|---|---|
| Status | PROPOSED design, **revision 4** (2026-11-30): revision 3 plus the §12 corrections answering TFAI-MVP-REV-CHATGPT-018 (REQUEST_CHANGES on revision 3, `af6e077`). §12 supersedes the sections it names. No code changed yet |
| Decisions | `governance/decisions/TFAI-DEC-MVP-DEV-06F.md` D-01 to D-15 (fixed) |
| Amends | ARCH-H1 §1–§2 (R2), `docs/design/TFAI_Worker_Design.md` W-06 to W-12, FSD FC-02.01, FC-10.03/04, FC-10.07 |
| References (read-only, D-11) | Balnexa `eea42d5`; zos-agent-MPBSDP `4c5394e`; personal-ai-assistant `71ce6a7` |
| Data | Targets real data (D-14), admitted only after the D-15 gate. Repository, tests and fixtures stay synthetic. No payment method on any service (D-01) |

## 0. What changed from revision 2, and why

Revision 2 had the **Worker** read Drive with each user's `drive.readonly` token. REV-017 showed that this path carries four unresolved problems at once: the original/copy pair was not proven (H2-B01), Google access and company authorization were mixed (H2-B04), a Google refresh token had to live in the Worker (H2-B05), and an AI-triggered Google API read falls under Google's published agent-access rules (H2-B11).

Revision 3 therefore **removes every Google API call from TaxFinanceAI's runtime**. Evidence enters the system only through an **Owner-run verifier** (Operator CLI on the Owner's own computer, started by the Owner, not by an AI). The AI keeps doing what Claude's Google Drive connector already does well: list, copy, name and propose (§3.0). The table in §10 maps every REV-017 finding to its answer.

## 1. Why Drive (unchanged)

R2 needs a payment method and has no hard cap (D-01). Balnexa runs on Workers Free and Neon Free without a card and keeps originals in the household's Google Drive. TaxFinanceAI follows it (D-02). R2 is removed: no `BLOBS` binding, no R2 secrets, no R2 runbook step (§9).

## 2. Custody model

### 2.1 Folders (D-02, D-03)

One data folder per company, owned by the Owner's Google account:

| Folder | Written by | Purpose |
|---|---|---|
| `20-Inbox/<year>/` | **Owner only** | Originals as received. The AI and the verifier only read; nothing renames, moves, edits, trashes or cleans it |
| `30-Processed/<year>/<institution>/` | AI (Claude Drive connector, server-side `copy_file`) | Copies under the standard name `<YYYY-MM-DD>_<institution>_<last4>_<type>_<period>.<ext>` |
| `40-Exports/<export_id>/` | Verifier (§7) | Full exports |
| `00-Governance/` | AI; Owner publishes | Instance entry file (folder ids, instance, rules), as Balnexa §7 |

The Inbox separation is **procedural**: the AI acts with the Owner's own Google identity, so Drive cannot enforce it (Balnexa §1, REV-017 H2-B04). It is backed by detection: the verifier checks the Inbox original's revision on every sweep (§4), and a change is a HIGH exception.

### 2.2 Company roots (H2-B04)

The Operator CLI registers, per company, the Drive folder ids of `20-Inbox` and `30-Processed` (`tfai_drive_root --company … --inbox <id> --processed <id>`, Owner-run, audited). These ids are trusted configuration; an AI cannot set or change them. Every file the verifier accepts must have, at the revision it reads:
- a live parent chain ending at the registered root of **that** company (Inbox original under the Inbox root, copy under the Processed root);
- `trashed = false`, not a shortcut (`application/vnd.google-apps.shortcut` refused), not a Google-native document (`application/vnd.google-apps.*` refused: not a byte original).

Cross-root files, moved files and shortcut targets are refused (`E-SOURCE-ROOT`).

### 2.3 What the system stores per source

| Field | Meaning |
|---|---|
| `inbox_file_id`, `inbox_revision_id` | The original in `20-Inbox` and the exact revision read |
| `copy_file_id`, `copy_revision_id` | The copy in `30-Processed` and the exact revision read |
| `sha256`, `size_bytes` | Computed by the verifier over the complete bytes of **both** revisions; equal by construction (§3.2). `NULL` only while `PENDING` |
| `integrity_state` | §3.3 |
| `verification_receipt_id` | The verifier receipt (§3.2) that produced `VERIFIED` |
| `lock_state`, `lock_checked_at`, `lock_checked_by` | Content-restriction status, recorded separately from content identity (H2-N02) |
| `batch_id` | The Owner-confirmed batch (§3.1, H2-N01) |

`tfai_source_text` (text of the original) is unchanged. `tfai_source_blob` and every blob path are removed (§9).

## 3. Registration and integrity

### 3.0 What the Drive tools can do (evidence from earlier projects, not re-tested, D-11)

| Fact | Source (read-only) |
|---|---|
| Claude's Google Drive connector metadata has **no** `sha256Checksum` / `md5Checksum`; a download returns exact bytes into the model context; at most 10 MB per file | personal-ai-assistant `docs/status/FDP1_Execution_Status.md` P8-1, P8-2; zos-agent-MPBSDP `modules/ASSIMILATE-RUNBOOK-V70.md` (2026-11-17) |
| A provider checksum alone neither proves a content read nor allows a content-hash receipt | zos-agent-MPBSDP R0-20261117-034 |
| Server-side `copy_file` works | personal-ai-assistant `docs/status/G3_Result.md` |
| The Drive API itself (not the connector) returns `headRevisionId`, `size`, `parents`, `trashed`, `mimeType` and, for byte files, `sha256Checksum`; a specific revision of a byte file can be downloaded with `revisions.get?alt=media` | Google Drive API reference (files, revisions, manage-downloads) |

REV-017 noted that the connector's move/trash refusal for files it did not create was not established from the pinned records. Revision 3 no longer depends on it: nothing is moved or trashed.

### 3.1 Flow

1. **Plan (AI).** The AI lists `20-Inbox` with the Drive connector, compares with `source_list` (by `inbox_file_id`), and shows the Owner the batch plan: each file, its new name and folder. It waits for the Owner's explicit confirmation (Balnexa batch rule, H2-N01). On confirmation it calls `source_batch_open` (records the plan; idempotent by `batch_id`).
2. **Copy (AI).** The AI copies each original server-side into `30-Processed` and calls `source_candidate` with `batch_id`, `inbox_file_id`, `copy_file_id`, name, kind. A candidate is a **claim**: state `PENDING`, no text, not usable (§3.3).
3. **Verify (Owner, on the Owner's computer).** The Owner runs `tfai_source_verify --batch <id>` (§3.2). Only the verifier can move a candidate out of `PENDING`.
4. **Orphans.** After an interrupted run, a copy without a candidate, or a candidate whose copy is absent, is listed by `tfai_source_verify --batch <id> --report` and left for the Owner (never deleted by the AI).

### 3.2 The Owner-run verifier (H2-B01, B03, B11)

- **Identity.** A Python command in the Operator CLI, run by the Owner on the Owner's machine. It uses an OAuth *installed-app* client in the Owner's own Google Cloud project (Testing status, the Owner as the single test user, scope `drive.readonly`); its refresh token stays in the Owner's local credential file (`~/.tfai/`), never in the repository, the database or the Worker. Testing-mode tokens expire after 7 days; the command then asks the Owner to sign in again (no silent failure). It writes to the database through the Operator role (`tfai_migrator` alias), as every Operator command does.
- **Per candidate:**
  1. Read metadata of the original and the copy (`headRevisionId`, `size`, `mimeType`, `parents`, `trashed`, `sha256Checksum`); check §2.2 roots and types.
  2. Download **both** exact revisions (`revisions.get?alt=media` with the recorded revision ids), streaming into SHA-256 with a hard size limit of **20 MiB** and a complete-byte count equal to the metadata `size`.
  3. Re-read both metadata records; the revision ids must be unchanged (no change between read and hash).
  4. Require: both SHA-256 equal; both equal the Drive `sha256Checksum` of the same revisions where Drive returns one (cross-check, never a substitute for the content hash).
  5. For `STATEMENT_CSV` and `LEDGER_SNAPSHOT`: decode the verified bytes as strict UTF-8 (invalid UTF-8 → `E-SOURCE-ENCODING`, no normalisation of line endings; a leading BOM is kept in the bytes and stripped only for parsing, as today). The decoded text goes into `tfai_source_text`; the database re-runs `tfai_source_csv_check` (S03R-05: re-encoded SHA-256, byte length and character count must agree). For PDFs, text is extracted locally with `pypdf` and stored as **extracted text, evidence only**, linked to the verified hash; it never substitutes for the bytes.
  6. One database transaction per candidate: re-check the actor (Owner), company, root binding and that the candidate is still `PENDING`; write both revision ids, hash, size, text, receipt (`verifier`, `receipt_id`, `read_at`, tool version, both revision ids, hash, size) and `VERIFIED`.
- **Fail closed.** Missing original or copy, mismatched hash or size, partial read, revision change during the read, unsupported or Google-native type, over 20 MiB, wrong root: the candidate becomes `REJECTED` with the reason; nothing is imported. A rejected candidate is never promoted; the AI must propose a new copy.
- **No other promotion path.** The revision-2 path "hash a local file" is removed (H2-B03). Drive for desktop is not used by the verifier.

### 3.3 States and consumers (H2-B02)

| State | Entered by | Meaning | Allowed transitions |
|---|---|---|---|
| `PENDING` | `source_candidate` | Claimed by the AI, unverified; `sha256 NULL` | → `VERIFIED`, `REJECTED` (verifier only) |
| `VERIFIED` | verifier | Pair proven at the two recorded revisions; text stored | → `CHANGED`, `MISSING` (sweep, §4) |
| `REJECTED` | verifier | Verification failed; terminal | — |
| `CHANGED` | sweep | A later read found a different revision or hash of the original or the copy; terminal for evidence | — (a new candidate may be opened) |
| `MISSING` | sweep | The Owner-authenticated API confirms deletion or trash of the original or the copy; terminal for evidence | — |

`sha256` is `NOT NULL` in every state except `PENDING` and `REJECTED` (check constraint).

**Consumers.** `statement_import`, `snapshot_import`, `manual_record_create`, `delivery_prepare`, workpaper citations, `task_run_result_manual`, readback snapshot sources and release evidence (B-19 obligations) require `integrity_state = VERIFIED` **in the same database transaction** that performs the action; anything else is refused with `E-SOURCE-NOT-VERIFIED`. Transitive consumers re-check at their own decision: `proposal_decide`, `posting_attest`, `proposal_reconcile` and `company_release` refuse while any source in the proposal's lineage is `CHANGED` or `MISSING`, and the sweep raises a HIGH exception on each such proposal, which already blocks approval (B-08 rules).

**Why no live Drive read at use time.** After verification, the evidence the system relies on is the verified text and hash **in the database**, bound to the two recorded revisions. An import reads that text, not Drive. A later change in Drive does not change what was imported; it affects only recoverability, which the sweep reports and which blocks transitive decisions (above). This removes the preflight/commit race of revision 2 (H2-B02).

## 4. Sweep (replaces the FC-10.04 blob start check; H2-B02, H2-N02)

`tfai_source_sweep [--company …] [--max N]` (Owner-run verifier) reads metadata of originals and copies, least recently checked first:

| Drive answer (Owner token) | Result |
|---|---|
| Same revision ids, not trashed, same parents | `last_checked_at` updated |
| Different revision id of original or copy | `CHANGED` + HIGH `SOURCE_INTEGRITY` exception (persisted) |
| `trashed = true`, or `404` for a file the Owner owns | `MISSING` + HIGH exception (persisted) |
| `401` / expired token | sweep stops: `E-DRIVE-REAUTH`; no state change |
| `403`, `429`, `5xx`, timeout | `UNCHECKED` for that file in this run; no state change; retried next run |

State changes and exceptions are written in their own transaction, never inside a refused consumer call, so a refusal cannot roll them back. Each run writes a sweep record: files checked, unchecked, changed, missing, and the coverage time window, so a bounded sweep is never read as a full census (H2-N02). `worklist` shows the oldest `last_checked_at`.

## 5. Deployment hardening

| ID | Design |
|---|---|
| H-01 (H2-B07) | **Binding at the database action boundary.** `tfai_api_call` (every tool call, in its own transaction, never cached) first runs `tfai_binding_check(instance_uid, contract_digest, schema_head_min, schema_head_max)` with values compiled into the Worker (`wrangler.toml` vars, rendered at deploy as in Balnexa). It compares them with `tfai_instance` (instance uid, activated contract digest, data class, maintenance mode, migration head). Any difference → `E-BINDING-MISMATCH`, nothing written. `/healthz` uses a 60 s cached copy for readiness only |
| H-02 (H2-B07) | **Fenced upgrade.** (1) `tfai_maintenance on` (drains writers: B-11a); (2) Neon backup branch; verify the branch exists and its head equals the main head; (3) migrate; (4) `tfai_instance_epoch_bump` revokes every connection and grant issued before (the Worker's OAuth grants carry the epoch and are refused afterwards); (5) deploy the Worker built for the new contract; (6) `tfai_maintenance off`. Worker-first rollout only when both schema heads are in the tested range. **Rollback** = the same fence in reverse: maintenance on, point `DATABASE_URL` at the verified backup branch, epoch bump, redeploy the old Worker; writes after the branch point are listed (audit since branch time) for the Owner to reconcile, never silently dropped |
| H-03 | `GET /healthz` returns only `{ok, schema_head, schema_range, bindings_ok, data_class}`; `503` with a generic body when not ready |
| H-04 (H2-B08) | **DCR cap in PostgreSQL.** `/register` first calls `tfai_dcr_reserve()`: an atomic `UPDATE tfai_dcr_day SET used = used + 1 WHERE day = current_date AND used < 20 RETURNING used`. No row returned → `429`. Database unreachable → `503` (fail closed). A reservation whose KV write then fails stays counted (conservative). UTC rollover by `current_date` at time zone UTC |
| H-05 (H2-B05) | **First binding is Owner-confirmed.** A Google sign-in for a provisioned e-mail whose account has no bound subject is **not** bound automatically: the Worker shows the signer their own subject (Balnexa install probe) and stops. The Owner binds it with `tfai_identity_bind --email … --sub …` (Operator CLI, audited). After binding, the subject is the only key (an e-mail change at Google never rebinds). The CLI validates e-mail syntax (`E-INPUT-EMAIL`; defect of 2026-11-30) |
| H-06 (H2-B08) | **Budget.** The Worker no longer hashes or downloads anything. Per tool call: one Neon HTTP query, no KV write. Per sign-in: KV writes of the OAuth provider (grant, token) and one DCR reservation on first connection. Limits relied on (Workers Free: 10 ms CPU, 50 subrequests per request; KV Free: 1,000 writes/day) are measured after deployment on the real Worker; a refused request is safe (no partial write). No scheduled trigger polls Neon (no cron), so idle time lets Neon suspend |
| H-07 (H2-N03) | Runbook: start a new Claude conversation after a release that changes tools. The release record lists the Worker release and the tool-catalogue digest; a call to a retired tool returns `E-TOOL-UNKNOWN` (tested) |

## 6. Data class (D-07, D-14, D-15, H2-B07)

`tfai_instance.data_class` is `synthetic` or `real`. The change to `real` is the Operator CLI command `tfai_data_class_set real --decision <record id> --decision-sha256 <hash>`. It refuses unless the given decision record exists in the deployed release (the release record lists governance files with their SHA-256) and its hash matches, and unless the D-15 predicates hold: independent backup recorded (`tfai_backup_attest` by the Owner, with the restore-drill date), no open blocking review finding recorded in the release record. Audited; shown by `/healthz` and every tool result.

## 7. Backup, restore and export without blobs

### 7.1 B-19 (H2-B09)

Two separate outcomes:
1. **Database archive verified** (unchanged mechanics: age-encrypted archive, manifest, member hashes, REV-012 R03 inventory reconciliation adapted: the `tfai_source_record` copy is reconciled against the manifest's source inventory from the same database snapshot, including `PENDING`, `REJECTED`, `CHANGED` and `MISSING` rows).
2. **Evidence recoverable**: after restore, every company stays quarantined until `tfai_source_sweep --restore <backup_id>` has checked every `VERIFIED` source of that company and recorded the result. A source whose recorded revisions are no longer readable is marked `MISSING` (HIGH exception); release (`company_release`) requires that the restore sweep completed for the company and that no B-19 obligation (REV-012 R01) depends on a source that is not `VERIFIED`.

REV-012's controls are kept: restore-time obligations (R01), exclusive restore fence and unknown-commit handling (R02, without the blob part), inventory reconciliation (R03, on source records), offboarding serialization (R04), Operator/runtime separation (R05: the runtime has no inventory function at all).

Independent backup of the Drive evidence: accepted as absent only until real data (D-13); before real data the Owner records an Owner-controlled independent copy (for example Google Takeout to local storage) and a restore drill (`tfai_backup_attest`), which §6 requires.

### 7.2 B-20 (H2-B10)

`tfai_export --company … --export <id>` (Owner-run verifier):
1. Database part unchanged (company-scoped tables, secret scan, `SHA256SUMS`, approvals non-executable, offboarding serialization).
2. Evidence part: the manifest lists every `VERIFIED` source with copy id, revision, size and SHA-256. The verifier copies each copy revision into `40-Exports/<export_id>/` (Drive API `files.copy`), then downloads each destination, recomputes SHA-256 and size, and records the destination id. Completion (`EXPORT_COMPLETE`) is recorded only when every entry matches; otherwise `EXPORT_INCOMPLETE` with the list of missing or mismatched entries. Re-running the same `export_id` resumes idempotently (existing matching destinations are kept). Custody transfer (`custody_record`) requires `EXPORT_COMPLETE`.

## 8. Approval (D-06, D-12)

### 8.1 Web approval application (H2-B05)

Served by the Worker under `/app/`:
- Google sign-in with scopes `openid email` only (no Drive scope anywhere in the Worker); OAuth callback bound to single-use `state`, `nonce` and PKCE (existing W-03).
- **Server-side sessions** in PostgreSQL (`tfai_web_session`: id hash, user, subject, created, expires 8 h, revoked), revocable by the Operator and by the epoch bump; cookie `__Host-tfai_s` (host-only, `Secure`, `HttpOnly`, `SameSite=Strict`), rotated after sign-in.
- POST only, with an `Origin`/`Sec-Fetch-Site` same-origin check and a CSRF token bound to the session. Untrusted proposal content is HTML-escaped; no inline script; `Content-Security-Policy: default-src 'self'`; `Cache-Control: no-store` on every page.
- Actions call the same database tools through `tfai_api_call` (`proposal_decide`, `posting_attest`, `settings_change_decide`); role, membership, exact version and hash are checked in PostgreSQL on every decision.

### 8.2 Approval in the conversation (H2-B06: Owner risk acceptance, D-12)

Kept. The Owner decided that the Owner's authenticated Claude conversation is the evidence of approval; REV-017 H2-B06 is overridden by D-12, not resolved. Guards kept: exact `version_no` and `content_sha256`; the tool description and the published skill require the AI to show the summary and obtain the Owner's explicit approval before calling; the audit event records the channel (`APP` or `MCP`) and the MCP client id.

## 9. Google access and retention (H2-B11), and R2 removal trace (H2-B10)

**Google access.** TaxFinanceAI's runtime (Worker, database) makes no Google Drive API call. Google Drive is accessed by (a) Claude's Google Drive connector, under the Owner's Claude account, for listing, copying and reading (Anthropic's integration), and (b) the Owner-run verifier, started by the Owner on the Owner's computer, not driven by an AI. Document content enters TaxFinanceAI only through (b). Whether Google's Workspace AI Tools Addendum applies to a personal Google account and to (a) is a question the Owner judges (the builder is not a lawyer); the design keeps TaxFinanceAI itself out of the AI-driven access path, and the retention question then concerns data the Owner obtained with an Owner-run tool for the Owner's own records.

**Bill-free stop conditions (runbook).** Stop and ask the Owner before any step that asks for billing details, a paid plan, a paid AI call, a second Claude custom connector beyond the plan's allowance, or Neon/Workers/KV quota beyond the free tier. The R2 instructions and the Workers Paid mention are removed from the runbook.

**R2 removal trace.** Worker: `BLOBS` binding, `blobs.js`, `aws4fetch`, R2 secrets, `source_upload_begin`/`_complete`/`source_download_link`, the `fetch` inventory (now: Google token endpoint for sign-in, Neon). Database: `tfai_source_blob`, `tfai_blob_store_check`, `tfai_op_blob_inventory`, `source_upload_authorize`, grants. Django and CLI: `operations/integrity.py` blob check → sweep; `backup.py` blob members and fences; `tfai_integrity_check` → sweep. Migrations: the drop migration refuses unless `tfai_source_blob` is empty (Neon has none: no Worker was deployed); a non-empty table is quarantined, not dropped. Tests and TEST/RTM rows are replaced in the same change.

## 10. REV-017 disposition

| Finding | Answer |
|---|---|
| H2-B01 | Verifier proves the pair: both revisions, complete bytes, equal SHA-256, roots (§2.2, §3.2) |
| H2-B02 | States and transitions (§3.3); evidence is the verified database text, so no live read at use time; transitive consumers; error classes (§4); persisted state changes |
| H2-B03 | Single verifier promotion path; S03R-05 kept; strict UTF-8; supported types; 20 MiB; Google-native and shortcuts refused (§3.2) |
| H2-B04 | Company roots as trusted Operator configuration; ancestry check; AI ids are claims (§2.2, §3.1) |
| H2-B05 | No Drive token in the Worker; Owner-confirmed first binding (H-05); server-side web sessions (§8.1) |
| H2-B06 | **Owner risk acceptance, D-12** (§8.2) |
| H2-B07 | Binding check at the action boundary; fenced upgrade and rollback with epoch bump; verified real-data transition (§5, §6) |
| H2-B08 | DCR reservation in PostgreSQL; no hashing in the Worker; measured budget (§5 H-04, H-06) |
| H2-B09 | Archive vs evidence recoverability; restore sweep before release; REV-012 controls kept; independent backup before real data (§7.1, D-13) |
| H2-B10 | Export read-back and completion record; R2 removal trace (§7.2, §9) |
| H2-B11 | No Google API in the runtime; Owner-run verifier; bill-free stop conditions; no trial phase (D-14) (§9) |
| H2-N01 | Batch plan confirmation, `batch_id`, orphan report (§3.1) |
| H2-N02 | Lock status separate; sweep coverage record (§2.3, §4) |
| H2-N03 | Release lists Worker release and catalogue digest; retired tool refusal tested (§5 H-07) |

## 11. Tests (written failing first, after design acceptance)

- Verifier (with a fake Drive API): pair verified; original ≠ copy; revision changes during read; partial read; Google-native; shortcut; wrong root; other company's root; over 20 MiB; invalid UTF-8; CRLF/BOM preserved; checksum cross-check mismatch.
- States: constraints and transitions; every consumer refuses non-`VERIFIED`; transitive refusals; sweep error classes do not change state; persisted exceptions.
- Worker: no Drive scope or Google API `fetch`; binding mismatch on `/mcp` and `/app/` writes nothing; DCR 21st reservation refused under concurrency, UTC rollover; first sign-in of an unbound account does not bind.
- Web app: session revocation and epoch bump; CSRF and cross-origin POST refused; exact-version decision; CPA read-only; `no-store`; escaped content; channel `APP`/`MCP` in audit.
- Backup/restore: inventory reconciliation over source records; quarantine until the restore sweep; obligations on non-verified sources block release. Export: incomplete package never marked complete; idempotent resume.
- Operator CLI: e-mail validation; identity bind; data-class change refused without the decision hash or the backup attestation.

## 12. Revision 4 corrections (answers TFAI-MVP-REV-CHATGPT-018)

REV-018 found the revision-3 direction sound and asked for focused corrections (its §8, H2R4-01 to H2R4-07). Each subsection below supersedes the named parts of §§2–9.

### 12.1 Supported byte verification (H2R4-01: H2-B01, H2R3-B01) — supersedes §3.2 step 2–3

`revisions.get?alt=media` is **not** used: Google allows it for binary revisions only when they are marked *Keep Forever*, which a read-only verifier cannot set. For each of the two files, independently:

1. `files.get` metadata **M1**: `headRevisionId`, `size`, `md5Checksum`, `sha256Checksum`, `mimeType`, `trashed`, `parents` (and the ancestry chain to the registered root, §12.2).
2. `files.get?alt=media` (current content), streamed into SHA-256 and MD5 with a byte counter and the 20 MiB limit.
3. `files.get` metadata **M2**, same fields and ancestry.
4. Accept only if M1 = M2 on every listed field, the byte count equals `size`, and the computed SHA-256 (and MD5) equal the Drive checksums of M1/M2 where Drive returns them. Otherwise `REJECTED` with the reason (`E-SOURCE-RACE`, `E-SOURCE-PARTIAL`, `E-SOURCE-CHECKSUM`).
5. The receipt records, per file, the **observed** `headRevisionId` and the interval `[M1 time, M2 time]`. The system claims only: "the bytes read between M1 and M2 hash to H while the file's head revision was R". It never claims a pinned revision.

Tests: ordinary unpinned file; revision change during the download (M1 ≠ M2); partial download; size mismatch; checksum mismatch; ancestry change between M1 and M2.

### 12.2 Byte verification vs custody, failure classes, roots (H2R4-02: H2-B02, H2-B04, H2R3-B03) — supersedes §2.2, §3.3, §4

**Two separate properties per source.**

| Property | Values | Set by | Meaning |
|---|---|---|---|
| `integrity_state` (historical) | `PENDING`, `VERIFIED`, `REJECTED`, `CHANGED` | verifier, sweep | Whether the recorded bytes were proven. `CHANGED` = a later observation of the **same** file found a different head revision or checksum |
| `custody_state` (current) | `AVAILABLE`, `UNCONFIRMED`, `UNAVAILABLE`, `RELOCATED`, `DELETED`, `RECOVERED` | sweep, recovery (§12.4) | Whether the evidence is currently recoverable at its registered location |

- `custody_confirmed_at` is the last time the sweep saw both files with the receipt's head revisions, not trashed, under the registered roots.
- `UNCONFIRMED`: no successful confirmation for more than **7 days** (configurable, Operator-set). Repeated unsuccessful sweeps therefore cannot keep a source looking current.
- `UNAVAILABLE`: `403`/`404` or other access failure. **A 404 never establishes deletion**: Google returns 404 also for objects the caller cannot see.
- `DELETED`: only `trashed = true` observed, or an explicit audited Owner disposition (`tfai_source_custody --deleted --reason …`).
- `RELOCATED`: same revision and bytes, but the ancestry no longer reaches the registered root (moved). HIGH exception; not usable for actions that need recoverable evidence.
- Transient errors (`401` → sweep stops with `E-DRIVE-REAUTH`; `429`, `5xx`, timeout) change nothing.

**Consumer predicates (uniform).**

| Action class | Requires |
|---|---|
| Imports and evidence citation (statement, snapshot, manual record, delivery, workpaper, manual AI result) | `integrity_state = VERIFIED` |
| Decisions that rely on recoverable evidence (`proposal_decide`, `posting_attest`, `proposal_reconcile`, `company_release`, `full_export`, `company_offboard`) | `integrity_state = VERIFIED` **and** `custody_state ∈ {AVAILABLE, RECOVERED}` with `custody_confirmed_at` within the freshness window, for every source in the lineage |

Both are checked in the same database transaction as the action. Sweep transitions and their HIGH exceptions are written in their own transaction (unchanged from §4).

**Root registry (H2R3-B03).** Table `tfai_drive_root` (company, role ∈ {`INBOX`, `PROCESSED`, `EXPORTS`}, folder id, `root_version`, valid_from, valid_to), written only by the Operator CLI and never exposed to MCP tools:
- unique folder id across all companies and roles (unique index); one current root per company and role;
- at registration the CLI reads the folder (`mimeType` must be `application/vnd.google-apps.folder`, not trashed) and its full ancestry, and refuses if any current root of any company is its ancestor or descendant (no nesting);
- every receipt stores the `root_version` of the roots it used; the commit transaction refuses if that version is no longer current (`E-ROOT-CHANGED`);
- ancestry is checked at M1 **and** M2 (after the media read);
- a root change marks every `VERIFIED` source of that company's affected role `UNCONFIRMED` (audited) until the next sweep confirms it under the new root.

### 12.3 Rollback, epoch and DCR lifecycle (H2R4-03: H2-B07, H2-B08) — supersedes §5 H-02, H-04

- **Rollback keeps the abandoned branch.** On rollback the abandoned (newer) Neon branch is renamed `abandoned-<timestamp>` and never deleted until a reconciliation record (`tfai_rollback_reconcile`) lists every financial write and authorization change after the branch point, with the Owner's disposition for each. The free plan's branch limit (10) is respected; the runbook stops if no branch slot is free.
- **Epoch cannot go backwards.** The epoch is a pair: the database `instance_epoch`, and an Operator-held **floor** recorded in the release/rollback record. After any restore or rollback the Operator sets `instance_epoch = floor + 1` before maintenance is lifted. In addition the Worker's OAuth KV namespace is **replaced** (new namespace id in the rendered `wrangler.toml`), so no pre-rollback grant or refresh token survives, whatever epoch the restored database holds.
- **DCR counter lifecycle.** Reservation is one atomic statement: `INSERT INTO tfai_dcr_day(day, used) VALUES (utc_today, 1) ON CONFLICT (day) DO UPDATE SET used = tfai_dcr_day.used + 1 WHERE tfai_dcr_day.used < 20 RETURNING used`. No row returned → `429`; error or timeout → `503` and **no** registration (an uncertain result never authorizes). After a rollback or restore, the Operator sets the current day's `used = 20` (conservative: no registration that day).
- **Measured budget (§11 addition).** After deployment: CPU time and subrequests per tool call, per sign-in and per `/register`; KV writes per sign-in; Neon compute hours per idle day. Failure tests: KV write failure after reservation; Neon unavailable; 21st registration under concurrency.

### 12.4 Evidence recovery with append-only custody (H2R4-04: H2-B09, H2R3-B04) — adds to §7.1

`tfai_source_recover --source <id> --file <path from the independent backup>` (Owner-run):
1. Hash the backup file locally (complete bytes); it must equal the source's recorded SHA-256 and size. Otherwise refuse.
2. The Owner places those bytes into the registered `PROCESSED` root through the Drive UI (the verifier stays read-only).
3. The verifier verifies the new file exactly as in §12.1 (M1/media/M2, roots) and requires the same SHA-256.
4. One transaction appends a **custody event** (`tfai_source_custody_event`: source, kind `RECOVERED`, old and new file ids, new head revision, receipt, actor, time). The original verification receipt and the original file ids are never updated. `custody_state = RECOVERED`; release eligibility is re-evaluated; REV-012 obligations are untouched.

The restore drill required by D-13/D-15 recovers at least one real source's **bytes** from the independent backup through this command and records the result.

### 12.5 Export with a separate writer and a fixed inventory (H2R4-05: H2-B10, H2R3-B02) — supersedes §7.2

- **Two identities.** The read-only verifier (`drive.readonly`) and an **export writer** (`tfai_export_write`), a separate installed-app credential with scope `drive.file` (it can create files and see only the files it created). The writer creates its own export folder `TFAI-Export-<company>-<export_id>` (registered as the company's `EXPORTS` root version for that export) and **uploads bytes** into it; it never uses `files.copy` and never touches Inbox or Processed.
- **Fixed inventory.** `tfai_export_open` freezes, in one database snapshot, the complete source inventory of the company with each source's integrity state, custody state, expected SHA-256 and size. Retries never change it.
- **Bytes.** For each `VERIFIED` source the writer obtains bytes through the verifier's §12.1 read of the copy (or, if the copy's head revision changed, of the recovered copy), checks the expected SHA-256, then uploads. Non-verified or unavailable sources are listed in the manifest with their state; they are never silently omitted.
- **Completion.** The read-only verifier downloads every destination and checks SHA-256 and size. `EXPORT_COMPLETE` only when every `VERIFIED` entry matches and every other entry carries an explicit disposition; otherwise `EXPORT_INCOMPLETE` with the list. Idempotent by `export_id`. Database export, secret scan, `SHA256SUMS`, offboarding serialization and non-executable approvals unchanged.

### 12.6 Google access and retention: compliance boundary (H2R4-06: H2-B11)

The builder is not a lawyer and does not determine the law. This table states the facts per path; the **determination is the Owner's** and is recorded as an Owner decision before real data (D-15 admission evidence, §12.7).

| Path | What happens | Facts relevant to the Owner's determination |
|---|---|---|
| Claude's Google Drive connector | The AI lists, copies, names folders under the Owner's Claude account | An Anthropic integration authorised by the Owner in Claude; its terms are Anthropic's and Google's. TaxFinanceAI receives no content through it (only file ids and names as claims) |
| Owner-run verifier and export writer | Started by the Owner on the Owner's computer; deterministic code; no AI in the loop | An installed-app OAuth client in the Owner's own Google Cloud project, used by its only user for the Owner's own records |
| PostgreSQL financial records | Verified text of statements and ledger exports, and derived accounting records | Acquired by the Owner-run verifier, not by an AI tool; the Owner's own accounting records |
| Independent backup | Owner-controlled copy of the Drive evidence | Made by the Owner (for example Google Takeout) |
| Disconnection or revocation | Removing the Claude connector or the verifier credential | TaxFinanceAI keeps no Google credential; data stays as the Owner's records. If the Owner determines that a retention restriction applies to a path, the runbook gives the deletion procedure for the data acquired through it |

Primary sources for the Owner: Google Workspace AI Tools Addendum (last modified 2026-11-24) and the Google API Services User Data Policy.

### 12.7 Enforceable D-15 admission (H2R4-07: H2R3-B05) — supersedes §6's change command

`tfai_real_data_admit` creates an **admission record** (append-only table `tfai_admission`) and sets `data_class = real` in the same transaction only if every field is present and checks pass:

| Predicate | Evidence stored | Check |
|---|---|---|
| H-2 implemented | Implementation commit, release record path and SHA-256, deployed Worker release id | Release record exists in the deployed release; its tested commit equals the given commit; deployed contract digest equals `tfai_instance` |
| Independent closure | For each required review record (REV-014, REV-015, REV-016, REV-017/018 or successors): the **PR comment URL** where the reviewer posted it (D-16), its content SHA-256, and the disposition line per blocking finding | The Owner confirms each disposition interactively; the command refuses any finding not `CLOSED` except H2-B06 (D-12). A builder-written summary is not accepted as evidence |
| Independent backup | Backup manifest SHA-256 and the Owner's attestation | Present |
| Tested recovery | The §12.4 recovery receipt id from the drill | Receipt exists, kind `RECOVERED`, hash equal |
| Deployment verified | Instance UID, contract digest | Equal to `tfai_instance` |
| Owner authorization | The Owner types the exact admission phrase shown by the command (`ADMIT REAL DATA <instance uid>`) | Exact match; audited |

### 12.8 Non-blocking advice adopted (H2R3-N01 to N04)

- N01: verifier and writer credentials in the OS credential store (Windows Credential Manager via `keyring`), file fallback with owner-only permissions; credentials and document bytes never logged.
- N02: every receipt records verifier version, release digest, receipt schema version and an execution id.
- N03: supported types are exactly `text/csv`, `text/plain`, `application/pdf`; the 20 MiB boundary is tested against Neon storage and serialization; a PDF parser failure leaves the bytes verified with `extraction = FAILED` (no text).
- N04: fault-injection tests: interruption after the media read, uncertain database commit (the receipt id is idempotent), credential expiry during verification, duplicate receipt submission.

### 12.9 Disposition of REV-018

| Finding | Revision 4 answer |
|---|---|
| H2-B01, H2R3-B01 | §12.1 |
| H2-B02, H2-B04, H2R3-B03 | §12.2 |
| H2-B07, H2-B08 | §12.3 |
| H2-B09, H2R3-B04 | §12.4 |
| H2-B10, H2R3-B02 | §12.5 |
| H2-B11 | §12.6 (facts; Owner determination recorded before real data) |
| H2R3-B05 | §12.7 |
| H2R3-N01 to N04 | §12.8 |
