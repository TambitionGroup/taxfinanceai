# WP-10 build note: one company through the whole release

| Field | Value |
|---|---|
| Packet | WP-10 (R1b): AT-074 and the regression of all packets of R1 |
| Design | TFAI R1 work-packet plan, WP-10; TFAI-FD-R1B2-001 section 11 |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-10-end-to-end`, stacked on `feat/wp-09b-recovery` (schema head 59) |
| Status | Implemented, builder-tested on a local PostgreSQL 17. Not independently verified, not deployed |

## 1. What was built

- **Test** `tests/test_wp10_end_to_end.py`: 12 steps on the same records. A step that needs an earlier one says so when that one failed.
- **Correction of the reconciliation** (usage issue UL-047), migration banking 0046, schema head 60: `banking/sql/rerun_match.sql` changes one place of `tfai_recon_run_do`; `banking/sql/rerun_match_reverse.sql`. No table, no data.
- **Text of one tool** (UL-048), in the same migration: the description of `settings_change_list` says that a version waiting for confirmation is shown by `settings_get`.
- **Correction of the drill**, `operations/recovery_run.py`: it belongs to WP-09b and is in that branch.
- **No change** of the Worker, the agent or the pages, and none in the behaviour of a tool. The Worker needs the new schema head only.

## 2. The company and its steps

| Step | What happens | Expected |
|---|---|---|
| 1 | Two fiscal years ending 31 May; an account in CAD and one in USD; ledger, chart of accounts and rules | 31 December and 1 January lie in the same fiscal year |
| 2 | 11 of 12 statements; the intake; then February; the intake twice; the file of February under another name | One gap, closed by February; the repeat finds nothing new; the second file is a duplicate |
| 3 | The filed figures against the trial balance, 50.00 apart; then the corrected one | Two differences; then all agreed |
| 4 | December against the ledger: a deposit of 800.00 is missing there, a cheque of 250.00 clears in January; a correction request; the next export | Complete with 0.00 after the user confirms |
| 5 | A payment in USD | Needs its amount in CAD, then matches |
| 6 | A book adjustment and one for tax only | The first is verified in the ledger; the second stands in the working paper only |
| 7 | The same bill in two files | Two reasons for a duplicate; no proposal while it is open |
| 8 | January begun with one AI host and ended with the other | A late write of the first host is refused; the cheque of December meets its line |
| 9 | The report of the reconciliation; 24 copied figures and a typed one | 24 computed again; the typed one attested |
| 10 | The other company asks for the records of this one | Refused, with its own company and with this one |
| 11 | The database is dropped; steps 1 to 17 from the set alone; both companies released | The same months, figures and trace; a second intake creates nothing |
| 12 | The correction of the reconciliation and the tool text forward, back and forward | The same function and text as before |

## 3. Known limits

1. The test runs on a local PostgreSQL with a local stand-in for Google Drive and the agent. AT-074 on a real instance is a run of the Owner's QA: NOT_EXECUTED.
2. A month that was reconciled again after a correction before this change keeps its open entry until its inputs change. The user closes that entry with a reason, or imports the next ledger export and runs the month again.
3. An entry dated more than 3 days from the bank line is not matched by the first rule. The line stays closed by the correction, as before, and the user closes the entry.
4. The packets of the pages (WP-08), payroll, GST/HST and tax have their own tests and are not repeated in this run.
5. Another entry of the same amount within 3 days, which has nothing to do with the correction, can open a bank line again that the correction had closed. This happens when the entry that corrected it is dated more than 3 days away. The user rejects the pair and closes the line with a reason. The month shows an open line; it never shows as complete by mistake.

The review of WP-09b together with this packet left three limits of the drill:

6. When the drill passed but the mark in the database in use could not be written (a wrong address, for example), `finish --record` cannot be repeated, because the drill file is closed. The record beside the backup set is complete; the retention does not know that the set is proven. The user runs `finish` again from a copy of the drill file without its `result`.
7. When a set is restored a second time within one drill, only step 17 must be repeated. The user repeats steps 12 to 16 as well, because their results belong to the first restored database.
8. Step 16 passes with an empty folder. The answer shows the number of files of each company; a 0 means that nothing was checked.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

The whole suite ran at `9ecbf12` in three parallel parts: 1,992 passed, 5 failed, 3 skipped. The 12 steps of this packet passed.

- `test_rel_r1_nck.py`, `test_rel_r1_tck.py`, `test_rel_r1_lbl.py`, `test_rel_r1_rck.py`, the test of reversibility in each: they compare the tool texts of an early release with those of today, and UL-048 changed one. Corrected in the tests: `settings_change_list` joins the texts that a later packet changed. Step 12 of this packet now checks that text forward and back.
- `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers`: it needs the whole suite in one run.

After it the four tests and step 12 passed (5). The skipped tests need a Docker daemon (2) and a readable server log (1).
