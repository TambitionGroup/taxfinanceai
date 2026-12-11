# TaxFinanceAI handoff: phase 1 in production (2026-12-11)

Read first. Supersedes the project copy `claude/TFAI_Handoff_2026-12-09_GoLive.md` where they differ.

## 1. State

| Item | Value | Status |
|---|---|---|
| Lifecycle | DEPLOYED and TAGGED; production acceptance pending | not ACCEPTED |
| Release | tag `v0.1.0-phase1` → `main` `554159c` (tree `db5dbd88…` = tree of release commit `865c443`); release record `20261205T024244Z-a60656` | VERIFIED |
| Production | `/healthz` 200, `bindings_ok`, schema head 4, `data_class` REAL; deployment record 5, Worker `10dc3bbb-…` | VERIFIED / deployment ids Owner-reported |
| Companies | Only `ZZ Synthetic Test Co`, offboarded twice (KI-16), still ACTIVE, Owner only member | VERIFIED |
| Drive | Verifier and writer signed in at go-live | Owner-reported; expires after 7 days (KI-02) |
| Records | Completion record `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md`; known issues `docs/golive/TFAI_Phase1_Known_Issues.md` (KI-01 … KI-20) | builder records |
| Open PRs | This documentation PR (`docs/phase1-golive-completion`, draft, not merged); PR #12 engineering knowledge (unrelated, untouched) | |

## 2. Next work, in order

1. Acceptance plan: v0.1 rejected by TFAI-MVP-REV-CHATGPT-PAT1 (B01–B09); v0.2 on PR #13 for delta re-review (`docs/acceptance/TFAI-MVP-REV-REQ-PAT1R_Delta_Review_Request.md`). Owner decision PAT-FX on the test fixture (plan §2) is required before any `M`/`MO` test.
2. Execution in the sessions of plan §5 (S0 builder; S1 one Owner sitting of about 60 minutes; S2 builder; S3 end state, 5 minutes).
3. AT-F03 uses `docs/acceptance/tools/tfai_pat_state_check.py` (KI-20 workaround).
4. Owner's acceptance decision (`governance/decisions/`), exact commit `554159c`.
5. Next version backlog from known issues: KI-16 offboarding idempotency, KI-08 test-company closure, KI-10 waiver after restore, KI-20 check script, KI-02 weekly re-login (§5), KI-12 browser round trip, KI-09 recovery drill, KI-13 independent review of P1.

## 3. Rules that still hold

No redeploy, repeated admission, tag change, branch deletion, real company creation, financial data import or mutating production test without the Owner's explicit approval of that step. Waiver and admission are once per instance. Never type or display secrets, typed phrases, OAuth codes or `127.0.0.1` addresses. Files in English; Chinese replies to the Owner. Keep VERIFIED, IMPLEMENTED, TESTED, DEPLOYED and ACCEPTED apart; never claim ACCEPTED.

## 4. Builder access notes

- MCP: the Claude TaxFinanceAI connector works as the Owner (read tools used on 2026-12-11).
- `workers.dev` is not reachable from the builder's cloud container (KI-19); the Owner's desktop browser pane works for `GET /healthz`.
- The Owner's WSL helper files (`~/tfai-neon-env.sh`, `~/tfai-step2/n_env_check.sh`, `n_db_check.py`) are not in Git; fixing KI-20 needs folder access to the WSL home.
- Builder commits must be pushed in the same session (KI-17).

## 5. Reducing Owner manual work (item 9)

| Recurring Owner work | Now | Proposal | Effect |
|---|---|---|---|
| Weekly Drive re-login, two clients (KI-02) | ~5 min a week, WSL redirect workaround | (a) Short term: a reminder a day before expiry (scheduled thread message; no cost). (b) Next version: move the OAuth consent screen to *In production*. The writer's `drive.file` is not a restricted scope; the verifier's `drive.readonly` is restricted and may need Google's verification, so first evaluate whether the verifier can work with `drive.file` plus the Drive file picker for Inbox files | (b) removes the weekly step |
| Environment check before every Operator session | `source` + check, two passwords | Keep; fix KI-20 so it passes without interpretation | fewer false FAILs |
| Copying Inbox files (`tfai_drive_copy`) and verifying batches | Owner command per batch | Next version: one command `tfai_inbox_ingest --company <id>` that lists new Inbox files, copies, and verifies in one run | one command per session |
| Acceptance tests | — | Plan v0.2 §5: builder runs every builder step; the Owner has one sitting (S1) and a 5-minute end-state step (S3) | two Owner touch points |
| Test company in every company list (KI-08) | visible | Next version: `CLOSED` state hidden from `company_list` | less confusion |
