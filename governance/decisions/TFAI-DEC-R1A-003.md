# TFAI-DEC-R1A-003 — FU-15 correction draft for a dependency change deferred to R1b

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-19 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-19 15:57 UTC: option 1 of 3, "Defer to R1b with FU-18 (recommended)", answering "FU-15 requires a correction proposal to be drafted automatically for an approved proposal that became stale; how does R1a handle it?". The card was written in Chinese; this record gives it in English. It transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: FSD 1.0 FU-15 (Annex B §18 "Approved and delivered history", tests AT-056), FU-18 (ledger correction loop, R1b), WP-03 build note decision D-13, independent review TFAI-RR-R1A-PHASE-002 finding R1A2-REV-009, TFAI-DEC-R1A-002 (WP-02 and WP-03 authorization).

## Background

FSD 1.0 Annex B §18 says that an APPROVED proposal whose producer changes is flagged `APPROVED_STALE`, keeps its decision, and "a correction proposal is drafted against it; if it was posted to the ledger, the correction goes through the ledger correction loop (FU-18)". WP-03 implemented the flag, its audit event and the impact list, and recorded the missing draft as its own deviation D-13. The phase review TFAI-RR-R1A-PHASE-002 (R1A2-REV-009, MAJOR) found that a builder deviation cannot amend the approved FSD and asked for either the draft or an explicit Owner amendment with its acceptance criteria and a negative test.

The options put to the Owner were: (1) defer the draft to R1b and deliver it with FU-18; (2) build an inert, unapproved draft in WP-03 now; (3) cancel the automatic draft permanently.

## Approved decision

1. **FU-15, Annex B §18, is amended for R1a.** For a dependency change (a producer other than company settings: an extracted value, a statement line, a manual record, a source, a Skill or rule-pack version), an APPROVED proposal that was already posted is flagged `APPROVED_STALE`, audited (`APPROVED_STALE`) and named in the impact list (`dependency_status`); **no correction proposal is drafted in R1a**. A proposal approved but not yet posted loses its approval and is confirmed again, as before.
2. **The correction draft is delivered in R1b with FU-18**, the ledger correction loop, against the same `APPROVED_STALE` flag. The requirement is not withdrawn; only its release changes.
3. **Unchanged:** the company-settings path of WP-01 (SET-006, `tfai_settings_flag_stale`) keeps its correction draft, as built and accepted for WP-01; the APPROVED_STALE flag is never cleared; the decision and posting history are never changed.
4. The AT-056 sentence "Approved proposal: APPROVED_STALE plus correction draft" is tested in R1a as "APPROVED_STALE, audit event and impact list, and no correction draft"; the correction-draft part moves to the R1b tests of FU-18.

## Acceptance criteria and test (R1a)

- Input: a posted proposal whose cited extracted value is superseded by a new reading.
- Expected: the proposal stays `POSTED_PENDING_VERIFICATION`; `approved_stale` is true and cannot be cleared (`E-IMMUTABLE`); one `APPROVED_STALE` audit event; the impact list names the proposal; **no proposal adjusts it** (no `ADJUSTMENT` with `adjusts_proposal_id` equal to it).
- Test: `tests/test_wp03_dependency.py::test_an_approved_proposal_needs_reconfirmation_and_a_posted_one_is_flagged_approved_stale`.
- RTM: SKL-009 (AT-056) names this test; the RTM is generated from the test marks (`tools/id_consistency.py --write`).

## Consequences

The user sees every posted result to correct in the impact list and starts the correction through the AI assistant in R1a; the system drafts it from R1b. WP-03 build note D-13 is no longer a builder deviation; it records this Owner amendment.
