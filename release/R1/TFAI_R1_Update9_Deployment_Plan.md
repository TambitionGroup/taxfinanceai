# Deployment plan: second correction after go-live 1 (production update 9)

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-012, revision 0.1 (2026-12-28) |
| Status | DEPLOYED on 2026-12-30 (`U9_OK` 12:40:46 UTC, reported by the Owner), authorized the same day (gate Z-6). Not accepted |
| What it deploys | The head of pull request #109, `dd4d43932b8baabd0f456879e56f568dd7bb0724` |
| From, to | Schema head 79 to **80**, Worker `d4fc44f` to `dd4d439` |
| Why | The work with last year's real data was held up at several places. Build note: `docs/design/TFAI_GOLIVE1_Correction2_Build_Note.md` |
| Procedures used | `release/upgrade.md` (P-8, P-9); the plan of update 8 (TFAI-DEPLOY-R1-011), whose steps this one repeats with other values |
| Who | Merge: after the Owner's word. Every production step: the Owner. The builder reads production only where the Owner has agreed, and never changes it |
| Cost | None |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL, e-mail addresses and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. Gates before the update

| Id | Gate | State |
|---|---|---|
| Z-1 | The full suite passed on the exact head of #109 (TFAI-DEC-DEVOPS-004, -006) | PASSED on `dd4d439` (builder evidence): run [52346959110](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52346959110), 2,292 passed, 2026-12-28 18:58 UTC |
| Z-2 | The script itself, and the path 79 to 80 with records and the option `NIGHTLY` (`tests/test_rel_r1_update9.py`, `tests/test_rel_r1_previous_release.py`) | PASSED at `df652ac` with `dd4d439` as release (builder evidence): run [52345900479](https://github.com/TambitionGroup/taxfinanceai/actions/runs/52345900479), 13 passed; the reviewer ran the two files too (run 52346616807) |
| Z-3 | Independent review of #109 and of this plan and script (Claude Sonnet 5.6, effort high, separate session) | PASSED on 2026-12-28 in [round 2](https://github.com/TambitionGroup/taxfinanceai/pull/109#issuecomment-8158840579), at `dd4d439` and `df652ac`. [Round 1](https://github.com/TambitionGroup/taxfinanceai/pull/109#issuecomment-8157186614) had two blocking findings in #109, both corrected |
| Z-4 | QA run and rollback rehearsal on Neon | NOT_EXECUTED. The Owner decides with Z-6 |
| Z-5 | The newest nightly backup is complete and not older than 48 hours; nothing is written during the update | The script checks the backup (47 hours). The operations thread confirms before the start |
| Z-6 | Owner authorization that names #109, its head, the merge commit, this plan by its commit and the way back | GIVEN on 2026-12-30 05:09 UTC: merge of #109 at `dd4d439` and update 9 with the retained branch; `pre-r1-update-1` is deleted first |
| Z-7 | Two free places for branches in the Neon project, when the retained branch is wanted (the plan allows ten) | PASSED. Read on 2026-12-30 05:06 UTC: nine branches, one free place. The Owner then deleted `pre-r1-update-1` of 2026-12-23, the oldest; eight branches before the update |

## 2. What changes in production and what does not

| Part | Change |
|---|---|
| Database | One migration, `banking` 0066, in one transaction: functions are replaced or added, and the parameters and descriptions of four tools in the catalogue. **No stored record changes and no row is added to one**; the script compares every count |
| Worker | The list of the invoices without a question, the fields for own words, the boxes for all rows, the page of the CRA codes, the contracts of four tools. Its runs stay at 01, 04, 10 and 22 UTC |
| Google Apps Script, Worker secrets, roles, backup key, agent registration, kind of the installation | None changes |
| Connection | The list of tools changes: the connector is removed and added once |

## 3. Steps

1. **Merge** of #109 into main with a merge commit. The files of main must equal those of the head (`git diff --quiet`).
2. **Check without a change.** `release/R1/update9.sh prepare`, with `update9.py` and `update1.py` beside it, on the Owner's workstation. Expected end: `U9_READY: production was not changed`.
3. **Update.** `update9.sh update-with-branch` (with the retained branch `pre-r1-update-9`) or `update9.sh update`. After the typed word `UPDATE`: `UPGRADE_OK schema_head=80`; the moment of the way back is written to `~/.tfai-r1u9/restore_to`; every count is compared; the Worker is deployed and `/healthz` shows schema head 80; `U9_OK` and the time. Not between 01:30 and 04:00 Toronto time: the script refuses.
4. **Connection.** Remove and add the TaxFinanceAI connector in Claude, and in ChatGPT when it is used; use a new conversation.
5. **Checks.** The builder reads through the connector: schema head, the list of the invoices without a question, the accounts without a CRA code. Next morning: the nightly backup ran at schema head 80.
6. **Work that waited.** The operations thread proposes the CRA codes in one decision and compares with the filed return; the Owner accepts the invoices without a question from the list and takes the stopped reports out of the Inbox.

## 4. On a failure, and the way back

On a failure: change nothing and do not start the script again; send its output. The three sources of the way back and how long each lasts are those of section 5 of the plan of update 7: the retained branch, here `pre-r1-update-9`; the history that Neon keeps, 6 hours; the nightly backup.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | Block A, then block B: `ROLLBACK_NOT_NEEDED`. Delete the branch `pre-r1-update-9` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | Block A, then block C. After it `tfai_contract` and `/healthz` show schema head 79 with bindings ok, and the connector is connected again |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first |

**Block A, the environment**, always first. The first line asks for the two database passwords.

```bash
source ~/tfai-neon-env.sh
export TFAI_OPERATOR_DB_PASSWORD TFAI_DB_PASSWORD TFAI_DB_HOST TFAI_DB_NAME TFAI_DB_PORT="${TFAI_DB_PORT:-5432}"
export TFAI_DB_USER=tfai_app TFAI_OPERATOR_DB_USER=tfai_migrator TFAI_PYTHON=~/taxfinanceai/.venv/bin/python
export TFAI_SECRET_KEY="$("$TFAI_PYTHON" -c 'import secrets;print(secrets.token_urlsafe(48))')"
export TFAI_BACKUP_IDENTITY=~/.tfai-r1/age.key TFAI_UPGRADE_DIR=~/.tfai-r1u9/upgrade
```

**Block B, for R-1.**

```bash
bash ~/tfai-r1u9/release/rollback.sh
```

**Block C, for R-2.** The Worker first, then the database. The lines are run one by one; each must succeed before the next. The runs of the Worker do not change with this update.

```bash
cd ~/tfai-r1u8/worker
npx wrangler rollback "$(cat ~/.tfai-r1u9/version_before)" --config wrangler.production.toml
PROJECT="$(cat ~/.tfai-r1/neon_project)"
PROD="$("$TFAI_PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' ~/.tfai-r1u9/prod_branch.json)"
# with the retained branch:
npx neonctl branches restore "$PROD" pre-r1-update-9 --preserve-under-name "r1u9-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
# or, without it and within 6 hours:
npx neonctl branches restore "$PROD" "^self@$(cat ~/.tfai-r1u9/restore_to)" --preserve-under-name "r1u9-upgraded-$(date +%Y%m%d)" --project-id "$PROJECT"
cd ~/tfai-r1u8 && "$TFAI_PYTHON" manage.py tfai_maintenance --off && "$TFAI_PYTHON" manage.py tfai_contract
```

If `restore_to` does not exist, the moment is the time in the line `STEP MIGRATE START` of `~/.tfai-r1u9/upgrade/steps.log`. Before a new attempt the builder names the exact lines that move `~/.tfai-r1u9` aside. These blocks were read in the code; they were not run.

A restore on Neon was never rehearsed. The Owner decides on a rollback; the builder recommends.

## 5. Builder evidence, and what was not tested

Tests run on GitHub only, with synthetic records and stand-ins for Neon's CLI, npm, wrangler and curl. Results: section 1.

**NOT_EXECUTED:** a run of `prepare` on the Owner's workstation; a restore on Neon; the new pages with the real records.

## 6. Known limits

Section 5 of the build note.

## 7. Execution

| When (UTC) | What | Result |
|---|---|---|
| 2026-12-30 05:09 | Authorization of the Owner (gate Z-6), with the retained branch | `update9.sh update-with-branch` |
| 2026-12-30 05:10 | Step 1, merge of #109 with a merge commit | main is `2614d8c`; its files equal those of `dd4d439` (`git diff --quiet`) |
| 2026-12-30 05:12 | Steps 2 to 4 handed to the Owner: the commands with the scripts of `36a22a5` | Waiting for the Owner |
| 2026-12-30 05:19 | First start of `update9.sh prepare` by the Owner | Stopped at the first connection to the database, before any change. The shown message named only the unreachable IPv6 addresses; the reason of the IPv4 attempt was cut off, so the cause is not proven. Read-only check afterwards: database healthy, head 79 |
| 2026-12-30 12:40 | Steps 2 to 4, run by the Owner | `U9_OK 2026-12-30T12:40:46Z`; retained branch `pre-r1-update-9` made at 12:40:06; the runs of the Worker are set (reported by the Owner) |
| 2026-12-30, after the update | Read-only checks by the builder (builder evidence) | Schema head 80, migration 0066 applied at 12:40:08. The connector serves the new tools: the accounts of the trial balance stand in the list for the CRA codes, the list of invoices without a question answers for both sides. The open points of the reconciliation no longer count readings without a figure, stopped reports the reconciliation does not use, or invoices dated before the first fiscal year |
| 2026-12-31 07:54 | First nightly backup at head 80 (started 07:47) | COMPLETE. The backup of the night before was verified in Drive and released at 07:47. The Drive check of the new one follows with the next run, as always |

For the next update script: show the whole reason of a failed connection, not only its last lines.
