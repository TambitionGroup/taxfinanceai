# Deployment plan: first correction after go-live 1 (production update 8)

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-011, revision 0.1 (2026-12-28) |
| Status | PROPOSED. Nothing of it runs without the Owner's own word (gate Y-6) |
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
| Y-1 | The full suite passed on the exact head of #107 (TFAI-DEC-DEVOPS-004, -006) | OPEN |
| Y-2 | The script itself, and the path 78 to 79 with records and the option `NIGHTLY` (`tests/test_rel_r1_update8.py`) | OPEN |
| Y-3 | Independent review of #107 and of this plan and script (Claude Sonnet 5.6, effort high, separate session) | OPEN |
| Y-4 | QA run and rollback rehearsal on Neon | NOT_EXECUTED. The Owner decides with Y-6 |
| Y-5 | The newest nightly backup is complete and not older than 48 hours; nothing is written during the update | The script checks the backup (47 hours). The operations thread confirms before the start |
| Y-6 | Owner authorization that names #107, its head, the merge commit, this plan by its commit and the way back | OPEN |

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
5. **In the web app**, fiscal year 2025: press "Import the year" once. The stopped ledger report is read again from its text; no file is put in a second time.
6. **Checks.** The builder reads through the connector: the ledger report is used, its six checks, the invoices in renminbi with their rate. Next morning: the nightly backup ran at schema head 79.

## 4. On a failure, and the way back

On a failure: change nothing and do not start the script again; send its output. The three sources of the way back, how long each lasts, the situations R-1 to R-3 and the blocks A, B and C are those of section 5 of the plan of update 7, with these values:

| There | Here |
|---|---|
| `~/.tfai-r1u7`, `~/tfai-r1u7` | `~/.tfai-r1u8`, `~/tfai-r1u8` |
| `~/tfai-r1u6` (checkout of the version before) | `~/tfai-r1u7` |
| `pre-r1-update-7`, `r1u7-upgraded-<date>` | `pre-r1-update-8`, `r1u8-upgraded-<date>` |
| Schema head 62 after the way back | 78 |
| `wrangler triggers deploy` | Not needed: the runs of the Worker do not change |

The complete block C for this update:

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

A restore on Neon was never rehearsed. The Owner decides on a rollback; the builder recommends. The project has places for ten branches; the retained branches stay until the Owner accepts the release.

## 5. Builder evidence, and what was not tested

Tests run on GitHub only, with synthetic records and stand-ins for Neon's CLI, npm, wrangler and curl.

| Test | Result |
|---|---|
| The whole suite at the head of #107 (Y-1) | OPEN |
| `tests/test_rel_r1_update8.py` (Y-2) | OPEN |

**NOT_EXECUTED:** a run of `prepare` on the Owner's workstation; a restore on Neon; the real ledger report itself in a test (it may not leave the Owner's data; its layout was rebuilt with invented figures).

## 6. Known limits

The list is in section 6 of the build note. For the real year two matter most: a document dated before the first fiscal year, and an invoice whose own printed figures do not add up or that has no total, cannot be accepted by a person yet. They stay visible as waiting and count nowhere, so the comparison with the filed return differs by them. Both are listed for the next version.

## 7. Execution

| When (UTC) | What | Result |
|---|---|---|
| | | |
