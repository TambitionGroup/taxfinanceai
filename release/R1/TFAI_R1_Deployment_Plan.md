# Deployment plan: R1a and R1b part 1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-001, revision 0.8 (2026-12-22). Rev 0.8: gate A-3 closed by TFAI-RR-REL-R1-004; no step changes. Rev 0.7: the release commit is `0c11ea8`, the merge of PR #68 (REL-R1-DLT-001 and REL-R1-KI-001 corrected), schema head 36; step D confirms that the retained branch was made in this attempt and has the production branch as its parent (TFAI-RR-REL-R1-003, plan delta). Rev 0.6: known issue REL-R1-KI-001 stated after the gates. Rev 0.5: the release commit is `c690260`, the merge of PR #67; new check in B-1 that `~/taxfinanceai` holds R0's files; no other step changes. Rev 0.4: the release verification TFAI-RR-REL-R1-002 (PR #65, corrections on PR #67): the retained branch is made inside step D, under the fence, at the upgrade's RESTORE_POINT step, which stops before the migration if anything changed (REL-R1-VER-004); after R-2 the restored R0 is fenced and its own `tfai_maintenance --off` ends the fence; schema head 35. CONFIRMED by the Owner on 2026-12-22 (rev 0.8, gate A-5). Rev 0.2: nightly backup set-up moved to before the first real data (Owner statement of 2026-12-21 14:54 UTC, below). Rev 0.3: the release check TFAI-RR-REL-R1-001 (PR #65): a retained restore branch and a rehearsed rollback (REL-R1-REV-006), the no-data check before the fence (REL-R1-REV-007), the Worker configuration and build checked before the upgrade (REL-R1-REV-008), schema head 34 (REL-R1-REV-001 to -004) |
| Authority | TFAI-DEC-REL-R1-001 (release authorization, 2026-12-21); TFAI-DEC-R1B-001 point 5 (one release, its gates) |
| Release commit | `0c11ea8` on main (merge of PR #68, the corrections of the release re-check; TFAI-DEC-REL-R1-001 amendment 3). Schema head 4 (R0, tag `v0.1.0-phase1`) to 36. Superseded release commits: `c690260` (head 35, rev 0.5 and 0.6), `1a101a5` (head 34, rev 0.3 and 0.4), `a80a2cf` (head 33, rev 0.1 and 0.2) |
| Release record | `release/R1/TFAI_Release_Record.json` (OPS-007); evidence in `evidence/r1/release/` |
| Procedures used | `release/upgrade.md` (upgrade.sh, rollback.sh), `docs/runbook/TFAI_Runbook.md` §5 (deploy) and §8 (operations), `docs/runbook/TFAI_K4_Backup_Setup.md`, `docs/runbook/TFAI_K4_Intake_Setup.md` |
| Who | Every production step: the Owner (Operator environment in WSL Ubuntu-24.04, Neon Console, Cloudflare, Google Drive). The builder prepares, checks the outputs the Owner pastes back, and reads production only through the MCP connector after the deployment (step F). The builder never changes production |
| Cost | None: Neon Free, Cloudflare Workers Free, the Owner's Google account |
| Time | About 60 minutes for steps B to F; the QA rollback rehearsal (A-4) about 40 minutes before them; the intake set-up (H) about 20 minutes. The nightly backup set-up (G) about 25 minutes, before the first real data |
| Basis of rev 0.2 | The Owner states that production holds no Owner data: this is the first real installation (project thread, 2026-12-21 14:54 UTC). It agrees with the go-live record: R0 holds only the synthetic test company "ZZ Synthetic Test Co", and no document or financial data was ever imported. Production stays an R0 installation of data class `REAL` at schema head 4, so the rehearsed upgrade path (`upgrade.sh`) is kept. Its own verified pre-upgrade archive cannot be skipped on a `REAL` database (`release/upgrade.md` P-5) and takes seconds on an empty one. The release check accepted the statement as a planning assumption, not as verified (REL-R1-REV-007), so rev 0.3 has the upgrade itself verify it, read-only and before the fence: `TFAI_UPGRADE_EXPECT_COMPANIES=1` (P-7) stops the upgrade with nothing changed unless production holds exactly one company and no business row. A fresh installation in place of the upgrade (dropping the R0 database) was not rehearsed and is not proposed |

No real company data goes into the repository, the thread or the release record: connection strings, passwords, keys, Neon project or branch ids, the Worker host name and Drive ids stay in the Owner's environment.

## A. Gates before any production step (builder)

| Id | Gate | Evidence |
|---|---|---|
| A-1 | Release record PRE_DEPLOYMENT check passes at the release commit (rebuilt for it): every release step (BUILD, TESTS, MIGRATION, QA_DEPLOYMENT, BACKUP_CHECK, RESTORE_DRILL, ID_CONSISTENCY) and every test set PASS, RTM diff link, hosting values | `tools/release_evidence.py check-release release/R1/TFAI_Release_Record.json` |
| A-2 | The R0 data upgrade rehearsed on the QA Neon project, with interruption, backup and restore drill, at the release commit | Owner run 20261221T192703Z of `qa_run.sh 1a101a5`: all five phases PASS (K4 and intake not run), recorded in `evidence/r1/release/` (the run 20261221T130046Z at `a80a2cf` is superseded). Run 20261221T235330Z of `qa_run.sh c690260`: all five phases PASS (K4 and intake not run), recorded in `evidence/r1/release/`. Run by the builder on the Owner's workstation at the Owner's request (project thread, 23:49 UTC); superseded. Run 20261222T010541Z of `qa_run.sh 0c11ea8`: all five phases PASS (K4 and intake not run), recorded in `evidence/r1/release/`, run by the builder in the same way |
| A-3 | Independent review of the release. The phase reviews TFAI-RR-R1A-PHASE-001, -002 and TFAI-RR-R1B-PHASE-001 are closed (PR #53, #60, #63), but each was made before its corrections, which the Owner verified (one-round rule). The release record's timeline needs an INDEPENDENT_REVIEW entry at the release commit before OWNER_AUTHORIZATION (OPS-004); The Owner decided how this gate is met | Owner chose a narrow independent release check by ChatGPT, TFAI-RR-REL-R1-001 on PR #65 (project thread, 2026-12-21 14:54 UTC). Posted 2026-12-21 17:22 UTC: CHANGES_REQUIRED, findings REL-R1-REV-001 to -008. Corrected by the builder on the fix pull request with each disposition recorded there; the Owner verifies (one-round rule). Closed when the Owner has verified and merged the corrections. That merge (`1a101a5`) was verified by TFAI-RR-REL-R1-002 (ChatGPT, posted on PR #65 2026-12-21 21:27 UTC): CHANGES_REQUIRED, REL-R1-VER-001 to -005. Owner choice of 21:32 UTC: corrections on PR #67, Owner verification and merge (done 2026-12-21 23:09 UTC, `c690260`), then one delta-only independent re-check at that commit, TFAI-RR-REL-R1-003; it is recorded as INDEPENDENT_REVIEW when only MINOR findings remain; any BLOCKING finding goes back to the Owner. Posted 2026-12-22 00:34 UTC: CHANGES_REQUIRED, REL-R1-VER-002 to -004 closed, REL-R1-DLT-001 BLOCKING, REL-R1-DLT-002 MINOR. Owner choice of 2026-12-22 00:39 UTC: correct it together with REL-R1-KI-001 (PR #68, merged by the Owner 01:03 UTC as `0c11ea8`), repeat A-2 and A-4, then an independent check of this change only, TFAI-RR-REL-R1-004, under the same rule. Posted 2026-12-22 02:06 UTC: PASS_WITH_FINDINGS, two MINOR findings (REL-R1-CHK-001: no summer test of the intake mode check, test added on this branch; REL-R1-CHK-002: `check-release` not run independently). Recorded as INDEPENDENT_REVIEW. CLOSED. It is a static review; independent execution is NOT_EXECUTED |
| A-4 | The rollback R-2 rehearsed on the QA project (REL-R1-REV-006): failure after the migration commit; the branch restored from its retained branch at its head, without the history window; R0 schema head 4, the R0 binding, an authorized R0 tool call and the R0 Worker's `/healthz` checked; the upgraded state preserved | Owner run 20261221T200548Z of `qa_run.sh 1a101a5 --rollback-rehearsal` on the QA child branch `qa-rr`: PASS, 8 of 8 checks, history window not used; recorded in `evidence/r1/release/`. Run 20261221T235713Z of `qa_run.sh c690260 --rollback-rehearsal` on `qa-rr`: PASS, 9 of 9 checks, the retained branch made at the upgrade's RESTORE_POINT step (`restore_point_made_under_the_fence`), history window not used; run by the builder like A-2; superseded. Run 20261222T010916Z of `qa_run.sh 0c11ea8 --rollback-rehearsal` on `qa-rr`: PASS, 9 of 9 checks, history window not used; run by the builder like A-2 |
| A-5 | After A-1 to A-4 pass, the Owner confirms this plan in the project thread. The release record takes that confirmation as its OWNER_AUTHORIZATION entry (the check refuses an authorization recorded before the PRE_DEPLOYMENT check passed); the release decision itself is TFAI-DEC-REL-R1-001 | Confirmed by the Owner on 2026-12-22 02:08 UTC for rev 0.8 (decision card in the project thread; TFAI-DEC-REL-R1-001, Plan confirmation) |

### Known issues in the release commit

None known to the builder. REL-R1-KI-001 (rev 0.6: two functions took the UTC day instead of the Ontario day) is corrected in `0c11ea8` by banking migration 0022, together with REL-R1-DLT-001.

## B. Preparation (Owner; production unchanged)

1. Release checkout beside the R0 one: `cd ~/taxfinanceai && git fetch origin main && git worktree add --detach ~/tfai-r1 <release commit>`. The Python and Node dependencies are unchanged since R0 (`requirements.lock`, `worker/package-lock.json`); `upgrade.sh` finds the main checkout's `.venv` itself (REL-R1-REV-008), and `~/tfai-r1/.venv/bin/python` below may be replaced by `~/taxfinanceai/.venv/bin/python`. Check that the R0 checkout, which R-2 uses, holds R0's files: `git -C ~/taxfinanceai diff --stat v0.1.0-phase1` lists `worker/wrangler.toml` (the deployed values) and nothing else. The branch name does not matter: `dev/sprint-04` (`865c443`) has the same file tree as the tag. Any other file listed: stop and tell the builder.
2. An age key pair for the pre-upgrade archive: `age-keygen -o ~/.tfai-r1/age.key` (mode 600); the public key is `TFAI_BACKUP_RECIPIENT`. Keep a copy of the key file offline; without it the archive cannot be read.
3. The Operator environment of the production installation (the values used at go-live, typed or read from the Owner's own private file, never from Git): `TFAI_DB_NAME`, `TFAI_DB_HOST`, `TFAI_DB_PORT`, `TFAI_OPERATOR_DB_PASSWORD`, `TFAI_DB_PASSWORD`, `TFAI_SECRET_KEY`; plus `TFAI_BACKUP_DB_URL` = the `tfai_migrator` login (P-6), `TFAI_PG_ADMIN_URL` = the Neon project owner URL without its password (password in `PGPASSWORD`), `TFAI_BACKUP_DB_PASSWORD` = a new password for the `tfai_backup` role, `TFAI_BACKUP_RECIPIENT`, `TFAI_BACKUP_IDENTITY=~/.tfai-r1/age.key`, `TFAI_UPGRADE_DIR=~/.tfai-r1/upgrade` (new and empty). New in rev 0.3: `TFAI_UPGRADE_EXPECT_COMPANIES=1` (P-7), and in rev 0.4 `TFAI_UPGRADE_RESTORE_POINT=pre-r1-upgrade` (P-8; required for data class REAL), `TFAI_UPGRADE_WORKER_CONFIG=~/tfai-r1/worker/wrangler.production.toml` and `TFAI_UPGRADE_WORKER_BUILD=~/.tfai-r1/worker-build` (P-4).
4. Read-only checks, nothing written: `cd ~/tfai-r1 && .venv/bin/python manage.py tfai_contract` shows `schema_head` 4 and `data_class` `REAL`; `.venv/bin/python manage.py tfai_upgrade_migrate --users` shows `"result": "OK"` with one active account (P-3; any other answer: stop and tell the builder). Paste both outputs (counts and codes only, no secret) into the thread. The company and business-row count needs the backup reading role, which the upgrade's ROLES step creates, so it runs inside step D (INVENTORY, before the fence).
5. The production Worker configuration and build (P-4), made before the upgrade so that a defect in it cannot leave production without a Worker:
   1. `cp ~/tfai-r1/worker/wrangler.toml ~/tfai-r1/worker/wrangler.production.toml` (ignored by Git) and set in it the values of the R0 file that is deployed today (`~/taxfinanceai/worker/wrangler.toml`): the Worker `name`, `PUBLIC_ORIGIN`, and the KV namespace id, now under `[[kv_namespaces]]` with `binding = "OAUTH_KV"`; `DATA_CLASS = "REAL"`. `SCHEMA_HEAD_MIN` and `SCHEMA_HEAD_MAX` stay the release's `36`. `INSTANCE_UID`, `CONTRACT_DIGEST` and `DEPLOY_EPOCH` stay as they are: step E fills them.
   2. `cd ~/tfai-r1/worker && npm ci --ignore-scripts && npx wrangler deploy --dry-run --config wrangler.production.toml --outdir ~/.tfai-r1/worker-build`.
   3. `cd ~/tfai-r1 && .venv/bin/python release/worker_config.py check --config worker/wrangler.production.toml --data-class REAL --build ~/.tfai-r1/worker-build` prints `WORKER_CONFIG_OK` (it never prints the origin or the namespace id). The upgrade's PREFLIGHT runs the same check again.
   4. `cd ~/taxfinanceai/worker && npx wrangler deployments list` (or `npx wrangler versions list`): note the version id of the R0 Worker deployed today, for R-2.
6. The Neon CLI for R-2 (no cost): `npx neonctl auth` once; `npx neonctl --project-id <production project id> branches list` shows the production branch. The project id is typed, never written to a file in the repository.

## C. Restore point: a retained branch (Owner, Neon; rev 0.4: made inside step D)

The retained branch `pre-r1-upgrade` is a branch of production, with no compute, made while the upgrade waits under the fence at its RESTORE_POINT step (step D), so that the application's writers are stopped between the branch and the migration, within the limits stated in `release/upgrade.md` P-8 (REL-R1-VER-004). The upgrade records a digest of every setup, binding and business table before and after the branch is made (`restore_point_before.json`, `restore_point_after.json`; digests only) and goes on to the migration only when nothing changed and the typed name is the branch's. Do not make the branch before step D.

It holds the R0 database exactly as it is before the migration (fenced), whatever the age of the history window, and is the source of rollback R-2. It costs no compute and, on an installation without Owner data, almost no storage (Free plan: 10 branches per project). It is kept until the Owner accepts the release (step I). The pre-upgrade archive of step D (encrypted to the B-2 key and verified) stays a second copy; it is not the rollback path, because the R0 code cannot restore it on Neon (`release/upgrade.md` P-5, §4).

## D. Upgrade (Owner, WSL)

Two WSL windows: window 1 runs the upgrade; window 2 is for the Neon CLI. Never type anything in window 1 except the branch name when it asks for it.

```bash
# window 1
cd ~/tfai-r1 && bash release/upgrade.sh
```

Before starting window 1, in window 2, note the production branch's `id` and check that no `pre-r1-upgrade` branch exists:

```bash
npx neonctl --project-id <production project id> branches get <production branch> --output json
npx neonctl --project-id <production project id> branches list
```

If `pre-r1-upgrade` is already listed, it comes from an earlier attempt and must not be used: do not start window 1, and tell the builder.

When window 1 prints `UPGRADE_WAITING_FOR_RESTORE_POINT` (after FENCED_INVENTORY; the fence is on), in window 2:

```bash
npx neonctl --project-id <production project id> branches create --name pre-r1-upgrade --parent <production branch> --no-compute --output json; echo "exit $?"
npx neonctl --project-id <production project id> branches get pre-r1-upgrade --output json
```

The upgrade cannot see Neon, so these checks are the Owner's. All four must hold:

1. the create command printed `exit 0` in this attempt;
2. the `id` that `branches get` shows is the `id` that the create command printed;
3. its `parent_id` is the `id` of the production branch noted before;
4. its `created_at` (UTC) is after window 1 began to wait.

Only then type `pre-r1-upgrade` in window 1 and press Enter. If one does not hold, a branch of that name in the list is no confirmation: do not type the name; press Enter on an empty line, which stops the upgrade before the migration. The branch ids stay in the Owner's terminal. `E-UPGRADE-DRIFT` or `E-UPGRADE-RESTORE-POINT` (RESTORE_POINT): stop, run `bash release/rollback.sh` (R-1), delete the branch (`branches delete pre-r1-upgrade`) and tell the builder.

Expected: the steps PREFLIGHT, ROLES, INVENTORY, FENCE_ON, BACKUP, FENCED_INVENTORY, RESTORE_POINT, MIGRATE, SMOKE, FENCE_OFF each `OK` in `$TFAI_UPGRADE_DIR/steps.log`, and `UPGRADE_OK schema_head=36`. From MIGRATE on, the R0 Worker refuses every database action until step E (expected; H-01). Paste `steps.log`, `pre_state.json`, `users_pre.json`, `inventory_pre.json`, `inventory.json`, `worker_config.txt`, `restore_point.txt`, `post_state.json` and `backup_verify.json` into the thread (counts, codes and states only; no secrets, names or values).

- `E-UPGRADE-NOT-EMPTY` (INVENTORY or FENCED_INVENTORY): production holds another company or a business row, so the no-data basis does not hold. The upgrade stopped before the migration; after FENCED_INVENTORY run `bash release/rollback.sh` (R-1). Nothing was changed but the backup roles. Tell the builder: a data-preserving plan is needed before any new attempt.
- `E-SECOND-USER` (PREFLIGHT, INVENTORY or FENCED_INVENTORY), `E-UPGRADE-WORKER-CONFIG`, `E-UPGRADE-TOOL` or `E-UPGRADE-PYTHON` (PREFLIGHT): fix the cause and run again with a new, empty `TFAI_UPGRADE_DIR`; R-1 when the fence was set.

Keep `pre_upgrade.age` and the key until the Owner accepts the release (step I).

## E. Worker (Owner, WSL)

1. `cd ~/tfai-r1 && .venv/bin/python release/worker_config.py fill --config worker/wrangler.production.toml --binding $TFAI_UPGRADE_DIR/binding.json` writes `INSTANCE_UID`, `CONTRACT_DIGEST` and `DEPLOY_EPOCH` from the upgraded database (schema head 36) and checks the file again: `WORKER_CONFIG_OK`.
2. New secrets, in `~/tfai-r1/worker` (the others, `DATABASE_URL`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `TFAI_CHANNEL_KEY`, stay as they are):
   `printf '%s' "postgresql://tfai_backup:<password of B-3>@<host>/<database>?sslmode=require" | npx wrangler secret put BACKUP_DATABASE_URL --config wrangler.production.toml` and `printf '%s' '<Daily Log link>' | npx wrangler secret put DAILY_LOG_URL --config wrangler.production.toml`.
3. `cd ~/tfai-r1/worker && npx wrangler deploy --config wrangler.production.toml`. Note the version id.
4. `curl -s <PUBLIC_ORIGIN>/healthz` shows `"ok":true,"schema_head":36,"bindings_ok":true,"data_class":"REAL"`. Paste it into the thread.

## F. Connections and first checks (Owner, then builder read-only)

1. The tool catalogue changed (H-07): in Claude and in ChatGPT, remove and add the TaxFinanceAI connector again, sign in with the one Google account.
2. Builder, through the connector (read-only): the tool list (the R1 catalogue), `company_list`, the status view `/app/status` checks the Owner pastes. Nothing is created or changed.
3. Builder records the production MIGRATION and the DEPLOYED timeline entry in the release record (pushed on the release branch).

## G. Nightly backup (Owner; WP-09a K4 module; before the first real data)

`docs/runbook/TFAI_K4_Backup_Setup.md` §§2 to 7, with the production Worker in place of `taxfinanceai-qa`, a new Apps Script project "TFAI Backup" and a production backup key pair (not the QA test key). The next morning: the first set `RELEASED`, verified from the Drive folder without the key. **When:** before the first real document or figure enters the system (rev 0.2); while the instance holds no Owner data there is nothing for it to protect. The RPO target of 24 hours applies from the first real data.

## H. Drive intake (Owner; WP-02 and WP-03 K4 module)

`docs/runbook/TFAI_K4_Intake_Setup.md` §§2 and 3 for the production Drive (Inbox and Processed folders of each company). Then step G, then the first real use: the Wave exports (general ledger detail, trial balance) and the bank and card statements of one company and one year through the Inbox (TFAI-DEC-R1B-001 point 6).

## I. Clean-up (Owner's choice, after acceptance)

Keep the branch `pre-r1-upgrade`, `pre_upgrade.age` and its key until the Owner accepts the release (OWNER_ACCEPTANCE): R-2 depends on the branch, and an R1 nightly set is no R0 rollback point. After acceptance: `npx neonctl --project-id <production project id> branches delete pre-r1-upgrade`, and `pre_upgrade.age` may be deleted. `git worktree remove ~/tfai-r1` only after the next release. `wrangler.production.toml` stays in the release checkout for the next release.

## Rollback plan

The Owner decides; the builder recommends. Roll back when step D ends in `UPGRADE_FAILED`, or when `/healthz` in step E does not show schema head 36 with `bindings_ok` within 30 minutes of `UPGRADE_OK`, or when step F shows a defect that blocks use and has no fix within the day. The instance is fenced or refused from the start of step D until step E passes, and it holds no Owner data (rev 0.2), so a rollback in that window loses nothing. After the first real use, a rollback would also remove that use's data; it is then decided case by case.

| Id | Situation | Action | Result |
|---|---|---|---|
| R-1 | Failure before the migration commits (PREFLIGHT, ROLES, INVENTORY, FENCE_ON, BACKUP, FENCED_INVENTORY, RESTORE_POINT, MIGRATE; `E-UPGRADE-DRIFT`, `E-UPGRADE-RESTORE-POINT`, `E-SECOND-USER`, `E-UPGRADE-NOT-EMPTY`; an interruption inside MIGRATE) | `bash release/rollback.sh` with the same `TFAI_UPGRADE_DIR` (`release/upgrade.md` §3, §4) | `ROLLBACK_NOT_NEEDED`; fence off; the R0 Worker serves as before. Roles created by ROLES stay; they hold no data |
| R-2 | Failure after the commit (SMOKE, FENCE_OFF), or the new Worker cannot be made healthy, or a blocking defect before acceptance. Rehearsed on the QA project (A-4) | 1. Cloudflare, in `~/taxfinanceai/worker`: `npx wrangler rollback <R0 version id of B-5>`, or deploy the R0 checkout's Worker again (`npx wrangler deploy`). 2. Neon, from the retained branch at its head (no history window): `npx neonctl --project-id <production project id> branches restore <production branch> pre-r1-upgrade --preserve-under-name r1-upgraded-<date>`. The connection string stays the same, so `DATABASE_URL` and the Operator environment do not change; the upgraded state is preserved as `r1-upgraded-<date>` for diagnosis; production becomes a child branch (no effect on the Free plan, which has no backup schedules). (The Console's Backup & Restore page restores only from a root branch, so the CLI is used.) 3. The restored R0 is fenced (the branch was made under the fence): `cd ~/taxfinanceai && .venv/bin/python manage.py tfai_maintenance --off`. Verify: `.venv/bin/python manage.py tfai_contract` shows `schema_head` 4 with the `instance_uid`, `contract_digest` and `deploy_epoch` of B-4; `curl -s <PUBLIC_ORIGIN>/healthz` shows `"schema_head":4,"bindings_ok":true`; in Claude, remove and add the TaxFinanceAI connector again and call `company_list`. Paste the outputs | R0 serves as before the upgrade, with its own binding, and the upgraded database is kept for diagnosis. The archive `pre_upgrade.age` stays a second copy. With no Owner data, fixing forward (correct the defect, then upgrade again from R0) is the alternative the Owner may choose instead |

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
