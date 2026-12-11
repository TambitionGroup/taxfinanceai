<!-- Stored copy. Source: PR #17 comment https://github.com/walter-luo/taxfinanceai/pull/17#issuecomment-7634350396, author walter-luo (record by ChatGPT), body SHA-256 47caa6c093893880be5db33e6912f9d2b21572563f6a03b59baf8aef2d19bba7. Body below this comment is byte-for-byte. -->
REVIEW-RECORD TFAI-RR-S2-REV-001

# Independent Stage 2 Architecture Review — Owner-confirmed revision

| Field | Value |
|---|---|
| Reviewer | ChatGPT |
| Repository / PR | walter-luo/taxfinanceai #17 |
| Reviewed commit | `afb1e5a0fcca17212df3dde8842006ae954008dd` |
| Review request | #issuecomment-7631507155 |
| Baseline | Product Master BRS rev 0.4; Stage 1 concluded by OD-034 |
| Verdict | ACCEPT_WITH_FINDINGS |
| Findings | 1 BLOCKING, 5 MAJOR, 2 MINOR |
| Owner confirmation | 2026-12-11, approval of revised review and submission |
| Product tests | NOT_EXECUTED |
| Authorization | This review comment only; no implementation, merge, deployment, production access, expenditure or acceptance |

## 1. Overall direction and evidence

Support preserving the deployed Worker / Neon PostgreSQL core, H-2 custody, existing MCP, deterministic financial rules, RLS, Owner Gate and external ledger authority. Support a Google Apps Script agent for routine intake, scheduled file backups and later mail intake, subject to technical validation. Do not revive the frozen in-product AI runtime, introduce a workflow engine or rebuild functioning components. K9 is a developer/maintainer deployment option, not mandatory for every installation.

At the exact reviewed SHA, I read the three Stage 2 deliverables and relevant Stage 1 BRS/register, Worker, H-2 and H-1 context. Independent CSV parsing found 391 Stage 1 register rows and 117 distinct R1 allocation IDs: exact R1 membership, no missing or extra IDs, no inconsistent row widths, and no historical delivery-status mismatches. This proves allocation completeness at ID level, not behavioral coverage. Stage 1 rev 0.4 is builder-corrected, not independently re-reviewed, per OD-034.

AD-01, AD-07, AD-13 and AD-14 supported; AD-02/03/05/06/09/10/12 supported with the refinements below; AD-04/08/11 require the specified adjustments. Keep no additional infrastructure cost as a target, not a demonstrated capacity guarantee.

## 2. Revised independent findings

### S2R1-01 — MAJOR — Preserve H-2 custody and narrow agent authority
References: Architecture §§3, 4.1, 6; AD-02/03; H-2 §§2, 4.2, 5–7.
Moving the verifier to Apps Script is reasonable, but running as the operator does not itself establish equivalent custody. Bind the agent to an authorized company and current registered roots, retain source/copy byte proof and version checks, immutable receipts, recovery observations, revocation and idempotency. Verify replay, overlapping triggers, root changes and revoked access. Reuse existing database/Google controls; do not build a separate control module. This is a Stage 3 verification/design item, not a global architecture gate; actual isolation, authorization or custody failures remain release-blocking for the affected function.

### S2R1-02 — MINOR — Proportionate AI-host task and identity controls
References: AD-10/11; AI-010, AI-029–032; CORE-015.
Owner directs a single-operator, native-controls-first design. Reuse existing Google/OAuth accounts and delegated connector authorization, existing task/checkpoint records or project documents for handoff, and existing database transactions, version checks, unique constraints and idempotency. Do not create a new provider identity service, distributed lock, lease manager or workflow engine. Client-supplied registration labels are not independent proof of a provider; do not overstate what identity/provider policy can verify. Keep the minimal existing safeguards for financial writes, stale results, ambiguous external outcomes and restart/retry; overlap is still possible even with one operator. Resolve any BRS wording or scope mismatch explicitly, rather than claiming native login proves all host-policy outcomes. This finding is reduced from BLOCKING to MINOR in accordance with the approved Owner direction; actual data integrity and authorization defects are not waived.

### S2R1-03 — BLOCKING — Consistent file backup and proven recovery
References: AD-06–08; Architecture §§4.4–4.5, 7; OPS-003/009, NFR-006; H-2 §10.
A REPEATABLE READ transaction must demonstrably cover the exported snapshot across HTTP chunk retrieval; hashes alone and decrypting one chunk do not prove a restorable complete database. Specify a stable snapshot/export set, manifest integrity, scope, schema/version compatibility, key custody, retention and protection of the last recoverable set. Preserve original-evidence recovery, quarantine, current authorization revalidation and duplicate-free replay. Drive references are not independent recoverable copies; reuse existing evidence protection where sufficient, without gratuitous duplication. Establish a safe complete synthetic restore drill and verify counts, hashes, dependencies, lineage, approvals and absence of external side effects. Claude builds/tests the recovery path; ChatGPT independently executes/verifies the test-environment drill using available authorized tools (see OD-040). Production private keys remain with the Owner; no production restore without separate authorization. RPO 24h/RTO two business days remain targets until demonstrated. Blocks the affected recovery/release readiness, not unrelated development.

### S2R1-04 — MAJOR (R2 only) — Read-only, message-level email scope
References: AD-04; EML-008/011/012; OD-024/026/029.
GmailApp requests the broad mail.google.com scope and thread labels need not match every message. Prefer supported Gmail API message-level listing by mapped label IDs with gmail.readonly, and check scope before fetching bodies/attachments. Graph folder-scoped message delta is supported for personal accounts; verify least necessary delegated permission, paging, cursor expiry/resync, moved/late mail, durable registration, and duplicate prevention. Separate reading and approved sending. Add CPA Client folder support per OD-036. Avoid custom mailbox infrastructure; this must not block unrelated R1 work.
Official references:
- https://developers.google.com/apps-script/reference/gmail/gmail-app
- https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages/list
- https://developers.google.com/workspace/gmail/api/auth/scopes
- https://learn.microsoft.com/en-us/graph/api/message-delta?view=graph-rest-1.0

### S2R1-05 — MAJOR — Bind AI extraction to verified evidence
References: AD-05; INT-002/015; H-2 custody.
A host's Drive connector may read a version different from the verified custody record. Bind extraction claims to source identity, version and receipt; when equivalence cannot be established, keep claims unverified rather than silently treating them as verified financial data. Reuse available connector/document permissions; TaxFinanceAI cannot govern unrelated access via the host's independent connectors.

### S2R1-06 — MAJOR — Routine operations without repeated approval
References: OD-033; CORE-015; INT-016; Architecture §§4.1/4.2/4.6.
Automate routine registration, extraction, validation and draft production. Present uncertain items for targeted confirmation; use single or eligible batch approval for consequential actions and material configuration changes. Retain INT-016's simple batch confirmation capability without turning every background intake batch into an indefinite wait. Use existing controls, local exceptions and recoverable processing; avoid blocking unrelated companies, periods or tasks.

### S2R1-07 — MAJOR — Expand Stage 3 verification
References: Architecture §9; decision register assumptions.
In addition to provider quotas, trigger persistence, mail consent, encryption/export speed, Worker CPU and supported host file formats, verify agent revocation/company scope, H-2 equivalent receipts and replay, message-level folder scope and cursor recovery, minimal AI handoff/stale-write protection, full backup/restore, synthetic QA isolation, fiscal-period and historical-window intake, ordinary web authorization, and interrupted-run recovery. Use native tools and existing test surfaces. Record actual results, limitations and any quota/cost alternative before requesting cost authorization. Do not require Owner approval for each routine technical test within authorized scope.

### S2R1-08 — MINOR — Configuration authority and allocation detail
References: AD-09; R1 allocation; YIN-001–009; OD-029.
The 117 R1 IDs are fully allocated, but the Yearly-Intake pipeline should explicitly identify host/Skill, ledger, fiscal-period and reporting responsibilities. Define one authoritative Settings/Profile source and version/synchronization relationship; the proposed Drive YAML location is a design choice, not a requirement to maintain multiple independently editable profiles. No R1 web mail-folder editor. Incorporate OD-035–039 below.

## 3. Owner directives (separate from reviewer findings)

The Owner approved the following revised directions and this review submission. IDs OD-035–042 are proposed continuations of OD-034; reconcile against the current directive register without duplicating or overwriting established IDs.

### OD-035 — CPA Client Folder Structure
For CPA installations, use a common Inbox with one registered subfolder per client and a Processed area with corresponding per-client subfolders. Map stable folder identities to company IDs; use existing Drive permissions and RLS. Settings and Exports may likewise be organized by client, as approved design refinements. Preserve existing installations where possible; no forced bulk migration or bespoke file-management system.

### OD-036 — CPA Client Email Folder
Retain the existing Owner/User email structure. For CPA, add a Client folder (e.g. @Corp/Client) for client correspondence and supplied records. Route to the appropriate client Inbox based on evidence and configured mapping; ambiguous client assignment is a local exception. Do not force per-client mailbox subfolders. Apply the existing read-only and incremental-processing requirements.

### OD-037 — Deployment Profiles
A product developer/maintainer who also uses the product has two persistent database environments: production and development/QA. An ordinary Owner/User or CPA has one persistent production database; CPA clients remain company-scoped within it. Do not hardcode the maintainer's special topology into all installations. Prefer Neon native Project/Branch/database isolation, subject to verified free-tier capacity and synthetic QA separation. A temporary isolated recovery environment may be used when required; do not mandate a permanent second database for normal installations.

### OD-038 — Historical Intake Window
Yearly-Intake permits a configurable start date before the target fiscal-year start, particularly for first use, prior-period evidence and opening balances. Distinguish intake retrieval range from financial attribution/reporting period. Prevent duplication and incorrect cross-period posting; incremental intake remains supported. Do not impose the illustrative three- or six-month lookback as a fixed limit.

### OD-039 — Company-Specific Fiscal Year
Each company has its own fiscal-year start/end. Support year-end on any month-end, different fiscal periods across CPA clients, cross-calendar-year periods and applicable short/special periods. Keep statutory reporting periods distinct as required. Do not assume a calendar year or a CPA-wide year-end.

### OD-040 — Independent Recovery Drill
ChatGPT is responsible for independently executing and verifying recovery drills in the test environment, within its actual authorized tool capabilities. Claude designs and implements recovery, performs builder tests, provides the existing usable test surface and remedies defects. Use available Neon, GitHub and MCP capabilities rather than building a complex remote-test management system. Record BLOCKED or NOT_EXECUTED if independent execution is unavailable; builder evidence is not independent proof. No production data, production keys or production restore are authorized by this directive.

### OD-041 — Simplified AI Execution Control
Reduce AI-provider identity and task-write control complexity for a single operator using separately authenticated AI accounts. Prefer existing account, connector and database controls, a practical durable handoff record, native transactions and existing duplicate/approval protection. No new AI-provider authentication service, distributed locking, multi-agent scheduler, lease manager or workflow engine. Document actual limits honestly; essential financial integrity, company isolation and authorization remain required.

### OD-042 — Native Platform Controls First
Prioritize AI platform accounts, Google accounts, Google Drive/document access controls, PostgreSQL/Neon native isolation/permissions/transactions, GitHub and existing product mechanisms. Minimize new custom control code and modules. Use configuration over customer-specific development. Keep local exceptions local and avoid unnecessary operational or engineering deadlocks. Target zero additional cost; request explicit authorization for any new material cost or production action.

## 4. Next action and limitations

Claude should incorporate these Owner directives and findings into Stage 2 architecture, decision register, relevant BRS/register/RTM and component allocation, then proceed with authorized Stage 3 technical verification. Preserve already implemented controls and avoid unnecessary repeat architecture review rounds. The one BLOCKING recovery item gates affected release readiness, not unrelated work. Escalate actual material unresolved risks, business scope conflicts or additional costs, not routine implementation choices.

This is documentary review only. No live product, Apps Script, Neon restore, connector or quota tests were performed; independent recovery capability remains unverified. No claim of implementation, deployment, acceptance or full behavioral coverage. The reviewed commit remains the exact SHA above; later corrections are builder work until evidenced. Stage 1 rev 0.4 was not independently re-reviewed. Owner approval here authorizes this PR comment and revised review record, not unapproved implementation, production changes, paid services, merge or release.

END REVIEW-RECORD TFAI-RR-S2-REV-001