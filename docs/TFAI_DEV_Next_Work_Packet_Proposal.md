# Proposed next development work packet (for Owner decision)

PROPOSED ONLY. Not authorized. Requires ChatGPT independent review of Sprint 01 and an explicit Owner authorization record (DEV-06B or equivalent).

## Proposed packet DEV-06B: B-04 Sources and B-08 Audit/Exceptions core

| Backlog | Output | Tests | Prerequisite findings |
|---|---|---|---|
| B-04 | Sources: blob store outside web root keyed (company, sha256); `source_record` with three independent state fields; CSV/PDF/text/unsupported handling; rule-based untrusted-content scan; authorized download re-checking membership per request; first parent-child tenant tables with **composite (company_id, id) keys**. | T02-01…T02-09, T01-06, T01-02.2 (sources/files part), T01-03.2 | **F-07** (separate immutable originals from mutable status fields; narrow grants or service path) must be corrected first. |
| B-08 | Exceptions register and append-only audit hardening (audit view for Owner; resolution rules). | T05-10, T05-13, T02-05 | none beyond F-07 for source-linked exceptions |

Rationale: B-04 is the next critical-path item (Day 3 plan), introduces the first parent-child tenant tables so the composite-FK assertion can finally execute, and stays inside existing architecture. B-05 (banking) could follow in the same packet if the Owner prefers a larger step; it adds no new security mechanism but more arithmetic tests.

## Carry-over checks for the reviewer

- Re-run Sprint 01 tests on an official PostgreSQL 17 build (OUT-01).
- Review DEV-D01/DEV-D02 fixes and the as-implemented deltas D1–D9 in the correction contract §10.
- Confirm or reject: `PROPOSE_SETTINGS_CHANGE` allowed in `OWNER_PENDING` (D9); runtime read of `auth_user` (OUT-05).

## Constraints to carry forward

Synthetic data only; local Git only; CAD 0; no paid API; no external effects; stop on isolation failure or inability to run PostgreSQL tests.
