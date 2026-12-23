# Deployment plan: update 1 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-002, revision 0.7 (2026-12-23; the release check TFAI-RR-REL-R1-010 is answered: new release commit, REL-R1-TCK-001). DRAFT: not confirmed by the Owner |
| What it deploys | `9f9dd93` on main (merge of PR #75, 2026-12-23 00:11 UTC): the corrections REL-R1-USE-001 to -005 (PR #69, `00915ef`) with those of their checks, REL-R1-UPD-001 to -005 and -009 (PR #70, `da37cb6`), REL-R1-FIX-001 to -003 (PR #71, `a507248`), REL-R1-FCK-001 to -003 (PR #72, `986e107`), REL-R1-RCK-001 and -002 (PR #73, `c6da0c5`), REL-R1-NCK-001 and -002 (PR #74, `7de731c`) and REL-R1-TCK-001 (PR #75); `00915ef`, `da37cb6`, `a507248`, `986e107`, `c6da0c5` and `7de731c` were never deployed, so that bank and card statements and ledger reports in every agreed format go from the Inbox to a complete reconciliation (`docs/design/TFAI_REL_R1_Review_Build_Note.md` §§7 to 14) |
| From, to | `0c11ea8` (schema head 36, in production since 2026-12-22 02:37 UTC, Deployed, not accepted) to `9f9dd93` (schema head **43**) |
| Authority | None yet. TFAI-DEC-REL-R1-001 covers the first deployment. This update needs its own explicit Owner authorization (gate U-5) |
| Release record | `release/R1/TFAI_Release_Record_U1.json`; evidence in `evidence/r1/update1/9f9dd93/` (`evidence/r1/update1/` itself holds the records of `00915ef`, and `da37cb6/`, `a507248/`, `986e107/`, `c6da0c5/` and `7de731c/` below it those of these commits, all superseded). The record and the evidence of the first deployment stay unchanged |
| Procedures used | `release/upgrade.md`; the first plan, `release/R1/TFAI_R1_Deployment_Plan.md`, for everything this plan does not change |
| Who | Every production step: the Owner. A step the Owner hands to the builder in writing is named in the decision record (as step E of the first deployment was). The passwords are typed by the Owner only |
| Cost | None |
| Time | About 30 minutes, not between 01:30 and 04:00 Toronto time (the nightly backup starts between 02:00 and 03:00) |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | Seven migrations in one transaction, `banking.0023_rel_r1_use`, `banking.0024_rel_r1_upd`, `banking.0025_rel_r1_fix`, `banking.0026_rel_r1_fck`, `banking.0027_rel_r1_rck`, `banking.0028_rel_r1_nck` and `banking.0029_rel_r1_tck`: new nullable columns, constraints and indexes on two ledger tables (`tfai_ledger_report`, `tfai_ledger_snapshot`, both empty in production), the parser version `CSV@3` in place of `CSV@2`, function bodies, and the parameters of three tools (`ledger_report_import`, `trial_balance_import`, `extraction_submit`). No table is added or dropped; the Owner's set-up (company, backup key, agents, compliance decisions, backup sets) is not changed |
| Worker | The Confirmation view shows one form per page; schema pins 43 |
| Contract digest | It changes, because tool parameters change. The Worker configuration is filled again from the upgraded database, and the TaxFinanceAI connector is connected again in Claude and in ChatGPT |
| Worker secrets | None is new and none changes |
| Database roles | None is new. `TFAI_PG_ADMIN_URL` and `TFAI_BACKUP_DB_PASSWORD` stay unset: the ROLES step then only checks the existing roles, and the password of `tfai_backup` stays the one the Worker has |
| Google Apps Script (backup and intake) | No change; the installed files stay. The builder compares the `agent/k4` files of the two commits before the update |
| Backup key, agents, compliance decisions | Stay. Step 6 records one corrected text |

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| U-1 | Release record: `tools/release_evidence.py check-release release/R1/TFAI_Release_Record_U1.json` has no gap before deployment | PASS, 15 of 15; deployment stays blocked until U-4 and U-5 |
| U-2 | QA run at `9f9dd93` on the QA Neon project | PASS, run 20261223T005205Z, five phases (`K4_PREPARATION` and `INTAKE_REAL_DRIVE` NOT_RUN) |
| U-3 | The path of production: 36 to 43, and back to 36 with the code of `0c11ea8`. (a) Local test `tests/test_rel_r1_previous_release.py`. (b) Rehearsal on the QA project, `qa_run.sh 9f9dd93 --rollback-rehearsal --from 0c11ea8`. The table below says what each one proves | (a) PASS (1 test). (b) PASS, run 20261223T005629Z, 17 of 17 checks |
| U-4 | Independent check of this change only (ChatGPT, on PR #65), with no BLOCKING or MAJOR finding open. TFAI-RR-REL-R1-005 at `00915ef`: CHANGES_REQUIRED, nine findings, all corrected. TFAI-RR-REL-R1-006 at `da37cb6`: CHANGES_REQUIRED, five findings, all corrected. TFAI-RR-REL-R1-007 at `a507248`: CHANGES_REQUIRED, three findings, all corrected. TFAI-RR-REL-R1-008 at `986e107`: CHANGES_REQUIRED, two findings, both corrected. TFAI-RR-REL-R1-009 at `c6da0c5`: CHANGES_REQUIRED, two findings, both corrected. TFAI-RR-REL-R1-010 at `7de731c`: CHANGES_REQUIRED, one finding, corrected. TFAI-RR-REL-R1-011 checks that correction | OPEN |
| U-5 | Owner authorization of this plan and of the production update, after U-1 to U-4 | OPEN |
| U-6 | Production still holds no Owner data: one company (the synthetic test company) and no business row. The upgrade checks it itself (INVENTORY, FENCED_INVENTORY) | Checked at the update |
| U-7 | The first scheduled backup set is RELEASED and opens with the offline key (first plan, step G) | RELEASED: yes (2026-12-22 07:47 UTC; read with `backup_status` at 12:30 UTC). Private key: a set verified and decrypted by the Owner on 2026-12-22 (12:53 UTC) |

What U-3 proves (REL-R1-UPD-007):

| Step | (a) local test, PostgreSQL 17 cluster of the test suite | (b) rehearsal, QA Neon project and QA Worker |
|---|---|---|
| Installation with production's history: R0, upgraded to `0c11ea8` by that release's own script | Yes | Yes |
| Existing set-up: backup key, backup agent, one backup set, intake agent, compliance decision | Yes; data class REAL | Yes, synthetic values; data class SYNTHETIC |
| Worker of `0c11ea8` deployed and healthy at 36 before the upgrade | No | Yes |
| Upgrade with the archive and the retained point under the fence | Yes; a database copy stands for the Neon branch | Yes; a Neon branch |
| Every set-up row unchanged, the next backup night releases the first set | Yes | Yes |
| Worker of `9f9dd93` deployed and healthy at 43 on the upgraded database | No | Yes |
| Restore from the retained point, fence off with the old code, same binding, same set-up rows, a backup night with the old code | Yes, on the copy | Yes, by `neonctl branches restore` |
| Worker back by `wrangler rollback` to the noted version, healthy at 36 | No | Yes |
| The upgraded database is preserved | Not applicable | Yes |

NOT_EXECUTED in both: the connection of Claude or ChatGPT to the Worker before, between and after; the Google Apps Script agents (the local stand-in of the backup agent runs instead); the production project itself.

Not executed anywhere: a run with a real AI host, its real Drive connector and a real PDF, and real exports of Wave or another ledger package. The tests use synthetic files with invented layouts. The first real use shows whether the real layouts are read; a refused layout stops with a code and changes nothing.

## 3. Steps

One script does steps 1 to 6: `release/R1/update1.sh` (with `update1.py`), taken at the commit the authorization names. `prepare` is steps 1 to 3 and changes nothing in production; `update` is steps 4 and 5 and starts only after the typed word `UPDATE`; `text` is step 6. It asks for the two database passwords, stops at the first failed check, rolls nothing back by itself, and prints codes, counts and states only. `tests/test_rel_r1_update1.py` runs all of it against a local installation at `0c11ea8` with stand-ins for Neon's CLI, npm, wrangler and curl.

1. **Checkout.** `git worktree add --detach ~/tfai-r1u1 9f9dd93`, beside `~/tfai-r1` (`0c11ea8`), which stays unchanged for the rollback. `~/taxfinanceai` (R0) is not touched.
2. **Worker configuration and build.** Copy `~/tfai-r1/worker/wrangler.production.toml` into `~/tfai-r1u1/worker/`, set `SCHEMA_HEAD_MIN` and `SCHEMA_HEAD_MAX` to 43; `npm ci --ignore-scripts`; dry-run build into a new directory; `release/worker_config.py check` prints `WORKER_CONFIG_OK`. Note the version id of the Worker deployed now (`wrangler deployments list`), for the rollback.
3. **Read-only checks.** The Operator and application logins; `tfai_contract` shows schema head 36 and `REAL`; `tfai_upgrade_migrate --users` is OK; the production project and its default branch are identified; no branch `pre-r1-update-1` exists; the project has at least **two** free branch places (at most 8 of the 10 branches of the Free plan in use): one for the retained branch of step 4 and one for the preserved branch of the rollback R-2. With fewer, the script stops here, before anything is changed.
4. **Upgrade.** `release/upgrade.sh` in `~/tfai-r1u1` with a new, empty `TFAI_UPGRADE_DIR`, `TFAI_UPGRADE_EXPECT_COMPANIES=1`, `TFAI_UPGRADE_RESTORE_POINT=pre-r1-update-1`, the Worker configuration and build of step 2, and the age key of the first deployment. While it waits at RESTORE_POINT under the fence, the script makes the retained branch `pre-r1-update-1` from the production branch with no compute, and the four checks of the first plan (section D) must hold: made in this attempt, the same id, the production branch as parent, created after the wait began. Only then is the name given to the upgrade. Expected: ten steps OK and `UPGRADE_OK schema_head=43`. From MIGRATE until step 5 ends, the old Worker refuses every database action (expected).
5. **Worker.** `release/worker_config.py fill` with the new `binding.json`; `wrangler deploy --config wrangler.production.toml`; `/healthz` shows `"ok":true`, schema head 43, `"bindings_ok":true`, `REAL`. The first answers may be `{"ok":false}`, or may still come from the Worker version before (`"ok":true` with schema range 36), for about a minute: only an answer with schema head 43 counts.
6. **Corrected retention text.** Compliance decision 3 (2026-12-22) carries a text on disconnection from decision 1 which says that the assistants do not use their own Drive connectors. That contradicts `AI_DRIVE_CONNECTOR` = `PERMITTED`. No function reads the text: `tfai_op_compliance_decide` only checks that it is present. A new decision with the same paths, account, projects and documents records the text of section 4. The Owner reads it and types `PERMIT`; anything else records nothing.
7. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector and sign in. The builder checks through the connector, read-only: the tool list equals the catalogue of `9f9dd93`, `extraction_submit` has the parameter `table` with `page_count`, one company, `backup_status` as before.
8. **Next morning.** The builder checks that the backup set made after the update is RELEASED.
9. **Operations project.** The builder updates the reference, the issue list and the setup guide; the Owner replaces the two context files. After that the first real file may go into the Inbox.

## 4. Text for step 6 (a proposal; the determination is the Owner's)

`accounting_retention` stays as it is. `on_disconnection` becomes:

> Recording a compliance decision disconnects nothing by itself; the Owner disconnects each Google access path: the assistant's own Google Drive connector at its host (Claude or ChatGPT) and in the Google account; the verifier and writer credentials in the Google account, and then their refresh tokens on the Owner's computer, which the Owner deletes; the intake agent by revoking it in TaxFinanceAI and its grant in the Google account. A disconnected path gives TaxFinanceAI nothing more, and nothing is erased automatically at that moment. The files stay in the Owner's Google Drive. Kept as accounting records for the statutory retention: values that an assistant read through its connector and the Owner confirmed, with the source hashes, and the verified records. Kept until the Owner's reset, archive or delete command: values not confirmed (they stay marked as unconfirmed), file names and ids, hashes, and the masked text of CSV and text files. Encrypted backup sets that hold these data stay until their rotation. TaxFinanceAI keeps no Google technical information (embeddings, indexes, profiles). What an AI provider keeps of its own chats follows that provider's terms; TaxFinanceAI neither controls nor checks it.

Who does what, so that the text is not read as an automatic effect (REL-R1-UPD-008):

| Path | Disconnected by, and where | What TaxFinanceAI does |
|---|---|---|
| `AI_DRIVE_CONNECTOR` | The Owner: in the settings of Claude and of ChatGPT, and in the Google account (Security, connections to third-party apps) | Nothing at the host: it holds no token of that connector and cannot revoke it. A decision or `tfai_compliance_reopen` only makes it refuse operations of the path |
| `VERIFIER`, `EXPORT_WRITER`, `OPERATOR_COPY` | The Owner: revoke the app's access in the Google account, then delete the stored refresh tokens on the Owner's computer (`~/.tfai/drive_token.json` and `~/.tfai/drive_writer_token.json`, or the entries in the system's credential store) | Nothing by itself; no command deletes the tokens |
| `AGENT_INTAKE` | The Owner: `manage.py tfai_bk agent-revoke`, and in the Google account the grant of the Apps Script project | Refuses the revoked agent (`E-AGENT-REVOKED`) |

Kept after a disconnection, until the Owner's own command or the backup rotation (14 daily, 8 weekly, 12 monthly, 7 yearly sets): what the text lists. The builder gives no guarantee about what Google or an AI provider keeps.

Fact for the determination: the Google Workspace AI Tools Addendum, in force from 2027-02-01, says that user data obtained through an AI-driven tool is not kept after the tool is disconnected, and it is silent on data the user directs a tool to save elsewhere and on personal accounts (`docs/design/TFAI_H2_Compliance_Decision_Input.md`, F2 to F4 and F10). Whether confirmed values fall under it is the Owner's determination, not the builder's.

## 5. Rollback

The Owner decides; the builder recommends. Roll back when step 4 ends in `UPGRADE_FAILED`, when `/healthz` is not as expected within 30 minutes of `UPGRADE_OK`, or when step 7 shows a defect that blocks use. Until the first real file, a rollback loses no Owner data; it does lose set-up changes made after the branch (a compliance decision of step 6 is then recorded again).

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u1` with the same `TFAI_UPGRADE_DIR`: `ROLLBACK_NOT_NEEDED`, fence off; the Worker of `0c11ea8` serves as before. Delete the branch `pre-r1-update-1` if it was made |
| R-2 | Failure after the commit, or an unhealthy Worker | 1. `npx wrangler rollback <version id of step 2> --config wrangler.production.toml` in `~/tfai-r1/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-1 --preserve-under-name r1u1-upgraded-<date>`; the connection string stays the same. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1`, because the branch was made under the fence. 4. `tfai_contract` shows schema head 36 and the earlier binding, `/healthz` shows 36 with `bindings_ok` (an answer with 43 is still the Worker version before: ask again), and the connector is connected again |

R-2 needs two branches in the production project, the retained branch and the preserved one (step 3 checks both places before the migration); the Free plan allows 10 per project (https://neon.com/docs/introduction/plans, read 2026-12-22). The branch `pre-r1-upgrade` (R0) and the archives stay until the Owner accepts the release. A rollback is recorded in the release record and in the Daily Log.
