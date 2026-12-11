<!-- Stored copy. Source: PR #16 comment https://github.com/walter-luo/taxfinanceai/pull/16#issuecomment-7625295461, author walter-luo (record by ChatGPT), body SHA-256 4f1d19dc74c1b6ae57972da1362f93800678b157f18752eee98b065fbfb51a75. Body below this comment is byte-for-byte. -->
REVIEW-RECORD TFAI-RR-S1-REV-002

| Field | Value |
|---|---|
| Reviewer | ChatGPT, independent Stage 1 document reviewer |
| Date | 2026-12-11 (America/Toronto) |
| Repository / PR | walter-luo/taxfinanceai #16 |
| Exact commit reviewed | a2f89b24bfc398943b81fc7dcf977d58a71d8000 |
| Request | #issuecomment-7624643532 |
| Verdict | RETURN_FOR_REVISION |
| Direction | Supported; corrections required before controlling-baseline approval |
| Product tests | NOT_EXECUTED — not requested |
| Authorization | Documentation review and this PR comment only; no implementation, production access, merge, deployment, expenditure or acceptance |

## 1. Independent documentary checks

I retrieved the eight deliverables at the exact requested SHA, compared the sanitized Doc 1 family ranges, Doc 2 and Doc 3 status/context, the stored REV-001 rev 1.1 record and the historical baseline record with the proposed requirements. I independently parsed both CSVs, checked row widths and unique identifiers, constructed the expected original IDs from the 28 family ranges in Doc 1, and compared register and RTM fields.

| Check | Result |
|---|---|
| Register / RTM data rows | 372 / 372; both have 372 unique IDs, no malformed-width rows |
| Original IDs | 330/330 against Doc 1 ranges; no missing or unexpected original IDs |
| New IDs | 42 |
| Scope disposition | 280 RETAINED, 48 ENHANCED, 2 SUPERSEDED, 42 NEW; 0 REMOVED; 0 explicitly DEFERRED |
| Required nonblank fields | 372/372 have scope disposition, gap, acceptance criterion and release priority |
| Register vs RTM | All 372 match on capability, disposition, release, delivery and verification status |
| Release counts | R0 134; R1 87 (16 text-only); R2 77; R3 16; R4 19; R5 27; ongoing 12; total 372 |
| Original AT references | AT-001 through AT-052 all appear in RTM; presence only, not assertion coverage |
| Original release-status counts | IMPL 64; IMPL_S 54; HELD 31; DIFF 5; PART 47; NONE 116; GOV 13; consistent with Doc 3 |

I read the tagged release record and run validation at v0.1.0-phase1. Run 20261205T024244Z-a60656 reports 764 collected and passed, builder evidence at tested commit 61697a8858c970404b2a419cd5e3a8980f446e9f. GitHub comparison of that tested commit to the stated release commit 554159cd9da9c4689a554939ca6450630a7aace6 returned only 13 added release/evidence files. The release record itself records 182 PASS, 11 PARTIAL and 2 NOT_EXECUTED assertion IDs, all independent statuses NOT_EXECUTED. Thus 764 passing executed cases does not establish full requirements coverage or acceptance.

## 2. Findings (independent reviewer; not Owner directives)

### S1R2-01 — BLOCKING — Retained requirements with known gaps assigned to R0
**Evidence:** Register and RTM: SET-003, SET-008, AI-010, EXC-003, EXC-005 all PART but R0. Roadmap §§2–3 defines R0 as no change beyond regression. AR-011 (IMPL_S, R0) explicitly lacks payment state; AI-026 (IMPL_S, R0) explicitly says host assistants are not governed by company provider policy; CORE-010, SET-006, SKL-002 and NFR-013 are other examples of original obligations not fully met by the simplified implementation.
**Issue:** ID retention is not delivery. The roadmap leaves acknowledged gaps without an executable closure release, contrary to OD-012. Reusing the MVP is not equivalent to accepting its simplified boundary as full product scope.
**Correction:** Reconcile each of the 134 R0 rows against the revised obligation, not merely its historical restore class. Preserve functioning code and tests; schedule only the missing delta, or record a specifically approved amendment/conditional/deferral. In particular schedule provider access enforcement, CPA/Owner authority differentiation (GATE-006), and exception lifecycle gaps. Regenerate counts and RTM. Do not rebuild verified functions.

### S1R2-02 — BLOCKING — Safe AI-host handoff and provider authorization are not optional server-side runtime features
**Evidence:** Master BRS §§5 C19, 8.2; Upgrade §4; register AI-010, AI-012/013/018/021–024, AI-026, NFR-018. Revised text asserts no checkpoint is needed because state is in the DB; the old runtime is frozen and multiple control requirements are deferred to optional server-side AI.
**Issue:** Two external host sessions can act on unfinished work. Shared database state alone does not prove that task progress, outstanding operations, assumptions, source/rule/Skill versions or old-session writes are controlled; AI-010 explicitly admits no structured handoff. Provider/category permissions must apply to the actual host path. Freezing unused orchestration is appropriate, but removing the safety outcome from the active model is not an authorized consequence of OD-018.
**Correction:** Keep runtime frozen. Specify a minimal provider-neutral durable handoff/checkpoint, active task authority or equivalent atomic version/fencing mechanism, stale-result rejection, unresolved-operation quarantine, audit and company/category authorization for the actual external-host path. Reuse existing CAS, idempotency and approvals wherever sufficient; prove equivalence in R1 with competing-host, late-result, changed-source, unauthorized-provider and ambiguous-outcome tests. If safe mid-task switching is explicitly deferred instead, prohibit that workflow until controls exist and obtain an Owner scope decision. No new paid AI runtime recommended.

### S1R2-03 — BLOCKING — LED-004 exception is a proposed policy, not a resolved Owner decision
**Evidence:** Master BRS §§8.1, 9; register LED-004, LED-008; OD-005; REV-001 §20.
**Issue:** Ledger-first is correctly the default. The retained CPA_ONLY_BY_DESIGN exception may be legitimate for tax-only differences, but the Owner stated ledger-first for formal CPA adjustments and has not expressly approved this exception policy. Per-entry approval cannot substitute for approving a baseline policy. The current acceptance criterion only checks posted/missing/direct edits, not the exceptional state.
**Correction:** Add OQ-03 (or a clearly separable decision under OQ-01): approve a narrow policy distinguishing book AJEs from tax-only/CPA reconciliation differences. Until then treat this as unresolved, not available for automatic classification. Require CPA reason and evidence, version-bound authorized approval, explicit bridge treatment, no false VERIFIED_POSTED status, immutable prior snapshots and a test showing unapproved exceptions are blocked. This is reviewer guidance, not an Owner directive.

### S1R2-04 — MAJOR — Deferred/conditional obligations and phase-specific delivery are not represented consistently
**Evidence:** Master BRS §§0.2, 2.3–2.4, 8.2; register SET-001/002/012, SET-007, REL-001, AI-012–024, AP-009, PST-005/006, AR-007, TAX-015; Roadmap §§2–3.
**Issue:** No row is DEFERRED despite two stated deferred scopes. Some original obligations mix current and future scope, and R1 text-only rows are counted as release delivery although the runtime obligation is conditional R5. SET-007 and REL-001 are superseded without explicit successor mapping in structured fields. TAX-006 has two milestones but one release-priority cell. CORE-011/UI-001 are ENHANCED in the register although §8.2 says no amendment.
**Correction:** Preserve original IDs; use obligation-level sub-disposition or linked child/milestone mapping for partially deferred/conditional obligations and prerequisites, distinct from requirement-text revision and delivery. Explicitly map superseded artifacts to successor obligations. Count text changes separately from implementation and acceptance. Reconcile prose, register and RTM. U11 and Company User remain deferred; do not silently revive them.

### S1R2-05 — MAJOR — Acceptance criteria and evidence are frequently family-level rather than requirement-specific
**Evidence:** Register CORE-007 criterion is isolation/evidence precedence (AT-018), not complete extraction-to-reconciliation lineage; GATE-004 criterion tests approval hash, not Request_Changes, Defer or eligible Batch_Approve; SKL-002 criterion lacks tested-before-active transition; LED-004 criterion lacks exceptional path. RTM explicitly states candidate family-level AT mapping; many Code_Ref values point generically to the register.
**Issue:** Nonblank fields and all 52 AT labels do not establish meaningful acceptance coverage. Master BRS §7 says the 52 are retained, but roadmap exit gates do not give an exhaustive AT-to-release schedule. A release could pass its stated criteria while missing individual obligations.
**Correction:** At baseline level provide a distinct observable outcome for every requirement, plus a complete 52-AT release/milestone inventory with historical disposition and oracle/dependency status. At each release FSD refine assertion-level tests, code references and negative tests; no requirement can become tested/accepted merely through family membership. Explicitly cover GATE-004 batch eligibility and R1 controls, not only hash binding.

### S1R2-06 — MAJOR — Yearly-Intake R1 scope and dependencies overpromise full-year processing
**Evidence:** Master BRS §§3.2, 5 C04; YIN-001–007, INT-016, TAX-025; Roadmap R1.2–R1.4 and R2–R4.
**Issue:** Yearly-Intake correctly becomes a routine four-mode function, with historical CPA/CRA input, coverage, idempotence and company Knowledge. But email is R2; payroll is R3; tax workpapers and complete CRA reconciliation are R4. R1 is described as end-to-end company-year processing and YIN-004 compares derived figures to filed returns, without a precise boundary for what can be computed before domain modules exist. INT-016 already includes email. YIN-006 promises proposal flow for a receipt despite domain capability limitations.
**Correction:** Specify R1 as all-class custody, coverage, supported extraction, ledger/bank loop, historical reference and explicit incomplete statuses, with file-based email fallback until R2. Distinguish ingesting a filed return from recalculating its tax or independently validating it. List domain-dependent Yearly-Intake completion milestones in R2–R4 and test partial, historical, corrected, incremental and unavailable-domain cases. Validate Word DOCX/DOC/DOCM, OCR, ZIP and connector feasibility before claiming support; unsupported formats must remain explicit exceptions. No dependence on one reference company's year or documents.

### S1R2-07 — MAJOR — Recovery/release simplification needs explicit retained control outcomes
**Evidence:** Master BRS §6; Upgrade §4; OPS-003/004/006, NFR-006/013/015/017; Roadmap §4; ERM §§2–6.
**Issue:** Automated recovery and one Owner initiation per review round are sound. However, equal counts/hashes alone do not demonstrate restore usability, restored lineage, isolation, approval validity or duplicate-operation prevention. Retirement of admission manifests/attestations lacks a mapping of what replaces their exact-release, deployment and recovery control outcomes. No explicit rollback gate in the roadmap; NFR-013 retains detailed legal-hold and custody duties but remains R0 despite unmodelled retention classes. NFR-006 revised language should not erase Owner-approved backup policy. R1 restore drill must not be postponed beyond release authorization.
**Correction:** Retain a compact automated release record binding reviewed/tested/deployed commit and artifacts, authorization, independent evidence, migration/rollback plan, post-deployment verification and acceptance. Keep mandatory controls while removing manual Owner steps. Define RPO/RTO, backup custody/retention/access, recoverable original-source references, isolated restoration with quarantine, no external side effects and a replay/lineage/authorization check. Schedule legal retention/custody gaps or explicitly prohibit disposal until authorized controls exist. Define STOP/blocked state when a required independent test or connector is unavailable; Claude executes engineering, ChatGPT reviews evidence and tests only where executable, Owner decides material risk. Keep current production stable.

### S1R2-08 — MAJOR — Owner directives broadly incorporated; several requirement contracts need explicit closure
**Evidence:** OD-001/004/006/007/008/009; PAY-011–015; DOC-013; EML-008–010; OFC-012–015; FA-009; TAX-021–025; CLS-003.
**Issue:** Payroll, Word, email, itemized utilities, fixed assets and tax instalments are substantively represented; no objection to direction. OFC-012's criterion covers multiple bills and a missing category, but the register does not explicitly carry all REV-001 §22 minimum tests (period crossing, zero vs missing, economic-event duplicate, tax/rounding, corrected receipt/re-intake, explicit other-category description and FX evidence). EML-009 binds document version but should expressly bind exact recipient, message/attachments and authorization and test UNKNOWN outcome without resend. FA-009 should explicitly bind ownership, original cost and book classification. CLS-003 lists major workpapers but not expressly financial statements, investment workpapers and information-return drafts as applicable package components; TAX-023 applicability is a good foundation.
**Correction:** Add these outcome requirements/acceptance checks or trace to existing specific IDs, without new architecture. Retain payroll gross/net, CPP/CPP2 and EI employee/employer separation, remittance reconciliation and restricted fields; verify draft generation is not permission to pay/remit/file. Preserve the Owner's exact OD-007 itemization as a mandatory outcome; distinguish reviewer-proposed minimum tests from Owner words. Ensure CPA package applicable-form inventory drives inclusion/exclusion/uncertainty, not a promise of every form. Tax/payroll rule packs and CPA oracle are release prerequisites, not assumed current verification. Apply the new Owner email-connector direction in §4 below; do not assume it authorizes sending.

### S1R2-09 — MAJOR — Web/PWA and non-AI management scope ambiguous
**Evidence:** Original CORE-011 requires authorized viewing AND management without active AI; revised CORE-011 specifies read-only views and AI-dependent work may degrade. UI-001 says later web editing where useful but the roadmap has no explicit milestone; BRS §8.2 calls this no amendment. OD-013 is single operator, not removal of non-AI management. REV-001 U09.
**Correction:** Keep R1 responsive read-only views plus existing approvals. Identify minimum non-AI management/control operations and their release; if Owner wants read-only rather than original non-AI management, obtain an explicit scope amendment (OQ-04 if needed). Clarify responsive/PWA outcome and acceptance; no requirement for a second UI stack or unnecessary web implementation.

### S1R2-10 — MAJOR — Status/evidence identity needs granular treatment
**Evidence:** Master BRS §§0.2–0.3 and §4; register Verification_Status; RTM; Upgrade §§2,4. Release record and run_validation.json at tag v0.1.0-phase1 as checked above.
**Issue:** The documents generally correctly distinguish builder tests from independent testing and Owner acceptance. But generic 764-passed verification strings on partial/simplified rows do not show which assertions passed or were partial/not executed; §0.2 defines TESTED as builder and independent evidence together while §0.2 and other documents call deployed items builder-tested. Upgrade §4 says recovery 'now proven' even though the drill is proposed. Independent code review records exist (e.g. REV-036), but these are not independent execution. The exact tested commit is different from release tag commit.
**Correction:** Distinguish execution evidence, independent static review, independent test execution, deployment and acceptance as orthogonal fields. Bind tested SHA and release SHA plus comparison/equivalence evidence. Record per-requirement evidence status and gaps (do not infer PASS from run total); write 'restore drill required/not yet executed' rather than 'now proven'. Mark historical source hash match as registered, not independently recomputed here.

### S1R2-11 — MINOR — Responsibility, roadmap gate and summary wording
**Evidence:** ERM §§3–4, Roadmap §§2,4,5, Master BRS §9, Capability Map §1.
**Issue:** ERM says ChatGPT GitHub access is to be confirmed; read access is demonstrated in this round and comment write can be confirmed by actual posting. The fallback using the Owner to paste a record is exceptional, not an automated successful round. R1 exit criteria expressly mention Owner acceptance and no open blocking finding, but R2–R5 should inherit these gates explicitly, including R5 exit criteria. 'Built' counts combine original, simplified, prohibition and different mechanism; this must not mean fully delivered original scope.
**Correction:** Add common release exit gates and R5 measurable exit outcomes; specify independent review/testing evidence or explicit blocked/not-executed state, and distinguish the one review-round initiation from separate release authorization and acceptance. Record actual connector capability evidence and retain a transparent manual fallback only for genuine outage. Label capability counts as historical MVP classifications and regenerate them after S1R2-01/04.

## 3. Directive fidelity and reuse disposition

OD-001–023 are separately recorded; U01–U10/U12 remain reviewer recommendations with Owner direction agreement and U11 deferred. I support single-operator architecture, external ledger, Yearly-Intake, itemized utility workpapers, corporate-only scope, source custody, the existing database/Worker, deterministic financial rules and reuse of existing controls. No evidence in the proposal that an entire already working module must be rebuilt. Freeze the dormant runtime rather than redevelop it, subject to S1R2-02. Preserve existing functioning approval, readback, audit, custody and reconciliation logic, and extend only required deltas. Stage 2/3 should prove actual connector, parsing, hosting capacity and recovery feasibility; this review does not choose a new stack.

## 4. Additional Owner directives received during this review (separate from reviewer findings)

These are the Owner's two explicit clarifications given in ChatGPT while REV-002 was in progress on 2026-12-11. English renderings below preserve their scope. Claude shall assign permanent directive IDs in the register, avoiding collision with OD-024. They are Owner decisions, not new reviewer recommendations.

**Owner clarification A — CPA written authorization (resolves OQ-02):** When a CPA operates on behalf of a client company, a separate written authorization is the basis of the CPA's approval authority. An electronic copy of the authorization is placed in Inbox. TaxFinanceAI only records it. The project does not issue or create that external authorization.

**Owner clarification B — Gmail and Outlook.com delegated authorization:** Reading email from Gmail and Outlook.com is authorized through the respective connector acting on delegated authority.

Required reconciliation of the proposals: update OQ-02, SET-013, GATE-006, Owner Directive Register, Master BRS, requirements register and RTM to reflect clarification A. Do not require a separate authorization-generation or signature workflow in TaxFinanceAI. Update the email source/connector requirements and roadmap to reflect clarification B; use actual supported, consented connector capabilities rather than assuming a direct custom mailbox integration is mandatory. The connector read authorization does not itself authorize outbound messages.

**Reviewer implementation guidance (not additional Owner decisions):** Record the existing CPA authorization as company-scoped evidence with a source reference and the applicable authority/scope; respect restrictions, revocation and any effective/expiry dates in the written instrument. Do not treat receipt of a document as unconditional authority. Apply only the necessary delegated read permissions and enforce the company/folder scope on the actual connector path; if a connector cannot restrict access at the provider grant level, distinguish provider-granted permissions from application-enforced filtering and verify the latter, disclose the limitation, and fail closed when authorized scope cannot be determined. Keep external sending separately authorized and gated. Validate feasibility in Stage 3, without assuming connector entitlement or capability.

**Later PR delta, outside exact-commit review:** I read the DELTA NOTE #issuecomment-7625104622 referring to commit 48a4f75f6d5e95f0e55dcb6a63d13288210febca and OD-024, EML-011–013 (folder mapping, read-only incremental cursor, Invoice folder to Drive). The new Owner clarification B is consistent with delegated connector reading and does not override OD-024's folder/read-only boundary. The later commit and reported 375-row register are NOT reviewed or counted in REV-002; reconcile both new clarifications and OD-024 in the next baseline revision and include them in the next review scope.

## 5. Open decisions, disposition and next action

- OQ-01: formal controlling-baseline approval remains open until the findings are addressed; this record is not approval.
- OQ-02: resolved in direction by Owner clarification A; incorporate the external written authorization/electronic Inbox record model. No separate Owner decision on the same question is required absent a genuinely unresolved conflict.
- OQ-03 (proposed): LED-004 narrow CPA-only exception policy versus OD-005, as S1R2-03.
- OQ-04 (conditional): only if the builder proposes removal/deferral of original non-AI management scope or safe AI-host switching instead of retaining the outcomes, obtain explicit Owner disposition. These are distinct scope questions if both arise. Otherwise resolve by preserving the requirements and no additional Owner choice is necessary.
- Connector feasibility, milestone allocation, evidence mapping, test design and minimal architecture are routine builder/reviewer work, not Owner decisions unless a material scope/cost/risk conflict remains.

Severity totals: 3 BLOCKING, 7 MAJOR, 1 MINOR. Return the proposed baseline for a focused documentary correction and delta review. Claude should retain this record, respond finding-by-finding, update the controlled proposed deliverables and cross-reference the exact new commit in the next REVIEW-REQUEST. Do not start implementation or require routine Owner work to process this record.

## 6. Verification limits

The private Review-08 and original private disposition CSV were not independently retrieved/hash-recomputed in this review; original ID completeness is established against sanitized Doc 1 family ranges and the register, not byte-for-byte fidelity to the private original text. I checked release metadata and selected evidence, not every line of released source or every test artifact; the 764 results are builder evidence and were not rerun. The review does not establish actual production behavior, tax/legal compliance, connector capability, full assertion coverage, data integrity, or Owner acceptance. No product or production tests were requested or executed, no production access attempted. The later delta is explicitly outside the pinned scope. All correction mechanisms in §2 and reviewer guidance in §4 are proposals, not Owner authorization.

END REVIEW-RECORD TFAI-RR-S1-REV-002
