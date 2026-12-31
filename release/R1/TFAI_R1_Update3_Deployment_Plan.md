# Deployment plan: update 3 of release R1 to production

| Field | Value |
|---|---|
| Document | TFAI-DEPLOY-R1-006, revision 0.3 (2026-12-24; the authorization entered, no step changed since revision 0.2 at `8ea6df1`) |
| Status | DEPLOYED on 2026-12-24, not accepted. Authorized by the Owner at 15:26 UTC (revision 0.2, commit `8ea6df1`); the Owner reported `U3_OK` at 15:36 UTC |
| What it deploys | `9438300` on main (merge of PR #84, 2026-12-24 14:11 UTC): PR #81 (`79f5415`, the web app as an assistant, English and Chinese; Worker only) and PR #84 (bank and card statements used without a confirmation when they check out, OD-109; UL-068, UL-069). Build note `docs/design/TFAI_REL_R1_Review_Build_Note.md`, the sections on OD-110 and OD-109 |
| From, to | Schema head 48 to **49**. The database is the one of `506fdf0`; the Worker before is the one of `506fdf0`, or the one of `79f5415` when TFAI-DEPLOY-R1-005 was run first. The script accepts both |
| Procedures used | `release/upgrade.md`; the plan of update 2 (`release/R1/TFAI_R1_Update2_Deployment_Plan.md`) for everything this plan does not change |
| Who | Every production step: the Owner. The builder never changes production |
| Cost | None |
| Time | About 15 minutes, not between 01:30 and 04:00 Toronto time |

Connection strings, passwords, keys, Neon project or branch ids, the Worker host name, the web-app URL and Drive ids stay in the Owner's environment: not in the repository, the thread or the record.

## 1. What changes and what does not

| Part | Change |
|---|---|
| Database | One migration, `banking.0035_statement_accept`: one table (`tfai_second_reading`), ten new and eleven changed functions, one new tool (`extraction_verify`), one changed tool description, parser version `CSV@5`. No stored record changes, and no waiting reading is accepted by the update itself |
| Worker | The web assistant of PR #81, the reasons on the Confirmation page, schema pins 49 |
| Contract digest | It changes. The Worker configuration is filled again from the upgraded database |
| Google Apps Script, Worker secrets, database roles, backup key, agents, compliance decisions | None changes. Nothing is pasted in Apps Script |
| A new behaviour | After the update the AI host sends a second reading of a bank or card statement. When both agree and every check holds, the statement is used without the Owner's confirmation; otherwise it waits with its reason |

**TFAI-DEPLOY-R1-005 and this plan.** When this update runs first, TFAI-DEPLOY-R1-005 is not needed any more; its script stops by itself, because it needs schema head 48. After this update `web1.py rollback` must not be used: it would put a Worker for schema head 48 before a database at 49.

## 2. Gates before the update

| Id | Gate | State |
|---|---|---|
| V-1 | CI of the full suite at the release's tree | PASS at `93d96fc`, the head of PR #84: 1768 passed, 5 skipped (run 51532285509). The tree of the release commit is identical |
| V-2 | The path 48 to 49 with records, and back to 48 with the code of `506fdf0`: `tests/test_rel_r1_previous_release.py`; the script itself: `tests/test_rel_r1_update3.py` (local PostgreSQL 17, synthetic records, stand-ins for Neon's CLI, npm, wrangler and curl) | See section 6 |
| V-3 | QA run and rollback rehearsal on the QA Neon project and QA Worker | NOT_EXECUTED. The Owner's waiver of 2026-12-24 02:21 UTC covered update 2 only; the authorization V-6 must name this gate |
| V-4 | Independent review of PR #81 and #84 | NOT_EXECUTED. None is claimed; the authorization V-6 must name it |
| V-5 | The backup set of the night before is COMPLETE | PASS for an update on 2026-12-24: the set of 07:46 UTC, at schema head 48, is COMPLETE (read 12:30 and again 15:27 UTC). Read again when the update runs on a later day |
| V-6 | Owner authorization of this plan in writing, naming its commit, the release commit and any waived gate | GIVEN 2026-12-24 15:26 UTC in the project thread: revision 0.2 at `8ea6df1`, release commit `9438300`, without a QA run, a rollback rehearsal and an independent review (V-3, V-4), risk accepted. Record: `governance/decisions/TFAI-DEC-REL-R1-001.md` |

## 3. Steps

`release/R1/update3.sh`, with `update3.py` and `update1.py` beside it, does steps 1 to 5. It asks for the two database passwords, stops at the first failed check and rolls nothing back by itself.

1. **Checkout.** `~/tfai-r1u3` at `9438300`, beside `~/tfai-r1u2` (`506fdf0`), which stays for the rollback.
2. **Worker configuration and build.** A copy of the serving configuration with the schema pins 49; build and `WORKER_CONFIG_OK`; the serving Worker version is noted in `~/.tfai-r1u3/version_before`.
3. **Read-only checks.** Schema head 48, `REAL`, one active account, the inventory (counts only), the healthy Worker, the production project and branch, no branch `pre-r1-update-3`, two free branch places. `prepare` ends here with `U3_READY`; production is not changed.
4. **Upgrade.** After the typed word `UPDATE`: `release/upgrade.sh` with the retained branch `pre-r1-update-3` made under the fence. Expected: `UPGRADE_OK schema_head=49`, then "the records are kept". Until step 5 ends, the old Worker refuses every database action.
5. **Worker.** Configuration filled with the new binding, deployed, `/healthz` with schema head 49, bindings ok, `REAL`; the sign-in page has the language buttons. The script ends with `U3_OK` and the time.
6. **Connections.** In Claude and in ChatGPT, remove and add the TaxFinanceAI connector, and use a new conversation: the tool list has one new tool.
7. **The pages.** The Owner signs in once: Home greets and shows one matter, the Chinese and English buttons switch the page.
8. **First use.** The AI host sends the second readings of the statements that wait, and imports them in date order. The builder reports how many were accepted and which wait, with the reason.
9. **Next morning.** The builder reads that the night's backup set, the first at schema head 49, is COMPLETE; one night later that it is RELEASED.

## 4. On a failure

Change nothing and do not start the script again; send its output. A second start is right only when the database step has ended (`UPGRADE_OK`) and the builder says so: then it runs the Worker step only.

## 5. Rollback

The Owner decides; the builder recommends.

| Id | Situation | Action |
|---|---|---|
| R-1 | Failure before the migration commits | `release/rollback.sh` in `~/tfai-r1u3` with the same `TFAI_UPGRADE_DIR` (`~/.tfai-r1u3/upgrade`): `ROLLBACK_NOT_NEEDED`, fence off; the Worker before serves as before. Delete the branch `pre-r1-update-3` if it was made |
| R-2 | Failure after the commit, a changed count, or an unhealthy Worker | 1. `npx wrangler rollback <version in ~/.tfai-r1u3/version_before> --config wrangler.production.toml` in `~/tfai-r1u2/worker`. 2. `npx neonctl branches restore <production branch> pre-r1-update-3 --preserve-under-name r1u3-upgraded-<date>`. 3. `manage.py tfai_maintenance --off` in `~/tfai-r1u2`. 4. `tfai_contract` and `/healthz` show schema head 48 with bindings ok; the connector is connected again |
| R-3 | A defect found after new work was entered | No restore without a separate decision: it loses that work. A correction forward is examined first. An accepted statement can be rejected on the Confirmation page without any rollback |

The retained branches and the archives stay until the Owner accepts the release. A rollback is recorded in the decision record and in the Daily Log.

## 6. Builder evidence for the script and the path

Builder evidence, local PostgreSQL 17, synthetic records, 2026-12-24, with `93d96fc` in the script in place of the merge commit, whose tree is the same:

| Test | Result |
|---|---|
| `tests/test_rel_r1_previous_release.py`: 48 to 49 with records, each record as before, a night backup, and back to 48 with the code of `506fdf0` | 1 passed |
| `tests/test_rel_r1_update3.py`: the script with stand-ins; an old page, a changed count and a branch that cannot be made stop it | 3 passed; run again with the release commit entered: 3 passed |
| `tests/test_rel_r1_update2.py`: the script of update 2, whose test now starts from its own release | 3 passed |

NOT_EXECUTED: a run of `prepare` on the Owner's workstation.

It is no evidence of a run on Neon, Cloudflare or Google Drive.

## 7. Execution

| When (UTC) | What | Source |
|---|---|---|
| 2026-12-24 15:26 | Production authorization (gate V-6) | The Owner, in the project thread |
| 2026-12-24, between 15:27 and 15:36 | The Owner ran the script; it ended with `U3_OK` | Reported by the Owner at 15:36. Only the word was reported: the time printed by the script and its output are not recorded here |
| 2026-12-24, after 15:36 | Read-only check through the connector: both companies ACTIVE; all registered files present and verified, the one refused file still refused; all readings present, each with the new field for a second reading; `extraction_verify` in the list of actions; the backup sets unchanged | The builder. This is builder evidence, not an acceptance |

Production is `9438300`, schema head 49: **Deployed, not accepted.** The retained branch is `pre-r1-update-3`.

The Owner reported at 16:12 UTC that the home page shows correctly and the language can be changed; the connector then offered `extraction_verify`.

Open: the first night backup at schema head 49.
