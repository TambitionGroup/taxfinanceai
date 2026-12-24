# WP-07 build note: tasks that go from one assistant to the other, packages, instructions, one contract for the tools

| Field | Value |
|---|---|
| Packet | WP-07 (R1b, update 5): AI-001, 010, 012, 013, 014, 018, 021 to 024, 026, 029 to 033, SKL-001, 002, 005, 008, NFR-018, 019 |
| Design | FSD 1.0 FU-6, FU-12, FU-22, FU-23; TFAI-FD-R1B2-001 section 9 with the differences (9.6) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-07-handoff`, stacked on `feat/wp-16-cpa-package` (schema head 57) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0044, schema head 58: `banking/sql/handoff_base.sql` (six tables: tasks, checkpoints with the history, records of a task, steps outside the system, calls, tests of packages), `handoff_run.sql` (tasks, write control, packages, instructions, schema check), `handoff_out.sql` (tools, types of all parameters, changes of earlier functions), `handoff_reverse.sql`. The tables have forced RLS, are written only by definer functions, are classed for the backup and are cleared for a company by the reset.
- **Seven new tools**: `task_checkpoint`, `task_cancel`, `task_restart`, `task_operation`, `instructions_get`, `skill_test`, and `skill_release_activate` for the web page only. `task_create`, `task_get`, `task_list`, `task_run_start` and `task_switch_provider` work with the new tasks beside the R0 runs. Every writing tool of a company takes `task_id`, `task_version` and `idempotency_key`.
- **Five packages** in `skills/packages/`: documents, statements, a month against the ledger, a payroll, the year for the CPA. The migration pins each by SHA-256.
- **Contracts**: `contracts/tools/` with one file per tool, made by `tools/build_contracts.py` from the database, and `worker/src/contracts.js`.
- **Worker**: the page AI tasks (`worker/src/task_view.js`) in English and Chinese, an entry in the menu and in the Worklist; the instructions in the text at the start of a connection and as an MCP resource.
- **Agent** (K4): no change. An upgrade to head 58 needs the database and the Worker. After it each assistant is connected again, so that it reads the new tool list.

## 2. Design choices

1. A refusal of the write control is an answer and not an exception, so its audit record stays.
2. The write control runs before the tool, in the same transaction, after the lock of the task. Two assistants at one task are seen in one order.
3. An assistant may still work without a task. Once a task made a record, an assistant writes to that record only through the task until it ends.
4. The user's own pages need no task. Only a record with a step of unknown outcome is closed for the user too, until the user records the outcome.
5. A running task keeps the version of its package and of the instructions. A changed source, rule or period stops it, because results would mix.
6. Only the user puts a package into use, in the web application, after a passed test of exactly this content.
7. The fields of the page are F-355 to F-362 of `TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. The handover was tested with two connections of a test client. The test with the real products Claude and ChatGPT is `TFAI_WP07_Two_Host_Test.md` and is NOT_EXECUTED.
2. How well an assistant follows a package or an instruction depends on the assistant. What must not happen is refused by the database; the quality of the work is not measured here.
3. Whether a product shows its model the text of the server at the start of a connection differs. `instructions_get` works in both, and the packages and the tool descriptions name it.
4. The limits count writing calls, minutes and further attempts. The system does not know the cost of the assistant; a cost is recorded only when the assistant reports one.
5. When the user changes a record on the page while an assistant works on it, the version of the task does not change. A proposal has a version of its own; for the other kinds the assistant sees the change when it reads again.
6. A record that the user confirms or creates on the page does not belong to the task.
7. A new version of the reconciliation or classification rules stops every running task of the company at its next write. The user or the assistant opens it again; that counts as another attempt.
8. The check for data of a company in a line for all companies looks for full legal names of four letters or more, long numbers, amounts and e-mail addresses. A short name or a nickname is not found.
9. The list of the instructions with their outcome for a release record is read with `requirement_list`. No tool writes the release record.
10. An assistant whose connection was made before the upgrade may not know the new parameters. Its writes without a task work as before; its writes to a record of a running task are refused.
11. Once a company has a task or a package for the assistants, the migration is not reversed (`E-HANDOFF-HISTORY`).
12. A task that still runs under a package, rule or source that changed is not repaired in place: it is ended or cancelled and opened again.
13. An assistant can record the user's answer itself when it opens a task again. The page shows it under "Your answers" and does not say who wrote it.
14. A reading or working paper made by a task needs its version in every later call of an assistant, also after the task is done.

## 4. Builder evidence

Synthetic data only, PostgreSQL 17, one builder machine. The whole suite ran in three parts at commit `33b4b44`. Result: 1,977 tests, 1,966 passed, 3 skipped, 8 failed. Seven failures were in the product files or in tests that did not know the new tools: the release manifest did not list the five packages, four reversibility tests and two source scans did not know the new column, descriptions and generated types. They are corrected in the commit after `33b4b44`, and these seven and the tests of the changed parts passed there. The eighth, `test_coverage_declarations_match_the_collected_markers`, needs the whole suite in one run and is checked by the CI run of the pull request. The whole suite was not run again on this machine after the corrections; the CI run does that.

One internal review by a second model was made on `33b4b44`. It is not independent verification. Corrected after it:

| Finding | Correction | Test |
|---|---|---|
| A record named with its id in capitals or without hyphens passed the write control (blocking) | The ids of a call are compared as ids and not as text | `test_wp07_handoff.py` |
| Two vehicle tools had no types for four parameters | Types added; contracts made again | `test_wp07_handoff.py`, `tool_inputs.test.mjs` |
| A record that was already refused or withdrawn held up the end of its task | Only a record that is open or usable is still to be checked | `test_a_rejected_record_does_not_hold_up_the_end_of_a_task` |
| The page gave the wrong next step for a stale task | New text in both languages | `lang.test.mjs` |
| The Worker read the instructions outside its one way to call a tool | It calls `instructions_get` like every tool | `mcp_instructions.test.mjs` |

The limits 12 to 14 are the findings that stay open.
