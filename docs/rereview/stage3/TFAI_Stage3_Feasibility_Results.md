# TaxFinanceAI — Stage 3 Feasibility Results (builder evidence)

| Field | Value |
|---|---|
| Document ID | TFAI-S3-RES-001 |
| Revision | 0.1 (2026-12-11), interim: Google-side probe pending |
| Prepared by | Claude (builder) |
| Status | **Builder evidence only.** Not independent verification. Synthetic data only. No production access, deployment or cost |
| Plan | Architecture rev 0.2 §9.1 (V-01…V-15) |

## 1. Environment

| Item | Value |
|---|---|
| Local database | PostgreSQL 17.12 from npm `@embedded-postgres/linux-x64@17.12.0-beta.19` (tarball SHA-256 `f9d4f8a4…7269ec9`, same as the R0 evidence), disposable cluster on 127.0.0.1:55432 |
| R0 code | Tag `v0.1.0-phase1` (`554159c`) and tested commit `61697a8`, Python 3.12, locked dependencies |
| Neon | New project `tfai-stage3-qa-synthetic` (`nameless-surf-00931640`), 0.25 CU, PostgreSQL 17.12; the production project was not touched |
| Google | Owner-run Apps Script probe `stage3/apps_script_probe/` (pending) |

**Baseline:** the full R0 suite on this cluster at the tag: 755 passed, 5 skipped (Docker unavailable), 4 failed. The 4 failures are repository review-chain checks (documentation committed to the tag after the last review). Those two test files at the tested commit `61697a8`: 28 passed. So the cluster reproduces R0 behaviour. Evidence: `results/R0_baseline.txt`.

## 2. Results

| # | Item | Result | Evidence | Note |
|---|---|---|---|---|
| V-01 | Apps Script quotas, 20 MiB, SHA-256 speed | PENDING (Owner probe) | `apps_script_probe/` | Generator and expected hashes verified locally in Node.js |
| V-02 | Trigger persistence; restricted scope in a personal script | PENDING (Owner probe; heartbeat for about 3 days) | — | |
| V-03 | Agent binding, stale root, revocation, replay, overlap | **PASS** (database side, 7 tests); Apps Script lock part PENDING | `results/V-03_07_08_09_db_probe_pytest.txt` | 8 concurrent registrations of one file → exactly 1 receipt |
| V-04 | H-2-equivalent receipts | PENDING (Owner probe) | — | Finding: R0 verifier also extracts text (pypdf); Apps Script cannot. Functional Design §3 moves text to FU-3 |
| V-05 | Interrupted-run recovery | PARTIAL: idempotent registration PASS (database); restartable copy PENDING (probe) | as V-03 | |
| V-06 | AI-host reading and MD5/revision exposure | PENDING (needs the probe's synthetic files in Drive) | — | |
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

1. Run the Apps Script probe (README in `apps_script_probe/`), then about 3 days later run `probeReport` once more.
2. Decide whether a **test Worker** may be deployed to workers.dev under the Owner's Cloudflare account for V-11 and V-15 (synthetic only, free plan, no production change).
3. Keep or delete the Neon project `tfai-stage3-qa-synthetic`.

## 4. Findings so far

| ID | Finding | Effect |
|---|---|---|
| F3-01 | The R0 verifier produces a text layer with `pypdf`; Apps Script has no equivalent | Byte proof moves to K4 unchanged; text/figures come from AI-host extraction bound to the receipt (FU-3). Needs acceptance in the release design |
| F3-02 | Serializing a large table into one value fails on Neon 0.25 CU | Export by row batches (FU-7) |
| F3-03 | No `pg_dump` 17 available in the builder workspace | Restore schema must come from the release migrations; the drill must not depend on `pg_dump` |
| F3-04 | `pgp_key_id` reports the encryption **subkey** id | The registered fingerprint must store the subkey id used for encryption |
