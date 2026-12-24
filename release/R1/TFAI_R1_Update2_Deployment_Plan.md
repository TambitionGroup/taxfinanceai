# Deployment plan: update 2 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-004, revision 0.1 (2026-12-24) |
| Status | PROPOSED. It authorizes nothing: production needs the Owner's written authorization of this plan (gate V-6) |
| What it deploys | `7282127` on main (merge of PR #79, 2026-12-24 02:12 UTC): PR #77 (`63f58e1`, UL-023, also deployable alone by TFAI-DEPLOY-R1-003), PR #78 (`975a4f9`, walkthrough corrections and the new look, schema head 45) and PR #79 (Inbox folders by year and kind, schema head 46; company set-up in one step, schema head 47). Build note `docs/design/TFAI_REL_R1_Review_Build_Note.md`, sections 19 to 22 |
| From, to | Schema head 44 to **47**. The running Worker may be the one of `cf7cb65` or, when the Owner has run the correction UL-023, the one of `63f58e1`; the database is the same in both cases |
| Procedures used | `release/upgrade.md`; the plan of update 1 (`release/R1/TFAI_R1_Update1_Deployment_Plan.md`) for everything this plan does not change |
| Who | Every production step: the Owner. The builder never changes production |
| Cost | None |
| Time | About 30 minutes for steps 1 to 5 and 10 minutes for step 6, not between 01:30 and 04:00 Toronto time |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | Three migrations in one transaction: `banking.0031_wui_overview`, `banking.0032_inbox_folders`, `banking.0033_company_setup`. New columns `folder` on `tfai_intake_item` and `setup` on `tfai_intake_request`, with their constraints; functions; the parser version `CSV@4`; one new tool, `company_setup_request`. No table is added or dropped, and no stored record changes |
| Worker | New look and layout of every web view, checks at the field, the Inbox page with folders and the button "Set up this company"; schema pins 47 |
| Contract digest | It changes. The Worker configuration is filled again from the upgraded database |
| Google Apps Script | `agent/k4/intake.js` changes: the Owner replaces it after the Worker is healthy (step 6). `backup.js` and `appsscript.json` do not change |
| Worker secrets, database roles, backup key, agents, compliance decisions | None is new and none changes |
| A new behaviour | A statement that starts on the start date of the settings with another opening balance than the settings raises a `CONTINUITY_GAP` exception |

**The difference from update 1: production now holds the Owner's records.** The check "one company and no business row" no longer applies. Instead the script compares every count of the inventory taken under the fence with the one after the migration, before the new Worker is deployed, and stops when one differs. A rollback to the retained branch loses the work done after the update.

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| V-1 | CI of the full suite at the release's tree | PASS: run 51472252629 at `dc49f31`, 1755 passed, 5 skipped; the tree of `7282127` is the same |
| V-2 | The path 44 to 47 with records, and back to 44 with the code of `cf7cb65`: `tests/test_rel_r1_previous_release.py`; the script itself: `tests/test_rel_r1_update2.py` (local PostgreSQL 17, synthetic records, stand-ins for Neon's CLI, npm, wrangler and curl) | See section 6 |
| V-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker: `qa_run.sh 7282127`, then `--rollback-rehearsal --from cf7cb65` | NOT_EXECUTED. The Owner was asked on 2026-12-24; the runs need the deletion of three synthetic QA branches. The rehearsal uses set-up rows, not business records; V-2 (a) covers records |
| V-4 | Independent review of PR #77, #78 and #79 | NOT_EXECUTED. The Owner decides whether it is made or waived for this update |
| V-5 | The backup set of the night before is COMPLETE | To be read with `backup_status` before step 4 |
| V-6 | Owner authorization of this plan in writing, naming its commit, the release commit and any waived gate | Open |

NOT_EXECUTED anywhere: the new intake script against a real Google Drive; a real AI host with the new tool.

## 3. Steps

`release/R1/update2.sh`, with `update2.py` and `update1.py` beside it, does steps 1 to 5. It asks for the two database passwords, stops at the first failed check and rolls nothing back by itself.

1. **Checkout.** `~/tfai-r1u2` at `7282127`, beside `~/tfai-r1u1` (`cf7cb65`), which stays for the rollback.
2. **Worker configuration and build.** A copy of the serving configuration with the schema pins 47; build and `WORKER_CONFIG_OK`; the serving Worker version is noted in `~/.tfai-r1u2/version_before`.
3. **Read-only checks.** Schema head 44, `REAL`, one active account, the inventory (counts only), the healthy Worker, the production project and branch, no branch `pre-r1-update-2`, two free branch places. `prepare` ends here with `U2_READY`; production is not changed.
4. **Upgrade.** After the typed word `UPDATE`: `release/upgrade.sh` with the retained branch `pre-r1-update-2` made under the fence, as in update 1. Expected: `UPGRADE_OK schema_head=47`, then "the records are kept". Until step 5 ends, the old Worker refuses every database action.
5. **Worker.** Configuration filled with the new binding, deployed, `/healthz` with schema head 47, bindings ok, `REAL`. The script ends with `U2_OK` and the time.
6. **Intake script (Google Apps Script).** In the project of the agents: replace the content of `intake` with `agent/k4/intake.js` of `~/tfai-r1u2`; set the script property `TFAI_IN_RELEASE_DIGEST` to the output of `sha256sum agent/k4/intake.js`; **Deploy**, **Manage deployments**, edit, **New version** (the URL stays). `docs/runbook/TFAI_K4_Intake_Setup.md`, sections 2 and 3. Until this is done the old script goes on reading only the files directly in the Inbox.
7. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector, and use a new conversation. The builder reads through the connector that the new tool is listed, the companies are as before and the backup sets are as before.
8. **First use.** One Process Inbox with a file in a folder below the Inbox; the Inbox page shows its folder.
9. **Next morning.** The builder reads that the night's backup set, the first at schema head 47, is COMPLETE; one night later that it is RELEASED.

## 4. On a failure

Change nothing and do not start the script again; send its output. A second start is right only when the database step has ended (`UPGRADE_OK`) and the builder says so: then it runs the Worker step only.

## 5. Rollback

The Owner decides; the builder recommends.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u2` with the same `TFAI_UPGRADE_DIR` (`~/.tfai-r1u2/upgrade`): `ROLLBACK_NOT_NEEDED`, fence off; the Worker before serves as before. Delete the branch `pre-r1-update-2` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | 1. `npx wrangler rollback <version in ~/.tfai-r1u2/version_before> --config wrangler.production.toml` in `~/tfai-r1u1/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-2 --preserve-under-name r1u2-upgraded-<date>`. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1u1`. 4. `tfai_contract` and `/healthz` show schema head 44 with bindings ok; the connector is connected again. 5. If step 6 was done: in Apps Script put the deployment back to its version before, the earlier `intake.js` and its digest |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward, or a Worker-only step back when the defect is in a page, is examined first |

The retained branches and the archives stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. Builder evidence for the script and the path

EVIDENCE_HERE
