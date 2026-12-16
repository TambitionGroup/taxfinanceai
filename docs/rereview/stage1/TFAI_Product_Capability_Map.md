# TaxFinanceAI — Product Capability Map (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-CAPMAP-001 |
| Revision | 0.6 (2026-12-16): re-baseline v1.0. Counts regenerated from register rev 1.0 by `tools/rebaseline/rebaseline_v1.py`; release columns R1a, R1b, R2…R6 per decision D-12; cards updated for OR-01…OR-13 (OD-058…OD-070). Earlier: 0.5 (2026-12-11) after Stage 2 review TFAI-RR-S2-REV-001 and OD-035…OD-042 (builder updates, not independently reviewed) |
| Prepared by | Claude (builder) |
| Basis | `TFAI_BRS_ReReview_Register.csv` rev 1.0 (the "New" column counts new rows including the deferred and removed child rows), release v0.1.0-phase1 at `554159c` |
| Status | PROPOSED; counts are generated from the register, not typed by hand |

## 1. Capability overview

Counts come from the register columns Delivered_In_v0.1 and Delivery_Release. "Delivered in v0.1" means delivered, delivered as revised, or a prohibition that holds; "Partly delivered" includes simplified and different-mechanism delivery. These are the builder's classifications, not test or acceptance results (no requirement is independently tested or accepted). Earlier revisions of this map used the historical MVP 0.2 classifications; those are superseded here (S1R2-11). Every partly delivered requirement is scheduled to a later release (S1R2-01).

<!-- GEN:capability-table -->
| Cap | Families | Original | New | Delivered in v0.1 | Partly delivered | Not delivered | Process only | R0 | R1a | R1b | R2 | R3 | R4 | R5 | R6 | ONGOING | DEFERRED | REMOVED |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| C01 | CORE, SET | 25 | 8 | 10 | 11 | 11 | 1 | 8 | 15 | 3 | 0 | 2 | 2 | 0 | 0 | 1 | 1 | 1 |
| C02 | DOC, SRC | 20 | 2 | 11 | 7 | 4 | 0 | 11 | 5 | 0 | 0 | 6 | 0 | 0 | 0 | 0 | 0 | 0 |
| C03 | INT | 13 | 5 | 6 | 6 | 6 | 0 | 6 | 12 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| C04 | YIN | 0 | 11 | 0 | 0 | 11 | 0 | 0 | 1 | 8 | 1 | 1 | 0 | 0 | 0 | 0 | 0 | 0 |
| C05 | BNK | 13 | 1 | 4 | 9 | 1 | 0 | 3 | 1 | 10 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| C06 | CLS, LED | 10 | 3 | 2 | 4 | 7 | 0 | 2 | 0 | 9 | 1 | 0 | 1 | 0 | 0 | 0 | 0 | 0 |
| C07 | AR | 20 | 0 | 7 | 7 | 6 | 0 | 7 | 0 | 0 | 0 | 10 | 0 | 3 | 0 | 0 | 0 | 0 |
| C08 | EML | 7 | 7 | 2 | 1 | 11 | 0 | 2 | 0 | 0 | 0 | 12 | 0 | 0 | 0 | 0 | 0 | 0 |
| C09 | AP | 14 | 0 | 4 | 7 | 3 | 0 | 4 | 0 | 4 | 0 | 4 | 2 | 0 | 0 | 0 | 0 | 0 |
| C10 | OFC | 11 | 4 | 1 | 0 | 14 | 0 | 1 | 0 | 0 | 0 | 14 | 0 | 0 | 0 | 0 | 0 | 0 |
| C11 | VEH | 17 | 1 | 1 | 0 | 17 | 0 | 1 | 0 | 0 | 0 | 16 | 0 | 1 | 0 | 0 | 0 | 0 |
| C12 | FA | 8 | 1 | 1 | 0 | 8 | 0 | 1 | 0 | 0 | 0 | 8 | 0 | 0 | 0 | 0 | 0 | 0 |
| C13 | INV | 12 | 0 | 1 | 1 | 10 | 0 | 1 | 0 | 0 | 0 | 9 | 2 | 0 | 0 | 0 | 0 | 0 |
| C14 | PAY | 10 | 5 | 1 | 2 | 12 | 0 | 1 | 0 | 1 | 0 | 1 | 0 | 12 | 0 | 0 | 0 | 0 |
| C15 | SHL | 10 | 1 | 1 | 0 | 10 | 0 | 1 | 0 | 0 | 5 | 1 | 4 | 0 | 0 | 0 | 0 | 0 |
| C16 | TAX | 20 | 8 | 6 | 7 | 15 | 0 | 6 | 0 | 6 | 0 | 1 | 15 | 0 | 0 | 0 | 0 | 0 |
| C17 | LEG | 10 | 0 | 1 | 0 | 9 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 9 | 0 | 0 | 0 |
| C18 | PLN | 7 | 2 | 1 | 0 | 8 | 0 | 1 | 0 | 0 | 2 | 0 | 0 | 0 | 6 | 0 | 0 | 0 |
| C19 | AI, SKL | 39 | 5 | 12 | 20 | 12 | 0 | 12 | 1 | 21 | 0 | 0 | 0 | 0 | 10 | 0 | 0 | 0 |
| C20 | GATE, PST | 17 | 0 | 13 | 4 | 0 | 0 | 13 | 1 | 1 | 0 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| C21 | EXC | 9 | 0 | 3 | 6 | 0 | 0 | 3 | 6 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| C22 | UI | 10 | 8 | 1 | 7 | 10 | 0 | 1 | 0 | 14 | 0 | 1 | 0 | 0 | 2 | 0 | 0 | 0 |
| C23 | NFR, OPS | 18 | 19 | 12 | 6 | 17 | 2 | 12 | 20 | 5 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| C24 | REL | 10 | 0 | 0 | 0 | 0 | 10 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 9 | 0 | 0 |
| **Total** | | **330** | **91** | **101** | **105** | **202** | **13** | **98** | **63** | **82** | **9** | **87** | **26** | **16** | **28** | **10** | **1** | **1** |
<!-- /GEN:capability-table -->

Capability names are in §4. Delivered/partly/not delivered are the builder's classification of v0.1.0-phase1 against each requirement (register column Delivered_In_v0.1); they are not test or acceptance results. R0 = no further delivery needed (delivered, prohibition holds, or delivered as revised; CORE-003, BNK-003 and SET-002 are delivered and counted as delivered, but re-enter R1a for their amended scope).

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

Every business capability depends on C03 extraction and C06 ledger snapshots. That is why R1a delivers intake, extraction and traces first and R1b the ledger loop.

## 4. Capability cards

| Cap | Purpose | Key revised or new requirements | Main deliverable (Review-08 §20.1) | Release |
|---|---|---|---|---|
| C01 | One user, many isolated companies | SET-001, SET-002, SET-012 one user and one role (OD-070); SET-015 company selector; SET-013, SET-014 CPA authorization as a record only; CORE-016 scope guard (OD-058); SET-004 profile by PWA form (D-05); deferred SET-001.D; removed SET-012.D | — | R1a, R1b |
| C02 | Originals preserved and provable | INT-016 intake without command line, DOC-013 Word, SRC-002 connection status | Source_Inventory | R1a, R3 |
| C03 | AI reads every document and records facts | INT-001 all formats (OD-059), INT-002, INT-014 statement lines from any format, INT-015 extraction records with image-region confirmation, INT-017 EML, INT-018 Google-native files | Source_Inventory | R1a |
| C04 | One yearly routine for all records | YIN-001…YIN-010 (R1 boundary; domain milestones; explicit fiscal period, OD-031); YIN-011 prior-year acceptance run (OD-068) | Year status report | R1a, R1b, R2, R3 |
| C05 | Statements complete and reconciled | BNK-003 balance and continuity checks that confirming values cannot clear (OD-059), BNK-014 bank reconciliation report | Bank_Reconciliation_Report | R1a, R1b |
| C06 | Ledger read back, corrected, re-imported | LED-002, LED-004 (CPA AJEs adjusted offline and re-imported, OD-027), LED-008, LED-009, LED-010 GL detail (OD-069), CLS-003 one-click CPA package (OD-066) | CPA_Year_End_Close_Package | R1b, R2, R4 |
| C07 | Invoices from ledger to cash | AR-015 send through mailbox | AR_Invoice_and_Collections_Report | R3, R5 |
| C08 | Email in and out, linked to records | EML-001, EML-008…EML-013 (delegated connector reading, OD-026; scope enforced on retrieval; folder map @Corp/… in Settings/Profile file, OD-029; read-only, restart-safe cursor, invoices to Drive) | — | R3 |
| C09 | Supplier documents to postings | AP-001, AP-003 extraction | AP_Bill_and_Payment_Workpaper | R1b, R3, R4 |
| C10 | Rent and itemized utilities | OFC-002, OFC-005, OFC-012…OFC-015 | Office_Expense_Allocation (rent and utility workpapers) | R3 |
| C11 | Mileage, fuel, parking without double claims | VEH-018 parking intake and monthly report (OD-032); original VEH texts | Vehicle_Mileage_and_Expense | R3, R5 |
| C12 | Asset lifecycle, book and tax | FA-001, FA-009 | Fixed_Asset_Register | R3 |
| C13 | Investments and GICs | INV-011 | Investment_Accounting_Report | R3, R4 |
| C14 | Payroll from timesheet to T4 | PAY-001, PAY-003, PAY-011…PAY-015 | Payroll_and_Remittance_Package | R1b (PAY-010), R5 |
| C15 | Shareholder continuity, dividends, T5 | SHL-001, SHL-002, SHL-011 repayment-deadline monitoring (OD-069) | Shareholder_Loan_and_Distributions | R2, R3, R4 |
| C16 | CPA-compatible tax set and instalments | TAX-001, TAX-012 (reduced), TAX-021…TAX-025, TAX-026…TAX-028 compliance calendar with Todoist (OD-065) | CRA_Tax_Workpaper_Package | R1b, R3, R4 |
| C17 | Minute book and annual obligations | original LEG texts | Corporate_Legal_Register | R6 |
| C18 | Planning scenarios | PLN-008, PLN-009 owner compensation optimizer (OD-064); original PLN texts, PLN-003 reduced | (planning report) | R2, R6 |
| C19 | AI host model, safe handoff, Skill contract | AI-001, AI-007, AI-008, AI-029…AI-032 (task record with cancel/restart/timeout, generation fencing, quarantine, host-path authorization), AI-033 (dynamic AI instruction file, OD-045), SKL-001, SKL-002 | AI_Review_Report (R5) | R1a, R1b, R6 conditional |
| C20 | Approval and posting control | GATE-004 | Approval_and_Posting_Report | R0, R1a, R1b, R3 |
| C21 | Checks, exceptions, stale results | EXC-004, EXC-008 | Audit_and_Exception_Report | R1a |
| C22 | See and manage without AI | UI-001, UI-011, UI-012, UI-013…UI-016 (installable PWA, classical dark theme, logo upload OD-063, touch-first; OD-044, OD-047), UI-014 simplicity rules (OD-061), UI-017, UI-018 field rules | All reports viewable | R1b, R3, R6 |
| C23 | Simple, provable operations | OPS-001…OPS-009, OPS-013 Daily Log, OPS-014 instance Google Docs, OPS-015, OPS-016 Owner reset, NFR-006, NFR-013 no self-deletion (OD-068), NFR-019, NFR-021 figure traces (OD-067) | — | R1a, R1b |
| C24 | Baseline, RTM, reviews, acceptance | REL-001, REL-005, REL-006, REL-008 | — | ongoing |

All 16 Review-08 deliverables are retained. Release per capability, with the number of register rows in each (generated):

<!-- GEN:capability-releases -->
| Cap | Releases with deliveries (rows) |
|---|---|
| C01 | R0 (8), R1a (15), R1b (3), R3 (2), R4 (2), ONGOING (1), DEFERRED (1), REMOVED (1) |
| C02 | R0 (11), R1a (5), R3 (6) |
| C03 | R0 (6), R1a (12) |
| C04 | R1a (1), R1b (8), R2 (1), R3 (1) |
| C05 | R0 (3), R1a (1), R1b (10) |
| C06 | R0 (2), R1b (9), R2 (1), R4 (1) |
| C07 | R0 (7), R3 (10), R5 (3) |
| C08 | R0 (2), R3 (12) |
| C09 | R0 (4), R1b (4), R3 (4), R4 (2) |
| C10 | R0 (1), R3 (14) |
| C11 | R0 (1), R3 (16), R5 (1) |
| C12 | R0 (1), R3 (8) |
| C13 | R0 (1), R3 (9), R4 (2) |
| C14 | R0 (1), R1b (1), R3 (1), R5 (12) |
| C15 | R0 (1), R2 (5), R3 (1), R4 (4) |
| C16 | R0 (6), R1b (6), R3 (1), R4 (15) |
| C17 | R0 (1), R6 (9) |
| C18 | R0 (1), R2 (2), R6 (6) |
| C19 | R0 (12), R1a (1), R1b (21), R6 (10) |
| C20 | R0 (13), R1a (1), R1b (1), R3 (1), R6 (1) |
| C21 | R0 (3), R1a (6) |
| C22 | R0 (1), R1b (14), R3 (1), R6 (2) |
| C23 | R0 (12), R1a (20), R1b (5) |
| C24 | R1a (1), ONGOING (9) |
<!-- /GEN:capability-releases -->
