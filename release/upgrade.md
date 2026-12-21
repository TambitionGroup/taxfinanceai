# Upgrade and rollback of an installation

| Field | Value |
|---|---|
| Design | FSD 1.0 FU-14 §17 (QA entry, upgrade and rollback); OPS-002 (evidence), OPS-007 (release stages) |
| Scripts | `release/upgrade.sh`, `release/rollback.sh`; Operator command `tfai_upgrade_migrate` |
| First use | R0 (tag `v0.1.0-phase1`, schema head 4) to R1a (schema head 5 from WP-00) |
| Builder-tested | Local PostgreSQL 17 (`tests/test_wp00_upgrade.py`). QA Neon project and QA Worker: Owner-run `release/qa/qa_run.sh` (Owner instruction 2026-12-16 15:41 UTC), without the archive backup until WP-09a (P-5). Production: only with the Owner's release authorization |

The scripts are run by the Operator (the Owner's environment) from a checkout of the new release at the release commit. They never deploy the Worker and never change another installation.

## 1. Preconditions

| Id | Precondition | Why |
|---|---|---|
| P-1 | The release record passes its PRE_DEPLOYMENT check (`tools/release_evidence.py check-release`) and, for production, the Owner has authorized the deployment | OPS-007 |
| P-2 | The Operator environment: `TFAI_DB_NAME`, `TFAI_DB_HOST`, `TFAI_DB_PORT`, `TFAI_OPERATOR_DB_PASSWORD`, `TFAI_DB_PASSWORD`, `TFAI_SECRET_KEY`, `TFAI_BACKUP_DB_URL`, an age key pair (`TFAI_BACKUP_RECIPIENT` public key, `TFAI_BACKUP_IDENTITY` identity file) and a new, empty `TFAI_UPGRADE_DIR` | The backup is encrypted to the Operator's key and verified before any migration |
| P-3 | One user (FSD 1.0 FU-35). Before upgrading an R0 installation, every other account's membership is revoked in R0 and those accounts are deactivated (`manage.py tfai_account --email <address> --deactivate`). PREFLIGHT checks it read-only (`tfai_upgrade_migrate --users`, as `tfai_svc`) before anything is written, INVENTORY and FENCED_INVENTORY check it again, and the WP-00 migration itself stays the last guard (REL-R1-REV-008) | `E-SECOND-USER` (the counts only) stops the upgrade before the fence, and nothing is changed |
| P-4 | The Worker build of the new release is ready to deploy before the upgrade: the production configuration (the Owner's copy of `worker/wrangler.toml` in this checkout's `worker/`, for example `worker/wrangler.production.toml`, ignored by Git: Worker name, `PUBLIC_ORIGIN`, the `OAUTH_KV` namespace id in `[[kv_namespaces]]`, `DATA_CLASS`, `SCHEMA_HEAD_MIN`/`MAX` = the new head) and its dry-run build (`npx wrangler deploy --dry-run --config <file> --outdir <dir>`). PREFLIGHT checks both (`release/worker_config.py check`; `TFAI_UPGRADE_WORKER_CONFIG`, `TFAI_UPGRADE_WORKER_BUILD`); after the upgrade, `release/worker_config.py fill --binding binding.json` writes `INSTANCE_UID`, `CONTRACT_DIGEST` and `DEPLOY_EPOCH`, which exist only after the migration. `QA_SKIP` is accepted for a `tfai_qa_*` or `tfai_test_*` database only (REL-R1-REV-008) | A Worker built for another schema head refuses every database action (H-01 binding), so the old Worker stops writing as soon as the migrations commit; a configuration found incomplete after that leaves the instance without a working Worker |
| P-7 | An installation meant to hold no Owner data (first real use, OPS-007 release plan): `TFAI_UPGRADE_EXPECT_COMPANIES=<n>` (its number of companies, e.g. the synthetic test company). INVENTORY (after ROLES, before the fence) and FENCED_INVENTORY (under the fence, before MIGRATE) count, read-only through the backup reading role, the active accounts, the companies, the setup rows (memberships, accounts) and the rows of every business table (sources, statements, ledger exports, records, events, proposals, working papers, exports, tasks), and refuse with `E-UPGRADE-NOT-EMPTY` unless there are exactly n companies and no business row. `inventory_pre.json` and `inventory.json` hold counts only, never a name or a value (REL-R1-REV-007) | A rollback plan that assumes no Owner data is only valid while that is true; when the premise fails the upgrade stops before the migration with nothing changed, and a data-preserving plan is needed |
| P-8 | A restore point outside the archive (REL-R1-VER-004): `TFAI_UPGRADE_RESTORE_POINT=<branch name>` (required when the data class is `REAL`, else `E-UPGRADE-RESTORE-POINT` at PREFLIGHT; `none` states that there is none). At RESTORE_POINT, under the fence and after FENCED_INVENTORY, the script records the restore-point digest (`tfai_upgrade_migrate --fingerprint`: an md5 per setup, binding and business table, read-only through the backup reading role, never a value) in `restore_point_before.json`, prints `UPGRADE_WAITING_FOR_RESTORE_POINT` and waits. The Owner makes the retained branch in a second window, checks that it is listed, and types its name. The script takes the digest again (`restore_point_after.json`) and goes on to MIGRATE only when the name matches and nothing changed (`restore_point.txt`) | The branch is made while no writer can change the database, and the script proves that what the branch holds is the fenced pre-migration state; a change in between, or a wrong name, stops the upgrade before the migration (R-1) |
| P-5 | On Neon (QA project or production): the BACKUP step needs the WP-09a backup role (fixed by WP-09a, see P-6). R0's `tfai_backup` executes `tfai_backup_lock_key()` and `tfai_op_table_rows()`, which are granted to no login a Neon owner can use; the owner role is not a superuser (confirmed on the QA project 2026-12-16: permission denied, SQLSTATE 42501). Until WP-09a, `upgrade.sh` cannot take the pre-upgrade archive on Neon, so it is not used on production. On the QA project only, `TFAI_UPGRADE_BACKUP=QA_NO_BACKUP` skips the step for a `tfai_qa_*` or `tfai_test_*` database of data class `SYNTHETIC` (logged `STEP BACKUP SKIPPED_QA`); any other database is refused at PREFLIGHT with `E-UPGRADE-BACKUP-SKIP`, before the fence | The rule that every upgrade starts from a verified backup holds wherever an upgrade can reach real data |
| P-6 | From WP-09a (schema head 7): the backup roles `tfai_bk_owner` and `tfai_backup` exist (`ops/db/10_backup_roles.sql`, run by the installer: the cluster superuser, or the Neon project owner). The ROLES step runs the script itself when `TFAI_PG_ADMIN_URL` and `TFAI_BACKUP_DB_PASSWORD` are set; otherwise it only checks. Then `TFAI_BACKUP_DB_URL` may be the Operator's own `tfai_migrator` login: the backup reads through `tfai_bk_owner` (ISSUE-0027), so the pre-upgrade archive is taken on Neon too, also from an R0 installation (`tfai_bk roles-grant` gives the roles the two database grants the backup needs before the migration) | The WP-09a migration stops with `E-BK-ROLES-MISSING` without the roles; the archive backup no longer needs a superuser |

## 2. Upgrade (`release/upgrade.sh`)

| Step | Action | On failure |
|---|---|---|
| PREFLIGHT | Nothing is written. The interpreter: `TFAI_PYTHON`, else `.venv/bin/python` of this checkout, else that of the main checkout of the repository (a new `git worktree` has no `.venv`), and it must import `psycopg` and `django` (`E-UPGRADE-PYTHON`); the tools the run needs (`git`, `age` unless `QA_NO_BACKUP`, `psql` with `TFAI_PG_ADMIN_URL`; `E-UPGRADE-TOOL`); `manage.py check`; the applied migrations, schema head and mode in `pre_state.json`; the Worker configuration and dry-run build (P-4, `worker_config.txt`, `E-UPGRADE-WORKER-CONFIG`); one active account (P-3, `users_pre.json`) | Stop; nothing changed |
| ROLES | P-6: `ops/db/10_backup_roles.sql` when `TFAI_PG_ADMIN_URL` is set (`roles_script.log`); `tfai_bk roles-grant`, which checks the roles' attributes and memberships against the contract, grants `CONNECT` and `EXECUTE` on the fence key and the R0 table and sequence readers to `tfai_bk_owner`, and writes a `BACKUP_ROLES_GRANTED` Operator audit event (`roles.json`) | Stop; no fence, no data changed (roles created by the script stay; they hold no data) |
| INVENTORY | Read-only counts through the backup reading role (P-3, P-7): `inventory_pre.json` | Stop; no fence, no data changed |
| FENCE_ON | `tfai_maintenance --on`: waits for in-flight writers, then every mutating tool gives `E-MAINTENANCE` | Stop; nothing changed |
| BACKUP | `tfai_backup` into `pre_upgrade.age`, then `tfai_backup_verify`; or an existing archive (`TFAI_UPGRADE_BACKUP`) that verifies and is less than 24 hours old | Stop with the fence on; nothing else changed |
| FENCED_INVENTORY | The same counts under the fence, after the backup (no writer can change them now): `inventory.json` | Stop with the fence on; nothing else changed |
| RESTORE_POINT | Only with `TFAI_UPGRADE_RESTORE_POINT` other than `none` (P-8): the digest, the wait for the retained branch and its typed name, the digest again; `E-UPGRADE-RESTORE-POINT` for a wrong name, `E-UPGRADE-DRIFT` when the digest changed | Stop with the fence on; nothing else changed (R-1) |
| MIGRATE | `tfai_upgrade_migrate`: every pending migration in one transaction, with an `UPGRADE_MIGRATED` Operator audit event | The transaction rolls back: no migration is applied; fence on |
| SMOKE | No pending migration; schema head equals `worker/wrangler.toml` `SCHEMA_HEAD_MAX`; instance binding readable (`binding.json`); `post_state.json` | Stop with the fence on; the migrations are committed: see §4 |
| FENCE_OFF | `tfai_maintenance --off` | Stop with the fence on |

Every step is logged in `steps.log` as `STEP <name> START|OK|FAILED <UTC time>`. Success prints `UPGRADE_OK schema_head=<n>`; a failure prints `UPGRADE_FAILED step=<name>` and leaves the fence on. A used upgrade directory is refused.

After `UPGRADE_OK`, deploy the Worker build of the release (P-4) and run the release's smoke checks through it.

## 3. Interruption

An interruption inside MIGRATE (process killed, connection lost) leaves the database exactly as before: the open transaction is rolled back by PostgreSQL. `steps.log` then ends with `STEP MIGRATE START`. Run `release/rollback.sh` with the same directory: it finds the migrations unchanged, turns the fence off and prints `ROLLBACK_NOT_NEEDED`. Start a new upgrade with a new directory.

## 4. Rollback (`release/rollback.sh`)

The script compares the database's applied migrations and schema head with `pre_state.json`.

| Case | Action | Output |
|---|---|---|
| Unchanged (failure or interruption before the migration commit) | Nothing is restored; the fence is turned off if the upgrade turned it on | `ROLLBACK_NOT_NEEDED` |
| Changed (failure after the commit) | The pre-upgrade archive is restored into a new database with the previous release's code (`TFAI_PREVIOUS_RELEASE_DIR`, `TFAI_ROLLBACK_DB_NAME`, `TFAI_ROLLBACK_DB_URL`, `TFAI_PG_SUPER_URL`): its `install_local.sh`, then its `tfai_restore`. The restored applied migrations and schema head must equal `pre_state.json` | `ROLLBACK_RESTORED db=<name>` |

The restored instance starts in `RESTORED_QUARANTINE` with every company quarantined (`tfai_restore`). The upgraded database is not dropped; it stays fenced for diagnosis. Switching back means pointing the previous release's Worker at the restored database and releasing the quarantine by the runbook; in production this needs the Owner's authorization.

On Neon (QA project or production) the restore case does not run with the R0 code: `tfai_restore` loads with `session_replication_role = replica`, which Neon does not grant to its owner role (Stage 3 V-10), and there is no pre-upgrade archive (P-5). The restore into a new branch or database follows the backup and disaster recovery runbook (WP-09a). Until then the restore case is builder-tested on the local cluster only. On Neon the changed case is therefore rolled back with a branch kept from before the upgrade: the release's deployment plan creates it just before the upgrade and restores the database's branch from it at its head (the Neon CLI's `branches restore`, which keeps the connection string and preserves the upgraded state as a named branch), then puts the previous Worker version back. `release/qa/qa_run.sh --rollback-rehearsal` rehearses this on the QA project (REL-R1-REV-006; `release/qa/README.md` §7). (`install_local.sh` itself works on Neon: `ops/db/00_roles.sql` supports a non-superuser owner, B-22.)

## 5. Evidence

Each run leaves its directory (`steps.log`, `pre_state.json`, `post_state.json`, `binding.json`, `backup_verify.json`, the rollback files). Record it with `tools/release_evidence.py record` (step `MIGRATION`; test sets `UPGRADE_MIGRATION`, `INTERRUPTION_RECOVERY`, `ROLLBACK`), naming the exact commit and the environment. A step that could not run is recorded `BLOCKED` or `NOT_EXECUTED` with its reason.

## 6. Builder tests (`tests/test_wp00_upgrade.py`)

Each test installs the R0 release (`git archive` of tag `v0.1.0-phase1`) into its own disposable database with synthetic R0 data (one Owner, one company, a statement and an approved proposal), then:

1. upgrades it: schema head of the release, data unchanged, membership `OWNER`, removed tools gone, fence off, writes work again; a used directory is refused;
2. adds a second active account: PREFLIGHT stops with `E-SECOND-USER` before the fence and nothing changes; with the unfenced checks left out (test seam `TFAI_UPGRADE_FAULT=skip_unfenced_checks`), FENCED_INVENTORY stops it under the fence, mutating tools give `E-MAINTENANCE`, and the rollback has nothing to restore;
3. kills the upgrade inside the migration transaction: nothing changes; the rollback turns the fence off; a new upgrade succeeds;
4. fails the smoke step after the commit: the rollback restores the pre-upgrade archive into a new database with the R0 code; its state equals the pre-upgrade state, every company is quarantined, and the upgraded database is kept.
5. `TFAI_UPGRADE_BACKUP=QA_NO_BACKUP` on an instance of data class `REAL` is refused at PREFLIGHT (`E-UPGRADE-BACKUP-SKIP`): no fence, no change; on a `SYNTHETIC` instance the upgrade completes with `STEP BACKUP SKIPPED_QA` and no archive.
6. (WP-09a, ISSUE-0027) upgrades with `TFAI_BACKUP_DB_URL` set to the Operator's `tfai_migrator` login (no superuser, no BYPASSRLS) and `TFAI_PG_ADMIN_URL` set: the ROLES step runs the role script and the grants, the pre-upgrade archive is taken through `tfai_bk_owner` and verifies, and its row counts equal the database's.
7. (REL-R1-REV-007) an R0 installation of data class `REAL` with one company holding only setup rows upgrades with `TFAI_UPGRADE_EXPECT_COMPANIES=1`, and still takes and verifies its archive; a second company, or a working paper with no source document, stops at INVENTORY (no fence, nothing changed) and, with the unfenced checks left out, at FENCED_INVENTORY before MIGRATE;
8. (REL-R1-REV-008) a missing interpreter, a missing `age`, no Worker configuration, an incomplete one (KV namespace placeholder) or one without its dry-run build each stop at PREFLIGHT with nothing changed; from a new detached worktree without `TFAI_PYTHON` the main checkout's `.venv` is found; `release/worker_config.py` refuses each incomplete configuration without printing the origin or the namespace id, and `fill` writes only the three binding values;
9. (REL-R1-VER-003) from a new detached worktree without `.venv` and without `TFAI_PYTHON`, an upgrade stopped under the fence before the migration is rolled back by `release/rollback.sh` with the same interpreter resolution (`release/python.sh`): `ROLLBACK_NOT_NEEDED`, schema head 4, mode `NORMAL`; an unusable `TFAI_PYTHON` stops the rollback with `E-ROLLBACK-PYTHON` and nothing changed;
10. (REL-R1-VER-004) a `REAL` instance without `TFAI_UPGRADE_RESTORE_POINT` stops at PREFLIGHT; with it, the upgrade waits under the fence at RESTORE_POINT: the typed branch name lets it complete; a wrong name stops it, and a setup change made while it waits (the fence keeps the application out; the test writes as the cluster superuser) stops it with `E-UPGRADE-DRIFT`; either stop leaves the schema at head 4 and `release/rollback.sh` gives `ROLLBACK_NOT_NEEDED`;

## 7. QA run

`release/qa/README.md`: the Owner runs `release/qa/qa_run.sh <commit>` in WSL against the QA Neon project and deploys the commit as the QA Worker `taxfinanceai-qa`. It runs this upgrade (synthetic R0 data) and an upgrade interrupted inside the migration transaction followed by `rollback.sh`, with the backup step skipped by P-5. With `--rollback-rehearsal` it rehearses the Neon branch rollback of §4 instead of the later phases.
