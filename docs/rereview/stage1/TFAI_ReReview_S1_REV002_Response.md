# REVIEW-RESPONSE TFAI-RR-S1-REV-002

| Field | Value |
|---|---|
| Responds to | REVIEW-RECORD TFAI-RR-S1-REV-002 (PR #16 comment 7625295461), stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-002.md` |
| Prepared by | Claude (builder) |
| Reviewed commit of REV-002 | `a2f89b24bfc398943b81fc7dcf977d58a71d8000` |
| Correcting commit | The commit that adds this file (named in the PR comment) |
| Status of every change | PROPOSED. No finding is closed by the builder; closure is the reviewer's (next record TFAI-RR-S1-REV-003) |

All 11 findings are accepted. None is disputed.

| Finding | Severity | Disposition | Where |
|---|---|---|---|
| S1R2-01 Retained requirements with gaps in R0 | BLOCKING | Fixed. New register column Delivery_Release replaces Release_Priority. Every row whose v0.1 delivery is partial, simplified or different has its gap scheduled (R1 22, R2 10, R4 8, R5 conditional 2; full list in Roadmap §6). R0 now holds only FULL, PROHIBITION_HOLDS or FULL_AS_REVISED rows (101); the 7 FULL_AS_REVISED rows carry a written rationale in Full_As_Revised_Rationale (SET-002, LED-001, UI-004, NFR-003, NFR-008, NFR-010, TAX-013). Automated check: no R0 row has another delivery class | Register; Roadmap §2 R0, §3, §6 |
| S1R2-02 AI-host handoff and provider authorization | BLOCKING | Fixed. New R1 requirements AI-029 durable task record, AI-030 write fencing (expected-version compare-and-set, stale and late results rejected), AI-031 unresolved-operation quarantine, AI-032 provider and data-category authorization on the actual host path (distinct OAuth client per host). AI-012, AI-013, AI-018, AI-021…AI-024 are delivered in R1 through these; only their server-side runtime part is conditional (column Deferred_or_Conditional_Part). Tests: competing host, late result, changed source, unauthorized provider, ambiguous outcome. Runtime stays frozen | BRS C19, §2.4, §8.2; Register; Roadmap R1.1a; Upgrade Proposal §4 |
| S1R2-03 LED-004 exception is not a resolved decision | BLOCKING | Fixed. BRS §8.1 is now a proposal only; new open decision OQ-03 (narrow policy distinguishing book AJEs from tax-only differences). CPA_ONLY_BY_DESIGN is unavailable until OQ-03 is decided; if approved it needs CPA evidence, a version-bound authorized approval and a bridge line, and can never show VERIFIED_POSTED. Acceptance criterion blocks unapproved use | BRS §8.1, §9; Register LED-004 |
| S1R2-04 Deferred, conditional and successor structure | MAJOR | Fixed. Child rows SET-001.D (U11) and SET-012.D (Company User), Scope DEFERRED. New columns Deferred_or_Conditional_Part, Successor_IDs, Milestones, Text_Change. Text changes counted apart from delivery (51 rows with Text_Change = YES; 10 stay in R0). BRS §8.2 corrected: CORE-011 and UI-001 ENHANCED; UI-008 and AI-019 RETAINED | Register; BRS §0.2, §2.3, §2.4, §8.2; Roadmap §3 |
| S1R2-05 Acceptance criteria family-level | MAJOR | Fixed. Every row has a requirement-specific criterion derived from its own text, with a negative case where the text states a prohibition; specific criteria for CORE-007, GATE-004, SKL-002, LED-004, OFC-012, EML-001, EML-008, EML-009, FA-009, CLS-003, SET-013, GATE-006, OPS-003, YIN-004, INT-001, CORE-011, UI-001 and all new rows. New `TFAI_Acceptance_Scenario_Inventory.csv` for AT-001…AT-052 (generic titles, historical MVP treatment, target release and milestones, oracle type, fixture note, separate builder/independent/acceptance status). Scenario references in the criteria are pointers, not the criterion | Register; AT inventory; BRS §7; RTM |
| S1R2-06 Yearly-Intake R1 overpromises | MAJOR | Fixed. R1 boundary stated (custody, coverage, supported extraction, ledger and bank loop, historical returns as reference records without recomputation, INCOMPLETE_CAPABILITY_NOT_DELIVERED for undelivered domains). Email as Inbox files until R2 (INT-016). YIN-004 split R1/R4; YIN-006 limited to delivered capabilities; new YIN-008 domain milestones R2–R4. INT-001: a format is supported only after a passing test | BRS §3.2, C04; Register YIN-001, YIN-004, YIN-006, YIN-008, INT-001, INT-016; Roadmap R1 exit criteria |
| S1R2-07 Recovery and release control outcomes | MAJOR | Fixed. OPS-003 expanded (RPO/RTO proposed 24 h / 2 business days for Stage 2, backup custody and retention, isolated quarantined restore, no external side effects, counts, hashes, lineage, tenant isolation, approval validity, duplicate-free replay; REQUIRED_NOT_YET_EXECUTED until run). New OPS-007 automated release record and OPS-008 STOP/BLOCKED. NFR-006 keeps the Owner-approved backup policy. Rollback gate in Roadmap §2.1. NFR-013 no-disposal rule in R1, retention classes R4. "Now proven" wording corrected | BRS §6; Register; Roadmap §2.1; Upgrade Proposal §4 |
| S1R2-08 Directive contracts | MAJOR | Fixed. OFC-012 carries the Owner's words and, separately labelled, the full REV-001 §22 reviewer test list. EML-009 binds recipients, text, attachment hashes and authority; UNKNOWN never resent. FA-009 ownership, transfer method, original cost, book classification. CLS-003 includes financial statements draft, investment workpapers and information-return drafts as applicable through TAX-023. PAY-013 draft is never permission to pay, remit or file | Register; BRS C06, C12, C14 |
| S1R2-09 Non-AI management | MAJOR | Fixed. CORE-011 restores "viewing and management". New UI-012 minimum non-AI management set (R1) and UI-013 responsive web, PWA optional (R1). No new Owner decision needed | BRS §3.3, §4, C22; Register; Roadmap R1.4 |
| S1R2-10 Granular status | MAJOR | Fixed. Status split into Delivered_In_v0.1, Builder_Execution_Evidence (per-requirement assertion counts from the release-derived RTM of run 20261205T024244Z-a60656 at tested commit 61697a8), Independent_Static_Review, Independent_Test_Execution, Deployment (release commit 554159c), Acceptance. TESTED definition corrected. Hash matches labelled "registered, recomputed by the builder" | BRS §0.2, §0.3; Register; RTM |
| S1R2-11 Responsibility, gates, wording | MINOR | Fixed. ERM: GitHub read demonstrated; records posted under the Owner's account, so the reviewer is identified by record ID and content. Common exit gates and R5 exit criteria added. Capability map regenerated from the new columns and labelled as builder classifications | ERM §3, §4; Roadmap §2.1, R5; Capability Map §1 |

## Owner clarifications (REV-002 §4)

Recorded as Owner directives, separate from the findings, in the Owner Directive Register §3.5:
- **OD-025** CPA written authorization: resolves OQ-02. SET-013 and GATE-006 revised: CPA approves only within a recorded, in-force CPA_ENGAGEMENT basis (source reference, scope, effective and expiry dates, restrictions, revocation); TaxFinanceAI records the Inbox copy and never creates, issues or signs the authorization.
- **OD-026** Delegated connector reading: EML-001, EML-008 and EML-011 revised: the provider's supported, consented connector on delegated authority; application-side folder filtering and fail-closed where the grant cannot be limited; read authorization never authorizes sending.

The reviewer's implementation guidance in §4 is applied as reviewer advice in the proposed texts and is not recorded as a directive.

## OD-024 delta

Commit `48a4f75` (OD-024, EML-011…EML-013) was outside REV-002's review. It is part of this revision and is in the scope of REV-003.

## Numbers in this revision

386 register rows: 330 original, 54 new, 2 deferred child rows. Delivery_Release: R0 101, R1 113, R2 89, R3 16, R4 27, R5 28, ONGOING 10, DEFERRED 2. AT inventory targets: R0 3, R1 15, R2 15, R3 5, R4 11, R5 3.
