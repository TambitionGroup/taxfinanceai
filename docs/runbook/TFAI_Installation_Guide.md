# TaxFinanceAI — Installation guide (R1a)

| Field | Value |
|---|---|
| Document | TFAI-INSTALL-001, revision 0.2 (2026-12-16; 0.2: backup roles of WP-09a, §1 step 2) |
| Prepared by | Claude (builder), WP-01. PROPOSED; builder-tested locally only (see §6) |
| Requirements | SET-001 (one user), OPS-010 (deployment profiles), OPS-006 (QA environment, maintainer profile only), FSD 1.0 FU-9 and FU-35 |
| Detailed steps | `docs/runbook/TFAI_Runbook.md` §1 to §7 (accounts, Neon, Cloudflare, Google OAuth client, deploy, AI connection, end-to-end check). This guide says which of those steps each profile runs |

An installation has **one user**. That user is the Owner of every company in it and manages all of them through one company selector. There are no other accounts, roles, invitations or approval levels: no tool, web view or command creates a second user (`tfai_provision_user` refuses one; `member_invite` is an unknown tool).

From schema head 66 (step 3 of the next version, not in production) this changes: an installation is of one of three kinds and can have a CPA and clients beside its first account; see §1a.

Choose one profile before you start. The profile is an installation choice written in your instance notes; the product behaves the same in every profile.

| Profile | Who | Persistent databases | Extra resources |
|---|---|---|---|
| ORDINARY | A company owner running their own companies | One production database | None |
| CPA | One CPA running client companies | One production database; each client is a company, isolated by row-level security | None |
| MAINTAINER | The person who also maintains the product | The production database, plus the QA environment | QA Neon project (synthetic data only) and QA Worker |

A temporary recovery environment (§5) can be created in any profile for a restore or a drill, and is removed afterwards.

## 1. Common to every profile

1. Accounts and tools: runbook §1 (Cloudflare Workers Free, Neon Free with PostgreSQL 17, a Google OAuth client in *Testing* with your one Google account as test user, a workstation with Node 22, Python 3.12, `psql` 17 and `age`).
2. Production database: runbook §2. One Neon project; record its region (runbook §0) because it decides the records-location answer F-027.
   From WP-09a (schema head 7), before the migrations: run `ops/db/10_backup_roles.sql` once as the Neon project owner with the password in the environment variable `TFAI_BACKUP_DB_PASSWORD`, never on the command line, and the owner's own password in `PGPASSWORD` with the owner URL written without it, so that no password is a psql argument (`read -rsp 'Owner password: ' PGPASSWORD && export PGPASSWORD`, then `printf '%s\n' '\getenv backup_password TFAI_BACKUP_DB_PASSWORD' '\i ops/db/10_backup_roles.sql' | psql '<owner URL without the password>' -X -v ON_ERROR_STOP=1`; `ops/install_local.sh` does it the same way and splits the password off a URL that holds one, review finding R1A-REV-003). It creates `tfai_bk_owner` (reads every row for the backup, cannot log in) and `tfai_backup` (the nightly backup login, which can call only the five backup functions); then `manage.py tfai_bk roles-check`. On an existing installation `release/upgrade.sh` does this in its ROLES step, with `tfai_bk roles-grant` before the migration (release/upgrade.md P-6). Without the roles the WP-09a migration stops with `E-BK-ROLES-MISSING` and changes nothing.
3. Bootstrap the one user: `manage.py tfai_bootstrap --email <your e-mail> --password-file <file>`, then grant company creation to that user: `manage.py tfai_entitlement --email <your e-mail> --grant COMPANY_CREATE`.
4. Worker and Google sign-in: runbook §3 to §5.
5. Connect Claude or ChatGPT: runbook §6. Then run the end-to-end check, runbook §7.
6. Backups: the encrypted backup goes to your Google Drive (runbook §8; from WP-09a the nightly set). Keep the private key offline.

## 1a. The kind of the installation (from schema head 66)

The first account of §1 step 3 is the administrator. The kind is one value in the database, set by the operator and never in the web app:

```sh
.venv/bin/python manage.py tfai_installation --show
.venv/bin/python manage.py tfai_installation --edition OWNER --by "<your name>"
```

| Kind | For | Companies |
|---|---|---|
| `OWNER` | A business owner, with or without a CPA. Also the state without a value | Own companies |
| `CPA` | One CPA, who is the administrator | Companies of this CPA |
| `PLATFORM` | The installation that other CPAs join | Both |

A value that does not fit the companies or people that are there is refused; the refusal names them by number. The address, accounts, folders and keys of an installation come from its own settings (`wrangler.toml`, Worker secrets, the instance row); the program holds none of them. The steps for an independent owner or CPA installation, with its updates and its backup, are written and tried in step 6 of the next version; until then neither is offered. Design: `docs/design/TFAI_NEXT3_Rights_Ledger_Build_Note.md` §2.

## 2. ORDINARY

Run §1 only. Create each of your companies with `company_create` (or the web app) and fill in its settings (S02 to S05, designated ledger). Nothing else is installed: the ordinary installation never needs a second database or the QA environment to install, operate or back up.

## 3. CPA

Run §1 only, exactly as ORDINARY. Each client is a company you create with `company_create`; client data is isolated per company. Record each client's signed authorization (engagement letter) as a source and register it with `cpa_authorization_record` (SET-013); the product keeps the record and its history but never uses it to allow or refuse an operation. No client receives an account.

## 4. MAINTAINER

Run §1, then add the QA environment:

1. A separate Neon project for QA, holding synthetic data only (in this installation: `tfai-stage3-qa-synthetic`). It never holds production data and its connection never points at the production project.
2. The QA Worker `taxfinanceai-qa` with its own KV namespace and secrets, deployed by `release/qa/qa_run.sh` (`release/qa/README.md`). The production Worker is never used for QA.
3. The QA test script for the independent tester: `docs/runbook/TFAI_QA_Test_Script.md`.

Old QA databases are dropped only by the Owner.

## 5. Temporary recovery environment (any profile)

For a restore or a recovery drill: create a fresh, empty database (a new Neon project or branch, or a local database), install the release into it, restore the backup set there (runbook §8, "Verify / restore"; from WP-09a the BDR runbook), check it, and remove it afterwards. The production database is only read by the backup; creating, restoring into and removing the temporary environment leaves it unchanged.

## 6. Test status

| Item | Status |
|---|---|
| Single-user installation with three companies, no second user (SET-001) | Builder-tested on the local PostgreSQL 17 cluster (`tests/test_wp00_single_user.py`) |
| Ordinary installation with one database; temporary recovery environment created, used and removed with the production database unchanged (OPS-010) | Builder-tested on the local cluster (`tests/test_wp01_profiles.py`) |
| An empty database installed as each of the three kinds, with a first and a second company (from schema head 66) | `tests/test_editions.py`; result of the run in the pull request of the step |
| Maintainer QA environment (OPS-006) | Owner-run QA script on the QA Neon project and QA Worker (`release/qa/README.md`); the independent tester's run is open |
| Steps on Neon, Cloudflare and Google | Executed by the Owner for R0; not re-executed for R1a by the builder |
