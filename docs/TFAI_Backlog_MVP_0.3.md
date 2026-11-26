# TFAI-MVP Implementation Backlog 0.3 (Candidate)

| Field | Value |
|---|---|
| Companion of | TFAI-FSD-MVP 0.3 candidate (`docs/TFAI_FSD_MVP_0.3_Candidate.md`) |
| Date | 2026-11-26 (America/Toronto) |
| Status | PROPOSED, revision 3 (corrections per TFAI-MVP-REV-CHATGPT-002, -003 and -004). Prioritization only. **No item below is authorized for implementation by this document.** DEV-06A authorizes B-01…B-03 only. |
| Planning targets | 5-working-day runnable alpha and 10-working-day limited MVP are planning objectives, not delivery commitments. Review checkpoints (CP-02, CP-03, CP-05, CP-06) are outside the builder's working days. |

## 1. Current position

| Item | Status |
|---|---|
| B-01 scaffold, B-02 tenant isolation, B-03 company/membership | Implemented and tested by the builder (23 PASS, 5 BLOCKED); integrated into main via PR #1 (Owner disposition TFAI-DEC-DEVOPS-002); **not accepted**; CP-02 interim with 10 open findings; CP-03 NOT_EXECUTED |
| Functional design | FSD 0.3 candidate covers B-04…B-22 at contract level; FSD-G0 NOT_APPROVED |
| B-04 onward | NOT_STARTED; not authorized |

## 2. Sprint 01 corrections (within the DEV-06A B-01…B-03 scope)

These correct implemented B-01…B-03 functions or their test/evidence harness. They become eligible when CP-02 is completed and the Owner triggers CP-04 for the exact `dev/sprint-01` head; independent retest (CP-05) follows. No new module is involved.

| ID | Pri | Finding | Correction (design reference) | Tests | Effort |
|---|---|---|---|---|---|
| C-01 | P0 | QA-S01-006; FD03-07 | `tfai_ctx_user_id()` returns NULL unless `auth_user.is_active`; last-Owner backstop and `tfai_change_membership` count only Owners with an active account (FSD §3.4, I-02) — migrations replacing the helper and backstop; regression of the full T01 suite | T01-24, T01-29; rerun T01-* | S |
| C-02 | P1 | QA-S01-007 | `Cache-Control: no-store`, `Pragma: no-cache` on token-bearing responses; confirm no token in URLs/logs (FSD §7.1, FC-01.04/06) | T01-25 | XS |
| C-03 | P0 | QA-S01-004, OUT-09; FD03-06 | Split `.env.app` / `.env.operator`; Compose operator one-off service without published ports; guard `tfai.E003` (operator variables in web process) and `tfai.E004` (privileged runtime role) **invoked explicitly** in `wsgi.py` at application load and in `runserver`, not left to automatic management-command checks (FC-10.09) | T12-07, T12-08, T12-12 | S |
| C-04 | P0 | QA-S01-003; FD03-06 | Test runner and DB bootstrap act only when the cluster carries the disposable marker **and** the database is named `tfai_test_*`, both checked before any DROP/CREATE/ALTER; the test harness has **no** adopt or override flag; the install bootstrap never ALTERs an existing role and accepts a pre-existing role only if its attributes already equal the contract (FC-10.11) | T12-09 | S |
| C-05 | P1 | QA-S01-008 | Smoke cleanup terminates only the validated PID it started (FSD §10.3) | T12-10 | XS |
| C-06 | P0 | QA-S01-009 | Evidence runner: run-specific output directory, embedded run ID, commit + clean-tree + measured server/package versions; derivation refuses stale/missing/failed inputs; no hard-coded PostgreSQL version (FSD §10.3) | T12-11 | S |
| C-07 | P0 | QA-S01-005; FD03-08 | Static inventory test of tenant-context writes and untrusted SQL construction **plus** the runtime negative sweep of every tenant route (forged IDs, non-member, revoked, inactive account, missing/malformed context, reused connection, bound SQL), re-run as each slice adds routes; acceptance needs independent PG17 execution (C-09). Trust boundary stated in FSD §3.4 | T01-26, T01-30 | S |
| C-08 | P1 | FD03-01, FD03-07 (FSD FC-01.13; NFR-005) | `tfai_account --deactivate/--reactivate` through `tfai_op_set_account_active`: refuses to leave an ACTIVE company without an active-account Owner; invalidates the user's confirmations atomically; CLI purges sessions; OPERATOR audit; reactivation restores nothing. Depends on B-06 for the confirmation cascade (before B-06 there are no confirmations) | T01-27, T01-29, T05-24 | S |
| C-09 | P0 (acceptance) | QA-S01-010, OUT-01, OUT-02 | Independent reproduction on an official PostgreSQL 17 build and the Compose path; pin image digests. **ChatGPT/CP-03 task, not a builder task**; requires Owner selection of the execution environment | T12-01.1, T12-01.2, full suite | — |
| C-10 | P2 | — | Point `README.md` design/test references at the 0.3 candidates when this design is integrated (deliberately not changed in the design PR) | — | XS |

QA-S01-001 (merge before acceptance) is governance only and was dispositioned by TFAI-DEC-DEVOPS-002; QA-S01-002 (governing sources) is addressed by PR #3 and closes only on ChatGPT confirmation.

## 3. Feature backlog (contingent on separate authorization; P0 first)

| # | Pri | Item | FC | Prerequisite findings | Depends on | Key tests | Plan day |
|---|---|---|---|---|---|---|---|
| B-04 | P0 | `core` library (money, canonical JSON, hashing); `sources`: blob store outside web root, source_record with immutable content and guarded state columns, identity UNIQUE/EXACT_DUPLICATE/CHANGED, extraction by type, untrusted scan, authorized download; first composite company keys | 02.01–02.05 | F-07 (source part) | C-01, C-07 | T02-01…T02-11, T01-02.3, T01-03.2, T01-06, T01-30 (rerun) | 3 |
| B-08 | P0 | `exceptions`: register, risk, Owner resolution for HIGH/CRITICAL, history view; audit append-only hardening | 09.01–09.04 | — | B-04 | T05-10, T05-13, T02-05 | 3 |
| B-05 | P0 | `banking`: accounts (masking), CSV mapping, statements with minor-unit parsing, balance check by account kind, events and dedupe suggestion/confirmation, transfers, manual match, FX guard, difference resolution | 03.01–03.03, 03.05–03.09 | — | B-04, B-08 | T03-01…T03-10, T03-12, T03-13 | 3–4 |
| B-06 | P0 | `companyconf` core (profile versions with material hash, ledger designation) and `proposals`: create, versions, validate, submit, Owner approve/reject with row lock + CAS + transition trigger + confirmation uniqueness, validity events and deferred invariant I-13 (revocation, role change, deactivation, profile, HIGH exception), use-time recheck, ADJUSTMENT path, attestation consuming the confirmation (D1), withdraw, actionable instructions vs draft preview | 01.10 (core), 01.11 (designation), 05.01–05.10 | **F-03** | B-05, B-08; B-11A for T05-18; C-08 for T05-24/T05-27 deactivation cases (D5) | T05-01…T05-08, T05-12, T05-14…T05-20, T05-22…T05-27, T04-01, T04-02, T04-15, T01-02.4, T01-07.2, T01-08.2 | 4 |
| B-07 | P0 | `ledger`: snapshot import with mapping, declared entry identity, period and coverage basis, complete entry groups and freshness; ledger identity and designation guard; `proposals.evaluate_readback` with the FC-04.03 predicate; reconcile transition | 04.01–04.04, 05.11 | **F-04** | B-06 | T04-03…T04-07, T04-16…T04-20, T04-23…T04-25, T04-28…T04-31, T05-21 | 4–5 |
| B-09 | P0 | Worklist UI: UI.01–UI.06, UI.10, UI.13 with AI disabled; responsive 390 px | UI | — | B-04…B-07 | T10-01, T10-02, T10-05 | 5 |
| B-10 | P0 | `skills` v1: shipped `TXN_CATEGORIZE_V1`, draft/activate, provider policy, MockA/MockB with payload capture, run guard (policy, categories, Skill hash, epoch), result write rechecks, current run, lease check at result write, atomic budget reservation, stale-run recovery, single-RUNNING index, paid guard | 08.01, 08.03, 08.05–08.08, 08.10 (reservation), 08.11 | **F-05** (P0 part) | B-06, B-09; B-11A for T09-20 | T08-01, T08-02, T09-03, T09-04.1, T09-07, T09-09, T09-10, T09-12…T09-18, T09-20, T09-21 | 5 |
| B-11 | P0 | Route/service/command inventory against the allowlist; outbound-network failure mock in every test session | 05.09 | — | B-04…B-10 | T05-09, T02-08, T04-14 | 5 |
| B-11A | P0 | Minimum maintenance mode (D5): instance mode `MAINTENANCE` and Operator CLI `tfai_maintenance`, refusal of mutating requests and CLI writes, discard of AI results without writes, and the shared backup lock taken by every writer (I-14). Full backup/restore stays in B-19 | 10.10 | FD03-03, FD03-04 (alpha part) | B-06, B-10 | T05-18, T09-20 | 5 |
| — | — | **Alpha exit (FD03-09):** every ALPHA-phase P0 assertion (124 in TEST 0.3) **PASS** on one commit with builder evidence per FSD §10.3; MVP-phase P0 assertions (T01-02.5, T05-28, T09-04.2, T09-19) are not alpha criteria and are not demoted; no real data; ChatGPT CP-02/CP-03 on that commit before any acceptance | — | — | — | ALPHA P0 | 5 |
| B-12 | P1 | CPA multi-company views; coverage check (GAP/OVERLAP); cross-company export isolation check | 01.08, 03.04 | — | Alpha | T03-11, T10-03 | 6 |
| B-13 | P1 | Workpapers: template catalogue, `GENERIC_DRAFT_V1` activation, source-or-assumption lines, CPA conclusion, draft export | 07.01–07.05 | — | B-12 | T06-01…T06-06 | 6 |
| B-14 | P1 | Ontario CCPC/HST checklist (computed; shipped items with official URL and retrieval date) | 07.06 | — | B-13 | T07-01…T07-06 | 6 |
| B-15 | P1 | Invoice delivery evidence: invoice-of-record identity on ledger identity, append-only comparison attempts, Owner attestations, unknown outcome, evidence append | 06.01–06.05 | **F-07** (delivery part) | B-07 | T04-08…T04-13, T04-21, T04-22, T04-26, T04-27 | 6–7 |
| B-16 | P1 | Skill v2 permission delta, activation guard, isolation and template hash checks | 08.02, 08.04 | — | B-10 | T08-03…T08-06 | 7 |
| B-17 | P1 | Task checkpoints, Owner provider switch (terminalizes the running run first), epoch, revalidation, budget preservation, outage handling | 08.09, 08.10 (preservation across switch) | F-05 (switch part) | B-16 | T09-01, T09-02, T09-04.2, T09-05, T09-06, T09-08, T09-11, T09-19 | 7 |
| B-18 | P1 | Profile version UI and stale flags; settings change proposals | 01.10, 01.15 | — | B-13 | T05-05, T10-04, T01-28 | 7 |
| B-19 | P1 | Backup drain lock (I-14) on top of B-11A maintenance mode, backup/verify (age), restore with quarantine before start, startup integrity, per-company release with usable fresh snapshot (source-backed coverage), per-proposal evaluable checks or evidence-backed release dispositions, possible-unrecorded-posting check and invalidation of actionable pre-restore approvals | 10.01–10.05, 10.10 | **F-06** | B-07, B-15 | T11-01…T11-17, T05-28 | 8 |
| B-20 | P1 | Full export (streamed, non-executable approvals, secret scan), offboarding, custody status, post-removal denial | 10.06–10.08 | — | B-19 | T12-02…T12-04, T12-06, T05-11, T01-02.5 | 8 |
| B-21 | — | ChatGPT independent code/test review (CP-02/CP-03) of the MVP candidate commit; corrections (CP-04) and retest (CP-05) | — | F-08 | B-12…B-20 | all | 9 |
| B-22 | P2 | Runbook; release record bound to commit, fixture hashes and per-assertion results | — | — | B-21 | T12-05 | 9–10 |
| B-23 | P2 (stretch) | Manual AI provider (export payload / import response) as the Architecture's manual fallback | 08.12 | F-05 guards apply | B-17 | to be specified before enablement | — |
| Stretch | — | Further workpaper templates and Skill templates (`EVIDENCE_FIELDS_V1`, `WORKPAPER_DRAFT_V1`), each with its own tests and retained domain predicates | — | — | — | — | — |

**MVP exit (limited MVP candidate):** all 12 MVP groups have every mandatory assertion (all P0 and P1 of both phases) **PASS** on one commit, with no FAIL and no unexplained BLOCKED; independent CP-03 evidence on that commit; open defects dispositioned; Owner CP-06 decision. No real-data, production or V1 claim.

## 4. Cut line if behind

B-14 may be reduced to a static list; B-13 may ship one export format; B-23 and stretch items are dropped first. Never cut a P0 assertion, any T01/T05/T11/T12 negative assertion, or the F-03…F-07 guards.

## 5. Proposed next work packets (Owner decision; not authorized here)

| Packet | Content | Rationale |
|---|---|---|
| CP-04 for Sprint 01 | C-01…C-08 on `dev/sprint-01`, after CP-02 completion | Inside the existing DEV-06A scope; removes the open P1 QA items before more code depends on them |
| DEV-06B | B-04 + B-08 (+ B-05 if a larger step is preferred) | Critical path; introduces the first composite-key tenant tables (unblocks T01-03.2, T01-06); F-07 source part designed |
| DEV-06C | B-06 + B-07 | Proposal/readback core with F-03/F-04 designs; largest financial-integrity risk, so separate review |
| DEV-06D | B-09…B-11, B-11A | Reaches the alpha exit |

## 6. Deferred (not built; preserved)

Every DEFER and SPLIT.C row in RTM 0.3 (41 requirement rows) and every original AT without an MVP mapping (32). See FSD §2.5.
