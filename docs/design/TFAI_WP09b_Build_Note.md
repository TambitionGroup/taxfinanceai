# WP-09b build note: the complete recovery and its drill

| Field | Value |
|---|---|
| Packet | WP-09b (R1b): OPS-003, OPS-009, NFR-006, NFR-015 |
| Design | FSD 1.0 FU-7, FU-8; TFAI-BDR-S3-001 §11 steps 12 to 17, §12; TFAI-FD-R1B2-001 section 10; runbook section 8.4 |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-09b-recovery`, stacked on `feat/wp-07-handoff` (schema head 58) |
| Status | Implemented, builder-tested on a local PostgreSQL 17. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0045, schema head 59: `banking/sql/recovery.sql` with seven read-only functions for the Operator, `tfai_bk.drill_record`, and the correction of the sign-in after a restore; `banking/sql/recovery_reverse.sql`. No new table.
- **Operator command** `manage.py tfai_recovery_run` (`operations/recovery_run.py`): before, choose, restore, config, references, compute, open, intake, companies, finish. `operations/recover.py` reports the steps it has passed; its behaviour is unchanged.
- **No change** of the Worker, the agent, the tools or the pages. The Worker needs the new schema head only.

## 2. Design choices

1. The drill file is a file on the workstation, because the database may be gone. It holds ids, hashes, counts and times.
2. The record from before the loss is made while the installation works. Without it the calculation is still repeated, and the answer says that nothing was compared.
3. Step 15 never fails. An entry of unknown outcome does not stop a release by itself; the rules of `company_release` decide.
4. Step 17 passes with a company that stays frozen, when a step before gives the reason.
5. The time runs from `choose` to the end of step 17. A step that is repeated counts in full.

## 3. Known limits

1. The drill ran on a local database with a local stand-in for the agent. A drill on Neon with the real Google Drive, the real sizes and real times is NOT_EXECUTED.
2. The independent drill (OD-040) is NOT_EXECUTED. NFR-006 says that a drill of the builder does not satisfy it.
3. The Worker does not show its secrets. Step 12 records the names the Operator gives. Only the key of the social insurance numbers is compared with a mark in the database.
4. Working days are Monday to Friday. Holidays are not known, so the check of the RTO can be stricter than the target.
5. The comparison covers what the record from before the loss holds: all statements and reconciliations, and 20 transactions of each company. Changes made after that record show as differences for statements that were corrected since.
6. Google documents in an Inbox have no bytes in a local copy. They are counted and not checked.
7. A set can be restored only with the release that made it. The release must stay available as a Git tag.

## 4. Builder evidence

See the pull request for the commit, the commands and the results.
