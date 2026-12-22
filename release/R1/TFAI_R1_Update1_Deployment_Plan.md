# Deployment plan: update 1 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-002, revision 0.1 (2026-12-22). DRAFT: not confirmed by the Owner |
| What it deploys | `00915ef` on main (merge of PR #69, 2026-12-22 10:35 UTC): the corrections REL-R1-USE-001 to -005, so that bank and card statements and ledger reports in every agreed format go from the Inbox to a complete reconciliation (`docs/design/TFAI_REL_R1_Review_Build_Note.md` §§7 and 8) |
| From, to | `0c11ea8` (schema head 36, in production since 2026-12-22 02:37 UTC, Deployed, not accepted) to `00915ef` (schema head **37**) |
| Authority | None yet. TFAI-DEC-REL-R1-001 covers the first deployment. This update needs its own explicit Owner authorization (gate U-5) |
| Release record | `release/R1/TFAI_Release_Record_U1.json`; evidence in `evidence/r1/update1/`. The record and the evidence of the first deployment stay unchanged |
| Procedures used | `release/upgrade.md`; the first plan, `release/R1/TFAI_R1_Deployment_Plan.md`, for everything this plan does not change |
| Who | Every production step: the Owner. A step the Owner hands to the builder in writing is named in the decision record (as step E of the first deployment was). The passwords are typed by the Owner only |
| Cost | None |
| Time | About 30 minutes, not between 01:30 and 04:00 Toronto time (the nightly backup starts between 02:00 and 03:00) |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | One migration, `banking.0023_rel_r1_use`: new nullable columns, constraints and indexes on two ledger tables (`tfai_ledger_report`, `tfai_ledger_snapshot`, both empty in production), the parser version `CSV@3` in place of `CSV@2`, function bodies, and the parameters of three tools (`ledger_report_import`, `trial_balance_import`, `extraction_submit`). No table is added or dropped; the Owner's set-up (company, backup key, agents, compliance decisions, backup sets) is not changed |
| Worker | The Confirmation view shows one form per page; schema pins 37 |
| Contract digest | It changes, because tool parameters change. The Worker configuration is filled again from the upgraded database, and the TaxFinanceAI connector is connected again in Claude and in ChatGPT |
| Worker secrets | None is new and none changes |
| Database roles | None is new. `TFAI_PG_ADMIN_URL` and `TFAI_BACKUP_DB_PASSWORD` stay unset: the ROLES step then only checks the existing roles, and the password of `tfai_backup` stays the one the Worker has |
| Google Apps Script (backup and intake) | No change; the installed files stay. The builder compares the `agent/k4` files of the two commits before the update |
| Backup key, agents, compliance decisions | Stay. Step 6 records one corrected text |

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| U-1 | Release record: `tools/release_evidence.py check-release release/R1/TFAI_Release_Record_U1.json` has no gap before deployment | PASS: 15 of 15, no gap before deployment |
| U-2 | QA run at `00915ef` on the QA Neon project | PASS: run 20261222T104114Z, five phases (K4 and intake NOT_RUN); builder-run on the Owner's workstation |
| U-3 | The path of production: 36 to 37, and back to 36 with the code of `0c11ea8`. (a) Local test `tests/test_rel_r1_previous_release.py`: the deployed release with a backup key, both agents, a backup set and a compliance decision is upgraded; every set-up row is unchanged; the next backup night releases the first set; the retained copy runs with the old code. (b) Rehearsal on the QA project, `qa_run.sh 00915ef --rollback-rehearsal --from 0c11ea8` | (a) PASS on the local cluster. (b) PASS, 9 of 9: run 20261222T105533Z. The first run, 20261222T104939Z, was FAIL (8 of 9): the script read the answer of the Worker version before the deploy; the script was corrected |
| U-4 | Independent check of this change only, TFAI-RR-REL-R1-005 (ChatGPT, on PR #65), with no BLOCKING or MAJOR finding open | OPEN |
| U-5 | Owner authorization of this plan and of the production update, after U-1 to U-4 | OPEN |
| U-6 | Production still holds no Owner data: one company (the synthetic test company) and no business row. The upgrade checks it itself (INVENTORY, FENCED_INVENTORY) | Checked at the update |
| U-7 | The first scheduled backup set is RELEASED and opens with the offline key (first plan, step G) | OPEN |

Not executed anywhere: a run with a real AI host, its real Drive connector and a real PDF, and real exports of Wave or another ledger package. The tests use synthetic files with invented layouts. The first real use shows whether the real layouts are read; a refused layout stops with a code and changes nothing.

## 3. Steps

One script does steps 1 to 6: `release/R1/update1.sh` (with `update1.py`), taken at the commit the authorization names. `prepare` is steps 1 to 3 and changes nothing in production; `update` is steps 4 and 5 and starts only after the typed word `UPDATE`; `text` is step 6. It asks for the two database passwords, stops at the first failed check, rolls nothing back by itself, and prints codes, counts and states only. `tests/test_rel_r1_update1.py` runs all of it against a local installation at `0c11ea8` with stand-ins for Neon's CLI, npm, wrangler and curl.

1. **Checkout.** `git worktree add --detach ~/tfai-r1u1 00915ef`, beside `~/tfai-r1` (`0c11ea8`), which stays unchanged for the rollback. `~/taxfinanceai` (R0) is not touched.
2. **Worker configuration and build.** Copy `~/tfai-r1/worker/wrangler.production.toml` into `~/tfai-r1u1/worker/`, set `SCHEMA_HEAD_MIN` and `SCHEMA_HEAD_MAX` to 37; `npm ci --ignore-scripts`; dry-run build into a new directory; `release/worker_config.py check` prints `WORKER_CONFIG_OK`. Note the version id of the Worker deployed now (`wrangler deployments list`), for the rollback.
3. **Read-only checks.** The Operator and application logins; `tfai_contract` shows schema head 36 and `REAL`; `tfai_upgrade_migrate --users` is OK; the production project and its default branch are identified; no branch `pre-r1-update-1` exists; the project has room for one more branch.
4. **Upgrade.** `release/upgrade.sh` in `~/tfai-r1u1` with a new, empty `TFAI_UPGRADE_DIR`, `TFAI_UPGRADE_EXPECT_COMPANIES=1`, `TFAI_UPGRADE_RESTORE_POINT=pre-r1-update-1`, the Worker configuration and build of step 2, and the age key of the first deployment. While it waits at RESTORE_POINT under the fence, the script makes the retained branch `pre-r1-update-1` from the production branch with no compute, and the four checks of the first plan (section D) must hold: made in this attempt, the same id, the production branch as parent, created after the wait began. Only then is the name given to the upgrade. Expected: ten steps OK and `UPGRADE_OK schema_head=37`. From MIGRATE until step 5 ends, the old Worker refuses every database action (expected).
5. **Worker.** `release/worker_config.py fill` with the new `binding.json`; `wrangler deploy --config wrangler.production.toml`; `/healthz` shows `"ok":true`, schema head 37, `"bindings_ok":true`, `REAL`. The first answers may be `{"ok":false}`, or may still come from the Worker version before (`"ok":true` with schema range 36), for about a minute: only an answer with schema head 37 counts.
6. **Corrected retention text.** Compliance decision 3 (2026-12-22) carries a text on disconnection from decision 1 which says that the assistants do not use their own Drive connectors. That contradicts `AI_DRIVE_CONNECTOR` = `PERMITTED`. No function reads the text: `tfai_op_compliance_decide` only checks that it is present. A new decision with the same paths, account, projects and documents records the text of section 4. The Owner reads it and types `PERMIT`; anything else records nothing.
7. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector and sign in. The builder checks through the connector, read-only: the tool list equals the catalogue of `00915ef`, `extraction_submit` has the parameter `table`, one company, `backup_status` as before.
8. **Next morning.** The builder checks that the backup set made after the update is RELEASED.
9. **Operations project.** The builder updates the reference, the issue list and the setup guide; the Owner replaces the two context files. After that the first real file may go into the Inbox.

## 4. Text for step 6 (a proposal; the determination is the Owner's)

`accounting_retention` stays as it is. `on_disconnection` becomes:

> When a Google access path is disconnected or revoked (the assistant's own Google Drive connector, the verifier or writer credential, the intake agent's grant), it reads nothing more, and refresh tokens held on the Owner's computer are deleted. No Google technical information (embeddings, indexes, profiles) is kept by TaxFinanceAI. The files stay in the Owner's Google Drive. Values that an assistant read through its connector and the Owner confirmed are accounting records: they stay, with the source hashes, for the statutory retention, like the verified records. Values not confirmed stay marked as unconfirmed until the Owner's reset, archive or delete command. What an AI provider keeps in its own chats follows that provider's terms.

Fact for the determination: the Google Workspace AI Tools Addendum, in force from 2027-02-01, says that user data obtained through an AI-driven tool is not kept after the tool is disconnected, and it is silent on data the user directs a tool to save elsewhere and on personal accounts (`docs/design/TFAI_H2_Compliance_Decision_Input.md`, F2 to F4 and F10). Whether confirmed values fall under it is the Owner's determination, not the builder's.

## 5. Rollback

The Owner decides; the builder recommends. Roll back when step 4 ends in `UPGRADE_FAILED`, when `/healthz` is not as expected within 30 minutes of `UPGRADE_OK`, or when step 7 shows a defect that blocks use. Until the first real file, a rollback loses no Owner data; it does lose set-up changes made after the branch (a compliance decision of step 6 is then recorded again).

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u1` with the same `TFAI_UPGRADE_DIR`: `ROLLBACK_NOT_NEEDED`, fence off; the Worker of `0c11ea8` serves as before. Delete the branch `pre-r1-update-1` if it was made |
| R-2 | Failure after the commit, or an unhealthy Worker | 1. `npx wrangler rollback <version id of step 2>` in `~/tfai-r1/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-1 --preserve-under-name r1u1-upgraded-<date>`; the connection string stays the same. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1`, because the branch was made under the fence. 4. `tfai_contract` shows schema head 36 and the earlier binding, `/healthz` shows 36 with `bindings_ok` (an answer with 37 is still the Worker version before: ask again), and the connector is connected again |

R-2 needs two branches in the production project, the retained branch and the preserved one; the Free plan allows 10 per project (https://neon.com/docs/introduction/plans, read 2026-12-22). The branch `pre-r1-upgrade` (R0) and the archives stay until the Owner accepts the release. A rollback is recorded in the release record and in the Daily Log.
