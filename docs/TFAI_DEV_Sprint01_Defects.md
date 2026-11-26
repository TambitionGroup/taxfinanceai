# TFAI DEV-06A Sprint 01 — Defects and open items

## Fixed during development (builder-found; verify independently)

| ID | Module | Defect | Detection | Fix | Regression test |
|---|---|---|---|---|---|
| DEV-D01 | B-03 | The deferred last-Owner backstop trigger ran with invoker rights. At COMMIT it executes as the session user (`tfai_app`), whose RLS view (e.g. a USER accepting an invitation, no company context) cannot see the Owner's membership, so a valid acceptance was rejected with `E-AUTH-LAST-OWNER`. | B-03 fixture setup failed on first run. | Trigger function made SECURITY DEFINER, owner `tfai_svc` (full, fixed visibility); not directly callable. | Every invitation acceptance in `test_b03_membership.py`; `test_backstop_rejects_ownerless_active_company_at_commit`. |
| DEV-D02 | B-01 | `runserver` calls the migration check as the runtime role; `tfai_app` had no SELECT on `django_migrations`, so the server failed to start on a fresh install. Unit tests did not exercise server start. | `ops/smoke_fresh_install.sh`. | Migration 0006 grants SELECT (read-only) on `django_migrations` to `tfai_app`. | `test_runtime_role_can_run_startup_migration_check`; fresh-install smoke. |

## Outstanding (open)

| ID | Severity | Item | Owner / next step |
|---|---|---|---|
| OUT-01 | Medium (evidence) | PostgreSQL 17.12 binaries came from the npm `embedded-postgres` package, not PGDG/official images (allowlist). | ChatGPT to re-run `ops/run_tests.sh` and `ops/smoke_fresh_install.sh` on an official PostgreSQL 17 build. |
| OUT-02 | Low (evidence) | Docker Compose path (T12-01.2) NOT_EXECUTED; image digests not pinned. | Execute when registry access exists; pin digests. |
| OUT-03 | Info (scope) | Sub-assertions T01-02.2, T01-03.2, T01-06, T01-07.2, T01-08.2 BLOCKED on B-04/B-05/B-06/B-20. | Re-run in those slices; composite company keys must be added with the first parent-child tenant tables. |
| OUT-04 | Low | DENY audit for unauthenticated requests is not recorded (redirect to login only). | Decide in B-08 whether anonymous probes need audit. |
| OUT-05 | Low | `auth_user` (framework table) is readable by `tfai_app` in full (emails of all accounts). Required by Django authentication. | Accept for MVP or restrict via a view in a later slice; disclose under R-MVP-01. |
| OUT-06 | Info | Invitations cannot be cancelled before expiry (not in FC-01). Expired/unused invitations simply lapse; inviter revocation voids them. | Add `cancel` in a later slice if the Owner requests it. |
| OUT-07 | Info | `runserver` is Django's development server. | Production server choice is outside DEV-06A. |
| OUT-09 | Medium | Nothing technically prevents starting the web process with `TFAI_OPERATOR_DB_*` set (which would configure the migrator alias in the web process). Separation is procedural (README §4). | Enforce in the deployment slice (separate env files / entrypoint check). |
| OUT-10 | Low (MVP loopback) | No login throttling or lockout. | Required before any remote access (R-MVP-08). |
| OUT-08 | Info | Membership revocation does not yet cascade to proposals/tasks (FC-05.06, FC-08.06) because those modules do not exist. | B-06, B-17, B-20. |

## Review findings status

| Finding | Status after Sprint 01 |
|---|---|
| F-01 | Correction implemented and tested (T01-01…05, T01-14, 15, 17–20, 22). Pending independent review. |
| F-02 | Correction implemented and tested (T01-07.1, 08.1, 09, 16, 17, 21). R-MVP-09 remains a live-use blocker. Pending independent review. |
| F-03 – F-07 | OPEN (later slices). Not touched. |
| F-08 | Partially addressed for MVP-01: T01-04 now distinguishes own-membership bootstrap from tenant-specific tables; per-test results recorded only after execution. Remaining group-only rows OPEN. |
