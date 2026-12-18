# WP-00 build note: engineering base and OR-13 single-user cleanup

| Field | Value |
|---|---|
| Work packet | WP-00 of release R1a (`governance/decisions/TFAI-DEC-REBASELINE-001.md` D-13; Owner approval `governance/decisions/TFAI-DEC-BASELINE-V1-001.md`) |
| Design baseline | FSD 1.0 (`docs/design/TFAI_FSD_1.0.md`), Part C D-04 (OR-13 removals), FU-35; acceptance criteria `docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv` (SET-001, SET-002, SET-012) |
| Status | IMPLEMENTED and builder-TESTED (local PostgreSQL 17); merged to `main` by the Owner on 2026-12-17 (merge `51a1570`, branch head `a22cdfa`) and under the post-merge review TFAI-RR-R1A-WP00-001 (CHANGES_REQUIRED; corrections in §13). Owner-run QA with the builder's script on the QA Neon project and the QA Worker: `3cf6a4c` FAIL (a defect of the script's Worker check, §12.1); `341dee8` PASS in UPGRADE, INTERRUPT and WORKER (§12.2). No evidence record and no QA run covers `a22cdfa`: it adds to `341dee8` only the QA evidence, the licence, the CI workflow and an interpreter-path change in `tests/test_wp00_upgrade.py`; the automatic CI job `tests` passed on `a22cdfa` and on `51a1570` (GitHub check runs, builder evidence only, not recorded in `evidence/`). Independent verification not performed. Production untouched. Not accepted |
| Data | Synthetic only |

This note covers every WP-00 plan item after the approval record (item 1): the OR-13 single-user cleanup (item 2, sections 1 to 3), the scope guard with the DRAFT marker (item 3, section 4), the Daily Log template with the Status view (item 4, section 5), evidence and release records (item 5, section 6), upgrade and rollback (item 6, section 7), the ID-consistency check (item 7, section 8), the issue log (item 8, section 9) and the clean R0 baseline record (item 9, section 10).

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
| Registry | `governance/TFAI_Scope_Guard.json` (schema `tfai-scope-guard/1`), reviewed in Git. It classifies every acting surface with one effect class: the 83 catalogue tools, the 17 Worker web operations, the 14 local harness routes, the scheduled jobs (none) and the 33 Operator commands (with `tfai_upgrade_migrate`, section 7). Permitted classes: `READ`, `RECORD`, `DECISION`, `USER_ATTESTATION`, `CONFIGURE`, `EXPORT_TO_USER`, `CUSTODY`, `AUTHENTICATION`, `ADMINISTER`, `TOOL_DISPATCH`, `METADATA`, `HEALTH`. Forbidden: `FILE`, `LEDGER_POST`, `PAYMENT`. Host allowlist: the Google sign-in, Drive and Docs hosts and `api.github.com`; forbidden host patterns cover CRA, Ontario, ledger, payment and e-filing services |
| Check | `tools/scope_guard.py` builds the live inventory (catalogue rows from the database, harness routes from the URLconf, Worker routes, handlers, outbound calls and hosts from a token-level reading of `worker/src`, cron triggers and bindings from `worker/wrangler.toml`, and for each Operator command the hosts its import closure can reach) and checks it against the registry. Any unclassified entry, stale entry, forbidden or unknown effect class, host outside the allowlist, forbidden allowlisted host, read-only tool declared as writing (or the reverse) or difference between declared and source hosts is a violation. Since review finding WP00-REV-002 (§13) the Worker and the product's Python network capabilities are also closed surfaces pinned in the registry, constructs the analysis cannot follow are refused outright, and the network effects are limited at run time by explicit allowlists (`worker/src/egress.js`, `tfai_site/egress.py`); `python tools/scope_guard.py` runs the static part on its own |
| DRAFT marker | `operations/migrations/0011_wp00_scope_guard` (`operations/sql/wp00_scope_guard.sql`): `tfai_draft_marker()` returns the canonical ASCII marker `DRAFT - prepared for CPA review - not filed`; `tfai_draft_marker_check(kind, file_name, content)` refuses with `E-DRAFT-MARKER` an output of a registered T2-related kind whose file name does not start with the exact marker bytes or whose content does not contain them. Other kinds pass; a NULL argument gives `E-INPUT-OUTPUT`. Both functions are owned by `tfai_svc` and `EXECUTE` is revoked from `PUBLIC`, so `tfai_app` cannot call them; R4 calls the check from the T2 output functions |
| T2 output-kind registry | Table `tfai_t2_output_kind` (kind, description, basis, created_at); empty until R4. `SELECT` for `tfai_svc` only; no `INSERT` for `tfai_app` or `tfai_svc` (kinds are added by migration) |

Tests (`tests/test_wp00_scope_guard.py`, marker `req`): the live inventory passes; an injected catalogue row, a forbidden effect (each of the three), a web operation that calls a payment host, a cron trigger with a scheduled handler, an Operator command whose imports reach a ledger host, and registry errors each fail with the named violation; the marker is the canonical ASCII string; a T2 output without the exact marker (none in the name, not at the start, not in the content, en dash, em dash, doubled space, lower case, upper case, no-break space) is refused while the exact marker passes; other kinds pass, a NULL argument is refused, and `tfai_app` can neither execute the check nor read or write the registry.

Builder interpretation: the registry records effect classes per surface, not per argument. A tool that can both read and write is declared with its writing class. The first version read the Worker source by regular expressions and could miss a routing style it had no pattern for; review TFAI-RR-R1A-WP00-001 found that a gate (WP00-REV-002). §13 describes the closed surface that replaces it. The effect-class comparison is kept but is not by itself taken as proof of behaviour.

## 5. Daily Log template and Status view (FU-26; OPS-013)

| Item | Implemented |
|---|---|
| Rule | `CLAUDE.md` keeps the session rule (read at the start, append at the end, never copy it into Git) |
| Template | `governance/templates/TFAI_Daily_Log_Entry_Template.md`: the entry heading and the five sections (operating events, current status, open items, unfinished work, planned items), each empty. It names the Log by its Drive path only |
| Status view | `GET /app/status` in `worker/src/web.js`, signed-in only. It shows the Log's location by path (`TaxFinanceAI › 00-Operations › TaxFinanceAI Daily Log`) and a link built at run time from the Worker secret `DAILY_LOG_URL`. `dailyLogLink` accepts only an `https://docs.google.com/document/d/<id>` URL without credentials; anything else, or no secret, shows "not configured". The `/app/` page links to the view |
| No identifier in Git | `tests/test_wp00_daily_log.py` scans every tracked file for a Google document identifier (a synthetic one is a single repeated character) and checks the template's sections and empty bodies |

Tests: `tests/test_wp00_daily_log.py`; Worker test "OPS-013: the status view shows the Daily Log location by path; the link comes from the installation" (`worker/test/worker.test.mjs`, synthetic identifier, refused URLs); `DAILY_LOG_URL` is in the static no-secret-value list.

## 6. Evidence records and release record check (FU-14 §17; OPS-002, OPS-004, OPS-007, OPS-008, OPS-012)

| Item | Implemented |
|---|---|
| Evidence record | `tools/release_evidence.py record` writes one JSON file (schema `tfai-evidence-record/1`, `governance/schemas/TFAI_Evidence_Record.schema.json`, generated from the module) per run: record id, UTC time, the exact 40-character commit, register IDs, work packet, executor (role `BUILDER` or `INDEPENDENT`, name), environment (`LOCAL_CLUSTER`, `QA_NEON`, `QA_WORKER`, `REVIEW_ENVIRONMENT`, `PRODUCTION`, with versions), command, expected and actual result, status `PASS`, `FAIL`, `BLOCKED` or `NOT_EXECUTED`, the output file with its SHA-256, issue links, and the step (`BUILD`, `TESTS`, `MIGRATION`, `QA_DEPLOYMENT`, `BACKUP_CHECK`, `RESTORE_DRILL`, `ID_CONSISTENCY`) or test set (`API_MCP`, `PWA`, `SECURITY`, `FINANCIAL_INTEGRITY`, `UPGRADE_MIGRATION`, `BACKUP_RESTORE`, `INTERRUPTION_RECOVERY`, `ROLLBACK`) it covers. `BLOCKED` and `NOT_EXECUTED` need a reason; `PASS` and `FAIL` need the output file inside the repository. A record is created, never overwritten; a re-run of a failed run names it in `retest_of` |
| Derived status | The status of a step or test set is derived from the records at the release commit: a record for another commit (stale), or whose output file changed or is missing, is rejected and reported; the latest valid record decides; no record gives `NOT_EXECUTED`. A failed run stays listed with the record that resolved it; removing a failed record from a later release-record version is a violation |
| Release record | `governance/templates/TFAI_Release_Record_Template.json` (schema `tfai-release-record/1`): release, authorization, work packets, release commit, RTM diff link, evidence directory, evidence index, claimed status, timeline |
| PRE_DEPLOYMENT check | `check-release` lists every gap (no release commit, no RTM diff link, a step or test set not `PASS`) and every violation (index differs from the records, claimed status differs from the derived status). Gaps block only the deployment; the summary reads `passed N of 15; deployment allowed|blocked` |
| Five-step check | The timeline must hold PR, BUILDER_EVIDENCE, INDEPENDENT_REVIEW, OWNER_AUTHORIZATION and OWNER_ACCEPTANCE in that order, each once, with time, person, role, link and the release commit. The review must be `INDEPENDENT`; authorization and acceptance must be `OWNER`. A later step without its predecessor, an authorization before PRE_DEPLOYMENT passed, or a deployment without authorization is a violation. `--final` also requires every step |

Tests: `tests/test_wp00_release_evidence.py` (35 cases): writing and refusing records, stale and changed records, failed runs kept with their resolution, `BLOCKED` never reported as passed, a PRE_DEPLOYMENT gap blocking only the deployment, every five-step negative, schema and template consistency, the command line.

Builder interpretation: the evidence directory of a release is `release/<release>/evidence`; the R1a release record is created from the template when the first R1a release candidate exists and collects its own records at the release commit. Builder evidence of a pull request stays in the repository's builder-evidence folder: for WP-00, `evidence/r1a/wp00` (section 11).

## 7. Upgrade and rollback (FU-14 §17; OPS-002, OPS-007)

`release/upgrade.md` is the procedure; `release/upgrade.sh` and `release/rollback.sh` implement it with the new Operator command `tfai_upgrade_migrate`. Steps: PREFLIGHT, FENCE_ON (`tfai_maintenance --on`), BACKUP (`tfai_backup` and `tfai_backup_verify`, or a verified archive under 24 hours old), MIGRATE (every pending migration in one transaction), SMOKE (no pending migration; schema head equals the Worker's `SCHEMA_HEAD_MAX`; binding readable), FENCE_OFF. A failure leaves the fence on; `rollback.sh` either finds the migrations unchanged and turns the fence off, or restores the pre-upgrade archive into a new database with the previous release's code (`RESTORED_QUARANTINE`, every company quarantined) and checks that its applied migrations equal the pre-upgrade state. The upgraded database is never dropped.

Tests (`tests/test_wp00_upgrade.py`): each test installs the R0 release from tag `v0.1.0-phase1` into its own disposable database with synthetic R0 data, then (1) upgrades cleanly to schema head 5; (2) with a second active account stops with `E-SECOND-USER`, nothing changed, fence on, rollback not needed; (3) is killed inside the migration transaction, keeps the R0 migrations, rolls back without restore and upgrades again; (4) fails its smoke step after the commit and is restored with the R0 code into a new database in quarantine.

Builder interpretations:
1. The plan named "R0 plus an empty migration" as the minimum test; the tests use the real path from the R0 tag to the WP-00 head, which includes the WP-00 migrations.
2. `tfai_upgrade_migrate` is new: Django's `migrate` commits per migration, so it runs `migrate` inside one `transaction.atomic`. Its fault seam (`TFAI_UPGRADE_FAULT`) works only on `tfai_test_*` databases.
3. The restore case is builder-tested on the local cluster only. On Neon the restore target is created by the WP-09a runbook; QA Neon and QA Worker runs are BLOCKED until authorized.
4. Precondition P-3 (one user): an R0 installation with a second active account must have it revoked and deactivated before the upgrade; the migration refuses otherwise.
5. Migration `operations/0011_wp00_scope_guard` has a real reverse (it drops the marker functions and the registry table), because undoing `tenancy/0013` also undoes it; R0 migrations keep their no-op reverses. A rollback of a committed upgrade does not use reverses: it restores the pre-upgrade backup (§4 of `release/upgrade.md`).

## 8. ID-consistency check (REL-005)

`tools/id_consistency.py` scans the tracked code (product apps, `worker/src`, `tools`, `ops`, `release`) and tests (`tests`, `worker/test`) for register IDs: mentions in code, `req` markers (also module `pytestmark`), test names of the form `family_NNN`, and Worker test titles. Every ID must exist in the register (rev 1.0); an unknown ID fails the check. It writes `docs/design/TFAI_RTM_R1_Trace.csv` (Requirement_ID, Delivery_Release, Work_Packet, Code_Ref, Test_Ref) for the R1a and R1b rows of the RTM, and `--pre-deployment R1a [--work-packet WP-00]` fails while a row of that release (or packet) has no code or no test reference.

Tests: `tests/test_wp00_id_consistency.py` (the live scan passes and the trace file is current; every kind of unknown ID fails in a synthetic repository; known IDs give code and test references; a release row without references is a gap).

Builder interpretation: the approved RTM (`docs/rereview/stage1/TFAI_Requirements_Traceability_Matrix.csv`) is generated by `tools/rebaseline/rebaseline_v1.py` and is not edited, so that its `--check` still passes. The R1 code and test references live in the derived trace file; its diff in each pull request is the RTM diff. Historical generators (`tools/rebaseline/`, `tools/historical/`) and dated release folders are not scanned.

## 9. Issue log (FU-13; OPS-011)

| Item | Implemented |
|---|---|
| Record | GitHub Issues of this private repository with the label `tfai-issue`. The title starts with the stable id (`ISSUE-0001: …`); the body holds one field table (`<!-- tfai-issue/1 -->`): id, detected, component, affected release, severity, status (`OPEN`, `WORKAROUND`, `FIXED`, `VERIFIED`, `CLOSED`, `WONT_FIX`), description, evidence, root cause, workaround, instruction entry, target release, fix and pull request, test evidence, source |
| Index | `tools/issue_log.py --fetch` (read only) writes the snapshot `Engineering_Knowledge/06-Known_Issues/issues.json` (number, link, state, title and fields only, no user names) and generates `Engineering_Knowledge/06-Known_Issues/Issue_Log.md` from it |
| Check | `tools/issue_log.py` (offline): every field present; the title carries the id; GitHub state and status agree; a FIXED, VERIFIED or CLOSED issue names its fix and pull request and its regression evidence; a WONT_FIX issue names the decision; ids unique and without gaps; the index equals the generated one; no credential or private data (private keys, tokens, cloud keys, credential assignments, connection strings with a password, e-mail addresses other than `.invalid` or example domains, record UUIDs, Drive or document ids, Neon endpoints, long digit runs, IP addresses) |
| Carried R0 issues | KI-01…KI-20 (`docs/golive/TFAI_Phase1_Known_Issues.md`) and UL-001…UL-006 (`docs/golive/TFAI_Phase1_Usage_Issue_Log.md`) are ISSUE-0001…ISSUE-0026 (GitHub #20…#45). Their text is summarized without identifiers; each names its source row at commit 03987cf. KI-06, KI-14, KI-15, KI-17 and KI-18 were already resolved in R0 and are closed with their fix and evidence. The historical `TFAI-ISSUE-001…004` in `Engineering_Knowledge/06-Known_Issues/README.md` stay as they are |

Tests: `tests/test_wp00_issue_log.py` (the committed snapshot and index pass and carry every KI and UL row; body round trip; pull requests and unlabelled issues excluded; each incomplete, inconsistent or private record fails; synthetic addresses and dates pass; a stale or edited index fails).

Builder interpretation: severity, status and target release of the carried issues are the builder's reading of the source rows: ISSUE-0009 (KI-09, recovery drill and backup attestation) is HIGH with target R1a WP-09a; ISSUE-0026 (UL-006, PDF statements cannot be imported) is HIGH with target R1a WP-03; the others are UNPLANNED until the Owner assigns them. The instruction-entry field reads "none" until the AI instruction file of FU-12 exists.

## 10. Clean R0 baseline at the R1 base commit (plan item 9)

`docs/rereview/stage3/results/R0_baseline_R1_base.txt`: at 03987cf (product code equal to tag `v0.1.0-phase1`) with the full Git history, the whole suite gave 759 passed, 5 skipped, 0 failed (local PostgreSQL 17.12, Python 3.12.3). A first run on a shallow clone gave 10 false failures in the review-chain tests, which read Git history; the record states it. The 2026-12-11 record `R0_baseline.txt` (4 failed) is kept unchanged.

## 11. Builder test results (local PostgreSQL 17.12, Python 3.12.3, Node 22)

| Commit | Run | Result | Evidence |
|---|---|---|---|
| `dc4a51f` | Whole suite (`ops/run_tests.sh`) | 3 failed, 837 passed, 5 skipped: `test_b11_inventory` (the Operator command allowlist lacked `tfai_upgrade_migrate`) and two `test_wp00_single_user` tests (operations 0011 had a no-op reverse). Fixed in `82b202b` | `evidence/r1a/wp00/full_suite_dc4a51f.log`, FAIL record |
| `82b202b` | Whole suite | 840 passed, 5 skipped, 0 failed (skips: no Docker daemon; no PostgreSQL server binaries on PATH for the throwaway-cluster tests) | `evidence/r1a/wp00/full_suite_82b202b.log`, PASS record (`retest_of` the FAIL record) |
| `82b202b` | `tests/test_wp00_upgrade.py -v` | 4 passed (test sets UPGRADE_MIGRATION, INTERRUPTION_RECOVERY, ROLLBACK; local cluster only) | `evidence/r1a/wp00/upgrade_tests_82b202b.log` |
| `82b202b` | `tools/id_consistency.py --pre-deployment R1a --work-packet WP-00`; `tools/issue_log.py` | ID_CONSISTENCY PASS; ISSUE_LOG PASS (26 issues) | `evidence/r1a/wp00/checks_82b202b.log` |
| `82b202b` | QA Neon migration; QA Worker deployment | BLOCKED: the Owner authorized local tests only; a QA run needs a separate authorization and an Owner-run script (the builder container cannot reach the Cloudflare API) | BLOCKED records |
| `1038f8c` | Whole suite | 842 passed, 5 skipped, 0 failed (same skips) | `evidence/r1a/wp00/full_suite_1038f8c.log`, PASS record |
| `1038f8c` | `tests/test_wp00_upgrade.py -v` | 6 passed (adds the two QA backup-skip cases) | `evidence/r1a/wp00/upgrade_tests_1038f8c.log` |
| `1038f8c` | `tools/id_consistency.py --pre-deployment R1a --work-packet WP-00`; `tools/issue_log.py` | ID_CONSISTENCY PASS; ISSUE_LOG PASS (27 issues) | `evidence/r1a/wp00/checks_1038f8c.log` |
| `1038f8c` | `release/qa/qa_run.sh` builder dry run 3 on a simulated QA project (§12) | UPGRADE PASS, INTERRUPT PASS; Worker phase calls made, its HTTP checks unreachable from the builder container | `evidence/r1a/wp00/qa_dry_run_3.log` |
| `1038f8c` | QA Neon migration and interruption; QA Worker deployment | NOT_EXECUTED: authorized by the Owner on 2026-12-16 15:41 UTC; the Owner runs `release/qa/qa_run.sh` because the builder container cannot reach Neon or Cloudflare | NOT_EXECUTED records |
| `1038f8c` | Operator backup on Neon | BLOCKED by ISSUE-0027 (#47); fix in WP-09a | BLOCKED record |
| `3cf6a4c` | Changes only `release/qa/qa_run.sh` and its README (`npm_config_yes=true`, so `npx` never waits on a hidden install prompt); `release/qa/qa_run.sh` builder dry run 4; ID-consistency check | UPGRADE PASS, INTERRUPT PASS, same Worker-phase result as dry run 3; ID_CONSISTENCY PASS. The whole suite was not re-run: no file it reads changed since `1038f8c` | `evidence/r1a/wp00/qa_dry_run_4.log` |

The commits after `82b202b`, `1038f8c` and `3cf6a4c` add only evidence files and rows of this section. All results are builder results; none is independent verification.

## 12. QA run (Owner instruction 2026-12-16 15:41 UTC)

The Owner asked for the QA environment steps as well ("QA环境也做"). The builder container cannot reach the Neon database hosts or the Cloudflare API, so the run is an Owner-run script, as in Stage 3: `release/qa/qa_run.sh <commit>` with `release/qa/qa_seed.py` (`release/qa/README.md`). It uses the Stage 3 QA Neon project (guarded by its marker tables) and deploys the separate Worker `taxfinanceai-qa`; production is never used.

| Phase | Covers | Builder dry run (local cluster set up like the QA project) |
|---|---|---|
| UPGRADE | OPS-002, OPS-007: R0 with synthetic data written through the tool contract, then `release/upgrade.sh` | PASS |
| INTERRUPT | OPS-002 interruption: the migration transaction held half-way by a lock on `tfai_instance`, the upgrade killed there, `release/rollback.sh`, a new upgrade | PASS (run 2 found a check that read the step log after the rollback; corrected) |
| WORKER | OPS-006 deployment part, Stage 3 V-11/V-15: deploy `taxfinanceai-qa`, HTTP checks, `wrangler tail` CPU outcomes | Calls and generated configuration checked with a stand-in for `npx wrangler`; HTTP checks cannot run in the builder container |

Finding (ISSUE-0027, GitHub #47, HIGH): the R0 Operator backup cannot run on Neon. `tfai_backup` executes `tfai_backup_lock_key()` and `tfai_op_table_rows()`, granted to no role a Neon owner can use, and the owner is not a superuser. The first dry run failed at the BACKUP step with that error, and a probe on the real QA project (one rolled-back transaction) confirmed the privilege rule (SQLSTATE 42501). Consequences and decisions:

1. `release/upgrade.md` P-5: on Neon the BACKUP step needs the WP-09a backup role; `upgrade.sh` is not used on production before WP-09a.
2. `TFAI_UPGRADE_BACKUP=QA_NO_BACKUP` skips the BACKUP step only for a `tfai_qa_*`/`tfai_test_*` database of data class `SYNTHETIC`; anything else is refused at PREFLIGHT, before the fence (two new tests in `tests/test_wp00_upgrade.py`).
3. The rollback by restore after a committed migration is not run on Neon (the R0 restore needs `session_replication_role`); it stays builder-tested locally until WP-09a.
4. The earlier sentence in `release/upgrade.md` §4 that `install_local.sh` cannot create a database on Neon was wrong (00_roles.sql supports a non-superuser owner, B-22) and is corrected.

### 12.1 Owner QA run of 3cf6a4c (2026-12-16 20:13 UTC)

Run `20261216T201310Z` on the QA Neon project and the QA Worker, executed by the Owner in the WSL Ubuntu-24.04 terminal (`evidence/r1a/wp00/qa_run_owner_20261216T201310Z.log`; records with executor "Owner-run (Walter) with the builder's QA script"; not independent evidence).

| Phase | Result | Notes |
|---|---|---|
| UPGRADE | PASS | All eight checks; the builder's read-only check of `tfai_qa_3cf6a4c_u12162013` agrees (schema head 5, NORMAL, SYNTHETIC, roles OWNER only, company kept, one `UPGRADE_MIGRATED` event) |
| INTERRUPT | PASS | All eight checks; read-only check of `tfai_qa_3cf6a4c_k12162013` agrees |
| WORKER | FAIL (QA script defect) | 9 of 10 checks true, including health, schema head 5, MCP 401 signed out, OAuth metadata, 34 tail events all `ok`, no `exceededCpu`. `app_unauthenticated_not_200` was false: the script expected a non-200 status, but signed out every `/app` page is the sign-in page with status 200 by design (H-2 §13; Worker test "signed out: a sign-in link only, strict headers, no cookie"). The check now requires status 200 with the sign-in link, no status text and no cookie; a new run is needed for a Worker PASS |

Two earlier attempts stopped before any change: in MSYS2 UCRT64 (no `psql`; Known issue KI-05) and with the URL pasted twice into the hidden prompt (psql's URI parameter error). The WP-01 branch adds a stop for MSYS2 and the pasted-URL handling.

### 12.2 Owner QA run of 341dee8 (2026-12-16 20:33 UTC)

Run `20261216T203326Z`, the retest of 12.1 with the corrected Worker check, executed by the Owner in the WSL Ubuntu-24.04 terminal (`evidence/r1a/wp00/qa_run_owner_20261216T203326Z.log`; same executor wording; not independent evidence). The Worker code is identical in `3cf6a4c` and `341dee8`.

| Phase | Result | Notes |
|---|---|---|
| UPGRADE | PASS | All eight checks; the builder's read-only check of `tfai_qa_341dee8_u12162034` agrees (`evidence/r1a/wp00/qa_neon_check_341dee8.log`) |
| INTERRUPT | PASS | All eight checks; read-only check of `tfai_qa_341dee8_k12162034` agrees |
| WORKER | PASS (retest of the 12.1 FAIL record) | 10 of 10 checks true, including `app_unauthenticated_signin_only`; 35 tail events all `ok`, no `exceededCpu` |

The QA project now holds the two databases of each run (`3cf6a4c`, `341dee8`); they are kept until the Owner decides to drop them.

## 13. Post-merge review TFAI-RR-R1A-WP00-001 (2026-12-17)

ChatGPT's independent post-merge review of pull request #46 (GitHub review 6395453848, CHANGES_REQUIRED) recommended keeping the merged `main` commit and correcting the findings in a follow-up pull request with objective test evidence. The corrections are on branch `r1a/wp-00-review-fixes`, made from `main` at `51a1570`.

| Finding | Severity | Correction |
|---|---|---|
| WP00-REV-001 | BLOCKING | The one-user rule is enforced by the database function behind `tfai_account --reactivate` (§13.1) |
| WP00-REV-002 | BLOCKING | The regular-expression inventory is replaced by a closed surface: a token-level reading of the Worker and an AST reading of the product's Python network capabilities, both pinned in the registry, refusal of constructs the reading cannot follow, and runtime egress allowlists for the Worker and the Operator command line (§13.2) |
| WP00-REV-003 | MAJOR | The QA script keeps no password file; each run generates its own secrets and removes the file earlier versions kept (§13.3) |
| WP00-REV-004 | MINOR | The Status row now states the commit-accurate test and QA status |
| NOTE-001 | Note | The T2 output-kind registry stays empty until R4 (§4); unchanged |
| NOTE-002 | Note | The evidence of these corrections names the commit it tested (§13.5). Earlier records, including the FAIL and BLOCKED ones, are kept unchanged |

### 13.1 One user at account reactivation (WP00-REV-001)

Migration `tenancy/0014_wp00_one_account` (`tenancy/sql/wp00_one_account.sql`; the reverse restores the body of migration 0009) redefines `tfai_op_set_account_active`, the function `tfai_account --reactivate` and `--deactivate` call. A reactivation first locks every `auth_user` row in ascending id order (lock level L2, `docs/design/TFAI_C01_Lock_Protocol.md`), so two concurrent reactivations cannot both pass. It then refuses with `E-SECOND-USER` (SQLSTATE `TFA01`, DETAIL "Nothing was changed") when another account is active or another account holds an `ACTIVE` membership. The refusal comes before any change: the account, the memberships, the sessions and the audit trail stay as they were. Deactivation is unchanged, including the last-Owner guard `E-AUTH-LAST-OWNER-ACCOUNT`. The rule belongs to the database function, so a direct call of the function is refused in the same way as the command.

Tests (`tests/test_wp00_single_user.py`, `req` SET-001 and SET-012): with one active Owner and one inactive second account, `tfai_account --reactivate` of the second account and a direct call of the function both answer `E-SECOND-USER`, and the accounts, memberships, session count and audit count are unchanged. With no active account and the one user holding the only `ACTIVE` membership, the second account is still refused and the one user's own reactivation succeeds with one `ACCOUNT_REACTIVATED` event. The R0 suites that need a second active person for R0 multi-person behaviour (`tests/test_b03_membership.py` T01-27, `tests/test_b06_proposals.py`) now expect `E-SECOND-USER` from the product and set up that person by a direct update in their own disposable test database only.

### 13.2 Closed scope guard and runtime egress (WP00-REV-002)

Static part (`tools/scope_guard.py`, registry `governance/TFAI_Scope_Guard.json`):

1. The Worker sources are read as JavaScript tokens (comments dropped, strings in either quote style and whole template literals, regular expressions told from division, bracket balance checked); every file under `worker/src` is read, and a file that is not JavaScript is refused. For each file the guard derives its surface: route comparisons and prefix dispatches in any quoting, `path.match` patterns, the OAuth provider endpoints, event handlers (`scheduled`, `queue`, `email`, `tail`, `trace`, `alarm`, WebSocket handlers, `addEventListener`), every outbound call with its first argument, the imports, the uses of watched names, location literals not consumed by a route, and every other read of the request path. `worker/wrangler.toml` contributes its top-level keys (bindings, cron triggers, queue consumers) and `worker/package.json` its dependencies.
2. The registry section `worker_surface` pins that surface file by file. Any difference, a file that was not reviewed or a stale entry is a violation that names the file and the key; nothing can be added by a registry entry for a route alone.
3. Constructs the reading cannot follow are refused whatever the registry says: `eval`, `new Function`, dynamic `import(`, `importScripts`, `XMLHttpRequest`, `WebSocket`, `WebSocketPair`, `EventSource`, `sendBeacon`, `cloudflare:sockets`, a bare `self`, a destructured path, the provider's `apiHandlers`, and any use of the global `fetch` or `globalThis` outside `worker/src/egress.js`.
4. The product's Python modules (the product apps without their tests, and `manage.py`) are read with `ast`. Their network and process capabilities (imports of `socket`, `ssl`, `http`, `urllib`, `subprocess`, `importlib`, `requests` and the like, `os` process calls, `__import__`, `exec`, `eval`, `compile`) are pinned per file in `product_network`.
5. The runtime allowlists are read from the code and compared with the registry: the Worker's `EGRESS_ORIGINS` with `egress.worker_origins`, and the Operator's `EGRESS_HOSTS` with the union of the hosts declared for the Operator commands. Both must lie inside the host allowlist and outside the forbidden patterns.
6. The effect-class comparison of §4 is kept. It is not taken by itself as proof of behaviour.

Runtime part:

1. Worker (`worker/src/egress.js`): `egressFetch` is the only call of the platform `fetch`. It admits the origins in `EGRESS_ORIGINS` (`https://oauth2.googleapis.com`) and the two origins of the Worker's own database (the host of `DATABASE_URL` and the `api.` host the Neon HTTP driver derives from it) and refuses every other origin with `E-EGRESS-REFUSED` before any request is made. The Neon driver is given it as `neonConfig.fetchFunction`; the web application and Google sign-in use it; `worker/src/index.js` installs it as the global `fetch` when the module loads, so a scheduled or other handler that calls `fetch` is limited as well.
2. Operator command line (`tfai_site/egress.py`, installed by `manage.py` before any command runs): name resolution and socket connections are limited to `EGRESS_HOSTS` (`accounts.google.com`, `api.github.com`, `oauth2.googleapis.com`, `www.googleapis.com`) and loopback; every other host or address is refused with `EgressRefused`. The module sits in the product package, so the Operator bundle carries the same list.

Negative mutation tests (`tests/test_wp00_scope_guard.py`, `req` CORE-003 and CORE-016). Each mutates a copy of the tree, adds no registry entry and must make the guard fail: (a) a double-quoted `/app/pay` route and the same route as a template literal; (b) a dispatch table, a computed comparison, a route helper and a route assembled by concatenation; (c) a payment endpoint assembled from parts, an encoded endpoint and an endpoint taken from configuration; (d) a Worker `scheduled` handler that calls the global `fetch`, the same handler using the guarded call, an Operator module that gains `urllib`, a new Operator module that uses `__import__`, and a new Operator command that starts a process. Ten constructs the reading cannot follow (`eval`, `new Function`, dynamic `import(`, `WebSocket`, raw sockets, the global `fetch`, `globalThis`, a destructured path, a provider route list that is not one literal path, and source that cannot be read as JavaScript) are refused one by one whatever the registry says, the command line passes on the unchanged tree and fails on a mutated one, and the unchanged Worker inventory passes. The runtime part is tested by `worker/test/egress.test.mjs` (payment origins refused whether literal, assembled, a `Request`, a `URL`, relative, a lookalike host or plain `http`; the Neon driver posts only to the admitted database origin; Google sign-in uses the guarded call; a scheduled handler on a fake global scope is limited) and by a probe of the Operator guard in a child process with name resolution and connection stubbed. `worker/test/static.test.mjs` checks that only `egress.js` refers to the global `fetch` or `globalThis` and that the three call sites are wired.

Limitations, stated as inference from the design and not tested further: PostgreSQL connections of the Operator are made by libpq in C, below Python's `socket` module, so the Operator runtime guard does not see them; they go to the configured database only. (Corrected 2026-12-18: the inference held for the connection but not for the name lookup. psycopg 3.2 and later resolves a database host name with Python's `socket.getaddrinfo` before libpq connects, so the guard refused the Neon host and the Owner's QA run stopped at the upgrade's PREFLIGHT with `E-EGRESS-REFUSED`. Local runs connect to 127.0.0.1, which the guard admits as loopback. Since then the guard also admits the database hosts its environment names (`database_hosts`); WP-09a build note §14.2. Corrected again after the phase review TFAI-RR-R1A-PHASE-001, findings R1A-REV-001 and R1A-REV-002: `database_hosts` admitted any host named in the listed variables, a filing, ledger or payment host included, and did not follow psycopg's host, hostaddr, port and service forms. It is replaced by `database_lookups`, which admits exactly the (host, port) name lookups psycopg makes for the configured connections, refuses a database host that matches a forbidden pattern of the scope registry, and makes `manage.py` stop before any command when one is refused; the Worker refuses such a `DATABASE_URL` the same way; WP-09a build note §15.) Child processes started by the pinned `subprocess` uses (`git`, `age` and the isolated Python text-extraction worker) are outside the Python guard; a new process use changes the pinned surface and fails the static check. The Worker allowlist is enforced by the Worker's own code, not by the platform.

Defect found by the builder while correcting: before this change `tools/scope_guard.py` had no command-line entry point, so `python tools/scope_guard.py` exited 0 without checking anything; the guard ran only inside `tests/test_wp00_scope_guard.py`. The WP-09a checks record `EV-20261217T064608Z-6ab958` (branch `r1a/wp-09a-reset`) states "scope guard check exit 0 with no finding"; that part of the record checked nothing. The record is kept unchanged (NOTE-002); the WP-09a branches get a correcting note when this correction is merged into them. The command line now prints each violation and `SCOPE_GUARD PASS` or `SCOPE_GUARD FAIL` and exits 0 or 1.

### 13.3 No retained QA password file (WP00-REV-003)

`release/qa/qa_run.sh` no longer writes `~/.tfai-qa/secrets.env`. Each run generates its own role passwords, Django secret key, channel key and QA Owner password and holds them in its own environment only. Because R0's installation never alters an existing role, the run gives the shared QA roles `tfai_migrator` and `tfai_app` its new passwords through the owner connection as SCRAM-SHA-256 verifiers computed locally, which `psql` reads from its environment: no password appears on a command line or reaches the server in clear. The temporary password file for `tfai_bootstrap` moved to the run's temporary directory, which is removed when the run ends. A `secrets.env` left by an earlier version is removed, and the run says so. `release/qa/README.md` §4 states the new behaviour and its consequence: after a `--database-only` run, a QA Worker deployed by an earlier run cannot reach its database until a run with the WORKER phase deploys it again. The Stage 3 script `docs/rereview/stage3/test_worker/deploy_qa_worker.sh`, which kept the same file, now stops at once, and its README says it is superseded. No OS credential store is used: the run needs no secret after it ends, so there is nothing to store. Correction of 2026-12-18: Neon refuses role passwords given as verifiers ("Hashed passwords are not supported", https://neon.com/docs/manage/roles), and the Owner's QA run of `ea7cfb1` stopped at this step. Since `bea2237` psql still reads each password from its environment, so none is on a command line, but sends it in plain text; see the WP-09a build note §14.1.

### 13.4 Merging forward

The WP-01 and WP-09a branches (#48, #51, #53) are made from the WP-00 branch before this correction. When the Owner has merged it, `main` is merged into each of them; their own Worker and Python changes then need their pinned surfaces regenerated and reviewed, and the hosts of their Operator commands added to `EGRESS_HOSTS`.

### 13.5 Builder test results of the correction

All results below are builder results on the commit each row names; none is independent verification. Earlier records are kept unchanged.

| Commit | Run | Result | Evidence |
|---|---|---|---|
| `4d1870c` | Whole suite (`ops/run_tests.sh`, local PostgreSQL 17.12) | 2 failed, 869 passed, 2 skipped (no Docker daemon): `test_static_inventory` (migration 0014 read its SQL through a helper variable, not the reviewed form the static rule accepts) and `test_b11_inventory` (`tfai_site/egress.py` imports `socket`, which the reviewed Operator network allowlist did not list). Fixed in `66bcebc` | `evidence/r1a/wp00/full_suite_4d1870c.log`, FAIL record `EV-20261217T180032Z-ee515a` |
| `66bcebc` | Whole suite | 871 passed, 2 skipped (no Docker daemon), 0 failed | `evidence/r1a/wp00/full_suite_66bcebc.log`, PASS record `EV-20261217T180046Z-c1e45c` (`retest_of` the FAIL record) |
| `66bcebc` | The review's tests by name (`test_wp00_single_user`, `test_wp00_scope_guard`, `test_b03_membership`, `test_b06_proposals`, `test_b11_inventory`, `test_static_inventory`) and the Node tests `egress.test.mjs`, `static.test.mjs` | 141 passed, 0 failed; Node 10 passed, 0 failed | `evidence/r1a/wp00/tests_by_name_66bcebc.log`, record `EV-20261217T180046Z-d0b21a` |
| `66bcebc` | `tools/id_consistency.py --pre-deployment R1a --work-packet WP-00`; `tools/id_consistency.py`; `tools/issue_log.py`; `tools/scope_guard.py` | ID_CONSISTENCY PASS twice; ISSUE_LOG PASS (27 issues); SCOPE_GUARD PASS | `evidence/r1a/wp00/checks_66bcebc.log`, record `EV-20261217T180046Z-d5db8d` |
| `66bcebc` | `release/qa/qa_run.sh` builder dry run 5 on a fresh simulated QA project: run 1 all phases with a synthetic `secrets.env` left in the state folder, run 2 `--database-only` | Both runs UPGRADE PASS and INTERRUPT PASS; run 1 WORKER FAIL only on `tail_events_seen` (the stand-in cannot reach Cloudflare). `secrets.env` removed; none of the 64 state files holds any of the 14 generated values, the owner password, a removed value or a connection string; after run 2 the run-1 role passwords are refused and the run-2 ones accepted | `evidence/r1a/wp00/qa_dry_run_5.log`, record `EV-20261217T180046Z-8c454c` |
| `66bcebc` | QA Neon project and QA Worker | NOT_EXECUTED: the builder container cannot reach Neon or Cloudflare; an Owner run of `release/qa/qa_run.sh` would confirm WP00-REV-003 on the real QA project | record `EV-20261217T180046Z-ce86bc` |

The commit after `66bcebc` adds only these evidence files and this table. The automatic CI job runs on every push; its result is builder evidence only and is not recorded here.
