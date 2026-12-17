# TaxFinanceAI — MVP (DEV-06A B-01 to B-03; DEV-06B B-04, B-08)

PRIVATE. Synthetic data only. Local Git only. Not for production, public release or real client data.

This repository implements, under authorization TFAI-DEC-MVP-DEV-06A / 1.0:

- **B-01** Django 5.2 LTS scaffold, hash-pinned dependencies, Docker Compose definition, loopback-only binding, Operator CLI bootstrap, Django admin absent.
- **B-02** PostgreSQL roles, FORCE row-level security with non-recursive policies, validated transaction-local tenant context, request middleware.
- **B-03** Company creation (installation entitlements), memberships, first Owner, last-Owner protection. R1a WP-00 (FSD 1.0 FU-35) removed invitations, membership changes and client-company creation: one user, one role (Owner).

and, under TFAI-DEC-MVP-DEV-06B (branch `dev/sprint-02`):

- **B-04** `core` (integer minor-unit money, currency table, canonical hashing) and `sources`: upload with SHA-256 identity (UNIQUE / EXACT_DUPLICATE / CHANGED per company), immutable blobs outside any web root, text extraction (pypdf for searchable PDF; UTF-8 text/CSV), untrusted-content and bank-detail scans, guarded state transitions, authorized download.
- **B-08** `exceptions`: register, resolution (reason; Owner and evidence for HIGH/CRITICAL; final), company history view; resolution changes no other record.

Build note for B-04/B-08 (design choices, PARTIAL tests, deferred items): `docs/design/TFAI_DEV06B_B04_B08_Build_Note.md`.

Design: `docs/TFAI_FSD_MVP_0.2_Candidate.md` (§2, §3, §3A, FC-01) and `docs/TFAI_F01_F02_Correction_Contract.md`.
Test status: `docs/TFAI_TEST_MVP_0.2_Candidate.csv`, evidence in `evidence/`.

## Stack (pinned)

| Component | Version |
|---|---|
| Python | 3.12 (tested 3.12.3) |
| Django | 5.2.19 (LTS) |
| psycopg | 3.3.9 (binary) |
| pypdf | 7.2.0 (BSD-3-Clause; searchable-PDF text extraction, B-04; Owner decision 2026-11-26) |
| PostgreSQL | 17 (tested 17.12) |
| pytest (dev) | 9.2.0 |

`requirements.lock` and `requirements-dev.lock` carry SHA-256 hashes (`pip-compile --generate-hashes`). Install with `--require-hashes`.

## 1. Prerequisites

- Python 3.12 with `venv`.
- A PostgreSQL 17 server you control, reachable on loopback, with a superuser account. The superuser is used **only** by `ops/db/00_roles.sql` to create the three roles and the database.
- `psql` client (any recent major version).

## 2. Install (native, as executed in Sprint 01)

```bash
python3.12 -m venv .venv
.venv/bin/pip install --require-hashes -r requirements.lock              # runtime
.venv/bin/pip install --require-hashes -r requirements-dev.lock          # tests

export TFAI_PG_SUPER_URL='postgresql://postgres:<superuser-password>@127.0.0.1:5432/postgres'
export TFAI_DB_HOST=127.0.0.1 TFAI_DB_PORT=5432 TFAI_DB_NAME=tfai
export TFAI_SECRET_KEY='<long random>'
export TFAI_OPERATOR_DB_PASSWORD='<random>' TFAI_DB_PASSWORD='<random>'
ops/install_local.sh          # roles + fresh database + system check + migrations (as tfai_migrator)
```

`install_local.sh` refuses to run against an existing database of the same name (fresh install only). It never ALTERs an existing role (C-04): a pre-existing `tfai_migrator`, `tfai_app` or `tfai_svc` is accepted only if its attributes and memberships already equal the contract in `ops/db/00_roles.sql` (`E-ROLE-CONTRACT` otherwise), and its password is left unchanged, so supply the existing password.

## 3. Operator bootstrap and synthetic identities (CLI only)

Operator commands connect as `tfai_migrator` through the `operator` alias and refuse any other role. Keep the operator variables in their own file (`.env.operator`, from `.env.operator.example`) and give them only to Operator commands; the runtime variables live in `.env.app` (from `.env.app.example`).

Deactivate or reactivate a web account (C-08): `manage.py tfai_account --email <email> --deactivate|--reactivate`. Deactivation is refused (`E-AUTH-LAST-OWNER-ACCOUNT`) if an `ACTIVE` company would be left without an Owner whose account is active; it deletes the user's sessions. Reactivation restores sign-in only; revoked memberships stay revoked.

```bash
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator
printf '%s' '<password>' > /tmp/first.pw
.venv/bin/python manage.py tfai_bootstrap --email first@synthetic.invalid --password-file /tmp/first.pw
.venv/bin/python manage.py tfai_entitlement --email first@synthetic.invalid --grant COMPANY_CREATE
```

An installation has exactly one user (FSD 1.0 FU-35): a company Owner, or one CPA, who manages every company as its Owner. Once any account exists, `tfai_bootstrap` and `tfai_provision_user` refuse with `E-SECOND-USER`. `CPA_CLIENT_CREATE` is retired (`E-ENTITLEMENT-RETIRED` on grant; an R0 grant can still be revoked). There is no self-registration, no web Operator account and no Django admin.

## 4. Run (loopback only)

```bash
export TFAI_DB_USER=tfai_app            # the web process must NOT receive TFAI_OPERATOR_DB_* variables
unset TFAI_OPERATOR_DB_USER TFAI_OPERATOR_DB_PASSWORD
.venv/bin/python manage.py runserver 127.0.0.1:8000
```

The WSGI application and `runserver` refuse to start (C-03) if operator variables are present (`tfai.E003`) or the runtime role is superuser, BYPASSRLS, owns objects or is/inherits `tfai_migrator`/`tfai_svc` (`tfai.E004`); the guard runs explicitly at application load, not through `manage.py check`. It also refuses a blob store that overlaps a web-served root (`tfai.E005`, symlinks resolved) or is missing/unwritable (`tfai.E006`); `install_local.sh` creates `TFAI_BLOB_ROOT` (default `var/blobs`). `manage.py check` fails (`tfai.E001`) if `TFAI_ALLOWED_HOSTS` contains a non-loopback host. `runserver` is Django's development server; choosing a production WSGI server is outside DEV-06A.

Flows: sign in → **New company** (needs an entitlement; the user becomes its Owner) → company page. There are no invitations or membership changes (FSD 1.0 FU-35).

## 5. Tests (actual PostgreSQL; dedicated disposable test cluster only)

The test harness is destructive. It acts only when **all** of these hold, checked before any DROP/CREATE/ALTER, and no flag can disable the checks (C-04, S01R-04; `ops/test_cluster_guard.sh`):

| Check | Requirement | Refusal |
|---|---|---|
| Database name | `tfai_test_*` | `E-HARNESS-NAME` |
| Endpoint | the superuser URL is exactly `postgresql://USER:PASSWORD@HOST:PORT/postgres` (explicit port; canonical maintenance database `postgres`, because advisory locks are per-database; no query string). No libpq redirection variable (`PGHOST`, `PGHOSTADDR`, `PGPORT`, `PGDATABASE`, `PGSERVICE`, …) is set. `HOST:PORT` equal `TFAI_DB_HOST`/`TFAI_DB_PORT`, and both reach the same cluster (`system_identifier`) | `E-HARNESS-ENDPOINT` |
| Marker | the cluster carries a marker bound to **its own** `system_identifier` | `E-HARNESS-MARKER` |
| Inventory | only `postgres`/`template*`/`tfai_test_*` databases; only the bootstrap superuser, `pg_*`, `tfai_*` roles | `E-HARNESS-INVENTORY` |
| Dependencies | no product role has a dependency outside the test databases | `E-HARNESS-DEPENDENCY` |
| Single run | no other run holds the cluster: advisory lock in `postgres`, held for the whole run. Inventory and dependencies are checked under the lock, and everything is re-checked immediately before the reset; the run refuses if its own lock session no longer holds the lock | `E-HARNESS-BUSY` |

Mark a new, dedicated, empty cluster once:

```bash
export TFAI_PG_SUPER_URL='postgresql://postgres:<pw>@127.0.0.1:5432/postgres' TFAI_DB_HOST=127.0.0.1 TFAI_DB_PORT=5432
ops/mark_disposable_cluster.sh          # writes TFAI_DISPOSABLE_TEST_CLUSTER:<system_identifier>; refuses foreign databases/roles
ops/run_tests.sh -v                     # drops every tfai_test_* database and the three product roles, fresh install, pytest
ops/evidence_run.sh                     # clean tree required; evidence/runs/<RUN_ID>/ (see below)
```

`run_tests.sh` uses `tfai_test_main`, the fresh-install smoke uses `tfai_test_smoke`. Never use a cluster holding real data. Tests needing a Docker daemon carry the `env_optional` marker and are skipped where none exists; such a skip leaves that subpredicate unexecuted, and the derived status shows PARTIAL.

`ops/evidence_run.sh` (C-06, S01R-06/07) writes one run-specific directory `evidence/runs/<RUN_ID>/`:

| File | Content |
|---|---|
| `environment.json` | run ID, commit, clean tree before and after the run, measured `SELECT version()`/`server_version_num`/port/`system_identifier`, Python/Django/psycopg versions, exit statuses |
| `collected_inventory.json`, `collect.log` | independent pre-run `--collect-only` inventory of the full test population with test-ID markers |
| `test_run.log` | with a `TFAI_RUN_ID=… COMMIT=…` banner |
| `junit.xml`, `test_results.json` | both carry the run ID and commit; the results also carry the invocation scope (must be FULL), the collected node IDs and the runtime-connection measurement including the cluster identity |
| `fresh_install_smoke.log` | `RUN_ID=`/`COMMIT=`/`TARGET database=… system_identifier=…` lines, ends with `SMOKE_OK` |
| `run_validation.json` | the validator's summary of an accepted run |
| `TFAI_TEST_MVP_0.3_builder_derived.csv`, `TFAI_RTM_MVP_0.3_builder_derived.csv` | derived TEST/RTM 0.3 builder status |

`tools/validate_run.py` reconciles the independent inventory, collected IDs and markers, results, JUnit cases and suite totals (per-case outcome in both directions), and the log summary, one-to-one. It refuses:

- stale, foreign, missing or truncated inputs;
- failed tests, teardown errors or undeclared skips;
- a server version other than PostgreSQL 17, or a target that differs from the measured one;
- a dirty or changed tree.

`tools/derive_test_status.py` derives only from a validated run whose commit equals HEAD. It requires a validated builder coverage declaration (`tests/coverage_declarations.csv`: FULL or PARTIAL, with `Expected_Cases` listing the test functions that cover the ID) for every executed ID. It gives PASS only when the declaration is FULL and every expected case passed in this run. It never changes the approved stimulus or oracle text. The alpha gate counts only PASS rows evidenced by this run's commit. This is **builder** evidence; independent runs (CP-03/CP-05) are recorded only on `qa/sprint-NN`.

Concurrency between account and membership changes, and source identity assignment (L0), follows one lock protocol: `docs/design/TFAI_C01_Lock_Protocol.md`.

H-2 (DEV-06G I-1 to I-5): originals are kept in the Owner's Google Drive, never in this runtime; a source is a candidate until the Owner-run verifier proves its bytes (`docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md`). There is no blob store. The verifier, sweep, recovery and folder registration are Operator commands run on the Owner's computer with read-only Drive access; the export to Drive adds a separate writer credential limited to `drive.file`. The Worker is bound to its database (instance, tool-catalogue digest, schema head, deployment epoch: `manage.py tfai_contract`); Google identities are bound by the Owner (`tfai_identity_bind`) (`docs/runbook/TFAI_Runbook.md` §8.1); the tests use a synthetic Drive (`tests/fake_drive.py`) and never reach Google. An instance takes real evidence only after the Owner's compliance decision, recovery drill and real-data admission (`tfai_compliance_decide`, `tfai_drill`, `tfai_deployment_record`, `tfai_real_data_admit`; runbook §8.3); before that it is `SYNTHETIC` and ordinary companies refuse new evidence. The test databases are switched to `REAL` by the test fixtures only. The Worker also serves the Owner's web approval page at `/app/` (runbook §8.3). Size limit of an original: 20 MiB (verifier); `TFAI_UPLOAD_MAX_BYTES` (default 20 MiB) remains the runtime setting.

## 6. Docker Compose (defined, NOT_EXECUTED in Sprint 01)

`compose.yaml` publishes PostgreSQL and the app on `127.0.0.1` only. It was not executed because the development workspace could not reach Docker Hub (see `evidence/ENVIRONMENT.md`). Pin image digests at first execution. The build context is deny-all (`.dockerignore`) with an allowlist of `requirements.lock`, `manage.py`, `tenancy` and `tfai_site`, and the Dockerfile copies only those paths, so local env files, Git metadata and evidence never enter an image (S01R-03). Environment split (C-03): `app` receives `.env.app` only; Operator commands run in the one-off `operator` service (profile `operator`, no published ports) with `.env.app` + `.env.operator`, e.g. `docker compose --profile operator run --rm operator python manage.py migrate --database operator`; `.env` holds only `TFAI_PG_SUPER_PASSWORD` for Compose interpolation (from `.env.db.example`). After `docker compose up -d db`, run `ops/install_local.sh` with `TFAI_PG_SUPER_URL=postgresql://postgres:$TFAI_PG_SUPER_PASSWORD@127.0.0.1:55432/postgres` and `TFAI_DB_PORT=55432`.

## Layout

```
tfai_site/            Django project (settings, urls, wsgi)
tenancy/              B-01..B-03 app: models, middleware, authority matrix, services, views, Operator commands
tenancy/sql/          B-02 RLS and B-03 SECURITY DEFINER SQL (applied by migrations 0003 and 0005)
tenancy/migrations/   Django migrations (0001 B-01, 0002/0003 B-02, 0004/0005 B-03, later corrections)
core/                 B-04 money (minor units), currency table, canonical hashing
sources/              B-04 source upload, identity, extraction, scans, transitions, download; sql/ RLS and triggers
exceptions/           B-08 exception register, resolution, history view; sql/ RLS and transition trigger
ops/db/00_roles.sql   One-time role and database creation (superuser)
ops/*.sh              install, test, evidence scripts
tests/                pytest suite (PostgreSQL only) and synthetic fixtures (FX-M01)
tools/                TEST/RTM status derivation from actual results
docs/                 FSD/RTM/TEST 0.2, correction contract, 0.1 baseline copies, sprint records
evidence/             Executed test evidence for the tested commit
```
