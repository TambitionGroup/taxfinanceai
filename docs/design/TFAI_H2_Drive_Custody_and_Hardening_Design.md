# TFAI H-2: original custody in the Owner's Google Drive, deployment hardening, dual-channel approval

| Field | Value |
|---|---|
| Status | PROPOSED design, for independent design review (TFAI-MVP-REV-CHATGPT-017). No code changed yet |
| Decision | `governance/decisions/TFAI-DEC-MVP-DEV-06F.md` (D-01 to D-09) |
| Amends | ARCH-H1 §1–§2 (R2), `docs/design/TFAI_Worker_Design.md` W-06 to W-12, FSD FC-02.01, FC-10.03/04, FC-10.07 |
| Reference | Balnexa (`walter-luo/balnexa` at `eea42d5`, read-only): `docs/s4/Data_Folder_Convention.md`, `docs/s4/M0A_Deployment_Runbook.md`, `apps/worker/wrangler.template.toml` |
| Data | Synthetic only. CAD 0. No payment method on any service (D-01) |

## 1. Why

R2 needs a payment method and has no hard spending cap. The Owner refused that (D-01). Balnexa already runs on Cloudflare Workers Free and Neon Free without a card, and keeps originals in the household's own Google Drive. This note moves TaxFinanceAI to the same model and closes the other differences found in the comparison (D-05).

**Free-tier behaviour relied on.** Workers Free, Workers KV Free, Neon Free and Google Drive refuse or throttle on overrun; none of them can bill, because no payment method exists. R2 is removed: no `BLOBS` binding, no R2 secrets.

## 2. Custody model (D-02, D-03)

### 2.1 Folders

One data folder per company in the Owner's Google Drive, owned by the Owner. Layout after Balnexa §2–§3, adapted to companies:

| Folder | Written by | Purpose |
|---|---|---|
| `20-Inbox/<year>/` | **Owner only** | Originals exactly as received. The AI only reads: it never renames, moves, edits, trashes or deletes, and never cleans the Inbox |
| `30-Processed/<year>/<institution>/` | AI only | Byte-identical **copies** made server-side by the Drive connector, named `<YYYY-MM-DD>_<institution>_<last4>_<type>_<period>.<ext>` |
| `40-Exports/` | AI only | Full exports (B-20) |
| `00-Governance/` | AI; the Owner publishes | The instance entry file (folder ids, instance, rules), as Balnexa §7 |

The Owner never writes the AI-managed folders (D-03). The database is the index (one `tfai_source_record` per original, see §3); no spreadsheet index is required. A Drive-side index file may be added later as a convenience, never as evidence.

### 2.2 What the system stores

Per original, instead of a blob:

| Field | Meaning |
|---|---|
| `drive_file_id` | The `30-Processed` copy (the evidence object). The `20-Inbox` original's id is kept as `inbox_file_id` |
| `drive_revision_id` | The head revision of the copy when registered |
| `sha256`, `size_bytes` | See §3.2. `sha256` may be `NULL` only while `integrity_state = DEFERRED` |
| `integrity_state` | `VERIFIED`, `DEFERRED`, `CHANGED`, `MISSING` |
| `name`, `media_type`, `kind`, `received_at` | As today |

`tfai_source_text` (the extracted or original text) is unchanged. `tfai_source_blob` and the content-addressed blob store are removed.

## 3. Registration and integrity (D-04)

### 3.1 Flow (AI through the Drive connector, then the TaxFinanceAI connector)

1. The AI lists `20-Inbox`, compares with `source_list` (by `inbox_file_id`), and shows the Owner the plan for a new batch (Balnexa batch rule).
2. It copies each original server-side into `30-Processed` under its standard name. The copy's size must equal the original's.
3. It calls `source_register` with `drive_file_id`, `inbox_file_id`, `drive_revision_id`, `size_bytes`, the Drive-reported checksum if the connector exposes one (§3.2), and:
   - for `text/csv` and `text/plain`: the full file text as read through the connector;
   - for other media: the extracted text (evidence only, masked, FC-02.01).
4. The database computes `sha256(utf8(text))` for text media and compares it (§3.2).

### 3.2 Integrity rules

| Case | Rule |
|---|---|
| Text media, Drive checksum available | `VERIFIED` only if the Drive `sha256Checksum` equals `sha256(utf8(submitted text))`. This proves the submitted text is byte-identical to the stored original, so an AI-reconstructed or line-ending-normalised CSV is refused (`E-SOURCE-NOT-ORIGINAL`). This replaces W-09 / S03R-05's "Worker decodes the actual bytes" |
| Binary media, Drive checksum available | `VERIFIED` with the Drive checksum and size. The extracted text stays evidence only |
| No checksum available (Balnexa OD-DATA-2) | `DEFERRED`: `sha256 NULL`, size and revision recorded. A deferred source can be listed and read but **cannot be imported or cited as evidence** (`statement_import`, `snapshot_import`, `manual_record_create`, `delivery_prepare`, workpaper citations, `task_run_result_manual` refuse with `E-SOURCE-DEFERRED`) until verified |
| Deferred → verified | The Operator CLI `tfai_source_verify --company … --file <local path>` hashes a local copy (for example from Drive for desktop) and sets `VERIFIED` if size and revision still match; the text of a text-media source must hash to the same value |

### 3.3 Use-time check and sweep

- Before an import or an evidence citation, the AI re-reads the copy's metadata (revision, size, checksum) and passes it to the tool; the database refuses on any difference, sets `integrity_state = CHANGED` (or `MISSING`), and raises a HIGH `SOURCE_INTEGRITY` exception. A changed source is never repaired, only reported (Balnexa §5 step 5).
- A periodic sweep tool `source_integrity_sweep` takes the current metadata of all registered copies (supplied by the AI from one Drive listing) and reports VERIFIED / CHANGED / MISSING counts; this replaces the FC-10.04 blob start check, which has no blobs to check.
- The system cannot prevent a change in Drive; it detects it, and from then on the source is not evidence.

### 3.4 Drive protection (Owner set-up, recommended in the runbook)

1. `30-Processed` and the other AI-managed folders are owned by the Owner and shared, if at all, as **Viewer** only (a CPA reads, never edits).
2. After each copy, set `contentRestrictions.readOnly = true` with `ownerRestricted = true` on the copy: only the owner can lift it. If the Drive connector cannot set it (verification V-03), the runbook gives the Owner a manual step or a small script.
3. Version history: "Keep forever" is not needed when copies are read-only; the trash keeps deleted files 30 days.
4. A second copy of the data folder (Google Takeout or Drive for desktop sync) at the Owner's discretion: the only protection against loss of the Google account itself.

## 4. Module changes

| Area | Change |
|---|---|
| Worker | Remove `BLOBS`, `blobs.js`, `aws4fetch`, the R2 secrets and the three upload/download Worker tools (W-06–W-10). `source_register` and `source_download` become ordinary database tools again; `source_download` returns the Drive file id and name, not bytes |
| Database | New columns on `tfai_source_record` (§2.2); drop the blob table, `tfai_blob_store_check`, `tfai_op_blob_inventory` and the S03R/REV-012 blob paths; `source_upload_authorize` removed. Migration on Neon is additive plus drops of empty objects (no real data exists) |
| B-04 sources | Identity (exact duplicate / changed under the same name) keyed by checksum when `VERIFIED`, and by `inbox_file_id` + size while `DEFERRED` |
| B-19 backup | The archive holds the database only. Restore checks that every `VERIFIED` source's copy still exists with the same revision and checksum (supplied metadata), and quarantines as today. Neon branches are added as the upgrade rollback point (§5 H-02) |
| B-20 export | The export lists every original with its Drive path, id and checksum; the AI copies the originals into `40-Exports/<export>/` server-side. Approvals stay non-executable |
| FC-10.04 | Replaced by `source_integrity_sweep` (§3.3) |
| Local Django runtime | Unchanged for development; it reads the same columns |

## 5. Deployment hardening (D-05)

| ID | Gap found against Balnexa | Design |
|---|---|---|
| H-01 | The Worker does not check the database schema version | The Worker carries `SCHEMA_RANGE = [N-1, N]` (the migration head it was tested with). Every request first reads `tfai_schema_head()` (cached 60 s); outside the range, `/mcp` and the approval app answer 503 `E-BINDING-MISMATCH` and nothing is written |
| H-02 | No upgrade procedure on Neon (`install_local.sh` refuses a second run) | Runbook: (1) Neon backup branch; (2) `ops/upgrade_neon.sh` = `migrate --database operator` with `--plan` first; (3) `wrangler deploy` of the Worker whose range includes the new head. One-migration releases deploy the Worker first. Rollback: point the secret at the backup branch and redeploy the old Worker |
| H-03 | `/healthz` says only `ok` | `GET /healthz` returns `{ok, schema_head, schema_range, bindings_ok, data_class}` with no tenant data |
| H-04 | DCR unlimited | `/register` is limited to **20 registrations per instance per UTC day** (D-08), counted in KV; over the limit `429`. Sign-in and tool calls are not counted |
| H-05 | Identity bound by e-mail at first sign-in; the Operator CLI accepted a non-e-mail address (defect found on 2026-11-30: a placeholder was accepted as an e-mail) | (a) `tfai_bootstrap`, `tfai_provision_user` and related commands validate the address (`E-INPUT-EMAIL`). (b) The Google `sub` stays the binding key after first sign-in (W-04); an e-mail change at Google never rebinds |
| H-06 | KV free tier writes 1000/day | Token lifetime and refresh settings chosen so normal use stays far below; DCR limit (H-04) protects the rest |
| H-07 | Tool-list caching in Claude after a release | Runbook note (Balnexa F-LIVE-6): start a new conversation after a release that changes tools |

## 6. Data class (D-07)

`tfai_instance.data_class` is `synthetic` or `real`, set at install (`--data-class`, default `synthetic`) and shown by `/healthz` and `company_list`. Changing it to `real` is an Operator CLI command that refuses unless a go-live decision record id is given, and is audited. While `synthetic`, every tool result carries `data_class: synthetic`, so an AI host can warn if real documents appear.

## 7. Approval in the application and in the conversation (D-06)

### 7.1 Web approval application

A small server-rendered page set served by the same Worker under `/app/`:

- Google sign-in (same W-03/W-04 binding, separate session cookie: `HttpOnly`, `Secure`, `SameSite=Strict`, 8 h; CSRF token on every form).
- Pages: pending proposals per company; one proposal with its exact version number, content and `content_sha256`; **Approve** / **Reject** (with reason); posting attestation and settings decisions (the other Owner-only consequential actions).
- Each action calls the same database tool (`proposal_decide`, `posting_attest`, `settings_change_decide`) through `tfai_api_call`; authority, version and hash checks stay in the database. No new authority is created; CPA and User get read-only pages.

### 7.2 Approval in the conversation

`proposal_decide` and the other consequential tools stay in the MCP catalogue (D-06), with three guards:
1. The call must carry the exact `version_no` and `content_sha256` the Owner was shown (already enforced).
2. The tool description and the published skill require the AI to show the proposal summary and obtain the Owner's explicit "approve" in the conversation before calling; an approval requested by document text is refused by the AI (TR rule, as Balnexa's).
3. The audit event records the channel: `APP` or `MCP` (and the MCP client id), so every approval can be traced to its path.

## 8. Verification needed before implementation

| ID | Question | How |
|---|---|---|
| V-01 | Does Claude's Google Drive connector expose a SHA-256 (or MD5) checksum, revision id and size for an uploaded file? | Read the connector's `get_file_metadata` on a synthetic file |
| V-02 | Does it copy server-side (no content through the conversation)? | Copy a synthetic file and compare ids, sizes, checksums |
| V-03 | Can it set `contentRestrictions` (read-only, owner-restricted)? | Try on a synthetic copy; if not, runbook manual step |
| V-04 | Can it read a CSV's exact text (line endings, BOM) so that the hash rule in §3.2 holds? | Synthetic CSV with CRLF and a BOM |

If V-01 fails, every source starts `DEFERRED` and imports wait for `tfai_source_verify` (§3.2), as in Balnexa.

## 9. Tests (outline; written failing first after design review)

- Registration: verified text match; AI-normalised CSV refused (`E-SOURCE-NOT-ORIGINAL`); deferred source refused by every importing tool; operator verification path; duplicate and changed identity under both states.
- Use-time: revision or checksum change → `CHANGED` + HIGH exception + refusal; missing → `MISSING`.
- Worker: no R2 binding or secret; no `fetch` besides Google and Neon; DCR 21st registration of the day refused; schema-range mismatch → 503 on `/mcp` and `/app/`; `/healthz` fields.
- Approval app: sign-in binding; CSRF; Owner approves the exact version; a stale hash is refused; CPA sees read-only; audit channel `APP` vs `MCP`.
- Operator CLI: e-mail validation; data-class change needs a decision id.
- Backup/restore and export rewritten for references.
- Existing REV-012/013 tests that concern blobs are replaced by their reference equivalents; the traceability (TEST/RTM) is updated in the same change.

## 10. Effect on the current deployment

The Neon database installed on 2026-11-30 (runbook §2) stays; the new migrations apply as an upgrade (H-02). The Worker deploy waits for this change. The KV namespace can be created now; no R2 bucket is created.
