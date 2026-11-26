# TaxFinanceAI — Development Sprint 01 Status Report (DEV-06A: B-01 to B-03)

| Field | Value |
|---|---|
| Date | 2026-11-25 (America/Toronto) |
| Author | Claude (builder). Self-reported; **not independent evidence.** Historical results; the tested SHA below identifies the mapped sanitized counterpart. No post-sanitization test execution. |
| Authority | TFAI-DEC-MVP-DEV-06A / 1.0 (B-01 to B-03 only, local Git, synthetic data, CAD 0) |
| Tested commit | `14cce8253890a9924e8ad09262acf02fbf4e76e9` (no code change after it; evidence-only commits follow) |
| Repository | Local Git, branch `main`; full history in the package as a Git bundle. No remote, push or merge. |
| Status vocabulary | B-01..B-03: **Implemented, Tested** (builder). Not Deployed, not Accepted. FSD-G0 NOT_APPROVED; DEV-G0 NOT_AUTHORIZED. |

## 1. Results

Executed on PostgreSQL **17.12** (real server, no SQLite, no mocks for database security), Python 3.12.3, Django 5.2.19, psycopg 3.3.9.

| Evidence | Result |
|---|---|
| `ops/run_tests.sh` (fresh database, migrations as `tfai_migrator`, tests as `tfai_app`) | **59 passed, 0 failed**, exit status 0 |
| `ops/smoke_fresh_install.sh` (README path: new venv from hash locks, new DB, Operator bootstrap, `runserver` on 127.0.0.1, HTTP login and company creation, socket bound to 127.0.0.1 only) | **SMOKE_OK**, exit status 0 |
| TEST 0.2 (124 rows) | **23 PASS**, **5 BLOCKED**, 96 NOT_EXECUTED (other modules, not authorized) |

| Test | Status | Test | Status |
|---|---|---|---|
| T01-01 | PASS | T01-12 | PASS |
| T01-02.1 / .2 | PASS / BLOCKED (B-04, B-06, B-20) | T01-13 | PASS |
| T01-03.1 / .2 | PASS / BLOCKED (composite FK needs B-04/B-05 tables) | T01-14 catalog | PASS |
| T01-04 | PASS | T01-15 direct writes | PASS |
| T01-05 | PASS | T01-16 entitlement | PASS |
| T01-06 | BLOCKED (B-04) | T01-17 first company | PASS |
| T01-07.1 / .2 | PASS / BLOCKED (B-06) | T01-18 listing | PASS |
| T01-08.1 / .2 | PASS / BLOCKED (B-06) | T01-19 unauthorized calls | PASS |
| T01-09 | PASS | T01-20 concurrent last Owner | PASS |
| T01-10 | PASS | T01-21 pending workspace | PASS |
| T01-11 | PASS | T01-22 malformed context | PASS |
| T12-01.1 / .2 | PASS / NOT_EXECUTED (Compose) | T01-23 loopback | PASS |

Per-test detail: `evidence/test_run.log`, `evidence/junit.xml`, `evidence/test_results.json`; derivation rules in `tools/derive_test_status.py`.

## 2. F-01 / F-02 corrections

Contract written and committed **before** tenancy code (`3bec1d0`), aligned to the implementation in version 0.2 with deltas D1–D9 (`docs/TFAI_F01_F02_Correction_Contract.md` §10), and consolidated into FSD 0.2 §3A.

- **F-01:** three roles (`tfai_migrator` owner, `tfai_app` runtime, `tfai_svc` NOLOGIN function owner), none BYPASSRLS; FORCE RLS on all five tenant tables; a single validated-context primitive `tfai_ctx_company_id()` (returns the company only for an ACTIVE member) used by every policy, so no policy re-enters its own table; own-membership bootstrap separated from tenant-specific tables; all writes to company/membership/invitation through five SECURITY DEFINER functions with fixed `search_path`, no PUBLIC EXECUTE; membership changes serialized by a company-row lock (T01-20 shows the second transaction actually blocked, then failed) plus a deferred backstop.
- **F-02:** installation-level creation entitlements (`COMPANY_CREATE`, `CPA_CLIENT_CREATE`) granted only by the Operator CLI and separate from the three roles; pre-provisioned account path only (no account creation at acceptance, no self-registration, runtime cannot INSERT `auth_user`); acceptance records `INVITE_TOKEN_ONLY`; pending workspace limited to draft preparation in the authority matrix and in the database functions. R-MVP-09 stays a live-use blocker.

## 3. Findings during the sprint

- **DEV-D01** (fixed): deferred last-Owner trigger evaluated under the caller's RLS view at COMMIT and rejected valid acceptances.
- **DEV-D02** (fixed): runtime role could not read `django_migrations`; `runserver` failed on a fresh install. Unit tests passed; the smoke script caught it.
- Open items OUT-01 to OUT-10 in `docs/TFAI_DEV_Sprint01_Defects.md`. The most material for the reviewer: **OUT-01** — PostgreSQL 17.12 binaries came from the npm `embedded-postgres` package because Docker Hub and PGDG were blocked; please re-run on an official PostgreSQL 17 build. **OUT-09** — separation of Operator credentials from the web process is procedural only.

## 4. Limitations

- Compose path not executed; image digests not pinned.
- Builder-executed tests only. ChatGPT independent review and execution are required before any further authorization.
- No claim of full V1 acceptance, production readiness, adversarial SQL isolation, or identity verification of invitees.

## 5. Next proposed work packet

DEV-06B: B-04 Sources (with F-07 correction first and the first composite-key tenant tables) and B-08 audit/exception core. Proposal only: `docs/TFAI_DEV_Next_Work_Packet_Proposal.md`.
