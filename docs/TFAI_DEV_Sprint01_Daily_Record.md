# TFAI DEV-06A Sprint 01 — Daily development record

PRIVATE. Builder record by Claude; not independent evidence.

## 2026-11-25 (America/Toronto)

**Authorization verified.** TFAI-DEC-MVP-DEV-06A / 1.0. All four bound hashes matched before any work:
Scope Reset 0.2 ZIP `54e3021e…d55d2`, Functional Package 0.1 ZIP `274d84d8…2a53`, REV-CHATGPT-001 `39d617ef…c0b6`, Approved BRS Review-08 `82bf7bb4…14a9`. Inner manifests verified (13/13 and 6/6). FSD/RTM/TEST 0.1 hashes equal those cited in REV-CHATGPT-001.

**Environment.** Python 3.12.3; Django 5.2.19 and psycopg 3.3.9 hash-locked. Docker Hub and the PGDG apt repository were refused by the workspace allowlist; PostgreSQL 17.12 server binaries were obtained from the npm registry (provenance and limitation in `evidence/ENVIRONMENT.md`). No mandatory test environment was unavailable, so no stop condition was triggered; the provenance limitation is disclosed for independent re-verification.

**Work, in order (local Git):**

| Commit | Content |
|---|---|
| `3bec1d0` | F-01/F-02 correction contract written **before** tenancy code; dependency locks. |
| `1423be6` | B-01 scaffold, bootstrap, admin guard, loopback check. 9 tests pass. |
| `c6da8a2` | B-02 roles, FORCE RLS, validated context, middleware. Isolation tests first. 28 tests pass. |
| `b589272` | B-03 entitlements, invitations, first Owner, last-Owner lock and backstop. 58 tests pass. |
| `d20d2f3` | DEV-D02 fix (migration 0006), fresh-install smoke, FSD 0.2, derivation tooling, sprint records. |
| `14cce82` | Open items OUT-09/OUT-10. **Tested commit** (59/59 pass, smoke OK). |
| `ad87098` | Evidence and derived TEST/RTM 0.2 (no code change). |
| next | Status report; packaging. |

**Defects found and fixed during development:** DEV-D01 (deferred backstop trigger evaluated under caller RLS at COMMIT), DEV-D02 (runtime role could not read `django_migrations`, so `runserver` failed on a fresh install). Details in `TFAI_DEV_Sprint01_Defects.md`.

**Scope kept.** Nothing from B-04 to B-22 implemented. Sub-assertions that need those modules are BLOCKED, not simulated. No remote push, merge, publication, paid service, live AI call or real data. CAD 0.

**Not done today / carried:** Compose path not executed (registry unreachable). Independent review by ChatGPT pending.
