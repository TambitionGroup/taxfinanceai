# TaxFinanceAI phase 1: go-live completion record

| Field | Value |
|---|---|
| Record | TFAI-GOLIVE-P1-001 |
| Decision | TFAI-DEC-MVP-DEV-06H (phase-1 go-live) |
| Prepared | 2026-12-11 by the builder (Claude). Builder record, not independently reviewed |
| Lifecycle status | **DEPLOYED and TAGGED. Production acceptance pending.** Not ACCEPTED |
| Next step | Production acceptance test plan `docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md`, after independent review |

## 1. Status vocabulary

This record keeps these words apart and uses no other status word for the release.

| Status | Meaning here | Phase-1 release |
|---|---|---|
| IMPLEMENTED | Code exists at the release commit | Yes (`61697a8`, tested commit) |
| TESTED | Builder test run recorded in the release record | Yes, builder only: run `20261205T024244Z-a60656`, 764/764. Independent status `NOT_EXECUTED` (release record) |
| DEPLOYED | Running in production, recorded by a deployment record | Yes: deployment record 5, Worker version `10dc3bbb-1c18-47d2-ad4e-e45d9595bdbf` (Owner-reported) |
| VERIFIED | A fact checked by the builder on 2026-12-11 with a non-mutating check (§3). "Owner-reported" marks a fact the builder could not check itself | See §3 |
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
| V-01 | `GET /healthz` | HTTP 200 `{"ok":true,"schema_head":4,"schema_range":[4,4],"bindings_ok":true,"data_class":"REAL"}` | VERIFIED | Builder, 2026-12-11 ~02:30 UTC, through the Owner's desktop browser pane (the builder's cloud container cannot reach `workers.dev`, KI-19) |
| V-02 | MCP connection and OAuth | The Claude connector answered `company_list` as the Owner | VERIFIED | Builder, Claude connector, 2026-12-11 |
| V-03 | `company_list` | One company: `ZZ Synthetic Test Co` (`fdaac56f-…`), role OWNER, `workspace_state` ACTIVE. No real company exists yet | VERIFIED | Builder |
| V-04 | Instance mode | `quarantine_status`: `instance_mode` NORMAL, no quarantine, nothing pending | VERIFIED | Builder |
| V-05 | Members of the test company | Only the Owner (membership 1, ACTIVE); no invitations | VERIFIED | Builder (`member_list`) |
| V-06 | AI provider policy | Empty (AI disabled), `paid_enabled` false | VERIFIED | Builder (`provider_policy_get`) |
| V-07 | Custody | `UNVERIFIED`, no history (no source yet) | VERIFIED | Builder (`custody_status`) |
| V-08 | Worklist | All counts zero: no sources, proposals, exceptions, balances, snapshot | VERIFIED | Builder (`worklist`) |
| V-09 | Data class REAL | `/healthz` `data_class` REAL (V-01); the Worker answers only when its `[vars]` match the database binding | VERIFIED |  |
| V-10 | Deployment record 5, epoch 1, Worker version `10dc3bbb-…` | As reported | Owner-reported | No builder tool reads deployment records; schema head 4 and binding are VERIFIED by V-01 |
| V-11 | Phase-1 waiver and real-data admission recorded | Implied by V-09 (the class becomes REAL only through `tfai_real_data_admit`, runbook §8.3) | VERIFIED (indirect); ids Owner-reported (not supplied) | |
| V-12 | Drive verifier and writer signed in | `DRIVE_SIGNED_IN` twice | Owner-reported | The builder cannot run Drive commands. Tokens expire 7 days after sign-in (KI-02) |

## 4. Test-company offboarding (item 6)

Evidence: `history` of company `fdaac56f-43f7-4f3d-9044-c683375facb2`, read by the builder on 2026-12-11.

| Time (UTC) | Event | Detail |
|---|---|---|
| 2026-12-05 03:55:31 | `COMPANY_CREATED` | ChatGPT connection test (KI-08) |
| 2026-12-11 01:14:40 | `CALL_CHANNEL` MCP `tool:company_offboard`, OAuth client `4FFw5mMYu03jRc55` + `COMPANY_OFFBOARDED` | `offboarding_id` `9052ef7e-8b9e-4c04-9262-f388f366cb99`, revoked `[]` |
| 2026-12-11 01:15:43 | `CALL_CHANNEL` MCP `tool:company_offboard`, OAuth client `S3YJohhW7CI-rEv5` + `COMPANY_OFFBOARDED` | `offboarding_id` `2f161cc6-3209-43cf-a81a-52264f294378`, revoked `[]` |

Result: **offboarded, twice.** Both calls succeeded; no membership was revoked (the Owner is the only member and an Owner is never revoked); a full export was produced each time (secret scan CLEAN on the second, per the calling session); nothing was erased; `workspace_state` stays ACTIVE and the company stays in `company_list`. This matches the design: offboarding revokes non-Owner memberships, records a full export and an offboarding record, and never deletes (FSD 10.07, `tfai_tool_company_offboard`).

Two records (observation OBS-01, KI-16): the two calls came through **two different OAuth clients** of the same connection record, 63 s apart. The second was the coordinator session acting on the Owner's message of 01:15:39 UTC; the first preceded that message, so it came from another assistant session (most probably the Owner's own request in another Claude or ChatGPT conversation; to be confirmed by the Owner). It is therefore **not** a server-side double execution. The function is not idempotent: it accepts any number of calls and writes an offboarding record each time. Effect: one extra export and offboarding record; no data change. Disposition: next version, make `company_offboard` refuse (or return the existing record) for an already offboarded company with no active non-Owner membership.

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
| 2026-12-11 | KI-16 | Two offboarding records for the test company | §4 above; no data change; next-version idempotency |
| 2026-12-11 | KI-17 | The builder documentation commits `d5f92fd` … `21ba7e3` were made only in the Owner's WSL clone and never pushed; `main` was merged without them | Recreated from the project copies on branch `docs/phase1-golive-completion` (this record's PR). The WSL commits are superseded; nothing to merge from them |
| 2026-12-11 | KI-18 | Merge path: PR #10 merged into `dev/sprint-03` and PR #9 into `main` (stacked PRs), not PR #10 directly into `main` as the Owner steps §6 described | No effect: merge commits only, tree identity verified (§2) |
| — | — | §3 waiver, §4 admission, §5 deployment, §6 tag, Drive sign-ins on 2026-12-10/11 | No error reported by the Owner. The builder has no transcript of these steps; the waiver id and admission id were not supplied |

## 6. Phase-1 risks carried into production (Owner-accepted)

- No recovery drill and no backup attestation (H-03, KI-09).
- Package P1 builder self-reviewed only (H-04, KI-13).
- Drive tokens expire every 7 days (KI-02): Owner re-login weekly.
- Browser round trip of the web approval app not recorded in a real browser (KI-12).

## 7. What remains before ACCEPTED

1. Independent review of the acceptance test plan (ChatGPT, request `docs/acceptance/TFAI-MVP-REV-REQ-PAT1_Acceptance_Plan_Review_Request.md`).
2. Execution of the read-only tests by the builder; Owner-approved tests by the Owner with the builder.
3. Owner acceptance decision on the exact commit `554159c` (tag `v0.1.0-phase1`), recorded under `governance/decisions/`.
