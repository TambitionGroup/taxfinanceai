# TFAI-FSD-MVP 0.2 — Compact Functional Specification (Candidate)

| Field | Value |
|---|---|
| Author | Claude (lead functional analyst and builder). **Not independently reviewed.** ChatGPT independent review is required before FSD-G0 (MVP). |
| Date | 2026-11-25 (0.2); 2026-11-24 (0.1) |
| Status | PROPOSED. §2, §3, §3A and FC-01 corrected for F-01/F-02 and implemented in DEV-06A Sprint 01 (B-01 to B-03); see TEST 0.2 for executed results. Every other section is unchanged from 0.1 and remains NOT_EXECUTED. FSD-G0 NOT_APPROVED. |
| Correction authority | TFAI-DEC-MVP-DEV-06A / 1.0; TFAI-MVP-REV-CHATGPT-001 F-01, F-02 (`39d617ef…c0b6`). F-03 to F-08 remain OPEN. |
| Governing sources | BRS Review-08 `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` (unchanged); CR-MVP-001 0.2 `f60e2a287962b52499e204ae366eea35a27548e90b988c1ebe8c501ee7f4f95b`; BRS-MVP 0.2 `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce`; Architecture-MVP 0.2 `b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876`; Disposition 0.2 `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285`; AT register 0.2 `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31`; MVP tests 0.2 `17c2f793f4f7caa2fc51eaf36b6a908496f96fd8157e931b5c3132dace923bc9`; REV-CLAUDE-001 `030664061b31747430afc6f05229838c90c239d47018dc9bcbba6656716eea16` |
| Companions | `TFAI_RTM_MVP_0.2_Candidate.csv`; `TFAI_TEST_MVP_0.2_Candidate.csv`; `TFAI_F01_F02_Correction_Contract.md` |
| Predecessor | FSD 0.1 `11bec550300306bb0f7f3124f541f36c8835fa4f355b3f30327bf0faf4ebaaa3` (preserved in `docs/baseline_0.1/`) |
| Supersedes | For the MVP only, the unapproved C2R FSD/RTM/TEST candidates. FSD 0.6.1 and all C2R artifacts are preserved unchanged for full V1. |

---

## 1. Scope and design rules

- **In scope:** BRS-MVP 0.2 M-01 to M-12, the authority matrix (D-01, D-02), and every RETAIN, SIMPLIFY and SPLIT.P row of disposition 0.2.
- **Disabled and preserved:** every DEFER and SPLIT.C row. A disabled capability has **no route, no service function and no worker** (verified by T05-09). Its original prohibitions still apply.
- **No external effects.** The product never sends, posts, pays, trades, files, deletes, moves or calls a paid API. D-05 disables paid calls.
- **Minimum custom code.** Use Django authentication, ORM and migrations, PostgreSQL constraints and RLS. There are no background workers in the MVP. AI calls are synchronous with short DB transactions.
- **Status vocabulary.** BRS §23.5 families only, as subsets. `OWNER_PENDING` and `QUARANTINED` are workspace or instance flags, not accounting statuses.
- **Synthetic data only.** No real records until D-04 and the live-use preconditions are met.

---

## 2. Actors and identity (implements BRS-MVP 0.2 authority matrix)

| Actor | Identity | Notes |
|---|---|---|
| Owner, User, CPA | Django web user plus `membership(company, user, role)` | One role per (user, company). Role enum is exactly `OWNER`, `USER`, `CPA`. |
| Operator | **CLI-only** technical identity (database role `tfai_migrator`). Runs management commands on the host. **No web account**; a database CHECK forbids `is_staff`/`is_superuser` on every web user. Not a business role. | Install, bootstrap, account provisioning, creation entitlements, backup, restore, upgrade. Sees no tenant rows by default (no tenant policies). Outside RLS guarantees as a trusted host identity (R-MVP-01). |
| AI provider | Adapter (MockA, MockB in the MVP) | No authority; it produces drafts only. |

**Account creation (F-02 corrected).** There is no self-registration route, and the runtime database role has no INSERT on `auth_user`. A web account is created **only** by the Operator CLI: `tfai_bootstrap` (first user) and `tfai_provision_user` (afterwards). Invitation acceptance **never** creates an account: the intended recipient must already hold a provisioned account and be signed in (pre-provisioned account path). In DEV-06A every account is synthetic.

**Creation entitlement (F-02 corrected).** Company creation is gated by an installation-level entitlement granted only by the Operator CLI (`tfai_entitlement`): `COMPANY_CREATE` (create own company, become its Owner) and `CPA_CLIENT_CREATE` (create an `OWNER_PENDING` client with CPA membership only). An entitlement is not a tenant role, grants no access to any company and cannot be self-granted. A user without entitlement cannot create a company (BRS-MVP matrix: User — No).

**First-Owner invitation (D-01).**
- The system generates a 256-bit token and stores only its SHA-256.
- The token is shown once to the inviter for out-of-band delivery.
- The invitation binds `intended_email`, `role`, `company` and `expires_at` (default 7 days).
- Acceptance requires an authenticated session whose **account email** (Operator-provisioned, not verified by the product) equals `intended_email` case-insensitively, and the account must not already hold an ACTIVE membership in the company (no self-promotion through invitations). The CPA cannot name its own email as the intended first Owner (`E-INV-SELF`). The inviter must still hold the required membership at acceptance.
- Acceptance is atomic and single-use.
- Because the MVP has no outbound email, the product **cannot prove** that the person accepting a CPA-issued first-Owner invitation is the real client. The accepted membership records `identity_assurance = INVITE_TOKEN_ONLY`, and the Owner's company page shows who created the company and who the CPA members are. This is residual risk **R-MVP-09** (see the review report, D-04).

---

## 3. Data model (logical; all company tables carry `company_id`)

| Entity | Key fields | Integrity |
|---|---|---|
| `company` | id, legal_name, workspace_state (`OWNER_PENDING`/`ACTIVE`), created_by, created_at, profile_version_current | Runtime SELECT only; validated-context or own-ACTIVE-membership policy (§3A). Writes only via §3A functions |
| `company_profile_version` | company_id, version_no, fields JSON, material_hash, created_by | Immutable; `material_hash` covers ledger designation, fiscal period, tax registrations |
| `membership` | company_id, user_id, role, status (`ACTIVE`/`REVOKED`), identity_assurance (`COMPANY_CREATOR`/`INVITE_TOKEN_ONLY`), granted_by, created_at, revoked_by, revoked_at | Unique ACTIVE (company_id, user_id); role CHECK exactly OWNER/USER/CPA; non-recursive policy; company-row lock + deferred last-Owner backstop |
| `invitation` | company_id, kind (`FIRST_OWNER`/`MEMBER`), token_sha256, intended_email, role, expires_at, consumed_at, consumed_by, created_by | Runtime has no write and no SELECT on `token_sha256`; metadata visible to Owner or creator; written only by §3A functions |
| `entitlement` | user_id, kind (`COMPANY_CREATE`/`CPA_CLIENT_CREATE`), granted_at | Installation-level (not tenant); runtime reads own rows only; written only by the Operator CLI |
| `instance` | singleton: installed_at, instance_epoch, mode | Non-tenant; Operator CLI writes; runtime SELECT |
| `source_blob` | company_id, sha256, size, storage_key | Unique (company_id, sha256); runtime INSERT only |
| `source_record` | company_id, id, blob_sha256, original_filename, media_type, uploaded_by, processing_state, identity_state, evidence_state, related_source_id | Immutable after insert except processing_state/evidence_state transitions via service |
| `account` | company_id, id, kind (`BANK`/`CARD`/`OTHER_ASSET`/`OTHER_LIABILITY`), currency, masked_identifier | Masked identifier only (T03-12) |
| `statement` | company_id, id, account_id, source_id, period_start, period_end, opening, closing, balance_state | NUMERIC(18,2) + currency exponent check |
| `txn_line` | company_id, id, account_id, statement_id, source_id, line_no, posted_on, amount, currency, raw_description, economic_event_id, match_state | Unique (company_id, statement_id, line_no) |
| `economic_event` | company_id, id, kind (`EXPENSE`/`REVENUE`/`TRANSFER`/`UNRESOLVED`…), member links | One proposal per event |
| `manual_match` | company_id, id, left_ref, right_ref, difference, state | Non-zero difference ⇒ `UNRESOLVED` |
| `ledger_designation` | company_id, system_name, readback_mechanism, designated_by | Required before posting instructions |
| `ledger_snapshot` | company_id, id, source_id, as_of, uploaded_by, format_version | |
| `ledger_row` | company_id, snapshot_id, external_id, entry_date, account, amount, memo | |
| `proposal` | company_id, id, kind, economic_event_id, status, current_version_no | Status per §4.1 |
| `proposal_version` | company_id, proposal_id, version_no, content JSON, content_sha256, profile_material_hash, created_by | Immutable |
| `confirmation` | company_id, proposal_id, version_no, content_sha256, profile_material_hash, decision, actor_id, actor_role, created_at, superseded_reason | Immutable; validity is recomputed (FC-05.06) |
| `posting_attestation` | company_id, proposal_id, version_no, actor_id, external_ledger_id, attested_at | |
| `readback` | company_id, proposal_id, version_no, snapshot_id, ledger_row_ref, result (`MATCH`/`MISMATCH`/`DUPLICATE`), self_evidenced | |
| `invoice_delivery` | company_id, id, proposal_id, artifact_source_id, ledger_row_ref, state, attested_by, sent_at, recipients_text | State per §4.3 |
| `workpaper` / `workpaper_line` | company_id, template_id, template_hash, profile_version, lines (source_ref or assumption flag, tax_reporting_status, cpa_note) | Line without source or assumption rejected |
| `product_template` | id, kind, version, sha256, enabled (global, no client data) | Shipped with the release; not tenant data |
| `skill_version` / `skill_activation` | company_id, version_no, spec JSON (inputs, outputs, data_categories, providers), sha256; activation by Owner | Company-scoped; no copy function |
| `provider_policy` | company_id, allowed_providers, data_categories, paid_enabled (forced false) | |
| `task` / `task_run` / `task_checkpoint` | company_id; task: status, epoch, budget counters; run: provider, epoch, status; checkpoint: version, pinned refs, items with verification flag | Partial unique index: one `RUNNING` run per task |
| `exception` | company_id, id, code, risk, subject_ref, evidence_refs, status, assignee | |
| `audit_event` | company_id (nullable for instance events), id, actor_user_id, actor_kind, action, subject_ref, detail, at | Runtime INSERT (as itself, own context company or instance-level) and SELECT of context company; UPDATE/DELETE/TRUNCATE rejected by trigger for every role. B-08 hardening (T05-10) still open |
| `custody_status` | company_id, status (`UNVERIFIED`/`COMPLETE`/`INCOMPLETE`), evidence_ref, actor, at | Append-only events |
| `instance_state` | singleton: mode (`NORMAL`/`QUARANTINED`), instance_epoch, restored_from_backup_id, restored_at | |
| `company_quarantine` | company_id, state (`QUARANTINED`/`RELEASED`), released_by, release_snapshot_id | Created for every company by the restore command |

**Tenant isolation implementation (MJ-01; corrected for F-01 in 0.2).** Summary; the normative text is §3A.
- **Roles:** `tfai_migrator` owns objects (migrations, Operator CLI); `tfai_app` is the runtime LOGIN role, owns nothing, NOSUPERUSER, NOBYPASSRLS; `tfai_svc` is NOLOGIN and owns the SECURITY DEFINER functions. No role has BYPASSRLS. Every tenant table has `ENABLE` + `FORCE ROW LEVEL SECURITY`.
- **Tenant-specific tables:** `USING (company_id = (SELECT tfai_ctx_company_id()))`; the helper returns `app.company_id` only when it is a well-formed UUID **and** the context user holds an ACTIVE membership in it. Missing, malformed, forged or revoked context ⇒ NULL ⇒ 0 rows, never a cast error.
- **Own-membership bootstrap (`membership`, `company`):** without validated company context, the caller's own rows only; with validated context, that company's rows only. No policy evaluates its own table through the caller's policy (non-recursive).
- **Request middleware:** one transaction per request; clear context; `set_config('app.user_id', …, true)`; for routes with `company_id`, verify the caller's own ACTIVE membership (else identical 404 + DENY audit); `set_config('app.company_id', …, true)`; dispatch. Transaction-local settings vanish at commit, so persistent connections never carry context.
- **SECURITY DEFINER:** context helpers plus the five tenancy functions of §3A.3; owner `tfai_svc`; `SET search_path = pg_catalog, pg_temp`; schema-qualified references; EXECUTE revoked from PUBLIC and granted to `tfai_app` only. No generic application bypass.
- **AI calls:** unchanged from 0.1 (outside DB transactions; short result transaction rechecks membership, policy and epoch). Not implemented in B-01 to B-03.

---

## 3A. Tenancy security contract (F-01/F-02 corrections, normative)

Source: `TFAI_F01_F02_Correction_Contract.md` (written before B-02/B-03 code; commit `3bec1d0`). Assertions T01-14 to T01-23 in TEST 0.2.

### 3A.1 Database roles

| Role | Attributes | Purpose |
|---|---|---|
| `tfai_migrator` | LOGIN, NOSUPERUSER, NOCREATEROLE, NOBYPASSRLS. Owns database objects. | Migrations and Operator CLI commands. Member of `tfai_svc` with `INHERIT FALSE, SET TRUE` only so it can assign function ownership. No policies on tenant tables, so the Operator sees zero tenant rows by default. Outside RLS guarantees as a trusted host identity (R-MVP-01). |
| `tfai_app` | LOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, NOBYPASSRLS, not an owner of any object. | The web runtime. |
| `tfai_svc` | NOLOGIN, NOSUPERUSER, NOBYPASSRLS. | Owns the SECURITY DEFINER functions. Only reachable by executing those functions. |

Bootstrapping the roles (`ops/db/00_roles.sql`) is the only step requiring a PostgreSQL superuser. `CREATE` on schema `public` is revoked from PUBLIC. `tfai_svc` receives `CREATE` on `public` only for the duration of each ownership reassignment inside a migration and loses it in the same migration (PostgreSQL requires the new owner to hold `CREATE` on the schema).

### 3A.2 Tables, RLS and policies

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

### 3A.3 SECURITY DEFINER functions (owner `tfai_svc`, EXECUTE to `tfai_app` only)

All take the actor from `tfai_ctx_user_id()` via `tfai_require_actor()` (also requires `auth_user.is_active`); none accepts an actor parameter. Shared helpers `tfai_require_actor`, `tfai_norm_email`, `tfai_check_invite_args` and `tfai_audit` are owned by `tfai_svc` and not executable by `tfai_app`. All raise `SQLSTATE 'TFA01'` with the error code as message.

| Function | Authority check inside the function | Effect |
|---|---|---|
| `tfai_create_company(p_legal_name)` | Actor has entitlement `COMPANY_CREATE` | Company `ACTIVE`; actor `OWNER`; audit. |
| `tfai_create_client_company(p_legal_name, p_owner_email, p_token_sha256, p_ttl_hours)` | Actor has entitlement `CPA_CLIENT_CREATE`; email is not the actor's own | Company `OWNER_PENDING`; actor `CPA`; one first-Owner invitation (role `OWNER`); audit. |
| `tfai_invite_member(p_company_id, p_email, p_role, p_token_sha256, p_ttl_hours)` | `p_company_id = tfai_ctx_company_id()`; company row locked; actor ACTIVE `OWNER`; company `ACTIVE`; role ∈ {OWNER, USER, CPA} | Invitation; audit. |
| `tfai_accept_invitation(p_token_sha256)` | Invitation row locked; unconsumed; unexpired; actor email equals `intended_email` (case-insensitive); company row locked; actor has no ACTIVE membership in the company; inviter still an ACTIVE member (FIRST_OWNER, company still `OWNER_PENDING`) or still an ACTIVE Owner (MEMBER, company `ACTIVE`) | Membership `identity_assurance = INVITE_TOKEN_ONLY`; first Owner turns `OWNER_PENDING` → `ACTIVE`; invitation consumed; audit. |
| `tfai_change_membership(p_company_id, p_membership_id, p_action, p_new_role)` | `p_company_id = tfai_ctx_company_id()`; **company row locked `FOR UPDATE` before any check**; actor ACTIVE `OWNER` re-read after the lock; company `ACTIVE`; target in same company and ACTIVE; `CHANGE_ROLE` on self → `E-AUTH-SELF-ROLE`; result leaves ≥ 1 ACTIVE Owner else `E-AUTH-LAST-OWNER` | `REVOKE` or `CHANGE_ROLE`; audit. |

Backstop: deferred constraint triggers on `tfai_membership` and `tfai_company` reject any committed state where an `ACTIVE` company has no ACTIVE Owner. The trigger function is SECURITY DEFINER (owner `tfai_svc`) because a deferred trigger runs at COMMIT as the session user, whose RLS view is partial (DEV-D01). The company-row lock is the primary concurrency control; under READ COMMITTED each statement after the lock sees the committed state, so two Owners revoking each other concurrently cannot both succeed.

### 3A.4 Installation-level entitlements (F-02)

`tfai_entitlement(user_id, kind)` with `kind ∈ {COMPANY_CREATE, CPA_CLIENT_CREATE}`. Granted and revoked only by the Operator CLI (`tfai_entitlement --email ... --grant|--revoke KIND`), each with an `OPERATOR` audit event. It is not a tenant role, confers no access to any company, and cannot be self-granted (no runtime write path). The three tenant roles remain exactly `OWNER`, `USER`, `CPA`.

Mapping to the BRS-MVP authority matrix row "Create company": Owner Yes → `COMPANY_CREATE`; CPA OWNER_PENDING only → `CPA_CLIENT_CREATE`; User No → no entitlement.

### 3A.5 Accounts and Operator

- No self-registration route; `tfai_app` cannot INSERT into `auth_user`.
- Accounts are created only by the Operator CLI (`tfai_bootstrap` for the first user, `tfai_provision_user` afterwards). In this sprint every account is synthetic.
- The Operator is a CLI identity with no `auth_user` row. Django admin is not installed and has no route.
- Invitation acceptance requires an already-provisioned, signed-in account whose email equals `intended_email`. The product does **not** verify that the email belongs to the person; it records `INVITE_TOKEN_ONLY`. R-MVP-09 stays open as a live-use blocker.
- Tokens: 256-bit `secrets.token_urlsafe(32)`, shown once; only SHA-256 is stored; default TTL 168 h, bounded 1–720 h.

### 3A.6 Request context (FC-01.08)

Middleware, per request: open a transaction; if authenticated, `set_config('app.user_id', <id>, true)`; for routes carrying `company_id`, read the actor's own ACTIVE membership, and if absent return the same 404 for "not a member" and "does not exist" and append a `DENY` audit event (company NULL); else `set_config('app.company_id', <uuid>, true)`. Both settings are transaction-local and vanish at commit/rollback, so a persistent connection never carries context into the next request.

### 3A.7 Pending workspace (OWNER_PENDING)

Permitted: draft-preparation actions only (import sources, edit draft, draft export, propose a settings change — D9). Refused: confirmation/rejection, Skill activation, quarantine release, posting attestation, invoice send, full export, membership administration, invitations other than the first-Owner invitation created with the company. Proposal and other module routes do not exist yet; the matrix is enforced by `tenancy.authority` and will be called by B-04+ routes.

---

## 4. State machines (canonical §23.5 values)

### 4.1 Proposal/accounting

| From | Event | To | Guard |
|---|---|---|---|
| — | create (FC-05.01) | `PROPOSED` | Member; economic event or source link |
| `PROPOSED` | validate (FC-05.03) | `VALIDATED` | All deterministic checks pass; no open CRITICAL/HIGH exception on subject |
| `VALIDATED` | submit | `PENDING_APPROVAL` | Member |
| `PENDING_APPROVAL` | approve / reject (FC-05.05) | `APPROVED_PENDING_POSTING` / `REJECTED` | Active Owner; version, content hash and profile material hash current; company `ACTIVE` and not quarantined |
| any pre-posting state | new version (FC-05.02) | `PROPOSED` | Prior confirmations superseded (`VERSION_CHANGED`) |
| `APPROVED_PENDING_POSTING` | confirmer revoked or profile material change (FC-05.06) | `PENDING_APPROVAL` | Audit `RECONFIRMATION_REQUIRED` |
| `APPROVED_PENDING_POSTING` | attest posting (FC-05.07) | `POSTED_PENDING_VERIFICATION` | Member; confirmation valid at this moment |
| `POSTED_PENDING_VERIFICATION` | readback `MATCH` (FC-04.03) | `VERIFIED_POSTED` | Unique row; snapshot `as_of` ≥ `attested_at` |
| `POSTED_PENDING_VERIFICATION` | readback `MISMATCH`/`DUPLICATE` | unchanged + exception | — |
| `VERIFIED_POSTED` | bank match (FC-03.07) | `RECONCILED` | Exact match, or difference resolved |
| `PROPOSED`…`PENDING_APPROVAL` | withdraw | `WITHDRAWN` | Member who created it, or Owner |

Under company quarantine, every transition is frozen (`E-QUAR-FROZEN`).

### 4.2 Source

These are three independent fields, never combined:
- **Processing:** `NEW → EXTRACTED | EXTRACTION_FAILED`, then `PROCESSED` (CSV rows imported) or `UNRESOLVED`.
- **Identity/version:** `UNIQUE | EXACT_DUPLICATE | CHANGED` (a same-filename candidate link, not proof of a prevailing version; DOC-008).
- **Evidence quality:** `UNREVIEWED | PARTIALLY_VERIFIED | VERIFIED | CONFLICTING | UNSUPPORTED`.

### 4.3 Invoice delivery (dimension independent of posting and payment)

| From | Event | To | Guard |
|---|---|---|---|
| — | register artifact + compare (FC-06.01/02) | `PREPARED` | Number, date, total and tax equal the snapshot row for the invoice; otherwise `INVOICE_ARTIFACT_MISMATCH` and no state |
| `PREPARED` | Owner send attestation (FC-06.03) | `SENT_OWNER_ATTESTED` | Owner only; a repeat attestation raises `DUPLICATE_SEND` |
| `PREPARED` | Owner marks outcome unknown (FC-06.04) | `DELIVERY_UNVERIFIED` | Owner only |
| `DELIVERY_UNVERIFIED` | — | — | **No outgoing transition to any send action.** Owner may append an attestation with evidence. |

### 4.4 Task (business execution)

- Task states: `RUNNING`, `COMPLETED`, `COMPLETED_WITH_EXCEPTIONS`, `BLOCKED`, `FAILED`, `PAUSED_FOR_HANDOFF`.
- A provider switch (Owner only) moves the task to `PAUSED_FOR_HANDOFF`, increments the epoch, persists a checkpoint, and starts a new run with the new provider.
- Any write carrying an old epoch is rejected (`E-EPOCH-STALE`).

---

## 5. Function contracts

Columns: **Auth** is the required role (`M` = any active member). **Pre** is preconditions, **Post** is effects, **Err** is error codes. Every contract writes an `audit_event`.

### FC-01 Tenancy and authority (M-01, M-05)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 01.01 bootstrap (CLI) | Operator | Empty installation | Instance row; first web user created (never staff/superuser, DB CHECK); OPERATOR audit | E-BOOT-EXISTS | T12-01, T01-12 |
| 01.02 provision account / entitlement (CLI) | Operator | — | Synthetic web account; `COMPANY_CREATE`/`CPA_CLIENT_CREATE` grant or revoke; OPERATOR audit | E-USER-EXISTS, E-USER-NOT-FOUND | T01-16 |
| 01.03 create company (self) | Authenticated user with entitlement `COMPANY_CREATE` | — | `tfai_create_company`: company `ACTIVE`; caller sole `OWNER` (`COMPANY_CREATOR`) | E-AUTH-REQUIRED, E-AUTH-ENTITLEMENT, E-INPUT-NAME | T01-16, T01-17 |
| 01.04 create client (CPA) | Authenticated user with entitlement `CPA_CLIENT_CREATE` | Intended Owner email ≠ caller's | `tfai_create_client_company`: company `OWNER_PENDING`; caller `CPA` only; one `FIRST_OWNER` invitation; token shown once, SHA-256 stored | E-AUTH-ENTITLEMENT, E-INV-SELF, E-INPUT-* | T01-07, T01-16 |
| 01.05 accept invitation | Signed-in, pre-provisioned intended recipient | Token valid, unconsumed, unexpired; account email equal; no ACTIVE membership; inviter still entitled (CPA member for FIRST_OWNER, ACTIVE Owner for MEMBER) | `tfai_accept_invitation` (row-locked, atomic): membership `INVITE_TOKEN_ONLY`; FIRST_OWNER sets company `ACTIVE`; token consumed | E-INV-INVALID, E-INV-EXPIRED, E-INV-RECIPIENT, E-INV-MEMBER | T01-08, T01-09 |
| 01.06 invite member | Owner | Validated context = target company; company `ACTIVE` | `tfai_invite_member`: `MEMBER` invitation for exactly `OWNER`/`USER`/`CPA` | E-ROLE-INVALID, E-NOT-FOUND, E-AUTH-ROLE, E-WS-PENDING, E-INPUT-* | T01-11, T01-13, T01-19, T01-21 |
| 01.07 change role / revoke | Owner (re-read after company-row lock) | Validated context; company `ACTIVE`; no self role change; result keeps ≥ 1 ACTIVE Owner | `tfai_change_membership`: REVOKE (row kept, `REVOKED`) or CHANGE_ROLE; access denied from next request. FC-05.06 cascade deferred to B-06 | E-AUTH-ROLE, E-AUTH-SELF-ROLE, E-AUTH-LAST-OWNER, E-ROLE-INVALID, E-NOT-FOUND, E-WS-PENDING | T01-10, T01-11, T01-19, T01-20, T12-04 |
| 01.08 request context | — | Authenticated; active membership in requested company | Transaction-local context set; otherwise identical 404 and DENY audit | E-NOT-FOUND | T01-01…T01-06, T01-22 |
| 01.09 admin guard | — | — | Django admin not installed (system check `tfai.E002`); no admin route; DB CHECK forbids staff/superuser; no self-registration route; loopback-only `ALLOWED_HOSTS` (`tfai.E001`) | — | T01-12, T01-23 |
| 01.12 authority matrix | — | — | `tenancy.authority.require(tenant, action)`: BRS-MVP matrix for three roles; `OWNER_PENDING` permits draft preparation only. Mandatory for B-04+ protected actions | E-AUTH-ROLE, E-WS-PENDING | T01-07, T01-08, T01-21 |
| 01.10 profile edit | Owner | — | New profile version; if material hash changed, dependents flagged `STALE` and FC-05.06 cascade | E-AUTH-ROLE | T05-05, T10-04 |
| 01.11 ledger designation / provider policy | Owner | — | Designation or policy version recorded | E-AUTH-ROLE | T04-15, T09-04 |

### FC-02 Sources (M-02)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 02.01 upload | M | Size limit | Blob stored outside web root at (company, sha256); `source_record`; identity state; processing by type (CSV → parse; PDF/text → evidence-only text; other → `EXTRACTION_FAILED` + `UNSUPPORTED_FORMAT`) | E-FMT-UNSUPPORTED | T02-01…T02-05, T02-09, T01-06 |
| 02.02 untrusted scan | system (in upload) | Extracted text | Rule-based patterns → `UNTRUSTED_REQUEST` (MEDIUM); bank-detail change → HIGH. Never alters configuration. | — | T02-06…T02-08 |
| 02.03 download | M | Membership rechecked on every request | Streams blob; no signed bearer URLs | E-NOT-FOUND | T01-02, T12-04 |
| 02.04 manual record | M | Attachment registered | Manual fields linked to source; evidence `UNREVIEWED` | — | T03-07 |

### FC-03 Banking (M-03)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 03.01 register account | M (Owner for kind change) | — | Account with masked identifier | E-ID-UNMASKED | T03-12 |
| 03.02 import statement CSV | M | Mapping profile; exact decimals per currency exponent | Statement + lines; non-conforming precision rejected | E-AMT-PRECISION | T03-05 |
| 03.03 balance check | system | Statement imported | Asset: opening + credits − debits = closing. Liability: opening_owed + charges − payments = closing_owed. Otherwise `BALANCE_FAILED` + HIGH. | — | T03-01…T03-04 |
| 03.04 coverage check | system | ≥2 statements | `GAP` / `OVERLAP` exceptions | — | T03-11 |
| 03.05 dedupe / economic event | M (suggest), system (exact) | — | Exact duplicate lines linked. Cross-source event grouping (email/manual + card/bank + ledger row) on amount, date window and reference, confirmed by a member. One proposal per event. | — | T03-07 |
| 03.06 transfer pairing | M | Both own accounts | Event kind `TRANSFER`; no expense | — | T03-08 |
| 03.07 manual match | M | — | Equal amounts → `MATCHED`; unequal → difference recorded and `UNRESOLVED` (BNK-006.P) | — | T03-09, T03-10 |
| 03.08 foreign currency | system | Non-CAD line | CAD value only with settlement evidence; else `FX_UNSUPPORTED` | — | T03-06 |

### FC-04 Ledger readback (M-04)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 04.01 designation required | — | — | Posting instructions blocked without designation | E-LEDGER-UNDESIGNATED | T04-15 |
| 04.02 import snapshot | M | CSV mapping; `as_of` required | Snapshot + rows; age displayed | — | T04-03 |
| 04.03 readback | system on snapshot import | Proposal `POSTED_PENDING_VERIFICATION` | 0 rows: unchanged; 1 row and `as_of` ≥ attestation: `VERIFIED_POSTED`, links PST-004 IDs; ≥2: `DUPLICATE`; amount/account differs: `MISMATCH`; same uploader and attester: INFO `SELF_EVIDENCED` | — | T04-03…T04-07 |

### FC-05 Proposals and confirmation (M-04, M-05)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 05.01 create | M | Kind ∈ {EXPENSE, BILL, INVOICE, REIMBURSEMENT, TRANSFER, ASSET, ADJUSTMENT, NO_POSTING}; BILL only with unpaid evidence (AP-004, PST-007) | `PROPOSED` v1 | E-KIND-UNSUPPORTED | T05-12 |
| 05.02 new version | M | Pre-posting state | Immutable version; content SHA-256 over canonical JSON; prior confirmations superseded | E-QUAR-FROZEN | T05-03 |
| 05.03 validate | M | — | Balanced lines, currency, source link, no CRITICAL/HIGH exception → `VALIDATED` | E-VALIDATION | T05-07 |
| 05.05 approve / reject | **Owner** | `PENDING_APPROVAL`; `SELECT … FOR UPDATE`; version, hash and profile material hash current; company `ACTIVE` | `APPROVED_PENDING_POSTING` or `REJECTED`; confirmation row | E-AUTH-ROLE, E-VER-STALE, E-QUAR-FROZEN | T05-01…T05-04, T05-08, T04-01, T01-07 |
| 05.06 confirmation validity | system | Triggered by revocation, profile change, restore release | Affected proposals → `PENDING_APPROVAL` | — | T05-05, T05-06, T11-06 |
| 05.07 posting attestation | M | `APPROVED_PENDING_POSTING`; confirmation valid now | `POSTED_PENDING_VERIFICATION` | E-VER-STALE | T04-02, T05-03 |
| 05.09 posting instructions | M | Designated ledger | Human-readable instructions (PST-001). **No API path exists.** | E-LEDGER-UNDESIGNATED | T04-14, T05-09 |

### FC-06 Invoice delivery evidence (M-04; D-02 Owner only)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 06.01 register artifact | M | Invoice proposal `VERIFIED_POSTED` | Artifact source linked | — | T04-09 |
| 06.02 compare | system | Member enters or confirms artifact number, date, total and tax | Equal → `PREPARED`; any difference → `INVOICE_ARTIFACT_MISMATCH` | — | T04-08, T04-09 |
| 06.03 send attestation | **Owner** | `PREPARED` | `SENT_OWNER_ATTESTED`; recipients and time recorded; repeat → `DUPLICATE_SEND` | E-AUTH-ROLE | T04-10…T04-12 |
| 06.04 outcome unknown | **Owner** | `PREPARED` | `DELIVERY_UNVERIFIED`; no send transition | E-AUTH-ROLE | T04-13 |

### FC-07 Workpapers and checklist (M-06, M-07)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 07.02 template activation | **Owner** | Template enabled (only `GENERIC_DRAFT_V1` in MVP) | Company activation bound to template hash | E-TEMPLATE-DISABLED | T06-06 |
| 07.03 workpaper edit | M | Activated template | Lines must be source-linked or `ASSUMPTION`; tax status `DRAFT`/`CPA_CONFIRMATION_REQUIRED` | E-WP-UNSOURCED | T06-01, T06-02 |
| 07.04 CPA conclusion | **CPA** | — | `CPA_CONFIRMED` + note; grants no Owner authority | E-AUTH-ROLE | T06-03, T06-04 |
| 07.05 draft export | M | — | Export with DRAFT label, profile version, source refs, unresolved items | — | T06-05, T10-03 |
| 07.06 Ontario CCPC/HST checklist | M | — | Items with official URL + retrieval date or `UNVERIFIED_FOR_YEAR`; `BLOCKED` for missing facts or unsupported year; `SHORT_PERIOD` review; non-resident/imported service `CPA_CONFIRMATION_REQUIRED`; arithmetic checks only. Schema has no tax-due, ITC-eligibility or deadline fields. | — | T07-01…T07-06 |

### FC-08 Skills and AI (M-08, M-09)

| FC | Auth | Pre | Post | Err | Tests |
|---|---|---|---|---|---|
| 08.01 draft Skill version | M | Declarative spec only (typed inputs/outputs, data categories, providers); no executable code | `Draft` version | E-SKILL-SPEC | T08-01 |
| 08.02 permission delta | system | Prior Active exists | Exact diff of inputs, outputs, data categories, providers | — | T08-03 |
| 08.03 activate | **Owner** | Delta displayed | `Active` bound to version hash | E-AUTH-ROLE | T08-01, T08-04 |
| 08.04 isolation | — | — | No copy or export of company Skills; cross-company reference 404; global templates hashed and canary-free | E-NOT-FOUND | T08-05, T08-06 |
| 08.05 provider policy | **Owner** | — | Allowed providers and categories; `paid_enabled` forced false | E-PAID-DISABLED | T09-04, T09-07 |
| 08.06 start run | M | Active Skill; provider allowed; budget available; no `RUNNING` run | Run `RUNNING` at current epoch | E-POL-PROVIDER, E-BUDGET, E-RUN-ACTIVE | T09-04, T09-09, T12-04 |
| 08.07 adapter call | system | Outside DB transaction | Payload assembled only from current company context; masked identifiers; secrets never in payload or logs | — | T09-03, T09-10 |
| 08.08 write result | system | New short transaction; epoch, membership and policy rechecked; output schema valid | Draft proposal / workpaper lines; otherwise `SKILL_OUTPUT_INVALID` | E-EPOCH-STALE | T08-01, T08-02, T09-02, T09-11 |
| 08.09 switch provider | **Owner** | Task unfinished; target allowed | `PAUSED_FOR_HANDOFF`; epoch+1; checkpoint with pinned versions; unverified items revalidated before reuse | E-POL-PROVIDER | T09-01, T09-06, T09-08 |
| 08.10 budget | system | — | Counters on task; preserved across switch; zero paid | — | T09-05 |

### FC-09 Exceptions and audit

| FC | Auth | Pre | Post | Tests |
|---|---|---|---|---|
| 09.01 raise | system/M | — | Exception with code, risk, subject, evidence | T02-05 |
| 09.02 resolve | M; **Owner** for HIGH/CRITICAL | Evidence or reason | `RESOLVED`; **never changes proposal approval state** | T05-13 |
| 09.03 audit append | system | — | Append-only `audit_event` | T05-10 |

### FC-10 Operations (M-11, M-12)

| FC | Auth | Pre | Post | Tests |
|---|---|---|---|---|
| 10.01 backup (CLI) | Operator | — | `pg_dump` + blobs + manifest (SHA-256 per member), encrypted with Operator-held key | T11-01 |
| 10.02 verify (CLI) | Operator | — | Fail closed on any mismatch or missing member | T11-02 |
| 10.03 restore (CLI) | Operator | Verify passes; empty target | Isolated restore; before app start: instance `QUARANTINED`, new epoch, backup ID; `company_quarantine` row per company; sessions invalidated | T11-03 |
| 10.04 startup integrity | system | — | Every registered blob present with matching hash, else refuse start | T11-03, T11-07 |
| 10.05 quarantine release | **Owner** per company | A snapshot imported after `restored_at` | Company `RELEASED`; FC-05.06 makes `APPROVED_PENDING_POSTING` require reconfirmation; no replay | T11-04…T11-06 |
| 10.06 full export | **Owner** | — | Company data + blobs + hashes; confirmations flagged `non_executable`; secret scan | T12-02, T12-03 |
| 10.07 offboarding | **Owner** | — | Revoke non-Owner memberships; export; **no deletion** | T05-11 |
| 10.08 custody status | **Owner** for `COMPLETE` | Evidence ref | Append-only `UNVERIFIED`→`COMPLETE`→`INCOMPLETE` events | T12-06 |

### FC-UI Screens (M-10)

| ID | Screen | Primary contracts |
|---|---|---|
| UI.01 | Sign-in; company switcher (memberships only) | 01.08 |
| UI.02 | Company settings: profile versions, members, invitations, ledger, provider policy, custody | 01.04–01.11, 10.08 |
| UI.03 | Sources list/detail (three state fields; exceptions) | 02.* |
| UI.04 | Accounts and statements (balance check, coverage) | 03.01–03.04 |
| UI.05 | Transactions worklist (events, matches, unresolved) | 03.05–03.08 |
| UI.06 | Proposals: detail, versions, validate, approve/reject, attestation, readback, instructions | 04.*, 05.* |
| UI.07 | Invoice delivery evidence | 06.* |
| UI.08 | Workpapers and checklist | 07.* |
| UI.09 | Skills, tasks, runs, switch | 08.* |
| UI.10 | Exceptions register | 09.01–09.02 |
| UI.11 | History (audit view) | 09.03 |
| UI.12 | Instance/quarantine banner and release | 10.05 |

Every material value shows its snapshot `as_of` and state (UI-005, UI-010). The UI never displays a period as closed or locked. All views work with AI disabled.

---

## 6. Fixtures (synthetic only; hashes recorded at build)

| ID | Content |
|---|---|
| FX-M01 | CO-A, CO-B; OWNER-A, USER-A, CPA-AB (CPA in A and B), USER-B (B only), USER-X; OWNER-C invitee; Operator CLI identity |
| FX-M02 | Identical CSV pair, changed CSV with same filename, searchable PDF, plain text, instruction-like text, bank-detail-change text, ZIP, unparseable binary |
| FX-M03 | Bank 1000/250/100/1150 and 1151 variant; card 500/200/300/400; email receipt + card line + ledger row; cents fixture; USD line; transfer pair; unequal match; gap/overlap statements; full-account-number CSV |
| FX-M04 | Proposals; snapshots before/after attestation; duplicate-row and mismatch-row snapshots; invoice artifacts (correct and four single-field mismatches) |
| FX-M05 | Proposals P1/P2, v1/v2, unbalanced and source-less proposals, paid receipt, second Owner |
| FX-M06/07 | Two source-linked entries; Ontario company with missing facts, 7-month fiscal period, non-resident payee, imported service, consistent/inconsistent invoices, unsupported year |
| FX-M08/09 | Skill v1/v2; global template; MockA/MockB (deterministic, payload capture, outage mode); CO-A canary strings; secret canary |
| FX-M10–12 | UI viewports; backup set; corrupted and truncated backups; missing-blob case; pinned install manifest |

---

## 7. Implementation constraints for DEV-G0 (proposed pins; Owner/ADR decision)

- Python 3.12 or 3.13 and Django 5.2 LTS. Django's own support table lists 5.2 LTS with extended support until April 2028 (https://www.djangoproject.com/download/). Django 6.x is a later upgrade.
- PostgreSQL 17. The PostgreSQL project lists 17 as supported until November 8, 2029 (https://www.postgresql.org/support/versioning/).
- psycopg 3; Docker Compose for the reproducible local setup.
- Exact patch versions are pinned in a lock file at DEV-G0.
- Encryption tool for backups: proposed `age` or GPG. ADR choice at DEV-G0. The key is held by the Operator outside the backup.
- Server-rendered Django templates with minimal CSS. No SPA framework. No vector store. No message broker.

---

## 8. Prioritized development backlog (contingent on DEV-G0; P0 first)

**Sprint 01 status (DEV-06A):** B-01, B-02, B-03 Implemented and Tested on PostgreSQL 17.12 (synthetic data, local Git); not Accepted. Sub-assertions that need B-04/B-06 are BLOCKED (TEST 0.2). B-04 onward NOT_STARTED.

| # | Pri | Item | FC | Tests | Target day |
|---|---|---|---|---|---|
| B-01 | P0 | Scaffold, pins, compose, localhost bind, Operator CLI bootstrap, admin guard | 01.01, 01.09 | T12-01, T01-12 | 2 |
| B-02 | P0 | Roles, RLS policies, request middleware; **isolation tests first** | 01.08 | T01-01…T01-06 | 2 |
| B-03 | P0 | Company, membership, invitations, SECURITY DEFINER functions, last-Owner trigger | 01.03–01.07 | T01-07…T01-13 | 2–3 |
| B-04 | P0 | Sources, blob store, three state fields, untrusted scan, authorized download | 02.* | T02-* | 3 |
| B-05 | P0 | Accounts, statements, decimal rules, balance/sign checks, dedupe, events, transfers, manual match, FX guard | 03.01–03.03, 03.05–03.08 | T03-01…T03-10, T03-12 | 3 |
| B-06 | P0 | Proposals, versions, validation, Owner approve/reject with row lock, validity cascade, attestation, instructions | 05.* | T05-01…T05-10, T05-12, T05-13, T04-01, T04-02 | 4 |
| B-07 | P0 | Ledger designation, snapshot import, readback | 04.* | T04-03…T04-07, T04-15 | 4 |
| B-08 | P0 | Exceptions and audit append-only | 09.* | T05-10, T05-13 | 4 |
| B-09 | P0 | Worklist UI (UI.01–UI.06, UI.10) with AI disabled | UI | T10-01, T10-02, T10-05 | 5 |
| B-10 | P0 | Skill v1 draft/activate, MockA/MockB, run/result, payload capture, paid guard, single-run index | 08.01, 08.03, 08.05–08.08 | T08-01, T08-02, T09-07, T09-09, T09-10 | 5 |
| B-11 | P0 | Route/service inventory test and outbound-network mock in CI | 05.09 | T05-09, T02-08, T04-14 | 5 |
| — | — | **Alpha exit:** all P0 assertions executed with recorded results | — | 63 P0 | 5 |
| B-12 | P1 | CPA multi-company views; coverage check | 01.08, 03.04 | T03-11, T10-03 | 6 |
| B-13 | P1 | Workpaper engine, generic template, CPA conclusion, draft export | 07.02–07.05 | T06-* | 6 |
| B-14 | P1 | Ontario CCPC/HST checklist (static, source-labelled) | 07.06 | T07-* | 6 |
| B-15 | P1 | Invoice delivery evidence (Owner only) | 06.* | T04-08…T04-13 | 6 |
| B-16 | P1 | Skill v2 delta, activation guard, isolation | 08.02–08.04 | T08-03…T08-06 | 7 |
| B-17 | P1 | Task checkpoint, epoch, switch, revalidation, budget, outage | 08.08–08.10 | T09-01…T09-06, T09-08, T09-11 | 7 |
| B-18 | P1 | Profile versions, stale flags | 01.10 | T05-05, T10-04 | 7 |
| B-19 | P1 | Backup, verify, restore, quarantine, release, startup integrity | 10.01–10.05 | T11-* | 8 |
| B-20 | P1 | Full export, offboarding, custody status, post-removal denial | 10.06–10.08 | T12-02…T12-04, T12-06, T05-11 | 8 |
| B-21 | P2 | ChatGPT independent code/test review; fixes or recorded blocks | — | — | 9 |
| B-22 | P2 | Runbook; release record; full 109-assertion execution | — | T12-05, all | 9–10 |
| Stretch | — | Further domain templates, each with its own MVP-06-style test and retained predicates | — | — | — |

**Cut line if behind:** B-14 can be reduced to a static list; B-13 can be limited to one export format. Never cut any P0 assertion or the T01, T05, T11 or T12 negative assertions.

**Deferred and preserved (not built):** every DEFER and SPLIT.C row in `TFAI_RTM_MVP_0.1_Candidate.csv` (41 rows), and every original AT without an MVP mapping (32).

---

## 9. Points for ChatGPT independent review (FSD-G0)

1. Whether the CLI-only Operator and the no-self-registration account model satisfy D-01 without needing outbound email. See R-MVP-09.
2. Whether the two SECURITY DEFINER functions are the minimum needed for invitation acceptance and membership administration.
3. Whether reverting a proposal to `PENDING_APPROVAL` on confirmer revocation or material profile change is the right canonical-state reading of BRS-MVP M-05 "requires reconfirmation".
4. Whether `material_hash` (ledger designation, fiscal period, tax registrations) is the right scope for profile-driven invalidation (m-06).
5. The cross-source economic-event grouping rule in FC-03.05: system suggestion plus member confirmation, with no automatic merge (AT-005 caution).
6. The 149 RTM rows mapped only at group level: they are labelled `GROUP_ONLY_NOT_INDIVIDUALLY_VALIDATED` and are not claimed as adequate.
7. (0.2) The F-01/F-02 contract in §3A: in particular the validated-context helper as the single policy primitive, the `tfai_svc` owner role, the company-row lock for membership changes, and the pre-provisioned-account acceptance path.

---

## 10. Change log

| Version | Date | Change |
|---|---|---|
| 0.1 | 2026-11-24 | Initial compact candidate. |
| 0.2 | 2026-11-25 | F-01/F-02 corrections: §2 accounts and entitlements; §3 rows for company, membership, invitation, entitlement, instance, audit; §3 isolation summary; new §3A normative contract; FC-01.01–01.09 corrected; FC-01.02 and FC-01.12 added; §8 sprint status. No other section changed. |
