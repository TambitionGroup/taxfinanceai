# TaxFinanceAI — Release Roadmap (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ROADMAP-001 |
| Revision | 0.2 PROPOSED (2026-12-11): OD-024 email folders |
| Prepared by | Claude (builder) |
| Status | **PROPOSED.** A release starts only with the Owner's authorization for that release; nothing here authorizes implementation, merge or deployment |
| Basis | Product Master BRS 0.1, BRS Re-Review Register (Release_Priority column), Owner directives OD-001…OD-023 |

## 1. Principles

1. **Keep production stable** (OD-023). v0.1.0-phase1 (R0) keeps running. Between releases it receives only defect fixes from the usage issue log, each authorized separately.
2. **The whole original design, in increments** (OD-012). Every retained requirement has a release. Only U11 (Advanced CPA Workspace) and the Company User role are deferred.
3. **Foundation first.** Every business capability needs extraction records and ledger snapshots, so R1 builds intake and the ledger loop before the domain modules.
4. **Reuse what is built and verified.** No redevelopment of implemented functions. The in-product AI runtime is frozen, not rebuilt.
5. **One Owner gate per review round, one authorization and one acceptance per release** (OD-022, OPS-004).
6. **Synthetic data only** in development and review environments. Real data only in the separate operations project.

## 2. Releases

### R0: v0.1.0-phase1 (in production, maintenance only)

- **Content:** what exists today. 134 requirement rows need no change beyond regression.
- **Work in this period:** usage-log defects (UL-xxx) and known issues (KI-xx), each with its own authorization.
- **Status:** DEPLOYED, NOT ACCEPTED (Owner decision 2026-12-11: real use without manual acceptance tests).

### R1: Intake foundation and ledger loop

Goal: the operator can put one company-year of records in, with no command line. The AI extracts and the operator confirms the facts, the ledger is read back and corrected, the bank is reconciled, and everything can be viewed without AI.

| Increment | Content | Requirements (main) |
|---|---|---|
| R1.1 Operations simplification | Intake without command line; tool input schemas; long-lived connector sign-in and status view; review environment; automated backup and restore drill; RTM process; text-only requirement revisions (provider-neutral wording, AI-host model) | INT-016, SRC-007, NFR-019, OPS-001…OPS-006, NFR-006, REL-005, AI-001, AI-007, AI-008, SET-007, CORE-004 |
| R1.2 Extraction | All formats including Word and ZIP; AI host reads originals through a read-only tool; extraction records with confirmation; statement lines from any statement format; supplier document fields | INT-001…INT-004, INT-006, INT-007, INT-014, INT-015, DOC-005, DOC-006, DOC-013, AP-001, AP-002, AP-003, BNK-002, CORE-007, CORE-009 |
| R1.3 Yearly-Intake and ledger loop | Yearly-Intake (four modes, coverage inventory, idempotent re-runs, year status, company Knowledge); ledger exports as snapshots; chart-of-accounts and GIFI map; opening balances against prior CPA-final statements; prior filed years; correction loop with re-import and diff; direct-ledger-change detection; bank reconciliation report; 1:N matching and line kinds; CPA AJE register (ledger-first) | YIN-001…YIN-007, LED-002…LED-005, LED-008, LED-009, SET-004, SET-011, TAX-002, TAX-003, TAX-025, BNK-004…BNK-010, BNK-013, BNK-014, CLS-001 |
| R1.4 Views and controls | Read-only web views of all records; single-operator mode and approval basis; Request_Changes and Defer; stale-result flags | UI-001, UI-002, UI-005, UI-007, UI-008, UI-011, CORE-011, AI-019, SET-012, SET-013, GATE-004, EXC-004, EXC-008, SKL-009 |

- **Exit criteria:**
  - A synthetic company-year runs end to end through tool calls and web views only.
  - A second run creates nothing new.
  - A corrected statement creates one new version and stale flags.
  - The bank reconciles to the ledger after one correction loop.
  - Restore drill evidence is recorded.
  - The ChatGPT review record has no open blocking finding.
  - Owner acceptance.

### R2: Accounting operations

Goal: monthly accounting work for a company, including the itemized office workpapers.

| Area | Content | Requirements (main) |
|---|---|---|
| Email connector | Mailbox connection (read and send separately authorized); folder map @Corp/Banking, CPA, CRA, Invoice, read-only, with incremental cursor; invoices stored as Drive files; message and attachment intake; approved sending of ledger invoices; email evidence linked to AR/AP | EML-*, SRC-001, SRC-002, AR-015, AR-019, AR-020 |
| Receivables and payables depth | Customer and supplier registers, payment states, aging, settlement matching, batch review | AR-001, AR-004, AR-005, AR-008…AR-010, AP-005, AP-010…AP-012 |
| Office rent and itemized utilities | Rent workpaper; itemized utility workpaper per OD-007; area ratio; double-claim checks; monthly ledger-entry files | OFC-001…OFC-015 |
| Vehicle and parking | Vehicle registry, mileage (including ZIP exports), parking receipts, no double claims | VEH-001…VEH-016 |
| Fixed assets | Register and lifecycle, book depreciation, CCA/UCC continuity | FA-001…FA-009 |
| Investments | Accounts, holdings, income, GICs, book versus market | INV-001…INV-003, INV-005, INV-006, INV-008, INV-010…INV-012 |
| Shareholder account | Continuity per shareholder, withdrawal classification, 15(2) flags | SHL-001…SHL-004, SHL-008 |
| HST working | HST working paper per period | TAX-006 (first part) |
| Reports | Report outputs with sources and decisions | UI-006 |

- **Exit criteria:**
  - Synthetic months for each area reconcile line items to totals and to ledger readback.
  - The OD-007 utility tests pass.
  - The relevant original acceptance scenarios pass with synthetic fixtures: AT-003…AT-008, AT-010, AT-011, AT-013, AT-014, AT-017, AT-027 (part), AT-029, AT-032, AT-035, AT-036, AT-039, AT-040.

### R3: Payroll and timesheets

Goal: payroll from timesheet to T4 data, with employee and employer portions accounted separately (OD-001).

- **Content:**
  - Employee register with restricted fields.
  - Timesheet templates and collection, including scans.
  - Draft payslips (CPP, CPP2, EI, federal and Ontario tax).
  - Employee and employer accounting with posting instructions.
  - Remittance reconciliation.
  - T4 data and draft.
  - Customer-billable timesheets and contract billing (AR-002, AR-003, AR-012).
  - Mileage allowance impact on payroll (VEH-017).
- **Requirements:** PAY-001…PAY-015, AR-002, AR-003, AR-012, VEH-017.
- **Dependency:** verified effective-dated payroll rule packs. The CPA-prepared synthetic oracle for AT-043 and AT-044 must exist before the release can be accepted.
- **Exit criteria:** payslips and remittances match the oracle to the cent; posting instructions balance; restricted fields never leave their scope.

### R4: Tax and CPA package

Goal: the complete CPA-compatible year-end (OD-009).

- **Content:**
  - Applicable form set per company and year.
  - T2 and GIFI draft workpapers, including prior filed years.
  - Complete GST/HST return draft and reconciliation.
  - CCA schedule.
  - Dividends with resolutions, GRIP/LRIP/RDTOH/CDA links and T5 drafts.
  - Information-return register.
  - CRA account reconciliation.
  - Next-year corporate income tax and GST/HST instalment schedules.
  - Period lock.
  - Year_End_CPA_Package.
  - Investment tax workpapers and structured notes.
- **Requirements:** TAX-001, TAX-004…TAX-006, TAX-012, TAX-016, TAX-019, TAX-020, TAX-021…TAX-024, SHL-005…SHL-007, SHL-009, CLS-002, CLS-003, INV-004, INV-007.
- **Dependency:** CPA-prepared synthetic oracles for AT-041, AT-042 and AT-045, AT-046, and verified rule packs per year.
- **Exit criteria:** drafts match the oracles within the stated rounding; unsupported years are blocked; nothing is labelled filed or certified.

### R5: Corporate records, planning and advanced AI

- **Content:**
  - Legal profile, minute book and annual obligations.
  - Planning scenarios with preserved disagreement.
  - Optional server-side AI execution with independent reviewer (only if the Owner approves the cost).
  - Scheduled and custom Skills.
  - Dashboards.
  - Notifications.
- **Requirements:** LEG-*, PLN-*, AI-002, AI-004, AI-005, AI-011, AI-012…AI-018, AI-021…AI-025, AI-028, SKL-003, SKL-006, SKL-007, UI-003, UI-009.
- **Note:** AI-012…AI-024 are the frozen runtime requirements. They apply only if server-side AI is enabled.

### Deferred (no release)

- U11 Advanced CPA Workspace (multi-staff practices, CPA Administrator and CPA Staff roles, practice dashboards).
- The Company User role.

### Conditional (no release until verified support and separate approval)

- Ledger API posting.
- Ledger API invoice creation.
- Electronic filing.
- Bank APIs.

## 3. Counts by release (from the register)

| Release | Original requirements | New requirements | Total |
|---|---|---|---|
| R0 (no change) | 134 | 0 | 134 |
| R1 (including 16 text-only revisions) | 62 | 25 | 87 |
| R2 | 69 | 11 | 80 |
| R3 | 11 | 5 | 16 |
| R4 | 15 | 4 | 19 |
| R5 | 27 | 0 | 27 |
| Ongoing governance | 12 | 0 | 12 |
| **Total** | **330** | **45** | **375** |

R1 is the largest. Its four increments can each be reviewed separately, but the release is accepted once.

## 4. Per-release procedure (OD-010, OD-011, OD-022)

| Step | Who | Owner effort |
|---|---|---|
| 1 Release authorization (scope = this roadmap row) | Owner | One decision |
| 2 Functional design, RTM rows, test definitions | Claude | None |
| 3 Implementation, migrations, builder tests, evidence at an exact commit; restore drill | Claude | None |
| 4 REVIEW-REQUEST on the release PR | Claude | None |
| 5 Start of the review round: paste one prompt to ChatGPT | Owner | One paste |
| 6 Independent review and tests through GitHub and the review environment; record on the PR | ChatGPT | None |
| 7 Findings processed, corrections, next round if needed (each new round starts with step 5) | Claude, ChatGPT | One paste per round |
| 8 Merge and deploy authorization | Owner | One decision |
| 9 Deployment and production checks | Claude (authorized execution) | None, unless an identity or consent step is technically required |
| 10 Acceptance | Owner | One decision |

## 5. Risks to the plan

| Risk | Effect | Mitigation |
|---|---|---|
| The AI host cannot read originals through a tool (images, scanned PDFs) | R1.2 extraction blocked | Stage 3 verifies the mechanism before R1 starts |
| Intake without command line needs a server-side Drive token | Changes the custody design (H-2) | Stage 2 decides; byte-proof preserved by hashing at copy |
| Mail provider access: Gmail uses labels rather than folders and its read scope may need Google app verification; Outlook.com may need Microsoft Graph consent | R2 email delayed | Stage 3 verifies both providers against current documentation; fallback is forwarding into a supported mailbox |
| Free tiers (Cloudflare Workers, Neon) insufficient at higher volume | Cost decision | Measured in Stage 3; any cost goes to the Owner first |
| No CPA-prepared synthetic oracle | R3 and R4 cannot be accepted | Arrange the oracle before R3 starts (Owner decision on the CPA, when due) |
| Rule packs for a year not verified | Tax and payroll calculations blocked for that year | Unsupported years are blocked by design (TAX-011) |
