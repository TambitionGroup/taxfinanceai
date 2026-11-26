# TFAI — F-01 / F-02 Correction Contract (B-02 / B-03)

| Field | Value |
|---|---|
| ID | TFAI-MVP-CORR-F01-F02 / 0.1 |
| Author | Claude (builder). Not independently reviewed. |
| Date | 2026-11-25 (America/Toronto) |
| Status | Version 0.1 committed before B-02/B-03 code (`3bec1d0`). Version 0.2 (this text) aligns §3–§4 with the implementation and lists the deltas in §10. Implemented and tested in DEV-06A Sprint 01; subject to ChatGPT independent review. |
| Corrects | TFAI-MVP-REV-CHATGPT-001 F-01 and F-02 against FSD MVP 0.1 §2, §3, FC-01.01 to FC-01.09 |
| Authority | TFAI-DEC-MVP-DEV-06A / 1.0, §3 ("Before B-02/B-03 coding, document the exact F-01/F-02 correction contract") |
| Scope | B-01 to B-03 only. F-03 to F-08 remain OPEN for later slices. |

This contract was written before the B-02/B-03 code. It replaces FSD 0.1 §3 "Tenant isolation implementation" and the account-creation and authority rows of §2 and FC-01. The consolidated FSD 0.2 candidate (§3A) carries the same text.

## 1. Defects being corrected

| Finding | Defect in FSD 0.1 | Correction |
|---|---|---|
| F-01a | The `membership` policy tests for active membership in `membership` itself: literal self-reference recursion. | Own-membership SELECT is keyed on `user_id = current user` only. Company context is validated by a SECURITY DEFINER function running as a role whose policy does not reference the function (§3). No policy reads the table it protects through the caller's own policy. |
| F-01b | "SECURITY DEFINER" was treated as a bypass, but FORCE RLS also applies to table owners. | Functions are owned by a dedicated NOLOGIN role `tfai_svc` that has explicit, narrow `TO tfai_svc` policies and grants. Nothing has BYPASSRLS. |
| F-01c | Company creation and first acceptance relied on a pre-existing Owner. | Creation is a dedicated function gated by an installation-level entitlement (F-02). First-Owner acceptance is a dedicated function gated by the invitation, not by Owner authority. |
| F-01d | No defined grants, function owner or `search_path`. | §2–§4 below. Every function: `SECURITY DEFINER`, `SET search_path = pg_catalog, pg_temp`, schema-qualified references, `REVOKE ALL ... FROM PUBLIC`, `GRANT EXECUTE ... TO tfai_app` only. |
| F-02a | FC-01.03/04 said "Authenticated user", contradicting the BRS matrix (User: no company creation; CPA: OWNER_PENDING only). | Installation-level creation entitlement, granted only by the Operator CLI, separate from the three tenant roles (§5). |
| F-02b | §2 said an account is created at acceptance, while FC-01.05 requires an authenticated account. | MVP uses the **pre-provisioned account path only**. Accounts are created only by the Operator CLI. Acceptance never creates an account. No email-verification claim is made. R-MVP-09 remains a live-use blocker. |
| F-02c | Pending-workspace restrictions were stated but not enforced. | Authority matrix module enforces OWNER_PENDING as draft-preparation only; membership administration and invitations other than the first-Owner invitation are refused by the database functions. |

## 2. Database roles

| Role | Attributes | Purpose |
|---|---|---|
| `tfai_migrator` | LOGIN, NOSUPERUSER, NOCREATEROLE, NOBYPASSRLS. Owns database objects. | Migrations and Operator CLI commands. Member of `tfai_svc` with `INHERIT FALSE, SET TRUE` only so it can assign function ownership. No policies on tenant tables, so the Operator sees zero tenant rows by default. Outside RLS guarantees as a trusted host identity (R-MVP-01). |
| `tfai_app` | LOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, NOBYPASSRLS, not an owner of any object. | The web runtime. |
| `tfai_svc` | NOLOGIN, NOSUPERUSER, NOBYPASSRLS. | Owns the SECURITY DEFINER functions. Only reachable by executing those functions. |

Bootstrapping the roles (`ops/db/00_roles.sql`) is the only step requiring a PostgreSQL superuser. `CREATE` on schema `public` is revoked from PUBLIC. `tfai_svc` receives `CREATE` on `public` only for the duration of each ownership reassignment inside a migration and loses it in the same migration (PostgreSQL requires the new owner to hold `CREATE` on the schema).

## 3. Tables, RLS and policies

All tables below have `ENABLE` and `FORCE ROW LEVEL SECURITY`. There is no `TO PUBLIC` policy.

Context helpers (both read only transaction-local settings, validate format and return NULL instead of raising on malformed values):

- `tfai_ctx_user_id()` — plain `STABLE` SQL function: `app.user_id` if it matches `^[0-9]{1,18}$`, else NULL.
- `tfai_ctx_company_id()` — `SECURITY DEFINER` owned by `tfai_svc`: returns `app.company_id` **only if** it is a well-formed UUID **and** the context user has an `ACTIVE` membership in it; else NULL. Missing, malformed, forged or revoked context therefore yields NULL and every comparison is false.
- `tfai_ctx_role()` — `SECURITY DEFINER` owned by `tfai_svc`: the active role of the context user in the validated context company, else NULL.

Policies call helpers as scalar sub-selects, e.g. `company_id = (SELECT tfai_ctx_company_id())`, so each is evaluated once per statement.

| Table | `tfai_app` grants | `tfai_app` policies | `tfai_svc` grants / policies | `tfai_migrator` policies |
|---|---|---|---|---|
| `tfai_company` | SELECT | SELECT: `id = ctx_company` OR (`ctx_company IS NULL` AND EXISTS own ACTIVE membership row) | SELECT, INSERT, UPDATE; ALL `USING (true)` | none |
| `tfai_membership` | SELECT | SELECT: `company_id = ctx_company` OR (`ctx_company IS NULL` AND `user_id = ctx_user`) (**non-recursive**: `ctx_company` is computed by a `tfai_svc` function whose own policy is `USING (true)`; the caller's policy is never re-entered) | SELECT, INSERT, UPDATE; ALL `USING (true)` | none |
| `tfai_invitation` | SELECT on non-secret columns (not `token_sha256`) | SELECT: `company_id = ctx_company` AND (`ctx_role = 'OWNER'` OR `created_by = ctx_user`) | SELECT, INSERT, UPDATE; ALL `USING (true)` | none |
| `tfai_entitlement` | SELECT | SELECT: `user_id = ctx_user` | SELECT; `USING (true)` | ALL `USING (true)` (Operator grants entitlements) |
| `tfai_audit_event` | SELECT, INSERT | SELECT: `company_id = ctx_company`. INSERT CHECK: `actor_kind = 'USER'` AND `actor_user_id = ctx_user` AND (`company_id IS NULL` OR `company_id = ctx_company`) | INSERT; CHECK `true` | SELECT, INSERT where `company_id IS NULL` |
| `tfai_instance` | SELECT | n/a (no RLS; singleton, no tenant data) | — | owner |

No runtime role holds INSERT, UPDATE or DELETE on company, membership, invitation or entitlement. `tfai_audit_event` additionally has a trigger that rejects UPDATE, DELETE and TRUNCATE for every role.

Django framework tables (`auth_user`, `django_session`, …) are not tenant tables and have no RLS. `tfai_app` gets SELECT on `auth_user`, UPDATE of `last_login` and `password` only (Django login and hasher upgrade), full DML on `django_session`, and SELECT on `django_migrations` (startup migration check, DEV-D02); **no INSERT on `auth_user`** (no self-registration at the database level). A CHECK constraint on `auth_user` forbids `is_staff` and `is_superuser`.

## 4. SECURITY DEFINER functions (owner `tfai_svc`, EXECUTE to `tfai_app` only)

All take the actor from `tfai_ctx_user_id()` via `tfai_require_actor()` (also requires `auth_user.is_active`); none accepts an actor parameter. Shared helpers `tfai_require_actor`, `tfai_norm_email`, `tfai_check_invite_args` and `tfai_audit` are owned by `tfai_svc` and not executable by `tfai_app`. All raise `SQLSTATE 'TFA01'` with the error code as message.

| Function | Authority check inside the function | Effect |
|---|---|---|
| `tfai_create_company(p_legal_name)` | Actor has entitlement `COMPANY_CREATE` | Company `ACTIVE`; actor `OWNER`; audit. |
| `tfai_create_client_company(p_legal_name, p_owner_email, p_token_sha256, p_ttl_hours)` | Actor has entitlement `CPA_CLIENT_CREATE`; email is not the actor's own | Company `OWNER_PENDING`; actor `CPA`; one first-Owner invitation (role `OWNER`); audit. |
| `tfai_invite_member(p_company_id, p_email, p_role, p_token_sha256, p_ttl_hours)` | `p_company_id = tfai_ctx_company_id()`; company row locked; actor ACTIVE `OWNER`; company `ACTIVE`; role ∈ {OWNER, USER, CPA} | Invitation; audit. |
| `tfai_accept_invitation(p_token_sha256)` | Invitation row locked; unconsumed; unexpired; actor email equals `intended_email` (case-insensitive); company row locked; actor has no ACTIVE membership in the company; inviter still an ACTIVE member (FIRST_OWNER, company still `OWNER_PENDING`) or still an ACTIVE Owner (MEMBER, company `ACTIVE`) | Membership `identity_assurance = INVITE_TOKEN_ONLY`; first Owner turns `OWNER_PENDING` → `ACTIVE`; invitation consumed; audit. |
| `tfai_change_membership(p_company_id, p_membership_id, p_action, p_new_role)` | `p_company_id = tfai_ctx_company_id()`; **company row locked `FOR UPDATE` before any check**; actor ACTIVE `OWNER` re-read after the lock; company `ACTIVE`; target in same company and ACTIVE; `CHANGE_ROLE` on self → `E-AUTH-SELF-ROLE`; result leaves ≥ 1 ACTIVE Owner else `E-AUTH-LAST-OWNER` | `REVOKE` or `CHANGE_ROLE`; audit. |

Backstop: deferred constraint triggers on `tfai_membership` and `tfai_company` reject any committed state where an `ACTIVE` company has no ACTIVE Owner. The trigger function is SECURITY DEFINER (owner `tfai_svc`) because a deferred trigger runs at COMMIT as the session user, whose RLS view is partial (DEV-D01). The company-row lock is the primary concurrency control; under READ COMMITTED each statement after the lock sees the committed state, so two Owners revoking each other concurrently cannot both succeed.

## 5. Installation-level entitlements (F-02)

`tfai_entitlement(user_id, kind)` with `kind ∈ {COMPANY_CREATE, CPA_CLIENT_CREATE}`. Granted and revoked only by the Operator CLI (`tfai_entitlement --email ... --grant|--revoke KIND`), each with an `OPERATOR` audit event. It is not a tenant role, confers no access to any company, and cannot be self-granted (no runtime write path). The three tenant roles remain exactly `OWNER`, `USER`, `CPA`.

Mapping to the BRS-MVP authority matrix row "Create company": Owner Yes → `COMPANY_CREATE`; CPA OWNER_PENDING only → `CPA_CLIENT_CREATE`; User No → no entitlement.

## 6. Accounts and Operator

- No self-registration route; `tfai_app` cannot INSERT into `auth_user`.
- Accounts are created only by the Operator CLI (`tfai_bootstrap` for the first user, `tfai_provision_user` afterwards). In this sprint every account is synthetic.
- The Operator is a CLI identity with no `auth_user` row. Django admin is not installed and has no route.
- Invitation acceptance requires an already-provisioned, signed-in account whose email equals `intended_email`. The product does **not** verify that the email belongs to the person; it records `INVITE_TOKEN_ONLY`. R-MVP-09 stays open as a live-use blocker.
- Tokens: 256-bit `secrets.token_urlsafe(32)`, shown once; only SHA-256 is stored; default TTL 168 h, bounded 1–720 h.

## 7. Request context (FC-01.08)

Middleware, per request: open a transaction; if authenticated, `set_config('app.user_id', <id>, true)`; for routes carrying `company_id`, read the actor's own ACTIVE membership, and if absent return the same 404 for "not a member" and "does not exist" and append a `DENY` audit event (company NULL); else `set_config('app.company_id', <uuid>, true)`. Both settings are transaction-local and vanish at commit/rollback, so a persistent connection never carries context into the next request.

## 8. Pending workspace (OWNER_PENDING)

Permitted: draft-preparation actions only (import sources, edit draft, draft export, propose a settings change — D9). Refused: confirmation/rejection, Skill activation, quarantine release, posting attestation, invoice send, full export, membership administration, invitations other than the first-Owner invitation created with the company. Proposal and other module routes do not exist yet; the matrix is enforced by `tenancy.authority` and will be called by B-04+ routes.

## 9. Assertions to execute (added to TEST as T01-14 to T01-22)

| ID | Assertion |
|---|---|
| T01-14 | Clean install catalog: roles have the attributes in §2; every `tfai_` tenant table has RLS enabled and forced; no policy targets PUBLIC; every SECURITY DEFINER function is owned by `tfai_svc`, has `search_path=pg_catalog, pg_temp` and no PUBLIC EXECUTE; `tfai_app` owns nothing. |
| T01-15 | Direct runtime INSERT/UPDATE/DELETE on company, membership, invitation, entitlement, and UPDATE/DELETE on audit, are refused. |
| T01-16 | User without entitlement cannot create a company; CPA entitlement cannot create an ACTIVE company; entitlement cannot be self-granted. |
| T01-17 | First company: entitled user creates ACTIVE company and is its sole Owner. |
| T01-18 | Owner lists all members; User/CPA list but cannot manage; non-member sees none. |
| T01-19 | Unauthorized function calls: wrong company context, non-Owner, revoked Owner, malformed context, role without EXECUTE. |
| T01-20 | Concurrent mutual revocation by the only two Owners: exactly one succeeds; ≥ 1 ACTIVE Owner remains. |
| T01-21 | Pending workspace guard: confirmation, activation, attestation, invite and membership change refused in OWNER_PENDING; draft preparation permitted. |
| T01-22 | Malformed or forged `app.user_id` / `app.company_id` (non-numeric, non-UUID, non-member UUID) yields 0 rows and no cast error. |
| T01-23 | Localhost binding: system check rejects non-loopback `ALLOWED_HOSTS`; Compose publishes on 127.0.0.1 only. |

## 10. As-implemented deltas (0.2, after B-02/B-03 coding)

| # | Delta from 0.1 | Reason |
|---|---|---|
| D1 | Inside a validated company context the caller sees only that company's `membership`/`company` rows, not its own memberships elsewhere. | Stricter isolation; T01-01 then holds for every table without exception. |
| D2 | Last-Owner backstop trigger is SECURITY DEFINER and also fires on `tfai_company`. | DEV-D01 found by T01 fixtures: invoker-rights deferred trigger saw a partial RLS view at COMMIT. |
| D3 | `tfai_svc` holds `CREATE` on `public` only transiently during ownership reassignment. | PostgreSQL ALTER OWNER requirement; asserted absent afterwards by T01-14. |
| D4 | `tfai_require_actor()` also requires `auth_user.is_active`. | Deactivated accounts cannot act through functions. |
| D5 | `E-INV-SELF`: a CPA cannot name its own email as intended first Owner. | Closes the CPA self-acceptance path explicitly (in addition to `E-INV-MEMBER`). |
| D6 | Acceptance re-checks the inviter (CPA still a member for FIRST_OWNER; ACTIVE Owner for MEMBER). | Revoked inviters' outstanding invitations become void. |
| D7 | TTL bounded 1–720 h (default 168 h); token hash format checked in DB. | Input validation at the trust boundary. |
| D8 | Operator CLI writes instance-level `OPERATOR` audit events (bootstrap, provisioning, entitlement grant/revoke). | Traceability of the technical identity. |
| D9 | `tenancy.authority` adds `PROPOSE_SETTINGS_CHANGE` to the actions permitted in `OWNER_PENDING`. | BRS-MVP matrix lists "Propose only" for CPA/User; proposing is draft preparation. |
