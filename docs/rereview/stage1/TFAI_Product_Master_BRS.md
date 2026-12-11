# TaxFinanceAI — Product Master Business Requirements (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-PMBRS-001 |
| Revision | 0.2 PROPOSED (2026-12-11): 0.1 plus OD-024 mailbox folders |
| Prepared by | Claude (builder), Stage 1 of the re-review |
| Status | **PROPOSED.** Not approved. Changes nothing in the approved baselines, the code or production. Becomes controlled only by an explicit Owner decision after independent review |
| Supersedes when approved | Review-08 as the *product* baseline (Review-08 stays the historical record, unchanged) and BRS MVP 0.2 as the *scope* baseline for releases after v0.1.0-phase1 |
| Detail | Every requirement, original and new, is in `TFAI_BRS_ReReview_Register.csv` (375 rows). This document states the product, its rules, its capabilities and the decisions; the register carries the per-requirement fields |
| Companions | Owner Directive Register, Upgrade Proposal, Capability Map, Release Roadmap, Requirements Traceability Matrix, Engineering Responsibility Matrix (all in this folder) |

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
| DEFERRED | Kept in scope but with no release planned (used only for U11 and the Company User role) |
| REMOVED | Not used. **No original requirement is removed** |
| NEW | Added by an Owner directive or a Stage 1 finding (45) |

| Delivery status (what exists) | Meaning |
|---|---|
| PROPOSED | Text written, not approved. **Every revised or new text in this baseline is PROPOSED** |
| APPROVED | Approved by the Owner |
| IMPLEMENTED | Code exists at a named commit |
| TESTED | Builder evidence (Claude) and, separately, independent evidence (ChatGPT) recorded at an exact commit |
| DEPLOYED | Running in production |
| ACCEPTED | Accepted by the Owner |

The register's *Delivery_Status* column describes the **original** requirement against release v0.1.0-phase1: deployed items are builder-tested only, **not independently verified and not accepted**.

### 0.3 Sources and their verified identity

| Source | Identity | Check |
|---|---|---|
| BRS Review-08 (historical baseline) | SHA-256 `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` | Matches the BRS-G0 approval record and `docs/MVP_BASELINE_RECORD.md`. Private; not in Git (contains reference-company data) |
| MVP 330-requirement disposition | SHA-256 `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` | Matches `docs/MVP_BASELINE_RECORD.md` |
| MVP 52 original AT disposition | SHA-256 `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` | Matches `docs/MVP_BASELINE_RECORD.md` |
| BRS MVP 0.2 | SHA-256 `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce` | Matches the repository copy and the baseline record |
| Release v0.1.0-phase1 | Tag → commit `554159cd9da9c4689a554939ca6450630a7aace6`; release run `20261205T024244Z-a60656` (764 builder tests passed) | Read in the repository at that commit |
| Production usage findings | Known issues KI-01…KI-20, usage log UL-001…UL-006 | PR #13 branch `docs/phase1-golive-completion` |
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

### 2.4 Conditional (allowed later only after verified support and separate approval)

Ledger API posting (AP-009, PST-005, PST-006), ledger API invoice creation (AR-007), electronic filing (TAX-015), bank API connectivity (Review-08 CA-029, not ratified).

## 3. Operating model

### 3.1 Roles

| Role | Who | Authority |
|---|---|---|
| Owner | The business owner operating their own company | All approvals for that company |
| CPA | One CPA, scoped per company by explicit, revocable assignment (OD-003) | Approvals for a client company on the basis recorded for that company (SET-013, open decision OQ-02); CPA confirmations |
| AI assistant | Claude or ChatGPT acting for the signed-in operator | None of its own. It is an untrusted client of company-scoped tools (AI-001 revised) |

No staff hierarchies, reviewer roles or multi-level approval chains.

### 3.2 Yearly lifecycle (replaces All-Intake, OD-002)

```
Company and fiscal year set up
  → Yearly-Intake run (mode HISTORICAL_FILED, CURRENT_YEAR, INCREMENTAL or RE_INTAKE)
      → coverage inventory and missing-evidence list
      → originals registered (Drive Inbox, email), extraction records, operator confirmation
      → ledger snapshots imported; opening balances against prior CPA-final statements
      → bank reconciliation; discrepancies → ledger correction → re-import → diff verified
      → business Skills: AP, AR, office, vehicle, assets, investments, payroll, shareholder
      → proposals → Owner Gate → manual posting in the ledger → readback
      → monthly workpapers (rent, itemized utilities, HST, payroll)
  → year-end: close checklist, CPA package, tax workpapers, next-year instalment schedules
  → filed outcome (returns, assessments) ingested as next year's HISTORICAL_FILED input
```

The same pipeline runs incrementally for a single document or month (YIN-006).

### 3.3 Interfaces

| Interface | Use |
|---|---|
| Claude or ChatGPT with the TaxFinanceAI connector | Main working interface: intake, questions, proposals, workpapers |
| Web page (`/app/`) | Approvals (built) and read-only views of every record (UI-011, R1) |
| Drive Inbox and email mailbox | Where documents arrive; originals stay there |
| The ledger (Wave or other) | Where the operator posts by hand; exports come back as snapshots |

## 4. Product-wide rules

All 14 CORE requirements are retained. Three are enhanced:

- **CORE-003 / CORE-004:** the ledger of record is external and named only in the company profile.
- **CORE-007:** lineage Report → Calculation → FinancialEvent → ExtractedFact → OriginalSource, then Proposal → Approval → Posting → Readback → Reconciliation. Every extracted fact has an extraction record (INT-015). This closes the break at the extraction step found in Stage 1.
- **CORE-011:** viewing never depends on an AI chat (UI-011).

Unchanged and already enforced in v0.1.0-phase1 (builder evidence only): company isolation with forced row-level security, evidence precedence, approval gates bound to version and hash, untrusted content treated as data, immutable originals, no claim of completion without readback.

## 5. Capabilities

Each capability lists the original requirement IDs, what v0.1.0-phase1 delivers, the proposed changes, and the release. Per-requirement detail is in the register.

### C01 Company, tenancy and access (CORE, SET; 27 requirements)
- **Built:** isolation, Owner Gate, profile basics, offboarding, credential handling.
- **Changes:** single-operator mode (SET-012); approval-authority basis per company (SET-013); onboarding fields for filed years, CRA accounts and designated ledger (SET-004); SET-007 configuration artefacts superseded by assistant project instructions, Skill documents and the profile.
- **Release:** R1.

### C02 Source custody (SRC, DOC; 21)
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

### C04 Yearly-Intake (new family YIN; 7)
- **Content:**
  - Four modes.
  - Coverage inventory.
  - Idempotent, version-aware re-runs.
  - Opening balances and filed-year comparison.
  - Year status report and company Knowledge.
  - Incremental use.
  - Ledger-report ingestion.
- **Release:** R1.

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
  - CPA AJE register with the ledger-first policy (LED-004, §8.1).
  - Period lock and Year_End_CPA_Package (R4).
- **Release:** R1, then R4.

### C07 Receivables and invoicing (AR; 20)
- **Built:** ledger-numbered invoices, send-approval states, Owner-attested manual send, separate delivery and payment states.
- **Changes:**
  - AI sends through the authorized mailbox after per-invoice approval (AR-015).
  - Customer register, aging, payment states.
  - Contract and timesheet billing in R3, together with payroll timesheets.
- **Release:** R2.

### C08 Email connector (EML; 13)
- **Built:** nothing beyond prohibitions; interim procedure is saving emails as PDF into the Inbox.
- **Changes:**
  - Per-company mailbox connection (Outlook.com/Hotmail or Gmail), with read and send authorized separately (EML-001).
  - Folder map in Settings: @Corp/Banking, @Corp/CPA, @Corp/CRA, @Corp/Invoice; only these folders are read, read-only (EML-011, OD-024).
  - Incremental cursor per folder: each run resumes after the last processed email (EML-012).
  - Invoices from the Invoice folder stored as files in the company's Drive folder and registered as sources (EML-013).
  - Message retrieval (EML-008).
  - Approved send with outcome recording and no automatic resend (EML-009).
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

### C11 Vehicle, mileage and parking (VEH; 17)
- **Built:** paid receipts never become bills.
- **Changes:** none; the original design is to be built.
- **Release:** R2 (payroll/T4 impact R3).

### C12 Fixed assets (FA; 9)
- **Built:** ASSET proposal kind only.
- **Changes:** the asset lifecycle as a routine capability (FA-009, OD-008), with book depreciation and CCA/UCC continuity kept separate, posting instructions and readback.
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
  - Draft payslips with CPP, CPP2, EI, federal and Ontario tax (PAY-013).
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

### C19 AI host, Skills and provider governance (AI, SKL; 39)
- **Built:** isolation and approval rules for AI. It also built an in-product Skill runtime that the deployed model does not use (mock and manual providers, leases, epochs, budgets).
- **Changes (OD-018):**
  - The AI host is the primary AI for a session (AI-001).
  - Switching between Claude and ChatGPT needs no checkpoint because all state is in the database.
  - The in-product runtime is frozen, not extended (AI-012…AI-024 apply only if server-side AI is enabled in R5).
  - Skills follow the Skill contract (U03): a versioned instruction document for both assistants plus deterministic tool functions (SKL-001).
  - Independent reviewer AI inside the product, scheduled Skills and custom Skills follow in R5.
- **Release:** R1 (text), R5.

### C20 Owner Gate and posting lifecycle (GATE, PST; 17)
- **Built:** essentially complete.
- **Changes:** Request_Changes and Defer actions (GATE-004); PST-008 wording.
- **Release:** R1.

### C21 Validation and exceptions (EXC; 9)
- **Built:** mostly built.
- **Changes:** upstream snapshot references on results and stale-result flags (EXC-004, EXC-008).
- **Release:** R1.

### C22 Views, reports and deliverables (UI; 11)
- **Built:** approval page only.
- **Changes:** read-only web views of every record (UI-011, R1); versioned exportable reports and workpapers (UI-007); dashboards in R5. The 16 Review-08 deliverables (§20.1) are all retained and are produced by the capability that owns them.
- **Release:** R1, R2, R5.

### C23 Security, recovery and operations (NFR, OPS; 25)
- **Built:** strong security core (isolation, OAuth, least privilege, idempotency, export).
- **Changes:** see §6.
- **Release:** R1.

### C24 Release governance and traceability (REL; 10)
- **Changes:** three-level baseline (REL-001 superseded), RTM per release (REL-005), incremental releases with separate acceptance (REL-006), reviewer advice kept separate from Owner directives (REL-008).
- **Release:** ongoing.

## 6. Security, recovery and release governance: simplified (OD-010, OD-018)

**Principle.** Simplify procedures and Owner effort, not essential controls (reviewer §25, consistent with OD-023 "no removal of mandatory financial controls").

| Area | Keep (essential) | Simplify |
|---|---|---|
| Security | Google sign-in and OAuth for the connector; forced row-level security per company; Owner Gate bound to version and hash; audit history; secrets only in platform secret stores; documents and AI output treated as untrusted data; least-privilege connector scopes | Routine operation needs no shell or WSL (OPS-001). Long-lived connector sign-in, so tokens do not expire every 7 days (OPS-005, KI-02). Fewer, simpler operator steps: one listing and one confirmation per intake batch (INT-016) |
| Recovery | Drive originals as evidence of record; database restorable with lineage intact; restore proven by a drill | Provider point-in-time restore plus a scheduled logical export, both automatic; restore drill run by Claude once per release in an isolated environment, with evidence committed (OPS-003). The Owner approves only a restore into production |
| Release governance | Independent review; builder evidence at an exact commit; Owner authorization to merge and deploy; Owner acceptance | One PR per release. One ChatGPT review round started by the Owner with one prompt; everything inside the round automated on GitHub (OD-022, OPS-004). One Owner authorization, one acceptance. No per-step Owner commands; no Owner-run attestations |
| AI execution | AI cannot approve, post, pay or file | No in-product AI runtime to operate (frozen). Every procedure is something ChatGPT Chat can do: call tools, read GitHub, comment. Anything needing a shell is Claude's (OPS-002) |

**What ChatGPT Chat can and cannot do in this design** (to be verified in Stage 3 against current OpenAI documentation):
- **Can:** call the TaxFinanceAI connector tools, read files the operator uploads in chat, and read and comment on GitHub through its connector.
- **Cannot be relied on for:** running a shell, git, scheduled or unattended jobs, or holding credentials.
- **Consequence:**
  - No operator procedure and no independent-review procedure may require those things.
  - ChatGPT's independent testing uses the review environment through tools (OPS-006) and the evidence at an exact commit.

## 7. Acceptance

- All 52 original acceptance scenarios (AT-001…AT-052) are **retained**. They are run with synthetic fixtures in the release that delivers the capability. CPA-oracle tests AT-041…AT-046 need a CPA-prepared synthetic oracle.
- Each new requirement carries its own acceptance criterion in the register.
- OD-007 adds the reviewer's minimum test list for itemized utilities (reviewer §22).
- Each release is accepted separately by the Owner (REL-006). Builder evidence is never presented as independent verification. Tests not run are reported as NOT_EXECUTED, BLOCKED or NOT_INDEPENDENTLY_VERIFIED.

## 8. Resolved conflicts

### 8.1 LED-004 CPA_ONLY_BY_DESIGN versus OD-005 ledger-first

**Resolution (proposed):**
- **Default.** Ledger-first applies to every CPA adjusting entry: the AJE is posted in the authoritative ledger and verified by re-import (LED-004, LED-008).
- **Exception.** CPA_ONLY_BY_DESIGN is kept only as an exception state, never as a default or a bulk status. Each use needs:
  - CPA evidence of why the entry is not booked;
  - an Owner approval with a reason;
  - a reconciling line in the trial-balance bridge of the CPA package.

**Why keep the state at all:** some CPA entries legitimately exist only in the CPA's statements or tax working papers. Removing the state would force false bookings or hide real differences.

### 8.2 Other conflicts

| Conflict | Resolution |
|---|---|
| CORE-011, UI-001, UI-008, AI-019 (RETAIN) versus the chat-only release | Read-only web views in R1 (UI-011); no amendment of the requirements |
| In-product AI runtime (AI-012…AI-024) versus OD-018 | Requirements retained for optional server-side AI (R5); runtime frozen; no further investment. U05 adapters stay dormant, not deleted |
| H-2 custody through the Owner's command line versus OD-010/OD-018 | INT-016 and OPS-001 require intake without command line while keeping byte-proof; the mechanism is a Stage 2 architecture decision |
| U11 deferral versus SET-001/SET-002 | Single company-scoped CPA role now; multi-staff practice installation DEFERRED, not removed |
| OD-021 ("do not use the Owner as the bridge") versus OD-022 | OD-022 is later and specific: the Owner starts each review round with one prompt; everything after is automated |
| Review-08 MVP dispositions DEFER/SIMPLIFY versus OD-012 | Every retained requirement now has a release; DEFER in the MVP sense no longer means "not planned" |

## 9. Open Owner decisions

Only decisions that are genuinely the Owner's are listed.

| ID | Decision | Recommendation |
|---|---|---|
| OQ-01 | Approve this Product Master BRS, the register and the Release Roadmap as the proposed new baseline after the ChatGPT review round | Approve after the review findings are processed |
| OQ-02 | When a CPA operates TaxFinanceAI for client companies, on what basis does the CPA approve (SET-013)? | Record CPA_ENGAGEMENT per client with the client's written authorization as evidence. The alternative, the client signing in to approve each item, adds a second person and conflicts with the single-operator directive |

Not asked, because the directives already settle them: book of record (OD-014), personal records (OD-016), 2025 document types and payroll/dividend facts (OD-017), web views versus chat-only (CORE-011 is retained), freezing the in-product runtime (OD-018).

Possible later cost decision: if Stage 3 finds that a free tier or a connector cannot carry a capability, the cost question comes to the Owner then, with figures.

## 10. Next steps

1. ChatGPT reviews this baseline. The Owner starts the round with one prompt (OD-022); the record returns on GitHub.
2. Claude processes the findings.
3. The Owner decides OQ-01 and OQ-02.
4. Stage 2 adjusts the architecture to R1. Stage 3 checks technology and connector feasibility for R1 and R2: AI host reading originals, Drive without a CLI, email connector, free-tier limits, ChatGPT Chat tool use.
