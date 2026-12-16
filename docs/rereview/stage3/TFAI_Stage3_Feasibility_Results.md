# TaxFinanceAI — Stage 3 Feasibility Results (builder evidence)

| Field | Value |
|---|---|
| Document ID | TFAI-S3-RES-001 |
| Revision | 0.6 (2026-12-12): V-19 added (backup roles and rotation, restore identity; CX-05, CX-06, OD-055); free-tier facts of §6 (CX-15). Rev 0.5 (2026-12-12): final Stage 3 round (TFAI-RR-S3-REV-003): V-01…V-05 revised for on-demand intake (OD-046), V-18 added, V-16/V-17 widened (OD-047, OD-048), evidence-retention rule for failed runs (OD-051). Rev 0.4 (2026-12-11): V-10 v3 (transactional sequence restore, full target-state comparison, forced failures N6/N7, nonzero restore obligations, backup-role effective grants) for TFAI-RR-S3-REV-002; V-16 and V-17 planned for Owner directives OD-044 and OD-045. Rev 0.3: V-10 v2 (owner-role restore from files into a fresh release install) and the Neon owner-method check added; qualifications from TFAI-RR-S3-REV-001 recorded. Rev 0.2: Google-side probe results (Owner ran the probe 21:32–21:38 UTC) |
| Prepared by | Claude (builder) |
| Status | **Builder evidence only.** Not independent verification. Synthetic data only. No production access, deployment or cost |
| Plan | Architecture rev 0.2 §9.1 (V-01…V-15); V-16, V-17 added with FD-S3-001 rev 0.4; V-18 with rev 0.5 |

## 1. Environment

| Item | Value |
|---|---|
| Local database | PostgreSQL 17.12 from npm `@embedded-postgres/linux-x64@17.12.0-beta.19` (tarball SHA-256 `f9d4f8a4…7269ec9`, same as the R0 evidence), disposable cluster on 127.0.0.1:55432 |
| R0 code | Tag `v0.1.0-phase1` (`554159c`) and tested commit `61697a8`, Python 3.12, locked dependencies |
| Neon | New project `tfai-stage3-qa-synthetic`, 0.25 CU, PostgreSQL 17.12; the production project was not touched |
| Google | Owner-run Apps Script probe `stage3/apps_script_probe/` in the Owner's consumer Google account, V8 runtime; results read through the Google Drive connector, identifiers redacted in `results/V-01_02_04_05_apps_script_probe_results.json` |

**Baseline:** the full R0 suite on this cluster at the tag: 755 passed, 5 skipped (Docker unavailable), **4 failed**. The 4 failures are repository review-chain and admission checks (documentation committed to the tag after the last review). They stay open: the review-chain evidence must be repaired before the next release, without disabling those checks. The same two test files at the tested commit `61697a8` gave 28 passed; that explains the failures but is not a clean run at the tag. Evidence: `results/R0_baseline.txt`.

## 2. Results

| # | Item | Result | Evidence | Note |
|---|---|---|---|---|
| V-01 | Apps Script quotas, 20 MiB, SHA-256 speed | **PASS with a limit** | `results/V-01_02_04_05_apps_script_probe_results.json` | 20 MiB file: byte read 8.1 s, SHA-256 + MD5 in script 38.0 s, whole observation 48 s; Inbox + copy of all six files 191 s in one run (limit 6 min). At this speed one run handles about 2 × 20 MiB, and 90 min/day trigger time allows roughly 1 GB/day of verification. Enough for one operator; see F3-05 |
| V-02 | Trigger persistence; restricted scope in a personal script | Consent: **PASS** (Owner passed the "unverified app" screen; `gmail.readonly` call succeeded). Persistence: RUNNING (hourly heartbeat started 21:38 UTC; read again after about 3 days) | as V-01 | |
| V-03 | Agent binding, stale root, revocation, replay, overlap | **PASS, database pattern only** (7 tests). Not yet covered: wire-byte signature, Processed root version, per-binding revoke, malformed/NULL inputs, revoke and root-change races, receipt conflict (FD rev 0.3 FU-1). Apps Script overlap: **INCONCLUSIVE**, two one-off triggers were created but only one execution was recorded (it held the lock) | `results/V-03_07_08_09_db_probe_pytest.txt`, V-01 file | The database unique key alone guarantees one receipt (8 concurrent registrations → 1 receipt), so overlap safety does not depend on the script lock |
| V-04 | H-2-equivalent receipts | **PASS for byte-hash equality; not full H-2 equivalence** (paired WSL receipts and adverse ancestry/revision/copy cases still to test): all 6 files, Inbox and copy SHA-256 equal; own MD5 = Drive `md5Checksum`; own SHA-256 = Drive `sha256Checksum`; SHA-256 and MD5 equal the builder's independently computed values for the 4 generated files and the PDF; M1 = M2; parent chain reaches My Drive | as V-01 | Text layer: see F3-01. Drive OCR of the PDF returned the full text (both amounts found) |
| V-05 | Interrupted-run recovery | PARTIAL: idempotent registration PASS (database); restartable copy implemented in the probe but not exercised (only one intake run). FD rev 0.3 makes the copy mapping durable in Drive (`appProperties`); interruption after copy, mid-read and lost response are implementation tests | as V-03 | Exercise in implementation tests |
| V-06 | AI-host reading and binding to the receipt | **PASS (Claude host)**: the Drive connector read the Processed PDF text correctly and downloaded its bytes; SHA-256 of the downloaded bytes = receipt SHA-256 (`fff78f24…59e6`). The connector's metadata exposes no MD5 or revision (only etag, size, modified time). ChatGPT host: not tested by the builder | Drive connector calls, 2026-12-11 | Binding by **content hash of downloaded bytes** works and is stronger than MD5/revision (F3-06) |
| V-07 | AI handoff and stale write | **PASS** (2 tests) | as V-03 | |
| V-08 | Settings authority | **PASS** (1 test, 7 assertions) | as V-03 | |
| V-09 | Fiscal periods and historical window | **PASS** (1 test) | as V-03 | Short first period, two year-ends, window before the year, duplicate re-run, cross-period refusal |
| V-10 | Full backup and restore | **v3 builder PASS** (rev 0.4): sequences restored transactionally (`ALTER SEQUENCE … RESTART`), full target-state comparison (row content hashes, sequences, catalog), 7 negative cases incl. forced failures after the sequence restart (N6) and before commit (N7) with the target unchanged; source = R0 B-19 fixture: 15 restore obligations (11 posting search, 4 readback), 13 companies quarantined, new decision refused `E-QUAR-FROZEN`; backup reader: 0 of 98 tables writable, 0 of 351 functions executable. Two earlier v3 runs FAILED on defects in the probe's own checks, fixed and re-run on a new target. Not exercised: R0 release sweep, business-level revalidation and replay. v2 builder PASS kept as history. **Independent drill by ChatGPT: BLOCKED/NOT_EXECUTED** (S2R1-03, S3R1-01 open) | `results/V-10_owner_restore_builder_v3.json`, `db_probe/restore_probe_v3.py`; v2: `results/V-10_owner_restore_builder.json`, `results/V-10_neon_owner_method.md` | Builder evidence only; the probe writes local files from one read-only transaction and does not exercise the server-side materialize/upload/resume/complete tools |
| V-11 | QA isolation | PARTIAL: separate Neon project created, no production credential used | `results/V-14_neon_free_tier.md` | Second Worker not deployed (see §3) |
| V-12 | Ordinary web authorization | Covered by R0 suite (W-05 recheck tests in the 755 passed); no new web action yet | `results/R0_baseline.txt` | Re-test when R1 web actions exist |
| V-13 | Mail (R2) | NOT_EXECUTED | — | R2 not authorized |
| V-14 | Neon Free: pgcrypto, export time | **PASS with design change** | `results/V-14_neon_free_tier.md` | Whole-table serialization out of memory at 300,000 rows; batched export 4.3 s, 18 MB ciphertext |
| V-15 | Worker CPU on Free | NOT_EXECUTED; Owner-approved 2026-12-11; script ready (`test_worker/deploy_qa_worker.sh`), Owner runs it in WSL | — | Covers `/healthz`, registration, unauthenticated `/mcp`; authenticated tool calls need a QA OAuth client |
| V-16 | PWA interface (OD-044) | NOT_EXECUTED (planned): install on phone and desktop, UI-013…UI-015 criteria, contrast check, no gesture records a decision, no financial data on the device after sign-out; clickable prototype for the Owner first | — | FD rev 0.4 FU-11 |
| V-16b | PWA additions (OD-047) | Widened in rev 0.5: classical dark theme contrast, company logo scoping and switching (UI-016) | — | FD rev 0.5 FU-11 |
| V-17 | Dynamic AI instruction file (OD-045) | NOT_EXECUTED (planned; widened in rev 0.5 for OD-048: AI-made edits, scoped retrieval incl. pinned versions, document-induced edit refused, both hosts): served at next session start on Claude and ChatGPT (instructions, resource, tool), version pinned per task, forbidden-action entry has no effect, invalid file rejected, release disposition list | — | FD rev 0.4 FU-12; needs the QA Worker |
| V-18 | On-demand intake wake-up (OD-046) | NOT_EXECUTED (planned): signed wake-up POST from the QA Worker to the Apps Script web app, one-off trigger delay, 20-trigger limit, simultaneous executions, no run without a request when scanning is OFF, fallback menu, forged wake-up causes only an empty run | — | FD rev 0.5 FU-2, AD-19; needs the QA Worker and the Owner's Apps Script deployment |
| V-19 | Backup roles, single Neon set rotation, restore identity (CX-05, CX-06, OD-055) | **PASS (builder, run 7)**; runs 1–6 FAIL, kept | `db_probe/backup_probe_v4.py`, `results/V-19_backup_v4_run1.json` … `run7.json` | Local PostgreSQL 17, synthetic R0 fixture (13 companies). Login role 0/104 tables, 0/351 app functions; 9 refusals (isolation, company-only agent, fence, busy, open set, unreleased set, wrong Drive report, revoked agent); snapshot consistency under 118 concurrent writes; 3 rotations with interrupted upload, lost completion notice, at most one staged set, staging 1,466,368 → 16,384 bytes after release; restore 2,039 rows, 207 FKs, 39 connections revoked, 1 invitation expired, deploy epoch 2, credential tables empty, tampered part / extra file / second restore refused. Failed runs found two design facts: CONNECT is needed for `pg_database_size()` (run 2) and the `pg_read_all_data` grant needs WITH INHERIT TRUE (runs 3–4). Not covered: Neon execution, real K4/Drive, real-scale capacity |

**Revision of V-01…V-05 for OD-046 (on-demand intake).** V-01 (quotas, 20 MiB, hashing speed) and V-04 (receipts) stand unchanged: they do not depend on how a run starts. V-02 trigger persistence now matters for the daily backup trigger and the optional scan only; intake no longer depends on a recurring trigger. V-03 adds the tool catalogue of FU-1 rev 0.5 (`agent_run_requests`, `agent_parse_source`, `agent_instructions_import`, `agent_branding_import`). V-05 (interrupted runs) is re-run under on-demand starts: an interrupted run resumes on the next request or its own re-wake. V-18 covers the wake-up path.

**Evidence retention (OD-051, reviewer note in TFAI-RR-S3-REV-003 §4).** The outputs of the two failed v3 probe runs on 2026-12-11 were not kept; their causes are described in `TFAI_ReReview_S3_REV002_Response.md` §3. From now on every run output is kept, failed runs included, with its commit.

## 3. Open items needing the Owner

1. About 3 days from now, run `probeReport` once more in the Apps Script project (trigger persistence), then `probeCleanup`.
2. Decide whether a **test Worker** may be deployed to workers.dev under the Owner's Cloudflare account for V-11 and V-15 (synthetic only, free plan, no production change).
3. Keep or delete the Neon project `tfai-stage3-qa-synthetic` (recommended: keep until the independent drill has run; it is the proposed drill surface, OI-S3-05).
4. D-S3-01 decided by the Owner (OD-043, option A).
5. Test Worker (V-11, V-15): approved by the Owner 2026-12-11 22:03 UTC; the builder container cannot reach the Cloudflare API, so the Owner runs a builder-prepared script in WSL (decided 22:13 UTC).
6. R1 implementation authorization: by Owner rule, only after the functional design passes ChatGPT review. REV-002 returned CHANGES_REQUIRED on rev 0.3; REV-003 (final round) accepted rev 0.4 with Owner directives and required corrections, applied in rev 0.5.
7. OD-044 and OD-045 recorded (Owner, 23:10 UTC); a clickable PWA prototype will be shown to the Owner before the web app is built.
8. Stage 3 design review closed by the Owner's direction after TFAI-RR-S3-REV-003 (no REV-004); FD rev 0.5 applies OD-046…OD-051 and S3R3-01…04. Development waits: the Owner moves the repository from `walter-luo` to `TambitionGroup` first (2026-12-12 01:58 UTC), then decides the R1 coding authorization.

## 4. Findings so far

| ID | Finding | Effect |
|---|---|---|
| F3-01 | The R0 verifier produces a text layer with `pypdf`; Apps Script has no equivalent | Byte proof moves to K4 unchanged; text/figures come from AI-host extraction bound to the receipt (FU-3). Needs acceptance in the release design |
| F3-02 | Serializing a large table into one value fails on Neon 0.25 CU | Export by row batches (FU-7) |
| F3-03 | No `pg_dump` 17 available in the builder workspace | Restore schema must come from the release migrations; the drill must not depend on `pg_dump` |
| F3-04 | `pgp_key_id` reports the encryption **subkey** id | The registered fingerprint must store the subkey id used for encryption |
| F3-05 | Hashing in Apps Script is slow (about 1.9 s per MiB for SHA-256 + MD5); Drive itself returns `sha256Checksum`, which equalled the script's own SHA-256 for every file | Option for the release design: compute SHA-256 in the script only for the copy and accept Drive's `sha256Checksum` for the Inbox file, or drop MD5. Keeping full own hashing is feasible at the stated volume; a change to H-2 needs independent review |
| F3-06 | The AI host's Drive connector gives no MD5/revision but can download bytes | FU-3 binds an extraction when the SHA-256 of the bytes the host read equals the receipt; MD5/revision is the fallback where a connector exposes it |
| F3-07 | Drive's OCR conversion produced the PDF text exactly | Usable as an optional K4 aid for text PDFs; scanned-image quality not tested |
| F3-08 | `session_replication_role` cannot be set by any Neon role available to the project (S3R1-01) | Restore as the release table owner: NO FORCE RLS, DISABLE TRIGGER USER, drop and re-add FKs, all in one transaction (FD rev 0.3 FU-8); verified locally on the full schema and on Neon in a scratch schema |
| F3-09 | Under FORCE RLS the table owner sees no rows, so an emptiness check run by the owner before lifting FORCE always passes | The restore lifts FORCE (inside its transaction) before checking that the target is empty |
| F3-10 | `ALTER TABLE … FORCE ROW LEVEL SECURITY` fails while deferred constraint-trigger events are pending | `SET CONSTRAINTS ALL IMMEDIATE` before re-forcing RLS |
| F3-11 | The R0 Operator backup module (`operations/backup.py`, b19 helpers) already provides manifest, schema fingerprint, sequences, source inventory, backup fence and restore quarantine; rev 0.2 did not reuse it | FD rev 0.3 §0: reused; only the restore loading step changes |

## 5. Identifier exposure in history (S3R1-07)

Commit `de64c98` on the PR branch contains two Neon **project identifiers** (the QA project and the production project) in two result files. They were removed from the current tree in `28ff80b`. Classification: identifiers, not credentials. A search of that commit found no password, role secret, connection string with a password, API key or endpoint host. Neon access needs an authenticated Neon account or a role password, neither of which was committed. The repository is private. History was not rewritten (auto mode refused a force-push and the Owner has not authorized one); rewriting it stays the Owner's choice.

## 6. Free-tier facts used by the rev 0.6 design (CX-15)

| Fact | Value | Source, date |
|---|---|---|
| Neon Free storage | 1 GB per project (logical size); writes fail above it | Neon plans page (updated 2026-12-11), read 2026-12-12; branch logical size limit 1,073,741,824 bytes on every project of the account (metadata only, production not accessed) |
| Neon Free egress | 5 GB per project per month; compute suspended (HTTP 402) above it | Neon plans page |
| Neon Free compute | 100 CU-hours per project per month; autoscale to 2 CU; scale to zero after 5 min | Neon plans page |
| One set's size | ≈ heap size of the business tables (synthetic: 613,977 bytes ciphertext for 622,592 bytes heap) | V-19 run 7 |
| Materialize time | 0.08 s for 2,011 rows locally; 4.3 s for 300,000 rows in 5,000-row batches on Neon 0.25 CU | V-19, V-14 |
| Intake throughput | about 1.9 s per MiB per byte stream; about 1 GB of verified files per day within 90 min of trigger time | V-01 |

Real-installation storage, egress and timing are measured in WP-09a and WP-10 (NOT_EXECUTED).
