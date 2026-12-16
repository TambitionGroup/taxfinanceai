# WP-09a build note: backup and recovery early, then Owner reset, archive and delete

| Field | Value |
|---|---|
| Packet | WP-09a (release R1a): OPS-009, OPS-015, OPS-016; NFR-013 (3) carried from WP-01; the mechanism of OPS-003 and NFR-006 (final drill WP-09b). FSD 1.0 FU-7, FU-8, FU-33; TFAI-BDR-S3-001 §§2 to 11 |
| Authority | D-13 (TFAI-DEC-REBASELINE-001). Owner instructions 2026-12-16 15:40 UTC (build and test locally) and 15:41 UTC (QA Neon project and QA Worker only). Plan approved by the Owner 2026-12-16 20:54 UTC (decision card: go; K4 on real Drive at the end of increment C) |
| Plan | `/mnt/project-files/r1a/WP-09a_Plan.md` (project files): increments A (database layer), B (recovery tool), gate G, C (agent channel and K4), D (reset, archive, delete), E (QA phases) |
| Branch | `r1a/wp-09a-backup` from the WP-01 head `58994c7`, stacked on PR #48. Part 1 (A to C, no clearing code) and part 2 (D) are separate draft PRs |
| Status | Increment A IMPLEMENTED and builder-TESTED on the local PostgreSQL 17 cluster at `97b2af9` (§6). B to E not built (B in progress). No clearing code exists. Not independently reviewed; not accepted. Production untouched |

## 1. Increment A: what was built

| # | Item | Built | Main files |
|---|---|---|---|
| A1 | Backup roles | Run by the installer (cluster superuser, or the Neon project owner), cluster-wide, in one transaction: `tfai_bk_owner` (NOLOGIN, BYPASSRLS, `pg_read_all_data` inherited and never SET; held by `tfai_migrator` WITH INHERIT FALSE, SET TRUE, as `tfai_svc` is) and `tfai_backup` (LOGIN, NOBYPASSRLS, no membership). Attribute and membership contract checked before and after (`E-ROLE-CONTRACT`); the installer can neither SET nor inherit either role afterwards. `ops/db/00_roles.sql` accepts the one new membership | `ops/db/10_backup_roles.sql`, `ops/db/00_roles.sql`, `ops/install_local.sh` |
| A2 | Schema head 7 | Migration `operations/0012_wp09a_backup`: `pgcrypto` in schema `tfai_crypto` (USAGE: the backup owner only); `public.tfai_agent` (minimal registry: label, status, backup authority); schema `tfai_bk` owned by `tfai_migrator` with `backup_key`, `config`, `table_class`, `backup_set` (unique partial index: one staged set at most), `backup_part`, `backup_run` (append-only history). The migration stops with `E-BK-ROLES-MISSING` before any change when the roles are absent | `operations/sql/wp09a_backup.sql`, `operations/migrations/0012_wp09a_backup.py` |
| A3 | Class list | Every public table has one class (BDR §9): BUSINESS_HISTORY (default), REINIT, EPHEMERAL_SESSION, LIVE_SESSION, EPHEMERAL_NONCE, EPHEMERAL_CALL, CREDENTIAL; a non-default class carries its reason. `tfai_bk.class_check()` runs at the end of the migration and in every `begin` (`E-BK-CLASS-MISSING`) | same |
| A4 | The five entry points | SECURITY DEFINER, owned by `tfai_bk_owner`, `search_path = pg_catalog, pg_temp`, TimeZone UTC; the only functions `tfai_backup` may execute: `begin` (REPEATABLE READ required; batch 1 to 10000; the R0 fence in shared mode first (global lock order); agent authority by shared advisory lock; run try-lock `E-BK-BUSY`; `E-BK-OPEN-SET`; `E-BK-RELEASE-FIRST`; class check; `E-BK-NO-KEY`; snapshot check `E-BK-SNAPSHOT-STALE` (§2 item 10); skip when unchanged; ABANDONED staging cleared; capacity pre-check `E-BK-CAPACITY` with figures; then the set), `part`, `manifest`, `complete` (`E-BK-REPORT-MISMATCH`, `ALREADY_COMPLETE`), `release` (`E-BK-DRIVE-NOT-VERIFIED` unless marker, manifest and every part hash equal the staged set; then TRUNCATE of the staging table) | same |
| A5 | TFAI-BACKUP-3 set | Keyset batches per table in primary-key order (text keys in the "C" collation), `to_jsonb` per row, one line per row, `pgp_pub_encrypt_bytea` under the registered key; file names `<set>.<table>.<nnnnn>.pgp`; manifest with instance binding, schema head, schema fingerprint, migrations, deployment, last audit id, data digest, per-table class, rows, primary key and parts (plain and cipher SHA-256), sequences (read after the tables), excluded tables, part count | same |
| A6 | Digests | `table_digest`, `data_digest` (all exported tables; the skip rule) and `company_digest` (FU-33 step 2: every forced-RLS table with a company column and the company row, per-table rows and SHA-256 over per-row SHA-256 in key order), `schema_fingerprint` (columns, constraints, indexes, triggers, policies, functions, tables of `public` and `tfai_bk`) | same |
| A7 | Operator command | `tfai_bk roles-check`, `roles-grant`, `key-register` (fingerprint read with gpg; a private key, an unreadable key or a key pgcrypto cannot encrypt to is refused, `E-BK-KEY`), `key-show`, `config` (the storage limit only with `--source`), `status`, `agent-register`, `agent-revoke` (waits for a running call; open sets ABANDONED; audit event), `local-cycle`. Writes refused in MAINTENANCE; each writes an Operator audit event | `operations/management/commands/tfai_bk.py`, `governance/TFAI_Scope_Guard.json` (ADMINISTER) |
| A8 | Local K4 stand-in | The nightly cycle through the `tfai_backup` login and the five functions only, into a local folder laid out like `TFAI-Backups/<set_id>/`: resume, write and re-read parts, manifest, marker last, `complete`, re-verification before `release` (one marker, manifest hash, strict file list, every part hash). Fault switches for an interrupted upload and a lost completion notice. Builder tests and the Owner-run QA phase only; the real K4 is increment C | `operations/bk_local_agent.py` |
| A9 | ISSUE-0027 | The Operator backup (TFAI-BACKUP-2 fallback, BDR §7) runs with `TFAI_BACKUP_DB_URL` = the Operator's own login: it reads as `tfai_bk_owner` (no superuser needed); any other login without BYPASSRLS is refused (`E-BACKUP-CONFIG`). `release/upgrade.sh` gains the ROLES step (role script with `TFAI_PG_ADMIN_URL`, `tfai_bk roles-grant`, `roles-check`), so the pre-upgrade archive is taken on Neon, from R0 too | `operations/backup.py`, `release/upgrade.sh`, `release/upgrade.md` P-6 |

## 2. Readings and builder decisions (stated for the reviewer)

1. **Skip rule by data digest.** BDR §4 skips a night when the newest audit event id equals the newest complete set's. Not every write is known to write an audit event, so the build compares a digest of every exported table instead (the audit id is still recorded as `last_audit_id`). Fails safe: a missed write can only cause an extra set, never a skipped one.
2. **Release before skip.** `begin` refuses with `E-BK-RELEASE-FIRST` while a COMPLETE set is staged, before the skip rule, so Neon holds the staged copy only until the next run (BDR §4 steps 3 and 4 before 5).
3. **Release by any authorized agent.** `part`, `manifest` and `complete` are bound to the set's agent; `release` is not: an agent registered again after a revocation re-verifies and releases its predecessor's COMPLETE set (one Drive per installation). Otherwise a revocation after `complete` would block every later night.
4. **Manifest text.** `manifest` returns the exact text K4 writes; `complete` and `release` compare the SHA-256 of those bytes.
5. **Staging of an ABANDONED set** is cleared by the next `begin` (logged `STAGING_CLEARED`), not by the revocation, which only waits for running calls and marks the set.
6. **Classes.** `tfai_op_operation_txn` is EPHEMERAL_CALL (a transaction id means nothing in another cluster); `tfai_agent` is REINIT (every agent REVOKED after a restore). No foreign key from `backup_set` to `tfai_agent`, so the restore truncation stays simple.
7. **Collation.** Row order and every hash use the "C" collation for text keys, so a restore into a cluster with another default collation reproduces the digests.
8. **Capacity default** 1 GiB at 85 % headroom, with the source: Neon Free plan "1 GB/project" (neon.com/pricing, last updated 2026-12-14, read 2026-12-16). The Operator changes it only with a source (`E-BK-CONFIG`).
9. **R0 role script in the test world.** An R0 installation on a cluster that already holds the backup roles needs this release's `00_roles.sql` (R0's refuses the new membership). The upgrade test copies it into the R0 tree after asserting that R0's file differs only by the WP-09a lines; the Owner QA script needs the same (increment E). After the first WP-09a QA run, the QA project holds the backup roles, so the WP-00 and WP-01 QA scripts would be refused by R0's role script there.

10. **Snapshot taken before the fence.** A REPEATABLE READ snapshot is taken by the first statement of the transaction, and `begin` is that statement, so the snapshot predates the wait for the fence: a migration that held the fence (or any schema change committed while `begin` waited) is invisible to the snapshot while the catalog cache already shows it. Reading rows of a rewritten table under the old snapshot returns nothing, and a new column would be read as NULL. `tfai_bk.snapshot_check()` locks each exported table in ACCESS SHARE mode and compares its file node and column set as the snapshot sees them (`pg_class`, `pg_attribute`) with the current catalog (`pg_relation_filenode`, the row type); any difference refuses the night with `E-BK-SNAPSHOT-STALE` and nothing is written, and the next run (a new snapshot) succeeds. Tested with a table rewrite and an added column (`test_a_schema_change_committed_after_the_snapshot_of_begin_refuses_the_night`). Increment C keeps the check for the K2 caller.
11. **Lock order.** Two keys join `docs/design/TFAI_Lock_Order.json` after the R0 `backup` fence: `bk_agent` (per agent: shared by every entry point, exclusive by the revocation) and `bk_run` (one nightly run, try-lock). `begin` takes fence, agent, run in that order; the Operator revocation takes the fence through its writer guard, then the agent lock.
12. **OD-070 scan.** The class list names `tfai_cpa_authorization` once (BUSINESS_HISTORY: its rows are backed up like every business table). The WP-01 scan that no product file reads the CPA authorization record now removes exactly that one class row from `operations/sql/wp09a_backup.sql` before searching, and asserts the row occurs once; the backup reads every table generically and never decides on the record.

## 3. Neon facts checked before coding (QA project, rolled-back probes)

`evidence/r1a/wp09a/neon_qa_probe_20261216.log`: `tfai_migrator` (not a superuser) installs `pgcrypto` (1.3) in a schema of its own and the digest works; the project owner role (not a superuser) creates both roles, grants `pg_read_all_data` (inherit, no set) and the membership to `tfai_migrator`; through `tfai_bk_owner` the forced-RLS table `tfai_company` is fully readable; `pg_database_size` is readable. Nothing stayed (follow-up queries).

## 4. Requirement to test map (increment A)

| Requirement | Tests |
|---|---|
| OPS-009 | `tests/test_wp09a_backup.py` (17 of 19, the set format test included), `tests/test_install_cloud.py::test_a_backup_login_with_the_wrong_attributes_is_refused`, `tests/test_lock_order.py` (the two new keys) |
| OPS-015 (company digest, schema fingerprint; the restore and the negatives follow in B and D) | `tests/test_wp09a_backup.py` (2) |
| ISSUE-0027 | `test_wp09a_backup.py::test_issue_0027_operator_backup_reads_every_row_through_the_backup_owner`, `test_wp00_upgrade.py::test_issue_0027_an_r0_installation_upgrades_with_the_archive_taken_by_the_operator_login` |
| NFR-013 (no self-deletion) | `test_wp01_no_self_delete.py`: the two staging TRUNCATEs allow-listed by function, the migration's TRUNCATE privilege by step |

The OPS-009 fixture as run: night 1 interrupted after three parts; night 2 resumed (good parts kept), completed, released and skipped (unchanged); night 3 lost completion notice, reconciled the next night (`ALREADY_COMPLETE` on a repeat); four wrong Drive reports and a damaged or extra file in the folder keep the Neon copy; capacity refusal with figures and nothing written; night 5 third rotation; the Drive folder keeps every set; a second staged set is refused by the database itself.

## 5. Not executed in increment A

| Item | Status | Reason |
|---|---|---|
| Restore of a TFAI-BACKUP-3 set, `tfai-recover`, `verify-company`, the negatives of OPS-015 (1) to (7) | NOT_EXECUTED | Increment B, then gate G |
| K2 backup module, K4 Apps Script module, real Drive | NOT_EXECUTED | Increment C; real Drive is an Owner-run step at its end |
| OPS-015 reset, OPS-016 archive and delete, NFR-013 (3) | NOT_EXECUTED | Increment D (PR part 2), after gate G |
| Backup on the QA Neon project | NOT_EXECUTED | Increment E (Owner-run QA phase) |
| Drive retention (BDR §5) | NOT_EXECUTED | K4, increment C |

## 6. Builder test results

Recorded in `evidence/r1a/wp09a/` with the commit each run used.

| Run | Commit | Result | Use |
|---|---|---|---|
| `neon_qa_probe_20261216.log` | 70ebd09 (QA upgrade database) | Rolled-back probes on the QA Neon project (§3); nothing stayed | PASS record (QA_NEON, BUILD) |
| `full_suite_e0d1eae.log` | e0d1eae | 3 failed, 910 passed, 2 skipped. Static checks: `test_lock_order` (the agent and run lock keys were not in the inventory), `test_static_inventory` (helper names `_call`, `_one`, `_write` shared with other product modules, and a GRANT built in an f-string), `test_wp01_cpa` OD-070 scan (the class row of `tfai_cpa_authorization`). The lock order check also showed the snapshot hole of §2 item 10 | FAIL record |
| `full_suite_97b2af9.log` | **97b2af9** | **914 passed, 2 skipped (no Docker daemon), 0 failed**. The three throwaway-cluster tests that WP-01 skipped ran (`TFAI_PG_BIN`) | PASS record: the tested commit, retest of the e0d1eae FAIL record |
| `checks_97b2af9.log` | 97b2af9 | `id_consistency.py --pre-deployment R1a --work-packet WP-09a`: FAIL, OPS-016 has no code and no test reference (increment D). Full trace check PASS; field rules up to date; ISSUE_LOG PASS (27) | FAIL record (expected until increment D) |
| none | 97b2af9 | Restore and verification (increment B), QA Neon backup phase (increment E) | NOT_EXECUTED records |

Fixes at `97b2af9`: the two lock keys and three paths in the lock order file and `begin` taking the fence first; `tfai_bk.snapshot_check()` and its test; module-level helpers with names of their own (`_bk_read`, `_bk_write`, `_k3`) and the CONNECT grant in a DO block; the one-row OD-070 exemption.

## 7. Issue, history scan and handoff

ISSUE-0027 (#47): the fix is in this branch (A9) and builder-tested on a local cluster with a non-superuser Operator login. The issue stays WORKAROUND until the Owner-run QA phase of increment E shows the archive taken on the QA Neon project; then it becomes FIXED with this pull request and that evidence.

History scan before handoff (`git show -p` over every commit reachable from `main`, `r1a/wp-00-engineering-base`, `r1a/wp-01-settings` and `r1a/wp-09a-backup`, 281 commits at `97b2af9`; patterns for the QA and production Neon project names, the Daily Log id, the Worker subdomain, local paths of the Owner, Neon passwords and endpoints, private keys, Google client secrets and API keys, the QA Worker name): only the known findings F-1 (`de64c98`, `28ff80b`) and F-3 (the production Worker URL on `main`), the synthetic `dryrun-sim` host, and the detector patterns themselves. No finding in the WP-09a commits; their diff also holds no e-mail address, Google document or Drive link, or Neon host.
