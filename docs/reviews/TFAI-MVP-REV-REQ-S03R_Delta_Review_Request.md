# TFAI-MVP-REV-REQ-S03R: request for a blocking-only delta review of the REV-CHATGPT-011 corrections

| Field | Value |
|---|---|
| Packet | Corrections S03R-01 to S03R-07, from TFAI-MVP-REV-CHATGPT-011 (PR #9, REQUEST_CHANGES) |
| Branch / base | `dev/sprint-03` → `main` (PR #9) |
| Code head under review | the head of `dev/sprint-03` named in the PR #9 builder comment (corrections `baf7dfa` plus the S03R-02 follow-up) |
| Previous reviewed head | `b1b36d4` |
| Builder evidence | `evidence/runs/20261127T015247Z-d6be27/` on `baf7dfa`: FULL scope, 436 collected / 436 passed, clean tree before and after the run, fresh-install smoke `SMOKE_OK`, 0 outbound network attempts, PostgreSQL 17.12 measured on the tested database. BUILDER evidence only |
| Status | Implemented and builder-tested. Not independently accepted |
| Review rule | Blocking-only delta, per REV-011: verify S03R-01 to S03R-07 and any regression they cause in tenant isolation, financial data integrity or authorization. Do not re-review unchanged scope |
| Record to produce | TFAI-MVP-REV-CHATGPT-013 |

## 1. What changed

All changes are in one migration:

- `proposals/migrations/0002_s03r_corrections.py`
- `proposals/sql/s03r_corrections.sql`

The regressions are in `tests/test_s03r_corrections.py`. Each finding's tests were written first and seen to fail for the stated reason before the fix. The decisions are recorded in `docs/design/TFAI_S03R_Corrections_Note.md`. The three new advisory locks are in `docs/design/TFAI_C01_Lock_Protocol.md` (section "S03R advisory locks"). FSD row 08.08 now states the lease clock and the relay rule.

| ID | Correction | Regressions |
|---|---|---|
| S03R-01 | Owner-only inserts are bound to the authenticated actor by RLS. The runtime role has no direct insert into `tfai_validity_event`. A deferred I-13 trigger checks the full commit state on proposal, validity-event and attestation changes. | standalone event; attestation without consumption; consumption by an unrelated attestation; supersession by another proposal's event; REJECTED without its record; wrong hashes; actor binding on five tables |
| S03R-02 | Company advisory lock `tfai-validity`: taken shared by `proposal_decide` and `posting_attest`; taken exclusive by a material profile change, a ledger designation, or a HIGH/CRITICAL exception cascade. | approve vs profile, exception and designation, in both orders (6 cases); a designation that waited for a profile change keeps that change |
| S03R-03 | Manual-record receipts and BILL unpaid evidence are proposal subjects. A BILL keeps its evidence on revision and is revalidated. The entry date must fall within the fiscal period: from its start to the next fiscal year end. | exception on a manual-record receipt invalidates; BILL revision dropping evidence refused; exception on the evidence blocks approval; date bounds |
| S03R-04 | Account lock on import. An exact-duplicate link requires the same blob, the same row number and the same row-identity hash (unmasked row, company-keyed, stored only as a hash). Any other identical row raises a HIGH `DUPLICATE_CANDIDATE` and stays distinct. The debit/credit pair is validated. The source kind must be `STATEMENT_CSV`. A profile is required, and its functional currency drives FX. An event must have one currency and one amount. | concurrent reimport (blocked, then linked); masked twin and exact twin from another file; zero/negative/both-sided debit and credit; DOCUMENT kind and missing profile; USD-functional company; mixed currency and mixed amount |
| S03R-05 | Machine-readable CSV (`STATEMENT_CSV`, `LEDGER_SNAPSHOT`) is accepted only when its text equals the original bytes (hash and size). Both importers re-verify that binding and the stored text's own hash. A new `tfai_source_text` row must hash to its key. | altered text and wrong size for both kinds; document text still accepted as evidence; tampered stored text refused by both importers; forged text row refused |
| S03R-06 | A contradictory external key gives MISMATCH in both readback modes. In external-key identity, the entry is all rows of the carriers' entry ID. Entry identity is stable across identity forms: overlap → DUPLICATE; no common form → UNSUPPORTED. The guard recomputes the same function. | memo mode with another entry ID; the same entry re-verified after redesignation to group-only identity |
| S03R-07 | `tfai_clock()` returns `clock_timestamp()` unless overridden. The lease is checked after the locks and again before draft writes. Company lock `tfai-skill-policy`: shared in run start and run result, exclusive in policy set and activation. The relay rule is restated as the initiating user, because H-1 has no connection-level session. | a result that waited past the real lease is ABANDONED; policy and activation vs result (blocked, then REJECTED_STALE); a result in flight holds back the policy change; a start waits for a policy change; relay by another member refused |

Outside the new file, only test data changed: the B-05 module company now sets a profile, and coverage declarations were added. The builder mutation checks are listed in the corrections note. Reverting each of four fixes made its regression fail.

## 2. Known limits (not claimed)

- The Worker's original-byte verification of R2 objects is still a separate go-live obligation (S03R-05).
- `DUPLICATE_CANDIDATE` is resolved through the existing exception resolution. There is no tool yet to mark a line as a duplicate after the fact.
- These corrections are carried to `dev/sprint-04` (PR #10) separately. That carry is reported on PR #10.

## 3. Prompt for the independent reviewer (ChatGPT)

> You are the independent reviewer for TaxFinanceAI. Produce record **TFAI-MVP-REV-CHATGPT-013**: a blocking-only delta review of PR #9 (`walter-luo/taxfinanceai`, `dev/sprint-03`), code head `baf7dfa`, against your findings S03R-01 to S03R-07 in TFAI-MVP-REV-CHATGPT-011.
>
> Read `docs/reviews/TFAI-MVP-REV-REQ-S03R_Delta_Review_Request.md`, `docs/design/TFAI_S03R_Corrections_Note.md`, `proposals/sql/s03r_corrections.sql` and `tests/test_s03r_corrections.py`. Read the builder evidence at `evidence/runs/20261127T015247Z-d6be27/`. Treat it as builder evidence only.
>
> For each finding, state CLOSED, PARTIALLY_CLOSED or OPEN, with file and line evidence. Report only new blocking defects in tenant isolation, financial data integrity or authorization introduced by these changes. Classify everything else as non-blocking.
>
> Do not modify the repository, do not merge, and do not mark anything accepted beyond your own verdict.
