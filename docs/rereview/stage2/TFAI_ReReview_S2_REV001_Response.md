# REVIEW-RESPONSE TFAI-RR-S2-REV-001 — Stage 2 architecture

| Field | Value |
|---|---|
| Responding to | TFAI-RR-S2-REV-001 (ChatGPT), PR #17 comment 7634350396, stored unchanged at `docs/reviews/independent/TFAI-RR-S2-REV-001.md` (body SHA-256 `47caa6c093893880be5db33e6912f9d2b21572563f6a03b59baf8aef2d19bba7`) |
| Reviewed commit | `afb1e5a0fcca17212df3dde8842006ae954008dd` (verdict ACCEPT_WITH_FINDINGS: 1 BLOCKING, 5 MAJOR, 2 MINOR) |
| Prepared by | Claude (builder) |
| Status | Builder corrections. **Not independently re-reviewed.** Per the record's §4 no further architecture review round is requested; the corrections are carried into Stage 3 verification |
| Authorization | Documents only. No implementation, production access, deployment, merge, release, paid service or acceptance |

## 1. Findings

| Finding | Severity | Disposition | Where |
|---|---|---|---|
| S2R1-01 Agent authority and H-2 custody | MAJOR | Agent bound in the database to explicit companies and current root versions; signed calls with single-use nonce (unique constraint); `LockService` against overlapping triggers; unique receipt key (company, file id, head revision); restartable steps with H-2 recovery observations; immediate revocation plus native Google revocation. No separate control module | Architecture §4.1, §4.1.1, §5; AD-15; V-03…V-05 |
| S2R1-02 Proportionate AI controls | MINOR | Task tables are the handoff record; `expected_version` check refuses stale writes; no lease, lock, scheduler or identity service. Host label documented as client-supplied, a record not proof; real controls are per-account grants, revocation and company authorization | Architecture §4.7; AD-10, AD-11; AI-029…AI-032 text in register |
| S2R1-03 Consistent backup and proven recovery | BLOCKING | Rev 0.1 was wrong that a `REPEATABLE READ` transaction covers chunk retrieval. Revised: the full export set is materialized and encrypted in one transaction into immutable chunks, then fetched; manifest with schema version, release, key fingerprint, row counts and chunk hashes; key-id check without the private key; last restore-verified set never pruned; originals' Google-account residual risk stated. Restore proof is a **complete** restore drill per release in the development/QA environment, executed independently by ChatGPT (OD-040); the rev 0.1 one-chunk Owner decrypt is dropped as insufficient. The finding remains open until V-10 is executed; it gates recovery release readiness only | Architecture §4.4, §4.5, §6, §7; AD-06, AD-08; OPS-003, OPS-009 text; V-10 |
| S2R1-04 Message-level mail scope (R2) | MAJOR | Gmail API advanced service with `gmail.readonly`, message list by `labelIds`, history-id cursor with re-list on expiry; not `GmailApp`. Graph `message: delta` per folder with paging, expiry and resync; moved and late mail; idempotent registration. Sending separate. Client folder (OD-036) added | Architecture §4.3; AD-04; EML-008, EML-011, EML-014; V-13 |
| S2R1-05 Extraction bound to evidence | MAJOR | Extraction records the MD5/revision the host read; BOUND when equal to the receipt, otherwise UNBOUND and values confirmed before consequential use | Architecture §4.2, §5; AD-05; V-06 |
| S2R1-06 Routine work without repeated approval | MAJOR | Registration, extraction, validation and drafts run automatically; targeted confirmation for uncertain items; batch confirmation kept as an option without indefinite waits; exceptions stay local | Architecture §0, §4.1 step 5; INT-016 text |
| S2R1-07 Expanded Stage 3 list | MAJOR | V-01…V-15 with pass conditions; actual results and limits recorded; no per-test Owner approval; cost options to the Owner first | Architecture §9.1; ADR assumptions |
| S2R1-08 Settings authority and allocation detail | MINOR | One editing input (YAML file), one authority (accepted version in K3), one-way sync; no R1 web mail editor. YIN-001…YIN-010 allocation now names host/Skill, ledger, fiscal-period and reporting components | Architecture §4.6, §4.9; AD-09; allocation CSV |

## 2. Owner directives

OD-035…OD-042 are recorded in `docs/rereview/stage1/TFAI_Owner_Directive_Register.md` rev 0.5 §3.7, separate from the findings, and applied:

| Directive | Applied as |
|---|---|
| OD-035 CPA client folders | SRC-009 (new, R1); Architecture §4.1.2; AD-16 |
| OD-036 CPA Client mail folder | EML-014 (new, R2); EML-011 amended; Architecture §4.3 |
| OD-037 Deployment profiles | OPS-010 (new, R1); OPS-006 amended; Architecture §7.1; K9 maintainer-only; AD-12 |
| OD-038 Historical intake window | YIN-010 (new, R1); Architecture §4.9 |
| OD-039 Company fiscal year | YIN-009 amended; Architecture §4.9 |
| OD-040 Independent recovery drill | OPS-003 amended; Architecture §4.5; AD-08 |
| OD-041 Simplified AI control | AI-029…AI-032 amended; Architecture §4.7 |
| OD-042 Native controls first | CORE-015 amended; Architecture §0 |

## 3. Baseline changes (builder, rev 0.5)

- Register: 395 rows (330 original, 63 new, 2 deferred child rows); R1 120, R2 91. Amended: AI-029, AI-030, AI-032, CORE-015, INT-016, YIN-009, OPS-003, OPS-006, OPS-009, EML-008, EML-011. New: SRC-009, EML-014, YIN-010, OPS-010. 82 SPECIFIC and 313 OUTCOME_RESTATEMENT acceptance criteria.
- RTM, capability map, release roadmap and BRS regenerated or updated to rev 0.5.
- R1 allocation: 120 rows, exactly the R1 set.

## 4. Stage 3 handover

Stage 3 (functional design and technical/connector feasibility) starts from Architecture rev 0.2 §9.1. All items run on synthetic data in test resources. Items that need the Owner's accounts (creating the Apps Script project and test folders in his Google account, a test Microsoft account consent for R2, the test backup key pair) are listed in the Stage 3 plan; no production action, production key or cost is involved. Results, including BLOCKED or NOT_EXECUTED items, are recorded as builder evidence; ChatGPT's independent execution of V-10 is recorded separately.
