# TaxFinanceAI — Product Master Business Requirements (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-PMBRS-001 |
| Revision | 0.8 (2026-12-12): Owner directives OD-052…OD-057 on the independent review TFAI-RR-S3-CODEX-001: CPA authorization record only (SET-013, SET-014, GATE-006 amended), no customer AI provider choice (AI-026, AI-032 amended, NFR-018 reduced), last four account digits (NFR-020 new; INT-002, INT-015 amended), single Neon backup set with Drive history and full recovery from Drive (OPS-003, OPS-009, NFR-006 amended). Register 402 rows, R1 127. Rev 0.7 (2026-12-12): 0.6 plus Owner directives OD-046…OD-051 recorded in the final Stage 3 review TFAI-RR-S3-REV-003 (INT-016, UI-014, AI-029, AI-030, AI-033 amended; UI-016, OPS-011, OPS-012 new). Builder update, not independently reviewed (the Owner directed no further Stage 3 review round). Rev 0.6: 0.5 plus Owner directives OD-044 (PWA interface design: UI-013 amended, UI-014, UI-015) and OD-045 (dynamic AI instruction file: AI-033), and NFR-006 aligned with OPS-003/OD-040 (independent drill by ChatGPT). Builder update during Stage 3, not independently reviewed. Rev 0.5: 0.4 plus Owner directives OD-035…OD-042 and Stage 2 review TFAI-RR-S2-REV-001 corrections to AI-029…AI-032, INT-016, OPS-003, OPS-006, OPS-009, EML-008, EML-011, YIN-009, CORE-015; new SRC-009, EML-014, YIN-010, OPS-010. Builder update during Stage 2, not independently reviewed |
| Prepared by | Claude (builder), Stage 1 of the re-review |
| Status | **STAGE 1 CONCLUDED** by Owner direction OD-034 (recorded in TFAI-RR-S1-REV-003). Carried into Stage 2 as the working product baseline. Revision 0.4 itself was not independently reviewed: REV-003 reviewed 0.3 at commit `333c33d`, and the Owner directed that no further Stage 1 review round follow. This is not production acceptance and authorizes no implementation, paid service, deployment or financial action. Requirement texts stay PROPOSED until the authorization of the release that delivers them |
| Supersedes when approved | Review-08 as the *product* baseline (Review-08 stays the historical record, unchanged) and BRS MVP 0.2 as the *scope* baseline for releases after v0.1.0-phase1 |
| Detail | Every requirement, original and new, is in `TFAI_BRS_ReReview_Register.csv` (402 rows: 330 original, 70 new, 2 deferred child rows; R1 127). This document states the product, its rules, its capabilities and the decisions; the register carries the per-requirement fields |
| Companions | Owner Directive Register, Upgrade Proposal, Capability Map, Release Roadmap, Requirements Traceability Matrix, Acceptance Scenario Inventory, Engineering Responsibility Matrix (all in this folder) |

## 0. How this baseline is built

### 0.1 Three levels (U01, agreed by the Owner)

1. **Product requirements** (this document and the register): the whole product, all original requirement IDs kept.
2. **Release scope** (Release Roadmap): which requirements each release delivers.
3. **Work packages** (per release, later): design, code and tests for one release.

### 0.2 Two independent status dimensions

| Scope disposition (what the product requires) | Meaning |
|---|---|
| RETAINED | Review-08 text kept unchanged |
| ENHANCED | Text extended or reworded by an Owner directive or review; the obligation is not reduced |
| SUPERSEDED | Replaced by another stated requirement (2 cases, both obsolete artefacts) |
| DEFERRED | Kept in scope but with no release planned. Used only for the child rows SET-001.D (U11 practice and staff roles) and SET-012.D (Company User role); the parent rows keep their delivered part |
| REMOVED | Not used. **No original requirement is removed** |
| NEW | Added by an Owner directive or a review finding (63) |

| Delivery status (what exists) | Meaning |
|---|---|
| PROPOSED | Text written, not approved. **Every revised or new text in this baseline is PROPOSED** |
| APPROVED | Approved by the Owner |
| IMPLEMENTED | Code exists at a named commit |
| TESTED | Requirement-specific tests executed at an exact commit with results recorded. Builder evidence (Claude) and independent evidence (ChatGPT) are separate fields; builder evidence alone never counts as independent verification |
| DEPLOYED | Running in production |
| ACCEPTED | Accepted by the Owner |

**Status fields in the register (S1R2-10).** Status is split, never collapsed into one value:

| Field | Content |
|---|---|
| Delivered_In_v0.1 | The builder's classification of v0.1.0-phase1 against the requirement: FULL, FULL_AS_REVISED, PROHIBITION_HOLDS, PARTIAL, PARTIAL_SIMPLIFIED, DIFFERENT_MECHANISM, NONE, PROCESS |
| Builder_Execution_Evidence | Per-requirement counts of MVP 0.3 assertion results in release run `20261205T024244Z-a60656` at tested commit `61697a8858c970404b2a419cd5e3a8980f446e9f` (taken from the release-derived RTM in `evidence/runs/`) |
| Independent_Static_Review | Whether release code was reviewed by ChatGPT (REV series); not mapped per requirement |
| Independent_Test_Execution | NOT_EXECUTED for every requirement today |
| Deployment | DEPLOYED v0.1.0-phase1 (release commit `554159c`, which differs from the tested commit only by 13 added release and evidence files) or NOT_DEPLOYED |
| Acceptance | NOT_ACCEPTED for every requirement today |
| Delivery_Release | The release that completes the requirement: R0 means nothing further is needed; any partial delivery is scheduled to R1–R5 (S1R2-01) |
| Text_Change | YES when the text changes even though no delivery is needed, so text changes are counted apart from delivery |

### 0.3 Sources and their verified identity

| Source | Identity | Check |
|---|---|---|
| BRS Review-08 (historical baseline) | SHA-256 `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` | Matches the BRS-G0 approval record and `docs/MVP_BASELINE_RECORD.md`. Private; not in Git (contains reference-company data) |
| MVP 330-requirement disposition (registered, recomputed by the builder) | SHA-256 `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` | Matches `docs/MVP_BASELINE_RECORD.md` |
| MVP 52 original AT disposition | SHA-256 `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` | Matches `docs/MVP_BASELINE_RECORD.md` |
| BRS MVP 0.2 | SHA-256 `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce` | Matches the repository copy and the baseline record |
| Release v0.1.0-phase1 | Tag → commit `554159cd9da9c4689a554939ca6450630a7aace6`; release run `20261205T024244Z-a60656` (764 builder tests passed) | Read in the repository at that commit |
| Production usage findings | Known issues KI-01…KI-20, usage log UL-001…UL-006 | PR #13 branch `docs/phase1-golive-completion` |
| Independent review TFAI-RR-S1-REV-003 (final Stage 1 round) | PR #16 comment 7626646938, reviewed commit `333c33d`; stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-003.md` with body SHA-256 `4a34d815f83548658f555721cd85f79b0d379ec276b5901459ad1cd1a085d008` | Verdict ACCEPT_WITH_FINDINGS; processed in this revision |
| Independent review TFAI-RR-S1-REV-002 | PR #16 comment 7625295461; stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-002.md` with body SHA-256 `4f1d19dc74c1b6ae57972da1362f93800678b157f18752eee98b065fbfb51a75` | Processed finding by finding in this revision |
| Independent review TFAI-RR-S1-REV-001 rev 1.1 | Commit `4decd5f60c2fc0a37ec355b76de1e497859d2c37`, file SHA-256 `87c59408e5cb86da436c495f44edbad99483f2b93735cb9d60503501d55162af` | Read in full; stored unchanged under `docs/reviews/independent/` |
| Stage 1 Docs 1–3 | Sanitized copies in `inputs/` (reference-company names and figures removed) | Builder documents, advisory |

## 1. Product statement

TaxFinanceAI is an AI-first, Skill-first financial operations product for Canadian corporations, with Ontario CCPCs as the first complete jurisdiction. The operator drops in whatever records exist, once a year and as they arrive. The AI assistant reads them through company-scoped tools. Deterministic rules in the database check every figure. The product prepares source-linked proposals, reconciliations, workpapers and CPA-compatible tax drafts. A human approves every consequential step.

The company's own accounting system (Wave or another) stays the ledger of record. **TaxFinanceAI does not keep the books** (OD-014). It tells the operator exactly what to enter, reads the ledger back to verify, and reconciles.

The product is used by **one operator** (OD-013): a business owner running their own company, or one CPA running several client companies. The operator works through Claude or ChatGPT as the main interface, and can see everything without an AI on read-only web views.

## 2. Scope

### 2.1 In scope: the complete original design (OD-012)

All 15 original business scenarios (S1–S15) and all 28 requirement families remain in scope and are scheduled in releases R1–R5:

| Scenario | Capability | Release |
|---|---|---|
| S1 Company and sources | C01, C02 | R0 built; R1 completes |
| S2 Intake | C03, C04 Yearly-Intake | R1 |
| S3 Banking | C05 | R1 |
| S4 Ledger and close | C06 | R1 (snapshots, correction loop, opening balances); R4 (lock, CPA package) |
| S5 Receivables | C07, C08 email | R2 (timesheet billing R3) |
| S6 Payables | C09, C08 | R1 (extraction), R2 (depth) |
| S7 Office rent and itemized utilities | C10 | R2 |
| S8 Vehicle and parking | C11 | R2 |
| S9 Fixed assets | C12 | R2 |
| S10 Investments | C13 | R2 (tax workpapers R4) |
| S11 Corporate tax and GST/HST | C16 | R2 (HST working), R4 (complete CPA set) |
| S12 Payroll | C14 | R3 |
| S13 Shareholders | C15 | R2 (continuity), R4 (dividends, T5) |
| S14 Legal records | C17 | R5 |
| S15 Planning | C18 | R5 |

### 2.2 Out of scope

| Item | Basis |
|---|---|
| Keeping the books (an internal general ledger of record) | OD-014 |
| Personal and family (household) records; personal T1 | OD-016; TAX-013 revised |
| Automatic payments, transfers, trades, tax filings, unapproved ledger postings | Review-08 prohibitions, retained |

### 2.3 Deferred (kept, no release planned)

| Item | Basis |
|---|---|
| Advanced CPA Workspace: practice dashboards, CPA Administrator and CPA Staff roles, multi-staff practice installations (U11) | OD-003, OD-019 |
| Company User role (a second person per company) | OD-013 single operator |

Each deferred part is a child row in the register (SET-001.D, SET-012.D) so the parent row's delivered part is not hidden (S1R2-04).

### 2.4 Conditional (allowed later only after verified support and separate approval)

Ledger API posting (AP-009, PST-005, PST-006), ledger API invoice creation (AR-007), electronic filing (TAX-015), bank API connectivity (Review-08 CA-029, not ratified), the in-product server-side AI runtime (AI-012, AI-013, AI-018, AI-021…AI-024, SKL-010) and the OPTIONAL_AI_REVIEWED state (PST-002). The register names each conditional part in the column Deferred_or_Conditional_Part; the rest of the same requirement is delivered in its scheduled release.

## 3. Operating model

### 3.1 Roles

| Role | Who | Authority |
|---|---|---|
| Owner | The business owner operating their own company | All approvals for that company |
| CPA | One CPA, scoped per company by explicit, revocable assignment (OD-003) | Operates and approves for a client company as the operator. The client's signed written authorization is recorded for reference (document, company, reference, history); no approval, activation or per-transaction check depends on it (OD-052, amending OD-025 and OD-028; SET-013, SET-014). TaxFinanceAI may prepare the draft from a template for signing outside the system. CPA confirmations are recorded as distinct from Owner approvals (GATE-006) |
| AI assistant | Claude or ChatGPT acting for the signed-in operator | None of its own. It is an untrusted client of company-scoped tools (AI-001 revised) |

No staff hierarchies, reviewer roles or multi-level approval chains.

### 3.2 Yearly lifecycle (replaces All-Intake, OD-002)

```
Company set up; fiscal year designated by its start and end dates (YIN-009, OD-031)
  → Yearly-Intake run (mode HISTORICAL_FILED, CURRENT_YEAR, INCREMENTAL or RE_INTAKE)
      → coverage inventory and missing-evidence list
      → originals registered (Drive Inbox; mail folders from R2), extraction records, operator confirmation
      → ledger snapshots imported; opening balances against prior CPA-final statements
      → bank reconciliation; discrepancies → ledger correction → re-import → diff verified
      → business Skills: AP, AR, office, vehicle, assets, investments, payroll, shareholder
      → proposals → Owner Gate → manual posting in the ledger → readback
      → monthly workpapers (rent, itemized utilities, HST, payroll)
  → year-end: close checklist, CPA package, tax workpapers, next-year instalment schedules
  → filed outcome (returns, assessments) ingested as next year's HISTORICAL_FILED input
```

The same pipeline runs incrementally for a single document or month (YIN-006).

**R1 boundary (S1R2-06).** In R1 a Yearly-Intake run covers custody, coverage, supported extraction, the ledger and bank loop, opening balances, and historical returns and assessments as reference records (no tax recomputation). Email enters as files saved into the Inbox until R2. Every domain not yet delivered is reported as INCOMPLETE_CAPABILITY_NOT_DELIVERED, never as complete. YIN-008 lists when each domain joins: R2 email, AP/AR, office, vehicle, assets, investments, shareholder; R3 payroll; R4 tax workpapers, CRA reconciliation and the CPA package. A document format counts as supported only after a passing test (INT-001).

### 3.3 Interfaces

| Interface | Use |
|---|---|
| Claude or ChatGPT with the TaxFinanceAI connector | Main working interface: intake, questions, proposals, workpapers |
| Web page (`/app/`), installable PWA, responsive, classical European dark theme with the company logo, touch-first (UI-013…UI-016, OD-044, OD-047) | Approvals (built); in R1 read-only views of every record (UI-011) and the minimum non-AI management set (UI-012): approve, reject, request changes, defer; confirm extraction; resolve exceptions; start, cancel or restart an intake batch or task; connector status and current settings. Email source settings and folder maps live in the Settings/Profile configuration files, not in a web form (OD-029) |
| Drive Inbox and email mailbox | Where documents arrive; originals stay there. Mail is read through the provider's supported connector on the operator's delegated authority (OD-026) |
| The ledger (Wave or other) | Where the operator posts by hand; exports come back as snapshots |

## 4. Product-wide rules

All 14 CORE requirements are retained. Three are enhanced:

- **CORE-003 / CORE-004:** the ledger of record is external and named only in the company profile.
- **CORE-007:** lineage Report → Calculation → FinancialEvent → ExtractedFact → OriginalSource, then Proposal → Approval → Posting → Readback → Reconciliation. Every extracted fact has an extraction record (INT-015). This closes the break at the extraction step found in Stage 1.
- **CORE-011:** ordinary authorized viewing **and management** never depend on an AI chat (UI-011 views, UI-012 operations). AI-dependent work such as extraction may degrade without an assistant.

**Single-operator control model (CORE-015, OD-033).** One operator or operating account, including a CPA with several client companies. No multi-level approvals or extra roles. Routine intake, extraction, validation, deterministic calculation and draft reports need no separate approval; consequential financial actions use single or eligible batch approval. Task state is recoverable, with timeout, cancellation, restart and retry. A local exception, missing document or unavailable capability blocks only what depends on it. Company isolation, authorization, financial integrity, evidence, duplicate-operation prevention and recovery are kept. No procedural or technical deadlock may stop the operator or the development project.

Unchanged and already enforced in v0.1.0-phase1 (builder evidence only): company isolation with forced row-level security, evidence precedence, approval gates bound to version and hash, untrusted content treated as data, immutable originals, no claim of completion without readback.

## 5. Capabilities

Each capability lists the original requirement IDs, what v0.1.0-phase1 delivers, the proposed changes, and the release. Per-requirement detail is in the register.

### C01 Company, tenancy and access (CORE, SET; 31 requirements)
- **Built:** isolation, Owner Gate, profile basics, offboarding, credential handling.
- **Changes:** single-operator mode (SET-012); approval-authority basis per company (SET-013: OWNER_SELF, or CPA_ENGAGEMENT recorded from the client's separate signed written authorization, OD-025); authorization document drafts from a template (SET-014, OD-028); single-operator control model (CORE-015, OD-033); onboarding fields for filed years, CRA accounts and designated ledger (SET-004); SET-007 configuration artefacts superseded by assistant project instructions, Skill documents and the profile.
- **Release:** R1.

### C02 Source custody (SRC, DOC; 22)
- **Built:** byte-verified custody of originals in the operator's Drive, content-addressed copies, versions, duplicate detection.
- **Changes:** intake with no command-line step (INT-016) while keeping the byte-proof; source connections with status and expiry (SRC-002, OPS-005); Word documents (DOC-013).
- **Release:** R1; email connection R2.

### C03 AI document intake and extraction (INT, DOC-005/006; 16)
- **Built:** CSV, text and text-layer PDF as evidence; explicit failure for text-less PDFs.
- **Missing:** extraction of fields and lines into records; scans, images, spreadsheets, Word, ZIP.
- **Changes:**
  - All formats, including Word (INT-001, DOC-013).
  - The AI host reads originals through a read-only tool, and deterministic parsers are used where the format allows (INT-002).
  - Statements in any format become statement lines after the balance check and operator confirmation (INT-014).
  - Extraction records with confirmation state (INT-015).
- **Release:** R1.

### C04 Yearly-Intake (new family YIN; 10)
- **Content:**
  - Four modes.
  - Coverage inventory.
  - Idempotent, version-aware re-runs.
  - Opening balances and ledger/CPA-final comparison (R1); tax recomputation compared with filed returns (R4).
  - Year status report and company Knowledge.
  - Incremental use.
  - Ledger-report ingestion.
  - Domain completion milestones (YIN-008).
  - Explicit fiscal period by start and end date, including periods spanning two calendar years and short periods; statutory periods (payroll, information returns, GST/HST) kept separately (YIN-009, OD-031).
- **Release:** R1 (boundary in §3.2), R2–R4 through YIN-008.

### C05 Banking and reconciliation (BNK; 14)
- **Built:** account registry, balance check, coverage gaps, transfer pairing, 1:1 matching.
- **Changes:** bank reconciliation report bank-vs-ledger with correction requests (BNK-014); 1:N matching; more line kinds; FX with documented rate source.
- **Release:** R1.

### C06 Ledger snapshots, correction and close (LED, CLS; 12)
- **Built:** snapshot import from a CSV ledger export, readback with token, POSTED_PENDING_VERIFICATION.
- **Changes:**
  - Ledger exports imported monthly, at year-end and after each correction (LED-002).
  - Correction loop with re-import and diff verification (LED-008, OD-005).
  - Chart-of-accounts map with GIFI (LED-009).
  - Opening balances (LED-003, YIN-004).
  - CPA adjusting entries (LED-004, OD-027): taken from the CPA reports, differences identified, adjusted offline in the external ledger, updated ledger reports re-imported and verified. No separate adjustment ledger, no automatic posting, no CPA-only state; tax-only differences stay in tax workpapers.
  - Period lock and Year_End_CPA_Package (R4).
- **Release:** R1, then R4.

### C07 Receivables and invoicing (AR; 20)
- **Built:** ledger-numbered invoices, send-approval states, Owner-attested manual send, separate delivery and payment states.
- **Changes:**
  - AI sends through the authorized mailbox after per-invoice approval (AR-015).
  - Customer register, aging, payment states.
  - Contract and timesheet billing in R3, together with payroll timesheets.
- **Release:** R2.

### C08 Email connector (EML; 14)
- **Built:** nothing beyond prohibitions; interim procedure is saving emails as PDF into the Inbox.
- **Changes:**
  - Per-company mailbox connection (Outlook.com/Hotmail or Gmail) through the provider's supported, consented connector acting on the operator's delegated authority; read and send authorized separately, and read authorization never authorizes sending (EML-001, OD-026).
  - Where the provider grant cannot be limited to the mapped folders, TaxFinanceAI filters by folder itself and refuses a message whose folder cannot be established (fail closed, EML-008).
  - Folder map in the company Settings/Profile configuration file (OD-029): @Corp/Banking, @Corp/CPA, @Corp/CRA, @Corp/Invoice; only these folders are read, read-only (EML-011, OD-024). No credentials or tokens in the file.
  - Folder scope enforced on the actual retrieval path, so out-of-scope content is never fetched; a custom mailbox integration only if no supported connector can do this (EML-008).
  - Incremental cursor per folder: each run resumes after the last processed email; restart-safe, de-duplicated by message identity, handles late and out-of-order messages (EML-012).
  - Invoices from the Invoice folder stored as files in the company's Drive folder and registered as sources (EML-013).
  - Message retrieval (EML-008).
  - Approved send bound to recipients, message text, attachment hashes and the approver's authority; outcome recorded; an UNKNOWN outcome is quarantined and never resent automatically (EML-009, AI-031).
  - Email evidence linked to AR/AP and settlement (EML-010).
- **Release:** R2.

### C09 Payables, expenses and reimbursements (AP; 14)
- **Built:** paid receipt never becomes an unpaid bill; manual posting instructions; non-resident and imported-service flags.
- **Changes:** supplier document fields and payment status captured by extraction (AP-001, AP-003) in R1; bill and payment matching, statuses and batch review in R2.
- **Release:** R1 and R2.

### C10 Office rent and itemized utilities (OFC; 15)
- **Built:** nothing beyond the prohibition on assuming personal rent is deductible.
- **Changes (OD-007):**
  - The categories RENT, ELECTRICITY, NATURAL_GAS, WATER_SEWER, INTERNET and OTHER_UTILITY (OFC-002).
  - A separate Rent workpaper and an itemized Utility workpaper, one line per source document, with category subtotals and monthly total (OFC-005, OFC-012).
  - Area-based ratio with evidence (OFC-013).
  - Double-claim prevention (OFC-014).
  - Monthly ledger-entry files (OFC-015).
  - Mathematical allocation is kept separate from tax eligibility, and no ITC is assumed.
- **Release:** R2.

### C11 Vehicle, mileage and parking (VEH; 18)
- **Built:** paid receipts never become bills.
- **Changes:** parking expense intake and monthly reporting (VEH-018, OD-032): Drive and email evidence; service date taken from the evidence, kept apart from email and payment dates; net, HST and gross amounts; monthly detail and totals with ledger posting instructions; duplicates across Drive and email detected; no assumed HST or ITC eligibility. Otherwise the original design is to be built.
- **Release:** R2 (payroll/T4 impact R3).

### C12 Fixed assets (FA; 9)
- **Built:** ASSET proposal kind only.
- **Changes:** the asset lifecycle as a routine capability (FA-009, OD-008): ownership and transfer method, original cost and currency with evidence, book classification and in-service date, with book depreciation and CCA/UCC continuity kept separate, posting instructions and readback.
- **Release:** R2.

### C13 Investments (INV; 12)
- **Built:** none.
- **Changes:** holdings and income from statements, GICs at banks (INV-011), book versus market, realized versus unrealized. Structured-note analysis and investment tax workpapers follow in R4.
- **Release:** R2.

### C14 Payroll and timesheets (PAY; 15)
- **Built:** flag for unresolved remuneration (partial).
- **Changes (OD-001):**
  - Employee register with restricted fields (PAY-011).
  - Timesheet templates and collection (PAY-012).
  - Draft payslips with CPP, CPP2, EI, federal and Ontario tax (PAY-013). A draft is never permission to pay, remit or file.
  - Employee and employer portions accounted separately (PAY-014).
  - Remittance reconciliation and T4 data (PAY-015).
- **Release:** R3.

### C15 Shareholder accounts and dividends (SHL; 10)
- **Built:** none.
- **Changes:** continuity per shareholder and classification of withdrawals (SHL-001, SHL-002) in R2; dividends, GRIP/RDTOH/CDA links and T5 drafts in R4.
- **Release:** R2 and R4.

### C16 Corporate tax, GST/HST and CPA workpapers (TAX; 25)
- **Built:** Ontario checklist for 2025–2026, rule-pack gating, a generic workpaper; T2 and HST templates disabled.
- **Changes (OD-009, OD-015):**
  - HST working paper per period (R2).
  - Applicable form set determined per company and year (TAX-023).
  - Complete T2/GIFI draft workpapers for current and prior filed years (TAX-001, TAX-025).
  - Next-year corporate tax and GST/HST instalment schedules (TAX-021, TAX-022).
  - CRA account reconciliation (TAX-024).
  - Information-return register.
  - Drafts are never represented as filed.
- **Release:** R2 and R4.

### C17 Corporate legal records (LEG; 10)
- **Changes:** none; the original design is to be built.
- **Release:** R5.

### C18 Planning (PLN; 7)
- **Changes:** none; the original design is to be built.
- **Release:** R5.

### C19 AI host, Skills and provider governance (AI, SKL; 44)
- **Built:** isolation and approval rules for AI. It also built an in-product Skill runtime that the deployed model does not use (mock and manual providers, leases, epochs, budgets).
- **Changes (OD-018):**
  - The AI host is the primary AI for a session (AI-001).
  - The in-product runtime is frozen, not extended. The **outcomes** of AI-012, AI-013, AI-018 and AI-021…AI-024 (no lost work, no stale writes, budgets and pinning) are delivered in R1 on the AI-host path through four new requirements; the server-side runtime part stays conditional (R5).
  - AI-029 durable task record with a minimal state model and execution generation; any host resumes only from it and revalidates unverified intermediate results; the operator can cancel, restart or retry, idle tasks time out, and no persistent lock blocks the operator.
  - AI-030 execution-generation fencing plus expected-version compare-and-set; superseded or stale writes are rejected and audited; idempotency keys prevent duplicate external operations.
  - AI-031 unresolved-operation quarantine for ambiguous outcomes, blocking only dependent actions.
  - AI-032 provider and data-category authorization checked on every tool call on the actual host path, with a distinct OAuth client per host.
  - Skills follow the Skill contract (U03): a versioned instruction document for both assistants plus deterministic tool functions (SKL-001).
  - Independent reviewer AI inside the product, scheduled Skills and custom Skills follow in R5.
- **Release:** R1 (AI-host path, Skill contract), R5 (conditional runtime, reviewer AI, schedules).

### C20 Owner Gate and posting lifecycle (GATE, PST; 17)
- **Built:** essentially complete.
- **Changes:** Request_Changes and Defer actions (GATE-004); PST-008 wording.
- **Release:** R1.

### C21 Validation and exceptions (EXC; 9)
- **Built:** mostly built.
- **Changes:** upstream snapshot references on results and stale-result flags (EXC-004, EXC-008).
- **Release:** R1.

### C22 Views, reports and deliverables (UI; 16)
- **Built:** approval page only.
- **Changes:** read-only web views of every record (UI-011, R1); minimum non-AI management operations (UI-012, R1); responsive web usable on desktop and phone as an installable PWA, with a classical European dark theme (optional light theme), the company logo in the header (UI-016) and touch-first, humane interaction where a consequential decision always needs an explicit confirmation (UI-013…UI-016, OD-044, OD-047, R1); versioned exportable reports and workpapers (UI-007); dashboards in R5. The 16 Review-08 deliverables (§20.1) are all retained and are produced by the capability that owns them.
- **Release:** R1, R2, R5.

### C23 Security, recovery and operations (NFR, OPS; 29)
- **Built:** strong security core (isolation, OAuth, least privilege, idempotency, export).
- **Changes:** see §6; OPS-007 staged release record; OPS-008 local BLOCKED states; OPS-009 scheduled backup files in Google Drive (OD-030); OPS-003 expanded recovery outcomes.
- **Release:** R1.

### C24 Release governance and traceability (REL; 10)
- **Changes:** three-level baseline (REL-001 superseded), RTM per release (REL-005), incremental releases with separate acceptance (REL-006), reviewer advice kept separate from Owner directives (REL-008).
- **Release:** ongoing.

## 6. Security, recovery and release governance: simplified (OD-010, OD-018)

**Principle.** Simplify procedures and Owner effort, not essential controls (reviewer §25, consistent with OD-023 "no removal of mandatory financial controls").

| Area | Keep (essential) | Simplify |
|---|---|---|
| Security | Google sign-in and OAuth for the connector; forced row-level security per company; Owner Gate bound to version and hash; audit history; secrets only in platform secret stores; documents and AI output treated as untrusted data; least-privilege connector scopes | Routine operation needs no shell or WSL (OPS-001). Long-lived connector sign-in, so tokens do not expire every 7 days (OPS-005, KI-02). Fewer, simpler operator steps: one listing and one confirmation per intake batch (INT-016) |
| Recovery | Drive originals as evidence of record; scheduled backup **files in Google Drive** (OPS-009, OD-030) with defined format, scope, frequency, retention, encryption and an integrity manifest; Owner-approved backup policy (NFR-006); stated RPO and RTO; defined custody, retention and access for backups; restore into an isolated, quarantined environment with no external side effects; checks of counts, hashes, source references, lineage, tenant isolation, approval validity and duplicate-free replay | Backups written automatically to Drive and integrity-checked after each run; original source files already in Drive are referenced, not copied again; provider point-in-time restore may supplement but never replaces the files. The drill restores from those files; it is run by Claude before each release is authorized, with evidence committed (OPS-003). Proposed RPO 24 hours and RTO 2 business days, fixed in Stage 2. The Owner approves only a restore into production. **Recovery is not proven today**: no drill has been executed for the deployed release (status REQUIRED_NOT_YET_EXECUTED) |
| Release governance | Independent review; builder evidence at an exact commit; Owner authorization to merge and deploy; rollback plan; post-deployment verification; Owner acceptance | One PR per release. One ChatGPT review round started by the Owner with one prompt; everything inside the round automated on GitHub (OD-022, OPS-004). One release record per release (OPS-007), completed in three stages with no circular dependency: PRE_DEPLOYMENT (commits, artifacts, builder and independent evidence or explicit NOT_EXECUTED/BLOCKED, migration and rollback plan, restore drill) before the Owner's deploy authorization; DEPLOYED (authorization reference, deployment, post-deployment verification); ACCEPTED (the Owner's decision). A missing PRE_DEPLOYMENT field blocks only the deployment step. One Owner authorization, one acceptance. No per-step Owner commands; no Owner-run attestations. When a required test, connector, oracle or document is unavailable, only the affected step is BLOCKED or INCOMPLETE; unrelated development and financial work continue (OPS-008) |
| Records retention | Mandatory retention periods and legal holds (NFR-013, SET-009) | R1: a record of where the books and records are kept and a no-disposal rule (nothing is disposed of by TaxFinanceAI). R4: retention classes and legal holds before any disposal capability exists |
| AI execution | AI cannot approve, post, pay or file | No in-product AI runtime to operate (frozen). Every procedure is something ChatGPT Chat can do: call tools, read GitHub, comment. Anything needing a shell is Claude's (OPS-002) |

**What ChatGPT Chat can and cannot do in this design** (to be verified in Stage 3 against current OpenAI documentation):
- **Can:** call the TaxFinanceAI connector tools, read files the operator uploads in chat, and read and comment on GitHub through its connector.
- **Cannot be relied on for:** running a shell, git, scheduled or unattended jobs, or holding credentials.
- **Consequence:**
  - No operator procedure and no independent-review procedure may require those things.
  - ChatGPT's independent testing uses the review environment through tools (OPS-006) and the evidence at an exact commit.

## 7. Acceptance

- All 52 original acceptance scenarios (AT-001…AT-052) are **retained**. They are run with synthetic fixtures in the release that delivers the capability. CPA-oracle tests AT-041…AT-046 need a CPA-prepared synthetic oracle.
- **Every** requirement, original or new, carries its own acceptance criterion in the register, derived from its own text, with a negative case where the text states a prohibition (S1R2-05). Each row states its criterion type (Acceptance_Criterion_Type): 82 SPECIFIC and 313 OUTCOME_RESTATEMENT. The outcome restatements keep the observable outcome now; their executable test definitions are written in the release FSD that delivers them (Test_Definition_Status), and the Owner is not asked to review individual technical test definitions (S1R3-02). Specific criteria are written for CORE-007, GATE-004, SKL-002, LED-004, OFC-012, EML-001, EML-008, EML-009, FA-009, CLS-003, SET-013, GATE-006, OPS-003, YIN-004, INT-001, CORE-011, UI-001 and all new rows. Family-level scenario references are only a pointer to the scenarios, not the criterion.
- `TFAI_Acceptance_Scenario_Inventory.csv` lists AT-001…AT-052 with a generic title, the historical MVP treatment, the target release and milestones, the oracle type and fixture dependency, and separate builder, independent and acceptance status. Target_Release is the release in which the **full** scenario is executed; Coverage_Type distinguishes FULL, PARTIAL_MILESTONES + FULL and REGRESSION_CARRY_FORWARD + FULL; a partial milestone is never reported as the scenario passing, and R0 safety scenarios AT-016, AT-018, AT-025, AT-026 are carried forward as regression from R1 (S1R3-03). Targets: R1 16, R2 15, R3 6, R4 12, R5 3.
- OFC-012 carries the Owner's words (OD-007) and, separately labelled, the reviewer's minimum test list (REV-001 §22).
- Each release is accepted separately by the Owner (REL-006). Builder evidence is never presented as independent verification. Tests not run are reported as NOT_EXECUTED, BLOCKED or NOT_INDEPENDENTLY_VERIFIED.

## 8. Resolved conflicts

### 8.1 LED-004 CPA adjusting entries (resolved by OD-027)

**Resolution:** the Owner decided the workflow (OD-027, recorded in REV-003). OQ-03 is closed.

CPA report → identify ledger differences → offline adjustment of the external ledger by the operator → updated ledger report files → re-import → verification and reconciliation.

- Each AJE is tracked as IDENTIFIED, ADJUSTED_PENDING_REIMPORT or VERIFIED_IN_LEDGER.
- TaxFinanceAI keeps no separate authoritative adjustment ledger and posts nothing automatically.
- Tax-only computational differences stay in the tax workpapers and are never converted into book entries (reviewer clarification).
- The Review-08 state CPA_ONLY_BY_DESIGN is not used; the original text stays in the register as history.

### 8.2 Other conflicts

| Conflict | Resolution |
|---|---|
| CORE-011, UI-001, UI-008, AI-019 versus the chat-only release | CORE-011 and UI-001 are ENHANCED (text clarified, obligation kept): read-only views (UI-011), minimum non-AI management (UI-012) and responsive web (UI-013) in R1. UI-008 and AI-019 are RETAINED unchanged |
| In-product AI runtime (AI-012…AI-024) versus OD-018 | Outcomes delivered in R1 on the AI-host path (AI-029…AI-032); server-side runtime part conditional (R5); runtime frozen, no further investment. U05 adapters stay dormant, not deleted |
| SET-007 and REL-001 superseded | Successors named in the register column Successor_IDs: SET-007 → SKL-001, AI-007, SET-004; REL-001 → REL-005, REL-006, OPS-004, OPS-007 and the Release Roadmap |
| H-2 custody through the Owner's command line versus OD-010/OD-018 | INT-016 and OPS-001 require intake without command line while keeping byte-proof; the mechanism is a Stage 2 architecture decision |
| U11 deferral versus SET-001/SET-002 | Single company-scoped CPA role now; multi-staff practice installation DEFERRED, not removed |
| OD-021 ("do not use the Owner as the bridge") versus OD-022 | OD-022 is later and specific: the Owner starts each review round with one prompt; everything after is automated |
| Review-08 MVP dispositions DEFER/SIMPLIFY versus OD-012 | Every retained requirement now has a release; DEFER in the MVP sense no longer means "not planned" |

## 8.3 Stage 2 additions (OD-035…OD-042)

- CPA installations: common Inbox with one registered subfolder per client (SRC-009); @Corp/Client mail folder routed by evidence and mapping (EML-014).
- Deployment profiles: one production database for ordinary installations; a development/QA environment only for the maintainer (OPS-010, OPS-006).
- Yearly-Intake: company-specific fiscal year (YIN-009) and a configurable historical retrieval window distinct from attribution (YIN-010).
- Recovery drills in the test environment are executed independently by ChatGPT where its tools allow (OPS-003, OD-040).
- AI execution control simplified to native account, connector and database controls with documented limits (AI-029…AI-032, OD-041); native platform controls first (CORE-015, OD-042).

## 8.4 Stage 3 additions (OD-043…OD-045)

- Extraction use: a deterministic parser value from a BOUND record that passed automatic validation is used directly; OCR, AI and UNBOUND values need confirmation (INT-015, OD-043).
- Web interface: installable PWA, artistic multi-colour design system with accessible contrast, touch-first and humane interaction; no swipe or long-press ever records a consequential decision (UI-013…UI-015, OD-044).
- Dynamic AI instruction file: an Owner-editable resource loaded at run time carries added instructions and temporary corrections; it cannot widen authority; versions are kept and pinned per task; entries are absorbed, kept or dropped at each release (AI-033, OD-045).

## 8.5 Final Stage 3 directives (OD-046…OD-051)

- Intake runs on demand (AI chat, web app "Process Inbox", upload, Yearly-Intake); periodic scanning optional and off by default; backups stay scheduled (INT-016, OD-046).
- PWA look: classical European dark theme, company logo, prototype before UI build (UI-014, UI-016, OD-047).
- The AI maintains the dynamic instruction file without per-edit approval; it cannot change authority or financial rules (AI-033, OD-048).
- AI-managed issue log in GitHub Issues and the Engineering Knowledge Base (OPS-011, OD-049).
- Task control simplified to task id, current task version, checkpoint and object version checks (AI-029, AI-030, OD-050).
- AI runs routine testing, maintenance and upgrades; the Owner authorizes accounts, business, material scope/cost and production/release (OPS-012, OD-051).

## 8.6 Directives on the independent review (OD-052…OD-057)

- CPA authorization is a record only: document, company, reference, history; no approval workflow (OD-052; SET-013, SET-014, GATE-006).
- No customer AI provider choice; the operator uses the supported hosts; authenticated, revocable, company-scoped connections stay (OD-053; AI-026, AI-032, NFR-018 reduced).
- Bank and card account numbers: last four digits only, internal account ids, no merging on equal digits; statements stay in Drive; no full numbers in Neon, logs, exceptions, audit or backups (OD-054; NFR-020).
- Neon holds at most one backup set; Drive keeps 14 daily, 8 weekly, 12 monthly, 7 yearly; zero-cost fallback when a set cannot fit; no paid upgrade (OD-055; OPS-009, NFR-006).
- Full recovery from Drive alone into a fresh Neon database by an 18-step AI-followable runbook; drills synthetic; production recovery needs Owner authorization (OD-056; OPS-003).
- Design, documents, prototypes and synthetic checks authorized; R1 coding waits for the repository move and the coding authorization (OD-057).

## 9. Owner decisions

No Owner decision is open at the end of Stage 1.

| ID | Decision | Outcome |
|---|---|---|
| OQ-01 | Conclude Stage 1 on this baseline | Decided by OD-034: Stage 1 concludes after this correction package without a further review round; Stage 2 starts. Not production acceptance |
| OQ-02 | CPA approval basis | Decided by OD-025, extended by OD-028: signed written client authorization, Inbox copy registered; TaxFinanceAI may prepare the draft |
| OQ-03 | CPA adjusting entries outside the ledger | Decided by OD-027: always adjusted in the external ledger offline and verified by re-import; no CPA-only state |

Possible later cost decision: if Stage 2 or Stage 3 finds that a free tier or a connector cannot carry a capability, the cost question comes to the Owner then, with figures.

## 10. Next steps

1. Stage 1 completion record committed (`TFAI_Stage1_Completion_Record.md`).
2. Stage 2 adjusts the architecture to R1 and the new directives: intake without command line, AI-host task control (AI-029…AI-032), email retrieval scope, Settings/Profile files, Drive backup files, release record stages.
3. Stage 3 checks technology and connector feasibility for R1 and R2: AI host reading originals, Drive without a CLI, Gmail and Outlook.com connectors, free-tier limits, ChatGPT Chat tool use.
