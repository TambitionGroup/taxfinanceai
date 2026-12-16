# TaxFinanceAI phase 1: go-live completion record

| Field | Value |
|---|---|
| Record | TFAI-GOLIVE-P1-001 |
| Decision | TFAI-DEC-MVP-DEV-06H (phase-1 go-live) |
| Prepared | 2026-12-11 by the builder (Claude). Revision 2 (2026-12-11): corrections for TFAI-MVP-REV-CHATGPT-PAT1 B08 and B09. Builder record, not independently reviewed |
| Lifecycle status | **DEPLOYED and TAGGED. Production acceptance pending.** Not ACCEPTED |
| Next step | Production acceptance test plan `docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md`, after independent review |

## 1. Status vocabulary

This record keeps these words apart and uses no other status word for the release.

| Status | Meaning here | Phase-1 release |
|---|---|---|
| IMPLEMENTED | Code exists at the release commit | Yes (`61697a8`, tested commit) |
| TESTED | Builder test run recorded in the release record | Yes, builder only: run `20261205T024244Z-a60656`, 764/764. Independent status `NOT_EXECUTED` (release record) |
| DEPLOYED | Running in production, recorded by a deployment record | Yes: deployment record 5, Worker version `10dc3bbb-1c18-47d2-ad4e-e45d9595bdbf` (Owner-reported) |
| VERIFIED | A fact checked by the builder on 2026-12-11 with a non-mutating check (§3), within the stated scope of that check. **Owner-reported** marks a fact the builder could not check itself; **Inferred** marks a conclusion drawn from a verified fact through the release design, not observed directly | See §3 |
| ACCEPTED | Owner's production acceptance of the exact release after the acceptance tests | **No.** Pending |

## 2. Release identity

| Item | Value | Status |
|---|---|---|
| Tag | `v0.1.0-phase1` (annotated, tag object `8d591393f2e6c748e00007aed79ce7a98c9f9e83`, tagger the Owner, 2026-12-11 02:06:50 UTC) → `554159cd9da9c4689a554939ca6450630a7aace6` | VERIFIED (GitHub `refs/tags`) |
| `main` head | `554159cd9da9c4689a554939ca6450630a7aace6` (merge of PR #9 `dev/sprint-03`, 2026-12-11 02:04 UTC) | VERIFIED |
| Tree of `main` | `db5dbd8859427cf3651ef4f9a2504f3ad81a0aa8` | VERIFIED |
| Release commit | `865c443` (release record commit on `dev/sprint-04`), reachable from `main` | VERIFIED (`git merge-base --is-ancestor`) |
| Tree identity | `git diff 865c443 554159c` is empty: the tree on `main` and on the tag is exactly the tree of the release commit | VERIFIED |
| Release record | `release/20261205T024244Z-a60656/TFAI_Release_Record.json`: status `BUILDER_RELEASE_CANDIDATE`, tested commit `61697a8`, head `e1c07b2` | VERIFIED (file at `main`) |
| Merge path | PR #10 `dev/sprint-04` → `dev/sprint-03` (02:01 UTC), PR #9 `dev/sprint-03` → `main` (02:04 UTC), both merge commits. Every reviewed, tested and released commit keeps its id | VERIFIED (GitHub PR records) |

## 3. Production state (2026-12-11, non-mutating checks)

| # | Check | Result | Status | Method |
|---|---|---|---|---|
| V-01 | `GET /healthz` | HTTP 200 `{"ok":true,"schema_head":4,"schema_range":[4,4],"bindings_ok":true,"data_class":"REAL"}`. Shows that the running Worker's binding matches the database (schema range, data class); it does **not** identify the running Worker version | VERIFIED (binding and class only) | Builder, 2026-12-11 ~02:30 UTC, through the Owner's desktop browser pane (the builder's cloud container cannot reach `workers.dev`, KI-19) |
| V-02 | MCP connection and OAuth | The Claude connector answered `company_list` as the Owner | VERIFIED | Builder, Claude connector, 2026-12-11 |
| V-03 | `company_list` | One company visible to the Owner: `ZZ Synthetic Test Co` (`fdaac56f-…`), role OWNER, `workspace_state` ACTIVE. This lists the caller's ACTIVE memberships only; it does not prove that no other company exists in the instance | VERIFIED (caller's companies only) | Builder |
| V-04 | Instance mode | `quarantine_status`: `instance_mode` NORMAL, no quarantine, nothing pending | VERIFIED | Builder |
| V-05 | Members of the test company | Only the Owner (membership 1, ACTIVE); no invitations | VERIFIED | Builder (`member_list`) |
| V-06 | AI provider policy | Empty (AI disabled), `paid_enabled` false | VERIFIED | Builder (`provider_policy_get`) |
| V-07 | Custody | `UNVERIFIED`, no history (no source yet) | VERIFIED | Builder (`custody_status`) |
| V-08 | Worklist | All counts zero: no sources, proposals, exceptions, balances, snapshot | VERIFIED | Builder (`worklist`) |
| V-09 | Data class REAL | `/healthz` `data_class` REAL (V-01); the Worker answers only when its `[vars]` match the database binding | VERIFIED |  |
| V-10 | Deployment record 5, epoch 1, Worker version `10dc3bbb-…` | As reported | **Owner-reported** (not verified) | No builder tool reads deployment records or Cloudflare versions. To be verified by acceptance tests AT-A05 (Cloudflare) and AT-F03 (database, against Git values) |
| V-11 | Phase-1 waiver and real-data admission recorded | By design the class becomes REAL only through `tfai_real_data_admit` in the same transaction as an admission row (trigger in `operations/sql/h2_i5_admission.sql`), and with the waiver route only when a waiver exists | **Inferred** from V-09 through the release design; the waiver and admission rows themselves are not verified; ids not supplied | To be verified by AT-F03 |
| V-12 | Drive verifier and writer signed in | `DRIVE_SIGNED_IN` twice | Owner-reported | The builder cannot run Drive commands. Tokens expire 7 days after sign-in (KI-02) |

## 4. Test-company offboarding (item 6)

Evidence: `history` of company `fdaac56f-43f7-4f3d-9044-c683375facb2`, read by the builder on 2026-12-11.

| Time (UTC) | Event | Detail |
|---|---|---|
| 2026-12-05 03:55:31 | `COMPANY_CREATED` | ChatGPT connection test (KI-08) |
| 2026-12-11 01:14:40 | `CALL_CHANNEL` MCP `tool:company_offboard`, OAuth client A (id redacted; in the Operator audit log) + `COMPANY_OFFBOARDED` | `offboarding_id` `9052ef7e-8b9e-4c04-9262-f388f366cb99`, revoked `[]` |
| 2026-12-11 01:15:43 | `CALL_CHANNEL` MCP `tool:company_offboard`, OAuth client B (id redacted; in the Operator audit log) + `COMPANY_OFFBOARDED` | `offboarding_id` `2f161cc6-3209-43cf-a81a-52264f294378`, revoked `[]` |

Result: **offboarded, twice.** Both calls succeeded; no membership was revoked (the Owner is the only member and an Owner is never revoked); a full export was produced each time (secret scan CLEAN on the second, per the calling session); nothing was erased; `workspace_state` stays ACTIVE and the company stays in `company_list`. This matches the design: offboarding revokes non-Owner memberships, records a full export and an offboarding record, and never deletes (FSD 10.07, `tfai_tool_company_offboard`).

Two records (observation, KI-16). Facts: two recorded MCP calls of `company_offboard`, associated with two different OAuth client ids, two offboarding ids, 63 s apart; the second followed the Owner's project-chat request of 01:15:39 UTC and was reported by the coordinating Claude session as its call. **Leading explanation:** two separate client invocations, the first from another assistant conversation of the Owner. **Not established:** the origin of the first call, and that no retry, replay or execution-path defect contributed; the Owner has not confirmed the first call, and no request-level correlation beyond the audit is available. Effects, stated precisely: no membership was revoked and no deletion was reported; two persistent offboarding records and two full exports (each with its export SHA-256 record) were created. The function accepts repeated calls by design (no idempotency guard); this is retained as a defect for correction in the next version, and the observation is **not** classified as defect-free.

## 5. Operational issues during go-live and their resolutions (item 4)

Full entries in `docs/golive/TFAI_Phase1_Known_Issues.md`.

| Date | ID | Issue | Resolution |
|---|---|---|---|
| 2026-12-05 | KI-04 | Client-file handling: the builder's move script picked unrelated OAuth client files of other projects from Downloads; Windows hid the `.json.json` extension | Files restored unchanged; TFAI client files identified by `project_id`; unsafe script disabled. Lesson: select by content, never by date |
| 2026-12-05 | KI-03 | Python output buffered through `tee`; Google address not shown | `PYTHONUNBUFFERED=1`, no pipe |
| 2026-12-05 | KI-01 | Google's loopback redirect from Windows Chrome did not reach the listener in WSL | Paste-back / `curl` workaround (Owner steps §7) |
| 2026-12-05 | KI-05 | MSYS2 UCRT64 terminal used instead of Ubuntu; bracketed-paste codes | Use only Ubuntu-24.04 |
| 2026-12-09 | KI-14 | Runbook named `~/tfai-neon-env.sh`, which no executed step had created | File and read-only check created by the builder; no credential or database change |
| 2026-12-10 | KI-15 | `tfai_app` check failed; libpq headline showed IPv6 `Network is unreachable`, real IPv4 reason was a wrong password-manager entry | Per-attempt diagnosis added; correct entry gave `ENV_CHECK_OK runs=3` |
| 2026-12-11 | KI-16 | Two offboarding records for the test company | §4 above; leading explanation two client invocations (unconfirmed); two offboarding records and exports created, no revocation or deletion; non-idempotency open as a defect |
| 2026-12-11 | KI-17 | The builder documentation commits `d5f92fd` … `21ba7e3` were made only in the Owner's WSL clone and never pushed; `main` was merged without them | Recreated from the project copies on branch `docs/phase1-golive-completion` (this record's PR). The WSL commits are superseded; nothing to merge from them |
| 2026-12-11 | KI-18 | Merge path: PR #10 merged into `dev/sprint-03` and PR #9 into `main` (stacked PRs), not PR #10 directly into `main` as the Owner steps §6 described | No effect: merge commits only, tree identity verified (§2) |
| — | — | §3 waiver, §4 admission, §5 deployment, §6 tag, Drive sign-ins on 2026-12-10/11 | No error reported by the Owner. The builder has no transcript of these steps; the waiver id and admission id were not supplied |

## 6. Phase-1 risks carried into production (Owner-accepted)

- No recovery drill and no backup attestation (H-03, KI-09).
- Package P1 builder self-reviewed only (H-04, KI-13).
- Drive tokens expire every 7 days (KI-02): Owner re-login weekly.
- Browser round trip of the web approval app not recorded in a real browser (KI-12).

## 7. What remains before ACCEPTED

1. Independent review of the acceptance test plan: v0.1 rejected (TFAI-MVP-REV-CHATGPT-PAT1); v0.2 under delta re-review (`docs/acceptance/TFAI-MVP-REV-REQ-PAT1R_Delta_Review_Request.md`); Owner decision PAT-FX on the test fixture.
2. Execution in the sessions of plan §5; every `M`/`MO` test only after its explicit approval.
3. Owner acceptance decision on the exact commit `554159c` (tag `v0.1.0-phase1`), recorded under `governance/decisions/`.
