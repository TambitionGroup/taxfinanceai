# Builder review of increment B at 7202c2a against FSD 1.0 FU-8

Reviewer: Claude (builder). This is builder self-review, not independent review.
Reviewed commit: 7202c2ae1f82098ae2fa93a67931cf3500b8824c (gate G part 1 as first recorded, EV-20261216T223016Z-ab8cdb).
Rule source: docs/design/TFAI_FSD_1.0.md, FU-8 restore steps 2 and 5 and its verification list.
Result: FAIL, three findings. No test failed at 7202c2a; none of the 30 tests covered these points.

| # | FU-8 rule | 7202c2a | Effect |
|---|---|---|---|
| 1 | Step 5: sequences are set with `ALTER SEQUENCE ... RESTART WITH <next value>`; `setval()` is not used, because its effect is not rolled back | `operations/sql/wp09a_restore.sql` line 203: `PERFORM setval(...)` in `tfai_bk.restore_prepare` | A restore that fails after prepare leaves the target's sequences moved, although every other change is rolled back |
| 2 | Step 2: the table list and the schema fingerprint are checked inside the load transaction | The table list was checked in `restore_prepare` (E-BK-COVERAGE); the fingerprint only after the commit, in `operations/recover.py` `read_back` (`schema_fingerprint_equal`) | A target whose schema differs from the set's would be loaded and committed before the difference is reported |
| 3 | Verification: sequences compared by next value; the owner sees no rows under forced RLS | `read_back` compared `(last_value, is_called)` as "not behind the set"; no check that the table owner sees no rows | A sequence ahead of the set passed; the forced RLS check covered the flag only, not its effect |

Correction at 82f5fa2 (`R1a WP-09a increment B: sequences by ALTER SEQUENCE RESTART (FSD FU-8)`):

1. `tfai_bk.restore_prepare` restarts each sequence at `tfai_bk.sequence_next(<manifest entry>)`; a failed restore leaves the target's sequences as they were (test: `tests/test_wp09a_recover.py`, failed-restore case, compares `tfai_bk.sequence_state()` before and after).
2. `tfai_bk.restore_prepare` compares `tfai_bk.schema_fingerprint()` with the manifest inside the transaction: `E-RECOVER-SCHEMA` (test: manifest with a different `schema_sha256` on a fresh target).
3. `tfai_bk.restore_finish` compares every sequence's next value with the set's (`E-RECOVER-SEQUENCES`); `read_back` has the check `owner_sees_no_rows_under_forced_rls` (13 checks).
