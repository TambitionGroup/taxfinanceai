# TaxFinanceAI — Owner Directive Register

| Field | Value |
|---|---|
| Document ID | TFAI-ODR-001 |
| Revision | 0.18 (2026-12-24) |
| Maintained by | Claude (builder), as a record only. Claude does not create, interpret away or close an Owner directive |
| Status | RECORD of directives stated by the Product Owner. The derived requirement texts in the Product Master BRS remain PROPOSED until the Owner approves that baseline |
| Rule | This register holds **Owner directives only**. Independent reviewer recommendations (U01–U12 of TFAI-RR-S1-REV-001) are listed separately in §4 and in the Product Master BRS. A reviewer interpretation never becomes a directive by being written here |

## 1. How to read this register

- **Directive**: the Owner's words, or a faithful English rendering where the original is Chinese. The Chinese original is quoted verbatim where it exists.
- **Source**: where the directive was given. Chat messages are cited by date and time (UTC).
- **Derived requirements**: requirement IDs in the BRS Re-Review Register that carry the directive. The derived texts are Claude's proposals.
- **State**: RECORDED (stated by the Owner), APPLIED_IN_PROPOSAL (reflected in the proposed baseline), SUPERSEDED (replaced by a later directive).

## 2. Directives stated on 2026-12-11 in GitHub record TFAI-RR-S1-REV-001 rev 1.1 (Part B)

Source: `docs/reviews/TFAI_Original_BRS_Independent_Review_Report.md` at commit `4decd5f60c2fc0a37ec355b76de1e497859d2c37` (PR #15), Part B, recorded by the reviewer as Owner directives. Texts below are copied from that record; the record itself is stored unchanged at `docs/reviews/independent/TFAI-RR-S1-REV-001.md`.

| ID | Directive (from the record) | Derived requirements | State |
|---|---|---|---|
| OD-001 | Comprehensive payroll: record each employee; provide timesheet templates, collect timesheets, automatically generate draft payslips, record individual gross pay, separately account for employee and employer CPP, income tax withheld and other applicable payroll expenses/deductions. Support employee-specific and consolidated payroll reporting and ledger preparation. | PAY-001, PAY-003, PAY-011…PAY-015 | APPLIED_IN_PROPOSAL |
| OD-002 | Yearly-Intake replaces All-Intake: a routine system function organized by company fiscal year. Ingest all available banking and investment statements, invoices, authoritative ledger reports (Wave for the reference customer), payroll timesheets and payslips and other company documents; for previously filed years include CPA tax documents and CRA tax records. Populate the database and generate company-specific Knowledge and reports through one yearly workflow, not a one-time migration. | YIN-001…YIN-007, SET-004, SET-011, TAX-025, SKL-001 | APPLIED_IN_PROPOSAL |
| OD-003 | Single CPA role only for the current scope; no CPA Administrator or CPA Staff roles; defer the advanced CPA Workspace (U11). | SET-002, SET-012 | APPLIED_IN_PROPOSAL; amended by OD-070 (one user role, which may be a CPA) |
| OD-004 | Include Microsoft Word documents in Inbox formats and ingestion coverage; confirm actual support by testing. | INT-001, INT-002, DOC-013 | APPLIED_IN_PROPOSAL |
| OD-005 | Use bank statements to find discrepancies; the Owner or authorized operator corrects the authoritative ledger, then re-imports updated ledger reports. For formal CPA adjustments, first correct the ledger, then re-import. No second authoritative ledger. | LED-002, LED-004, LED-008, BNK-014, YIN-004 | APPLIED_IN_PROPOSAL |
| OD-006 | Use email connectors to send and receive relevant documents/messages, compare financial records, prepare accounting entries and support settlement and reconciliation of invoices, receivables and payables; associate email evidence with the records. | EML-001, EML-004, EML-008…EML-010, AR-015, AR-020, SRC-001, SRC-002 | APPLIED_IN_PROPOSAL |
| OD-007 | Rent and utility receipts via email or Drive Inbox; business-use allocation from total and business-use area; monthly rent files for the ledger. **Clarification: monthly utility expenses must be itemized** by category (for example electricity, natural gas, water/sewer, internet, other); rent separate; monthly detail and totals for posting and verification. PR #15 description adds: itemized by category and individual evidence, tax and allocation details, category subtotals and total, and no duplicate rent-inclusive utility claims. | OFC-002, OFC-005, OFC-012…OFC-015 | APPLIED_IN_PROPOSAL |
| OD-008 | Fixed asset registration and associated financial management as a routine corporate capability, not merely a document inventory. | FA-001, FA-009 | APPLIED_IN_PROPOSAL |
| OD-009 | Prepare all applicable corporate tax returns, schedules and supporting reports normally required by a CPA, including next-year GST/HST and corporate income tax instalment schedules; support prior filed years and future obligations. | TAX-001, TAX-006, TAX-012, TAX-021…TAX-025, CLS-003 | APPLIED_IN_PROPOSAL |
| OD-010 | Avoid unnecessarily complex design and manual processes beyond the practical execution capability of interactive ChatGPT Chat; simplify security, recovery and release governance procedures. | OPS-001…OPS-006, NFR-006, NFR-008, NFR-015, NFR-019, INT-016, UI-011 | APPLIED_IN_PROPOSAL |
| OD-011 | Claude undertakes the complete routine engineering workload; Claude and ChatGPT together do technical testing with ChatGPT as independent reviewer/tester; do not delegate routine engineering or testing to the Owner unless genuinely necessary. | OPS-002, OPS-006, REL-005; Engineering Responsibility Matrix | APPLIED_IN_PROPOSAL |

## 3. Directives stated by the Owner in this project's chat on 2026-12-11

### 3.1 Preface to the "Continue BRS Re-review" instruction (12:45:58 UTC)

Verbatim:

> ChatGPT审核意见和我的要求，这一次原设计要全部做，但一个重点：避免AI（ChatGPT Chat）执行力不足，简化 24. Security、Recovery 与 Release Governance 的设计，在ChatGPT chat能力范围内设计。第一阶段不做过分控制的设计，简化成一人使用的项目： 企业主一人或CPA一人管多家公司。你的问题：Wave或其他软件记账，TFAI不记账；WPA要保留，个人家庭不在这个项目内，不用管2025年有什么，按Yearly-intake设计。

| ID | Directive (English rendering) | Derived requirements | State |
|---|---|---|---|
| OD-012 | This time the whole original design is to be built (all of it, delivered in releases). | All retained requirements receive a release; DEFER no longer means "not planned" (Release Roadmap) | APPLIED_IN_PROPOSAL |
| OD-013 | Phase 1 has no over-controlled design and is a single-operator product: one business owner, or one CPA managing several companies. | SET-001, SET-012, SET-013 | APPLIED_IN_PROPOSAL |
| OD-014 | Wave or other software keeps the books; TaxFinanceAI does not keep the books. (Answers Doc 3 Q-02.) | CORE-003, CORE-004, AR-007, LED-*, PST-* | APPLIED_IN_PROPOSAL |
| OD-015 | Workpapers (WPA) are kept. | TAX-*, CLS-003, UI-007 | APPLIED_IN_PROPOSAL |
| OD-016 | Personal and family records are not in this project. (Answers Doc 3 Q-04.) | TAX-013, SHL-010 | APPLIED_IN_PROPOSAL |
| OD-017 | Do not design around which 2025 documents exist; design Yearly-Intake. (Answers Doc 3 Q-05 and Q-06.) | YIN-001…YIN-007 | APPLIED_IN_PROPOSAL |
| OD-018 | Avoid relying on what ChatGPT Chat cannot execute; simplify the design of Security, Recovery and Release Governance so it stays within ChatGPT Chat's capability. | AI-001, AI-012…AI-024 (runtime frozen), OPS-001…OPS-006 | APPLIED_IN_PROPOSAL |

### 3.2 Body of the "Continue BRS Re-review" instruction (same message)

| ID | Directive | Derived | State |
|---|---|---|---|
| OD-019 | U01–U10 and U12 agreed; U11 deferred; incorporate OD-001…OD-011; OD-007 itemization; single CPA role; Yearly-Intake replaces All-Intake as a routine function. | REL-001, REL-006, SET-002, YIN-* | APPLIED_IN_PROPOSAL |
| OD-020 | Preserve Owner directives separately from independent reviewer recommendations in all governing documents. | This register; REL-008 | APPLIED_IN_PROPOSAL |
| OD-021 | Claude owns all routine design, development and engineering; Claude and ChatGPT do technical testing together, with ChatGPT independent; minimize Owner participation. Do not ask the Owner to run commands, transfer documents between AIs, prepare test data, run tests, troubleshoot, copy review records or maintain the repository. Escalate only material business decisions, authorizations, costs, unresolved conflicts or significant production risk. | OPS-002, OPS-004; Engineering Responsibility Matrix | APPLIED_IN_PROPOSAL; partly refined by OD-022 |
| OD-023 | Authorization boundary for this work: BRS re-review, reconciliation, proposed documents and GitHub review records only. Not authorized: unapproved product implementation, production database changes, production deployment, merge to main without Owner authorization, paid API use or added cost, removal of mandatory financial controls, final acceptance of a revised BRS on the Owner's behalf. Keep the production version stable. | Applies to this work package | RECORDED |

### 3.3 Review-round protocol (12:50:43 UTC)

Verbatim:

> 我的回复没有回应？还是你再等ChatGPT读完doc2之后？以后你和ChatGPT之间的审核，每一轮的第一个prompt由我交给ChatGPT，它做完返回，你再继续，这一段自动化，也即是说自动化只在一轮一次gate。

| ID | Directive (English rendering) | Derived | State |
|---|---|---|---|
| OD-022 | From now on, in every Claude↔ChatGPT review round the Owner gives the first prompt of the round to ChatGPT; ChatGPT completes it and returns it (to GitHub); Claude then continues. Everything inside the round is automated; each round has exactly one Owner gate. | OPS-004; Engineering Responsibility Matrix §3 | RECORDED; refines OD-021 ("do not use the Owner as the bridge") for the start of each round only |

### 3.4 Mailbox folders for email intake (15:18:20 UTC)

Verbatim:

> 还在做吗？增加：Hotmail/Gamil邮箱相关文件夹@Corp下/Banking/CPA/CRA/Invoice，这个结构在setting定义，TFAI项目只读这几个文件夹，每次从上一次处理的邮件继续处理。Invoice邮箱将发票转换成文件存在Drive。

| ID | Directive (English rendering) | Derived | State |
|---|---|---|---|
| OD-024 | For Hotmail (Outlook.com) or Gmail mailboxes, the relevant folders are under @Corp: /Banking, /CPA, /CRA, /Invoice. This structure is defined in Settings. TaxFinanceAI reads only these folders. Each run continues from the last processed email. For the Invoice folder, invoices are converted into files and stored in Drive. | EML-011, EML-012, EML-013 (with EML-001, EML-008) | APPLIED_IN_PROPOSAL (delta after the REV-002 request) |

Note: "reads only these folders" limits the read scope. Sending approved invoices (OD-006, EML-009) stays a separately authorized permission and does not widen what is read.

### 3.5 Owner clarifications recorded in TFAI-RR-S1-REV-002 §4

Source: TFAI-RR-S1-REV-002, PR #16 comment 7625295461, §4, stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-002.md`. The reviewer records these as the Owner's two explicit clarifications given in ChatGPT on 2026-12-11, separate from its findings, and asked the builder to assign directive IDs. The texts below are copied from that record (the Owner's original wording in ChatGPT is not in GitHub). The reviewer's implementation guidance in the same section is **not** part of the directives; it is applied in the proposed requirement texts as reviewer advice.

| ID | Directive (as recorded by the reviewer) | Derived | State |
|---|---|---|---|
| OD-025 | "When a CPA operates on behalf of a client company, a separate written authorization is the basis of the CPA's approval authority. An electronic copy of the authorization is placed in Inbox. TaxFinanceAI only records it. The project does not issue or create that external authorization." Resolves OQ-02. | SET-013, GATE-006, SET-002; BRS §3.1, §9 | APPLIED_IN_PROPOSAL; amended by OD-052 (record-only, no approval gating) |
| OD-026 | "Reading email from Gmail and Outlook.com is authorized through the respective connector acting on delegated authority." | EML-001, EML-008, EML-011…EML-013, SRC-001, SRC-002; BRS C08 | APPLIED_IN_PROPOSAL |

Relation to OD-024: OD-026 says how mail is read (the provider's connector on delegated authority); OD-024 says what is read (only the mapped @Corp folders, read-only, from the last processed message). Neither authorizes sending; sending stays separately authorized (EML-009).

### 3.6 Owner directives recorded in TFAI-RR-S1-REV-003 §5

Source: TFAI-RR-S1-REV-003 (final Stage 1 review), PR #16 comment 7626646938, §5 and §6, stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-003.md`. The reviewer recorded these as the Owner's directives with provisional IDs OD-027…OD-034; the IDs are kept as given (no collision). The texts below summarize the record faithfully; the full wording is in the stored record. The reviewer's own clarifications inside the same section (for example on tax-only differences) are reviewer advice, not directives.

| ID | Directive (summary of the recorded text) | Derived | State |
|---|---|---|---|
| OD-027 | CPA adjusting entries are recorded in the CPA reports; the authoritative ledger is adjusted offline and its report files are updated. Workflow: CPA report → identify ledger differences → offline adjustment of the external ledger → updated ledger report files → re-import → verification and reconciliation. TaxFinanceAI keeps no separate authoritative CPA adjustment ledger and posts nothing automatically. Resolves OQ-03 | LED-004, LED-008; BRS §8.1, §9 | APPLIED_IN_PROPOSAL |
| OD-028 | Support preparation of CPA authorization documents from templates and company/CPA profile information: draft generation, external signing, signed electronic copy stored in the Inbox. The signed authorization is the basis of authority; generation grants none. No e-signature platform or complex workflow. Amends OD-025 to that extent | SET-014, SET-013 | APPLIED_IN_PROPOSAL; amended by OD-052 (record-only, no approval gating) |
| OD-029 | R1 web management does not need email-folder configuration. Email source settings, connector references, folder mappings and processing rules live in the project Settings/Profile configuration files; company-specific configuration and delegated authorization are preserved; no plaintext credentials or tokens in profile files | EML-011, SET-008, UI-012 | APPLIED_IN_PROPOSAL |
| OD-030 | Scheduled backups produce actual backup files stored in Google Drive; provider point-in-time recovery may supplement but not replace them. Architecture defines format, scope, frequency, retention, protection and restoration; automated with integrity verification; no needless duplication of originals already in Drive | OPS-009, OPS-003, NFR-006 | APPLIED_IN_PROPOSAL |
| OD-031 | Yearly-Intake runs for an explicitly designated company fiscal year (start and end dates), never assumed January–December; supports fiscal years spanning calendar years and short periods; statutory reporting periods (payroll, information returns, GST/HST) kept separately | YIN-009, YIN-001 | APPLIED_IN_PROPOSAL |
| OD-032 | R2 parking: evidence from Drive Inbox files and authorized Gmail/Outlook.com intake; parking service date recorded separately from email received date and payment date (prefer the evidence; never assume email date minus one day); net before HST, HST and tax status, gross, source, date, vehicle or purpose reference; monthly detail, totals and ledger posting instructions; duplicate detection across Drive and email; no assumed HST or ITC eligibility | VEH-018, VEH-011 | APPLIED_IN_PROPOSAL |
| OD-033 | Single-operator simplified control model: no multi-level approvals or extra roles; no separate approval for routine intake, extraction, validation, deterministic calculation or draft reports; single or eligible batch approval for consequential actions; reuse existing controls; recoverable task state with timeout, cancellation, restart and retry; local exceptions never block unrelated work; essential isolation, authorization, integrity, evidence, duplicate prevention and recovery kept; no procedural or technical deadlocks | CORE-015, AI-029…AI-031, OPS-007, OPS-008, UI-012 | APPLIED_IN_PROPOSAL |
| OD-034 | REV-003 is the final independent review round for Stage 1. Claude incorporates the corrections and directives, updates the governing documents, records the exact corrected commit and the disposition of each item in GitHub, concludes Stage 1 without REV-004, and proceeds to Stage 2 architecture within the established authorization boundaries. Not production acceptance; no implementation, paid service, deployment, financial action or scope expansion authorized | Stage 1 Completion Record; BRS status and §9 | APPLIED |

### 3.7 Owner directives recorded in TFAI-RR-S2-REV-001 §3

Source: TFAI-RR-S2-REV-001 (Stage 2 round 1), PR #17 comment 7634350396, §3, stored unchanged as `docs/reviews/independent/TFAI-RR-S2-REV-001.md`. The record states the Owner approved these directions and the review submission. IDs OD-035…OD-042 continue OD-034 without collision. Summaries below; full wording in the stored record. The reviewer's findings S2R1-01…08 are not directives.

| ID | Directive (summary of the recorded text) | Derived | State |
|---|---|---|---|
| OD-035 | CPA installations: common Inbox with one registered subfolder per client and matching Processed subfolders; Settings and Exports may be organized by client; stable folder identities mapped to company ids; existing Drive permissions and RLS; no forced migration or bespoke file system | SRC-009 | APPLIED_IN_PROPOSAL |
| OD-036 | Keep the Owner/User mail structure; for CPA add a Client folder (for example @Corp/Client), routed to the client by evidence and mapping; ambiguous assignment is a local exception; no per-client mailbox subfolders; read-only and incremental rules apply | EML-014, EML-011 | APPLIED_IN_PROPOSAL |
| OD-037 | Deployment profiles: a maintainer who also uses the product has production and development/QA environments; an ordinary Owner/User or CPA has one production database; prefer Neon native isolation; temporary isolated recovery environment allowed; no permanent second database mandated | OPS-010, OPS-006 | APPLIED_IN_PROPOSAL |
| OD-038 | Yearly-Intake permits a configurable retrieval start before the fiscal-year start; retrieval range distinct from attribution period; no duplication or cross-period posting; no fixed lookback limit | YIN-010 | APPLIED_IN_PROPOSAL |
| OD-039 | Each company has its own fiscal year on any month-end, including cross-calendar and short or special periods; no calendar-year or CPA-wide year-end assumption; statutory periods kept distinct | YIN-009 | APPLIED_IN_PROPOSAL |
| OD-040 | ChatGPT independently executes and verifies recovery drills in the test environment within its authorized tools; Claude designs, implements, builder-tests and fixes; BLOCKED or NOT_EXECUTED recorded if unavailable; no production data, keys or restore authorized | OPS-003 | APPLIED_IN_PROPOSAL |
| OD-041 | Simplified AI execution control for a single operator: existing account, connector and database controls, a practical durable handoff record, native transactions, existing duplicate and approval protection; no new provider authentication service, distributed locking, scheduler, lease manager or workflow engine; honest documentation of limits | AI-029…AI-032 | APPLIED_IN_PROPOSAL |
| OD-042 | Native platform controls first; minimal custom control code; configuration over customer-specific development; local exceptions stay local; target zero additional cost; explicit authorization for any new material cost or production action | CORE-015; architecture | APPLIED_IN_PROPOSAL |

### 3.8 Owner decision D-S3-01 (Stage 3, 22:13 UTC)

Source: the Owner's message in this project's thread "Re-review requirements, architecture and design" on 2026-12-11 22:13:07 UTC, answering decision D-S3-01 of Functional Design TFAI-FD-S3-001 rev 0.3 §13 (option A). English rendering of the Owner's words: "A: if the parse result is deterministic and has passed automatic validation (for example the statement balance reconciles), use it directly." This is an Owner decision, not a reviewer finding.

| ID | Directive | Derived | State |
|---|---|---|---|
| OD-043 | An extracted value may be used in a proposal or workpaper line without a separate confirmation when it was produced by a deterministic parser from a BOUND extraction record and passed automatic validation (for example, the statement balance reconciles). Values from OCR or AI extraction, or from UNBOUND records, need the operator's confirmation. The Owner Gate still approves every consequential proposal | INT-015 acceptance criterion; INT-016 | APPLIED_IN_PROPOSAL |

### 3.9 Owner directives with the instruction to continue Stage 3 (23:10 UTC)

Source: the Owner's message in this project's thread "Re-review requirements, architecture and design" on 2026-12-11 23:10:34 UTC, verbatim: "继续，增加2个重点：1.PWA界面的艺术感，多颜色，触摸操作和人性化交互界面的设计；2.独立增加一个动态随时可修改的加载文件（resource），以便修改或增加AI指令，临时更正错误，提升项目执行力，在下一版升级时吸收动态的需求". English rendering: "Continue, and add two key points: 1. the design of a PWA interface with artistic quality, multiple colours, touch operation and a humane interaction design; 2. separately add a dynamic loaded file (resource) that can be modified at any time, so that AI instructions can be changed or added and errors temporarily corrected, to improve the project's execution, with the dynamic requirements absorbed at the next version upgrade." These are Owner directives, not reviewer findings.

| ID | Directive | Derived | State |
|---|---|---|---|
| OD-044 | The web interface is designed as an installable PWA with an artistic, multi-colour visual design, touch operation and a humane (people-friendly) interaction design | UI-013 (amended), UI-014, UI-015 (new, R1); FD-S3-001 FU-11 | APPLIED_IN_PROPOSAL; amended by OD-047 |
| OD-045 | A separate, dynamic resource file, editable at any time and loaded at run time, carries added or changed AI instructions and temporary corrections of errors; its entries are absorbed into the product at the next release upgrade | AI-033 (new, R1); FD-S3-001 FU-12 | APPLIED_IN_PROPOSAL; amended by OD-048; file format amended by OD-062 (Google Doc instead of YAML, D-05) |

### 3.10 Owner directives recorded in TFAI-RR-S3-REV-003 §3 (Owner-confirmed final Stage 3 round)

Source: REVIEW-RECORD TFAI-RR-S3-REV-003, PR #17 comment 7641761833 (posted by the Owner's account 2026-12-12 01:54:57 UTC), §3 "Owner directives (Owner-confirmed; not reviewer findings)", stored unchanged at `docs/reviews/independent/TFAI-RR-S3-REV-003.md`. The record also states the Owner's direction that this is the final Stage 3 design review round (no REV-004). Short forms below; the record holds the full texts. Reviewer findings S3R3-01…04 in the same record are not entered here.

| ID | Directive (short form of the record) | Amends | Derived | State |
|---|---|---|---|---|
| OD-046 | On-demand file intake: intake runs when the AI chat (ChatGPT or Claude) requests it, from the PWA "Process Inbox", after an explicit upload, or as Yearly-Intake for a company/period/history; Apps Script executes it; periodic Inbox scanning optional and OFF by default; no frequent empty polling; H-2 evidence, deduplication, restart recovery, isolation and local exceptions kept; scheduled database backups unchanged; platform limits documented and V-01…V-05 revised | FU-2 (15-minute scan) | INT-016 (amended); FD FU-2 | APPLIED_IN_PROPOSAL |
| OD-047 | Classical European dark PWA theme (deep navy/walnut, antique gold or brass accents, muted green and burgundy, ivory text, classical serif headings, legible body and numeric type; palette is a suggestion), optional accessible light theme; touch interaction, explicit consequential confirmation, contrast, text state labels and reduced motion kept; clickable prototype before UI implementation; configurable company logo shown prominently, default TaxFinanceAI branding, company-scoped for CPA clients; the reference customer's logo is an Owner-supplied configuration asset, not hard-coded; synthetic placeholder in repository examples | OD-044, FU-11 | UI-014 (amended), UI-016 (new); FD FU-11 | APPLIED_IN_PROPOSAL; logo source amended by OD-063 (upload in the PWA) |
| OD-048 | AI edits and maintains `00-Settings/tfai-instructions.yaml` (add, refine, consolidate, retire, keep history, absorb at release) without per-edit Owner approval; the Owner keeps authority over material scope, financial rules and authorization; task pinning, release dispositions, audit, untrusted-document boundary and server-side controls kept | OD-045, FU-12 | AI-033 (amended); FD FU-12 | APPLIED_IN_PROPOSAL; file format amended by OD-062 (Google Doc instead of YAML, D-05) |
| OD-049 | AI-managed live issue log using GitHub Issues and the Engineering Knowledge Base (suggested `Engineering_Knowledge/06-Known_Issues/Issue_Log.md`), with defined fields; temporary instructions linked to issues, permanent fixes to regression evidence; only publishable, synthetic or anonymized evidence in GitHub | — | OPS-011 (new); FD FU-13 | APPLIED_IN_PROPOSAL |
| OD-050 | Simplified AI task write control for a single-operator installation: reuse native account authorization, database transactions, task id, current task version, checkpoint, status, idempotency, Owner Gate and company isolation; no identity service, distributed lock manager, redundant generation controls, scheduler or workflow engine; switching hosts updates the current task version and checkpoint; stale results never overwrite current records | FU-6 | AI-029, AI-030 (amended); FD FU-6 | APPLIED_IN_PROPOSAL |
| OD-051 | AI executes routine technical testing, maintenance and upgrades: Claude designs, implements, fixes, writes migrations and unit/integration/regression tests and maintenance documents; ChatGPT verifies independently, runs recovery drills and release-readiness validation within its tools; AI keeps test results, failure evidence and the issue log; Owner involvement limited to account-holder authorization, business decisions, material scope/cost decisions and production/release authorization; unavailable execution recorded as BLOCKED/NOT_EXECUTED | — | OPS-012 (new); FD FU-14; Engineering Responsibility Matrix | APPLIED_IN_PROPOSAL |

### 3.11 Owner decisions of the consolidated instruction on the Codex review (2026-12-12 13:25 UTC)

Source: the Owner's message in the project thread, 2026-12-12 13:25 UTC, "TaxFinanceAI — Consolidated Owner Instructions, Independent Codex System Analysis, Design Corrections and R1 Development Preparation" (§1 "Binding Owner decisions"), which supersedes the Owner's two earlier prompts on that review; and the Owner decisions recorded in REVIEW-RECORD TFAI-RR-S3-CODEX-001 §1 (branch `docs/codex-s3-review-001`, commit `778aac1`, stored unchanged at `docs/reviews/independent/TFAI-RR-S3-CODEX-001.md`). The Codex findings themselves (CX-03…CX-18) are reviewer recommendations and are not entered here; they are answered in `stage3/TFAI_ReReview_S3_CODEX001_Response.md`.

| ID | Directive (short form; the message is authoritative) | Amends | Derived | State |
|---|---|---|---|---|
| OD-052 | CX-01 CANCELLED. CPA authorization is record-keeping only: the system records the CPA authorization document, the company association, the document reference and its history. No authorization approval workflow, activation procedure, additional approval layer, per-transaction engagement approval or authorization management module. The existing consequential financial confirmation requirements stay | OD-025, OD-028 (their "basis of approval authority" gating) | SET-013, SET-014, GATE-006 (amended) | APPLIED_IN_PROPOSAL |
| OD-053 | CX-02 CANCELLED. Customers get no AI provider selection right: no customer-specific provider selection interface, approval workflow or vendor selection machinery. The operator uses the supported AI hosts (Claude, ChatGPT) as operations need. Authenticated access, connection revocation, company isolation and data access controls stay; switching AI hosts never expands the operator's authorized access | AI-026 and NFR-018 (per-company provider authorization) | AI-026, AI-032, NFR-018 (amended); AD-11 | APPLIED_IN_PROPOSAL |
| OD-054 | Bank and credit-card account numbers: store and display only the last four digits, as four-character text with leading zeros kept; internal account ids identify accounts; equal last four digits never merge or confuse accounts. Original statements and verified Processed copies stay in the Owner's Google Drive; Neon keeps the extracted structured data (internal account id, last four, institution and description, transaction dates and amounts, currency, opening and closing balances, statement periods, reconciliation results, source file references and integrity hashes), never complete account numbers, original files or unnecessary copies of their full content. No extra privacy products or customer approval procedures; complete account numbers and original contents must not be retained in logs, exceptions, audit records or backups | — | NFR-020 (new); INT-002, INT-015 (amended); FD FU-3, FU-15 | APPLIED_IN_PROPOSAL |
| OD-055 | Neon keeps at most ONE backup set for the installation, including a set being materialized; every historical set is kept in the Owner's Google Drive with the retention 14 daily, 8 weekly, 12 monthly, 7 yearly (one set may count for several classes). Before replacing the Neon set: verify that the previous complete set exists and is readable in Drive (marker, manifest, file integrity), keep the previous Drive recovery point, release the previous Neon storage before materializing the next, never let two sets occupy Neon. A failed new set leaves the previous Drive set available; the newest complete and newest restore-verified sets are protected. Only lightweight backup metadata, history and audit stay in Neon. Verify the real free-tier storage allowance and measure total storage; if one set cannot fit, provide a zero-additional-cost direct export to Drive; never upgrade to a paid plan automatically | OD-030 (staging), FD rev 0.5 §8 | OPS-009, NFR-006 (amended); AD-06; FD FU-7; TFAI-BDR-S3-001 | APPLIED_IN_PROPOSAL |
| OD-056 | Complete disaster recovery from Google Drive, assuming the original Neon database and its backup metadata are lost: Drive backup files, the matching release and migrations, the Owner-controlled offline recovery private key and a new isolated Neon database; the 18-step procedure of the message; no copy of the backup archive into the new database merely to restore; the existing database is preserved until a verified replacement exists; an executable AI-followable runbook; drills with synthetic data and test keys; measured storage, recovery time, RPO and RTO; production recovery needs separate Owner authorization | OD-040 (drill), FD rev 0.5 §9 | OPS-003, NFR-006 (amended); AD-08; FD FU-8; TFAI-BDR-S3-001 | APPLIED_IN_PROPOSAL |
| OD-057 | Scope of the Codex-review work: system analysis, design corrections, documentation, requirements reconciliation, implementation planning, synthetic prototypes and synthetic feasibility checks, and commit/push of these to the development/documentation branch are authorized. Not authorized: formal R1 product coding, production data access or change, deployment, paid services or new material cost, release publication, merge to main, final acceptance. No new general Stage 3 review round. The four blocking findings CX-03…CX-06 are resolved before formal R1 coding; the R1 business design (Yearly-Intake, banking and reconciliation, external ledger, supplier documents, historical tax information, financial integrity and exceptions) is completed within the release boundaries; the PWA prototype is presented before UI implementation; the work-packet plan WP-00…WP-10 is the starting sequence. The Owner moves the repository from `walter-luo` to `TambitionGroup` before development starts | — | FD rev 0.6; R1 work-packet plan; R1 readiness statement | APPLIED_IN_PROPOSAL |

### 3.1 Reconciliation of the items named in the Owner's instruction of 2026-12-12 (OD-052…OD-056)

Earlier text is kept in each document (register column Text_Change, "Rev 0.6 (…)" paragraphs in the decision register, the FD revision history), so the history of every item stays readable.

| Item | Directive | New state (rev of the document) |
|---|---|---|
| SET-013 | OD-052 | CPA authorization document recorded with company, document reference and history; no approval gating (register rev 0.9) |
| SET-014 | OD-052 | Draft generation from templates kept; the signed copy is a record only (register rev 0.9) |
| GATE-006 | OD-052 | Consequential confirmations unchanged; no CPA activation or engagement approval (register rev 0.9) |
| AI-026 | OD-053 | No per-company provider authorization; data-category limits and company isolation kept (register rev 0.9) |
| AI-032 | OD-053 | Host switch never widens the operator's access; no customer provider choice (register rev 0.9) |
| NFR-018 | OD-053 | REDUCED to authenticated host access, revocation and isolation (register rev 0.9) |
| INT-002 | OD-054 | Account identity by internal id plus last four digits (register rev 0.9) |
| INT-015 | OD-054 | Statement extraction stores last four digits only; originals stay in Drive (register rev 0.9) |
| NFR-020 | OD-054 | New: last-four rule, no full numbers in logs, exceptions, audit or backups (register rev 0.9) |
| OPS-003 | OD-056 | Full disaster recovery from Drive by the 18-step runbook; drills with synthetic data and test keys (register rev 0.9; BDR §11, §12) |
| OPS-009 | OD-055 | At most one backup set in Neon; Drive retention 14/8/12/7 (register rev 0.9; BDR §4, §5) |
| NFR-006 | OD-055, OD-056 | Recovery point is the newest complete Drive set; RPO/RTO measured in drills (register rev 0.9; BDR §12) |
| AD-05 | OD-054 (with CX-10) | Rev 0.6: per-format reading rules; account numbers captured as last four digits, other digit runs masked before storage (decision register rev 0.6) |
| AD-06 | OD-055 | Rev 0.6: single staged set, release after Drive verification (decision register rev 0.6; AD-23) |
| AD-08 | OD-056 | Rev 0.6: recovery from Drive alone into a new isolated database (decision register rev 0.6) |
| AD-11 | OD-053 | Rev 0.6: host label is a record only; no provider policy per company (decision register rev 0.6) |
| FU-2 | OD-052, OD-053 | Intake and situation tables; no CPA or provider gating (FD rev 0.6 §3) |
| FU-3 | OD-054 | Format table and account-number rules (FD rev 0.6 §4; FU-15) |
| FU-7 | OD-055 | Replaced by a summary pointing to TFAI-BDR-S3-001 (FD rev 0.6 §8) |
| FU-8 | OD-056 | Restore and recovery per TFAI-BDR-S3-001 §10…§12 (FD rev 0.6 §9) |

### 3.12 Owner requirements of the re-baseline (2026-12-16 05:06 UTC)

Source: the Owner's message in the project thread "Re-baseline and review functional design", 2026-12-16 05:06 UTC (Step 2, "Owner requirements"). The message is in English; the directive column copies it. Requirement texts derived from it are in TFAI-RB-02 §4 (`docs/rereview/rebaseline/`) and in the register (rev 0.10). The Owner approved the derived proposals and decisions D-01…D-13 as recommended on 2026-12-16 10:02 UTC (`governance/decisions/TFAI-DEC-REBASELINE-001.md`).

| ID | OR | Directive (the Owner's words) | Amends | Derived requirements | State |
|---|---|---|---|---|---|
| OD-058 | OR-01 | Scope statement: Wave (or other software) keeps the books. TaxFinanceAI covers all company finance and tax work outside bookkeeping, including bank/card statement to ledger reconciliation and T2 draft preparation. Filing is done by the CPA; the system never files. | CORE-003 | CORE-003, CORE-016 | APPLIED_IN_PROPOSAL |
| OD-059 | OR-02 | Input formats: invoices, bank and card statements, and government documents, in PDF, JPG, Excel, Word, CSV, and HTML email with attachments, including files stored in Google Drive. JPG/OCR amounts require Owner confirmation before use. Every statement read must verify opening and closing balances; any mismatch is reported, never silently accepted. | OD-004, OD-043 (scope widened) | INT-001, INT-015, INT-017, INT-018, BNK-003 | APPLIED_IN_PROPOSAL |
| OD-060 | OR-03 | Daily log / persistent memory: kept in my Google Drive, not in the public repository. Records daily operating events, current status, open items, unfinished work and planned items. Read at the start and written at the end of every work session; this rule goes into the project instructions. | — | OPS-013; project instructions V3.0; location by D-10 | APPLIED_IN_PROPOSAL |
| OD-061 | OR-04 | PWA interface: simple and easy to operate, with a European dark-toned artistic aesthetic. Prompts concise but sufficient. Every input field is validated by data type and business meaning and blocks invalid input as it is typed (example: a numeric field rejects letters; a field whose first digit cannot be 0 rejects a leading 0). Derive a complete field rule table for my review. Validation is enforced on both front end and back end. | OD-044, OD-047 (refined) | UI-014, UI-017, UI-018; field rule table `docs/design/TFAI_PWA_Field_Rule_Table.csv` | APPLIED_IN_PROPOSAL |
| OD-062 | OR-05 | Instance data documents use Google Docs, not Markdown, because ChatGPT can read and create but not edit .md files. Governance files that do not change in operation stay in Markdown. | OD-045, OD-048 (file format; refined by D-05) | OPS-014; AI-033 | APPLIED_IN_PROPOSAL |
| OD-063 | OR-06 | PWA allows uploading and selecting a company logo. | OD-047 (logo source) | UI-016 | APPLIED_IN_PROPOSAL |
| OD-064 | OR-07 | Owner Compensation Optimizer: using the current year's actual profit, compare salary/dividend mixes and calculate corporate tax, personal tax and CPP (employer and employee) for each; recommend the mix with the lowest total burden and show the calculation basis and CRA rule or rate source for every figure. Advisory only; reviewed by the CPA. | PLN-003 (salary/dividend part); limits by D-08 | PLN-008, PLN-009 | APPLIED_IN_PROPOSAL |
| OD-065 | OR-08 | Compliance calendar: generated from the company's fiscal year-end and tax registration status, covering HST, T2, tax instalments and payments, T4 and T5 deadlines. Each deadline cites its official CRA source and can be updated when rules change. Deadlines are created and kept current as tasks in Todoist. | TAX-012 (deadline part); path by D-09 | TAX-026, TAX-027, TAX-028 | APPLIED_IN_PROPOSAL |
| OD-066 | OR-09 | One-click CPA delivery package: trial balance, general ledger, adjusting entries, all source documents, and a traceability note for every figure, in formats CPAs commonly use. Bring this forward from its deferred position. | CLS-003 (R4 → R2); formats by D-11 | CLS-003 | APPLIED_IN_PROPOSAL |
| OD-067 | OR-10 | Figure traceability: every figure on every report and working paper traces to its source records and to the rule or rate used. | DOC-005 | NFR-021, DOC-005 | APPLIED_IN_PROPOSAL |
| OD-068 | OR-11 | Clean start, Owner-controlled reset and yearly intake: (a) The system never deletes data on its own. (b) The Owner may issue a reset command for an instance. Before executing, the system automatically backs up the full instance to the Owner's Google Drive, verifies the backup is complete and readable, shows what will be cleared, and requires a second explicit Owner confirmation. Only the Owner can issue it. Every reset is logged with time, scope and backup location. This replaces the current blanket no-deletion rule for Owner-issued resets only. (c) A fresh start may also be done by creating a new empty instance; unused old instances are archived or deleted only by Owner command, with the same backup-first rule. (d) Yearly intake of prior filed years (records plus the CPA-prepared T2) is used as an acceptance run, with every difference against the filed return reported. | NFR-013; OD-055 rotation kept as standing policy (D-07); "instance" = company in the product, installation by runbook (D-06) | NFR-013, OPS-015, OPS-016, YIN-011 | APPLIED_IN_PROPOSAL |
| OD-069 | OR-12 | Shareholder loan monitoring: read Wave data, track the shareholder loan account, and warn before any balance owed to the company reaches the CRA repayment deadline. | SHL-001…SHL-004 (release) | LED-010, SHL-011 | APPLIED_IN_PROPOSAL |
| OD-070 | OR-13 | Single-user scope: the product has one user role. One user (the company Owner, or one CPA) may manage many companies, for example 100 client companies. Each company's data is fully isolated, and the user switches between companies from one company selector. Do not build staff accounts, multiple roles, reviewer levels or approval hierarchies. Identify any existing multi-user features (member invitations, membership changes, roles) and propose whether to remove, freeze or keep each one, for my decision. | OD-003 (single CPA role → single user role); SET-012.D removed; dispositions by D-04 | SET-001, SET-002, SET-012, SET-013, SET-014, SET-015, GATE-006 | APPLIED_IN_PROPOSAL |

### 3.13 Decisions D-01…D-13 on the re-baseline plan (2026-12-16 10:02 and 10:08 UTC)

The Owner approved the thirteen decisions of TFAI-RB-03 §3 as recommended ("按建议批准", 10:02 UTC) and, after the history scan, chose "Accept and merge as planned" (10:08 UTC). The decisions are recorded in `governance/decisions/TFAI-DEC-REBASELINE-001.md`; those that refine a directive are named in the "Amends" column of §3.12 (D-04, D-05, D-06, D-07, D-08, D-09, D-10, D-11). Release order D-12 is applied in the Release Roadmap rev 0.7.

### 3.14 Review scope of baseline v1.0 (2026-12-16 11:23 UTC)

| ID | Directive (the Owner's words, then translation) | Amends | Derived | State |
|---|---|---|---|---|
| OD-071 | "我要做什么？需求和架构不再审了，只审核功能，然后就进入开发" ("What do I need to do? Requirements and architecture are not reviewed again; only the functional design is reviewed, then development starts.") | D-03 (review scope narrowed from "the OR amendments and the consolidated FSD" to the functional design) | Independent review of FSD 1.0 and its acceptance criteria only; the register, Product Master BRS, roadmap and architecture enter baseline v1.0 on the Owner's approval without another independent review; development starts after that approval under D-13 | APPLIED |

### 3.15 Interface languages and currencies (2026-12-21 00:19 to 00:43 UTC)

Asked whether the web and PWA interface shows Chinese or English alone or both at once, the Owner answered in the project chat. The baseline had no interface-language requirement (FSD 1.0 asks only that each message be in plain language; the field rules and messages exist in English only). Six minutes later the Owner widened the answer (OD-073) and added that income, too, comes in several currencies (OD-074) and that amounts are converted at the rate of the transaction date (OD-075), then chose the weekend and holiday rate and asked that key Canadian tax terms always stay in English beside the chosen language (OD-076). At 00:43 UTC the Owner withdrew the language changes of OD-073 and OD-076 and kept OD-072 (OD-077).

| ID | Directive (the Owner's words, then translation) | Amends | Derived | State |
|---|---|---|---|---|
| OD-072 | "PWA和网页界面中英二选一，内部只有英文" ("The PWA and the web interface offer Chinese or English, one of the two at a time; internally English only.") | OD-044, OD-047, OD-061 (interface); the repository-English rule is unchanged | A language switch in the PWA and the web views (English or Simplified Chinese, one shown at a time, the user's choice kept); labels, prompts, validation and error messages, help text and generated user-facing views in the chosen language; everything internal stays English only: stored data, codes and error codes, tool names and parameters, logs, audit records, the repository and its documents. Placed in the PWA work of R1b part 2 (WP-08, not yet authorized); the FSD and the field rule table gain the Chinese texts when that packet is planned | RECORDED; amended by OD-073, which OD-077 withdrew: OD-072 stands as written |
| OD-073 | "这是加拿大Tax，金额都是加元为主，发票像Wave那样支持多种货币。内部全部使用英文，PWA和网页显示支持选文字，包括英，法，中，印度，不是每个界面选，在setting统一选。" ("This is Canadian tax: amounts are mainly in Canadian dollars; invoices support several currencies, as Wave does. Internally everything is in English. The PWA and web display let the user choose the language, including English, French, Chinese and Indian; not chosen per screen, but once in the settings.") | OD-072 (four display languages instead of two; one choice in the settings) | Display languages English, French, Simplified Chinese and one Indian language (which one is PENDING the Owner's answer; Hindi is the likely reading, not assumed), chosen once in the settings and applied to every screen of the PWA and the web views; internals English only as in OD-072. CAD is the base and reporting currency; customer invoices may be issued in other currencies, as in Wave (AR-005 already checks the currency of an invoice proposal; existing functional-currency setting). Placed with OD-072 in the PWA work of R1b part 2 (WP-08); the invoice currency part goes with the invoicing release (AR) | Language parts (four languages, the settings selector, the Indian language) WITHDRAWN by OD-077; the currency parts (CAD base, invoices in several currencies) stay RECORDED; amended by OD-074 |
| OD-074 | "收入也有多种货币" ("Income also comes in several currencies.") | OD-073 (several currencies for income as well as invoices) | Revenue receipts and customer invoices may be in currencies other than CAD; amounts are converted to the CAD base with a traced rate (the WP-05 foreign-currency rules for bank lines already apply: statement settlement, recorded evidence or a confirmed rate rule, never an invented rate). Placed with the invoicing and revenue work (AR) of a later release | RECORDED; amended by OD-075 |
| OD-075 | "汇率也交易日期实时汇率换算" ("The exchange rate too: convert at the actual rate of the transaction date.") | OD-074 (the conversion rate) | A foreign-currency amount is converted to CAD at the rate of its transaction date. Builder reading, not the Owner's words and to be confirmed with the official CRA source and its retrieval date when the packet is planned: the Bank of Canada daily rate for that date, cited with source and retrieval date; where the bank or card statement shows the actual converted amount (settlement evidence), that amount is used, as WP-05 already does. A missing rate for the date is reported, never filled in. Weekends and holidays (the Bank of Canada publishes no rate then): the Owner chose, on 2026-12-21 at 00:35 UTC, the rate of the last business day before the transaction date, cited with its source and date (decision card option A, "用交易日前最近工作日"; to be confirmed with the CRA source when the packet is planned) | RECORDED |
| OD-076 | "因为是加拿大Tax，因此关键术语用英文，如果选了中文版本，那么就出现英中/法/印度。" ("Because this is Canadian tax, key terms are in English; if the Chinese version is chosen, they appear in English and Chinese / French / the Indian language.") | OD-073 (display of key terms) | In every display language other than English, the key Canadian tax and accounting terms (for example T2, GIFI, HST, CPP, shareholder loan, CCA) are shown in English with the chosen language beside them; English shows them once. A glossary of the key terms with their translations is part of the language work in WP-08 | WITHDRAWN by OD-077 |
| OD-077 | "取消变更，维持现在界面的中英二个按键选语言，但不要同时中英都使用。" ("Cancel the change; keep the interface's two buttons to choose Chinese or English, but never use Chinese and English at the same time.") | OD-073 (language parts), OD-076 | OD-072 stands as written: two language buttons, English and Simplified Chinese, one language shown at a time, never mixed (no English terms beside Chinese text); internals English only. The currency directives OD-074 and OD-075 and the currency part of OD-073 are not withdrawn by these words (the coordinator is confirming this with the Owner). Note: the interface built so far is English only; the two buttons are part of WP-08 | RECORDED |

### 3.16 Web views and Inbox folders (2026-12-23 19:39 UTC)

Stated by the Owner in the project thread on the first day of real use of production update 1, as changes for the next stage.

| ID | Directive (the Owner's words, then translation) | Amends | Derived | State |
|---|---|---|---|---|
| OD-078 | "Web的画面一点美感都没有，和PWA一样，要改深色系欧洲古典风格，同时输入字段要有马上判断和回信息，而不是确认跑到下一页出信息" ("The web screens have no beauty at all; like the PWA they must change to a dark, classical European style. At the same time the input fields must be judged at once and answer with a message, instead of the message appearing on the next page after confirming.") | OD-061 (extended from the PWA to the existing web views) | One dark classical style for every web view; each field is checked while it is typed, with its message beside it; a refusal by the server is shown on the same page, at its field, with all entries kept. The server checks stay | RECORDED |
| OD-079 | "Inbox/<公司名>/要建目录 YYYY/<种类>二级目录。我已放了全部文件，种类包括banking/investment/invoice-income/invoice-expense/Ledger-Report/Timesheet-payroll/Corporation/CPA-report/CRA-report" ("Inbox/<company name>/ must have the directories YYYY/<kind>, two levels. I have already put in all files; the kinds include banking, investment, invoice-income, invoice-expense, Ledger-Report, Timesheet-payroll, Corporation, CPA-report and CRA-report.") | OD-035 (one Inbox folder per company), folder layout of the intake | Below a company's Inbox folder the intake reads `<YYYY>/<kind>` with these nine kinds. Builder reading, not the Owner's words: the folder is a hint for sorting; period and kind are still decided by the document's own content (TAX-002), and a file or folder outside the layout is reported, never passed over in silence. Reading a file of a kind does not deliver its processing: payroll, investment statements and GST/HST returns remain for later releases | RECORDED |
| OD-080 | "新项目还不能工作，你设计好合在一起" (2026-12-23 20:03 UTC, above the request of the operations assistant to bind the agent and to send the addresses of two Drive folders. "The new project cannot work yet; design it well, combined.") | OD-035, FU-1 (binding and root registration by separate steps) | Builder reading: the first set-up of a company becomes one step for the Owner, designed together with OD-078 and OD-079 in `docs/design/TFAI_Update2_Design.md` | RECORDED; design proposed |
| OD-081 | "我选后一个画面" (2026-12-23 20:13 UTC, on the two sample screens of the update 2 design) and "不止setting，后面所有PWA都按这个风格" (20:16 UTC. "I choose the second screen." "Not only Settings: all of the PWA after this follows this style.") | OD-047, OD-061 (visual design), OD-078 | The look of the Settings sample screen is the binding visual reference for every web view and for all screens of the PWA (WP-08): walnut ground, ivory text, antique brass, framed fields in two columns with the message under each field, burgundy notice bar, serif headings. One shared style sheet. Described in `docs/design/TFAI_Update2_Design.md` section 5 | RECORDED; colours and layout amended by OD-082 |
| OD-082 | "还有一点PWA网页要尽可能多显示信息，底色带些图片，按键带图标，比如Home 放一个房子。" (2026-12-23 22:18 UTC. "The PWA pages must show as much information as possible, with pictures in the background, and buttons with icons, for example a house for Home."); "参考网页风格：https://www.sui.com/，但我要的是深色系欧洲古典风格，用一些古典 LDS教会的图片。" (22:27 UTC. "Reference for the page style: sui.com, but I want the dark, classical European style, with some classical pictures of the LDS Church."); "这个颜色字体看不清，查LDS主色调，用几张LDS Temple和大合唱的照片" (22:51 UTC, on bronze and ivory samples, with a white-on-blue button as reference. "The text cannot be read in this colour; look up the main colours of the LDS Church; use some photographs of LDS temples and of the choir."); "就这个，以LDS公开的圣殿及宗教图片为主" (23:27 UTC, on the blue samples. "This one; mainly public LDS temple and religious pictures.") | OD-061, OD-081 (colours, two-column layout) | The deep blue samples of 23:24 UTC are the binding look of every web view and of the PWA: colours of the Church's visual style guide on a deep blue ground, white text, serif headings, menu at the side, icons on menu and buttons, dense pages with pictures behind the titles. Builder rules: text contrast at least 4.5 to 1 (WCAG AA); pictures served by the product itself; only pictures whose licence allows a public repository, each with its source recorded. Pictures owned by the Church need its permission for a product or project and are not used without it | RECORDED |
| OD-083 | "PWA风格设计一个按键，可以选风格，1是最后宗教版，2是原来第一版，3是动漫版，按我的图片风格。PWA风格我不用选和审了，前二版已看过，第三版你决定。" (2026-12-24 02:18 UTC, with a picture at 02:19 UTC. "Design one button for the style of the PWA, to choose a style: 1 is the last, religious version, 2 the original first version, 3 an animation version in the style of my picture. I need not choose or review the styles any more; I have seen the first two, you decide on the third.") | OD-081, OD-082 (one binding look becomes the default of three) | A menu button "Style" in every web view, later in the PWA too, with three looks; look 1 is the default. All three pass the same contrast test. Look 3 uses original drawings: from the Owner's picture only mood and colours, no copy of its scene and no brand. The Owner gave up a further review of the looks | RECORDED |
| OD-109 | "核对通过就自动接受" (2026-12-24 06:01 UTC, the option chosen on the question "选择对账单读数以后怎样确认：自动，还是由您按键？"; its text: "银行和信用卡对账单：余额、期间、前后衔接都对上，且两次读数一致，就直接采用；有问题才找您。需要一次小更新。" "Accept automatically when it checks out." "Bank and card statements: when balances, period and continuity hold and two readings agree, they are used directly; only a problem comes to you. It needs a small update.") | OD-043, OD-059 and product rule 3, for bank and card statements only | INT-015, BNK-002, BNK-003. Every other value read by OCR or AI still needs the user's confirmation. OD-084 to OD-108 are not used here; OD-110 is the web redesign | RECORDED; built on its own branch, not merged and not deployed |

## 4. Independent reviewer recommendations (for reference, not directives)

Source: TFAI-RR-S1-REV-001 rev 1.1, Part A. The Owner agreed with the **direction** of U01–U10 and U12 (OD-019); the recommendations remain the reviewer's words.

| ID | Recommendation (short) | Priority by reviewer | Owner position |
|---|---|---|---|
| U01 | Three-level requirements baseline; scope disposition separate from delivery status | P0 | Direction agreed |
| U02 | Unified financial event model | P0 | Direction agreed |
| U03 | Standard Skill framework | P0 | Direction agreed |
| U04 | Deterministic financial rules engine with versioned rule packs | P0 | Direction agreed |
| U05 | AI provider abstraction | P1 | Direction agreed |
| U06 | Risk-based independent AI review | P1 | Direction agreed |
| U07 | Unified authorization / Owner Gate | P0 | Direction agreed |
| U08 | Evidence and financial knowledge framework | P0 | Direction agreed |
| U09 | Web/PWA, AI clients and API/MCP as complementary interfaces | P1 | Direction agreed |
| U10 | Proportionate production operations | P0 | Direction agreed |
| U11 | Advanced CPA Workspace | P2 | DEFERRED by the Owner |
| U12 | Independent release acceptance | P0 | Direction agreed |

## 5. Earlier Owner decisions still in force (context)

| Date | Decision | Reference |
|---|---|---|
| 2026-11-22 | Review-08 BRS text and AT-001…052 approved as the historical V1 baseline (SHA-256 `82bf7bb4…20114a9`) | BRS-G0 Owner approval record (private), `docs/MVP_BASELINE_RECORD.md` |
| 2026-11-25 | BRS MVP 0.2 and Architecture MVP 0.2 approved as the MVP baseline | `docs/MVP_BASELINE_RECORD.md` |
| DEV-06A…06H, ARCH-H1 | Serverless MCP architecture (Cloudflare Worker + Neon) and the H-2 Drive custody model | `governance/decisions/` |
| 2026-11-30 | Approval through chat accepted | Phase 1 records (PR #13) |
| 2026-12-11 | Phase 1 is DEPLOYED, not ACCEPTED; real use starts without manual acceptance tests; issues go to the usage issue log | PR #13 |
| 2026-12-11 | This project is development and maintenance only; real operations run in a separate project | PR #13 |

## 6. Change log

| Revision | Date | Change |
|---|---|---|
| 0.1 | 2026-12-11 | First issue: OD-001…OD-011 from REV-001; OD-012…OD-023 from the Owner's chat messages of 2026-12-11 |
| 0.2 | 2026-12-11 | OD-024: mailbox folders, read-only, incremental cursor, invoices stored in Drive |
| 0.3 | 2026-12-11 | OD-025 (CPA written authorization) and OD-026 (delegated connector mail reading), recorded from TFAI-RR-S1-REV-002 §4. REV-002 findings S1R2-01…S1R2-11 are reviewer findings and are not entered here |
| 0.4 | 2026-12-11 | OD-027…OD-034 recorded from TFAI-RR-S1-REV-003 §5; OD-025 amended by OD-028 |
| 0.5 | 2026-12-11 | OD-035…OD-042 recorded from TFAI-RR-S2-REV-001 §3 |
| 0.6 | 2026-12-11 | OD-043 (D-S3-01, INT-015 confirmation rule) recorded from the Owner's thread message of 22:13 UTC |
| 0.7 | 2026-12-11 | OD-044 (PWA interface design) and OD-045 (dynamic AI instruction resource file) recorded from the Owner's thread message of 23:10 UTC |
| 0.8 | 2026-12-12 | OD-046…OD-051 recorded from TFAI-RR-S3-REV-003 §3 (Owner-confirmed final Stage 3 round); OD-044 amended by OD-047, OD-045 by OD-048 |
| 0.9 | 2026-12-12 | OD-052…OD-057 recorded from the Owner's consolidated instruction on the Codex review TFAI-RR-S3-CODEX-001 (13:25 UTC); OD-025 and OD-028 amended by OD-052 (CPA authorization record-only), AI-026/NFR-018 provider authorization amended by OD-053 |
| 0.10 | 2026-12-16 | OD-058…OD-070 recorded from the Owner requirements OR-01…OR-13 of the re-baseline (05:06 UTC); decisions D-01…D-13 (10:02 UTC) referenced in §3.13. OD-003 amended by OD-070 (one user role); OD-045/OD-048 file format amended by OD-062 |
| 0.11 | 2026-12-16 | OD-071 recorded from the Owner's message of 11:23 UTC: baseline v1.0 review limited to the functional design (narrows D-03) |
| 0.12 | 2026-12-21 | OD-072 recorded from the Owner's message of 00:19 UTC (Chinese or English interface, internal English only) and OD-073 from 00:25 UTC (English, French, Chinese and one Indian language, pending which, chosen once in the settings; CAD base; multi-currency invoices as in Wave) OD-074 from 00:26 UTC (income in several currencies) OD-075 from 00:31 UTC (rate of the transaction date; weekend and holiday rate chosen 00:35 UTC) OD-076 from 00:35 UTC (key tax terms in English beside the chosen language) and OD-077 from 00:43 UTC (language changes of OD-073 and OD-076 withdrawn; OD-072 stands); languages placed in R1b part 2 (WP-08) |
| 0.13 | 2026-12-23 | OD-078 (web views: dark classical style, immediate field messages) and OD-079 (Inbox folders `<YYYY>/<kind>`) recorded from the Owner's message of 19:39 UTC |
| 0.14 | 2026-12-23 | OD-080 (one-step company set-up) recorded from the Owner's message of 20:03 UTC |
| 0.15 | 2026-12-23 | OD-081 (chosen look, binding for all web views and the whole PWA) recorded from the Owner's messages of 20:13 and 20:16 UTC |
| 0.16 | 2026-12-23 | OD-082 (density, pictures, icons, blue palette, chosen samples) recorded from the Owner's messages of 22:18, 22:27, 22:51 and 23:27 UTC |
| 0.17 | 2026-12-24 | OD-083 (style button with three looks) recorded from the Owner's messages of 02:18 and 02:19 UTC |
| 0.18 | 2026-12-24 | OD-109 (automatic acceptance of bank and card statement readings) recorded from the Owner's choice of 06:01 UTC |
