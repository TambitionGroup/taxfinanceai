# TaxFinanceAI — MVP (DEV-06A Sprint 01: B-01 to B-03)

PRIVATE. Synthetic data only. Local Git only. Not for production, public release or real client data.

This repository implements, under authorization TFAI-DEC-MVP-DEV-06A / 1.0:

- **B-01** Django 5.2 LTS scaffold, hash-pinned dependencies, Docker Compose definition, loopback-only binding, Operator CLI bootstrap, Django admin absent.
- **B-02** PostgreSQL roles, FORCE row-level security with non-recursive policies, validated transaction-local tenant context, request middleware.
- **B-03** Company creation (installation entitlements), memberships, one-use invitations, first Owner, last-Owner protection.

Design: `docs/TFAI_FSD_MVP_0.2_Candidate.md` (§2, §3, §3A, FC-01) and `docs/TFAI_F01_F02_Correction_Contract.md`.
Test status: `docs/TFAI_TEST_MVP_0.2_Candidate.csv`, evidence in `evidence/`.

## Stack (pinned)

| Component | Version |
|---|---|
| Python | 3.12 (tested 3.12.3) |
| Django | 5.2.19 (LTS) |
| psycopg | 3.3.9 (binary) |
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
.venv/bin/python manage.py tfai_provision_user --email cpa@synthetic.invalid --password-file /tmp/cpa.pw
.venv/bin/python manage.py tfai_entitlement --email first@synthetic.invalid --grant COMPANY_CREATE
.venv/bin/python manage.py tfai_entitlement --email cpa@synthetic.invalid --grant CPA_CLIENT_CREATE
```

There is no self-registration, no web Operator account and no Django admin.

## 4. Run (loopback only)

```bash
export TFAI_DB_USER=tfai_app            # the web process must NOT receive TFAI_OPERATOR_DB_* variables
unset TFAI_OPERATOR_DB_USER TFAI_OPERATOR_DB_PASSWORD
.venv/bin/python manage.py runserver 127.0.0.1:8000
```

The WSGI application and `runserver` refuse to start (C-03) if operator variables are present (`tfai.E003`) or the runtime role is superuser, BYPASSRLS, owns objects or is/inherits `tfai_migrator`/`tfai_svc` (`tfai.E004`); the guard runs explicitly at application load, not through `manage.py check`. `manage.py check` fails (`tfai.E001`) if `TFAI_ALLOWED_HOSTS` contains a non-loopback host. `runserver` is Django's development server; choosing a production WSGI server is outside DEV-06A.

Flows: sign in → **New company** (needs an entitlement) → company page → invite members (Owner) → the invitee signs in with the provisioned account named in the invitation → **Accept an invitation** with the token (shown once to the inviter; deliver it out of band).

## 5. Tests (actual PostgreSQL; disposable test cluster only)

The test harness is destructive and acts only on a **dedicated, disposable PostgreSQL cluster that carries the marker** and on databases named `tfai_test_*`; both are checked before any DROP/CREATE/ALTER and no flag can disable the checks (C-04, FC-10.11). Mark a new, empty cluster once:

```bash
export TFAI_PG_SUPER_URL='postgresql://postgres:<pw>@127.0.0.1:5432/postgres' TFAI_DB_PORT=5432
ops/mark_disposable_cluster.sh          # refuses a cluster holding any database other than postgres/template*/tfai_test_*
ops/run_tests.sh -v                     # drops every tfai_test_* database and the three product roles, fresh install, pytest
ops/evidence_run.sh                     # clean tree required; evidence/runs/<RUN_ID>/ (see below)
```

`run_tests.sh` uses `tfai_test_main`, the fresh-install smoke uses `tfai_test_smoke`. Never point `TFAI_PG_SUPER_URL` at a cluster holding real data: `DROP ROLE` refuses if a product role still owns objects elsewhere, but the harness is not designed for shared clusters.

`ops/evidence_run.sh` (C-06) writes one run-specific directory `evidence/runs/<RUN_ID>/`: `environment.json` (run ID, commit, clean-tree flag, measured `SELECT version()`, Python/Django/psycopg versions, exit statuses), `test_run.log`, `junit.xml` and `test_results.json` (both carrying the run ID), `fresh_install_smoke.log` (`RUN_ID=` line, `SMOKE_OK`), `run_validation.json`, and the derived `TFAI_TEST_MVP_0.3_builder_derived.csv` / `TFAI_RTM_MVP_0.3_builder_derived.csv`. `tools/validate_run.py` refuses missing, stale or foreign inputs, any failed/errored test or teardown, a failed or foreign smoke log and a dirty tree; `tools/derive_test_status.py` derives only from a validated run whose commit equals the repository HEAD. These are **builder** evidence; independent runs (CP-03/CP-05) are recorded only on `qa/sprint-NN`.

## 6. Docker Compose (defined, NOT_EXECUTED in Sprint 01)

`compose.yaml` publishes PostgreSQL and the app on `127.0.0.1` only. It was not executed because the development workspace could not reach Docker Hub (see `evidence/ENVIRONMENT.md`). Pin image digests at first execution. Environment split (C-03): `app` receives `.env.app` only; Operator commands run in the one-off `operator` service (profile `operator`, no published ports) with `.env.app` + `.env.operator`, e.g. `docker compose --profile operator run --rm operator python manage.py migrate --database operator`; `.env` holds only `TFAI_PG_SUPER_PASSWORD` for Compose interpolation (from `.env.db.example`). After `docker compose up -d db`, run `ops/install_local.sh` with `TFAI_PG_SUPER_URL=postgresql://postgres:$TFAI_PG_SUPER_PASSWORD@127.0.0.1:55432/postgres` and `TFAI_DB_PORT=55432`.

## Layout

```
tfai_site/            Django project (settings, urls, wsgi)
tenancy/              B-01..B-03 app: models, middleware, authority matrix, services, views, Operator commands
tenancy/sql/          B-02 RLS and B-03 SECURITY DEFINER SQL (applied by migrations 0003 and 0005)
tenancy/migrations/   Django migrations (0001 B-01, 0002/0003 B-02, 0004/0005 B-03)
ops/db/00_roles.sql   One-time role and database creation (superuser)
ops/*.sh              install, test, evidence scripts
tests/                pytest suite (PostgreSQL only) and synthetic fixtures (FX-M01)
tools/                TEST/RTM status derivation from actual results
docs/                 FSD/RTM/TEST 0.2, correction contract, 0.1 baseline copies, sprint records
evidence/             Executed test evidence for the tested commit
```
