# TFAI H-2: original custody in the Owner's Google Drive, deployment hardening, dual-channel approval

| Field | Value |
|---|---|
| Status | PROPOSED design, **revision 5** (2026-11-30). One consolidated normative specification (REV-019 H2R4-N03); it replaces revisions 1–4 entirely. No code changed yet |
| Decisions | `governance/decisions/TFAI-DEC-MVP-DEV-06F.md` D-01 to D-16 (fixed) |
| Reviews answered | REV-017 (on rev 2), REV-018 (on rev 3), REV-019 (on rev 4). Dispositions in §14 |
| Amends | ARCH-H1 §1–§2 (R2); `docs/design/TFAI_Worker_Design.md` W-06 to W-12; FSD FC-02.01, FC-10.03/04, FC-10.07 |
| References (read-only, D-11) | Balnexa `eea42d5`; zos-agent-MPBSDP `4c5394e`; personal-ai-assistant `71ce6a7` |
| Data | Targets real data (D-14), admitted only through §11. Repository, tests and fixtures stay synthetic. No payment method on any service (D-01) |

Normative words: **must**, **must not**, **may**. Where this text and an older revision differ, this text applies.

## 1. Principles

1. **Claims vs evidence.** The AI (Claude, through its Google Drive connector) produces *claims*: file ids, names, batch plans, proposals. Only the **Owner-run verifier** (§4) turns a claim into *evidence*. PostgreSQL enforces every financial and authorization invariant. The Worker is an interface only.
2. **No Google API in the runtime.** The Worker and the database make no Google Drive call and hold no Google Drive credential. Google sign-in in the Worker uses `openid email` only.
3. **No card (D-01).** Workers Free, Workers KV Free, Neon Free, Google Drive and Google Cloud (installed-app OAuth, Testing status) are used without a payment method. Any step that asks for billing details, a paid plan, a paid AI call, a second Claude custom connector beyond the plan's allowance, or quota beyond a free tier **stops** for the Owner. R2 is removed (§12).
4. **History is never rewritten.** Verification receipts, custody events, admission and compliance records are append-only.

## 2. Folders and roots

### 2.1 Folders per company (D-02, D-03)

| Folder | Registered role | Written by |
|---|---|---|
| `20-Inbox/` | `INBOX` | **Owner only**. Nothing else renames, moves, edits, trashes or cleans it |
| `30-Processed/` | `PROCESSED` | AI (Claude Drive connector, server-side copy) and the Owner for recovery (§7) |
| `40-Exports/` | `EXPORTS` | Export writer only (§8), one sub-folder per export |
| `00-Governance/` | — | AI; the Owner publishes |

Inbox separation is procedural (the AI acts with the Owner's Google identity) and is backed by detection: the verifier and the sweep check the Inbox original on every observation.

### 2.2 Root registry (H2-B04, H2R3-B03)

Table `tfai_drive_root(company_id, role, folder_id, root_version, valid_from, valid_to, registered_by)`, written only by the Operator CLI, never readable or writable by MCP tools.

- `tfai_root_register` runs under one transaction-level advisory lock `tfai_root_lock_key()` (registrations are serialized).
- A folder id appears at most once across all companies and roles (unique index on current rows). One current root per (company, role).
- At registration the CLI reads the folder (`mimeType = application/vnd.google-apps.folder`, not trashed) and its full ancestor chain. It refuses if any current registered root of any company is an ancestor or a descendant of it.
- **Chain rule (every observation).** For any file the verifier, sweep or writer accepts, the live ancestor chain from the file to its claimed root must (a) reach the claimed company's current root of the required role and (b) contain **no other registered root** of any company or role. A root moved under another company's root therefore fails (b). The chain is read at M1 and at M2 (§4.2). The commit transaction receives the chain's folder ids and re-checks (a) and (b) against the registry, together with the `root_version`.
- A root change (new version) sets the custody of every source of that company bound under the old root to `UNCONFIRMED` (audited) until the sweep confirms it under the new root.

## 3. Data model

| Object | Content | Mutability |
|---|---|---|
| `tfai_source_record` | company, kind, name, `batch_id`, `integrity_state`, `sha256`, `size_bytes`, text (via `tfai_source_text`), extraction state | `integrity_state` changes only `PENDING → VERIFIED | REJECTED`; `sha256`/`size_bytes` set once |
| `tfai_verification_receipt` | source, inbox and copy file ids, observed head revisions, M1/M2 times, chain folder ids, `root_version`, SHA-256, MD5, size, provider-checksum presence and comparison per file (H2R4-N01), verifier version, release digest, receipt schema version, execution id | append-only, immutable |
| `tfai_custody_binding` | source, binding no., kind `ORIGINAL | RECOVERED`, inbox/copy file ids (the copy is the evidence object), observed head revision, root version, receipt id, created | append-only; the **active binding** is the highest binding no. |
| `tfai_custody_observation` | binding, observation time, result (§6), chain ids, root version, sweep run id | append-only |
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

The verifier is a deterministic Operator command on the Owner's computer: installed-app OAuth client in the Owner's own Google Cloud project (Testing status, the Owner as sole test user), scope `drive.readonly`; credentials in the OS credential store (`keyring`; owner-only file fallback); credentials and document bytes never logged (H2R3-N01). It writes through the Operator role.

For the Inbox original and the copy, independently:
1. **M1:** `files.get` metadata (`headRevisionId`, `size`, `md5Checksum`, `sha256Checksum`, `mimeType`, `trashed`) and the ancestor chain (§2.2).
2. **Media:** `files.get?alt=media` streamed into SHA-256 and MD5, counting bytes, limit 20 MiB.
3. **M2:** same as M1.
4. Accept only if: M1 = M2 on every field and chain; byte count = `size`; SHA-256 (and MD5) equal the provider checksums where Drive returns them (presence and comparison recorded); type is `text/csv`, `text/plain` or `application/pdf` (Google-native types and shortcuts refused); chain rule holds.

The receipt claims only that the bytes read between M1 and M2 had that hash while the head revision was the one observed; it never claims a pinned revision or an atomic Drive snapshot (H2R4-N01).

Then: both files' SHA-256 and size must be equal. For `STATEMENT_CSV` and `LEDGER_SNAPSHOT`: strict UTF-8 decoding of the verified bytes, no line-ending normalisation, BOM kept in the bytes; the database re-runs `tfai_source_csv_check` (S03R-05). PDFs: local text extraction with `pypdf`, stored as evidence-only text linked to the hash; parser failure gives `extraction = FAILED`, bytes still verified.

**Commit (one transaction per candidate):** check actor (Owner), company, candidate still `PENDING`, root version current and chain rule on the supplied chain ids; insert the receipt and binding no. 1 (`ORIGINAL`); set `VERIFIED`, hash, size, text. Any failure → `REJECTED` with the reason (terminal; the AI must propose a new copy). The receipt id is generated before the media read and the commit is idempotent on it (uncertain commit, duplicate submission: H2R3-N04).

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

## 8. Export (H2-B10, H2R3-B02, H2R4-B03)

- **Boundary vs destination.** The company's `EXPORTS` root (§2.2) is a stable, registered folder. Each export gets an immutable **destination binding** `tfai_export_destination(company_id, export_id, folder_id, exports_root_version, created_by)`: a sub-folder created by the export writer directly under the `EXPORTS` root, registered once, never replaced. Retries and resumes use the same binding, never a newer one. Destinations of different exports and companies are distinct (unique folder id).
- **Writer.** `tfai_export_write`: a separate installed-app credential with scope `drive.file`, used only to create the destination sub-folder and upload files into that exact folder. Before every upload and at finalization it checks that the target folder id equals the export's binding and that its parent is the company's current `EXPORTS` root. It never reads or writes Inbox or Processed. (Google's `drive.file` covers files the app created or files opened or shared with it; the writer opens nothing else.)
- **Snapshot.** `tfai_export_open` freezes, in **one** database snapshot, the database package (company-scoped tables, secret scan, `SHA256SUMS`, non-executable approvals) and the complete source inventory with each source's integrity state, active binding, expected SHA-256 and size. Retries never change it. Offboarding serialization (REV-012 R04) is unchanged.
- **Bytes.** For each source with `P_RECOVERABLE`, the verifier reads the active binding (§4.2), requires the expected SHA-256, and the writer uploads those bytes.
- **Two completion results.**
  - `INVENTORY_REPORT_COMPLETE`: every inventory entry has a recorded result (uploaded and read back, or not exportable with its state).
  - `EVIDENCE_PACKAGE_COMPLETE`: additionally, every source referenced by a retained financial record is uploaded and read back by the read-only verifier with matching SHA-256 and size.
  
  `custody_record` (custody transfer) requires `EVIDENCE_PACKAGE_COMPLETE`. A disposition can make a report complete, never a package.

## 9. Deployment hardening

| ID | Specification |
|---|---|
| H-01 | Every database action (`tfai_api_call`, `/register` reservation, web-app actions) first runs `tfai_binding_check(instance_uid, contract_digest, schema_head_min, schema_head_max)` against `tfai_instance` (uid, contract digest, data class, maintenance, epoch, head). Mismatch → `E-BINDING-MISMATCH`, nothing written. `/healthz` may cache for 60 s for readiness only |
| H-02 upgrade | Maintenance on (drains writers) → Neon backup branch, verified to exist with head = main → migrate → epoch bump → deploy the Worker built for the new contract → verify that the old deployment's grants are refused → maintenance off. Worker-first only when both schema heads are in the tested range |
| H-02 rollback (H2-B07) | Maintenance on for **both** the current and the target branch. Rename the abandoned branch `abandoned-<ts>`; never delete it before reconciliation. Point `DATABASE_URL` at the target; set `instance_epoch = floor + 1` (Operator-held floor from the release/rollback record); render a new OAuth KV namespace; set today's DCR `used = 20`; deploy; verify the new epoch and that the old deployment and old grants are refused. Then: every company with a financial write or an authorization change after the branch point (from the abandoned branch's audit) **stays quarantined** (B-19 quarantine) until `tfai_rollback_reconcile` records the Owner's disposition for each listed change; only unaffected companies leave maintenance |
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

`tfai_compliance_decide` records an Owner decision (append-only) with: the access paths in use (Claude Drive connector; verifier; export writer; database retention; independent backup; disconnection handling); for each, `PERMITTED | NOT_USED | PROHIBITED | UNRESOLVED`; the Google account and Cloud project ids; the documents relied on with their URL, version or last-modified date and the SHA-256 of the text the Owner read; the retained-data lifecycle (accounting retention, behaviour on disconnection). The factual input for the Owner is `docs/design/TFAI_H2_Compliance_Decision_Input.md` (Workspace AI Tools Addendum of 2026-11-24 and Google's roadmap dates 2027-02-01 / 2027-04-01; Google API Services User Data Policy; Workspace user-data policy; Drive scope classification of `drive.readonly` as restricted). The builder and the reviewer make no legal determination. A material change (terms version, account or project, enabled path) is recorded with `tfai_compliance_reopen`, which disables real-data imports until a new decision; finalized accounting records are never deleted automatically.

### 11.3 Admission record

`tfai_real_data_admit` writes an append-only `tfai_admission` row and sets `data_class = real` in the same transaction only if all checks pass. The command **fetches the evidence itself**; nothing is accepted as a typed claim.

| Predicate | Evidence the command obtains and checks |
|---|---|
| H-2 implemented and deployed | Release record from the deployed release: tested commit, evidence run, contract digest = `tfai_instance`, deployed Worker release id |
| Independent closure | Review records: REV-014 to REV-018 from their pinned repository files (pre-D-16); REV-019 and later from the PR comments by API (D-16), each with SHA-256, record id and reviewed commit checked. The command builds the **complete finding inventory** across all records (later records supersede earlier dispositions) and refuses if any blocking finding is not `CLOSED` in the latest independent record that disposes of it, except H2-B06 (D-12). The Owner confirms each record interactively; the builder's summaries are not evidence |
| Independent backup | Latest backup manifest attestation (§10) |
| Tested recovery | `tfai_drill_receipt` (§11.1) whose manifest and procedure match the current release |
| Compliance | Latest `tfai_compliance_decide` record: every enabled path `PERMITTED`, configuration ids equal the live configuration, not reopened |
| Deployment | Instance uid, contract digest, epoch |
| Owner authorization | The Owner types `ADMIT REAL DATA <instance uid> <evidence bundle sha256>` |

The admission row stores the SHA-256 of the evidence bundle (all fetched records and receipts).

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
| H2-B04, H2R3-B03 | §2.2 (serialized registration, chain rule at M1, M2 and commit) |
| H2-B05 | §9 H-05, §13 |
| H2-B06 | D-12 (Owner risk acceptance) |
| H2-B07 | §9 H-01, H-02 (rollback quarantine until reconciliation; both targets fenced; epoch and old-deployment rejection verified) |
| H2-B08 | §9 H-04, H-06 |
| H2-B09, H2R3-B04 | §7, §10 |
| H2-B10, H2R3-B02, H2R4-B03 | §8 |
| H2-B11, H2R4-B04 | §11.2 and the decision input document |
| H2R3-B05 | §11.3 |
| H2R4-B01 | §11.1 |
| H2R3-N01..N04, H2R4-N01..N03 | §4.2, §5, this consolidation |

## 15. Tests (written failing first, after design acceptance)

Verifier: unpinned file; M1 ≠ M2; partial read; size or checksum mismatch; provider checksum absent; Google-native; shortcut; wrong root; chain through another company's root; root moved after registration; concurrent root registrations; 20 MiB boundary; invalid UTF-8; CRLF/BOM preserved; PDF parser failure; interruption after media read; uncertain commit; credential expiry mid-run; duplicate receipt.
Custody: every observation result; repeated sweep; freshness expiry; root version change; recovery after `CHANGED`; recovered copy later relocates or disappears; failed recovery hash; stale recovery receipt.
Consumers: each action class against each predicate.
Restore: incomplete inventory; byte verification of obligation sources; release blocked until recoverable.
Export: two simultaneous exports of one company; two companies; E1 interrupted, E2, E1 resumed on its own binding; moved or wrong-company destination; duplicate destination; missing item; report-complete vs package-complete; custody transfer refused on an incomplete package.
Deployment: binding mismatch on every write path including `/register`; rollback leaves affected companies quarantined; old grants refused after epoch; DCR concurrency and rollover; measured budget.
Admission: empty instance passes after the drill; missing, failed or mismatched drill; missing, unresolved, prohibited or mismatched compliance decision; a review record with a wrong hash or commit; an open blocking finding in a successor record; wrong typed phrase.

## 16. Revision history

| Rev | Commit | Change |
|---|---|---|
| 1 | `d040de7` | Drive custody, AI-supplied checksum |
| 2 | `b148cbe` | Worker reads Drive with the user's token (REV-017: REQUEST_CHANGES) |
| 3 | `af6e077` | Owner-run verifier, no Google API in the runtime (REV-018: REQUEST_CHANGES) |
| 4 | `359bd05` | REV-018 corrections as §12 (REV-019: REQUEST_CHANGES) |
| 5 | this commit | Consolidated normative specification; REV-019 corrections |
