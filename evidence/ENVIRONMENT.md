# Sprint 01 development and test environment

Recorded 2026-11-25 (America/Toronto). Facts observed in the development workspace; not a production environment.

| Item | Value | How obtained |
|---|---|---|
| OS | Ubuntu 24.04.5 LTS, x86_64 (cloud development workspace) | `/etc/os-release` |
| Python | 3.12.3 (`/usr/bin/python3.12`) | OS package |
| Dependencies | Django 5.2.19, psycopg 3.3.9 (+ psycopg-binary), asgiref 3.13.0, sqlparse 0.6.1, typing-extensions 4.16.0; pytest 9.2.0 (dev) | PyPI, installed with `--require-hashes` from the lock files |
| PostgreSQL server | **17.12** (`PostgreSQL 17.12 on x86_64-pc-linux-gnu, compiled by gcc (Ubuntu 7.5.0-3ubuntu1~18.04) 7.5.0, 64-bit`) | See below |
| psql client | 16 (OS package) | Client only; server is 17.12 |
| Listen address | 127.0.0.1:55432, scram-sha-256 auth, UTF8, `C.UTF-8` | `initdb`/`pg_ctl` options |

## PostgreSQL 17 provenance (limitation)

The workspace network allowlist refused Docker Hub (`registry-1.docker.io`) and the PostgreSQL apt repository (`apt.postgresql.org`), and the OS provides only PostgreSQL 16. PostgreSQL **17.12** server binaries were therefore taken from the npm registry package `@embedded-postgres/linux-x64@17.12.0-beta.19` (repackaged upstream PostgreSQL binaries used by the `embedded-postgres` project; the `beta` suffix is the wrapper's version, the server reports 17.12).

- Package tarball SHA-256: `f9d4f8a45653a6cbebc1f988fcb0f07861723ce76908121bb5ad619ec7269ec9`
- Binaries used: `initdb`, `pg_ctl`, `postgres` from the package's `native/bin`, run as the OS `postgres` account with a data directory in the workspace.

These are not the official PGDG packages. The RLS, policy, SECURITY DEFINER, constraint-trigger and locking behaviour exercised by the tests is core server functionality, but ChatGPT's independent verification should re-run `ops/run_tests.sh` against an official PostgreSQL 17 build (for example the `postgres:17` image via `compose.yaml`).

Commands used (abridged):

```bash
npm pack @embedded-postgres/linux-x64@17.12.0-beta.19
tar -xzf embedded-postgres-linux-x64-17.12.0-beta.19.tgz          # then rehydrate native/pg-symlinks.json
su postgres -c "native/bin/initdb -D <data> -U postgres --auth=scram-sha-256 --pwfile=<pw> -E UTF8 --locale=C.UTF-8"
su postgres -c "native/bin/pg_ctl -D <data> -o '-p 55432 -c listen_addresses=127.0.0.1' -l <log> start"
```

## Docker

The Docker CLI and daemon exist in the workspace, but image pulls from Docker Hub are refused by the allowlist. `Dockerfile` and `compose.yaml` are therefore defined but **NOT_EXECUTED** (T12-01.2).

## Cost and data

CAD 0 additional cost. No paid API, no live AI call, no remote Git operation, no real data. All identities use the reserved `synthetic.invalid` domain.
