# TFAI-FD-DCR-003 — Design Change Record, FSD MVP 0.2 → 0.3

| Field | Value |
|---|---|
| Author | Claude (designer and builder). Not independently reviewed. |
| Date | 2026-11-26 (America/Toronto) |
| Authority | Owner instruction "Architecture Review Closure and Functional Design" (2026-11-26): focused delta review, functional analysis and design only. No implementation, test execution, CI, merge, cost or acceptance. |
| Inputs | main `e7a486a`; PR #3 head `f32ba14` (BRS `18c84e4c…41ce`, Architecture `b68bc8fd…1876`, baseline record v1.1); `qa/sprint-01` `e1bc245` (checkpoint blob `48228ab6…`, findings CSV blob `bdf2af06…`); `dev/sprint-01` `73f9f48`; FSD 0.2 `fa78deed…8de3`; RTM 0.2 `3bf010e1…952b`; TEST 0.2 `cfca4254…8cc9d`; TFAI-MVP-REV-CHATGPT-001; TFAI-MVP-REV-CLAUDE-003/004; TFAI-DEC-MVP-DEV-06A; TFAI-DEC-DEVOPS-001/002. |

## 1. Phase A result (PR #3)

TFAI-MVP-REV-CLAUDE-004 (`docs/reviews/`; posted on PR #3 as review 6074708813 against `f32ba14`): C-1, C-2 and N-4 closed; BRS and Architecture hashes unchanged; reviewed head merges cleanly onto current main; advisory APPROVE; no material blocker. Per the Owner's automatic-continuation rule, design proceeded without a further Owner checkpoint.

## 2. What changed

| Area | 0.2 | 0.3 | Source |
|---|---|---|---|
| Structure | FC tables plus §3A | Consolidated: functional analysis (§2), data design (§3), state machines (§4), role matrix (§5), contracts (§6), interfaces (§7), UI (§8), exceptions/recovery (§9), tests/evidence (§10), traceability (§11), constraints (§12), backlog summary (§13), finding disposition (§14) | Owner instruction §5 |
| Status vocabulary | "implemented in Sprint 01" prose | Per-FC status IMPL / IMPL+CORR / PROPOSED / DEFERRED; builder vs independent evidence separated | Owner instruction; DEVOPS §Acceptance |
| Modules | implicit | 12 modules with ownership and dependency rules (no cycles; readback evaluated by `proposals`) | functional analysis |
| Data model | entity list | Full logical catalogue: keys, composite company FKs, constraints, RLS classes, runtime grants, immutability classes; integrity invariants I-01…I-12 | Architecture refinements; F-03, F-07 |
| Money | NUMERIC(18,2) + exponent check | Integer minor units + `currency` reference table (exponent) | design decision DD-01 |
| Proposal lifecycle | edit → `PROPOSED` but T05-03 expected `PENDING_APPROVAL`; instructions needed designation only | Canonical edit path `PROPOSED→VALIDATED→PENDING_APPROVAL`; approval reruns validation; late HIGH/CRITICAL exception supersedes confirmation; actionable instructions vs DRAFT preview; row lock + CAS; DB transition trigger and confirmation uniqueness | **F-03** |
| Readback | "1 row and as_of ≥ attestation" | Full predicate: designation, external key, entry date, currency, line multiset (or invoice fields); NO_MATCH/STALE/UNSUPPORTED/DUPLICATE/MISMATCH/MATCH; freshness rule (as_of and upload after event; no re-uploaded bytes); key uniqueness across proposals | **F-04** |
| AI runs | provider allowlist; epoch | Category allowlist; run bound to actor, Skill hash, policy version, epochs; full recheck at result write; 5-minute lease with stale-run recovery and no automatic retry; T09-03/T09-04 P0 | **F-05** |
| Backup/restore | pg_dump + files; quarantine freezes everything | Maintenance window as consistency boundary; age authenticated encryption; quarantine allowlist (evidence import, readback, release); per-company release with fresh snapshot; possible-unrecorded-posting check | **F-06** |
| Source / delivery identity | T02-09 denied all UPDATE | Immutable content columns + guarded state columns (column grants + transition trigger); invoice-of-record identity unique per (company, designation, invoice number); evidence attestation from DELIVERY_UNVERIFIED | **F-07** |
| Traceability | — | RTM 0.3: +18 rows (F-03…F-08, N-1, N-2, QA-S01-001…010); Implementation_Status and Backlog_Ref columns; explicit-only linking; mapping levels unchanged | **F-08** |
| RLS conformance | not documented | Table mapping Architecture bullet 2 to implementation and evidence | **N-2** |
| Stack constraints | "3.12 or 3.13", "age or GPG", "pins at DEV-G0" | Approved ARCH-MVP stack; lock-file pins; age only | **N-1** |
| Context helper | read helpers ignore `is_active` | `tfai_ctx_user_id()` requires active account | QA-S01-006 → C-01 |
| Token responses | no cache policy | `no-store` on token-bearing responses | QA-S01-007 → C-02 |
| Runtime configuration | procedural separation | Startup guard `tfai.E003`/`tfai.E004`; split env files | QA-S01-004 → C-03 |
| Harness/evidence | — | Disposable-target guard, PID-safe cleanup, run-bound evidence contract | QA-S01-003/008/009 → C-04…C-06 |
| Trust boundary | implicit | Stated: DB trusts application-set context; static inventory test; no adversarial SQL isolation claim | QA-S01-005 → C-07 |
| Accounts | provision only | Operator deactivate/reactivate with session purge (FC-01.13) | NFR-005; gap found in analysis → C-08 |
| Settings proposals | matrix "propose only" not designed | `settings_change_request` (FC-01.15) | BRS authority matrix |
| UI | 12 screen rows | Principles, navigation, 14 screens (UI.01–UI.12 numbering kept; UI.13 home, UI.14 token page) | M-10 |
| Exceptions | codes scattered | Request error catalogue with HTTP mapping; exception register catalogue with risk, blocking effect and resolver; recovery scenarios | EXC-*, NFR-014 |
| Tests | 124 assertions | 161: 8 oracles revised, 2 priorities raised, 37 new (incl. T05-20 withdraw and T05-21 reconcile, which had no direct assertion in 0.2); level, pytest target, backlog, change and evidence columns | F-03…F-07, QA, analysis |
| Backlog | §8 table | Separate backlog file: corrections C-01…C-10, B-04…B-23, alpha/MVP exit, work-packet proposal | Owner instruction §5 |

## 3. Design decisions within approved scope (for ChatGPT review)

| ID | Decision | Alternatives considered | Why |
|---|---|---|---|
| DD-01 | Integer minor units with currency exponent table | NUMERIC with scale CHECK | Exact integer arithmetic for any exponent; simpler equality in readback |
| DD-02 | Column-level UPDATE grants + transition triggers for state columns | Separate status tables; service-only writes | Fewer tables; DB-enforced immutability and legal transitions with little code |
| DD-03 | Approval, attestation and verification gated by transition trigger requiring evidence rows in the same transaction | Service-layer checks only | Defence in depth for the highest-risk transitions; small per-table trigger |
| DD-04 | Supersession is the only mutation of a confirmation and is permitted to any member | Owner-only supersession | Supersession can only remove authority (fail-safe); edits by Users must invalidate Owner approvals |
| DD-05 | Readback date must equal the approved entry date | Date tolerance window | Deterministic; a different posting date is surfaced as MISMATCH for an explicit new version |
| DD-06 | Readback key: ledger entry ID or `TFAI-<id>-v<n>` reference placed in the ledger memo | Fuzzy matching | Supports ledgers whose exports lack entry IDs, without heuristics |
| DD-07 | Run lease detected lazily on next access | Background reaper | No background workers in the MVP |
| DD-08 | Maintenance window for backup | Filesystem snapshot tooling | Portable; no extra infrastructure; pg_dump is consistent for the DB and the window freezes blobs |
| DD-09 | Readback may reach VERIFIED_POSTED during quarantine | Freeze all transitions | Verification is evidence-driven and has no external effect; release needs current evidence anyway |
| DD-10 | Exports streamed, never stored | Stored export files with links | No stale export URLs after membership removal (T12-04) |
| DD-11 | Adapter receives an opaque per-run company token, not the company UUID | Send UUID | Minimizes identifiers sent to providers (AI-027) |
| DD-12 | UI.01–UI.12 numbering preserved | Renumber | Keeps RTM/TEST references valid |
| DD-13 | `MANUAL` provider kept as P2 stretch | Omit | Architecture names manual AI fallback; not needed for MVP-08/09 |

None of these changes BRS-MVP 0.2 or Architecture MVP 0.2. No new role, approval level, service, worker or infrastructure is introduced.

## 4. Unchanged

BRS, Architecture, baseline record, governance files, application code, migrations, SQL, executable tests, evidence files, `tools/`, `README.md`, FSD/RTM/TEST 0.2 and 0.1 (kept as predecessors), the F-01/F-02 correction contract. Builder test results are carried without modification; no row with a builder PASS had its stimulus, oracle or priority changed (asserted by the derivation script).

## 5. Verification performed (documentary; no product tests)

- Derivation script `docs/design/derivation/build_rtm_test_0_3.py` regenerates TEST/RTM 0.3 deterministically and checks: unique IDs; builder evidence unchanged; every FC reference in TEST and RTM resolves to an FC defined in the FSD (95 FC/UI IDs parsed); every test cited by the FSD exists; every new test is cited by the FSD; every new requirement link exists in the RTM and is in MVP scope (not DEFER/SPLIT.C); every RTM test reference resolves.
- `git diff --name-only e7a486a..HEAD` on the design branch lists only files under `docs/` (see the PR description).
- SHA-256 of every output is recorded in `TFAI_FD_0.3_Manifest.md`.

## 6. Open items and limitations

- All F-03…F-07 corrections are **designs**; implementation and tests are NOT_STARTED. F-01/F-02 remain pending independent review.
- All QA-S01 findings remain **OPEN**; corrections C-01…C-08 are designed, not implemented.
- The 149 group-only RTM rows remain group-only.
- Exact HTTP route paths for B-04+ are indicative and may be refined at implementation without changing FC contracts.
- The Ontario checklist content (official URLs and retrieval dates) must be researched and dated when B-14 is implemented; no tax content is asserted here.
