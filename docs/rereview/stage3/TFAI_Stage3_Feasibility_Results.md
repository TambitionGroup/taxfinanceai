# TaxFinanceAI — Stage 3 Feasibility Results (builder evidence)

| Field | Value |
|---|---|
| Document ID | TFAI-S3-RES-001 |
| Revision | 0.2 (2026-12-11): Google-side probe results added (Owner ran the probe 21:32–21:38 UTC); trigger persistence still running |
| Prepared by | Claude (builder) |
| Status | **Builder evidence only.** Not independent verification. Synthetic data only. No production access, deployment or cost |
| Plan | Architecture rev 0.2 §9.1 (V-01…V-15) |

## 1. Environment

| Item | Value |
|---|---|
| Local database | PostgreSQL 17.12 from npm `@embedded-postgres/linux-x64@17.12.0-beta.19` (tarball SHA-256 `f9d4f8a4…7269ec9`, same as the R0 evidence), disposable cluster on 127.0.0.1:55432 |
| R0 code | Tag `v0.1.0-phase1` (`554159c`) and tested commit `61697a8`, Python 3.12, locked dependencies |
| Neon | New project `tfai-stage3-qa-synthetic`, 0.25 CU, PostgreSQL 17.12; the production project was not touched |
| Google | Owner-run Apps Script probe `stage3/apps_script_probe/` in the Owner's consumer Google account, V8 runtime; results read through the Google Drive connector, identifiers redacted in `results/V-01_02_04_05_apps_script_probe_results.json` |

**Baseline:** the full R0 suite on this cluster at the tag: 755 passed, 5 skipped (Docker unavailable), 4 failed. The 4 failures are repository review-chain checks (documentation committed to the tag after the last review). Those two test files at the tested commit `61697a8`: 28 passed. So the cluster reproduces R0 behaviour. Evidence: `results/R0_baseline.txt`.

## 2. Results

| # | Item | Result | Evidence | Note |
|---|---|---|---|---|
| V-01 | Apps Script quotas, 20 MiB, SHA-256 speed | **PASS with a limit** | `results/V-01_02_04_05_apps_script_probe_results.json` | 20 MiB file: byte read 8.1 s, SHA-256 + MD5 in script 38.0 s, whole observation 48 s; Inbox + copy of all six files 191 s in one run (limit 6 min). At this speed one run handles about 2 × 20 MiB, and 90 min/day trigger time allows roughly 1 GB/day of verification. Enough for one operator; see F3-05 |
| V-02 | Trigger persistence; restricted scope in a personal script | Consent: **PASS** (Owner passed the "unverified app" screen; `gmail.readonly` call succeeded). Persistence: RUNNING (hourly heartbeat started 21:38 UTC; read again after about 3 days) | as V-01 | |
| V-03 | Agent binding, stale root, revocation, replay, overlap | **PASS** (database side, 7 tests). Apps Script overlap: **INCONCLUSIVE**, two one-off triggers were created but only one execution was recorded (it held the lock) | `results/V-03_07_08_09_db_probe_pytest.txt`, V-01 file | The database unique key alone guarantees one receipt (8 concurrent registrations → 1 receipt), so overlap safety does not depend on the script lock |
| V-04 | H-2-equivalent receipts | **PASS** for byte proof: all 6 files, Inbox and copy SHA-256 equal; own MD5 = Drive `md5Checksum`; own SHA-256 = Drive `sha256Checksum`; SHA-256 and MD5 equal the builder's independently computed values for the 4 generated files and the PDF; M1 = M2; parent chain reaches My Drive | as V-01 | Text layer: see F3-01. Drive OCR of the PDF returned the full text (both amounts found) |
| V-05 | Interrupted-run recovery | PARTIAL: idempotent registration PASS (database); restartable copy implemented in the probe but not exercised (only one intake run) | as V-03 | Exercise in implementation tests |
| V-06 | AI-host reading and binding to the receipt | **PASS (Claude host)**: the Drive connector read the Processed PDF text correctly and downloaded its bytes; SHA-256 of the downloaded bytes = receipt SHA-256 (`fff78f24…59e6`). The connector's metadata exposes no MD5 or revision (only etag, size, modified time). ChatGPT host: not tested by the builder | Drive connector calls, 2026-12-11 | Binding by **content hash of downloaded bytes** works and is stronger than MD5/revision (F3-06) |
| V-07 | AI handoff and stale write | **PASS** (2 tests) | as V-03 | |
| V-08 | Settings authority | **PASS** (1 test, 7 assertions) | as V-03 | |
| V-09 | Fiscal periods and historical window | **PASS** (1 test) | as V-03 | Short first period, two year-ends, window before the year, duplicate re-run, cross-period refusal |
| V-10 | Full backup and restore | **Builder PASS (data level)**; OPS-003 business checks specified, not automated; **independent execution by ChatGPT NOT_EXECUTED** | `results/V-10_backup_restore_builder.json` | 99 tables, 28,241 rows, 123 chunks; set unchanged under 10,686 concurrent writes; all chunks on the expected key; restore 0 mismatches; 61 forced-RLS tables kept. Schema made by template copy (no PG17 `pg_dump` here) |
| V-11 | QA isolation | PARTIAL: separate Neon project created, no production credential used | `results/V-14_neon_free_tier.md` | Second Worker not deployed (see §3) |
| V-12 | Ordinary web authorization | Covered by R0 suite (W-05 recheck tests in the 755 passed); no new web action yet | `results/R0_baseline.txt` | Re-test when R1 web actions exist |
| V-13 | Mail (R2) | NOT_EXECUTED | — | R2 not authorized |
| V-14 | Neon Free: pgcrypto, export time | **PASS with design change** | `results/V-14_neon_free_tier.md` | Whole-table serialization out of memory at 300,000 rows; batched export 4.3 s, 18 MB ciphertext |
| V-15 | Worker CPU on Free | NOT_EXECUTED | — | Needs a second Worker on workers.dev (a deployment; not done without the Owner's word) |

## 3. Open items needing the Owner

1. About 3 days from now, run `probeReport` once more in the Apps Script project (trigger persistence), then `probeCleanup`.
2. Decide whether a **test Worker** may be deployed to workers.dev under the Owner's Cloudflare account for V-11 and V-15 (synthetic only, free plan, no production change).
3. Keep or delete the Neon project `tfai-stage3-qa-synthetic`.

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
