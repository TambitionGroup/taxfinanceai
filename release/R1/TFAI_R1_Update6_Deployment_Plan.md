# Deployment plan: update 6 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-009, revision 0.3 (2026-12-25): the execution is recorded in sections 2 and 8; the authorization names revision 0.2 at `7f59b1b` |
| Status | DEPLOYED 2026-12-25 22:29 UTC, not accepted; steps 7 to 9 done except the ChatGPT connector, part B open (section 8) |
| What it deploys | `e3562a6` on main (2026-12-25 20:35 UTC): PR #98 (version for two kinds of users: the Owner, who is the CPA, and one client per company) and PR #99 (rules for tests; no product code). Authority for the build: `governance/decisions/TFAI-DEC-R1C-001.md`. The Owner's approval of 2026-12-25 20:35 UTC covers the merge only |
| From, to | Schema head 61 to **62**, Worker `d27d071` to `e3562a6` |
| Procedures used | `release/upgrade.md`; the plans of update 4 (secret) and update 5 for everything this plan does not change |
| Design | `docs/design/TFAI_R1C_Two_Roles_Design.md` (go-live steps in section 8, known limits in section 9) |
| Who | Every production step: the Owner. The builder never changes production |
| Cost | None |
| Time | About 15 minutes for steps 1 to 6 and 15 minutes for step 7, not between 01:30 and 04:00 Toronto time. Part B needs no fixed day |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL, e-mail addresses of clients and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | Two migrations, `tenancy.0015_two_roles` and `banking.0048_two_roles`: 17 new tables and 23 new tools. No stored record changes |
| Worker | The pages for both kinds of users, the installable web app and the notifications. Schema pins 62. The daily run stays |
| Worker secrets | One is new: `PUSH_KEY`, the key that signs the notifications. It protects no stored data. `SIN_KEY` is looked for by its name only |
| Google Apps Script | `appsscript.json`, `intake.js` and `desk.js` change; `backup.js` stays. **Two new Google permissions**: send e-mail as the Owner, and read the Owner's e-mail. Gmail has no narrower permission that gives attachments; the limit to the label `@Corp/Invoice/<company code>` is a rule of the script |
| Way of working | **A new file in the Inbox is no longer registered by "Process Inbox" alone: it waits until the Owner accepts it** on the page Inbox (one by one, or all that the page shows). Files registered before the update count as accepted |
| Contract digest | It changes. The Worker configuration is filled again from the upgraded database |
| Database roles, backup key, agent registration, compliance decisions | None changes. The recorded compliance decision was made before the script read a mailbox or sent e-mail; whether it needs an addition is the Owner's decision. The builder makes no determination |
| Correction of what production does today | UL-050 (a task could be refused because part of a record id looked like a social insurance number) |

As long as the table of clients is empty, only the Owner can sign in, as today.

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| Y-0 | Update 5 ended with `U5_OK` and its data were checked | DONE: 2026-12-25 04:27 UTC. Left open there: the first report from Home into Google Drive and the ChatGPT connector; neither blocks this update |
| Y-1 | The full suite passed on the exact release commit (TFAI-DEC-DEVOPS-004) | PASS: run 51844804083 on `e3562a6`, 2026-12-25 21:34 UTC: 2,046 passed, 5 skipped |
| Y-2 | The path 61 to 62 with records, and back to 61 with the code of `d27d071`; the script itself | PASS (section 6), with synthetic records |
| Y-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker | NOT_EXECUTED. The authorization Y-6 must name this gate |
| Y-4 | Independent review | One round by Claude Sonnet 5.6 at effort high in separate sessions, on `96cc10e` (TFAI-DEC-DEVOPS-005; findings and dispositions in PR #98). The corrections after it were not reviewed again. The authorization Y-6 must name that |
| Y-5 | No statement import or other work is being written during the update | The builder tells the operations thread before the commands are given |
| Y-6 | Owner authorization of this plan in writing, naming its commit, the release commit and any waived gate | DONE: decision card, 2026-12-25 22:26 UTC; its text names the plan commit, both versions and the open points of Y-3 and Y-4 |

No nightly backup is awaited or checked, by the Owner's decision of 2026-12-25 04:17 UTC. The backup of the script itself (section 5) stays.

## 3. Part A: the update

`release/R1/update6.sh`, with `update6.py` and `update1.py` beside it, does steps 1 to 6. It asks for the two database passwords, stops at the first failed check and rolls nothing back by itself.

1. **Checkout.** `~/tfai-r1u6` at `e3562a6`, beside `~/tfai-r1u5` (`d27d071`), which stays for the rollback.
2. **Worker configuration and build.** A copy of the serving configuration with the schema pins 62; build and `WORKER_CONFIG_OK`; the serving Worker version is noted in `~/.tfai-r1u6/version_before`; `SIN_KEY` is set; it says whether `PUSH_KEY` is.
3. **Read-only checks.** Schema head 61, `REAL`, one active account, the inventory (counts only), the healthy Worker, the production project and branch, no branch `pre-r1-update-6`, two free branch places. `prepare` ends here with `U6_READY`; production is not changed.
4. **Secret.** After the typed word `UPDATE`: the script makes `PUSH_KEY`, sets it in the Worker and never shows it. Its copy is the file `~/.tfai-r1u6/PUSH_KEY`, readable by the Owner only. A second copy is not needed: after a loss a new key is set and the users turn the notifications on again.
5. **Upgrade.** `release/upgrade.sh` with the retained branch `pre-r1-update-6` made under the fence. Expected: `UPGRADE_OK schema_head=62`, then "the records are kept". Until step 6 ends, the old Worker refuses every database action.
6. **Worker.** Configuration filled with the new binding, deployed, `/healthz` with schema head 62, bindings ok, `REAL`; the daily run is confirmed. The script ends with `U6_OK` and the time.
7. **Google Apps Script, on the same day.** `docs/runbook/TFAI_K4_Intake_Setup.md`, section 3, step 7. In the project of the agents: replace `appsscript.json`, `intake` and `desk` from the release commit; set the script property `TFAI_IN_RELEASE_DIGEST` to the output of `sha256sum agent/k4/intake.js`; run `tfaiIntakeSetup`, and allow **all** permissions when Google asks; then **Deploy**, **Manage deployments**, edit, **New version** (the URL stays). Expected in the log: `"outcome":"SETUP"`. Until the permissions are given, the triggers of the script, also the nightly backup, can stop.
8. **Connections.** In Claude, and in ChatGPT when it is used, remove and add the TaxFinanceAI connector, and use a new conversation.
9. **First check by the Owner.** The pages open in both languages; the company selector and "Companies and clients"; Inbox shows every folder, also an empty one; one new file waits, is accepted, and its copy with the standard name is in `30-Processed/<year>`; one report from Home arrives in Google Drive.

## 4. Part B: before the first client signs in

None of this is needed for part A. Nothing here is sent or shared before the Owner enters a client.

1. Open the mailbox support@tambition.com: the foot of every page names it.
2. In Gmail, make the label `@Corp/Invoice/<company code>` for each company whose invoices arrive by e-mail. An e-mail gets the label of one company only. This step can be used without a client.
3. On "Companies and clients", enter for one company the client's Gmail address, language and limit of hours. The first one is best an own second account of the Owner.
4. The sign-in asks Google for `openid email` only. For such requests Google asks for no entry in the list of test users, also in the status Testing ([Google](https://support.google.com/cloud/answer/15549945), read 2026-12-25). Not tried with a second account: when Google refuses the sign-in, add the address under test users.
5. The client shares the Inbox folder with the Owner's account, with the right to edit, and the Owner enters its link.
6. Try the installation and a notification on one real iPhone (icon on the Home Screen, iOS 16.4 or later) and one real Samsung phone, and one reminder by e-mail.

## 5. On a failure, and rollback

On a failure: change nothing and do not start the script again; send its output. Two exceptions, only when the builder says so: a stop at the secret (step 4) changed nothing in the database, and a new start uses the same key; after `UPGRADE_OK` a second start runs the Worker step only.

The Owner decides on a rollback; the builder recommends. Before the migration, while no one can write, the script itself makes the retained Neon branch `pre-r1-update-6` (the way back in R-2) and an encrypted, verified archive `~/.tfai-r1u6/upgrade/pre_upgrade.age` (the second line when the Neon project itself is lost). If either cannot be made, it stops before the migration. Neither way back was rehearsed with this release on Neon (gate Y-3).

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u6` with the same `TFAI_UPGRADE_DIR` (`~/.tfai-r1u6/upgrade`): `ROLLBACK_NOT_NEEDED`, fence off; the Worker before serves as before. Delete the branch `pre-r1-update-6` if it was made. `PUSH_KEY` may stay: the Worker before does not read it |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | 1. `npx wrangler rollback <version in ~/.tfai-r1u6/version_before> --config wrangler.production.toml` in `~/tfai-r1u5/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-6 --preserve-under-name r1u6-upgraded-<date>`. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1u5`. 4. `tfai_contract` and `/healthz` show schema head 61 with bindings ok; the connector is connected again. 5. If step 7 was done: in Apps Script put back the deployment, the three files and the digest of update 5. The two Google permissions can then be taken back in the Google account |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first. The reverse migration is no way back: it refuses (`E-CLIENT-HISTORY`) once a client, a to-do, a decision on a file or invoice, a saved e-mail, a year check or a year lock exists. E-mails sent, folders shared and files written into Google Drive stay |

The retained branches and the archives stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. Builder evidence for the script and the path

Tests run on GitHub only (Owner, 2026-12-25), with synthetic records and stand-ins for Neon's CLI, npm, wrangler and curl.

| Test | Result |
|---|---|
| `tests/test_rel_r1_update6.py`: the script from start to end, the key and that the release signs with it, and the stops | PASS |
| `tests/test_rel_r1_previous_release.py`: 61 to 62 with records, each record as before, a night backup, and back to 61 with the code of `d27d071`; and `tests/test_rel_r1_update5.py`: the script of update 5 from its own release | PASS |
| The whole suite at the release commit `e3562a6` | PASS (gate Y-1) |

The first two rows: run 51845390625 at `938408a`, 115 passed; `update6.sh`, `update6.py` and `update1.py` have not changed since. All of it is builder evidence.

NOT_EXECUTED: a run of `prepare` on the Owner's workstation; sending an e-mail, reading a mailbox, sharing a folder and sending a notification with the real services of Google, Apple and Samsung. That the script of update 5 keeps working between steps 6 and 7 was read in the code, not tested.

## 7. Known limits of the release

The full list is section 9 of the design. The ones that matter most in use:

- An e-mail with the labels of two companies is saved in both Inboxes. A link to an invoice inside an e-mail is not followed.
- The answer behind the client's list of open work also carries the texts of the AI tasks of the client's own company; the page does not show them.
- In a locked year, figures of assets, prepaid amounts and shareholders can be changed only after an unlock. A ledger export that runs over a locked and an open year is refused as a whole.
- A processed file that is changed in place is not read again; a new file is.
- The web app needs the network.

## 8. Execution

| When (UTC) | What | Source |
|---|---|---|
| 2026-12-25 22:26 | Production authorization (gate Y-6) | The Owner, on the decision card in the project thread |
| 2026-12-25 22:29 | The Owner ran the script: "the daily run of the calendar is set", then `U6_OK 2026-12-25T22:29:30Z` | The last two lines of its output, reported by the Owner |
| 2026-12-25, after 22:30 | Read-only check through the connector, with the tools of update 5: both companies ACTIVE; the three accounts and all 199 registered files present, 198 of them verified and the one refused file still refused | The builder. This is builder evidence, not an acceptance |
| 2026-12-25 22:36 | Step 7, in part: the Owner ran `tfaiIntakeSetup` in Google Apps Script: outcome `SETUP`, web app deployed and registered. The new version of the deployment is not confirmed yet. The log does not show which version of the files runs | The log, reported by the Owner |
| 2026-12-25 22:47 to 22:55 | Step 9, first accepted file: accepted by the Owner on the page Inbox at 22:47; no order to process it was on record, so the builder started the intake at 22:54 through the connector. The file was copied and registered at 22:55; the 21 files not accepted stayed untouched | `intake_status`, `processed_list`, `log_list`: 199 verified files, none waits to be copied, no failure |
| 2026-12-25 22:48 to 22:49 | Step 9, first reports: the Owner ordered the company reports and the tax forms of the open fiscal year. 9 reports, each as PDF and XLSX, were written to Drive and copied to the folder `99-From-CPA`, none failed; the last was written 71 seconds after the first order | `output_list` and `log_list`, read by the builder; three of the PDF files opened. This is the first proof that `desk.js` works in production |
| 2026-12-25 22:52 | The Owner reported the rest of step 7, step 8 and step 9 as done | The message of the Owner. The new tools answer in Claude, so that connector is connected again. The ChatGPT connector is not checked |

Production is `e3562a6`, schema head 62: **Deployed, not accepted.** The retained branch is `pre-r1-update-6`.

The agent looked into the mailbox at 22:42 UTC and answered `E-MAIL-LABEL` (the label does not exist yet), so the new permission to read Gmail works.

Open: the ChatGPT connector; the first real e-mail, invoice from the mailbox, folder share and notification; part B.
