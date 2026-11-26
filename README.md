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

`install_local.sh` refuses to run against an existing database of the same name (fresh install only).

## 3. Operator bootstrap and synthetic identities (CLI only)

Operator commands connect as `tfai_migrator` through the `operator` alias and refuse any other role.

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

`manage.py check` fails (`tfai.E001`) if `TFAI_ALLOWED_HOSTS` contains a non-loopback host. `runserver` is Django's development server; choosing a production WSGI server is outside DEV-06A.

Flows: sign in → **New company** (needs an entitlement) → company page → invite members (Owner) → the invitee signs in with the provisioned account named in the invitation → **Accept an invitation** with the token (shown once to the inviter; deliver it out of band).

## 5. Tests (actual PostgreSQL; destructive to the `tfai_test` database only)

```bash
export TFAI_PG_SUPER_URL='postgresql://postgres:<pw>@127.0.0.1:5432/postgres' TFAI_DB_PORT=5432
ops/run_tests.sh -v                     # drops/recreates tfai_test, random role passwords, migrate, pytest
ops/evidence_run.sh evidence            # clean tree required; logs, JUnit, per-test-ID JSON, derived TEST/RTM
```

Note: role passwords are cluster-wide; `run_tests.sh` resets them on every run. Use a dedicated PostgreSQL cluster for development.

## 6. Docker Compose (defined, NOT_EXECUTED in Sprint 01)

`compose.yaml` publishes PostgreSQL and the app on `127.0.0.1` only. It was not executed because the development workspace could not reach Docker Hub (see `evidence/ENVIRONMENT.md`). Pin image digests at first execution. After `docker compose up -d db`, run `ops/install_local.sh` with `TFAI_PG_SUPER_URL=postgresql://postgres:$TFAI_PG_SUPER_PASSWORD@127.0.0.1:55432/postgres` and `TFAI_DB_PORT=55432`.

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
