# TFAI-DEC-MVP-FSD-G0-001 — Functional design gate (FSD-G0) for MVP 0.2

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Explicit Product Owner decision in the TaxFinanceAI project conversation, 2026-11-26 10:33 America/Toronto ("1. 批准"), in reply to the request to approve FSD-G0 for the exact head below. This record transcribes that decision; it is not a new approval or a cryptographic signature.
Related: TFAI-DEC-MVP-DEV-06A / 1.0; TFAI-DEC-DEVOPS-001 V1.0–V1.2; TFAI-DEC-DEVOPS-002 V1.0; PR #3; PR #5.

## Approved decision

FSD-G0 is approved for the consolidated functional design at the exact commit below, within the approved MVP 0.2 scope (BRS `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce`, Architecture `b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876`).

| Field | Value |
|---|---|
| Repository | walter-luo/taxfinanceai |
| Pull request | [#5](https://github.com/walter-luo/taxfinanceai/pull/5) |
| Approved commit | `8351177edf272dc361ee7e65d16ad5a58938be7c` |
| Design | `docs/TFAI_FSD_MVP_0.3_Candidate.md` (0.3 candidate, revision 3) with RTM 0.3, TEST 0.3, Backlog 0.3, DCR and manifest |
| Manifest SHA-256 | `0f90e703f0df7f3adbc8ff418c52940fd6846fb3171a16e1e39ea48c32cf9fa1` (`docs/design/TFAI_FD_0.3_Manifest.md` at the approved commit) |
| Independent review | TFAI-MVP-REV-CHATGPT-002 → -005; [REV-CHATGPT-005](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076740525): APPROVE_WITH_CONDITIONS, positive FSD-G0 recommendation for this exact head |
| Builder | Claude (TFAI-MVP-REV-CLAUDE-004 and DCR §1–§9) |

A different commit, or any later change to these documents, is not covered by this approval and requires a delta review.

## Conditions carried into implementation and acceptance

These are acceptance requirements from REV-CHATGPT-005, not a new design gate:

1. B-07: validate each mapping's declared complete-entry identity against the real ledger export semantics; fail closed on conflicting identity; no false MATCH.
2. B-19: source-backed coverage must evidence complete relevant ledger entries, not just a period label; group/key ambiguity makes the posting search unevaluable; Owner release dispositions are validated against company, proposal/version, current restore context and evidence, are never reused when stale or conflicting, and never override an evaluable positive finding; T11-15…T11-17 plus stale/foreign/conflicting-evidence negatives before acceptance.
3. I-13 applies to exits from `APPROVED_PENDING_POSTING`; consumption is distinct from supersession; expiry boundary and maintenance mode enforced under the writer lock.
4. Alpha exit: all 124 ALPHA-phase P0 assertions PASS on one exact commit; MVP: all mandatory P0/P1 PASS on one exact commit with independent evidence.

## Status after this decision

| Item | Status |
|---|---|
| FSD-G0 (MVP 0.2) | APPROVED for `8351177` |
| Implementation of B-04 onward | Not authorized by this record (see TFAI-DEC-MVP-DEV-06B) |
| QA-S01-001…010 | OPEN; QA-S01-002 open pending independent retrieval of private source companions |
| CP-02 (Sprint 01) | Interim; not complete |
| CP-03 | NOT_EXECUTED |
| CP-06 | NOT_ACCEPTED |
| Merge of PR #3 / PR #5 | Product Owner delegated the timing to Claude; integration of design baselines into `main` per DEVOPS. Integration is not acceptance. |

No production data, deployment, public release, paid service or additional cost follows from this decision.
