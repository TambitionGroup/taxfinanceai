<!-- Stored copy. Source: PR #16 comment https://github.com/walter-luo/taxfinanceai/pull/16#issuecomment-7626646938, author walter-luo (record by ChatGPT), body SHA-256 4a34d815f83548658f555721cd85f79b0d379ec276b5901459ad1cd1a085d008. Body below this comment is byte-for-byte. -->
REVIEW-RECORD TFAI-RR-S1-REV-003

## 1. Review Identity and Disposition

| Field | Value |
|---|---|
| Reviewer | ChatGPT — independent reviewer |
| Repository | walter-luo/taxfinanceai |
| Pull Request | #16 |
| Reviewed Commit | 333c33dc2be61e3f04c71189667b054990fde459 |
| Baseline | TFAI-PMBRS-001 Rev 0.3 |
| Verdict | ACCEPT_WITH_FINDINGS |
| Product Direction | ACCEPTED |
| Review Round | FINAL STAGE 1 REVIEW ROUND |
| Required Corrections | Incorporate the findings and additional Owner directives below |
| Further Stage 1 Independent Review | NOT_REQUIRED by Owner direction after the specified corrections |
| Product Tests | NOT_EXECUTED |
| Production Acceptance | NOT_ESTABLISHED |

## 2. Independent Documentary Verification

The revised Stage 1 deliverables were reviewed at the exact requested commit, starting with the builder response to REV-002 and the full REV-003 review request.

Independent checks established:

- 386 requirement register rows and 386 RTM rows.
- All 330 original requirement IDs are present against the previously verified family ranges.
- 54 new requirements and two deferred child rows.
- No duplicate requirement IDs.
- No malformed-width CSV rows.
- No empty acceptance criteria.
- No R0 requirement classified as PARTIAL, PARTIAL_SIMPLIFIED or DIFFERENT_MECHANISM.
- No mismatch in the common fields compared between the register and RTM.
- All 52 original acceptance scenario IDs are present.
- All 386 independent test execution statuses are NOT_EXECUTED.
- All 386 requirement acceptance statuses are NOT_ACCEPTED.

Delivery allocation: R0 101, R1 113, R2 89, R3 16, R4 27, R5 28, ongoing governance 10, deferred 2.

These are documentary consistency results, not product test results.

## 3. Closure of REV-002 Findings

| Finding | Disposition | Reason |
|---|---|---|
| S1R2-01 | CLOSED | R0 classifications corrected and previously partial requirements scheduled. |
| S1R2-02 | PARTLY_CLOSED | AI-029–032 establish the correct direction; remaining contradictions and execution authority issues require correction. |
| S1R2-03 | CLOSED | Unapproved CPA-only exception treatment is blocked. The Owner has now specified the required adjustment workflow. |
| S1R2-04 | CLOSED | Deferred child rows, conditional parts, milestones and successor fields established. |
| S1R2-05 | PARTLY_CLOSED | Acceptance inventory improved; generic criteria and milestone inconsistencies remain. |
| S1R2-06 | CLOSED | Yearly-Intake release boundaries and domain milestones established. |
| S1R2-07 | PARTLY_CLOSED | Recovery and rollback controls improved; release-gate sequencing needs correction. |
| S1R2-08 | CLOSED | Previously stated payroll, Word, office, asset, email and CPA-package requirements incorporated. |
| S1R2-09 | CLOSED | Non-AI viewing and minimum management restored. |
| S1R2-10 | CLOSED | Builder evidence, independent testing, deployment and acceptance distinguished. |
| S1R2-11 | CLOSED | Responsibilities and common release procedures established, subject to simplification below. |

## 4. Independent Reviewer Findings

### S1R3-01 — BLOCKING: AI-host execution control consistency

References: Master BRS C19; AI-001, AI-012, AI-013, AI-018, AI-021–024, AI-029–032.

Existing requirement text stating that checkpoints are unnecessary conflicts with the durable task record.

Harmonize the requirements. Implement the minimum task-state and execution-generation controls necessary to reject superseded writes and prevent duplicate external operations.

Do not revive or expand the frozen server-side AI runtime.

Provide practical task recovery, cancellation, timeout and restart mechanisms. Avoid persistent execution locks that make a single-operator system unusable.

### S1R3-02 — MAJOR: Acceptance criteria

Although all acceptance criteria are populated, 320 rows use a generic requirement-restatement template.

Retain observable requirement outcomes and refine executable test definitions during the applicable release design and implementation.

Do not require the Owner to review hundreds of individual technical test definitions.

### S1R3-03 — MAJOR: Acceptance scenario milestones

References: Acceptance Scenario Inventory; AT-001, AT-016, AT-018, AT-025, AT-027, AT-028.

Distinguish partial milestones, complete acceptance scenarios and regression tests.

Do not represent partial coverage as full acceptance. Carry forward applicable R0 safety regression tests into R1.

### S1R3-04 — MAJOR: Release record sequencing

References: OPS-007, OPS-008; Master BRS Section 6; Roadmap Section 2.1.

Remove circular dependencies between deployment authorization, deployment evidence and final acceptance.

Use one progressively completed release record with PRE_DEPLOYMENT, DEPLOYED and ACCEPTED stages.

Local exceptions must not unnecessarily block unrelated development or financial operations. Retain mandatory financial integrity and authorization controls without excessive procedural gates.

### S1R3-05 — MAJOR: Email connector scope

References: OD-024, OD-026; EML-001, EML-008, EML-011–013.

Enforce the configured folder scope on the actual connector retrieval path before out-of-scope message content is exposed.

Verify restart-safe incremental processing, duplicate prevention and out-of-order message handling.

Reuse supported delegated connectors. Do not introduce a custom direct mailbox integration unless technically necessary and separately justified.

### S1R3-06 — MINOR: Cross-document consistency

Correct the nonexistent SET-002.D reference to SET-001.D.

Remove the requirement for an R1 web-based email-folder configuration interface, in accordance with the additional Owner directive.

Align the BRS, register, RTM, roadmap, capability map and upgrade proposal.

## 5. Additional Owner Directives

These directives are separate from independent reviewer recommendations. The following OD identifiers are provisional and shall be reconciled with the Owner Directive Register.

### OD-027 — CPA Adjusting Entries

CPA adjusting entries are recorded in the CPA reports. The authoritative general ledger is then adjusted offline, and the general ledger report files are updated.

Required workflow:

CPA report → identify ledger differences → offline adjustment of the external accounting ledger → updated ledger report files → re-import → verification and reconciliation.

TaxFinanceAI shall not maintain a separate authoritative CPA adjustment ledger or automatically post external accounting entries.

Resolve OQ-03 accordingly.

Reviewer clarification: distinguish book adjusting entries from tax-only computational differences. Do not automatically convert tax-only differences into book entries.

### OD-028 — CPA Authorization Document Generation

Extend the previous record-only authorization model to support preparation of CPA authorization documents using templates and company/CPA profile information.

The proposed minimal implementation is document draft generation, external signing, and storage of the signed electronic copy in Inbox.

The signed authorization is the basis of the CPA's authority.

No electronic-signature platform or complex authorization workflow is required. Generating a document does not itself grant authority.

This requirement amends OD-025 to the extent necessary to support authorization document preparation.

### OD-029 — Project Settings and Profile Configuration

R1 web management does not require email-folder configuration.

Email source settings, connector references, folder mappings and processing rules shall reside in the project Settings/Profile configuration files.

Preserve company-specific configuration and delegated connector authorization.

Do not store plaintext credentials or access tokens in profile files.

### OD-030 — Scheduled Backup Files in Google Drive

Scheduled backups shall produce actual backup files stored in Google Drive.

Provider point-in-time recovery may supplement but shall not replace the required file-based backup.

The architecture shall define backup format, scope, frequency, retention, protection and restoration.

Use automated procedures and integrity verification. Avoid unnecessary duplication of original source files already preserved in Drive.

### OD-031 — Fiscal-Year-Based Yearly-Intake

Yearly-Intake shall operate for an explicitly designated company fiscal year, defined by its start date and end date.

Do not assume January 1 through December 31.

Support fiscal years spanning multiple calendar years and applicable short fiscal periods.

Apply the selected fiscal period to company-year intake, reporting, reconciliation and historical comparison.

Preserve separate statutory reporting-period attributes where applicable to payroll, information returns and GST/HST.

### OD-032 — Parking Expense Intake and Monthly Reporting

Enhance Vehicle and Parking requirements in R2.

Support parking expense evidence from:

- Google Drive Inbox files.
- Authorized Gmail or Outlook.com email intake.

Parking emails commonly arrive on the day following the parking event.

Record the parking service date separately from the email received date and payment date. Prefer the actual service date shown in the evidence. Do not universally assume that the email date minus one day is the correct transaction date.

Extract and separately report:

- Parking expense before HST.
- HST amount and tax status.
- Gross parking expense.
- Source reference.
- Parking date.
- Applicable vehicle or business-purpose reference.

Generate monthly parking expense details, net expense totals, HST totals, gross totals and external ledger posting instructions.

Detect duplicate expenses received through both Drive and email.

Do not assume HST or input tax credit eligibility without supporting evidence and applicable validated rules.

### OD-033 — Single-Operator Simplified Control Model

TaxFinanceAI is designed for one actual operator or one operating account, including a CPA managing multiple client companies.

Simplify approval, execution and project governance accordingly.

Requirements:

- Avoid multi-level approvals and unnecessary organizational roles.
- Do not require separate approval for routine intake, extraction, validation, deterministic calculation or draft report generation.
- Use single or eligible batch approval for consequential financial actions.
- Reuse existing controls instead of building a complex workflow engine.
- Maintain recoverable task state, practical timeout, cancellation, restart and retry behavior.
- Prevent local exceptions, missing documents or unavailable capabilities from unnecessarily blocking unrelated work.
- Retain essential company isolation, authorization, financial integrity, evidence, duplicate-operation prevention and recovery.
- Minimize Owner involvement in routine engineering and testing.

Do not introduce procedural or technical deadlocks that prevent the single operator or the development project from progressing.

### OD-034 — Final Stage 1 Review

The Owner directs that REV-003 shall be the final independent review round for Stage 1.

Claude shall incorporate the corrections and additional Owner directives, update the governing documents and record completion evidence in GitHub.

After these specified corrections are completed, conclude Stage 1 without requesting REV-004 or another routine independent BRS review.

Record the exact corrected commit and the disposition of each outstanding item. Do not claim that ChatGPT independently verified changes that it did not review.

Escalate only genuinely unresolved material business decisions, mandatory control conflicts, significant risks or additional costs.

Proceed to Stage 2 architecture work within the established authorization boundaries.

This decision does not constitute production acceptance or authorization for implementation, paid services, deployment, financial actions or unapproved scope expansion.

## 6. Owner Decisions and Next Action

OQ-02: Resolved, subject to the newly requested authorization document generation enhancement.

OQ-03: Resolved by the Owner's external-ledger adjustment and updated-report workflow.

OQ-01: Owner direction is to conclude Stage 1 following completion of this final correction package, without a further routine independent review round.

Claude shall:

1. Incorporate the additional Owner directives.
2. Resolve S1R3-01–06 with proportionate, single-operator controls.
3. Update the Product Master BRS, requirement register, RTM, acceptance inventory, roadmap and applicable companion documents.
4. Record the exact corrected commit and completion evidence.
5. Conclude Stage 1 and prepare Stage 2 architecture deliverables.

Do not reopen settled requirements or introduce unnecessary review rounds.

## 7. Verification Limits

This review was documentary only.

No product tests, production access, code changes, deployment or financial operations were performed.

The private original Review-08 document and historical private disposition files were not independently retrieved or hash-recomputed.

The release's 764 passing cases remain builder evidence.

Connector feasibility, actual recovery, implementation security, financial-rule correctness and production acceptance remain subject to their applicable later verification.

The Owner has directed that no further routine independent Stage 1 review is required after completion of the specified corrections. This must not be misrepresented as independent verification of a future commit.

END REVIEW-RECORD TFAI-RR-S1-REV-003