# Deployment plan: first correction after go-live 1 (production update 8)

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-011, revision 0.2 (2026-12-28). Rev 0.2: the result of the review; blocks A and B are written out; what "Import the year" cannot read again (review findings F1 and F3). The script is the reviewed one |
| Status | APPROVED by the Owner on 2026-12-28 (gate Y-6). Deployed on 2026-12-28 at 14:41 UTC, not accepted |
| What it deploys | The head of pull request #107, `d4fc44f41c8e0b31d63b74cc037ffd4cc8a1beee` |
| From, to | Schema head 78 to **79**, Worker `1fd29df` to `d4fc44f` |
| Why | The test with last year's real data found that the ledger report of Wave as PDF is stopped, that twelve tools refuse the fiscal year from an AI host, and that invoices in renminbi are refused. Build note: `docs/design/TFAI_GOLIVE1_Correction1_Build_Note.md` (on the branch of #107) |
| Procedures used | `release/upgrade.md` (P-8, P-9); the plan of update 7 (TFAI-DEPLOY-R1-010) for everything this plan does not change |
| Who | Merge: after the Owner's word. Every production step: the Owner. The builder reads production only where the Owner has agreed, and never changes it |
| Cost | None |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL, e-mail addresses and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. Gates before the update

| Id | Gate | State |
|---|---|---|
| Y-1 | The full suite passed on the exact head of #107 (TFAI-DEC-DEVOPS-004, -006) | PASS: run [52233856144](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52233856144) at `d4fc44f`, 2,281 passed (builder evidence) |
| Y-2 | The script itself, and the path 78 to 79 with records and the option `NIGHTLY` (`tests/test_rel_r1_update8.py`, `tests/test_rel_r1_previous_release.py`) | PASS: run [52235065818](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52235065818) at `eed9dfa`, 12 passed |
| Y-3 | Independent review of #107 and of this plan and script (Claude Sonnet 5.6, effort high, separate session) | [PASSED in round 1](https://github.com/TambitionGroup/taxfinanceai/pull/107#issuecomment-8140996612) on `d4fc44f` and `a398730`, no blocking finding. After it only three test files (read by the reviewer) and the text of this plan changed. F1: the names of the companies of the installation were read on 2026-12-28 and hold no number, so it does not concern this update |
| Y-4 | QA run and rollback rehearsal on Neon | NOT_EXECUTED. The Owner decides with Y-6 |
| Y-5 | The newest nightly backup is complete and not older than 48 hours; nothing is written during the update | The script checks the backup (47 hours). The operations thread confirms before the start |
| Y-6 | Owner authorization that names #107, its head, the merge commit, this plan by its commit and the way back | PASS: given by the Owner on 2026-12-28 at 14:34 UTC: merge of #107 (`d4fc44f`, merge commit) and the update by this plan at `04a6d07`, with the retained branch |

## 2. What changes in production and what does not

| Part | Change |
|---|---|
| Database | One migration, `banking` 0065, in one transaction: 20 currencies are added, seven functions are replaced or added, the types of 13 arguments in the catalogue of tools. **No stored record changes and no row is added to one**; the script compares every count |
| Worker | The contracts of 12 tools, and the won without decimals. Its runs stay at 01, 04, 10 and 22 UTC |
| Google Apps Script, Worker secrets, roles, backup key, agent registration, kind of the installation | None changes |
| Connection | The list of tools changes: the connector is removed and added once |

## 3. Steps

1. **Merge** of #107 into main with a merge commit. The files of main must equal those of the head (`git diff --quiet`).
2. **Check without a change.** `release/R1/update8.sh prepare`, with `update8.py` and `update1.py` beside it, on the Owner's workstation. Expected end: `U8_READY: production was not changed`.
3. **Update.** `update8.sh update-with-branch` (with the retained branch `pre-r1-update-8`) or `update8.sh update`. After the typed word `UPDATE`: `UPGRADE_OK schema_head=79`; the moment of the way back is written to `~/.tfai-r1u8/restore_to`; every count is compared; the Worker is deployed and `/healthz` shows schema head 79; `U8_OK` and the time. Not between 01:30 and 04:00 Toronto time: the script refuses.
4. **Connection.** Remove and add the TaxFinanceAI connector in Claude, and in ChatGPT when it is used; use a new conversation.
5. **In the web app**, fiscal year 2025: press "Import the year" once. The stopped ledger report is read again from its text; no file is put in a second time. The held text is the masked one: for a company whose name holds 8 to 10 digits the report stays stopped, and a new export is put in. The name of a ledger account with 8 or more digits is shown masked after it; the amounts are right, and a new export brings the full name.
6. **Checks.** The builder reads through the connector: the ledger report is used, its six checks, the invoices in renminbi with their rate. Next morning: the nightly backup ran at schema head 79.

## 4. On a failure, and the way back

On a failure: change nothing and do not start the script again; send its output. The three sources of the way back and how long each lasts are those of section 5 of the plan of update 7: the retained branch, here `pre-r1-update-8`; the history that Neon keeps, 6 hours; the nightly backup.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | Block A, then block B: `ROLLBACK_NOT_NEEDED`. Delete the branch `pre-r1-update-8` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | Block A, then block C. After it `tfai_contract` and `/healthz` show schema head 78 with bindings ok, and the connector is connected again |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first |

**Block A, the environment**, always first. The first line asks for the two database passwords.

```bash
source ~/tfai-neon-env.sh
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_DB_HOST TFAI_DB_NAME TFAI_DB_PORT="${TFAI_DB_PORT:-5432}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator TFAI_PYTHON=~/taxfinanceai/.venv/bin/python
export TFAI_SECRET_KEY="$("$TFAI_PYTHON" -c 'import secrets;print(secrets.token_urlsafe(48))')"
export TFAI_BACKUP_IDENTITY=~/.tfai-r1/age.key TFAI_UPGRADE_DIR=~/.tfai-r1u8/upgrade
```

**Block B, for R-1.**

```bash
bash ~/tfai-r1u8/release/rollback.sh
```

**Block C, for R-2.** The Worker first, then the database. The lines are run one by one; each must succeed before the next. The runs of the Worker do not change with this update.

```bash
cd ~/tfai-r1u7/worker
npx wrangler rollback "$(cat ~/.tfai-r1u8/version_before)" --config wrangler.production.toml
PROJECT="$(cat ~/.tfai-r1/neon_project)"
PROD="$("$TFAI_PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' ~/.tfai-r1u8/prod_branch.json)"
# with the retained branch:
npx neonctl branches restore "$PROD" pre-r1-update-8 --preserve-under-name "r1u8-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
# or, without it and within 6 hours:
npx neonctl branches restore "$PROD" "^self@$(cat ~/.tfai-r1u8/restore_to)" --preserve-under-name "r1u8-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
cd ~/tfai-r1u7 && "$TFAI_PYTHON" manage.py tfai_maintenance --off && "$TFAI_PYTHON" manage.py tfai_contract
```

If `restore_to` does not exist, the moment is the time in the line `STEP MIGRATE START` of `~/.tfai-r1u8/upgrade/steps.log`. Before a new attempt the builder names the exact lines that move `~/.tfai-r1u8` aside. These blocks were read in the code; they were not run.

A restore on Neon was never rehearsed. The Owner decides on a rollback; the builder recommends. The project has places for ten branches; the retained branches stay until the Owner accepts the release.

## 5. Builder evidence, and what was not tested

Tests run on GitHub only, with synthetic records and stand-ins for Neon's CLI, npm, wrangler and curl.

| Test | Result |
|---|---|
| The whole suite at the head of #107 (Y-1) | PASS: run [52233856144](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52233856144) at `d4fc44f`, 2,281 passed (builder evidence) |
| The related tests and ten test files by name at `1a02f89` (the head adds one line of the build note) | PASS: runs 52232920528, 166 passed, and 52232912042, 123 passed |
| `tests/test_rel_r1_update8.py`: the script from start to end in both ways and the stops; `tests/test_rel_r1_previous_release.py`: 78 to 79 with records, and the retained copy with the code of `1fd29df` (Y-2) | PASS: run 52235065818 at `eed9dfa`, 12 passed with the script of update 7. Two earlier runs failed (52233897999, 52233905386): the moment of the way back was not written when the migration followed the fence within a second, and a test still named the update before |

**NOT_EXECUTED:** a run of `prepare` on the Owner's workstation; a restore on Neon; the real ledger report itself in a test (it may not leave the Owner's data; its layout was rebuilt with invented figures).

## 6. Known limits

The list is in section 6 of the build note. For the real year two matter most: a document dated before the first fiscal year, and an invoice whose own printed figures do not add up or that has no total, cannot be accepted by a person yet. They stay visible as waiting and count nowhere, so the comparison with the filed return differs by them. Both are listed for the next version.

## 7. Execution

| When (UTC) | What | Result |
|---|---|---|
| 2026-12-28 14:34 | Authorization of the Owner (gate Y-6), with the retained branch | `update8.sh update-with-branch` |
| 2026-12-28 14:35 | Step 1, merge of #107 with a merge commit | main is `65f3b3c`; its files equal those of `d4fc44f` (`git diff --quiet`). Marking #107 ready for the merge started a second full run of the same head (52316615638) |
| 2026-12-28 14:37 | Steps 2 to 5 handed to the Owner: the commands with the scripts of `04a6d07` | Run by the Owner, next rows |
| 2026-12-28 14:39 | Step 2 by the Owner; the start of step 3 stopped before any change | `U8_READY`, then `U8_FAILED: 1 free branch places, 2 needed; nothing was changed`. The project held nine branches. The builder had not looked at the number before; `prepare` asks for one place only. The Owner was given two ways: delete the oldest retained branch `pre-r1-upgrade`, made before any business record existed, or update without a retained branch |
| 2026-12-28 14:41 | Step 3 by the Owner | `U8_OK 2026-12-28T14:41:26Z`, reported by the Owner at 14:50. The retained branch `pre-r1-update-8` exists (14:40:59); `pre-r1-upgrade` was deleted by the Owner |
| 2026-12-28 14:52 | Step 6 in part, read-only through the connector by the builder | The 24 currencies and the corrected types of the tools are there. Step 5 is open: the ledger report is still stopped. The button stands on the page Inbox; the year is filed, so the page asks for a reason, and the press also accepts the files of the year that wait in the Inbox |
| 2026-12-28 14:54 | Step 5 by the Owner: Import the year for 2025; read back by the builder at 14:56 | The ledger report is used, checks 1 to 5 PASS. The builder compared its account totals with the trial balance of the same day: every balance sheet account and the accumulated profit agree. Open: the Owner's answer for the rows dated before the first fiscal year |
| 2026-12-28 14:53 | First download of rates | Recorded for CNY from the Bank of Canada, without a failure. Earlier days follow with invoices of earlier dates; not checked yet with all invoices |
| 2026-12-29 07:53 | First nightly backup at schema head 79, read by the builder on 2026-12-30 05:06 | COMPLETE. The copy of the night before was checked in Drive |
