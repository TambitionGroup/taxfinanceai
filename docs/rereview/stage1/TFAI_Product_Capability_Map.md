# TaxFinanceAI — Product Capability Map (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-CAPMAP-001 |
| Revision | 0.5 (2026-12-11): regenerated after Stage 2 review TFAI-RR-S2-REV-001 and OD-035…OD-042 (builder update, not independently reviewed) |
| Prepared by | Claude (builder) |
| Basis | `TFAI_BRS_ReReview_Register.csv` (330 original + 63 new requirements + 2 deferred child rows; the "New" column counts both), release v0.1.0-phase1 at `554159c` |
| Status | PROPOSED; counts are generated from the register, not typed by hand |

## 1. Capability overview

Counts come from the register columns Delivered_In_v0.1 and Delivery_Release. "Delivered in v0.1" means delivered, delivered as revised, or a prohibition that holds; "Partly delivered" includes simplified and different-mechanism delivery. These are the builder's classifications, not test or acceptance results (no requirement is independently tested or accepted). Earlier revisions of this map used the historical MVP 0.2 classifications; those are superseded here (S1R2-11). Every partly delivered requirement is scheduled to a later release (S1R2-01).

| Cap | Capability | Families | Original | New | Delivered in v0.1 | Partly delivered | Not delivered | R0 | R1 | R2 | R3 | R4 | R5 | ONGOING | DEFERRED |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| C01 | Company, tenancy and access | CORE, SET | 25 | 6 | 10 | 11 | 9 | 10 | 14 | 2 | 0 | 2 | 0 | 1 | 2 |
| C02 | Source custody | DOC, SRC | 20 | 2 | 11 | 7 | 4 | 11 | 5 | 6 | 0 | 0 | 0 | 0 | 0 |
| C03 | AI document intake and extraction | INT | 13 | 3 | 6 | 6 | 4 | 6 | 10 | 0 | 0 | 0 | 0 | 0 | 0 |
| C04 | Yearly-Intake | YIN | 0 | 10 | 0 | 0 | 10 | 0 | 9 | 1 | 0 | 0 | 0 | 0 | 0 |
| C05 | Banking and reconciliation | BNK | 13 | 1 | 4 | 9 | 1 | 4 | 10 | 0 | 0 | 0 | 0 | 0 | 0 |
| C06 | Ledger snapshots, correction and close | CLS, LED | 10 | 2 | 2 | 4 | 6 | 2 | 8 | 0 | 0 | 2 | 0 | 0 | 0 |
| C07 | Receivables and invoicing | AR | 20 | 0 | 7 | 7 | 6 | 7 | 0 | 10 | 3 | 0 | 0 | 0 | 0 |
| C08 | Email connector | EML | 7 | 7 | 2 | 1 | 11 | 2 | 0 | 12 | 0 | 0 | 0 | 0 | 0 |
| C09 | Payables, expenses, reimbursements | AP | 14 | 0 | 4 | 7 | 3 | 4 | 4 | 4 | 0 | 2 | 0 | 0 | 0 |
| C10 | Office rent and itemized utilities | OFC | 11 | 4 | 1 | 0 | 14 | 1 | 0 | 14 | 0 | 0 | 0 | 0 | 0 |
| C11 | Vehicle, mileage and parking | VEH | 17 | 1 | 1 | 0 | 17 | 1 | 0 | 16 | 1 | 0 | 0 | 0 | 0 |
| C12 | Fixed assets | FA | 8 | 1 | 1 | 0 | 8 | 1 | 0 | 8 | 0 | 0 | 0 | 0 | 0 |
| C13 | Investments | INV | 12 | 0 | 1 | 1 | 10 | 1 | 0 | 9 | 0 | 2 | 0 | 0 | 0 |
| C14 | Payroll and timesheets | PAY | 10 | 5 | 1 | 2 | 12 | 1 | 1 | 1 | 12 | 0 | 0 | 0 | 0 |
| C15 | Shareholder accounts and dividends | SHL | 10 | 0 | 1 | 0 | 9 | 1 | 0 | 5 | 0 | 4 | 0 | 0 | 0 |
| C16 | Corporate tax, GST/HST, CPA workpapers | TAX | 20 | 5 | 6 | 7 | 12 | 6 | 3 | 1 | 0 | 15 | 0 | 0 | 0 |
| C17 | Corporate legal records | LEG | 10 | 0 | 1 | 0 | 9 | 1 | 0 | 0 | 0 | 0 | 9 | 0 | 0 |
| C18 | Planning | PLN | 7 | 0 | 1 | 0 | 6 | 1 | 0 | 0 | 0 | 0 | 6 | 0 | 0 |
| C19 | AI host, Skills, provider governance | AI, SKL | 39 | 4 | 12 | 20 | 11 | 12 | 21 | 0 | 0 | 0 | 10 | 0 | 0 |
| C20 | Owner Gate and posting | GATE, PST | 17 | 0 | 13 | 4 | 0 | 13 | 2 | 1 | 0 | 0 | 1 | 0 | 0 |
| C21 | Validation and exceptions | EXC | 9 | 0 | 3 | 6 | 0 | 3 | 6 | 0 | 0 | 0 | 0 | 0 | 0 |
| C22 | Views, reports, deliverables | UI | 10 | 3 | 1 | 7 | 5 | 1 | 9 | 1 | 0 | 0 | 2 | 0 | 0 |
| C23 | Security, recovery, operations | NFR, OPS | 18 | 11 | 12 | 6 | 9 | 12 | 17 | 0 | 0 | 0 | 0 | 0 | 0 |
| C24 | Release governance, traceability | REL | 10 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 9 | 0 |
| | **Total** | | **330** | **65** | **101** | **105** | **176** | **101** | **120** | **91** | **16** | **27** | **28** | **10** | **2** |

Process-only requirements: 13. Delivered/partly/not delivered are the builder's classification of v0.1.0-phase1 against each requirement (register column Delivered_In_v0.1); they are not test or acceptance results. R0 = no further delivery needed (delivered, prohibition holds, or delivered as revised).

## 2. Capability layers

The reviewer's seven logical responsibilities (TFAI-RR-S1-REV-001 §27) map onto the capabilities as follows. They are logical layers, not services to build separately.

| Layer | Capabilities | Where it lives today (v0.1.0-phase1) |
|---|---|---|
| 1 Infrastructure and operations | C23, C24 | Cloudflare Worker, Neon PostgreSQL 17, GitHub; Owner WSL helpers for Drive custody |
| 2 External adapters | C02, C08 | Google Drive (through the Owner command line); no email adapter |
| 3 Canonical data and evidence | C02, C03, C04 | Source, statement, snapshot, proposal tables with forced RLS; no extraction records |
| 4 Financial control plane | C20, C21, C01 | Owner Gate, readback, exceptions, audit (database tool functions) |
| 5 Skill and AI orchestration | C19 | AI host (Claude/ChatGPT) calls tools; in-product runtime present but frozen |
| 6 Business capabilities | C05–C18 | Banking, ledger readback, AR/AP basics; domain modules not built |
| 7 Presentation and integration | C22, MCP | MCP connector (90 tools), `/app/` approval page |

## 3. Capability dependencies

```
C01 Company ─┬─ C02 Custody ── C03 Extraction ── C04 Yearly-Intake
             │                        │
             │        ┌───────────────┼───────────────┬─────────────┐
             │     C05 Banking     C09 Payables    C07 Receivables  C14 Payroll
             │        │               │   │            │              │
             │     C06 Ledger ◄───────┘   ├─ C10 Office ├─ C08 Email   │
             │        │                   ├─ C11 Vehicle               │
             │        │                   ├─ C12 Assets                │
             │        │                   └─ C13 Investments           │
             │        └──────── C15 Shareholder ◄──────────────────────┘
             │                        │
             └── C20 Gate, C21 Validation, C22 Views (used by all)
                                      ▼
                        C16 Tax and CPA workpapers ── C17 Legal ── C18 Planning
```

Every business capability depends on C03 extraction and C06 ledger snapshots. That is why R1 delivers them first.

## 4. Capability cards

| Cap | Purpose | Key revised or new requirements | Main deliverable (Review-08 §20.1) | Release |
|---|---|---|---|---|
| C01 | One operator, many companies, strict isolation | SET-012 single-operator mode, SET-013 approval basis (OD-025), SET-014 authorization drafts (OD-028), CORE-015 single-operator control model (OD-033), SET-004 profile; deferred SET-001.D, SET-012.D | — | R1 |
| C02 | Originals preserved and provable | INT-016 intake without command line, DOC-013 Word, SRC-002 connection status | Source_Inventory | R1 |
| C03 | AI reads every document and records facts | INT-001, INT-002, INT-014 statement lines from any format, INT-015 extraction records | Source_Inventory | R1 |
| C04 | One yearly routine for all records | YIN-001…YIN-009 (R1 boundary; domain milestones; explicit fiscal period, OD-031) | Year status report | R1, R2–R4 |
| C05 | Statements complete and reconciled | BNK-014 bank reconciliation report | Bank_Reconciliation_Report | R1 |
| C06 | Ledger read back, corrected, re-imported | LED-002, LED-004 (CPA AJEs adjusted offline and re-imported, OD-027), LED-008, LED-009, CLS-003 | CPA_Year_End_Close_Package | R1, R4 |
| C07 | Invoices from ledger to cash | AR-015 send through mailbox | AR_Invoice_and_Collections_Report | R2 |
| C08 | Email in and out, linked to records | EML-001, EML-008…EML-013 (delegated connector reading, OD-026; scope enforced on retrieval; folder map @Corp/… in Settings/Profile file, OD-029; read-only, restart-safe cursor, invoices to Drive) | — | R2 |
| C09 | Supplier documents to postings | AP-001, AP-003 extraction | AP_Bill_and_Payment_Workpaper | R1, R2 |
| C10 | Rent and itemized utilities | OFC-002, OFC-005, OFC-012…OFC-015 | Office_Expense_Allocation (rent and utility workpapers) | R2 |
| C11 | Mileage, fuel, parking without double claims | VEH-018 parking intake and monthly report (OD-032); original VEH texts | Vehicle_Mileage_and_Expense | R2 |
| C12 | Asset lifecycle, book and tax | FA-001, FA-009 | Fixed_Asset_Register | R2 |
| C13 | Investments and GICs | INV-011 | Investment_Accounting_Report | R2, R4 |
| C14 | Payroll from timesheet to T4 | PAY-001, PAY-003, PAY-011…PAY-015 | Payroll_and_Remittance_Package | R3 |
| C15 | Shareholder continuity, dividends, T5 | SHL-001, SHL-002 | Shareholder_Loan_and_Distributions | R2, R4 |
| C16 | CPA-compatible tax set and instalments | TAX-001, TAX-012, TAX-021…TAX-025 | CRA_Tax_Workpaper_Package | R2, R4 |
| C17 | Minute book and annual obligations | original LEG texts | Corporate_Legal_Register | R5 |
| C18 | Planning scenarios | original PLN texts | (planning report) | R5 |
| C19 | AI host model, safe handoff, Skill contract | AI-001, AI-007, AI-008, AI-029…AI-032 (task record with cancel/restart/timeout, generation fencing, quarantine, host-path authorization), AI-033 (dynamic AI instruction file, OD-045), SKL-001, SKL-002 | AI_Review_Report (R5) | R1, R5 conditional |
| C20 | Approval and posting control | GATE-004 | Approval_and_Posting_Report | R0, R1 |
| C21 | Checks, exceptions, stale results | EXC-004, EXC-008 | Audit_and_Exception_Report | R1 |
| C22 | See and manage without AI | UI-001, UI-011, UI-012, UI-013…UI-016 (installable PWA, classical dark theme, company logo, touch-first; OD-044, OD-047) | All reports viewable | R1 |
| C23 | Simple, provable operations | OPS-001…OPS-009 (staged release record, local BLOCKED, Drive backup files), NFR-006, NFR-013, NFR-019 | — | R1 |
| C24 | Baseline, RTM, reviews, acceptance | REL-001, REL-005, REL-006, REL-008 | — | ongoing |

All 16 Review-08 deliverables are retained.
