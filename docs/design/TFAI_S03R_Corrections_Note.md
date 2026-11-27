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
