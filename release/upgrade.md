# Upgrade and rollback of an installation

| Field | Value |
|---|---|
| Design | FSD 1.0 FU-14 §17 (QA entry, upgrade and rollback); OPS-002 (evidence), OPS-007 (release stages) |
| Scripts | `release/upgrade.sh`, `release/rollback.sh`; Operator command `tfai_upgrade_migrate` |
| First use | R0 (tag `v0.1.0-phase1`, schema head 4) to R1a (schema head 5 from WP-00) |
| Builder-tested | Local PostgreSQL 17 only (`tests/test_wp00_upgrade.py`). QA Neon project and QA Worker: BLOCKED until the Owner authorizes them. Production: only with the Owner's release authorization |

The scripts are run by the Operator (the Owner's environment) from a checkout of the new release at the release commit. They never deploy the Worker and never change another installation.

## 1. Preconditions

| Id | Precondition | Why |
|---|---|---|
| P-1 | The release record passes its PRE_DEPLOYMENT check (`tools/release_evidence.py check-release`) and, for production, the Owner has authorized the deployment | OPS-007 |
| P-2 | The Operator environment: `TFAI_DB_NAME`, `TFAI_DB_HOST`, `TFAI_DB_PORT`, `TFAI_OPERATOR_DB_PASSWORD`, `TFAI_DB_PASSWORD`, `TFAI_SECRET_KEY`, `TFAI_BACKUP_DB_URL`, an age key pair (`TFAI_BACKUP_RECIPIENT` public key, `TFAI_BACKUP_IDENTITY` identity file) and a new, empty `TFAI_UPGRADE_DIR` | The backup is encrypted to the Operator's key and verified before any migration |
| P-3 | One user (FSD 1.0 FU-35). Before upgrading an R0 installation, every other account's membership is revoked in R0 and those accounts are deactivated (`manage.py tfai_account --email <address> --deactivate`) | Otherwise the WP-00 migration stops with `E-SECOND-USER` (DETAIL names the counts) and nothing is changed |
| P-4 | The Worker build of the new release is ready to deploy (its `SCHEMA_HEAD_MIN`/`MAX` equal the new schema head) | A Worker built for another schema head refuses every database action (H-01 binding), so the old Worker stops writing as soon as the migrations commit |

## 2. Upgrade (`release/upgrade.sh`)

| Step | Action | On failure |
|---|---|---|
| PREFLIGHT | `manage.py check`; the applied migrations, schema head and mode are recorded in `pre_state.json` | Stop; nothing changed |
| FENCE_ON | `tfai_maintenance --on`: waits for in-flight writers, then every mutating tool gives `E-MAINTENANCE` | Stop; nothing changed |
| BACKUP | `tfai_backup` into `pre_upgrade.age`, then `tfai_backup_verify`; or an existing archive (`TFAI_UPGRADE_BACKUP`) that verifies and is less than 24 hours old | Stop with the fence on; nothing else changed |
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

On Neon (QA project or production) a database cannot be created with `install_local.sh`; the restore into a new branch or database follows the backup and disaster recovery runbook (WP-09a). Until WP-09a is built and the QA steps are authorized, the restore case is builder-tested on the local cluster only.

## 5. Evidence

Each run leaves its directory (`steps.log`, `pre_state.json`, `post_state.json`, `binding.json`, `backup_verify.json`, the rollback files). Record it with `tools/release_evidence.py record` (step `MIGRATION`; test sets `UPGRADE_MIGRATION`, `INTERRUPTION_RECOVERY`, `ROLLBACK`), naming the exact commit and the environment. A step that could not run is recorded `BLOCKED` or `NOT_EXECUTED` with its reason.

## 6. Builder tests (`tests/test_wp00_upgrade.py`)

Each test installs the R0 release (`git archive` of tag `v0.1.0-phase1`) into its own disposable database with synthetic R0 data (one Owner, one company, a statement and an approved proposal), then:

1. upgrades it: schema head 5, data unchanged, membership `OWNER`, removed tools gone, fence off, writes work again; a used directory is refused;
2. adds a second active account: the migration stops with `E-SECOND-USER`, nothing changes, the fence stays on and mutating tools give `E-MAINTENANCE`; the rollback has nothing to restore;
3. kills the upgrade inside the migration transaction: nothing changes; the rollback turns the fence off; a new upgrade succeeds;
4. fails the smoke step after the commit: the rollback restores the pre-upgrade archive into a new database with the R0 code; its state equals the pre-upgrade state, every company is quarantined, and the upgraded database is kept.
