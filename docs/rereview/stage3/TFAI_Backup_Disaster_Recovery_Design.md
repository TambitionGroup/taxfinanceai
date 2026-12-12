# TaxFinanceAI — Backup and Disaster Recovery Design (R1, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-BDR-S3-001 |
| Revision | 0.1 (2026-12-12) |
| Prepared by | Claude (builder) |
| Status | PROPOSED design. Builder evidence only (V-19). Not independently verified. No production access, no deployment, no cost |
| Owner directives | OD-030 (backup files in Drive), OD-040 (independent drill), OD-042 (native controls, zero cost), OD-054 (last four digits; statements stay in Drive), OD-055 (at most one set in Neon; Drive retention 14/8/12/7), OD-056 (full recovery from Drive to a fresh Neon database) |
| Findings answered | TFAI-RR-S3-CODEX-001 CX-05, CX-06, CX-14, CX-15 (backup and recovery parts); TFAI-RR-S2-REV-001 S2R1-03 and TFAI-RR-S3-REV-001 S3R1-01 stay OPEN until the independent drill |
| Replaces | FD-S3-001 rev 0.5 §8 (FU-7) and the restore inputs of §9 (FU-8). FD rev 0.6 §8 and §9 point here |
| Evidence | `db_probe/backup_probe_v4.py`, `results/V-19_backup_v4_run1.json` … `run7.json` (runs 1–6 FAIL, kept; run 7 PASS); earlier `restore_probe_v3.py` (V-10 v3) |

## 1. Scope and principles

1. The Owner's Google Drive is the history of recovery points. Neon holds at most **one** backup set at any time (OD-055), including a set that is being materialized, and otherwise only lightweight metadata (set ids, states, times, sizes, manifest digests).
2. A recovery must succeed when the original Neon database and every row of its backup metadata are lost (OD-056). The inputs are the Drive set folder, the matching release package and migrations, and the offline private key. Nothing is read from the lost database.
3. Statements and other originals are not in the backup. They stay in Drive (Inbox originals and Processed copies, OD-054). The backup holds the structured data that refers to them (file id, revision, SHA-256, locator).
4. No full bank or card account number is stored anywhere in Neon, in a backup, a log, an exception or an audit record (OD-054); the backup inherits that by construction (§9).
5. No paid service, no new infrastructure, no automatic upgrade. When a set does not fit, the operator gets a clear message and a zero-cost fallback (§7).

## 2. Components and roles

| Component | Part played |
|---|---|
| K3 (Neon PostgreSQL) | Materializes one encrypted set under a consistent snapshot; serves its parts; records set states; releases staging storage |
| K4 (Apps Script agent in the Owner's Google account) | Nightly trigger: calls the backup tools, writes the files to Drive, re-reads and verifies them, writes the manifest and the completion marker, applies Drive retention |
| K2 (Worker) | Serves the five backup tools to an agent with backup authority, through a separate database login used by that module only |
| Recovery workstation (operator's WSL or a disposable Linux container) | Downloads a set, verifies it, decrypts offline with the private key, loads a fresh Neon database. The AI runbook (§11) drives it |

**Database roles (CX-05, verified by V-19 run 7).**

| Role | Attributes | Privileges |
|---|---|---|
| `tfai_bk_owner` | NOLOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, **BYPASSRLS, INHERIT** | Member of `pg_read_all_data` **granted WITH INHERIT TRUE** (on PostgreSQL 16+ the membership carries its own inherit option; a NOINHERIT role or grant cannot read: V-19 runs 3 and 4); CONNECT on the database (`pg_database_size()` needs it: run 2); EXECUTE on `public.tfai_backup_lock_key()` (R0 granted it only to `tfai_app` and `tfai_migrator`, `api/sql/b11a_maintenance.sql:32-39`); SELECT on the `tfai_bk` control tables; SELECT, INSERT, UPDATE on `tfai_bk.backup_set`; SELECT, INSERT, DELETE, TRUNCATE on `tfai_bk.backup_part`. Owns the `tfai_bk` SECURITY DEFINER functions, each with `search_path = pg_catalog, pg_temp`. No privilege on any application table beyond read; no EXECUTE on any application function except the fence key |
| `tfai_backup` (login used by K2's backup module) | LOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, **NOBYPASSRLS** | USAGE on schema `tfai_bk`; EXECUTE on exactly five functions: `begin`, `part`, `manifest`, `complete`, `release`. No table privilege of any kind; measured: 0 of 104 tables, 0 of 351 application functions (run 7 `boundary`) |
| `tfai_migrator` | Release table owner | Owns the `tfai_bk` tables; owns `agent_revoke`; used for restore (§10) |

The schema `tfai_bk` and its tables are owned by `tfai_migrator`. `tfai_bk_owner` receives CREATE on the schema only while the release migration creates the functions, then loses it.

**Agent authority without UPDATE privilege (CX-05).** Rev 0.5 locked the agent row `FOR SHARE`, which needs UPDATE privilege on the row. Rev 0.6 uses a transaction-scoped advisory lock instead: every backup function first calls `agent_ok(agent)`, which takes `pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:'||agent, 0))` and then checks that the agent is ACTIVE with `backup_authority`. `agent_revoke` (owner `tfai_migrator`, called from the operator's web session) takes the same key **exclusively**, marks the agent REVOKED and marks every MATERIALIZED or UPLOADING set of that agent ABANDONED. A revocation therefore waits for a running backup call and every later call is refused (run 7: part request after revoke → `E-AGENT-NO-BACKUP-AUTHORITY`, set ABANDONED).

**Secrets.** The `tfai_backup` connection string is a separate Worker secret, bound only to the backup module (implementation test: no other handler can read it). The agent HMAC key lives in a separate table `tfai_agent_secret` (CREDENTIAL class, §9), not in `tfai_agent`.

## 3. Set states

```
          begin                upload verified               Drive re-verified
(none) ─────────► MATERIALIZED ───────► UPLOADING ─► COMPLETE ─────────────────► RELEASED
                    │    │                 │                                         │
                    │    └── revoke ───────┴──► ABANDONED                            │ drill restore of this set passes
                    └── error in begin: transaction rolls back, no row                ▼
                                                                              RESTORE_VERIFIED (metadata flag on the set history)
```

| State | Meaning | Neon staging |
|---|---|---|
| MATERIALIZED | Parts written in Neon under one snapshot | Holds the set |
| UPLOADING | K4 reported the first verified file | Holds the set |
| COMPLETE | Every part, the manifest and the marker are in Drive and were re-read; K3 compared the reported hashes with its own | Holds the set until the next rotation |
| RELEASED | Before the next set, K4 re-verified this set in Drive and K3 truncated the staging table | Empty |
| ABANDONED | Agent revoked, or the operator abandoned it | Truncated at the next begin |
| RESTORE_VERIFIED | A drill restored this set and every check passed (§12). Kept as a flag in metadata and in Drive (`<set_id>.RESTORE_VERIFIED.json`) | — |

A unique partial index (`backup_set_one_staged`, on `state IN ('MATERIALIZED','UPLOADING','COMPLETE')`) makes a second staged set impossible at the database level.

## 4. Nightly cycle and safe replacement order (OD-055)

One run per night (K4 time trigger). The run skips itself when no business write has happened since the newest COMPLETE set (K3 reports the newest audit event id; equal → `SKIPPED_UNCHANGED`, recorded), which saves storage, compute and egress.

| Step | Who | Action | Failure |
|---|---|---|---|
| 1 | K4 → K3 `manifest` / state query | Find the staged set, if any | — |
| 2 | K4 | If a set is MATERIALIZED or UPLOADING: **resume** it (list the Drive folder, re-check existing files, upload only missing ones), then go to 5. Never begin a new set over an open one (`E-BK-OPEN-SET`) | Resume fails → alert, stop; nothing deleted |
| 3 | K4 | If the staged set is COMPLETE: **re-verify it in Drive**: folder readable, marker present, manifest SHA-256 equals the marker, strict file list, every file's SHA-256 (Drive `sha256Checksum`) equals the manifest | Any mismatch → keep the Neon copy, alert, stop rotation (the Neon copy is then the only good copy of the newest point) |
| 4 | K3 `release(set, drive_report)` | Compare the Drive report with the staged part hashes; `TRUNCATE tfai_bk.backup_part`; state RELEASED. TRUNCATE returns the storage at once (run 7: staging table 1,466,368 → 16,384 bytes; database 18,806,451 → 17,356,467 bytes) | Report mismatch → `E-BK-DRIVE-NOT-VERIFIED`, nothing released |
| 5 | K3 `begin(agent, batch)` | Under REPEATABLE READ: try-lock `tfai-bk-run` (`E-BK-BUSY`); refuse if any staged set (`E-BK-OPEN-SET`, `E-BK-RELEASE-FIRST`) or leftover staging rows (`E-BK-STAGING-NOT-EMPTY`); capacity pre-check (§6, `E-BK-CAPACITY`); take the R0 fence `tfai_backup_lock_key()` in **shared** mode (waits for maintenance or restore, never blocks business writers); keyset batches per table, `to_jsonb` per row, `pgp_pub_encrypt_bytea` under the registered key; sequences read after the tables (high-water marks); set row inserted first, manifest written last; state MATERIALIZED | Error → whole transaction rolls back; no set row, no parts |
| 6 | K4 ← K3 `part` | Fetch each part; write `TFAI-Backups/<set_id>/<set_id>.<table>.<nnnnn>.pgp`; re-read; check ciphertext SHA-256 | Interrupted → next run resumes at step 2 |
| 7 | K4 | Write `<set_id>.manifest.json`, then `<set_id>.COMPLETE` (holds the manifest SHA-256). The marker is written last | — |
| 8 | K3 `complete(set, report)` | Compare the report with the staged hashes; state COMPLETE; repeat call → `ALREADY_COMPLETE` | Notice lost → next run finds the marker in Drive and calls `complete` again (run 7: reconciled to COMPLETE) |
| 9 | K4 | Drive retention (§5) | Prune failure → retry next night; never deletes a protected set |

**Invariants.** (a) Drive always holds the previous complete set while a new one is made; a failed new set never removes it. (b) Neon never holds two sets. (c) Between steps 4 and 8 Neon holds no complete set; this is accepted by OD-055, because Drive is the history and the previous set was just re-verified there. (d) Sets never overlap: begin is refused while any set is staged.

Run 7 evidence: three rotations with an interrupted and resumed upload, a lost completion notice, a refused release and a correct release; at most one staged set at every step; Drive kept all three sets.

## 5. Drive retention (OD-055)

Classes: 14 daily, 8 weekly (the newest set of each ISO week), 12 monthly (the newest set of each month), 7 yearly (the newest set of each fiscal year end of the installation, or calendar year if mixed). One set may count for several classes and is stored once. A set is deleted only when it belongs to no class. Always protected: the newest COMPLETE set and the newest RESTORE_VERIFIED set. Statements and originals are never touched by retention. Deletion moves the set folder to the Drive trash (recoverable for 30 days), never deletes forever. Maximum sets kept: 14 + 8 + 12 + 7 = 41 when no set doubles up; in practice fewer.

## 6. Capacity, egress and free-tier facts (CX-15)

| Fact | Value | Source |
|---|---|---|
| Neon Free storage | 1 GB of logical data size per project (branch logical size limit 1,073,741,824 bytes on every project of the account, read from project metadata on 2026-12-12); when exceeded, inserts, updates and deletes fail | Neon plans page (updated 2026-12-11); project listing (metadata only) |
| Neon Free egress | 5 GB public network transfer per project per month; above it the compute is suspended (HTTP 402) | Neon plans page |
| Neon Free compute | 100 CU-hours per project per month; autoscale to 2 CU; scale to zero after 5 minutes | Neon plans page |
| Neon history window | 6 hours or 1 GB | Neon plans page |
| Apps Script (consumer) | 6 min per execution; 90 min per day trigger runtime; 20 triggers per script | Google quotas, V-01/V-02 |
| Workers Free | 10 ms CPU per request | Cloudflare docs (Stage 2) |

These values are re-read from the vendor pages before deployment; the 1 GiB figure is a planning value (OD-055), not a promise.

**Measured on synthetic data (V-19 run 7).** Business tables 4,235,264 bytes total, of which heap 622,592; one set's ciphertext 613,977 bytes (≈ heap size; JSON text compresses before encryption). Staging after release 16,384 bytes.

**Peak budget.** peak = business data and indexes + one set's ciphertext (≈ heap) + its index + database overhead + growth margin. `begin` refuses (`E-BK-CAPACITY`) when database size + heap estimate > `headroom_pct` (default 85 %) of `storage_limit_bytes` (configured from the measured limit). The operator sees the message, the size figures and the time of the newest COMPLETE set. Nothing is bought.

**Egress.** Each night's parts leave Neon once (K4 download). Monthly egress ≈ set size × nights with changes + web and AI traffic. With the skip rule, a 100 MB set allows about 30 nights within 3 GB, leaving headroom under 5 GB. Above about 120 MB per set the installation guide recommends the weekly schedule or the fallback (§7). The operator's status view shows the month's backup egress estimate.

**Compute.** Materialize ran 0.08 s locally for 2,011 rows; Neon 0.25 CU measured 4.3 s for 300,000 rows in 5,000-row batches (V-14). Nightly backup is a small share of 100 CU-hours.

## 7. Fallback when one set cannot fit (OD-055)

When `E-BK-CAPACITY` is raised, or egress would exceed the month's budget, the operator uses the R0 Operator CLI backup (`operations/backup.py`, format TFAI-BACKUP-2, age-encrypted) from the recovery workstation: one consistent read session, files written straight into a Drive-synced folder (Google Drive for desktop) or uploaded by the operator; no Neon staging, so it needs no free storage in Neon. Zero cost. It is attended (the operator runs it), uses an age key instead of the OpenPGP key, and its restore follows the same §10 procedure with the TFAI-BACKUP-2 reader. OPS-009 is amended to name this fallback. Not unattended: the status view shows the newest successful set and its age so the operator knows when to run it.

## 8. Key custody and integrity

- One OpenPGP key pair per installation, generated offline by the operator. The public key is registered once in K3 (`tfai_bk.backup_key`, fingerprint shown); the agent cannot choose a key. The private key never goes to Neon, Drive, the Worker or the AI host. The operator keeps two offline copies (for example a password manager export and a printed or USB copy in a different place).
- A key rotation registers a new public key; older sets stay readable only with the old private key, which is kept until every set encrypted to it has left retention.
- Integrity: each part has plaintext and ciphertext SHA-256 in the manifest; the marker holds the manifest SHA-256; restore refuses on any mismatch, a missing or extra file, gaps or duplicates in part numbers (run 7: tampered part and extra file refused).
- Residual risk (unchanged from rev 0.5): hashes detect damage and partial replacement, not a consistent forgery by someone with write access to the Drive and the public key. Accepted under OD-042. Optional offline copy: the operator may copy a monthly set folder to an offline disk.

## 9. Table classes (CX-06)

Every release table has one class in `tfai_bk.table_class` (default BUSINESS_HISTORY). An install check fails when a release table has no class decision recorded in the release's class list.

| Class | Tables (R0 names; R1 adds) | Backup | After restore |
|---|---|---|---|
| BUSINESS_HISTORY | All financial, evidence, decision, audit, CPA-document-record, settings-version and instruction-version tables | Exported | Restored as is; verified by hash |
| REINIT | `tfai_connection`, `tfai_invitation`, `tfai_instance` | Exported (history) | `tfai_connection.revoked_at` set where NULL (every AI host and web connection signs in again); unconsumed invitations expired; instance `RESTORED_QUARANTINE`, new `instance_epoch`, `deploy_epoch + 1` (R0 `tfai_web_session_verify` checks `deploy_epoch`, `h2_r22_corrections.sql:206-217`) |
| EPHEMERAL_SESSION / LIVE_SESSION | `django_session`, `tfai_web_login`, `tfai_web_session` | Not exported | Empty |
| EPHEMERAL_NONCE / EPHEMERAL_CALL | `tfai_channel_nonce`, `tfai_call_entry` | Not exported | Empty |
| CREDENTIAL | `tfai_channel_key` (R0, `key bytea NOT NULL`, length 32, `h2_r24_corrections.sql`); R1 `tfai_agent_secret` | Not exported | Empty; the operator registers a new channel key (a new 32-byte row satisfies the NOT NULL rule) and registers the agent again; every agent row stays REVOKED until then |
| STAGING | `tfai_bk.backup_part`, `tfai_bk.backup_set` | Not exported (a set never contains earlier ciphertext) | Empty; the new installation starts its own history |

Business keys that are not credentials (web users' password hashes) stay BUSINESS_HISTORY, as in rev 0.5.

## 10. Restore procedure (FU-8, unchanged in method)

The restore method of FD rev 0.5 §9 stays: release table owner `tfai_migrator`, one transaction, `NO FORCE ROW LEVEL SECURITY` then emptiness check, `DISABLE TRIGGER USER`, drop and re-add foreign keys, `TRUNCATE`, `ALTER SEQUENCE … RESTART` before any row load, `jsonb_populate_recordset` per part, re-add foreign keys (validated), re-enable triggers, R0 quarantine steps, **then the §9 reinitialization**, `FORCE ROW LEVEL SECURITY`, commit. A failed target is dropped and recreated, never reused.

Run 7: 2,039 rows loaded, 207 foreign keys re-validated, 97 triggers, 61 forced-RLS tables, 13 companies quarantined, 15 restore obligations, 39 connections revoked, 1 invitation expired, 0.38 s. Verification: excluded tables 0 rows; 0 open connections; 0 pending invitations; instance RESTORED_QUARANTINE with deploy epoch 2; policies, RLS flags, triggers and constraints equal to the source; 207/207 foreign keys validated; 0 disabled user triggers; no source web token verifies; the owner sees 0 companies under forced RLS; a new channel key insert works. Refused: tampered part, extra file, second restore.

## 11. Disaster recovery runbook (OD-056, 18 steps)

Preconditions: the original database and its metadata may be gone. Inputs: the Drive `TFAI-Backups/` folder, the release package (Git tag named in the manifest) with its migrations, and the offline private key. The AI host (Claude Code or ChatGPT with a shell) runs the steps on the recovery workstation; the operator supplies the key file path and the Neon credentials locally; the AI never asks for the key's passphrase in chat. A production recovery needs a separate Owner authorization (step 18); a drill uses synthetic data and a test key.

| # | Step | Command or check (R1 tool `tfai-recover`, a thin wrapper over the R0 and probe code) | Stop condition |
|---|---|---|---|
| 1 | Locate sets | `tfai-recover list --drive-folder <local sync path or download dir>`: every set folder with a `COMPLETE` marker, its snapshot time, release tag, RESTORE_VERIFIED flag | No complete set → stop, report |
| 2 | Select the date | Operator names the recovery point; prefer the newest RESTORE_VERIFIED set at or before it, else the newest COMPLETE | — |
| 3 | Verify COMPLETE and manifest | Exactly one marker; manifest SHA-256 equals the marker; manifest passes the strict schema `TFAI-BACKUP-3` | Fail → next older set, report |
| 4 | Verify files and checksums | Strict file list (no missing, no extra), part numbering, ciphertext SHA-256 | as 3 |
| 5 | Decrypt offline | `gpg --decrypt` each part with the offline key, into a temporary directory on the workstation only | Decrypt failure → stop |
| 6 | Verify plaintext | Plaintext SHA-256 and row count per part equal the manifest; dependency order (foreign-key graph) computable; manifest release tag known | as 3 |
| 7 | Create a fresh isolated Neon database | New database in a separate Neon project (or new database with no outbound credentials); check free storage ≥ 2 × set heap estimate; never a production branch; never overwrite the database in use | Insufficient space → stop, report figures |
| 8 | Install the matching schema | Check out the release tag; run the release migrations (`install_local.sh` profile or `manage.py migrate --database operator`); compare `schema_sha256` and catalog fingerprints with the manifest | Mismatch → stop |
| 9 | Restore in controlled batches | §10 transaction as `tfai_migrator`, parts loaded over TLS in manifest order; the archive files are not copied into the database | Any error → transaction rolls back; drop the target, recreate from step 7 |
| 10 | Restore and verify sequences, constraints, triggers, forced RLS | Next values equal the manifest (except tables written by the restore); all foreign keys validated; no user trigger disabled; RLS forced on the recorded tables | as 9 |
| 11 | Reset sessions, credentials, connections | §9 classes: excluded tables empty; connections revoked; invitations expired; `deploy_epoch + 1`; operator registers a new channel key and agent secret | — |
| 12 | Re-establish deployment configuration | New Worker secrets (database URLs for `tfai_app` and `tfai_backup`), OAuth client redirect, K4 agent registration and company bindings; for a drill, a QA Worker only | — |
| 13 | Verify statement references in Drive | For every source receipt: Drive file id, revision and SHA-256 still match (K4 or the Drive connector); missing or changed originals listed, the affected facts marked BLOCKED (FU-15) | Report; continue |
| 14 | Verify balances, lineage, decisions, reconciliations | Recompute statement balance continuity, reconciliation results and report inputs from restored data; compare with the restored results; check approvals are bound to the restored object versions and hashes | Differences → exceptions per company |
| 15 | Identify unresolved external operations | List R0 restore obligations (POSTING_SEARCH, READBACK) and AI-031 ambiguous outcomes; each stays an exception until the operator checks it in the external ledger or bank | — |
| 16 | Confirm intake replay creates no duplicates | Re-run intake on each Inbox root in dry-run mode: every file must answer ALREADY_REGISTERED or be new since the snapshot | Duplicate → stop release of that company |
| 17 | Company quarantine and release | R0 release sweep per company after steps 13–16 pass for it; companies with open problems stay frozen | — |
| 18 | Return to service | Only after validation and a production authorization by the Owner: freeze writes on the old database if it still exists, compare post-snapshot activity, switch connection strings, verify, keep the old database untouched until the replacement is verified | No authorization → stays a verified standby |

**Old database.** Never dropped or overwritten during recovery; it is kept until the Owner confirms the replacement.

## 12. Drill, RPO and RTO measurement

- Drill input: a synthetic installation (R0 fixture loader or the Ontario cross-year fixture of WP-10), a per-run test key, the QA Neon project. Never production data, never the production key.
- Measured per drill: set size, staging peak, nightly time, egress, restore time per step, total time to step 17 (RTO), age of the restored point (RPO). Targets (OPS-003): RPO ≤ 24 h, RTO ≤ 2 working days.
- Pass: all 18 steps except 18 complete with every check passing; result recorded as `<set_id>.RESTORE_VERIFIED.json` in Drive and as RESTORE_VERIFIED in metadata. Failed drills are kept with their output.
- WP-09a (early) proves steps 1–11 and 17 on the first R1 schema; WP-09b (final) runs all of 1–17 on the R1 release with the full fixture, executed independently by ChatGPT (OD-040).

## 13. Evidence and limits

| Item | Status |
|---|---|
| CX-05 role boundary, definer functions, advisory-lock authority, fence, single-set rule, capacity refusal, rotation with interrupt/resume/lost notice | Builder PASS, V-19 run 7 (local PostgreSQL 17, synthetic) |
| CX-06 table classes and reinitialization | Builder PASS, V-19 run 7 |
| Real Drive API (K4), real Neon execution of v4, capacity at real scale, egress figures, RPO/RTO | NOT_EXECUTED: WP-09a/WP-09b |
| Independent drill (OD-040) | NOT_EXECUTED; S2R1-03 and S3R1-01 stay OPEN |

Failed runs kept: run 1 (NOT NULL column in the seed), run 2 (CONNECT needed by `pg_database_size`), runs 3–4 (inherit option of the `pg_read_all_data` grant), run 5 (set row inserted after its parts), run 6 (`gen_random_bytes` absent in the fresh target; fixed in the probe's verify step).
