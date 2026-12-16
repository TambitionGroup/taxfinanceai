> Sanitized copy for the repository (2026-12-11): reference-company names, mailbox and document specifics removed. Original: project file TFAI_ReReview_S1_Doc1_Original_Full_Design.md.

# TaxFinanceAI: what the original full design set out to do

| Field | Value |
|---|---|
| Document | TFAI-RR-S1-DOC1, re-review Stage 1, document 1 of 3 |
| Date | 2026-12-11 |
| Prepared by | Claude (builder), at the Product Owner's request |
| Status | Descriptive summary for the Owner. Not a new requirement baseline and not an approval |
| Primary source | BRS Review-08 (approved), `knowledge/01_BRS_Review08_Approved.txt`: 330 requirements in 28 families, acceptance tests AT-001…AT-052, owner decisions I-1…I-6 |
| Secondary sources | MVP disposition `TFAI_MVP_330_Requirement_Disposition.csv`; BRS MVP 0.2; Architecture MVP 0.2; ARCH-H1; H-2 rev 6 |
| Limitation | The enterprise architecture written before the MVP reset (November 2026) is not in the project files or the repository. This document therefore describes the original *business* design from Review-08, which includes the architecture-facing requirements of Review-08 §24.1 and §27.3. It does not reconstruct the earlier architecture text |

Companion documents: Doc 2 (`TFAI_ReReview_S1_Doc2_Release_Today.md`) describes what the released v0.1.0-phase1 does. Doc 3 (`TFAI_ReReview_S1_Doc3_Gap_Report.md`) and the register (`TFAI_ReReview_S1_Requirement_Register.csv`) compare the two, requirement by requirement.

---

## 1. The product in one paragraph

Review-08 describes an **online financial operations application for Canadian companies and small CPA practices**, with Ontario CCPCs as the first fully supported jurisdiction. The Owner (or the CPA) drops in whatever records exist: PDFs, scans, photos, emails, CSV and spreadsheet exports, ZIP files, contracts and CPA working papers. AI, working through reusable Skills, reads them, identifies the accounting and tax facts, and checks them deterministically. It prepares source-linked proposals, reconciliations, workpapers and reports. A human approves every consequential step. The company's own accounting system (Wave, for the reference company) stays the authoritative ledger. People post entries into it by hand, and TaxFinanceAI verifies each posting by reading the ledger back. The product is explicitly "more than a chatbot, a directory of files, a spreadsheet, or an unverified automated posting script" (§1).

## 2. The nine promised outcomes (§1)

1. The Owner does not have to normalise every source into a fixed template. AI accepts heterogeneous input.
2. Every material value has a clear company owner and documentary evidence.
3. Bank and credit-card, invoice, payable, receivable and ledger reconciliation are period-aware.
4. AI prepares records for customer invoices, supplier bills, personally paid expenses, office allocations, vehicles, parking, assets and investments.
5. The Owner or an authorised CPA approves before any controlled operation. In V1 posting is manual, and each posting is verified.
6. T2, HST, payroll and planning workpapers can be reviewed, with year-specific authority and the uncertainty stated plainly.
7. Desktop and mobile financial views, including natural-language queries, keep working when the AI is unavailable.
8. ChatGPT and Claude have independent workspaces, and the Primary AI can be switched safely in the middle of a task.
9. Data is auditable, recoverable and portable, and the formal accounting ledger is never silently replaced.

## 3. Who uses it (§2.1)

| Actor | Role in the original design |
|---|---|
| Company | Independent tenant. It has its own ledger designation, sources, tax periods, policies and approvals |
| CPA practice | Optional mode that hosts many isolated client companies |
| Owner | Sets sources, policies, material decisions, costs, releases and business acceptance |
| CPA administrator, CPA staff | Delegated professional and administrative approvals within the client's scope. *(Collapsed into one CPA role by the MVP reset; Owner decision)* |
| Company user | Reporting, transactions and worklist access within role and data limits |
| Primary AI / Reviewer AI | Runs Skills under defined permissions. An optional independent reviewer gets no authority to approve or post |
| Accounting system | The authoritative ledger (Wave for the reference company) |
| Professional adviser | CPA or lawyer for specialised confirmation |

Explicitly **out** of V1 (§2.3): complete personal and household bookkeeping; personal T1 preparation and filing; migration of the legacy Google Sheets ledger; a stand-alone family-loan system; any AI execution of transfers, trades, tax submissions or unapproved postings; mandatory electronic CRA filing; mandatory API posting to the ledger. Family members remain in scope whenever they are corporate payees, employees, shareholders or related parties.

## 4. Business scenarios

Each scenario lists what the original design required, with requirement IDs in brackets so the register can be followed.

### S1. Setting up a company or a CPA practice (SET-001…011, SRC-001…008)

- Two installation types: a single company, or a CPA practice with many isolated clients. CPA staff see only the clients assigned to them (SET-001, SET-002).
- Onboarding collects, or explicitly records as unresolved: legal name, registration, jurisdiction, fiscal-year history, corporate status, tax accounts and periods, chart-of-accounts context, ledger designation, account registry, historical start dates and approval policies (SET-004).
- Each profile value carries a trust level: Entered, Source_Verified, Owner_Approved or CPA_Confirmed. Entered data is not authoritative by itself (SET-005).
- Changing a fiscal period, legal identity, tax setting or significant mapping produces an impact analysis. Filed or approved records are never silently rewritten (SET-006).
- **Opening balances.** Every account gets an opening-balance baseline tied to ledger evidence and, where available, to CPA-final statements, marked verified or unverified. Periods before the baseline need an explicit backfill or an incompleteness disclosure (SET-011).
- **Source connections.** Settings can hold several connections per source category: document repository (Google Drive), email (hosted-mail provider, Gmail, Outlook, IMAP), mileage apps (TripLog), the accounting ledger (Wave), parking vendors, banks, brokerages and CRA/CPA material. Each connection tracks scope, permissions, sync mode, last successful sync, errors and historical range (SRC-001, SRC-002).
- Both user uploads and connector retrieval are supported (SRC-007). Reading never implies write, send, delete or move (SRC-005). Switching providers and backfilling history stay duplicate-safe (SRC-006).
- Offboarding a client includes a source ownership review, export, revocation, retention rules and verified termination of access (SET-009).

### S2. AI intake of any document (INT-001…013, DOC-001…012)

This is the heart of the original design ("AI-first heterogeneous source ingestion", TF-BR-054).

- **Any format.** AI recognises PDF, scans, images, text, HTML email, CSV, spreadsheets, ZIP archives, digital invoice links, contracts and CPA records (INT-001). It may use OCR and deterministic parsers where they work better. The goal is accurate extraction, not an LLM-only implementation (INT-002).
- **What it extracts:** document identity, dates, institution, entity, accounts, business period, tax period, amounts, tax identifiers, currency, **transaction line items** and explicit payment status (INT-003). Raw descriptions, original currency, units and timestamps are kept (INT-005).
- Classification is based on content, not on folder or file name (INT-004, INT-009). A file with no machine-readable text goes to OCR or becomes an explicit exception, and is never "processed" merely because it was listed (INT-006).
- ZIP members are registered individually, with their link to the container (INT-007). Invoice download links are not followed automatically (INT-008).
- **Untrusted content.** Text inside documents and emails is data, never an instruction. "Pay this new account" becomes an `UNTRUSTED_REQUEST` fact, and a changed bank detail raises a high-risk exception (INT-011, INT-012, NFR-016).
- **Originals.** Original content is never altered. A move or deletion needs specific recorded authorisation, and read-only sources (the Owner's Inbox) can never be moved (DOC-001). Every source gets a permanent Source_Record_ID, its connector-native IDs, its hash, and a source index that links original, archive copy, extractions, transactions, workpapers, approvals and outcomes (DOC-003…DOC-006).
- **Duplicates and versions.** A duplicate file (same bytes) is distinguished from a duplicate economic event (two genuine receipts for one expense). The same file name alone proves nothing (DOC-008, DOC-009).

### S3. Bank, credit-card and investment-account reconciliation (BNK-001…013)

- An account registry by company, institution, type, currency, masked identifier, status and evidence coverage (BNK-001).
- Statements from any institution, keeping period, opening balance, debits and credits, line descriptions and closing balance (BNK-002). Each statement is checked: opening + net movements = closing (BNK-003).
- Missing periods, overlaps, changed files and duplicates are detected **relative to each account's statement frequency**, so a quarterly brokerage is not reported as missing months (BNK-004).
- Each line is classified: operating expense, revenue receipt, card settlement, transfer, loan principal, capital expenditure, investment purchase, tax instalment, or uncertain (BNK-005).
- Matching can be exact, one-to-many, many-to-one, or within a justified tolerance. A tolerance never silently hides a material difference (BNK-006). Transfers and card payments are never double-counted as expenses (BNK-007).
- Bank lines are cross-checked against the ledger, invoices, bills, brokerage and payroll evidence. Bank-only, ledger-only and period differences are kept as exceptions (BNK-008, BNK-009). Reconciliation is reported per company, account and period, with a snapshot date and a complete or incomplete state (BNK-010).
- **Foreign currency.** The transaction currency and the actual CAD settlement are both kept. Without settlement evidence, an approved FX rate source is used and exchange differences are reported separately (BNK-013).

### S4. The authoritative ledger, CPA adjustments and closing (LED-001…007, CLS-001…003)

- Each company designates how ledger data is obtained (an uploaded export or a read-only API), with an as-of time. For the reference company the Owner uploads a monthly Wave export, plus an on-demand refresh (LED-001, LED-002).
- At the opening of each fiscal year, ledger opening balances are compared with the prior CPA-final or filed statements (LED-003).
- **Every CPA adjusting entry is tracked:** NOT_IN_LEDGER, PROPOSED, POSTED_PENDING_VERIFICATION, VERIFIED_POSTED or CPA_ONLY_BY_DESIGN (LED-004). Changes made directly in the ledger between snapshots are detected and reconciled (LED-005).
- **Close.** There are month-end and year-end checklists (CLS-001), locked closed periods corrected only by traceable adjustments (CLS-002), and a **Year_End_CPA_Package** containing the ledger-to-CPA trial-balance bridge, proposed AJEs, tax schedules, fixed assets, shareholder movements, an evidence index and unresolved exceptions (CLS-003).

### S5. Customer invoicing and collections, AR (AR-001…020)

- Customers, contracts, service terms, fee schedules, timesheets (including scanned ones) and invoice history (AR-001, AR-002).
- AI computes the proposed charges from the verified contract rate and period, and states assumptions about disputed hours (AR-003). The design keeps service period, invoice date, due date, ledger date, payment date and fiscal cut-off separate (AR-004).
- Itemised invoice proposals are checked for subtotal, sales tax, currency, total, terms and customer details, then go through approval (AR-005, AR-006).
- **The ledger (Wave) creates and numbers the invoice.** TaxFinanceAI never runs its own numbering (AR-007, AR-013).
- **Delivery (Owner decision I-1):** the preferred path is AI sending the exact verified invoice through an Owner-authorised outbound email account, after explicit send approval. The alternative is the Owner sending manually from their own mailbox. Wave's own email sending is disabled. Delivery states are kept separate from payment (PREPARED … SENT_PROVIDER_CONFIRMED, SENT_OWNER_ATTESTED, DELIVERY_FAILED, DELIVERY_UNVERIFIED), duplicate sends are blocked, and there is never an uncontrolled resend (AR-014…AR-020).
- Payment status (unpaid, partial, paid, overdue, credit, disputed) is matched to bank receipts and ledger records (AR-008, AR-009). CPA year-end accruals are preserved (AR-010). Scheduled recurring invoicing is allowed within preset limits (AR-012).

### S6. Supplier bills, receipts, email and payables, AP (EML-001…007, AP-001…014)

- An optional financial-email source (hosted-mail provider, Gmail, Outlook, IMAP). AI recognises receipts in the email body, attachments, forwarded messages, "invoice issued" notifications with links, payment notices and promotional mail (EML-001…EML-003). It keeps mailbox, folder and message identity (EML-004) and never sends, deletes or moves mail without authority (EML-006).
- From each supplier document AI captures supplier, number, dates, line items, taxes, amount, currency and payment status (AP-001). It checks for an existing bill, expense, bank line, asset or reimbursement before proposing anything (AP-002).
- Each item is classified as UNPAID_SUPPLIER_BILL, PAID_CORPORATE_EXPENSE, OWNER_PAID_REIMBURSEMENT, SHAREHOLDER_PAYABLE, ASSET_ACQUISITION, PREPAYMENT, ADJUSTMENT, NO_POSTING_REQUIRED or UNRESOLVED (AP-003). A paid receipt never becomes an unpaid bill (AP-004). Foreign-currency, personally billed or pre-incorporation items get an explicit ownership and eligibility analysis (AP-005).
- AI produces an Owner-reviewable ledger-entry proposal with account mapping, taxes, source link and exceptions. It passes the Owner Gate and is posted by hand, with posting instructions (AP-006…AP-008). Batch review is supported (AP-012).
- Tax flags: possible Regulation 105 withholding for non-resident services (AP-013) and imported-service HST self-assessment (AP-014), both for CPA review.

### S7. Office rent, utilities and shared costs (OFC-001…011)

- Rental and service agreements with their date ranges. Rent, electricity, gas, water, internet, insurance and similar costs (OFC-001, OFC-002).
- Owner-approved allocation methods and ratios by category, entity, location and effective date (OFC-004). The output is a **monthly shared-expense schedule**: gross amount, tax treatment, company share, personal share and evidence (OFC-005).
- The design distinguishes direct company liability, personally paid cost, shareholder reimbursement and Owner-to-company rental (OFC-006). The mathematical allocation is kept separate from tax eligibility (OFC-008). Monthly proposals never duplicate prior months (OFC-010).

### S8. Vehicles, mileage, fuel and parking (VEH-001…017)

- A vehicle registry: owner or lessee, periods, business-use arrangement (VEH-001).
- Mileage from TripLog or any export, including ZIP, spreadsheet and PDF. Miles are converted to km while the original values are kept. Trips are classified BUSINESS, PERSONAL or UNRESOLVED (VEH-002…VEH-005).
- Monthly and annual mileage summaries with exceptions (VEH-006). The allowance method and the actual-expense method are separate, with year-appropriate rules (VEH-007, VEH-008). Double claims across allowance, fuel, parking and reimbursement are prevented (VEH-009).
- Fuel, repair, insurance and parking receipts are read from any source, including parking receipts that exist only in an email body (VEH-010, VEH-011). Monthly parking workpapers are matched to payments and to mileage-app entries (VEH-012, VEH-013).
- An approved allowance creates a payroll/T4 impact record (VEH-017).

### S9. Fixed assets (FA-001…008)

- An asset register by owner and company (identity, serial, acquisition, cost, currency, in-service date, location), with the transfer method established for personally acquired items (FA-001, FA-002).
- **Book depreciation separate from tax CCA classes and UCC** (FA-003). Disposals, transfers, additions and write-offs are kept with their history (FA-004).
- The register is reconciled to invoices, payments, the ledger and CPA adjustments. The design produces accounting and CCA workpapers and posting proposals, and applies year-specific CCA rules (FA-005…FA-007).

### S10. Corporate investments (INV-001…012)

- Brokerage and investment accounts, including **GICs and term deposits held at banks**. Investment balances parked in cash accounts are flagged (INV-001, INV-011).
- Transactions, positions, coupons, interest, redemptions and settlements from broker statements (INV-002).
- Cost, book value, adjusted cost base, market value, and realised and unrealised gains are kept apart (INV-003). Structured-note terms are captured: issuer, maturity, contingent coupon, barriers, underlying (INV-004).
- Bank-to-broker transfers are reconciled, and purchases are not expenses (INV-005). Original currency and FX source are tracked (INV-006). Investment tax workpapers separate real events from valuation changes (INV-007). Accrual and deemed-interest questions go to the CPA (INV-012). No trades are executed (INV-009).

### S11. Corporate tax, HST and CRA (TAX-001…020)

- **Ontario CCPC T2 with schedules and GIFI, as V1's complete jurisdiction**, covered tax year by tax year (TAX-001).
- Historic fiscal years, with periods independent of folder names (TAX-002). Books, adjustments, CPA-final statements, filed returns, NOAs and carry-forwards are linked (TAX-003). Tax expense, payable, instalment, payment, credit, carry-forward and refund are kept separate (TAX-004).
- **GST/HST:** registrations, periods, taxable sales, purchases, eligible ITCs, remittances, filings and reconciliation to the CRA statement (TAX-006). Disclosed tax is never assumed recoverable (TAX-007).
- Tax computations use effective-dated official rules, with legal text, CRA guidance and CPA methodology kept apart (TAX-008). The outputs are formal **draft** calculation packages that are never represented as filed (TAX-009, TAX-010). Unsupported years or jurisdictions are blocked (TAX-011).
- CRA deadline, assessment, instalment and authorisation tracking with reminders (TAX-012).
- CCPC status inputs (associated corporations, business limit, PSB, AAII, short year, instalment eligibility), with SBD-dependent results blocked while these are unresolved (TAX-016, TAX-017). Short periods are detected (TAX-018). CPA-confirmed RDTOH, GRIP, LRIP and CDA are preserved (TAX-019).
- **An information-return register** (T4, T4A, T4A-NR, T5, NR4) by payee and year, with drafts (TAX-020).

### S12. Payroll (PAY-001…010)

- Employee records, pay periods, gross pay and payment history, with restricted access (PAY-001). Customer-billable timesheets are kept apart from payroll (PAY-002).
- **Calculation of salary, CPP, EI, withholding and employer contributions, remittances and statutory forms** under validated rules. T4 and payroll reconciliation drafts are produced, while official remittance and filing need separate approval (PAY-003, PAY-004).
- Wages, dividends, shareholder transfers and contractor invoices are distinguished (PAY-005). Payments labelled "payroll" that sit outside the register are flagged UNRESOLVED_REMUNERATION (PAY-010). Related-party CPP/EI insurability questions go to the CPA (PAY-009).

### S13. Shareholder account, dividends and T5 (SHL-001…010; Owner decision I-3: included)

- **A shareholder loan and advance continuity schedule** for each shareholder and related person: opening balance, movements, closing balance, source, period (SHL-001).
- Each receipt and withdrawal is classified as SALARY, DIVIDEND, LOAN_ADVANCE, LOAN_REPAYMENT, EXPENSE_REIMBURSEMENT, CAPITAL_CONTRIBUTION or UNRESOLVED (SHL-002).
- Flags for ITA 15(2)/15(2.6) repayment tests and deemed-interest questions go to the CPA (SHL-003, SHL-004).
- A verified dividend needs a resolution, a declaration date, the recipient and class, the amount and the eligible/non-eligible designation. The design produces T5 and T5 Summary **drafts** and links GRIP, LRIP, RDTOH and CDA (SHL-005…SHL-007, SHL-009). Owner-paid corporate costs enter the continuity schedule only after authorisation (SHL-008).

### S14. Corporate legal records and minute book (LEG-001…010; Owner decision I-6: included)

- A corporate legal profile with articles, by-laws, share issuances, director and shareholder registers, ISC register, and a **minute-book register** of signed minutes and resolutions (LEG-001…LEG-003).
- **Draft** minutes and resolutions are generated from verified decisions, and no meeting or signature is ever invented (LEG-004).
- **Annual-return and change-notice obligations** are tracked separately: federal CBCA annual return and ISC, Ontario CIA s.3.1 annual return (with the O. Reg. 400/21 s.11(2) exemption), and the s.2/s.3 initial return and s.4 notices. Each conclusion cites the law (LEG-005…LEG-007). Signing and filing remain manual (LEG-008).

### S15. Corporate planning (PLN-001…007)

- Scenarios based on verified history: salary/dividend mix, investment and tax scenarios, cash flow, sensitivity (PLN-001…PLN-003, PLN-006).
- Confirmed fact, assumption, forecast, option, proposed tax position and CPA confirmation required are kept strictly apart (PLN-004).
- **Two AIs may disagree, and both opinions are kept** (PLN-005). A plan is never an instruction to execute anything (PLN-007).

## 5. Cross-cutting capabilities

### C1. AI providers, workspaces and switching (AI-001…028)

- One Primary AI per execution segment. An **optional** independent Reviewer AI, at company, Skill or task level, which must inspect sources rather than echo the Primary AI (AI-001…AI-006, AI-028).
- Separate working and knowledge areas per provider (for example `ChatGPT-WS`/`90_ChatGPT-Knowledge` and `Claude-WS`/`91_Claude-Knowledge`). **No cross-company reuse of client-derived knowledge, even "anonymised"** (AI-007, AI-008).
- **Mid-task switching** OpenAI → Claude → OpenAI. A neutral checkpoint with pinned sources, Skill and rule versions and approvals, and an exclusive time-limited lease. Late results from the old provider are rejected, and budgets survive the switch (AI-012…AI-025).
- Supported providers are OpenAI and Claude, under a minimal per-company provider and data-category policy (AI-026, AI-027). API keys and costs are controlled in Settings (AI-020).

### C2. Skills (SKL-001…011)

- Sixteen logical Skills (§17): `~intake`, `~email-expense`, `~accounts-payable`, `~receivables`, `~bank`, `~invoice`, `~accounting`, `~office-expense`, `~vehicle-expense`, `~parking`, `~fixed-assets`, `~hst`, `~tax`, `~payroll`, `~investment`, `~planning`.
- Declared purpose, inputs, outputs, dependencies, actions, evidence and failure states (SKL-001). Lifecycle Draft → Test → Approve → Active (SKL-002). **Manual, scheduled and event-triggered runs** (SKL-003). Shared common services (SKL-004).
- **Custom Skills described in natural language** by the user, then tested and activated (SKL-006). Upstream updates can be merged (SKL-007). Stale upstream facts are flagged (SKL-009). Activation shows the exact permission change (SKL-011).

### C3. Owner Gate and posting lifecycle (GATE-001…008, PST-001…009)

- Approval is required for material accounting changes, external sends, CRA filing, payroll payments, transfers, investments, Skill activation and changes to filed records (GATE-001). The policy is set by the Owner or CPA, not by AI text (GATE-002).
- Each approval is bound to the company, the exact transaction set, its version and hash, evidence, amounts, tax impact and warnings (GATE-003). The actions are **Approve, Reject, Request_Changes, Defer and Batch_Approve** (GATE-004). Any change after approval needs a new approval (GATE-005). CPA and Owner approval are distinguished (GATE-006).
- The posting lifecycle runs PROPOSED → VALIDATED → (AI reviewed) → PENDING_APPROVAL → APPROVED_PENDING_POSTING → POSTED_PENDING_VERIFICATION → VERIFIED_POSTED → RECONCILED (PST-002). Posting instructions are human-readable (PST-001), and the ledger is read back (PST-003). Source, proposal, approval, ledger entry and reconciliation IDs are linked (PST-004). API posting comes later (PST-005, PST-006).

### C4. Validation and exceptions (EXC-001…009)

- A deterministic validation engine (EXC-001). Risk levels INFO to CRITICAL (EXC-002). COMPLETED_WITH_EXCEPTIONS (EXC-003). Every downstream result names its upstream snapshot, facts, exceptions and rule packs, and is flagged stale when they change (EXC-004, EXC-008).

### C5. Reports, dashboards and the web application (UI-001…010, §20.1)

- **A usable desktop and mobile responsive financial web application, not a chat-only interface** (UI-001). Every object can be viewed without SQL or spreadsheets (UI-002).
- **Dashboards** for cash flow, financial statements, AR/AP, expenses, investments, fixed assets, tax deadlines, Skills, costs, pending approvals and reconciliation (UI-003). Natural-language queries (UI-004). Every value shows its as-of date, evidence basis and completeness (UI-005).
- Records stay viewable when the AI is down (UI-008, CORE-011, AI-019). Notifications are configurable (UI-009).
- **The sixteen required deliverables (§20.1):** Source_Inventory; Bank_Reconciliation_Report; AR_Invoice_and_Collections_Report; AP_Bill_and_Payment_Workpaper; Office_Expense_Allocation; Vehicle_Mileage_and_Expense; Fixed_Asset_Register; Investment_Accounting_Report; Payroll_and_Remittance_Package; CRA_Tax_Workpaper_Package (T2/HST/GIFI draft); AI_Review_Report; Approval_and_Posting_Report; Audit_and_Exception_Report; Shareholder_Loan_and_Distributions; Corporate_Legal_Register; CPA_Year_End_Close_Package.

### C6. Security, privacy, cost, recovery, portability (NFR-001…018, CORE-001…014)

- Company and client isolation, least privilege, secure authentication and revocation, protected secrets (NFR-001, NFR-002, NFR-005, SET-010).
- Evidence, audit and approvals resist silent modification (NFR-003). Idempotency against duplicate external operations (NFR-004). Backups with a **tested restore** (NFR-006). Reproducible results (NFR-007). AI cost recording and caps (NFR-008).
- Full export and portability without lock-in, and independent deployment (NFR-009, NFR-010).
- **Records retention and Canadian record-keeping:** six-year CRA retention with its special cases, legal holds, custody status of the external ledger, and books-and-records location (NFR-013, NFR-015, NFR-017).

### C7. Release governance (REL-001…010)

- Scope freeze, controlled change through change requests, a requirement reference on every test, and unified final V1 acceptance by the Owner. No production release, filing or posting is authorised by the BRS itself.

## 6. The original end-to-end workflows (§23)

1. **Source to accounting:** configure sources or supply files → AI ingests and preserves the original → extraction and classification → duplicate and version checks against inputs and ledger → validation and exceptions → optional second-AI review → proposal with transaction type and tax questions → Owner Gate → human posts in the ledger → readback and reconciliation → reports and audit trail updated.
2. **Income to collection:** contract → timesheet → billing proposal → Owner approval → invoice created and numbered in Wave → verify exact invoice PDF → send approval → AI sends via the configured email (or the Owner sends manually) → record delivery → bank receipt → verified settlement.
3. **Vehicle and parking:** mileage and receipts → per-trip and per-receipt IDs → business-use determination → duplicate check → approved method → monthly and annual workpaper → Owner Gate → manual posting.
4. **Tax closure:** verified financial data + CPA adjustments + period-specific rules → T2/HST/payroll drafts → exceptions and Owner/CPA review → final approved package (not filed automatically) → CRA/CPA outcome reconciliation.

## 7. Acceptance scenarios built from real the reference company documents (§24)

The original design was to be accepted against 52 scenarios. AT-001…AT-018 are built on real documents of the reference company (bank and brokerage statements, ledger invoices, supplier and parking emails, receipts, a rent transfer, mileage exports, a scanned timesheet, CPA balances, a CRA assessment, aged payables, an invoice notification) and on multi-company isolation; the specifics are kept out of Git. AT-019…AT-040 cover architecture and control scenarios. AT-041…AT-052 are CPA-oracle tests for T2/GIFI, GST/HST, payroll, T4, T5, the information-return register, offboarding, portability, AI cost ceilings, Skill permission deltas, knowledge isolation and planning disagreement.

## 8. What this means in plain terms

The original design is a **complete, AI-driven back office** for an owner-managed Ontario corporation, and for a small CPA serving several such corporations. Its defining traits:

1. **Drop anything in.** AI reads every format, including scans and email, and extracts the transactions.
2. **Everything is proven.** Every number links to an original, and every posting is verified against the real ledger.
3. **Nothing happens without the Owner.** The Owner approves every consequential step, and no money, filing or message moves automatically.
4. **It covers the whole year-end.** Bank, AR, AP, office, vehicle, assets, investments, payroll, shareholder account, HST, T2 and legal records lead to a CPA year-end package and tax drafts.
5. **It is a real application,** with dashboards and views that work without a chat, and with Claude and ChatGPT as interchangeable, independently checked AI workers.

Doc 2 shows how much of this the released v0.1.0-phase1 delivers, and Doc 3 lists each difference with a recommendation.
