# TFAI-FD-DCR-003 — Design Change Record, FSD MVP 0.2 → 0.3

| Field | Value |
|---|---|
| Author | Claude (designer and builder). Not independently reviewed. |
| Date | 2026-11-26 (America/Toronto) |
| Authority | Owner instruction "Architecture Review Closure and Functional Design" (2026-11-26): focused delta review, functional analysis and design only. No implementation, test execution, CI, merge, cost or acceptance. |
| Inputs | main `e7a486a`; PR #3 head `f32ba14` (BRS `18c84e4c…41ce`, Architecture `b68bc8fd…1876`, baseline record v1.1); `qa/sprint-01` `e1bc245` (checkpoint blob `48228ab6…`, findings CSV blob `bdf2af06…`); `dev/sprint-01` `73f9f48`; FSD 0.2 `fa78deed…8de3`; RTM 0.2 `3bf010e1…952b`; TEST 0.2 `cfca4254…8cc9d`; TFAI-MVP-REV-CHATGPT-001; TFAI-MVP-REV-CLAUDE-003/004; TFAI-DEC-MVP-DEV-06A; TFAI-DEC-DEVOPS-001/002; revision 1: TFAI-MVP-REV-CHATGPT-002 (PR #5 review 6075316877); revision 2: TFAI-MVP-REV-CHATGPT-003 (review 6076358894); revision 3: TFAI-MVP-REV-CHATGPT-004 (review 6076497270). |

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
| DD-04 | Supersession is the only mutation of a confirmation; any member's action may trigger it, but **only** through `proposals.validity.invalidate` (validity event + status change in one transaction, deferred invariant I-13) — revised in rev 1 (FD03-01) | Owner-only supersession | Supersession can only remove authority (fail-safe); edits by Users must invalidate Owner approvals; atomicity prevents a superseded-but-still-approved state |
| DD-05 | Readback date must equal the approved entry date | Date tolerance window | Deterministic; a different posting date is surfaced as MISMATCH for an explicit new version |
| DD-06 | Readback key: ledger entry ID or `TFAI-<id>-v<n>` reference placed in the ledger memo | Fuzzy matching | Supports ledgers whose exports lack entry IDs, without heuristics |
| DD-07 | Run lease detected lazily on next access | Background reaper | No background workers in the MVP |
| DD-08 | Maintenance mode plus a transaction-level advisory lock (shared for every writer, exclusive for the backup) as the consistency boundary — revised in rev 1 (FD03-04) | Filesystem snapshot tooling; stopping the web process | Portable; no extra infrastructure; drains in-flight web, CLI and AI-result writers, which maintenance alone did not |
| DD-09 | Readback may reach VERIFIED_POSTED during quarantine | Freeze all transitions | Verification is evidence-driven and has no external effect; release needs current evidence anyway |
| DD-10 | Exports streamed, never stored | Stored export files with links | No stale export URLs after membership removal (T12-04) |
| DD-11 | Adapter receives an opaque per-run company token, not the company UUID | Send UUID | Minimizes identifiers sent to providers (AI-027) |
| DD-12 | UI.01–UI.12 numbering preserved | Renumber | Keeps RTM/TEST references valid |
| DD-13 | `MANUAL` provider kept as P2 stretch | Omit | Architecture names manual AI fallback; not needed for MVP-08/09 |

None of these changes BRS-MVP 0.2 or Architecture MVP 0.2. No new role, approval level, service, worker or infrastructure is introduced.

## 4. Unchanged

BRS, Architecture, baseline record, governance files, application code, migrations, SQL, executable tests, evidence files, `tools/`, `README.md`, FSD/RTM/TEST 0.2 and 0.1 (kept as predecessors), the F-01/F-02 correction contract. Builder test results are carried without modification; no row with a builder PASS had its stimulus, oracle or priority changed (asserted by the derivation script).

## 5. Verification performed (documentary; no product tests)

- Derivation script `docs/design/derivation/build_rtm_test_0_3.py` regenerates TEST/RTM 0.3 deterministically and checks: unique IDs; builder evidence unchanged; every FC reference in TEST and RTM resolves to an FC defined in the FSD (97 FC/UI IDs parsed after revision 1); every test cited by the FSD exists; every new test is cited by the FSD; every new requirement link exists in the RTM and is in MVP scope (not DEFER/SPLIT.C); every RTM test reference resolves.
- `git diff --name-only e7a486a..HEAD` on the design branch lists only files under `docs/` (see the PR description).
- SHA-256 of every output is recorded in `TFAI_FD_0.3_Manifest.md`.

## 6. Open items and limitations

- All F-03…F-07 corrections are **designs**; implementation and tests are NOT_STARTED. F-01/F-02 remain pending independent review.
- All QA-S01 findings remain **OPEN**; corrections C-01…C-08 are designed, not implemented.
- The 149 group-only RTM rows remain group-only.
- Exact HTTP route paths for B-04+ are indicative and may be refined at implementation without changing FC contracts.
- The Ontario checklist content (official URLs and retrieval dates) must be researched and dated when B-14 is implemented; no tax content is asserted here.

## 7. Revision 1 — corrections for TFAI-MVP-REV-CHATGPT-002

Review: [6075316877](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6075316877) on head `205d528721e99f5e56560bb384ded4f491466432`, verdict CORRECTIONS_REQUIRED (advisory). Corrections are made on the same PR, as the review recommends. Design only: no application code, executable product tests, evidence, governance, BRS or Architecture changed.

| Finding | Correction | FSD | Tests |
|---|---|---|---|
| FD03-01 Major | `proposals.validity.invalidate` is the only supersession path: `validity_event` + set-once supersession + status change in one transaction; deferred invariant I-13 at COMMIT; triggering paths lock company → proposals in id order; role change and account deactivation invalidate; use-time recheck of the confirmer's role and account; ADJUSTMENT linked by `adjusts_proposal_id`, exempt from the per-event index, one open per adjusted proposal | §3.2, I-13, §4.6 rules 5–8, FC-01.07, 01.13, 05.01, 05.06, 05.07, 05.09, §7.3, §7.4 | T05-22…T05-25 |
| FD03-02 Major | Mapping-declared entry group column; without it a multi-row key is UNSUPPORTED; whole-token `TFAI-<UUID>-v<n>` reference; canonicalization rules; `ledger_identity` for key and invoice uniqueness across re-designation; designation change refused while postings are pending; no fuzzy or date tolerance; errors corrected by ADJUSTMENT | §3.2, I-07, FC-01.11, 04.02, 04.03 | T04-23…T04-25 |
| FD03-03 Major | `task.current_run_id`; lease checked at result write; maintenance/quarantine and actor/policy/category rechecked; budget reserved atomically at start with failed and abandoned calls counted; switch terminalizes the running run before epoch + 1; no automatic retry | §3.2 `task`, I-09, §4.9, FC-08.06, 08.08, 08.09, 08.11 | T09-17…T09-20 |
| FD03-04 Major | Backup lock I-14 drains in-flight web, CLI and AI-result writers (blob files written before commit); release invalidates **every** pre-restore approval including flagged proposals; `POSSIBLE_UNRECORDED_POSTING` blocks re-approval until resolved with evidence; no inferred attestation | I-14, §4.10, §4.11, FC-10.01, 10.05, 10.10, §9.2 | T11-11 (revised), T11-13, T11-14 |
| FD03-05 Major | Append-only `delivery_comparison`; corrected artifacts allowed until a delivery exists; delivery created atomically with its MATCH; invoice of record keyed on `ledger_identity`; RECONCILED invoices accepted | §3.2, §4.7, FC-06.01, 06.02 | T04-21 (revised), T04-26, T04-27 |
| FD03-06 Major | C-04: marker **and** prefix, no override flag, no ALTER of existing roles; C-03: guard invoked explicitly in `wsgi.py` and `runserver` | FC-10.09, FC-10.11; backlog C-03, C-04 | T12-09 (revised), T12-12 |
| FD03-07 Major | Last-Owner rule counts only active-account Owners (backstop, membership function, deactivation); deactivation atomic with confirmation invalidation through `tfai_op_set_account_active`; reactivation restores nothing | §3.4 C-01, I-02, §4.3, FC-01.07, 01.13 | T01-27 (revised), T01-29 |
| FD03-08 Major | C-07 verification set = static inventory T01-26 + runtime negative sweep T01-30 + existing isolation tests, independently executed on official PG17; no adversarial-SQL claim | §3.4 C-07; backlog C-07 | T01-30 |
| FD03-09 Major | `Phase` column (ALPHA / MVP / SUPERSEDED); T09-04 split into .1 (run, B-10) and .2 (switch, B-17); T01-02.2 kept as builder evidence and superseded by .3/.4/.5 through UI routes; T12-09/10 → FC-10.11, T12-11 → FC-10.12; alpha exit = every ALPHA-phase P0 assertion PASS on one commit; no priority demoted | §10.1, §10.5; backlog §3 | — |
| FD03-10 Minor | Currency table versioned and changed only by migration; ±10^15 minor-unit bound on stored amounts and sums; same-currency arithmetic only; unsupported currency rejected | §3.1, I-15, FC-03.02 | T03-13 |

Answers to Q1–Q10 were all ACCEPT or ACCEPT_WITH_CHANGE; each required change is in the table above. F-03…F-07 stay OPEN until the focused delta review confirms the redesign and the slices are implemented and independently tested. All QA-S01 findings stay OPEN.

Counts after revision 1: TEST 184 assertions (P0 121 / P1 62 / P2 1; ALPHA-phase P0 117), builder PASS 23 / BLOCKED 5 unchanged; RTM 415 rows (+10 review-finding rows); mapping levels unchanged.

## 8. Revision 2 — narrow corrections for TFAI-MVP-REV-CHATGPT-003

Review: [6076358894](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076358894) on head `529d0696276da703421206fc31a0752ee428da46`: FD03-05, -06, -07, -08 and -10 RESOLVED; FD03-01, -02, -03, -04 and -09 PARTIALLY_RESOLVED with remaining items D1–D5. Only D1–D5 are corrected; resolved findings are not reopened except where a shared contract had to be aligned (I-04/I-13 also underpin FD03-07).

| Item | Correction | FSD | Tests |
|---|---|---|---|
| D1 (FD03-01/04) | APPROVE confirmations are **actionable** (unconsumed, non-superseded), **consumed** (by the attestation that used them, same transaction) or **superseded** (validity event). I-04 restricts current-authority conditions to actionable confirmations; I-06 and I-13 restated so a successful attestation commits (consumption is the second legal exit from `APPROVED_PENDING_POSTING`); a new version from `APPROVED_PENDING_POSTING` goes through `invalidate` to `PROPOSED`; role, account, profile and restore events never touch consumed/REJECT confirmations or posting facts; release invalidates only actionable approvals | §3.2 `confirmation`, `validity_event`, `posting_attestation`; I-04, I-06, I-13; §4.6 rule 9; FC-05.02, 05.06, 05.07, 10.05 | T05-22 revised; T05-26, T05-27; T11-11 revised |
| D2 (FD03-02) | Entry identity: the external-key column (LEDGER_ENTRY_ID; any blank-key row → UNSUPPORTED) or a **mandatory** group column (memo reference; none declared → form UNSUPPORTED). The **complete** entry is compared, including rows without the token; NULL/blank group key → UNSUPPORTED; > 1 group → DUPLICATE; a row with another proposal's token or another key → MISMATCH | FC-04.02, 04.03 | T04-23 revised; T04-28, T04-29 |
| D3 (FD03-03) | T09-18 separates concurrency (one RUNNING, other E-RUN-ACTIVE, used = 1) from exhaustion (two accepted starts incl. abandoned/failed, third E-BUDGET). During maintenance a returning result is discarded with **no write of any kind**; the run is resolved ABANDONED by 08.11 afterwards. Strict lease boundary; terminal run states immutable | §4.9, FC-08.08, 08.11, 10.10 | T09-18, T09-20 revised; T09-21 |
| D4 (FD03-04) | Release needs **usable** evidence: fresh, supported form, mapping supporting key and grouping, and `period_start`/`period_end` (new snapshot fields) covering the earliest pending entry date and the backup date through restore; otherwise `E-RELEASE-EVIDENCE`. Order: readback, flag candidates (UNSUPPORTED check → refuse), then invalidate actionable approvals | `ledger_snapshot`; FC-10.05; §4.11; §9.1 | T11-15 |
| D5 (FD03-09) | New alpha item **B-11A** (minimum maintenance mode, writer guard and shared backup lock); T05-18 and T09-20 depend on it. Quarantine cases removed from ALPHA-phase T05-14/T05-18 into MVP-phase **T05-28** (B-19). C-08 dependency declared for T05-24/T05-27; budget reservation (FC-08.10) assigned to B-10, preservation to B-17 | backlog §3, §5; FSD §10.5, §13 | T05-14, T05-18 revised; T05-28 |

Counts after revision 2: TEST 191 assertions (P0 127 / P1 63 / P2 1; ALPHA-phase P0 122; MVP-phase P0 4: T01-02.5, T05-28, T09-04.2, T09-19); builder PASS 23 / BLOCKED 5 unchanged; RTM 420 rows (+5 rows D1–D5; FD03 rows carry the REV-003 dispositions). F-03…F-06 remain OPEN pending delta review; F-07 design-resolved per REV-003; all QA-S01 findings OPEN for implementation and independent retest.

## 9. Revision 3 — narrow corrections for TFAI-MVP-REV-CHATGPT-004

Review: [6076497270](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076497270) on head `b250b57579f842de57e9a2bfbcfba0fa2226c40f`: D1, D3, D5 RESOLVED (FD03-01, -03, -09 design-resolved); D2 and D4 PARTIALLY_RESOLVED with remaining items D2-R and D4-R. Only those two predicates and the oracles that depend on them are corrected; the review's wording notes are aligned.

| Item | Correction | FSD | Tests |
|---|---|---|---|
| D2-R | Entry identity is **declared** by the mapping: `entry_identity ∈ {GROUP_COLUMN, EXTERNAL_KEY}` (no declaration → form UNSUPPORTED). `GROUP_COLUMN` (either readback key): any row with a NULL/blank group key makes readback UNSUPPORTED (ungrouped tokenless rows included); carrier rows in > 1 group → DUPLICATE, never combined; else the complete group is compared. `EXTERNAL_KEY` only for `LEDGER_ENTRY_ID`, asserting one key = one complete entry; blank-key row → UNSUPPORTED. Memo references require `GROUP_COLUMN` | `csv_mapping`; FC-04.02, 04.03 | T04-05 clarified (GROUP_COLUMN); T04-30, T04-31 |
| D4-R | Coverage must be source-backed: `ledger_snapshot.coverage_basis` ∈ {EXPORT_HEADER, EVIDENCE_SOURCE} (DECLARED never suffices). Release checks are per proposal: readback for `POSTED_PENDING_VERIFICATION` (evaluable unless UNSUPPORTED) and a reference-token posting search for `APPROVED_PENDING_POSTING` (evaluable only if the mapping has a memo/reference column). Any unevaluable check refuses release unless the Owner records, while quarantined, an evidence-backed `release_disposition` (POSTED_EXTERNALLY flags; NOT_POSTED does not); inability to search is never absence; no inferred attestation or verification. Flag-before-invalidate and historical approvals preserved | `ledger_snapshot`, `release_disposition`; FC-10.05; §4.11; §9.1 | T11-15 revised (DECLARED coverage); T11-16, T11-17 |
| Wording | §4.6 rule 5 and I-13 name consumption and standalone `validity_event` rejection; FC-08.11 uses `now ≥ lease_expires_at`, consistent with 08.08 | §3.5, §4.6, FC-08.11 | T05-22 (unchanged), T09-21 |

Counts after revision 3: TEST 195 assertions (P0 129 / P1 65 / P2 1; ALPHA-phase P0 124; MVP-phase P0 4); builder PASS 23 / BLOCKED 5 unchanged; RTM 422 rows (+D2-R, D4-R; FD03 and D rows carry the REV-004 dispositions). F-03 and F-05 design-resolved per REV-004 via FD03-01/03; F-04 and F-06 pending D2-R/D4-R; all QA-S01 findings OPEN for implementation and independent retest.

