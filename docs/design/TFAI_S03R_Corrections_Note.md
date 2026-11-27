# TFAI S03R corrections: builder note (REV-CHATGPT-011, PR #9)

Status: **Implemented and builder-tested** on `dev/sprint-03`. This is not independently accepted. Independent review is the blocking-only delta requested under REV-011.

Scope: only the blocking findings S03R-01 to S03R-07 of TFAI-MVP-REV-CHATGPT-011. Nothing else is changed. One migration, `proposals/0002_s03r_corrections` (`proposals/sql/s03r_corrections.sql`), and the regressions in `tests/test_s03r_corrections.py`. Each finding's tests were written first and seen to fail for the stated reason (RED) before the fix.

## Decisions

| ID | Finding | Decision |
|---|---|---|
| S03R-01 | I-13 commit invariants and actor binding | Owner-only inserts bind `actor_id` / `created_by` / `designated_by` to the authenticated user (RLS). The runtime role can no longer insert validity events: only the validity function writes them, together with the supersession. The deferred I-13 trigger checks the complete commit state of a proposal: exactly one actionable APPROVE for the current version, content hash and profile material hash; a posted state has an attestation that consumed its own confirmation; `REJECTED` has a REJECT record; consumed/superseded links hold; no standalone event or attestation. |
| S03R-02 | validity changes vs approval and attestation | One company advisory lock (`tfai-validity`): approvals and attestations take it shared; a material profile change, a ledger designation and a HIGH/CRITICAL exception cascade take it exclusive. Either order sees the other committed. The profile write and the designation read the current profile only after taking the lock, so a designation that waited for a profile change does not write back the older fields (found while porting; regression `test_s03r02_designation_that_waited_for_a_profile_change_keeps_that_change`). |
| S03R-03 | incomplete lineage; BILL; fiscal period | Proposal subjects include the receipt behind a `MANUAL_RECORD` member and a BILL's unpaid evidence. A BILL revision must keep its unpaid evidence (`E-INPUT-UNPAID-EVIDENCE`), and validation rechecks it on the current version (`UNPAID_EVIDENCE_MISSING`). The entry date must lie between `fiscal_period_start` and the next fiscal year end on or after it (a 02-29 year end falls on 02-28 in a common year). |
| S03R-04 | statement identity, parsing, currency | Imports into one account serialize (`tfai-account-lines` lock, after the source row lock). A line is linked as an exact duplicate only on evidence of the same row occurrence: the same original file (blob), the same row number and the same row identity. Row identity is a company-keyed SHA-256 of the unmasked row, stored only as that hash. Any other line with the same identity in another statement stays a distinct line and gets a HIGH `DUPLICATE_CANDIDATE` exception (`candidate_of`) for a person to decide. Debit/credit columns: exactly one side carries the amount, never negative, never both, never both blank (`E-INPUT-AMOUNT`). Imports require a `STATEMENT_CSV` source (`E-INPUT-KIND`) and a company profile (`E-PROFILE-MISSING`). FX exceptions use the profile's functional currency, not CAD. An event's members must share one currency (`E-CURRENCY-MIX`) and one amount (`E-INPUT-MEMBERS`). |
| S03R-05 | CSV text not bound to the original | `source_register` refuses `STATEMENT_CSV` and `LEDGER_SNAPSHOT` text that is not the original bytes, by hash and size (`E-INPUT-SOURCE-TEXT`). Document text stays evidence only. Both importers re-verify the binding at use: the text key equals the blob hash, the body still hashes to its key, and its size matches. This fails closed for legacy placeholder text. New `tfai_source_text` rows must hash to their key. The Worker's original-byte verification remains a separate go-live obligation. |
| S03R-06 | contradictory keys; entry identity | An entry row carrying an external key other than the attested one is `MISMATCH ["key"]` in both readback modes. In external-key identity, the entry is every row with the carriers' entry ID, never only the token carriers. One stable entry key: the entry ID when the rows carry one, otherwise the group. Every identity the entry shows is compared with the rows of every earlier verified entry on the same ledger: overlap → `DUPLICATE`; no common identity form → `UNSUPPORTED` (never assumed to be another entry). The insert guard recomputes through the same function. |
| S03R-07 | clock, policy/activation races, relay | `tfai_clock()` is the actual clock (`clock_timestamp()`) unless a test override is set. The lease is checked after the task lock and again just before draft writes. A company skill lock (`tfai-skill-policy`): run start and result take it shared, first; policy changes and activations take it exclusive. The relay rule is restated, not narrowed: the initiating **user** writes a live run's result. Every H-1 call is its own connection and transaction, so no connection-level session exists to bind (FSD 08.08 updated). Task lock, the single-RUNNING index, budget reservation and terminal run history are unchanged. No AI provider was added. |

Lock order and the three advisory locks are recorded in `TFAI_C01_Lock_Protocol.md`.

## Test changes outside the new file

- `tests/test_b05_banking.py`: the module company now sets a profile, because an import now requires one (S03R-04). There are no other expectation changes.
- `tests/coverage_declarations.csv`: the new cases are declared.

## Mutation checks (2026-11-27, builder)

Each of these fixes was reverted in turn, and its regression failed:

| Fix reverted | Regression that failed |
|---|---|
| Account lock removed | concurrent reimport |
| `now()` clock restored | result that waited past the lease |
| Skill shared lock removed | 4 interleaving tests |
| Memo-mode key check restricted again | memo-mode contradictory key |

The file was then restored and verified byte-identical.

## Carry to `dev/sprint-04` (done on the merge into `dev/sprint-04`)

- **Migration order.** `banking/0002_coverage` (the first DEV-06D migration) and `proposals/0002_settings` depend on `proposals/0002_s03r_corrections`. The corrections therefore run before every later redefinition, and the proposals app has one leaf migration.
- **Later copies re-ported.**
  - B-17 and B-19 `task_run_start` / `task_run_result`: shared skill lock, one clock reading per start, lease recheck before draft writes, relay comment.
  - B-19 `tfai_cascade_exception`: exclusive validity lock.
  - B-19 `tfai_tool_ledger_designate`: exclusive validity lock, profile read after the lock.
- **Evidence key.** The B-12 evidence-key registry gains `candidate_of`, with a UUID check.
- **Test data.** The B-12 module companies set a profile.
- **Mutation checks (sprint-04 copies).** Removing the shared skill lock in B-19 `task_run_result`, or the validity lock in B-19 `tfai_cascade_exception`, made the S03R-07 and S03R-02 regressions fail. Both files were then restored.

Later copies of patched functions there are re-ported: `tfai_cascade_exception`, `tfai_tool_ledger_designate` and `tfai_not_actionable` (B-19), and `run_start`/`run_result` (B-17, B-19). The B-12 evidence-key table gains `candidate_of`. `proposals/0002_settings` depends on `0002_s03r_corrections`.

## REV-013 corrections (TFAI-MVP-REV-CHATGPT-013, REQUEST_CHANGES on `baf7dfa`)

Every regression below was written first and seen to fail for the reason given before its fix.

| Item | Correction | Regression |
|---|---|---|
| S03R-01 (exit state) | The I-13 trigger refuses a consumed approval when the proposal is not posted. Posted states never change back (proposal transition trigger), so a recorded posting cannot re-enter approval. | `test_rev013_s03r01_consumed_approval_must_leave_the_proposal_posted`, which failed before the fix by committing |
| S03R-D01 | Actionable approvals are counted with no hash filter: there must be exactly one in `APPROVED_PENDING_POSTING` and none in any other state. That one must match the current version, the content hash and the profile material hash. | `test_rev013_d01_wrong_profile_approval_is_refused_without_a_status_change`. The approved-state profile case is covered by the existing `…exact_hashes` test |
| S03R-02 / D02 | The fix is unchanged (`8e83869`: the profile is read after the lock). A new test shows that a redesignation waits for an attestation in flight. The other order (designation first) cannot hold while an approval is pending: it is refused with `E-LEDGER-PENDING` at once. | `test_s03r02_designation_that_waited_for_a_profile_change_keeps_that_change`, `test_rev013_s03r02_designation_waits_for_an_attestation_in_flight` |
| S03R-06 (namespace) | An entry identity is its form, plus the export field it came from (taken from the snapshot's mapping) and its value. Values from different fields are never compared. An earlier verification with no identity in a common namespace gives `UNSUPPORTED`. | `test_rev013_s03r06_group_keys_from_another_export_field_are_not_comparable`, which gave MATCH before the fix |
| S03R-07 (relay) | The original rule is kept: only the initiating **session** relays. `tfai_api_call` records the authenticated logical connection as `app.connection_id` (new reviewed boundary file `api/sql/s03r_api_call.sql`, pinned in `REVIEWED_SQL_BOUNDARY`). Run start stores it as `initiated_connection`, and run result requires it. FSD 08.08 is restored. No Owner approval is requested. | `test_rev013_s03r07_only_the_initiating_connection_relays_a_live_run`: a second valid connection of the same user was accepted before the fix |

**Mutation checks (2026-11-27).** Four fixes were reverted one at a time, and in each case a test failed:
- consumed ⇒ posted;
- the namespace check;
- the connection binding;
- the profile-hash binding: `…exact_hashes` failed.

The count change of D01 is covered on its own by its regression. The file was then restored.
