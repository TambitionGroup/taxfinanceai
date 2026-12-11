# TFAI Architecture Delta H-1 — Serverless MCP deployment (Balnexa pattern)

| Field | Value |
|---|---|
| Status | APPROVED by the Product Owner (2026-11-26, see `governance/decisions/TFAI-DEC-MVP-ARCH-H1.md`); independent ChatGPT review: blocking findings only |
| Replaces | Architecture MVP 0.2 runtime tier (Django web process + Docker Compose host). Data model, tenancy contract, roles, Owner confirmation and evidence rules are unchanged unless stated |
| Reference | `walter-luo/balnexa` (Apache-2.0, same owner): `apps/worker` (MCP, OAuth, Neon driver, R2 presign), `db/migrations`, `deploy/owner_deploy.mjs` |

## 1. Target runtime

| Tier | Component | Notes |
|---|---|---|
| Interface | Claude (and other MCP hosts) through a connector; Claude reads PDFs/receipts and submits structured drafts | AI-first; no server-side PDF parser in production |
| API | Cloudflare Worker `taxfinanceai`: MCP endpoint, OAuth (Google sign-in), tool catalogue, R2 presigned upload/download | Thin: one SQL call per tool; no business rules in the Worker |
| Logic + data | Neon PostgreSQL 17: schema, RLS, triggers, and **all business rules as PL/pgSQL functions** | Same tenancy contract: per-call transaction-local `app.user_id` / `app.company_id`, runtime role `tfai_app`, FORCE RLS |
| Files | Cloudflare R2 bucket, key `<company_id>/<sha[0:2]>/<sha>`; SHA-256 and size registered in `tfai_source_blob` | Originals immutable; downloads by short-lived presigned URL after an authorized tool call |
| Operations | Owner runs one deploy command (wrangler login in the browser); migrations applied by a script; Neon branch/PITR plus an `age`-encrypted export for backup | No server to operate |

## 2. Call contract

`select tfai_api.call(tool text, cred jsonb, input jsonb)` executed by the Worker as `tfai_app` in one transaction:

1. `cred` = `{user_id, connection_id, company_id?}` from the Worker's verified OAuth session (the Worker is the only holder of the `tfai_app` credential: the same "database trusts the application-set context" boundary as C-07).
2. `tfai_api.call` checks the connection is active and bound to that user, sets the transaction-local context, and dispatches to `tfai_tool_<name>(input)` (SECURITY INVOKER, so RLS applies as today).
3. Refusals return `{ok:false, code:"E-…"}` and write the DENY audit event; successes return `{ok:true, …}`. Every tool is listed in `tfai_tool_catalog` (route/command inventory, T05-09).

## 3. Roles in production (Owner decision)

A company Owner (the client), or one CPA serving several client companies. No employee accounts: the `USER` role stays in the schema (BRS three-role enum) but is not offered by any production tool.

## 4. What carries over from B-01…B-08

| Carries over unchanged | Moves | Dropped from production |
|---|---|---|
| All tables, constraints, RLS policies, triggers and SECURITY DEFINER tenancy functions; test suite style (pytest + psycopg against PostgreSQL 17) | Python service logic (sources, exceptions, banking…) → PL/pgSQL tool functions; file store → R2 | Django views/templates, Django auth web login, pypdf worker, Docker Compose runtime (kept only as local test harness during the transition) |

## 5. Controls kept (Owner direction, TFAI-DEC-MVP-DEV-06C §2)

Company isolation (RLS) · authentication (OAuth) and the Owner/CPA roles · Owner confirmation of consequential financial actions · append-only audit · backup/recovery · no automatic external financial actions. Defence in depth (triggers, column grants, CAS) only on financially critical tables.

## 6. Cost

Neon free plan, Cloudflare Workers and R2 free tiers are expected to cover a single Owner/CPA instance (CAD 0). Confirm before go-live: Workers CPU time for hashing a 20 MiB upload may need the Workers paid plan; if so, the Owner decides.

## 7. Two-week plan (revised)

| Days | Work |
|---|---|
| 1 | Baseline SQL migrations from the current schema; `tfai_api.call` + tool catalogue + DENY audit; port sources/exceptions services to tool functions; tests switched to SQL tools |
| 2–4 | B-05 banking, B-06 proposals + Owner confirmation, B-07 ledger readback — as tool functions with tests |
| 5 | Worker from the Balnexa skeleton: OAuth, MCP, R2 presign, catalogue → tools; local test against PostgreSQL |
| 6 | B-10 AI skills (Claude-side skill files + MockA/MockB guard in DB), B-11 tool inventory, B-11A maintenance mode |
| 7–8 | B-12 CPA multi-company, B-13/B-14 workpapers/checklist, B-15 invoice delivery evidence, B-18 settings, B-19 backup/restore, B-20 export |
| 9 | Owner deploy to a synthetic Neon project + Worker (Owner runs the command); end-to-end check through Claude |
| 10 | Consolidated ChatGPT review (blocking only), corrections, go-live decision (real data) by the Owner |

## 8. Go-live predicates from TFAI-MVP-REV-CHATGPT-010 (must be demonstrated before real data)

1. **Authorization / Owner gate.** `tfai_api_call` validates the OAuth-derived active connection and current membership/role on every call; no caller-supplied actor or tenant authority; no unrestricted dispatch. OAuth sign-in alone is not approval of an AI-originated financial action: Owner confirmation binds the exact action, version and evidence, and stale results are rejected. Tests: revoked and cross-company sessions, unauthorized tools, stale approval.
2. **Financial evidence integrity.** The Worker verifies the actual bytes, SHA-256 and size of an uploaded R2 object before `source_register` (a client hash or a successful PUT is not verification); registered objects cannot be overwritten; private keys derived from the validated company; short-lived object-specific download links only. Restore reconciles database and R2 objects (Neon PITR alone is not a complete backup).
3. FC-02.03 delivery is now a presigned link (H-1); record in traceability at the next baseline update. Free-tier sufficiency to be verified.

Also carried: `tfai_is_active_member` stays internal (no foreign-company membership lookup tool); B08-04 accepted (member raise in OWNER_PENDING limited to same-company subject, catalogue risk, note, audit).
