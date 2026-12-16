# WP-00 build note: engineering base and OR-13 single-user cleanup

| Field | Value |
|---|---|
| Work packet | WP-00 of release R1a (`governance/decisions/TFAI-DEC-REBASELINE-001.md` D-13; Owner approval `governance/decisions/TFAI-DEC-BASELINE-V1-001.md`) |
| Design baseline | FSD 1.0 (`docs/design/TFAI_FSD_1.0.md`), Part C D-04 (OR-13 removals), FU-35; acceptance criteria `docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv` (SET-001, SET-002, SET-012) |
| Status | IMPLEMENTED and builder-TESTED on `r1a/wp-00-engineering-base` (local PostgreSQL 17). Nothing deployed; QA Neon and QA Worker steps BLOCKED until separately authorized. Not independently reviewed; not accepted |
| Data | Synthetic only |

This note covers the OR-13 single-user cleanup (plan item 2), the scope guard with the DRAFT marker (plan item 3) and the Daily Log template with the Status view (plan item 4). The other WP-00 items (evidence and release records, upgrade and rollback, ID-consistency check, issue log, R0 baseline record) are described in their own sections as they are added.

## 1. OR-13 single-user cleanup

| D-04 / FSD | Implemented |
|---|---|
| One role (SET-002) | Migration `tenancy/0013_wp00_single_user` (`tenancy/sql/wp00_single_user.sql`): every `tfai_membership.role` is `OWNER` (CHECK constraint, also for the superuser; Django choices `OWNER` only); every `tfai_authority` row is `{OWNER}` (CHECK); the CPA-conclusion insert policy uses `OWNER`. `tenancy/authority.py` mirrors it |
| R0 rows | Non-`OWNER` memberships become `OWNER` with an audit row `MEMBERSHIP_ROLE_FROZEN`; an `OWNER_PENDING` company with an `ACTIVE` membership becomes `ACTIVE` with an audit row `COMPANY_ACTIVATED_SINGLE_USER`. Nothing is deleted; invitation, provider-policy and settings history stays read-only |
| Fail-closed precondition | If more than one account holds an `ACTIVE` membership, or more than one account is active, the migration raises `E-SECOND-USER` (SQLSTATE `TFA01`, DETAIL with the counts and "Nothing was changed", HINT pointing to `release/upgrade.md` P-3) before any change. The same check runs in `tfai_bootstrap` and `tfai_provision_user` |
| Removed tools (SET-012) | Catalogue rows deleted: `member_invite`, `invitation_accept`, `membership_change`, `member_list`, `company_create_client`, `provider_policy_get`, `provider_policy_set`. The database answers `E-UNKNOWN-TOOL`, the Worker `E-TOOL-UNKNOWN` (`worker/src/tools.js` RETIRED list). `EXECUTE` revoked from `tfai_app` and `PUBLIC` on the tool functions and on `tfai_create_client_company`, `tfai_invite_member`, `tfai_accept_invitation`, `tfai_change_membership` |
| Entitlement | `CPA_CLIENT_CREATE` retired (`tfai_entitlement` answers `E-ENTITLEMENT-RETIRED`); `COMPANY_CREATE` kept |
| Settings requests | `settings_change_propose` and `settings_change_decide` accept only the `PROFILE` and `LEDGER` kinds; `PROVIDER_POLICY` and `MEMBERSHIP` give `E-INPUT-KIND`. Both tools are replaced in WP-01 (FC-01.15) |
| Web tier (test harness) | Invitation, acceptance and role-change views, URLs, forms and templates removed |
| Schema head | 5 (`tfai_instance.schema_head` default and existing row; `worker/wrangler.toml` `SCHEMA_HEAD_MIN`/`MAX` = 5), so an R0 Worker build is refused against a WP-00 database |
| Docs | README (provisioning, flows), runbook (one Google test user, one account, smoke steps 5 and 6, A-1 verifier sentence) |

## 2. Builder interpretations (stated for the reviewer)

1. **`tfai_tool_member_list` stays executable by `tfai_app`.** Its catalogue row is removed, but `full_export` builds `members.json` with it, and FSD 1.0 keeps `members.json` in the export. A test asserts both facts.
2. **The harness still creates several accounts.** Isolation, concurrency and refusal tests need a second person (another company's Owner, a non-member). The harness creates them directly; every membership it creates is `OWNER`. Fixtures named `USER-*` or `CPA-*` are Owners of their companies now; a non-member fixture `OUTSIDER` replaces them where a test needs an authority refusal (`E-AUTH-OWNER`).
3. **Revocation has no product path.** Tests revoke a membership with a direct superuser update (`tests/fixtures.py revoke_member`).
4. **The provider policy has no product path until WP-07.** FU-35 fixes the policy to the supported hosts. Tests that need a policy version write it through the frozen function in the actor's context (`tests/fixtures.py set_policy`). R0 ran that function as the runtime role under company RLS (its version number is per company), so the harness grants `EXECUTE` on the set and get functions to `tfai_app`, runs the function with `SET LOCAL ROLE tfai_app`, and revokes the grant again before the transaction commits. `tfai_app` never holds the grant outside that transaction.
5. **`SET CONSTRAINTS ALL IMMEDIATE` in the migration.** The deferred Owner backstops must run before Django alters `tfai_membership` in the same transaction; otherwise PostgreSQL refuses the `ALTER TABLE` ("pending trigger events").
6. **`OWNER_PENDING` is an R0 history state.** No path creates it now (only `company_create_client` did).
7. **Offboarding revokes nothing.** `company_offboard` still runs its revocation step; with one role there is no non-Owner membership, so `revoked` is empty.
8. **Residual, for review and WP-01.** `tfai_account --reactivate` (Operator) can re-enable a deactivated second account. It is not guarded, because the harness relies on several accounts. A product guard belongs with the WP-01 settings and account work.
9. **New pytest marker `req`.** WP-00 tests carry `@pytest.mark.req("<register ID>")` with the R1 requirement ID (register rev 1.0). The `tid` marker stays for TEST 0.3 IDs; `tools/derive_test_status.py` refuses IDs without a TEST 0.3 row, so R1 IDs cannot use it. `tests/conftest.py` records `reqs` in the run record.

## 3. Changed and retired tests

R0 tests that exercised removed behaviour were converted where the behaviour has a single-user equivalent and retired otherwise. `tests/coverage_declarations.csv` follows the collected markers: rows whose every case was retired are removed (T01-07.1, T01-08.1, T01-09, T01-10, T01-11, T01-18); rows that lost part of their cases are `PARTIAL` with the retired part named as "retired by FSD 1.0 D-04 (WP-00, one user and one role)" (T01-20, T01-21, T01-24, T01-25, T01-28, T01-29, T05-17, T05-24, T09-14, T10-01).

| Module | Retired (removed behaviour) | Converted (new name) |
|---|---|---|
| `test_b03_membership` | invitation paths (T01-08.1, T01-09), CPA client company (T01-07.1), grant/revoke/role change (T01-10, T01-11), member listing (T01-18), concurrent revocation (T01-20), membership change to inactive Owners (T01-29), pending-workspace forged-Owner guard (T01-21), invitation token responses (T01-25), role enum of three | `test_role_check_constraint_accepts_only_owner_even_for_superuser` (T01-13), `test_revoked_member_cannot_act` (T01-19), `test_company_form_is_no_store` (T01-25) |
| `test_c01_concurrency` | invite/accept vs deactivation (×3), inviter inactive, promotion race, owner change vs deactivation, repeated revoke vs deactivation | company creation vs deactivation (both orders), direct revocation then deactivation, repeated creation vs deactivation (T01-24, T01-29) |
| `test_b06_concurrency` | approve and attest vs confirmer revocation (T05-17) | — |
| `test_b06_proposals` | role-change half of T05-24 | `test_only_a_member_can_decide_and_every_member_is_an_owner` (T01-07.2, T05-01), `test_account_deactivation_supersedes_atomically` (T05-24) |
| `test_b09_workspace` | invitation flow, CPA client company (T10-01) | `test_views_are_usable_by_every_member_and_every_member_is_offered_every_company_tool` |
| `test_s03r_corrections` | provider-policy races (T09-14) | `test_s03r07_a_skill_change_and_a_result_serialize` |
| `test_b08_exceptions`, `test_b12_coverage`, `test_b13_workpapers`, `test_b15_delivery`, `test_b18_settings`, `test_b20_export`, `test_h2_i1_custody`, `test_h2_i2_custody`, `test_s02r_b08` | role refusals (`E-AUTH-ROLE` for USER or CPA) | renamed to the single-user statement (T04-10…12, T05-11, T06-03, T06-04, T01-28, T12-04); a revoked member's late write now gives `E-NOT-FOUND`; a pending workspace's high-risk resolution gives `E-WS-PENDING` |
| `test_b04_sources`, `test_b07_ledger`, `test_b05_banking`, `test_b10_skills`, `test_b17_handoff`, `test_b19_release`, `test_d15_corrections`, `test_b19_backup`, `test_b23_manual_provider`, `test_h1_api`, `test_h1_sources`, `test_h2_i4_hardening`, `test_h2_i5_admission`, `test_s02r_integrity`, `test_b02_isolation`, `test_b11_inventory` | `USER-*` `E-AUTH-ROLE` lines; removed routes and tools in the inventories | revocation and provider policy through the harness helpers; `OUTSIDER` for `E-AUTH-OWNER`; schema head 5 |
| `test_b16_skill_v2` | the USER and CPA activation refusals | `test_draft_cannot_run_and_an_owner_activates_only_the_delta_shown` (T08-04); the RLS check inserts as another company's Owner |
| `test_b18_settings` | `PROVIDER_POLICY` and `MEMBERSHIP` requests (now `E-INPUT-KIND`) | a refused apply uses an invalid `PROFILE` currency (`E-CURRENCY`); applying a decided request gives `E-STATE-TRANSITION`; the RLS update runs as another company's Owner |
| `test_h1_sources` | — | the history order without the role-refusal rows |
| `test_h2_i3_export` | the USER and CPA export refusals | `test_export_open_freezes_package_and_inventory` |
| `test_h2_i4_hardening` | — | the company change in the reconciliation fixture is a profile change instead of an invitation |
| `test_rev012_corrections` | the R04 offboarding race against a non-Owner revocation (T05-11 case) | — |
| `test_b06_proposals` (guard) | — | the guarded insert is tried by another company's Owner (no row) and by a direct `VALUES` insert (`InsufficientPrivilege`) |
| `test_worker` | — | the Worker suite has 27 tests (OPS-013 Status view added) |

New: `tests/test_wp00_single_user.py` (SET-001, SET-002, SET-012): constraint and authority, removed tools and functions, settings kinds, provisioning and bootstrap refusal of a second user, retired entitlement, no web route for membership changes, and the migration on R0 data (conversion with audit rows and nothing deleted; fail-closed stop with every row unchanged).

## 4. Scope guard and DRAFT marker (FU-24; CORE-003, CORE-016; AT-065)

| Item | Implemented |
|---|---|
| Registry | `governance/TFAI_Scope_Guard.json` (schema `tfai-scope-guard/1`), reviewed in Git. It classifies every acting surface with one effect class: the 83 catalogue tools, the 17 Worker web operations, the 14 local harness routes, the scheduled jobs (none) and the 32 Operator commands. Permitted classes: `READ`, `RECORD`, `DECISION`, `USER_ATTESTATION`, `CONFIGURE`, `EXPORT_TO_USER`, `CUSTODY`, `AUTHENTICATION`, `ADMINISTER`, `TOOL_DISPATCH`, `METADATA`, `HEALTH`. Forbidden: `FILE`, `LEDGER_POST`, `PAYMENT`. Host allowlist: the Google sign-in, Drive and Docs hosts and `api.github.com`; forbidden host patterns cover CRA, Ontario, ledger, payment and e-filing services |
| Check | `tools/scope_guard.py` builds the live inventory (catalogue rows from the database, harness routes from the URLconf, Worker routes and `https://` hosts from `worker/src`, cron triggers from `worker/wrangler.toml` and scheduled handlers, and for each Operator command the hosts its import closure can reach) and checks it against the registry. Any unclassified entry, stale entry, forbidden or unknown effect class, host outside the allowlist, forbidden allowlisted host, read-only tool declared as writing (or the reverse) or difference between declared and source hosts is a violation |
| DRAFT marker | `operations/migrations/0011_wp00_scope_guard` (`operations/sql/wp00_scope_guard.sql`): `tfai_draft_marker()` returns the canonical ASCII marker `DRAFT - prepared for CPA review - not filed`; `tfai_draft_marker_check(kind, file_name, content)` refuses with `E-DRAFT-MARKER` an output of a registered T2-related kind whose file name does not start with the exact marker bytes or whose content does not contain them. Other kinds pass; a NULL argument gives `E-INPUT-OUTPUT`. Both functions are owned by `tfai_svc` and `EXECUTE` is revoked from `PUBLIC`, so `tfai_app` cannot call them; R4 calls the check from the T2 output functions |
| T2 output-kind registry | Table `tfai_t2_output_kind` (kind, description, basis, created_at); empty until R4. `SELECT` for `tfai_svc` only; no `INSERT` for `tfai_app` or `tfai_svc` (kinds are added by migration) |

Tests (`tests/test_wp00_scope_guard.py`, marker `req`): the live inventory passes; an injected catalogue row, a forbidden effect (each of the three), a web operation that calls a payment host, a cron trigger with a scheduled handler, an Operator command whose imports reach a ledger host, and registry errors each fail with the named violation; the marker is the canonical ASCII string; a T2 output without the exact marker (none in the name, not at the start, not in the content, en dash, em dash, doubled space, lower case, upper case, no-break space) is refused while the exact marker passes; other kinds pass, a NULL argument is refused, and `tfai_app` can neither execute the check nor read or write the registry.

Builder interpretation: the registry records effect classes per surface, not per argument. A tool that can both read and write is declared with its writing class. The guard reads the Worker source by pattern (path comparisons, prefix dispatches, `path.match` patterns and the OAuth provider endpoints); a new routing style would need a pattern, and the stale-entry check makes a missed route visible as a registry entry without a live counterpart only if it was declared.

## 5. Daily Log template and Status view (FU-26; OPS-013)

| Item | Implemented |
|---|---|
| Rule | `CLAUDE.md` keeps the session rule (read at the start, append at the end, never copy it into Git) |
| Template | `governance/templates/TFAI_Daily_Log_Entry_Template.md`: the entry heading and the five sections (operating events, current status, open items, unfinished work, planned items), each empty. It names the Log by its Drive path only |
| Status view | `GET /app/status` in `worker/src/web.js`, signed-in only. It shows the Log's location by path (`TaxFinanceAI › 00-Operations › TaxFinanceAI Daily Log`) and a link built at run time from the Worker secret `DAILY_LOG_URL`. `dailyLogLink` accepts only an `https://docs.google.com/document/d/<id>` URL without credentials; anything else, or no secret, shows "not configured". The `/app/` page links to the view |
| No identifier in Git | `tests/test_wp00_daily_log.py` scans every tracked file for a Google document identifier (a synthetic one is a single repeated character) and checks the template's sections and empty bodies |

Tests: `tests/test_wp00_daily_log.py`; Worker test "OPS-013: the status view shows the Daily Log location by path; the link comes from the installation" (`worker/test/worker.test.mjs`, synthetic identifier, refused URLs); `DAILY_LOG_URL` is in the static no-secret-value list.
