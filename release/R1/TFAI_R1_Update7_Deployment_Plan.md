# Release record and deployment plan: go-live 1 of the next version (production update 7)

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-010, revision 0.3 (2026-12-28). Rev 0.3: the Owner's authorization and the execution. Rev 0.2: the results of the tests and of the review; the way back has its environment, its complete commands, the second source of the moment and the way to a new attempt (review findings N1 to N4 and N7). The script and its tests are unchanged since `e369e67` |
| Status | APPROVED by the Owner on 2026-12-28 03:32 UTC at rev 0.2 (`808e602`), section 2, gate Z-8. What was done stands in section 9 |
| What it deploys | The release candidate `1fd29df278de24429a3651bfb9c83eedc8408561` (PR #106): steps 2 to 5 of the next version |
| From, to | Schema head 62 to **78**, Worker `e3562a6` to `1fd29df` |
| Authority so far | The Owner, 2026-12-28 02:01 UTC, in Chinese (translated): "I agree that this version goes live." Written before the Owner was given the exact commits, the limits and what was not tested; the authorization is therefore the later one of gate Z-8. The same message: the nightly backup stays, none is made for a release ([TFAI-DEC-NEXT-005](../../governance/decisions/TFAI-DEC-NEXT-005.md)) |
| Procedures used | `release/upgrade.md` (P-8, P-9); the plan of update 6 for everything this plan does not change |
| Design | The build notes `docs/design/TFAI_NEXT3_Rights_Ledger_Build_Note.md`, `TFAI_NEXT4_Import_Review_Build_Note.md` and `TFAI_NEXT5_Reconcile_Papers_Build_Note.md` (go-live steps in their sections 8, 10 and 11, known limits in 9, 11 and 12) |
| Who | Merges: after the Owner's word. Every production step: the Owner. The builder reads production only where the Owner has agreed, and never changes it |
| Cost | None |
| Time | About 20 minutes for the script and 20 minutes for steps 5 to 7, on one day, not between 01:30 and 04:00 Toronto time. The script checks the hour before its checks and before the typed word, so it is started before 00:45 or after 04:00 |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL, e-mail addresses and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. The release candidate

One commit holds all steps of the go-live (OD-162). The full run, the review of what changed and this record refer to it.

| Order | Pull request | Head | What it brings | Independent review (Claude Sonnet 5.6, effort high) |
|---|---|---|---|---|
| 1 | #102, step 2 | `68783b2` | Pages, buttons, speed, wording | Two rounds, no blocking finding left. The last correction of labels was not looked at again |
| 2 | #103, step 3 | `bc8d6c6` | Four roles, kinds of installation and company, data structure of the ledger | Three rounds. The two findings of the third round were corrected and checked by the related tests only, with the Owner's approval |
| 3 | #104, step 4 | `1d8630c` | Exchange rates, whole-year import, review of invoices, timesheets and pay slips | Three rounds, passed at `181b105` |
| 4 | #105, step 5 | `f6bcae7` | Reconciliation, papers of the CPA, T2 draft | Two rounds, passed at `22e3d7d` |
| 5 | #106, release candidate | `1fd29df` | The requirements record (PR #100 at `96683a5`, documents only), and the option of `release/upgrade.sh` that needs no archive | One round on the difference `22e3d7d..1fd29df`: [passed](https://github.com/TambitionGroup/taxfinanceai/pull/106#issuecomment-8137055773), no blocking finding |

**Method.** One pull request at a time, in this order, each with a merge commit. Before its merge the base of #103, #104, #105 and #106 is set to main. After #106 the files of main must equal those of `1fd29df` (`git diff --quiet 1fd29df origin/main`). If one differs, the full run and the review of the difference are repeated before the update. PR #100 is then contained in main and is closed by GitHub or by the builder.

**Full runs on the exact heads** (a merge needs one for each): #103 run [52026232352](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52026232352), #104 run [52116973794](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52116973794), #105 run [52196645605](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52196645605), all passed. #102 had only its related tests before; its full run [52217285178](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52217285178) was started on 2026-12-28 03:30 UTC and passed at 04:22 UTC, 2,061 passed.

**Changed since the last reviewed commit `22e3d7d`:** the paragraph on what holds a paper back in section 5 of the build note of step 5 (text only); the requirements record (three documents and one index); `TFAI-DEC-NEXT-005`; `release/upgrade.sh` and `release/upgrade.md` (P-9) with one test; the trace file. No file of the Worker, the database or the Google scripts changed.

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| Z-1 | The full suite passed on the exact release candidate (TFAI-DEC-DEVOPS-004, -006) | PASS: run [52208601467](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52208601467) on `1fd29df`, 2,277 passed, none failed or skipped (2026-12-28, 02:19 to 04:02 UTC) |
| Z-2 | The path 62 to 78 with records and with the option `NIGHTLY`, and back to 62; the script itself (section 7) | PASS: run [52208926182](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52208926182) at `e369e67`, 23 passed |
| Z-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker | NOT_EXECUTED, waived by the Owner in Z-8 |
| Z-4 | Independent review of what changed since `22e3d7d`, and of the script and this plan | [PASSED in round 1](https://github.com/TambitionGroup/taxfinanceai/pull/106#issuecomment-8137055773) on `1fd29df` and `e369e67`, by Claude Sonnet 5.6 at effort high in a separate session; no test run of its own. Seven findings, none blocking. N1, N2, N3, N4 and N7 are answered in this revision, which was **not reviewed again**; N5 (verify the files of the nightly set, rehearse its restore) is for the next release; N6 is the comparison in section 1 |
| Z-5 | The files registered more than once are listed and decided (step 2) | CLOSED: consent in Z-8; the query ran on 2026-12-28 03:34 UTC as the owner of the database and found no file |
| Z-6 | The newest nightly backup is complete and not older than 48 hours | The script checks it (47 hours) and stops otherwise |
| Z-7 | No import or other work is being written during the update | MET: the operations thread confirmed on 2026-12-28 03:33 UTC that it writes nothing until it is told |
| Z-8 | Owner authorization that names the pull requests, their heads, the merge method, this plan by its commit, the way back and the waived gate | GIVEN: decision card of 2026-12-28 03:32 UTC, option "Agree, keep a restore point automatically" (Chinese). It names #102 to #106 with their heads, the merge commits, the read-only query, the update by this plan at `808e602`, no QA run and no rollback rehearsal, the limits and what was not tested, and that the text of the way back was not reviewed again. Condition: both open full runs pass first |

## 3. What changes in production and what does not

| Part | Change |
|---|---|
| Database | One migration of `tenancy` (0016) and sixteen of `banking` (0049 to 0064), in one transaction. No amount of a stored record changes. What does change in existing records is listed below |
| Worker | New pages and tools; 286 tools in all. It runs four times a day (01, 04, 10 and 22 UTC) instead of once: every time for the daily rates of the Bank of Canada, at 10 UTC also for deadlines and reminders as before |
| Worker secrets, database roles, backup key, agent registration, compliance decisions | None changes |
| Google Apps Script | One new file, `reader`; `intake` and `desk` are replaced. `appsscript.json` and the backup script stay. **No new Google permission** |
| Way of working | **Every invoice is accepted by a person, one by one.** With it the invoice gets its number (`T-Y25-0001`), and its copy in the folder of processed files is renamed to that number |
| Connection | The list of tools changes: the connector is removed and added once |

What the migrations change in existing records:

- Every company becomes an own company without a mark. Its owner of longest standing becomes its holder, and the one ordinary account becomes the administrator. The roles of the Owner are owner and CPA.
- **A fiscal year is named by the year in which it begins**, in the periods, the reports made, the deliveries and the register. The new `desk` script gives the year folders of the reports in Google Drive the new names; the files in them, also slips of a calendar year, keep theirs. The Inbox keeps its folders.
- **Open decisions that name a fiscal year are declined** with the reason "The fiscal year is now named by the year in which it begins. Please propose this again."
- Every bank line gets a version number. Invoices accepted before get a mark that says so; invoices that no person accepted wait for the review and stand in no figure before it.
- Of a file that was registered more than once only one reading counts, for an accepted file the one that was registered first (step 2 lists them before).

## 4. Steps

1. **Merges** by section 1, then the comparison of main with `1fd29df`.
2. **List of the files registered more than once** (limit 37 of step 4). The builder runs one read-only query of the build note of step 4 (section 10) as the owner of the database, because the rights by row would hide the companies from another user. The result goes only to the Owner. For each file: one invoice read twice needs nothing if the first reading is right; a file with several invoices is split, and each part is uploaded by itself.
3. **Check without a change.** `release/R1/update7.sh prepare`, with `update7.py` and `update1.py` beside it, on the Owner's workstation. It asks for the two database passwords and checks: `1fd29df` is in main; the new checkout `~/tfai-r1u7`; the Worker configuration, its build and the serving version (noted in `~/.tfai-r1u7/version_before`); that `SIN_KEY` and `PUSH_KEY` are set; schema head 62, `REAL`, one active account, the counts, the nightly backup, the healthy Worker; the Neon project, its production branch and the free branch places. It ends with `U7_READY: production was not changed`.
4. **Update.** `update7.sh update-with-branch` (with the retained branch `pre-r1-update-7`) or `update7.sh update` (without it), as the Owner decided in Z-8. After the typed word `UPDATE`:
   1. `release/upgrade.sh` stops all writing, waits for the branch when one is made, and migrates. Expected: `UPGRADE_OK schema_head=78`. The old Worker refuses every database action until the next part ends.
   2. The moment to which the database can be taken back is printed and written to `~/.tfai-r1u7/restore_to`.
   3. Every count is compared with the one taken while nobody could write. Only the marks of accepted invoices may be more.
   4. The Worker is deployed; `/healthz` with schema head 78, bindings ok, `REAL`.
   5. The kind of the installation is set to `PLATFORM` (`manage.py tfai_installation`). Without it the installation counts as an owner edition, the most restricted kind.
   6. The four daily runs are confirmed. The script prints the value for step 5 and ends with `U7_OK` and the time.
5. **Google Apps Script, on the same day.** In the project of the agents: add a script file `reader` with `agent/k4/reader.js`; replace `intake` and `desk`; set the script property `TFAI_IN_RELEASE_DIGEST` to the value that the script printed; run `tfaiIntakeSetup` once, expected in the log: `"outcome":"SETUP"`; then **Deploy**, **Manage deployments**, edit, **New version** (the URL stays). Until then the old scripts keep working, but a paper of the CPA stays "ordered" and a ledger report as PDF is not read.
6. **Connection.** Remove and add the TaxFinanceAI connector in Claude, and in ChatGPT when it is used; use a new conversation.
7. **In the web app** the Owner sets the mark "Development and test company" on the test company.
8. **Checks, first hour.** The builder compares the counts of each company with those before; the sums that need reading of production data only with the consent of Z-8. The Owner opens the pages, orders one paper, and sees it in Google Drive. The rates of the Bank of Canada are there after the next run (01, 04, 10 or 22 UTC).
9. **Next morning.** The builder checks that the nightly backup ran at schema head 78.

## 5. On a failure, and the way back

On a failure: change nothing and do not start the script again; send its output. After `UPGRADE_OK` a second start runs only the parts after the database, and only when the builder says so.

**What the way back relies on.** No archive is made for the release. Before the migration commits, nothing is lost: the transaction rolls back. After it, there are three sources, in this order:

| Source | How long | What would be lost |
|---|---|---|
| The retained branch `pre-r1-update-7`, made while nobody can write (only with `update-with-branch`) | Until it is deleted | Only what was entered after the update |
| The history that Neon keeps of the production branch, at the moment in `~/.tfai-r1u7/restore_to` | **6 hours** on the plan in use (21,600 seconds, read on 2026-12-28) | Only what was entered after the update |
| The nightly backup in Google Drive | By its rotation | Everything entered since that night: normally up to a day, up to two days when a night did not run. The script reads the record of the set in the database and does not read its files in Google Drive again. A restore of such a set into Neon was never rehearsed |

The Owner decides on a rollback; the builder recommends. No way back was rehearsed with this release on Neon (gate Z-3).

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | Block A, then block B: `ROLLBACK_NOT_NEEDED`. Writing is open again and the Worker before serves as before. Delete the branch `pre-r1-update-7` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | Block A, then block C. After it `tfai_contract` and `/healthz` show schema head 62 with bindings ok, and the connector is connected again. If step 5 of section 4 was done: in Apps Script put back `intake`, `desk`, the digest and the deployment of update 6; the file `reader` may stay |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first. The reverse migrations are no way back: each refuses with an `E-…-HISTORY` code once a person has recorded something of its kind |

**Block A, the environment.** `update7.sh` sets it for its own process only, so it is set again in the terminal. The first line asks for the two database passwords.

```bash
source ~/tfai-neon-env.sh
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_DB_HOST TFAI_DB_NAME TFAI_DB_PORT="${TFAI_DB_PORT:-5432}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator TFAI_PYTHON=~/taxfinanceai/.venv/bin/python
export TFAI_SECRET_KEY="$("$TFAI_PYTHON" -c 'import secrets;print(secrets.token_urlsafe(48))')"
export TFAI_BACKUP_IDENTITY=~/.tfai-r1/age.key TFAI_UPGRADE_DIR=~/.tfai-r1u7/upgrade
```

**Block B, for R-1.**

```bash
bash ~/tfai-r1u7/release/rollback.sh
```

**Block C, for R-2.** The Worker first, then the database. The lines are run one by one; each must succeed before the next.

```bash
cd ~/tfai-r1u6/worker
npx wrangler rollback "$(cat ~/.tfai-r1u7/version_before)" --config wrangler.production.toml
npx wrangler triggers deploy --config wrangler.production.toml   # the runs of the Worker do not belong to a version: back to one a day
PROJECT="$(cat ~/.tfai-r1/neon_project)"
PROD="$("$TFAI_PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' ~/.tfai-r1u7/prod_branch.json)"
# with the retained branch:
npx neonctl branches restore "$PROD" pre-r1-update-7 --preserve-under-name "r1u7-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
# or, without it and within 6 hours:
npx neonctl branches restore "$PROD" "^self@$(cat ~/.tfai-r1u7/restore_to)" --preserve-under-name "r1u7-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
cd ~/tfai-r1u6 && "$TFAI_PYTHON" manage.py tfai_maintenance --off && "$TFAI_PYTHON" manage.py tfai_contract
```

If `restore_to` does not exist, the moment is the time in the line `STEP MIGRATE START` of `~/.tfai-r1u7/upgrade/steps.log`: nobody could write then, and the migration had not begun.

**A new attempt after R-1 or R-2.** Any started update blocks a second start. The whole directory `~/.tfai-r1u7` is moved aside, not only its part `upgrade`; the branches `pre-r1-update-7` and `r1u7-upgraded-<date>` are deleted or renamed, because the project has places for ten. The builder names the exact lines then.

These blocks were read in the code and in the manuals; they were not run.

Sources: [Neon, restore of a branch](https://neon.com/docs/postgres/backup-restore/branch-restore) and [Cloudflare, cron triggers](https://developers.cloudflare.com/workers/configuration/cron-triggers/) and [`triggers deploy`](https://developers.cloudflare.com/workers/wrangler/commands/workers/#triggers-deploy), read on 2026-12-28. Cloudflare marks that command as experimental; if it fails, the daily job of the old Worker runs four times a day until its next deployment.

The retained branches stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. After the update: the test with last year's real data

The Owner, 2026-12-28: the return of 2027 is prepared with the product only when everything is finished; until then last year's real data serves as the test. Nothing real goes into the repository, a pull request, the Library or the project memory. In this order:

1. Review the waiting invoices of each open year, look at the accepted ones with the remark that the file was read more than once, then check the invoices of the year once on the page Invoices, income and expense.
2. Import last year's general ledger together with its trial balance **before** the entries of the CPA are recorded; then compare the list of entries once with the ledger by hand.
3. Link each bank account and card with its account in the ledger; a CPA confirms the CRA codes of the chart of accounts; enter the firm of the CPA.
4. Compare one report of Wave of each kind with its original, and read one real mailbox with the labels of two companies.
5. Make all papers of last year and compare them with those the CPA made; enter the lines of the filed return and compare them. Go-live 1 is not accepted while a difference has the reason "An error in this system".

## 7. Builder evidence, and what was not tested

Tests run on GitHub only, with synthetic records and stand-ins for Neon's CLI, npm, wrangler and curl. All of it is builder evidence.

| Test | Result |
|---|---|
| The whole suite at `f6bcae7` (step 5) | PASS: run 52196645605, 2,276 passed, none skipped |
| The related tests at `1fd29df` | PASS: run 52208376211, 122 passed |
| The whole suite at `1fd29df` (gate Z-1) | PASS: run 52208601467, 2,277 passed |
| `tests/test_rel_r1_update7.py`: the script from start to end in both ways, the second start, and the stops | PASS: run 52208926182 at `e369e67`, 23 passed with the next line and the scripts of updates 1 to 5 |
| `tests/test_rel_r1_previous_release.py`: 62 to 78 with records and `NIGHTLY`, a night backup, and back to 62 with the code of `e3562a6`; `tests/test_rel_r1_update6.py`: the script of update 6 from its own release | PASS: the same run |
| The related tests at `e369e67` | PASS: run 52208923019, 272 passed |

**NOT_EXECUTED:** a run of `prepare` on the Owner's workstation; a restore on Neon; printing and page breaks in Google Docs; a real mailbox; the widths of the pages in a real browser; real reports of Wave (the layouts in the tests are invented); the line numbers of the T2 draft against the forms of the CRA, which could not be opened in the build environment.

## 8. Known limits that matter in real use

The full lists are in the three build notes. The most important ones:

- **An open difference holds back only the state "Reviewed", not the papers.** The reconciliation report and the lists P22, P28, P29 and P33 show it. The financial statements and the T2 draft do not mention it.
- A reason that a person gives for an invoice missing in the ledger also settles its bank line.
- Part of the line numbers of the T2 draft and part of the CRA codes come from general knowledge. The amounts do not depend on the line numbers. The CPA compares both. The product does not file.
- The wording of the compilation report and of the eight letters is the builder's. The CPA checks it before the first use.
- The T2 draft leaves to the CPA: a loss carried back, the dividend refund while the opening balance of the refundable tax is not confirmed, foreign investment income and foreign tax credits. The Ontario small business rate from 2026-07-01 is to be confirmed as enacted.
- An entry of the CPA that is taken back in part can stay unnoticed in two rare cases; the list of entries is compared once by hand before the year is reviewed.
- A change in a year that is reviewed and not yet filed takes the review back but asks for no reason.
- One file holds one invoice. A report of Wave with another layout is refused, not misread.
- The upgrade check for an installation without records (`BUSINESS_TABLES`) does not know the new tables of steps 3 to 5 yet. It matters only for the next update.

## 9. Execution

| When (UTC) | What | Result |
|---|---|---|
| 2026-12-28 03:32 | Authorization of the Owner (gate Z-8), with the retained branch | `update7.sh update-with-branch` |
| 2026-12-28 03:34 | Step 2, list of the files registered more than once, read-only | Empty. Nothing to decide |
| 2026-12-28 04:24 | Step 1, merges with merge commits, each after its own full run had passed: #102 `23b4f81`, #103 `c1758bd`, #104 `3f33b14`, #105 `772dd66`, #106 `ecb9e21` | main is `ecb9e21`; its files equal those of `1fd29df` (`git diff --quiet`). Marking #103 to #105 ready for the merge started a second full run of each, by the rule of the workflow; they are repeats of runs that had passed |
| 2026-12-28 04:24 | Steps 3 and 4 handed to the Owner: the commands with the scripts of `808e602` | Run by the Owner, next row |
| 2026-12-28 04:50 | Step 4, `update7.sh update-with-branch`, run by the Owner on the Owner's workstation | `U7_OK 2026-12-28T04:50:28Z`, reported by the Owner at 05:04. The digest that the script printed for step 5 equals the SHA-256 of `agent/k4/intake.js` at `1fd29df`. The retained branch `pre-r1-update-7` exists |
| 2026-12-28 05:03 | Step 8 in part, read-only through the connector by the builder | The tools of the new version are offered; kind of the installation `PLATFORM`; both companies, the accounts and the two fiscal years are there, the years named by their first year; the decision and the settings version that waited before the update still wait, unchanged. The rates of the Bank of Canada are not there yet: next run 10 UTC |
| 2026-12-28 05:12 | Step 5, Google Apps Script, by the Owner | Reported as done by the Owner. The builder cannot see the script; the first run of the new script shows it |
| 2026-12-28 05:15 | Step 7, mark of the test company | NOT_EXECUTED: this version has the function only in the server, for a signed-in administrator of the web app, and no page has a control for it. The plan was wrong here. No effect on data or rights, the mark is a label; the control comes with the pages for administration (step 6 of the next version) |
| 2026-12-28 07:49 | Step 9, the first nightly backup at schema head 78, read through the connector at 14:00 | `COMPLETE`, started 07:46:58, finished 07:49:34; the set before it was found in the Drive and released |
| 2026-12-28 14:00 | Step 8, rates of the Bank of Canada, read through the connector | No download was asked for, and none failed. This follows the design: a rate is asked for only when a bank line or an invoice in a foreign currency is stored, and the installation holds none (looked at from 2024-11 on for both companies, from 2022-09 on for the company of the Owner). The download itself is therefore NOT_EXECUTED in production; the first invoice in a foreign currency shows it |
| Open | Step 6 (ChatGPT, when it is used), the first download of rates | |
