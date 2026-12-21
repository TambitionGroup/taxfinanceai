# Deployment plan: R1a and R1b part 1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-001, revision 0.2 (2026-12-21). PROPOSED: waits for the Owner's confirmation in the project thread. Rev 0.2: no separate restore point, shorter rollback, nightly backup set-up moved to before the first real data (Owner statement of 2026-12-21 14:54 UTC, below) |
| Authority | TFAI-DEC-REL-R1-001 (release authorization, 2026-12-21); TFAI-DEC-R1B-001 point 5 (one release, its gates) |
| Release commit | `a80a2cf` on main (merge of PR #63). Schema head 4 (R0, tag `v0.1.0-phase1`) to 33 |
| Release record | `release/R1/TFAI_Release_Record.json` (OPS-007); evidence in `evidence/r1/release/` |
| Procedures used | `release/upgrade.md` (upgrade.sh, rollback.sh), `docs/runbook/TFAI_Runbook.md` §5 (deploy) and §8 (operations), `docs/runbook/TFAI_K4_Backup_Setup.md`, `docs/runbook/TFAI_K4_Intake_Setup.md` |
| Who | Every production step: the Owner (Operator environment in WSL Ubuntu-24.04, Neon Console, Cloudflare, Google Drive). The builder prepares, checks the outputs the Owner pastes back, and reads production only through the MCP connector after the deployment (step F). The builder never changes production |
| Cost | None: Neon Free, Cloudflare Workers Free, the Owner's Google account |
| Time | About 45 minutes for steps B to F; the intake set-up (H) about 20 minutes. The nightly backup set-up (G) about 25 minutes, before the first real data |
| Basis of rev 0.2 | The Owner states that production holds no Owner data: this is the first real installation (project thread, 2026-12-21 14:54 UTC). It agrees with the go-live record: R0 holds only the synthetic test company "ZZ Synthetic Test Co", and no document or financial data was ever imported. Production stays an R0 installation of data class `REAL` at schema head 4, so the rehearsed upgrade path (`upgrade.sh`, QA run at `a80a2cf`) is kept. Its own verified pre-upgrade archive cannot be skipped on a `REAL` database (`release/upgrade.md` P-5) and takes seconds on an empty one; it is the only backup step left. A fresh installation in place of the upgrade (dropping the R0 database) was not rehearsed and is not proposed |

No real company data goes into the repository, the thread or the release record: connection strings, passwords, keys, Neon project or branch ids, the Worker host name and Drive ids stay in the Owner's environment.

## A. Gates before any production step (builder)

| Id | Gate | Evidence |
|---|---|---|
| A-1 | Release record PRE_DEPLOYMENT check passes at `a80a2cf`: every release step (BUILD, TESTS, MIGRATION, QA_DEPLOYMENT, BACKUP_CHECK, RESTORE_DRILL, ID_CONSISTENCY) and every test set PASS, RTM diff link, hosting values | `tools/release_evidence.py check-release release/R1/TFAI_Release_Record.json` |
| A-2 | The R0 data upgrade rehearsed on the QA Neon project, with interruption, backup and restore drill, at the release commit | Owner QA run 20261221T130046Z of `qa_run.sh a80a2cf`: all phases PASS (K4 and intake phases not run), recorded in `evidence/r1/release/` |
| A-3 | Independent review of the release. The phase reviews TFAI-RR-R1A-PHASE-001, -002 and TFAI-RR-R1B-PHASE-001 are closed (PR #53, #60, #63), but each was made before its corrections, which the Owner verified (one-round rule). The release record's timeline needs an INDEPENDENT_REVIEW entry at the release commit before OWNER_AUTHORIZATION (OPS-004); none exists yet. OPEN: the Owner decides how this gate is met | Owner chose a narrow independent release check by ChatGPT, TFAI-RR-REL-R1-001 on PR #65 (project thread, 2026-12-21 14:54 UTC); OPEN until it is posted and its findings are dispositioned |
| A-4 | After A-1 passes, the Owner confirms this plan in the project thread. The release record takes that confirmation as its OWNER_AUTHORIZATION entry (the check refuses an authorization recorded before the PRE_DEPLOYMENT check passed); the release decision itself is TFAI-DEC-REL-R1-001 | Thread message |

## B. Preparation (Owner; production unchanged)

1. Release checkout beside the R0 one: `cd ~/taxfinanceai && git fetch origin main && git worktree add --detach ~/tfai-r1 a80a2cf`. The Python and Node dependencies are unchanged since R0 (`requirements.lock`, `worker/package-lock.json`), so the R0 `.venv` is used.
2. An age key pair for the pre-upgrade archive: `age-keygen -o ~/.tfai-r1/age.key` (mode 600); the public key is `TFAI_BACKUP_RECIPIENT`. Keep a copy of the key file offline; without it the archive cannot be read.
3. The Operator environment of the production installation (the values used at go-live, typed or read from the Owner's own private file, never from Git): `TFAI_DB_NAME`, `TFAI_DB_HOST`, `TFAI_DB_PORT`, `TFAI_OPERATOR_DB_PASSWORD`, `TFAI_DB_PASSWORD`, `TFAI_SECRET_KEY`; plus `TFAI_BACKUP_DB_URL` = the `tfai_migrator` login (P-6), `TFAI_PG_ADMIN_URL` = the Neon project owner URL without its password (password in `PGPASSWORD`), `TFAI_BACKUP_DB_PASSWORD` = a new password for the `tfai_backup` role, `TFAI_BACKUP_RECIPIENT`, `TFAI_BACKUP_IDENTITY=~/.tfai-r1/age.key`, `TFAI_UPGRADE_DIR=~/.tfai-r1/upgrade` (new and empty).
4. Read-only check: `cd ~/tfai-r1 && .venv/bin/python manage.py tfai_contract` shows `schema_head` 4 and `data_class` `REAL`. Paste the output (it holds no secret) into the thread.
5. The R0 Worker configuration that is deployed today (`worker/wrangler.toml` of the R0 checkout: name, `PUBLIC_ORIGIN`, KV namespace id) stays in the R0 checkout; step E copies the three values from it.

## C. Restore point

None separate (rev 0.2). The pre-upgrade archive of step D, encrypted to the B-2 key and verified by the script, is the restore point; its `backup_verify.json` lists what the database held. Neon's own change history (Free plan: 6 hours, "Instant restore", neon.com/docs/introduction/plans, read 2026-12-21) stays available without preparation.

## D. Upgrade (Owner, WSL)

```bash
cd ~/tfai-r1 && bash release/upgrade.sh
```

Expected: the steps PREFLIGHT, ROLES, FENCE_ON, BACKUP, MIGRATE, SMOKE, FENCE_OFF each `OK` in `$TFAI_UPGRADE_DIR/steps.log`, and `UPGRADE_OK schema_head=33`. From MIGRATE on, the R0 Worker refuses every database action until step E (expected; H-01). Paste `steps.log`, `pre_state.json`, `post_state.json` and `backup_verify.json` into the thread (no secrets in them). If `backup_verify.json` shows any company other than the synthetic test company, or any document or statement row, stop at step E and tell the builder: the no-data basis of rev 0.2 does not hold. Keep `pre_upgrade.age` and the key until the first nightly set is verified.

A second active account stops the migration with `E-SECOND-USER` and nothing changed (P-3): then go to rollback R-1.

## E. Worker (Owner, WSL)

1. `cd ~/tfai-r1 && .venv/bin/python manage.py tfai_contract` (now `schema_head` 33).
2. In `~/tfai-r1/worker/wrangler.toml` set `[vars]`: `PUBLIC_ORIGIN` and the KV namespace id as in the R0 file (B-5); `INSTANCE_UID`, `CONTRACT_DIGEST`, `DEPLOY_EPOCH` from step 1; `SCHEMA_HEAD_MIN` = `SCHEMA_HEAD_MAX` = `33`; `DATA_CLASS = "REAL"`. Do not commit this file.
3. New secrets (the others, `DATABASE_URL`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `TFAI_CHANNEL_KEY`, stay as they are):
   `printf '%s' "postgresql://tfai_backup:<password of B-3>@<host>/<database>?sslmode=require" | npx wrangler secret put BACKUP_DATABASE_URL` and `printf '%s' '<Daily Log link>' | npx wrangler secret put DAILY_LOG_URL`.
4. `cd ~/tfai-r1/worker && npm ci --ignore-scripts && npx wrangler deploy`. Note the version id.
5. `curl -s <PUBLIC_ORIGIN>/healthz` shows `"ok":true,"schema_head":33,"bindings_ok":true,"data_class":"REAL"`. Paste it into the thread.

## F. Connections and first checks (Owner, then builder read-only)

1. The tool catalogue changed (H-07): in Claude and in ChatGPT, remove and add the TaxFinanceAI connector again, sign in with the one Google account.
2. Builder, through the connector (read-only): the tool list (the R1 catalogue), `company_list`, the status view `/app/status` checks the Owner pastes. Nothing is created or changed.
3. Builder records the production MIGRATION and the DEPLOYED timeline entry in the release record (pushed on the release branch).

## G. Nightly backup (Owner; WP-09a K4 module; before the first real data)

`docs/runbook/TFAI_K4_Backup_Setup.md` §§2 to 7, with the production Worker in place of `taxfinanceai-qa`, a new Apps Script project "TFAI Backup" and a production backup key pair (not the QA test key). The next morning: the first set `RELEASED`, verified from the Drive folder without the key. **When:** before the first real document or figure enters the system (rev 0.2); while the instance holds no Owner data there is nothing for it to protect. The RPO target of 24 hours applies from the first real data.

## H. Drive intake (Owner; WP-02 and WP-03 K4 module)

`docs/runbook/TFAI_K4_Intake_Setup.md` §§2 and 3 for the production Drive (Inbox and Processed folders of each company). Then step G, then the first real use: the Wave exports (general ledger detail, trial balance) and the bank and card statements of one company and one year through the Inbox (TFAI-DEC-R1B-001 point 6).

## I. Clean-up (Owner's choice)

`git worktree remove ~/tfai-r1` only after the next release. `pre_upgrade.age` may be deleted after the first nightly set is verified.

## Rollback plan

The Owner decides; the builder recommends. Roll back when step D ends in `UPGRADE_FAILED`, or when `/healthz` in step E does not show schema head 33 with `bindings_ok` within 30 minutes of `UPGRADE_OK`, or when step F shows a defect that blocks use and has no fix within the day. The instance is fenced or refused from the start of step D until step E passes, and it holds no Owner data (rev 0.2), so a rollback in that window loses nothing. After the first real use, a rollback would also remove that use's data; it is then decided case by case.

| Id | Situation | Action | Result |
|---|---|---|---|
| R-1 | Failure before the migration commits (PREFLIGHT, ROLES, FENCE_ON, BACKUP, MIGRATE; `E-SECOND-USER`; an interruption inside MIGRATE) | `bash release/rollback.sh` with the same `TFAI_UPGRADE_DIR` (`release/upgrade.md` §3, §4) | `ROLLBACK_NOT_NEEDED`; fence off; the R0 Worker serves as before. Roles created by ROLES stay; they hold no data |
| R-2 | Failure after the commit (SMOKE, FENCE_OFF), or the new Worker cannot be made healthy | 1. Cloudflare: `npx wrangler rollback` to the R0 Worker version (from `npx wrangler deployments list`), or deploy the R0 checkout's Worker again. 2. Neon Console, branch `production`: **Backup & Restore → Restore from history**, at a time just before step D (within 6 hours). Later than that, or if it fails: restore `pre_upgrade.age` into a new database with the WP-09a restore (`docs/runbook/TFAI_Runbook.md` §8) | `/healthz` of the R0 Worker shows schema head 4. With no Owner data, the alternative is to fix forward: correct the defect, then run the upgrade again |

A rollback is recorded in the release record (a FAIL record for the failed step, never removed) and in the Daily Log.

## Acceptance (Owner, after use)

The acceptance covers the scenarios of both parts, each listed separately (TFAI-DEC-R1B-001 point 5). Builder and CI evidence exist for each; the Owner accepts after real use, as OWNER_ACCEPTANCE in the release record.

| Part | Packet | Acceptance scenarios |
|---|---|---|
| R1a | WP-00 | Upgrade R0 to R1 and interrupted upgrade with rollback; ID check |
| R1a | WP-01 | AT-063; settings tests; no digit run of 8 or more in tables, logs, exceptions, audit or decrypted backup (NFR-020) |
| R1a | WP-09a | AT-053; AT-054 steps 1 to 11 and 17 |
| R1a | WP-02 | FSD §3 on-demand intake tests; interruption cases V-05; platform limits V-18 |
| R1a | WP-03 | AT-056, AT-061; cross-format statement test; DOCM and ZIP guards |
| R1b part 1 | WP-04 | AT-057; a filed year is not silently changeable |
| R1b part 1 | WP-05 | AT-058, AT-060 |
| R1b part 1 | WP-06 | AT-059 |
