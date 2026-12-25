# Deployment plan: update 5 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-008, revision 0.2 (2026-12-25). 0.2: gate X-0 done; by the Owner's decision of 2026-12-25 04:17 UTC no nightly backup is awaited or checked (gate X-5, step 10); what the update relies on (section 5). Script and release commit as in 0.1 |
| Status | DEPLOYED on 2026-12-25 (UTC), not accepted. Authorized by the Owner at 04:24 UTC (revision 0.2, commit `88788e9`); the script ended with `U5_OK` at 04:27 UTC |
| What it deploys | `d27d071` on main (2026-12-24 21:38 UTC): PR #90 (WP-15: registers and the reports of 50-Corp-Reports), #91 (WP-16: CPA working papers, T2 draft, CPA package, year archive), #92 (WP-07: tasks that one AI assistant hands to the other, work packages), #93 (WP-09b: recovery and its drill), #94 (WP-10: the whole release with one company; the false difference UL-047), #97 (payroll by fiscal year), #96 (Inbox page by subfolder, `30-Processed/<year>`, six areas on Home) and #95 (a requirements document only). Authority for the build: `governance/decisions/TFAI-DEC-R1B-002.md` and `TFAI-DEC-R1B-003.md` |
| From, to | Schema head 55 to **61**, Worker `a775f8d` to `d27d071` |
| Procedures used | `release/upgrade.md`; the plan of update 4 (`release/R1/TFAI_R1_Update4_Deployment_Plan.md`) for everything this plan does not change |
| Who | Every production step: the Owner. The builder never changes production |
| Cost | None |
| Time | About 15 minutes for steps 1 to 5 and 10 minutes for step 6, not between 01:30 and 04:00 Toronto time |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | Six migrations, `banking.0042_corp_reports` to `banking.0047_payroll_fiscal`: new tables, functions and tools, and five Skill templates of the product. No stored record changes |
| Worker | New pages Registers, CPA and Tasks; the changed pages Home, Inbox and Payroll. Schema pins 61. The daily run stays |
| Worker secrets | None is new. `SIN_KEY` of update 4 is looked for by its name only |
| Google Apps Script | `intake.js` and `desk.js` change, `backup.js` stays as in update 4. No new Google permission |
| Contract digest | It changes. The Worker configuration is filled again from the upgraded database |
| Database roles, backup key, agents, compliance decisions | None changes |
| Corrections of what production does today | UL-047 (a verified entry in the ledger showed a false difference in the next reconciliation), UL-048 (a description) and UL-049 (the first pay of a year) |
| Folders | Payroll reports go into the folder of the fiscal year. Files that payroll made before this update stay in the folder of the calendar year: payroll is therefore best started after this update |

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| X-0 | Update 4 ended with `U4_OK`, its data were checked and the file with `SIN_KEY` is kept in a second place | DONE: `U4_OK` 2026-12-24 21:43 UTC, data checked through the connector; the Owner confirmed the second copy of the file on 2026-12-25 02:33 UTC |
| X-1 | CI of the full suite at the release commit | PASSED (section 6) |
| X-2 | The path 55 to 61 with records, and back to 55 with the code of `a775f8d`; the script itself | PASSED, builder evidence (section 6) |
| X-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker | NOT_EXECUTED. The authorization X-6 must name this gate |
| X-4 | Independent review of the pull requests | NOT_EXECUTED. Internal rounds by another Claude model are builder evidence. The authorization X-6 must name it |
| X-5 | No statement import or other work is being written during the update | The builder tells the operations thread before the commands are given. The part "a nightly backup set made at schema head 55 is COMPLETE" was dropped by the Owner (2026-12-25 04:17 UTC, translated: "Do not test the backup again and again; run the backup after the system is formally live") |
| X-6 | Owner authorization of this plan in writing, naming its commit, the release commit and any waived gate | DONE: 2026-12-25 04:24 UTC; it names the missing QA run, rollback rehearsal and independent review |

## 3. Steps

`release/R1/update5.sh`, with `update5.py` and `update1.py` beside it, does steps 1 to 5. It asks for the two database passwords, stops at the first failed check and rolls nothing back by itself.

1. **Checkout.** `~/tfai-r1u5` at `d27d071`, beside `~/tfai-r1u4` (`a775f8d`), which stays for the rollback.
2. **Worker configuration and build.** A copy of the serving configuration with the schema pins 61; build and `WORKER_CONFIG_OK`; the serving Worker version is noted in `~/.tfai-r1u5/version_before`; `SIN_KEY` is set.
3. **Read-only checks.** Schema head 55, `REAL`, one active account, the inventory (counts only), the healthy Worker, the production project and branch, no branch `pre-r1-update-5`, two free branch places. `prepare` ends here with `U5_READY`; production is not changed.
4. **Upgrade.** After the typed word `UPDATE`: `release/upgrade.sh` with the retained branch `pre-r1-update-5` made under the fence. Expected: `UPGRADE_OK schema_head=61`, then "the records are kept". Until step 5 ends, the old Worker refuses every database action.
5. **Worker.** Configuration filled with the new binding, deployed, `/healthz` with schema head 61, bindings ok, `REAL`; the daily run is confirmed. The script ends with `U5_OK` and the time.
6. **Google Apps Script.** In the project of the agents: replace `intake` with `agent/k4/intake.js` and `desk` with `agent/k4/desk.js`, both from the release commit; when step 7 of update 4 was left for this update, replace `Code.gs` with `agent/k4/backup.js` and add the file `desk` in the same way. Set the script property `TFAI_IN_RELEASE_DIGEST` to the output of `sha256sum agent/k4/intake.js`; **Deploy**, **Manage deployments**, edit, **New version** (the URL stays). `docs/runbook/TFAI_K4_Intake_Setup.md`, sections 2 and 3.
7. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector, and use a new conversation. An assistant connected before the upgrade does not know the new tools.
8. **The pages.** The Owner opens Home (six areas of one fiscal year), Inbox (by subfolder), Registers, CPA and Tasks.
9. **First use.** One report is ordered on Home and arrives in Google Drive; one Process Inbox puts a new copy into `30-Processed/<year>`.
10. **Backup.** The nightly backup keeps running as installed. The builder does not check its sets again until the Owner declares the system formally live.

## 4. On a failure

Change nothing and do not start the script again; send its output. One exception, only when the builder says so: after `UPGRADE_OK` a second start runs the Worker step only.

## 5. Rollback

The Owner decides; the builder recommends.

What the update relies on. The script makes both by itself in step 4, while no one can write and before the migration; neither depends on a nightly set:

1. The retained Neon branch `pre-r1-update-5`: the whole database as it is at that moment. This is the way back in R-2.
2. An encrypted archive of the same database on the Owner's computer, `~/.tfai-r1u5/upgrade/pre_upgrade.age`, which `release/upgrade.sh` reads back and verifies before it goes on. It is the second line when the Neon project itself is lost; it is opened with the age key of the first deployment. `upgrade.sh` does not run without this step on real data, so it stays although the nightly check was dropped.

If either cannot be made, the script stops before the migration. No set of the nightly backup was checked at schema head 55; the newest one known to be COMPLETE is of 2026-12-24 07:46 UTC, before that day's statement imports. Neither way back was rehearsed with this release on Neon (gate X-3). The original files stay in Google Drive.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u5` with the same `TFAI_UPGRADE_DIR` (`~/.tfai-r1u5/upgrade`): `ROLLBACK_NOT_NEEDED`, fence off; the Worker before serves as before. Delete the branch `pre-r1-update-5` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | 1. `npx wrangler rollback <version in ~/.tfai-r1u5/version_before> --config wrangler.production.toml` in `~/tfai-r1u4/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-5 --preserve-under-name r1u5-upgraded-<date>`. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1u4`. 4. `tfai_contract` and `/healthz` show schema head 55 with bindings ok; the connector is connected again. 5. If step 6 was done: in Apps Script put the deployment back to its version before, the earlier files and the earlier digest. The earlier script does not look for copies inside a year folder of `30-Processed`: a document that was copied but not registered can get a second copy |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first. The reverse migrations are no way back: 0044 refuses once a company has a task or a package for the assistants (`E-HANDOFF-HISTORY`). Files that the agent wrote into Google Drive stay |

The retained branches and the archives stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. Builder evidence for the script and the path

Builder evidence, local PostgreSQL 17, synthetic records, 2026-12-24, with stand-ins for Neon's CLI, npm, wrangler and curl:

| Test | Result |
|---|---|
| `tests/test_rel_r1_update5.py`: the script from start to end, and its stops | 2 passed |
| `tests/test_rel_r1_previous_release.py`: 55 to 61 with records, each record as before, a night backup, and back to 55 with the code of `a775f8d`; and `tests/test_rel_r1_update4.py`: the script of update 4 from its own release | 4 passed |
| Continuous integration on main at the release commit `d27d071`, the whole suite | 2005 passed, 5 skipped (ended 2026-12-24 22:44 UTC) |

One of the two runs of this branch at `36fdcdd` failed (1 failed, 1,991 passed, 5 skipped): it tests the branch merged with main, main had moved on to schema head 58, and the path test expected 55. The merge of `d27d071` into this branch and the new path test correct it.

NOT_EXECUTED: a run of `prepare` on the Owner's workstation. The tests are no evidence of a run on Neon, Cloudflare or Google Drive.

## 7. Known limits of the release

The full lists are section 3 of the build notes of WP-07, WP-09b, WP-10, WP-15 and WP-16, section 6 of WP-14 and section 5 of SU1 in `docs/design/`. The ones that matter most in use:

- T2 draft: a corporation with all establishments in Ontario, tax years that begin on or after 2022-04-07 and end by 2027-12-31; no tax credits, foreign income or Ontario minimum tax. It is a draft for the CPA, who files.
- CPA package: it is called complete although a paper that not every year needs failed; the index names that paper. The time Google needs for a large ZIP was not measured.
- Registers: without a general ledger export, the shareholder accounts, the monthly results and the comparison of assets have no figures. The value of an investment is what the user states.
- Forecast: accounts in CAD only; a card payment that the card shows before its statement day and the bank after it counts twice.
- Reconciliation: a month that was reconciled again after a correction before this update keeps its open entry until its inputs change; the user closes it with a reason.
- Payroll: the remittance report says that there is no payroll when all pay of a fiscal year lies in a quarter that ends after it.
- The handover was not tested between the real products Claude and ChatGPT, and the recovery drill not on a real instance.

## 8. Execution

| When (UTC) | What | Source |
|---|---|---|
| 2026-12-25 04:24 | Production authorization (gate X-6) | The Owner, in the project thread |
| 2026-12-25 04:27 | The Owner ran the script: "the daily run of the calendar is set", then `U5_OK 2026-12-25T04:27:22Z` | The last two lines of its output, reported by the Owner |
| 2026-12-25, after 04:27 | Read-only check through the connector: both companies ACTIVE; all registered files present and verified, the one refused file still refused; the statements present and balanced; the settings version as before; the new tools for registers, CPA package and tasks in the list of actions | The builder. This is builder evidence, not an acceptance |
| 2026-12-25, before 04:36 | Step 6: the Owner ran `tfaiIntakeSetup` in Google Apps Script: outcome `SETUP`, web app deployed and registered. The log does not show which version of the files runs; the first report written to Google Drive will show that `desk` works | The log, reported by the Owner |
| 2026-12-25 04:43 | Step 7, Claude: the connector answers, and tools of this update can be called | The builder |

Production is `d27d071`, schema head 61: **Deployed, not accepted.** The retained branch is `pre-r1-update-5`.

Open: step 7 for ChatGPT, steps 8 and 9 (the pages, the first report). Found after the update: UL-050.
