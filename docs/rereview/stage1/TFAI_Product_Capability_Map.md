# TaxFinanceAI — Product Capability Map (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-CAPMAP-001 |
| Revision | 0.2 PROPOSED (2026-12-11): OD-024 email folders |
| Prepared by | Claude (builder) |
| Basis | `TFAI_BRS_ReReview_Register.csv` (330 original + 45 new requirements), release v0.1.0-phase1 at `554159c` |
| Status | PROPOSED; counts are generated from the register, not typed by hand |

## 1. Capability overview

"Built in v0.1" counts original requirements that are implemented fully, in simplified MVP form, implemented by a different mechanism, or prohibitions that hold. All of these are builder-tested only, not independently verified and not accepted. Release columns count original and new requirements together. R0 means already in production with no change planned beyond regression; "ongoing" governance items are not in a release column.

| Cap | Capability | Families | Original | New | Built in v0.1 | Partial | Not built | R0 | R1 | R2 | R3 | R4 | R5 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| C01 | Company, tenancy and access | CORE, SET | 25 | 2 | 16 | 5 | 3 | 14 | 12 | 0 | 0 | 0 | 0 |
| C02 | Source custody | DOC, SRC | 20 | 1 | 15 | 3 | 2 | 15 | 4 | 2 | 0 | 0 | 0 |
| C03 | AI document intake and extraction | INT | 13 | 3 | 8 | 3 | 2 | 7 | 9 | 0 | 0 | 0 | 0 |
| C04 | Yearly-Intake | YIN | 0 | 7 | 0 | 0 | 0 | 0 | 7 | 0 | 0 | 0 | 0 |
| C05 | Banking and reconciliation | BNK | 13 | 1 | 7 | 6 | 0 | 6 | 8 | 0 | 0 | 0 | 0 |
| C06 | Ledger snapshots, correction and close | CLS, LED | 10 | 2 | 4 | 2 | 4 | 4 | 6 | 0 | 0 | 2 | 0 |
| C07 | Receivables and invoicing | AR | 20 | 0 | 11 | 3 | 6 | 7 | 2 | 8 | 3 | 0 | 0 |
| C08 | Email connector | EML | 7 | 6 | 2 | 1 | 4 | 2 | 0 | 11 | 0 | 0 | 0 |
| C09 | Payables, expenses, reimbursements | AP | 14 | 0 | 7 | 4 | 3 | 7 | 3 | 4 | 0 | 0 | 0 |
| C10 | Office rent and itemized utilities | OFC | 11 | 4 | 1 | 0 | 10 | 0 | 0 | 15 | 0 | 0 | 0 |
| C11 | Vehicle, mileage and parking | VEH | 17 | 0 | 1 | 0 | 16 | 1 | 0 | 15 | 1 | 0 | 0 |
| C12 | Fixed assets | FA | 8 | 1 | 1 | 0 | 7 | 1 | 0 | 8 | 0 | 0 | 0 |
| C13 | Investments | INV | 12 | 0 | 1 | 1 | 10 | 1 | 0 | 9 | 0 | 2 | 0 |
| C14 | Payroll and timesheets | PAY | 10 | 5 | 1 | 2 | 7 | 1 | 1 | 1 | 12 | 0 | 0 |
| C15 | Shareholder accounts and dividends | SHL | 10 | 0 | 1 | 0 | 9 | 1 | 0 | 5 | 0 | 4 | 0 |
| C16 | Corporate tax, GST/HST, CPA workpapers | TAX | 20 | 5 | 11 | 2 | 7 | 9 | 4 | 1 | 0 | 11 | 0 |
| C17 | Corporate legal records | LEG | 10 | 0 | 1 | 0 | 9 | 1 | 0 | 0 | 0 | 0 | 9 |
| C18 | Planning | PLN | 7 | 0 | 1 | 0 | 6 | 1 | 0 | 0 | 0 | 0 | 6 |
| C19 | AI host, Skills, provider governance | AI, SKL | 39 | 0 | 27 | 4 | 8 | 17 | 12 | 0 | 0 | 0 | 10 |
| C20 | Owner Gate and posting | GATE, PST | 17 | 0 | 16 | 1 | 0 | 15 | 2 | 0 | 0 | 0 | 0 |
| C21 | Validation and exceptions | EXC | 9 | 0 | 5 | 4 | 0 | 7 | 2 | 0 | 0 | 0 | 0 |
| C22 | Views, reports, deliverables | UI | 10 | 1 | 2 | 5 | 3 | 2 | 6 | 1 | 0 | 0 | 2 |
| C23 | Security, recovery, operations | NFR, OPS | 18 | 7 | 15 | 1 | 0 | 15 | 8 | 0 | 0 | 0 | 0 |
| C24 | Release governance, traceability | REL | 10 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 |
| | **Total** | | **330** | **45** | **154** | **47** | **116** | **134** | **87** | **80** | **16** | **19** | **27** |

Process-only (GOV) requirements: 13 ; ongoing: 12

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
| C01 | One operator, many companies, strict isolation | SET-012 single-operator mode, SET-013 approval basis, SET-004 profile | — | R1 |
| C02 | Originals preserved and provable | INT-016 intake without command line, DOC-013 Word, SRC-002 connection status | Source_Inventory | R1 |
| C03 | AI reads every document and records facts | INT-001, INT-002, INT-014 statement lines from any format, INT-015 extraction records | Source_Inventory | R1 |
| C04 | One yearly routine for all records | YIN-001…YIN-007 | Year status report | R1 |
| C05 | Statements complete and reconciled | BNK-014 bank reconciliation report | Bank_Reconciliation_Report | R1 |
| C06 | Ledger read back, corrected, re-imported | LED-002, LED-004, LED-008, LED-009, CLS-003 | CPA_Year_End_Close_Package | R1, R4 |
| C07 | Invoices from ledger to cash | AR-015 send through mailbox | AR_Invoice_and_Collections_Report | R2 |
| C08 | Email in and out, linked to records | EML-001, EML-008…EML-013 (folder map @Corp/…, read-only, cursor, invoices to Drive) | — | R2 |
| C09 | Supplier documents to postings | AP-001, AP-003 extraction | AP_Bill_and_Payment_Workpaper | R1, R2 |
| C10 | Rent and itemized utilities | OFC-002, OFC-005, OFC-012…OFC-015 | Office_Expense_Allocation (rent and utility workpapers) | R2 |
| C11 | Mileage, fuel, parking without double claims | original VEH texts | Vehicle_Mileage_and_Expense | R2 |
| C12 | Asset lifecycle, book and tax | FA-001, FA-009 | Fixed_Asset_Register | R2 |
| C13 | Investments and GICs | INV-011 | Investment_Accounting_Report | R2, R4 |
| C14 | Payroll from timesheet to T4 | PAY-001, PAY-003, PAY-011…PAY-015 | Payroll_and_Remittance_Package | R3 |
| C15 | Shareholder continuity, dividends, T5 | SHL-001, SHL-002 | Shareholder_Loan_and_Distributions | R2, R4 |
| C16 | CPA-compatible tax set and instalments | TAX-001, TAX-012, TAX-021…TAX-025 | CRA_Tax_Workpaper_Package | R2, R4 |
| C17 | Minute book and annual obligations | original LEG texts | Corporate_Legal_Register | R5 |
| C18 | Planning scenarios | original PLN texts | (planning report) | R5 |
| C19 | AI host model, Skill contract | AI-001, AI-007, AI-008, AI-012…AI-024, SKL-001 | AI_Review_Report (R5) | R1 text, R5 |
| C20 | Approval and posting control | GATE-004 | Approval_and_Posting_Report | R0, R1 |
| C21 | Checks, exceptions, stale results | EXC-004, EXC-008 | Audit_and_Exception_Report | R1 |
| C22 | See everything without AI | UI-011, UI-001 | All reports viewable | R1 |
| C23 | Simple, provable operations | OPS-001…OPS-006, NFR-006, NFR-019 | — | R1 |
| C24 | Baseline, RTM, reviews, acceptance | REL-001, REL-005, REL-006, REL-008 | — | ongoing |

All 16 Review-08 deliverables are retained.
