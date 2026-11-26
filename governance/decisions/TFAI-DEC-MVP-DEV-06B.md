# TFAI-DEC-MVP-DEV-06B — Sprint 01 corrections and bounded development work packet DEV-06B

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Explicit Product Owner decision in the TaxFinanceAI project conversation, 2026-11-26 10:33 America/Toronto ("3. 同意"), agreeing to the proposed next development authorization: Sprint 01 corrections C-01…C-08 inside the DEV-06A scope after CP-02, then DEV-06B with B-04 and B-08 (B-05 offered as optional, not selected). This record transcribes that decision; it is not a new approval or a cryptographic signature.
Related: TFAI-DEC-MVP-DEV-06A / 1.0; TFAI-DEC-MVP-FSD-G0-001; TFAI-DEC-DEVOPS-001/002; `docs/TFAI_Backlog_MVP_0.3.md` at `8351177edf272dc361ee7e65d16ad5a58938be7c`.

## 1. Sprint 01 corrections (within DEV-06A, B-01…B-03)

| Item | Finding | Design reference |
|---|---|---|
| C-01 | QA-S01-006, FD03-07 | FSD §3.4, I-02 |
| C-02 | QA-S01-007 | FSD §7.1, FC-01.04/06 |
| C-03 | QA-S01-004, OUT-09, FD03-06 | FC-10.09 |
| C-04 | QA-S01-003, FD03-06 | FC-10.11 |
| C-05 | QA-S01-008 | FC-10.11 |
| C-06 | QA-S01-009 | FC-10.12 |
| C-07 | QA-S01-005, FD03-08 | FSD §3.4 |
| C-08 | FC-01.13 (deactivation, last active-account Owner, session purge); the confirmation cascade part follows B-06 | FC-01.13 |

Checkpoint: these are CP-04 corrections on `dev/sprint-01`. They start once CP-02 for Sprint 01 is completed, or earlier if the Product Owner confirms that the interim CP-02 findings suffice. Independent retest is CP-05. C-09 (official PostgreSQL 17 and Compose reproduction) is an independent CP-03 task, not a builder task, and needs a separately selected execution environment.

## 2. DEV-06B work packet

| Backlog | Scope (FSD 0.3 at `8351177`) | Key assertions |
|---|---|---|
| B-04 | `core` library; `sources` (immutable blob store outside web root, guarded state columns, identity, extraction, untrusted scan, authorized download); first composite company keys | T02-01…T02-11, T01-02.3, T01-03.2, T01-06, T01-30 rerun |
| B-08 | `exceptions` register, Owner resolution of HIGH/CRITICAL, history view; audit append-only hardening | T05-10, T05-13, T02-05 |

Not included: B-05 and every later item (B-06 onward), until separately authorized.

Sequencing: C-01 and C-07 precede B-04 (backlog dependency). B-04 and B-08 begin after the corrections they depend on are implemented, or in parallel on a separate branch if no dependency is affected.

## 3. Conditions (unchanged from DEV-06A unless stated)

- Synthetic data only; no real client records, credentials or private workspace metadata in Git history.
- CAD 0 additional cost; no paid AI API calls; MockA/MockB only.
- Builder work on development branches with pull requests for independent review (DEVOPS). No merge to `main`, deployment, publication or CI dispatch without separate explicit authorization of the exact revision.
- Actual PostgreSQL 17 for RLS/DB evidence (no SQLite). Builder evidence per FSD §10.3 (run-bound, commit-bound); never fabricated; BLOCKED with reason where a later module is needed.
- Stop on tenant isolation failure, unresolved scope conflict, real-data exposure, cost requirement or inability to run the required PostgreSQL tests; report and remediate only inside this packet.
- Implementation conditions from TFAI-DEC-MVP-FSD-G0-001 apply.

## 4. Status

| Item | Status |
|---|---|
| C-01…C-08 | AUTHORIZED (CP-04), start condition in §1 |
| DEV-06B (B-04, B-08) | AUTHORIZED |
| B-05 onward | NOT_AUTHORIZED |
| Production, public release, paid services | NOT_AUTHORIZED |
