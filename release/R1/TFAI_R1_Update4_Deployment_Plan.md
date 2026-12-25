# Deployment plan: update 4 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-007, revision 0.2 (2026-12-24). 0.2: gate W-0 done and the order with the work on the statements; steps and scripts as in 0.1 |
| Status | DEPLOYED on 2026-12-24, not accepted. Authorized by the Owner at 21:32 UTC (revision 0.2, commit `9d2d9a7`); the script ended with `U4_OK` at 21:43 UTC |
| What it deploys | `a775f8d` on main (2026-12-24 14:14 UTC): PR #82 (WP-12: files into Google Drive, temporary requirements, event log), #85 (WP-14: payroll up to the T4 draft), #86 (WP-13: invoices of both sides), #87 (WP-17: office at home, vehicle, tolls), #88 (WP-18: GST/HST return and refund), #89 (WP-11: tax calendar, reminders, Todoist). Authority for the build: `governance/decisions/TFAI-DEC-R1B-002.md`; design: `docs/design/TFAI_R1B_Full_Functional_Design.md`. The documents of the build call this content "update 3 of R1b"; in production it is the fourth update |
| From, to | Schema head 49 to **55**, Worker `9438300` to `a775f8d` |
| Procedures used | `release/upgrade.md`; the plan of update 3 (`release/R1/TFAI_R1_Update3_Deployment_Plan.md`) for everything this plan does not change |
| Who | Every production step: the Owner. The builder never changes production |
| Cost | None. The daily run of the calendar is one Cron Trigger, inside the Workers Free plan |
| Time | About 20 minutes for steps 1 to 6 and 10 minutes for step 7, not between 01:30 and 04:00 Toronto time |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | Six migrations, `banking.0036_drive_output` to `banking.0041_calendar`: new tables, functions and tools; two new empty columns on the agents. No stored record changes. The upgrade can add lines to the new event log |
| Worker | New pages: Payroll, invoices, home office and vehicle, GST/HST, Calendar. A daily run at 10:00 UTC (05:00 or 06:00 in Toronto). Schema pins 55 |
| New Worker secret `SIN_KEY` | The key that encrypts the social insurance numbers of the employees. The script makes it, before the database step. **Cloudflare does not return it:** the Owner keeps the one copy with the offline backup key. Without it, stored numbers must be typed again |
| Optional Worker secret `TODOIST_TOKEN` | Not part of this update. The calendar works without it, and only the Todoist sync reports `NO_TOKEN`. It can be set on any later day |
| Google Apps Script | Three files: `backup.js` and `intake.js` change, `desk.js` is new. No new Google permission |
| Contract digest | It changes. The Worker configuration is filled again from the upgraded database |
| Database roles, backup key, agents, compliance decisions | None changes |
| A new behaviour in Google Drive | The agent makes the folders `10-Governance`, `60-Daily-Logs`, `40-CPA-Worksheets`, `50-Corp-Reports`, `70-Employee-Private` and `90-Archive`, and it **opens the folder `26-Timesheet-Payroll`**: files that lie there already are registered with the first Process Inbox |

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| W-0 | Update 3 ended with `U3_OK` and its pages were checked | DONE 2026-12-24: `U3_OK` reported 15:36 UTC; data checked through the connector; the Owner reported at 16:12 UTC that the home page and the change of language work; the connector offers `extraction_verify` |
| W-1 | CI of the full suite at the release commit | PASS at `b7de2c9`, the head of PR #89: 1888 passed, 5 skipped (run 51563362324). The tree of the release commit is identical |
| W-2 | The path 49 to 55 with records, and back to 49 with the code of `9438300`; the script itself | See section 6 |
| W-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker | NOT_EXECUTED. The authorization W-6 must name this gate |
| W-4 | Independent review of the six pull requests | NOT_EXECUTED. Two internal rounds by another Claude model are builder evidence. The authorization W-6 must name it |
| W-5 | The backup set of the night before is COMPLETE | Read on the day of the update. The update does not start while second readings or statement imports are being written. READ 2026-12-24 21:33 UTC: the set of 07:46 UTC is COMPLETE (made at schema head 48, before the statements of that day were imported; those are kept by the retained branch only); no other work is writing |
| W-6 | Owner authorization of this plan in writing, naming its commit, the release commit and any waived gate | GIVEN 2026-12-24 21:32 UTC; it names the missing QA run, rollback rehearsal and independent review |

## 3. Steps

`release/R1/update4.sh`, with `update4.py` and `update1.py` beside it, does steps 1 to 6. It asks for the two database passwords, stops at the first failed check and rolls nothing back by itself.

1. **Checkout.** `~/tfai-r1u4` at `a775f8d`, beside `~/tfai-r1u3` (`9438300`), which stays for the rollback.
2. **Worker configuration and build.** A copy of the serving configuration with the schema pins 55 and the daily run; build and `WORKER_CONFIG_OK`; the serving Worker version is noted in `~/.tfai-r1u4/version_before`.
3. **Read-only checks.** Schema head 49, `REAL`, one active account, the inventory (counts only), the healthy Worker, whether `SIN_KEY` is set, the production project and branch, no branch `pre-r1-update-4`, two free branch places. `prepare` ends here with `U4_READY`; production is not changed.
4. **The key.** After the typed word `UPDATE`: 64 random hexadecimal digits are written to the file `~/.tfai-r1u4/SIN_KEY` (readable by the Owner only) and given to Cloudflare. The value is not shown. A key that is set already is not touched. The Worker's code stays the same, and the version to go back to is noted again.
5. **Upgrade.** `release/upgrade.sh` with the retained branch `pre-r1-update-4` made under the fence. Expected: `UPGRADE_OK schema_head=55`, then "the records are kept". Until step 6 ends, the old Worker refuses every database action.
6. **Worker.** Configuration filled with the new binding, deployed, `/healthz` with schema head 55, bindings ok, `REAL`; the daily run is confirmed. The script ends with `U4_OK` and the time. **Then the Owner copies the file `~/.tfai-r1u4/SIN_KEY` to the place of the offline backup key.**
7. **Google Apps Script.** In the project of the agents: replace `Code.gs` with `agent/k4/backup.js` and `intake` with `agent/k4/intake.js`, add a script file `desk` with `agent/k4/desk.js`, all three from the release commit; set the script property `TFAI_IN_RELEASE_DIGEST` to the output of `sha256sum agent/k4/intake.js`; **Deploy**, **Manage deployments**, edit, **New version** (the URL stays). `docs/runbook/TFAI_K4_Intake_Setup.md`, sections 2 and 3. Until this is done the earlier script goes on with the Inbox and the backup; folders, log lines and reports wait.
8. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector, and use a new conversation.
9. **The pages.** The Owner opens Payroll, invoices, home office and vehicle, GST/HST and Calendar. The Calendar lists deadlines or says which setting is missing.
10. **First use.** One Process Inbox: `10-Governance` and `60-Daily-Logs` appear in the main folder, the others in the company folder, and the files of `26-Timesheet-Payroll` are listed. One report is ordered and arrives as XLSX and PDF.
11. **Next morning.** The builder reads that the night's backup set, the first at schema head 55, is COMPLETE, and one night later that it is RELEASED; and that the daily run of the calendar left its result.

## 4. On a failure

Change nothing and do not start the script again; send its output. Two exceptions, each only when the builder says so: a failure at step 4 leaves the database and the code as they were, and the next start uses the same key; and after `UPGRADE_OK` a second start runs the Worker step only.

## 5. Rollback

The Owner decides; the builder recommends.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u4` with the same `TFAI_UPGRADE_DIR` (`~/.tfai-r1u4/upgrade`): `ROLLBACK_NOT_NEEDED`, fence off; the Worker before serves as before. Delete the branch `pre-r1-update-4` if it was made. The secret stays; the Worker before does not read it |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | 1. `npx wrangler rollback <version in ~/.tfai-r1u4/version_before> --config wrangler.production.toml` in `~/tfai-r1u3/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-4 --preserve-under-name r1u4-upgraded-<date>`. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1u3`. 4. `tfai_contract` and `/healthz` show schema head 49 with bindings ok; the connector is connected again. 5. The Cron Trigger is removed in the Cloudflare dashboard (Settings, Triggers of the Worker): the Worker before has no daily run, and each call would only log an error. 6. If step 7 was done: in Apps Script put the deployment back to its version before, the earlier files and the earlier digest |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work, the temporary requirements and the event log included. A correction forward is examined first. Files that the agent wrote into Google Drive stay |

The retained branches and the archives stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. Builder evidence for the script and the path

Builder evidence, local PostgreSQL 17, synthetic records, 2026-12-24, with stand-ins for Neon's CLI, npm, wrangler and curl:

| Test | Result |
|---|---|
| `tests/test_rel_r1_previous_release.py`: 49 to 55 with records, each record as before, a night backup, and back to 49 with the code of `9438300` | 1 passed |
| `tests/test_rel_r1_update4.py`: the script from start to end; the key is made once, is readable by the Owner only and appears in no output; a key that cannot be set, a branch that cannot be made and a missing daily run stop it; a key that is set already is kept | 3 passed |
| `tests/test_rel_r1_update1.py` to `test_rel_r1_update3.py`: the earlier scripts, each from its own release | 10 passed |

Read in the source of wrangler 4.177.0: `secret put` takes the value from standard input when that is no terminal, `secret list` prints JSON, and `deploy` prints one line `schedule: …` for each Cron Trigger. [Cloudflare's documentation](https://developers.cloudflare.com/workers/configuration/secrets/) (read 2026-12-24): `secret put` makes a new version and deploys it at once, and a later deployment keeps the secrets.

NOT_EXECUTED: a run of `prepare` on the Owner's workstation. The tests are no evidence of a run on Neon, Cloudflare or Google Drive.

## 7. Known limits of the release

Reported by the builder of the six packets, not corrected in this release; the Owner merged with this list before them:

- CPP months: when an employee contributes for a part of a year only, the number is set back to 12 by hand the next January.
- Vehicle: a change of vehicle within a month counts by the setting at the month's end; company vehicle and own vehicle in turn within a year can overstate the allowance.
- Mileage: without a time column, two equal trips on one day count once; the report says so.
- Quick Method: the HST of a sold capital asset is adjusted by hand.
- GST/HST: a new version of a bill already claimed, not marked as a replacement, can be claimed twice.
- An AI host can order the employee list or a T4 draft with the full social insurance number without a confirmation; the file goes to the Owner's Drive only.
- Invoices: a last instalment paid a few cents over shows as partly paid; another payment of the same customer can be matched wrongly.
- Calendar and Home: source deductions of a pay period can be listed before it ends; when the payroll state cannot be read, the payroll step on Home is missing without a message.

## 8. Execution

| When (UTC) | What | Source |
|---|---|---|
| 2026-12-24 21:32 | Production authorization (gate W-6) | The Owner, in the project thread |
| 2026-12-24 21:43 | The Owner ran the script: "the daily run of the calendar is set", then `U4_OK 2026-12-24T21:43:02Z` | The last two lines of its output, reported by the Owner at 21:44 |
| 2026-12-24, after 21:44 | Read-only check through the connector: both companies ACTIVE; all registered files present and verified, the one refused file still refused; the statements present and balanced; the tools of the six packets in the list of actions; the backup sets unchanged | The builder. This is builder evidence, not an acceptance |

Production is `a775f8d`, schema head 55: **Deployed, not accepted.** The retained branch is `pre-r1-update-4`.

Open: the second copy of the file with `SIN_KEY`; step 7 (Google Apps Script), which may be done once together with update 5, since update 5 changes two of the files again; the reconnected connector; the Owner's look at the pages; the first night backup at schema head 55. Payroll waits for update 5 (its reports would go into the folder of the calendar year).
