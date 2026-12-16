# TaxFinanceAI — Product Master Business Requirements (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-PMBRS-001 |
| Revision | 0.9 (2026-12-16): re-baseline v1.0. Owner requirements OR-01…OR-13 recorded as OD-058…OD-070 and decisions D-01…D-13 (TFAI-DEC-REBASELINE-001): scope statement (§1, OD-058), one user per installation (§3.1, OD-070), release order R1a, R1b, R2…R6 (D-12), out-of-scope and conditional lists updated (§2.2, §2.4), records retention without self-deletion (§6, OD-068), §8.7 added; register rev 1.0 (421 rows; counts in §5.0). Builder update, not independently reviewed (review route D-03). Rev 0.8 (2026-12-12): Owner directives OD-052…OD-057 on the independent review TFAI-RR-S3-CODEX-001: CPA authorization record only (SET-013, SET-014, GATE-006 amended), no customer AI provider choice (AI-026, AI-032 amended, NFR-018 reduced), last four account digits (NFR-020 new; INT-002, INT-015 amended), single Neon backup set with Drive history and full recovery from Drive (OPS-003, OPS-009, NFR-006 amended). Register 402 rows, R1 127. Rev 0.7 (2026-12-12): 0.6 plus Owner directives OD-046…OD-051 recorded in the final Stage 3 review TFAI-RR-S3-REV-003 (INT-016, UI-014, AI-029, AI-030, AI-033 amended; UI-016, OPS-011, OPS-012 new). Builder update, not independently reviewed (the Owner directed no further Stage 3 review round). Rev 0.6: 0.5 plus Owner directives OD-044 (PWA interface design: UI-013 amended, UI-014, UI-015) and OD-045 (dynamic AI instruction file: AI-033), and NFR-006 aligned with OPS-003/OD-040 (independent drill by ChatGPT). Builder update during Stage 3, not independently reviewed. Rev 0.5: 0.4 plus Owner directives OD-035…OD-042 and Stage 2 review TFAI-RR-S2-REV-001 corrections to AI-029…AI-032, INT-016, OPS-003, OPS-006, OPS-009, EML-008, EML-011, YIN-009, CORE-015; new SRC-009, EML-014, YIN-010, OPS-010. Builder update during Stage 2, not independently reviewed |
| Prepared by | Claude (builder), Stage 1 of the re-review; rev 0.9 in the re-baseline (2026-12-16) |
| Status | **STAGE 1 CONCLUDED** by Owner direction OD-034 (recorded in TFAI-RR-S1-REV-003). Carried into Stage 2 as the working product baseline. Revision 0.4 itself was not independently reviewed: REV-003 reviewed 0.3 at commit `333c33d`, and the Owner directed that no further Stage 1 review round follow. This is not production acceptance and authorizes no implementation, paid service, deployment or financial action. Requirement texts stay PROPOSED until the authorization of the release that delivers them. Rev 0.9 is part of the baseline v1.0 candidate, which the Owner approves at an exact commit (D-03, C-9) |
| Supersedes when approved | Review-08 as the *product* baseline (Review-08 stays the historical record, unchanged) and BRS MVP 0.2 as the *scope* baseline for releases after v0.1.0-phase1 |
| Detail | Every requirement, original and new, is in `TFAI_BRS_ReReview_Register.csv` (rev 1.0; counts in §5.0, generated from the register). This document states the product, its rules, its capabilities and the decisions; the register carries the per-requirement fields |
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

**Scope statement (OD-058, verbatim intent of OR-01).** Wave (or other software) keeps the books. TaxFinanceAI covers all company finance and tax work outside bookkeeping, including bank and card statement to ledger reconciliation and T2 draft preparation. Filing is done by the CPA; the system never files.

TaxFinanceAI is an AI-first, Skill-first financial operations product for Canadian corporations, with Ontario CCPCs as the first complete jurisdiction. The user drops in whatever records exist, once a year and as they arrive. The AI assistant reads them through company-scoped tools. Deterministic rules in the database check every figure, and every figure is traced to its records and rules (NFR-021, OD-067). The product prepares source-linked proposals, reconciliations, workpapers, the compliance calendar, the CPA delivery package and CPA-compatible T2 drafts. A human confirms every consequential step.

The company's own accounting system (Wave or another) stays the ledger of record. **TaxFinanceAI does not keep the books** (OD-014, OD-058). It tells the user exactly what to enter, reads the ledger back to verify, and reconciles. It never posts to the ledger, never pays and never files (CORE-003, CORE-016).

An installation is used by **one user** (OD-070, amending OD-013): a business owner running their own companies, or one CPA running client companies, with any number of isolated companies. The user works through Claude or ChatGPT as the main interface and can do all daily work without an AI in the PWA.

## 2. Scope

### 2.1 In scope: the complete original design (OD-012)

All 15 original business scenarios (S1–S15) and all 28 requirement families remain in scope and are scheduled in releases R1a–R6 (release order D-12; roadmap rev 0.7 §0 maps the old numbers):

| Scenario | Capability | Release |
|---|---|---|
| S1 Company and sources | C01, C02 | R0 built; R1a completes (company selector R1b) |
| S2 Intake | C03, C04 Yearly-Intake | R1a (intake, extraction), R1b (Yearly-Intake); prior-year acceptance run R2 |
| S3 Banking | C05 | R1a (statement checks), R1b (reconciliation) |
| S4 Ledger and close | C06 | R1b (snapshots, correction loop, opening balances, GL detail); R2 (one-click CPA package); R4 (lock, tax components) |
| S5 Receivables | C07, C08 email | R3 (timesheet billing R5) |
| S6 Payables | C09, C08 | R1b (extraction), R3 (depth) |
| S7 Office rent and itemized utilities | C10 | R3 |
| S8 Vehicle and parking | C11 | R3 |
| S9 Fixed assets | C12 | R3 |
| S10 Investments | C13 | R3 (tax workpapers R4) |
| S11 Corporate tax and GST/HST | C16 | R1b (compliance calendar), R3 (HST working), R4 (complete CPA set, T2 draft) |
| S12 Payroll | C14 | R5 |
| S13 Shareholders | C15 | R2 (continuity, loan repayment monitoring), R4 (dividends, T5) |
| S14 Legal records | C17 | R6 |
| S15 Planning | C18 | R2 (owner compensation optimizer), R6 (other planning) |

### 2.2 Out of scope

| Item | Basis |
|---|---|
| Keeping the books (an internal general ledger of record) | OD-014 |
| Personal and family (household) records; personal T1 | OD-016; TAX-013 revised |
| Automatic payments, transfers, trades, tax filings, unapproved ledger postings | Review-08 prohibitions, retained |
| Filing any return or form with CRA or a government service; posting to the external ledger, including API posting and API invoice creation (AP-009, AR-007, PST-005, PST-006); electronic filing (TAX-015); initiating a payment. Filing is done by the CPA | OD-058; CORE-003, CORE-016 (rev 0.8 listed API posting and electronic filing as conditional) |
| A second user, staff accounts, roles other than the single user, invitations or approval hierarchies in an installation | OD-070; SET-001, SET-002, SET-012 |

### 2.3 Deferred (kept, no release planned)

| Item | Basis |
|---|---|
| Advanced CPA Workspace: practice dashboards, CPA Administrator and CPA Staff roles, multi-staff practice installations (U11) | OD-003, OD-019 |


The deferred part is the child row SET-001.D in the register, so the parent row's delivered part is not hidden (S1R2-04). **Open point:** OD-070 (one user per installation) points to removing SET-001.D from scope; it stays DEFERRED until the Owner confirms. The Company User role (child row SET-012.D) is **removed** from scope by OD-070 and kept as a row for traceability.

### 2.4 Conditional (allowed later only after verified support and separate approval)

Bank API connectivity (Review-08 CA-029, not ratified), the in-product server-side AI runtime (AI-012, AI-013, AI-018, AI-021…AI-024, SKL-010) the OPTIONAL_AI_REVIEWED state (PST-002) and the Wave API read for GL detail (LED-010; the report export is used until then). Ledger API posting, API invoice creation and electronic filing are no longer conditional; they are out of scope (§2.2). The register names each conditional part in the column Deferred_or_Conditional_Part; the rest of the same requirement is delivered in its scheduled release.

## 3. Operating model

### 3.1 Roles

One installation serves **one user with one role** (OD-070, amending OD-003 and OD-013; D-04).

| Role | Who | Authority |
|---|---|---|
| User | One person per installation: a company Owner operating their own companies, or one CPA operating client companies. Any number of isolated companies (SET-012; design target at least 100), switched from one company selector (SET-015) | Every confirmation for every company of the installation, recorded with user, time, object version and hash; no capacity distinction between Owner and CPA is recorded or displayed (GATE-006). Every company membership is OWNER; the membership row is the internal company-access and isolation anchor, never shown as "members" (SET-002). A CPA engagement or authorization document may be recorded as a company record; it has no effect on permissions or approvals (SET-013, SET-014, OD-052) |
| AI assistant | Claude or ChatGPT acting for the signed-in user | None of its own. It is an untrusted client of company-scoped tools (AI-001 revised) |

No second user, staff accounts, reviewer roles, invitations or multi-level approval chains. Multi-staff CPA practices (U11) stay deferred (§2.3).

### 3.2 Yearly lifecycle (replaces All-Intake, OD-002)

```
Company set up; fiscal year designated by its start and end dates (YIN-009, OD-031)
  → Yearly-Intake run (mode HISTORICAL_FILED, CURRENT_YEAR, INCREMENTAL or RE_INTAKE)
      → coverage inventory and missing-evidence list
      → originals registered (Drive Inbox; mail folders from R3), extraction records, operator confirmation
      → ledger snapshots imported; opening balances against prior CPA-final statements
      → bank reconciliation; discrepancies → ledger correction → re-import → diff verified
      → business Skills: AP, AR, office, vehicle, assets, investments, payroll, shareholder
      → proposals → Owner Gate → manual posting in the ledger → readback
      → monthly workpapers (rent, itemized utilities, HST, payroll)
  → year-end: close checklist, CPA package, tax workpapers, next-year instalment schedules
  → filed outcome (returns, assessments) ingested as next year's HISTORICAL_FILED input
```

The same pipeline runs incrementally for a single document or month (YIN-006).

**R1 boundary (S1R2-06).** In R1 a Yearly-Intake run covers custody, coverage, supported extraction, the ledger and bank loop, opening balances, and historical returns and assessments as reference records (no tax recomputation). Email enters as files saved into the Inbox (EML, INT-017) until R3. Every domain not yet delivered is reported as INCOMPLETE_CAPABILITY_NOT_DELIVERED, never as complete. YIN-008 lists when each domain joins: R2 shareholder continuity, the CPA delivery package and the prior-year acceptance run; R3 email, AP/AR, office, vehicle, assets, investments; R4 tax workpapers and CRA reconciliation; R5 payroll. A document format counts as supported only after a passing test (INT-001).

### 3.3 Interfaces

| Interface | Use |
|---|---|
| Claude or ChatGPT with the TaxFinanceAI connector | Main working interface: intake, questions, proposals, workpapers |
| Web page (`/app/`), installable PWA, responsive, classical European dark theme with the company logo, touch-first (UI-013…UI-016, OD-044, OD-047) | Approvals (built); in R1 read-only views of every record (UI-011) and the minimum non-AI management set (UI-012): approve, reject, request changes, defer; confirm extraction; resolve exceptions; start, cancel or restart an intake batch or task; connector status and current settings. Company settings are entered in PWA forms with the database authoritative and a generated Google Doc rendition in Drive (OD-062, D-05; amends OD-029 and the YAML settings files of FD-S3); every field follows one rule of the field rule table, checked as typed and by the database (UI-017, OD-061) |
| Drive Inbox and email mailbox | Where documents arrive; originals stay there. Mail is read through the provider's supported connector on the operator's delegated authority (OD-026) |
| The ledger (Wave or other) | Where the user or the CPA posts by hand; exports, including general-ledger detail (LED-010), come back as snapshots. TaxFinanceAI never posts (CORE-016) |
| Todoist | Compliance calendar tasks, one project with a section per company, synchronized daily by the Worker with the Owner's token (TAX-028, D-09) |
| Daily Log (Google Doc in the Owner's Drive) | Read at the start and appended at the end of every AI work session (OPS-013, OD-060); never in the repository |

## 4. Product-wide rules

All 14 original CORE requirements are retained, CORE-015 and CORE-016 are new. Enhanced:

- **CORE-003 / CORE-004:** the ledger of record is external and named only in the company profile; TaxFinanceAI performs the finance and tax work outside bookkeeping and never keeps the books, posts, pays or files (OD-058). CORE-016 makes the prohibition testable over every tool, route and scheduled job.
- **CORE-007:** lineage Report → Calculation → FinancialEvent → ExtractedFact → OriginalSource, then Proposal → Approval → Posting → Readback → Reconciliation. Every extracted fact has an extraction record (INT-015). This closes the break at the extraction step found in Stage 1.
- **CORE-011:** ordinary authorized viewing **and management** never depend on an AI chat (UI-011 views, UI-012 operations). AI-dependent work such as extraction may degrade without an assistant.

**Single-operator control model (CORE-015, OD-033).** One operator or operating account, including a CPA with several client companies. No multi-level approvals or extra roles. Routine intake, extraction, validation, deterministic calculation and draft reports need no separate approval; consequential financial actions use single or eligible batch approval. Task state is recoverable, with timeout, cancellation, restart and retry. A local exception, missing document or unavailable capability blocks only what depends on it. Company isolation, authorization, financial integrity, evidence, duplicate-operation prevention and recovery are kept. No procedural or technical deadlock may stop the operator or the development project.

Unchanged and already enforced in v0.1.0-phase1 (builder evidence only): company isolation with forced row-level security, evidence precedence, approval gates bound to version and hash, untrusted content treated as data, immutable originals, no claim of completion without readback.

## 5. Capabilities

Each capability lists the original requirement IDs, what v0.1.0-phase1 delivers, the proposed changes, and the release. Per-requirement detail is in the register. The row count in each heading is the number of register rev 1.0 rows with that Capability_ID.

### 5.0 Register counts (generated)

<!-- GEN:brs-counts -->
421 rows: 330 original (Review-08) and 91 new (including deferred and removed child rows); R1a 63, R1b 82, R2 9, R3 87, R4 26, R5 16, R6 28, R0 98, ongoing 10, deferred 1, removed 1
<!-- /GEN:brs-counts -->

<!-- GEN:release-counts -->
| Release | Original requirements | New requirements | Total |
|---|---|---|---|
| R0 (no further delivery) | 98 | 0 | 98 |
| R1a | 34 | 29 | 63 |
| R1b | 49 | 33 | 82 |
| R2 | 5 | 4 | 9 |
| R3 | 73 | 14 | 87 |
| R4 | 22 | 4 | 26 |
| R5 | 11 | 5 | 16 |
| R6 | 28 | 0 | 28 |
| Ongoing governance | 10 | 0 | 10 |
| Deferred child rows | 0 | 1 | 1 |
| Removed from scope (kept for traceability) | 0 | 1 | 1 |
| **Total** | **330** | **91** | **421** |

Text changes are counted apart from delivery (S1R2-04): 56 original rows have revised text (Text_Change YES or AMENDED); 8 of them need no delivery and stay in R0. R1 = R1a + R1b: 145 rows.
<!-- /GEN:release-counts -->

### C01 Company, tenancy and access (CORE, SET; 33 rows)
- **Built:** isolation, Owner Gate, profile basics, offboarding, credential handling.
- **Changes:** one user, one role, many isolated companies (SET-001, SET-002, SET-012 as amended by OD-070); company selector for at least 100 companies (SET-015); CPA authorization document recorded as a company record only (SET-013) and drafted from a template (SET-014), with no effect on permissions (OD-052, OD-070); single-user control model (CORE-015, OD-033); scope guard (CORE-016, OD-058); onboarding fields for filed years, CRA accounts and designated ledger entered in PWA forms (SET-004, D-05); SET-007 configuration artefacts superseded by assistant project instructions, Skill documents and the profile.
- **Release:** R1a (company selector R1b).

### C02 Source custody (SRC, DOC; 22 rows)
- **Built:** byte-verified custody of originals in the operator's Drive, content-addressed copies, versions, duplicate detection.
- **Changes:** intake with no command-line step (INT-016) while keeping the byte-proof; source connections with status and expiry (SRC-002, OPS-005); Word documents (DOC-013).
- **Release:** R1a; email connection R3.

### C03 AI document intake and extraction (INT, DOC-005/006; 18 rows)
- **Built:** CSV, text and text-layer PDF as evidence; explicit failure for text-less PDFs.
- **Missing:** extraction of fields and lines into records; scans, images, spreadsheets, Word, ZIP.
- **Changes:**
  - All formats, including Word (INT-001, DOC-013).
  - The AI host reads originals through a read-only tool, and deterministic parsers are used where the format allows (INT-002).
  - Statements in any format become statement lines after the balance check and operator confirmation (INT-014).
  - Extraction records with confirmation state (INT-015); amounts read from images, scans or by OCR/AI need the user's confirmation next to the image region (OD-059).
  - Supported inputs (OD-059): PDF (text and scanned), JPG/JPEG and PNG, XLSX (XLS by validated conversion), DOCX (DOC by validated conversion; DOCM text only, macros never run), CSV, HTML, EML with attachments (INT-017), ZIP (INT-007) and Google-native Docs and Sheets (INT-018).
- **Release:** R1a.

### C04 Yearly-Intake (new family YIN; 11 rows)
- **Content:**
  - Four modes.
  - Coverage inventory.
  - Idempotent, version-aware re-runs.
  - Opening balances and ledger/CPA-final comparison (R1b); tax recomputation compared with filed returns (R4).
  - A prior filed year run as an acceptance run against the CPA-prepared T2: every difference listed line by line (YIN-011, OD-068): GIFI level in R2, full T2 in R4.
  - Year status report and company Knowledge.
  - Incremental use.
  - Ledger-report ingestion.
  - Domain completion milestones (YIN-008).
  - Explicit fiscal period by start and end date, including periods spanning two calendar years and short periods; statutory periods (payroll, information returns, GST/HST) kept separately (YIN-009, OD-031).
- **Release:** R1b (incremental use YIN-006 in R1a; boundary in §3.2); R2 prior-year acceptance run (YIN-011); R2–R5 domains through YIN-008.

### C05 Banking and reconciliation (BNK; 14 rows)
- **Built:** account registry, balance check, coverage gaps, transfer pairing, 1:1 matching.
- **Changes:** every statement, in any format and by any extraction method, checked for opening + lines = closing and for continuity with the previous statement; a failure is an exception that confirming values cannot clear (BNK-003, OD-059); bank reconciliation report bank-vs-ledger with correction requests (BNK-014); 1:N matching; more line kinds; FX with documented rate source.
- **Release:** R1a (BNK-003), R1b.

### C06 Ledger snapshots, correction and close (LED, CLS; 13 rows)
- **Built:** snapshot import from a CSV ledger export, readback with token, POSTED_PENDING_VERIFICATION.
- **Changes:**
  - Ledger exports imported monthly, at year-end and after each correction (LED-002).
  - Correction loop with re-import and diff verification (LED-008, OD-005).
  - Chart-of-accounts map with GIFI (LED-009).
  - Opening balances (LED-003, YIN-004).
  - CPA adjusting entries (LED-004, OD-027): taken from the CPA reports, differences identified, adjusted offline in the external ledger, updated ledger reports re-imported and verified. No separate adjustment ledger, no automatic posting, no CPA-only state; tax-only differences stay in tax workpapers.
  - General-ledger detail snapshots from the Wave report export (LED-010, OD-069).
  - One-click CPA package with trial balance, GL detail, adjusting entries, reconciliations, source documents, traces and manifest (CLS-003, OD-066) in R2; period lock and tax components in R4.
- **Release:** R1b, R2 (CPA package), R4.

### C07 Receivables and invoicing (AR; 20 rows)
- **Built:** ledger-numbered invoices, send-approval states, Owner-attested manual send, separate delivery and payment states.
- **Changes:**
  - AI sends through the authorized mailbox after per-invoice approval (AR-015).
  - Customer register, aging, payment states.
  - Contract and timesheet billing in R5, together with payroll timesheets.
- **Release:** R3.

### C08 Email connector (EML; 14 rows)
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
- **Release:** R3.

### C09 Payables, expenses and reimbursements (AP; 14 rows)
- **Built:** paid receipt never becomes an unpaid bill; manual posting instructions; non-resident and imported-service flags.
- **Changes:** supplier document fields and payment status captured by extraction (AP-001, AP-003) in R1b; bill and payment matching, statuses and batch review in R3.
- **Release:** R1b and R3.

### C10 Office rent and itemized utilities (OFC; 15 rows)
- **Built:** nothing beyond the prohibition on assuming personal rent is deductible.
- **Changes (OD-007):**
  - The categories RENT, ELECTRICITY, NATURAL_GAS, WATER_SEWER, INTERNET and OTHER_UTILITY (OFC-002).
  - A separate Rent workpaper and an itemized Utility workpaper, one line per source document, with category subtotals and monthly total (OFC-005, OFC-012).
  - Area-based ratio with evidence (OFC-013).
  - Double-claim prevention (OFC-014).
  - Monthly ledger-entry files (OFC-015).
  - Mathematical allocation is kept separate from tax eligibility, and no ITC is assumed.
- **Release:** R3.

### C11 Vehicle, mileage and parking (VEH; 18 rows)
- **Built:** paid receipts never become bills.
- **Changes:** parking expense intake and monthly reporting (VEH-018, OD-032): Drive and email evidence; service date taken from the evidence, kept apart from email and payment dates; net, HST and gross amounts; monthly detail and totals with ledger posting instructions; duplicates across Drive and email detected; no assumed HST or ITC eligibility. Otherwise the original design is to be built.
- **Release:** R3 (payroll/T4 impact R5).

### C12 Fixed assets (FA; 9 rows)
- **Built:** ASSET proposal kind only.
- **Changes:** the asset lifecycle as a routine capability (FA-009, OD-008): ownership and transfer method, original cost and currency with evidence, book classification and in-service date, with book depreciation and CCA/UCC continuity kept separate, posting instructions and readback.
- **Release:** R3.

### C13 Investments (INV; 12 rows)
- **Built:** none.
- **Changes:** holdings and income from statements, GICs at banks (INV-011), book versus market, realized versus unrealized. Structured-note analysis and investment tax workpapers follow in R4.
- **Release:** R3.

### C14 Payroll and timesheets (PAY; 15 rows)
- **Built:** flag for unresolved remuneration (partial).
- **Changes (OD-001):**
  - Employee register with restricted fields (PAY-011).
  - Timesheet templates and collection (PAY-012).
  - Draft payslips with CPP, CPP2, EI, federal and Ontario tax (PAY-013). A draft is never permission to pay, remit or file.
  - Employee and employer portions accounted separately (PAY-014).
  - Remittance reconciliation and T4 data (PAY-015).
- **Release:** R5 (PAY-010 flagging in R1b).

### C15 Shareholder accounts and dividends (SHL; 11 rows)
- **Built:** none.
- **Changes:** continuity per shareholder and classification of withdrawals (SHL-001, SHL-002) in R2, with repayment-deadline monitoring under ITA 15(2.6) and warnings at 90, 30 and 7 days (SHL-011, OD-069; advisory, the CPA decides); dividends, GRIP/RDTOH/CDA links and T5 drafts in R4.
- **Release:** R2 and R4 (owner-paid costs SHL-008 in R3).

### C16 Corporate tax, GST/HST and CPA workpapers (TAX; 28 rows)
- **Built:** Ontario checklist for 2025–2026, rule-pack gating, a generic workpaper; T2 and HST templates disabled.
- **Changes (OD-009, OD-015):**
  - Compliance calendar: dated CRA deadlines from company facts with rule IDs and sources, a versioned rule pack and Todoist tasks without duplicates (TAX-026…TAX-028, OD-065) in R1b; TAX-012 keeps assessments and instalment amounts (R4).
  - HST working paper per period (R3).
  - Applicable form set determined per company and year (TAX-023).
  - Complete T2/GIFI draft workpapers for current and prior filed years (TAX-001, TAX-025).
  - Next-year corporate tax and GST/HST instalment schedules (TAX-021, TAX-022).
  - CRA account reconciliation (TAX-024).
  - Information-return register.
  - Drafts are never represented as filed.
- **Release:** R1b (compliance calendar), R3 (HST working), R4.

### C17 Corporate legal records (LEG; 10 rows)
- **Changes:** none; the original design is to be built.
- **Release:** R6.

### C18 Planning (PLN; 9 rows)
- **Changes:** none; the original design is to be built.
- **Release:** R2 (owner compensation optimizer, PLN-008, PLN-009), R6.

### C19 AI host, Skills and provider governance (AI, SKL; 44 rows)
- **Built:** isolation and approval rules for AI. It also built an in-product Skill runtime that the deployed model does not use (mock and manual providers, leases, epochs, budgets).
- **Changes (OD-018):**
  - The AI host is the primary AI for a session (AI-001).
  - The in-product runtime is frozen, not extended. The **outcomes** of AI-012, AI-013, AI-018 and AI-021…AI-024 (no lost work, no stale writes, budgets and pinning) are delivered in R1b on the AI-host path through four new requirements; the server-side runtime part stays conditional (R6).
  - AI-029 durable task record with a minimal state model and execution generation; any host resumes only from it and revalidates unverified intermediate results; the operator can cancel, restart or retry, idle tasks time out, and no persistent lock blocks the operator.
  - AI-030 execution-generation fencing plus expected-version compare-and-set; superseded or stale writes are rejected and audited; idempotency keys prevent duplicate external operations.
  - AI-031 unresolved-operation quarantine for ambiguous outcomes, blocking only dependent actions.
  - AI-032 provider and data-category authorization checked on every tool call on the actual host path, with a distinct OAuth client per host.
  - Skills follow the Skill contract (U03): a versioned instruction document for both assistants plus deterministic tool functions (SKL-001).
  - Independent reviewer AI inside the product, scheduled Skills and custom Skills follow in R6.
- **Release:** R1b (AI-host path, Skill contract), R6 (conditional runtime, reviewer AI, schedules).

### C20 Owner Gate and posting lifecycle (GATE, PST; 17 rows)
- **Built:** essentially complete.
- **Changes:** Request_Changes and Defer actions (GATE-004); PST-008 wording.
- **Release:** R1a (single-user confirmation, GATE-006), R1b; external email sends R3.

### C21 Validation and exceptions (EXC; 9 rows)
- **Built:** mostly built.
- **Changes:** upstream snapshot references on results and stale-result flags (EXC-004, EXC-008).
- **Release:** R1a.

### C22 Views, reports and deliverables (UI; 18 rows)
- **Built:** approval page only.
- **Changes:** read-only web views of every record (UI-011, R1); minimum non-AI management operations (UI-012, R1); responsive web usable on desktop and phone as an installable PWA, with a classical European dark theme (optional light theme), logos uploaded and selected per company in the PWA (UI-016, OD-063) and touch-first, humane interaction where a consequential decision always needs an explicit confirmation (UI-013…UI-016, OD-044, OD-047); simplicity rules: one primary action per screen, any daily task in at most three taps, prompts of at most two short sentences (UI-014, OD-061); one field rule per input field enforced as typed and by the database, with hint and message (UI-017, UI-018); versioned exportable reports and workpapers (UI-007); dashboards in R6. The 16 Review-08 deliverables (§20.1) are all retained and are produced by the capability that owns them.
- **Release:** R1b, R3, R6.

### C23 Security, recovery and operations (NFR, OPS; 37 rows)
- **Built:** strong security core (isolation, OAuth, least privilege, idempotency, export).
- **Changes:** see §6; OPS-007 staged release record; OPS-008 local BLOCKED states; OPS-009 scheduled backup files in Google Drive (OD-030); OPS-003 expanded recovery outcomes; Daily Log (OPS-013, OD-060); instance documents as Google Docs (OPS-014, OD-062); Owner reset, archive and delete of one company after a verified backup (OPS-015, OPS-016, OD-068); figure traces (NFR-021, OD-067); the system never deletes data on its own (NFR-013, OD-068).
- **Release:** R1a, R1b.

### C24 Release governance and traceability (REL; 10 rows)
- **Changes:** three-level baseline (REL-001 superseded), RTM per release (REL-005), incremental releases with separate acceptance (REL-006), reviewer advice kept separate from Owner directives (REL-008).
- **Release:** ongoing.

## 6. Security, recovery and release governance: simplified (OD-010, OD-018)

**Principle.** Simplify procedures and Owner effort, not essential controls (reviewer §25, consistent with OD-023 "no removal of mandatory financial controls").

| Area | Keep (essential) | Simplify |
|---|---|---|
| Security | Google sign-in and OAuth for the connector; forced row-level security per company; Owner Gate bound to version and hash; audit history; secrets only in platform secret stores; documents and AI output treated as untrusted data; least-privilege connector scopes | Routine operation needs no shell or WSL (OPS-001). Long-lived connector sign-in, so tokens do not expire every 7 days (OPS-005, KI-02). Fewer, simpler operator steps: one listing and one confirmation per intake batch (INT-016) |
| Recovery | Drive originals as evidence of record; scheduled backup **files in Google Drive** (OPS-009, OD-030) with defined format, scope, frequency, retention, encryption and an integrity manifest; Owner-approved backup policy (NFR-006); stated RPO and RTO; defined custody, retention and access for backups; restore into an isolated, quarantined environment with no external side effects; checks of counts, hashes, source references, lineage, tenant isolation, approval validity and duplicate-free replay | Backups written automatically to Drive and integrity-checked after each run; original source files already in Drive are referenced, not copied again; provider point-in-time restore may supplement but never replaces the files. The drill restores from those files; it is run by Claude before each release is authorized, with evidence committed (OPS-003). Proposed RPO 24 hours and RTO 2 business days, fixed in Stage 2. The Owner approves only a restore into production. **Recovery is not proven today**: no drill has been executed for the deployed release (status REQUIRED_NOT_YET_EXECUTED) |
| Release governance | Independent review; builder evidence at an exact commit; Owner authorization to merge and deploy; rollback plan; post-deployment verification; Owner acceptance | One PR per release. One ChatGPT review round started by the Owner with one prompt; everything inside the round automated on GitHub (OD-022, OPS-004). One release record per release (OPS-007), completed in three stages with no circular dependency: PRE_DEPLOYMENT (commits, artifacts, builder and independent evidence or explicit NOT_EXECUTED/BLOCKED, migration and rollback plan, restore drill) before the Owner's deploy authorization; DEPLOYED (authorization reference, deployment, post-deployment verification); ACCEPTED (the Owner's decision). A missing PRE_DEPLOYMENT field blocks only the deployment step. One Owner authorization, one acceptance. No per-step Owner commands; no Owner-run attestations. When a required test, connector, oracle or document is unavailable, only the affected step is BLOCKED or INCOMPLETE; unrelated development and financial work continue (OPS-008) |
| Records retention | Mandatory retention periods and legal holds (NFR-013, SET-009); the system never deletes data on its own (OD-068) | R1a: a record of where the books and records are kept and the no-self-deletion rule: no automatic purge, expiry or retention deletion; the only deletions are the Owner's reset, archive or delete commands after a verified backup (OPS-015, OPS-016) and the backup rotation recorded as the Owner's standing policy (OD-055, D-07), each logged. R4: retention classes and legal holds |
| AI execution | AI cannot approve, post, pay or file; neither can any tool, web operation or job (CORE-016) | No in-product AI runtime to operate (frozen). Every procedure is something ChatGPT Chat can do: call tools, read GitHub, comment. Anything needing a shell is Claude's (OPS-002) |

**What ChatGPT Chat can and cannot do in this design** (to be verified in Stage 3 against current OpenAI documentation):
- **Can:** call the TaxFinanceAI connector tools, read files the operator uploads in chat, and read and comment on GitHub through its connector.
- **Cannot be relied on for:** running a shell, git, scheduled or unattended jobs, or holding credentials.
- **Consequence:**
  - No operator procedure and no independent-review procedure may require those things.
  - ChatGPT's independent testing uses the review environment through tools (OPS-006) and the evidence at an exact commit.

## 7. Acceptance

- All 52 original acceptance scenarios (AT-001…AT-052) are **retained**; AT-053…AT-064 were added in Stage 3 and AT-065…AT-078 in the re-baseline (one per Owner requirement OR-01…OR-13, two for OR-11). They are run with synthetic fixtures in the release that delivers the capability. CPA-oracle tests AT-041…AT-046 need a CPA-prepared synthetic oracle.
- **Every** requirement, original or new, carries its own acceptance criterion in the register, derived from its own text, with a negative case where the text states a prohibition (S1R2-05). Each row states its criterion type (Acceptance_Criterion_Type); the counts below are generated. The rev 0.4 counts were 82 SPECIFIC and 313 OUTCOME_RESTATEMENT. The outcome restatements keep the observable outcome now; their executable test definitions are written in the release FSD that delivers them (Test_Definition_Status), and the Owner is not asked to review individual technical test definitions (S1R3-02). Specific criteria are written for CORE-007, GATE-004, SKL-002, LED-004, OFC-012, EML-001, EML-008, EML-009, FA-009, CLS-003, SET-013, GATE-006, OPS-003, YIN-004, INT-001, CORE-011, UI-001 and all new rows. Family-level scenario references are only a pointer to the scenarios, not the criterion.

<!-- GEN:criterion-types -->
Register rev 1.0: 176 rows SPECIFIC and 245 OUTCOME_RESTATEMENT. Every R1a and R1b row is SPECIFIC (145 rows; criteria in TFAI-FSD-1.0 Part D).
<!-- /GEN:criterion-types -->

- `TFAI_Acceptance_Scenario_Inventory.csv` lists AT-001…AT-078 with a generic title, the historical MVP treatment, the target release and milestones, the oracle type and fixture dependency, and separate builder, independent and acceptance status. Target_Release is the release in which the **full** scenario is executed; Coverage_Type distinguishes FULL, PARTIAL_MILESTONES + FULL and REGRESSION_CARRY_FORWARD + FULL; a partial milestone is never reported as the scenario passing, and R0 safety scenarios AT-016, AT-018, AT-025, AT-026 are carried forward as regression from R1a (S1R3-03). Targets per release (generated):

<!-- GEN:scenario-counts -->
| Target release | Scenarios |
|---|---|
| R1a | 13 |
| R1b | 25 |
| R2 | 3 |
| R3 | 15 |
| R4 | 13 |
| R5 | 6 |
| R6 | 3 |
| **Total** | **78** |
<!-- /GEN:scenario-counts -->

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

## 8.7 Owner requirements of the re-baseline (OD-058…OD-070, 2026-12-16)

The Owner's requirements OR-01…OR-13 are recorded verbatim in the Owner Directive Register §3.12; the analysis and the register changes are in TFAI-RB-02 §4; decisions D-01…D-13 in TFAI-DEC-REBASELINE-001.

| OD | OR | Summary | Register rows |
|---|---|---|---|
| OD-058 | OR-01 | Scope: Wave keeps the books; TaxFinanceAI does all finance and tax work outside bookkeeping, including statement-to-ledger reconciliation and T2 drafts; the system never files | CORE-003 amended; CORE-016 new; AP-009, AR-007, PST-005, PST-006, TAX-015 conditional parts now out of scope; GATE-001 milestone |
| OD-059 | OR-02 | All input formats; statement totals verified; no silent acceptance | INT-001, INT-015, BNK-003 amended; INT-017, INT-018 new |
| OD-060 | OR-03 | Daily Log in Google Drive, read and appended by every AI session | OPS-013 new |
| OD-061 | OR-04 | Simple PWA; field rules by data type and meaning, enforced in the PWA and the database | UI-014 amended; UI-017, UI-018 new; field rule table `docs/design/TFAI_PWA_Field_Rule_Table.csv` |
| OD-062 | OR-05 | Instance documents as Google Docs; governance documents stay Markdown in Git | OPS-014 new; settings by PWA form with a Google Doc rendition (D-05) |
| OD-063 | OR-06 | Logo upload and selection in the PWA | UI-016 amended |
| OD-064 | OR-07 | Owner compensation optimizer (salary/dividend, total burden including CPP) | PLN-008, PLN-009 new; PLN-003 reduced |
| OD-065 | OR-08 | Compliance calendar with Todoist | TAX-026…TAX-028 new; TAX-012 reduced |
| OD-066 | OR-09 | One-click CPA package in CPA formats | CLS-003 amended and moved to R2 |
| OD-067 | OR-10 | Every figure traced to its records and rules | NFR-021 new; DOC-005 amended |
| OD-068 | OR-11 | Owner reset after a verified backup; no self-deletion; prior-year acceptance run | NFR-013 amended; OPS-015, OPS-016, YIN-011 new |
| OD-069 | OR-12 | Shareholder loan repayment monitoring from Wave data | SHL-011, LED-010 new; SHL-001…SHL-004 moved to R2 |
| OD-070 | OR-13 | One user, one role, many companies | SET-001, SET-002, SET-012, SET-013, SET-014, GATE-006 amended; SET-015 new; SET-012.D removed |

Register data corrections made in rev 1.0 (no change of meaning): NFR-020 had Review08_Line "—", Delivered_In_v0.1 "NO" and Release_v0.1_Status "NOT_DELIVERED", outside the column value sets; corrected to NEW, NONE and NONE.

## 9. Owner decisions

Re-baseline (2026-12-16): decisions D-01…D-13 were approved as recommended (TFAI-DEC-REBASELINE-001). Open for the Owner: approval of baseline v1.0 at the exact commit (C-9, route D-03); confirmation that SET-001.D (multi-staff CPA practices, U11) is removed from scope under OD-070 (recommended) or stays deferred.

Stage 1 decisions (historical):

| ID | Decision | Outcome |
|---|---|---|
| OQ-01 | Conclude Stage 1 on this baseline | Decided by OD-034: Stage 1 concludes after this correction package without a further review round; Stage 2 starts. Not production acceptance |
| OQ-02 | CPA approval basis | Decided by OD-025, extended by OD-028: signed written client authorization, Inbox copy registered; TaxFinanceAI may prepare the draft |
| OQ-03 | CPA adjusting entries outside the ledger | Decided by OD-027: always adjusted in the external ledger offline and verified by re-import; no CPA-only state |

Possible later cost decision: if Stage 2 or Stage 3 finds that a free tier or a connector cannot carry a capability, the cost question comes to the Owner then, with figures.

## 10. Next steps

1. Baseline v1.0 delta review (D-03) of the re-baseline PR, limited to the OR amendments, the release split and TFAI-FSD-1.0.
2. Owner approval of baseline v1.0 at the exact commit (C-9); only then is an R1a work packet authorized (D-13).
3. R1a work packets WP-00, WP-01, WP-09a, WP-02, WP-03 in order (TFAI-R1-WPP-001 rev 0.2), each with its own branch, draft PR and evidence.
