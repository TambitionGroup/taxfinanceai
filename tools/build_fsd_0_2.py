#!/usr/bin/env python3
"""Regenerate docs/TFAI_FSD_MVP_0.2_Candidate.md from the 0.1 baseline and the correction contract (targeted, anchor-checked replacements). Run from the repository root."""
import re,sys
src=open('docs/baseline_0.1/TFAI_FSD_MVP_0.1_Candidate.md',encoding='utf-8').read()
s=src
def rep(old,new,count=1):
    global s
    if s.count(old)!=count: sys.exit(f"anchor count {s.count(old)} != {count}: {old[:70]!r}")
    s=s.replace(old,new)

rep('# TFAI-FSD-MVP 0.1 — Compact Functional Specification (Candidate)','# TFAI-FSD-MVP 0.2 — Compact Functional Specification (Candidate)')
rep('| Author | Claude (lead functional analyst). **Not independently reviewed.** ChatGPT independent review is required before FSD-G0 (MVP). |\n| Date | 2026-11-24 |\n| Status | PROPOSED. Not approved, implemented or tested. All tests NOT_EXECUTED. |',
    '| Author | Claude (lead functional analyst and builder). **Not independently reviewed.** ChatGPT independent review is required before FSD-G0 (MVP). |\n| Date | 2026-11-25 (0.2); 2026-11-24 (0.1) |\n| Status | PROPOSED. §2, §3, §3A and FC-01 corrected for F-01/F-02 and implemented in DEV-06A Sprint 01 (B-01 to B-03); see TEST 0.2 for executed results. Every other section is unchanged from 0.1 and remains NOT_EXECUTED. FSD-G0 NOT_APPROVED. |\n| Correction authority | TFAI-DEC-MVP-DEV-06A / 1.0; TFAI-MVP-REV-CHATGPT-001 F-01, F-02 (`39d617ef…c0b6`). F-03 to F-08 remain OPEN. |')
rep('| Companions | `TFAI_RTM_MVP_0.1_Candidate.csv` (385 rows); `TFAI_TEST_MVP_0.1_Candidate.csv` (109 assertions) |',
    '| Companions | `TFAI_RTM_MVP_0.2_Candidate.csv`; `TFAI_TEST_MVP_0.2_Candidate.csv`; `TFAI_F01_F02_Correction_Contract.md` |\n| Predecessor | FSD 0.1 `11bec550300306bb0f7f3124f541f36c8835fa4f355b3f30327bf0faf4ebaaa3` (preserved in `docs/baseline_0.1/`) |')

# §2 actors
rep("| Operator | **CLI-only.** Runs management commands on the host. **No web account**, and no web user ever has `is_staff` or `is_superuser`. | Install, bootstrap, backup, restore, upgrade. Outside RLS guarantees (R-MVP-01). |",
    "| Operator | **CLI-only** technical identity (database role `tfai_migrator`). Runs management commands on the host. **No web account**; a database CHECK forbids `is_staff`/`is_superuser` on every web user. Not a business role. | Install, bootstrap, account provisioning, creation entitlements, backup, restore, upgrade. Sees no tenant rows by default (no tenant policies). Outside RLS guarantees as a trusted host identity (R-MVP-01). |")
rep("""**Account creation.** There is no open self-registration. A web account is created only:
- by the Operator CLI (`tfai create_user`, for the first user of an installation), or
- at invitation acceptance (FC-01.05).""",
"""**Account creation (F-02 corrected).** There is no self-registration route, and the runtime database role has no INSERT on `auth_user`. A web account is created **only** by the Operator CLI: `tfai_bootstrap` (first user) and `tfai_provision_user` (afterwards). Invitation acceptance **never** creates an account: the intended recipient must already hold a provisioned account and be signed in (pre-provisioned account path). In DEV-06A every account is synthetic.

**Creation entitlement (F-02 corrected).** Company creation is gated by an installation-level entitlement granted only by the Operator CLI (`tfai_entitlement`): `COMPANY_CREATE` (create own company, become its Owner) and `CPA_CLIENT_CREATE` (create an `OWNER_PENDING` client with CPA membership only). An entitlement is not a tenant role, grants no access to any company and cannot be self-granted. A user without entitlement cannot create a company (BRS-MVP matrix: User — No).""")
rep("- Acceptance requires an authenticated session whose verified-at-acceptance email equals `intended_email`, and the account must not already be a member.",
    "- Acceptance requires an authenticated session whose **account email** (Operator-provisioned, not verified by the product) equals `intended_email` case-insensitively, and the account must not already hold an ACTIVE membership in the company (no self-promotion through invitations). The CPA cannot name its own email as the intended first Owner (`E-INV-SELF`). The inviter must still hold the required membership at acceptance.")

# §3 data model rows
rep("| `company` | id, legal_name, workspace_state (`OWNER_PENDING`/`ACTIVE`), created_by, profile_version_current | Policy keyed by membership of `app.user_id` |",
    "| `company` | id, legal_name, workspace_state (`OWNER_PENDING`/`ACTIVE`), created_by, created_at, profile_version_current | Runtime SELECT only; validated-context or own-ACTIVE-membership policy (§3A). Writes only via §3A functions |")
rep("| `membership` | company_id, user_id, role, status (`ACTIVE`/`REVOKED`), granted_by, identity_assurance | Unique active (company_id, user_id); last-active-Owner trigger |",
    "| `membership` | company_id, user_id, role, status (`ACTIVE`/`REVOKED`), identity_assurance (`COMPANY_CREATOR`/`INVITE_TOKEN_ONLY`), granted_by, created_at, revoked_by, revoked_at | Unique ACTIVE (company_id, user_id); role CHECK exactly OWNER/USER/CPA; non-recursive policy; company-row lock + deferred last-Owner backstop |")
rep("| `invitation` | company_id, token_sha256, intended_email, role, expires_at, consumed_at, created_by | Read only through the `accept_invitation` SECURITY DEFINER function |",
    "| `invitation` | company_id, kind (`FIRST_OWNER`/`MEMBER`), token_sha256, intended_email, role, expires_at, consumed_at, consumed_by, created_by | Runtime has no write and no SELECT on `token_sha256`; metadata visible to Owner or creator; written only by §3A functions |\n| `entitlement` | user_id, kind (`COMPANY_CREATE`/`CPA_CLIENT_CREATE`), granted_at | Installation-level (not tenant); runtime reads own rows only; written only by the Operator CLI |\n| `instance` | singleton: installed_at, instance_epoch, mode | Non-tenant; Operator CLI writes; runtime SELECT |")
rep("| `audit_event` | company_id (nullable for instance events), seq, actor, action, subject_ref, before/after digest, at | Runtime INSERT only |",
    "| `audit_event` | company_id (nullable for instance events), id, actor_user_id, actor_kind, action, subject_ref, detail, at | Runtime INSERT (as itself, own context company or instance-level) and SELECT of context company; UPDATE/DELETE/TRUNCATE rejected by trigger for every role. B-08 hardening (T05-10) still open |")

# §3 tenant isolation implementation block
start=s.index('**Tenant isolation implementation (MJ-01, as specified in Architecture 0.2):**')
end=s.index('---\n\n## 4. State machines')
iso='''**Tenant isolation implementation (MJ-01; corrected for F-01 in 0.2).** Summary; the normative text is §3A.
- **Roles:** `tfai_migrator` owns objects (migrations, Operator CLI); `tfai_app` is the runtime LOGIN role, owns nothing, NOSUPERUSER, NOBYPASSRLS; `tfai_svc` is NOLOGIN and owns the SECURITY DEFINER functions. No role has BYPASSRLS. Every tenant table has `ENABLE` + `FORCE ROW LEVEL SECURITY`.
- **Tenant-specific tables:** `USING (company_id = (SELECT tfai_ctx_company_id()))`; the helper returns `app.company_id` only when it is a well-formed UUID **and** the context user holds an ACTIVE membership in it. Missing, malformed, forged or revoked context ⇒ NULL ⇒ 0 rows, never a cast error.
- **Own-membership bootstrap (`membership`, `company`):** without validated company context, the caller's own rows only; with validated context, that company's rows only. No policy evaluates its own table through the caller's policy (non-recursive).
- **Request middleware:** one transaction per request; clear context; `set_config('app.user_id', …, true)`; for routes with `company_id`, verify the caller's own ACTIVE membership (else identical 404 + DENY audit); `set_config('app.company_id', …, true)`; dispatch. Transaction-local settings vanish at commit, so persistent connections never carry context.
- **SECURITY DEFINER:** context helpers plus the five tenancy functions of §3A.3; owner `tfai_svc`; `SET search_path = pg_catalog, pg_temp`; schema-qualified references; EXECUTE revoked from PUBLIC and granted to `tfai_app` only. No generic application bypass.
- **AI calls:** unchanged from 0.1 (outside DB transactions; short result transaction rechecks membership, policy and epoch). Not implemented in B-01 to B-03.

'''
contract=open('docs/TFAI_F01_F02_Correction_Contract.md',encoding='utf-8').read()
csec=contract[contract.index('## 2. Database roles'):contract.index('## 9. Assertions to execute')]
csec=re.sub(r'^## (\d)\. ', lambda m: f'### 3A.{int(m.group(1))-1} ', csec, flags=re.M)
csec=csec.replace('(F-02)','(F-02)').replace('(§3)','(§3A.2)').replace('§2–§4 below','§3A.1–§3A.3').replace('(§5)','(§3A.4)')
s=s[:start]+iso+'---\n\n## 3A. Tenancy security contract (F-01/F-02 corrections, normative)\n\nSource: `TFAI_F01_F02_Correction_Contract.md` (written before B-02/B-03 code; commit `3bec1d0`). Assertions T01-14 to T01-23 in TEST 0.2.\n\n'+csec+s[end:]

# FC-01 rows
rep("| 01.01 bootstrap (CLI) | Operator | Empty installation | Instance row; first web user created; no web superuser | E-BOOT-EXISTS | T12-01, T01-12 |",
    "| 01.01 bootstrap (CLI) | Operator | Empty installation | Instance row; first web user created (never staff/superuser, DB CHECK); OPERATOR audit | E-BOOT-EXISTS | T12-01, T01-12 |\n| 01.02 provision account / entitlement (CLI) | Operator | — | Synthetic web account; `COMPANY_CREATE`/`CPA_CLIENT_CREATE` grant or revoke; OPERATOR audit | E-USER-EXISTS, E-USER-NOT-FOUND | T01-16 |")
rep("| 01.03 create company (self) | Authenticated user | — | Company `ACTIVE`; caller `OWNER` | — | T01-08 |",
    "| 01.03 create company (self) | Authenticated user with entitlement `COMPANY_CREATE` | — | `tfai_create_company`: company `ACTIVE`; caller sole `OWNER` (`COMPANY_CREATOR`) | E-AUTH-REQUIRED, E-AUTH-ENTITLEMENT, E-INPUT-NAME | T01-16, T01-17 |")
rep("| 01.04 create client (CPA) | Authenticated user | — | Company `OWNER_PENDING`; caller `CPA`; first-Owner invitation; token shown once | — | T01-07 |",
    "| 01.04 create client (CPA) | Authenticated user with entitlement `CPA_CLIENT_CREATE` | Intended Owner email ≠ caller's | `tfai_create_client_company`: company `OWNER_PENDING`; caller `CPA` only; one `FIRST_OWNER` invitation; token shown once, SHA-256 stored | E-AUTH-ENTITLEMENT, E-INV-SELF, E-INPUT-* | T01-07, T01-16 |")
rep("| 01.05 accept invitation | Authenticated intended recipient | Token valid, unconsumed, unexpired; email equal; not already a member | Membership with invited role; first Owner sets company `ACTIVE`; token consumed | E-INV-INVALID, E-INV-EXPIRED, E-INV-RECIPIENT, E-INV-MEMBER | T01-08, T01-09 |",
    "| 01.05 accept invitation | Signed-in, pre-provisioned intended recipient | Token valid, unconsumed, unexpired; account email equal; no ACTIVE membership; inviter still entitled (CPA member for FIRST_OWNER, ACTIVE Owner for MEMBER) | `tfai_accept_invitation` (row-locked, atomic): membership `INVITE_TOKEN_ONLY`; FIRST_OWNER sets company `ACTIVE`; token consumed | E-INV-INVALID, E-INV-EXPIRED, E-INV-RECIPIENT, E-INV-MEMBER | T01-08, T01-09 |")
rep("| 01.06 invite member | Owner | Company `ACTIVE` | Invitation for `OWNER`/`USER`/`CPA` | E-AUTH-ROLE, E-ROLE-INVALID | T01-11, T01-13 |",
    "| 01.06 invite member | Owner | Validated context = target company; company `ACTIVE` | `tfai_invite_member`: `MEMBER` invitation for exactly `OWNER`/`USER`/`CPA` | E-ROLE-INVALID, E-NOT-FOUND, E-AUTH-ROLE, E-WS-PENDING, E-INPUT-* | T01-11, T01-13, T01-19, T01-21 |")
rep("| 01.07 change role / revoke | Owner | Target is not the caller; not the last active Owner | Membership updated; FC-05.06 cascade; access denied from next request | E-AUTH-ROLE, E-AUTH-SELF-ROLE, E-AUTH-LAST-OWNER | T01-10, T01-11, T12-04 |",
    "| 01.07 change role / revoke | Owner (re-read after company-row lock) | Validated context; company `ACTIVE`; no self role change; result keeps ≥ 1 ACTIVE Owner | `tfai_change_membership`: REVOKE (row kept, `REVOKED`) or CHANGE_ROLE; access denied from next request. FC-05.06 cascade deferred to B-06 | E-AUTH-ROLE, E-AUTH-SELF-ROLE, E-AUTH-LAST-OWNER, E-ROLE-INVALID, E-NOT-FOUND, E-WS-PENDING | T01-10, T01-11, T01-19, T01-20, T12-04 |")
rep("| 01.08 request context | — | Authenticated; active membership in requested company | Transaction-local context set; otherwise 404 | E-NOT-FOUND | T01-01…T01-06 |",
    "| 01.08 request context | — | Authenticated; active membership in requested company | Transaction-local context set; otherwise identical 404 and DENY audit | E-NOT-FOUND | T01-01…T01-06, T01-22 |")
rep("| 01.09 admin guard | — | — | Django admin unregistered for company models; no staff/superuser web users | — | T01-12 |",
    "| 01.09 admin guard | — | — | Django admin not installed (system check `tfai.E002`); no admin route; DB CHECK forbids staff/superuser; no self-registration route; loopback-only `ALLOWED_HOSTS` (`tfai.E001`) | — | T01-12, T01-23 |\n| 01.12 authority matrix | — | — | `tenancy.authority.require(tenant, action)`: BRS-MVP matrix for three roles; `OWNER_PENDING` permits draft preparation only. Mandatory for B-04+ protected actions | E-AUTH-ROLE, E-WS-PENDING | T01-07, T01-08, T01-21 |")

# backlog status note
rep("## 8. Prioritized development backlog (contingent on DEV-G0; P0 first)",
    "## 8. Prioritized development backlog (contingent on DEV-G0; P0 first)\n\n**Sprint 01 status (DEV-06A):** B-01, B-02, B-03 Implemented and Tested on PostgreSQL 17.12 (synthetic data, local Git); not Accepted. Sub-assertions that need B-04/B-06 are BLOCKED (TEST 0.2). B-04 onward NOT_STARTED.")
# §9 add item
rep("6. The 149 RTM rows mapped only at group level: they are labelled `GROUP_ONLY_NOT_INDIVIDUALLY_VALIDATED` and are not claimed as adequate.",
    "6. The 149 RTM rows mapped only at group level: they are labelled `GROUP_ONLY_NOT_INDIVIDUALLY_VALIDATED` and are not claimed as adequate.\n7. (0.2) The F-01/F-02 contract in §3A: in particular the validated-context helper as the single policy primitive, the `tfai_svc` owner role, the company-row lock for membership changes, and the pre-provisioned-account acceptance path.\n\n---\n\n## 10. Change log\n\n| Version | Date | Change |\n|---|---|---|\n| 0.1 | 2026-11-24 | Initial compact candidate. |\n| 0.2 | 2026-11-25 | F-01/F-02 corrections: §2 accounts and entitlements; §3 rows for company, membership, invitation, entitlement, instance, audit; §3 isolation summary; new §3A normative contract; FC-01.01–01.09 corrected; FC-01.02 and FC-01.12 added; §8 sprint status. No other section changed. |")
open('docs/TFAI_FSD_MVP_0.2_Candidate.md','w',encoding='utf-8').write(s)
print("ok", len(src), len(s))
