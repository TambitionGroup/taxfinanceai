# TaxFinanceAI — Release Roadmap (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ROADMAP-001 |
| Revision | 0.6 (2026-12-12): R1 is now built in work packets WP-00…WP-10 (TFAI-R1-WPP-001); backup and disaster recovery per TFAI-BDR-S3-001; Owner directives OD-052…OD-057; R1 count 127. Earlier: 0.5 (2026-12-11) counts and lists regenerated for OD-035…OD-042 |
| Prepared by | Claude (builder) |
| Status | **PROPOSED.** A release starts only with the Owner's authorization for that release; nothing here authorizes implementation, merge or deployment |
| Basis | Product Master BRS 0.4, BRS Re-Review Register (column Delivery_Release; Milestones for split delivery), Acceptance Scenario Inventory, Owner directives OD-001…OD-034 |

## 1. Principles

1. **Keep production stable** (OD-023). v0.1.0-phase1 (R0) keeps running. Between releases it receives only defect fixes from the usage issue log, each authorized separately.
2. **The whole original design, in increments** (OD-012). Every retained requirement has a release. Only U11 (Advanced CPA Workspace) and the Company User role are deferred.
3. **Foundation first.** Every business capability needs extraction records and ledger snapshots, so R1 builds intake and the ledger loop before the domain modules.
4. **Reuse what is built and verified.** No redevelopment of implemented functions. The in-product AI runtime is frozen, not rebuilt.
5. **One Owner gate per review round, one authorization and one acceptance per release** (OD-022, OPS-004).
6. **Synthetic data only** in development and review environments. Real data only in the separate operations project.

## 2. Releases

### R0: v0.1.0-phase1 (in production, maintenance only)

- **Content:** what exists today. 101 requirement rows need no further delivery (delivered, prohibition holds, or delivered as revised with a stated rationale). Every requirement that v0.1 delivers only partly is scheduled to the release that completes its gap (S1R2-01); none stays in R0.
- **Work in this period:** usage-log defects (UL-xxx) and known issues (KI-xx), each with its own authorization.
- **Status:** DEPLOYED, NOT ACCEPTED (Owner decision 2026-12-11: real use without manual acceptance tests).

### R1: Intake foundation and ledger loop

Goal: the operator can put one company-year of records in, with no command line. The AI extracts and the operator confirms the facts, the ledger is read back and corrected, the bank is reconciled, and everything can be viewed without AI.

| Increment | Content | Requirements (main) |
|---|---|---|
| R1.1 Operations simplification | Intake without command line; tool input schemas; long-lived connector sign-in and status view; review environment; automated backup and restore drill; staged release record; local BLOCKED states; scheduled backup files in Drive; RTM process | INT-016, SRC-007, NFR-019, OPS-001…OPS-009, NFR-006, NFR-007, NFR-013 (no-disposal part), NFR-018, REL-005 |
| R1.1a AI-host path | Durable task record with cancel, restart, retry and timeout; execution-generation fencing; idempotent external operations; unresolved-operation quarantine, provider and data-category authorization on the host path (delivers the outcomes of AI-012, AI-013, AI-018, AI-021…AI-024 without the frozen runtime) | AI-001, AI-010, AI-014, AI-026, AI-029…AI-032, SKL-002, SKL-005, SKL-008 |
| R1.2 Extraction | All formats including Word and ZIP; AI host reads originals through a read-only tool; extraction records with confirmation; statement lines from any statement format; supplier document fields | INT-001…INT-004, INT-006, INT-007, INT-014, INT-015, DOC-005, DOC-006, DOC-013, AP-001, AP-002, AP-003, BNK-002, CORE-007, CORE-009 |
| R1.3 Yearly-Intake and ledger loop | Yearly-Intake for an explicit fiscal period (four modes, coverage inventory, idempotent re-runs, year status, company Knowledge); ledger exports as snapshots; chart-of-accounts and GIFI map; opening balances against prior CPA-final statements; prior filed years; correction loop with re-import and diff; direct-ledger-change detection; bank reconciliation report; 1:N matching and line kinds; CPA adjusting entries adjusted offline in the ledger and verified by re-import (OD-027) | YIN-001…YIN-007, YIN-009, LED-002…LED-005, LED-008, LED-009, SET-004, SET-011, TAX-002, TAX-003, TAX-025, BNK-004…BNK-010, BNK-013, BNK-014, CLS-001 |
| R1.4 Views and controls | Read-only web views of all records; single-operator control model and approval basis; CPA authorization document drafts; Request_Changes and Defer; stale-result flags | UI-001, UI-002, UI-005, UI-007, UI-008, UI-010…UI-013, CORE-011, AI-019, SET-006, SET-008, SET-012…SET-014, CORE-015, GATE-004, GATE-006, EXC-001…EXC-005, EXC-008, SKL-009 |

R1 build order (rev 0.6). The increments above group requirements by outcome. The build order is the work-packet plan TFAI-R1-WPP-001 (`docs/rereview/stage3/TFAI_R1_Work_Packet_Plan.md`), with the requirement-to-packet map in `TFAI_R1_Work_Packet_Map.csv`:

WP-00 → WP-01 → WP-09a → WP-02 → WP-03 → {WP-04 → WP-05 / WP-06, WP-07} → WP-08 → WP-09b → WP-10.

Backup and disaster recovery (OPS-003, OPS-009, NFR-006, NFR-018 as amended by OD-054…OD-056) follow TFAI-BDR-S3-001: at most one staged backup set in Neon, Drive keeps 14 daily, 8 weekly, 12 monthly and 7 yearly sets, and a full recovery from Drive alone by the 18-step runbook.

- **Exit criteria:**
  - A synthetic company-year runs end to end through tool calls and web views only.
  - A second run creates nothing new.
  - A corrected statement creates one new version and stale flags.
  - The bank reconciles to the ledger after one correction loop.
  - Every domain not yet delivered is reported as INCOMPLETE_CAPABILITY_NOT_DELIVERED; historical returns are stored as reference only, with no tax recomputation; email arrives as Inbox files (R1 boundary, BRS §3.2).
  - Every UI-012 operation works with no AI connected (AT-024).
  - A competing-host, late-result, changed-source, unauthorized-provider and ambiguous-outcome test each pass (AI-029…AI-032).
  - Acceptance scenarios whose full execution is targeted at R1 pass: AT-013, AT-015, AT-016, AT-018, AT-019, AT-022, AT-023, AT-024, AT-025, AT-030, AT-031, AT-035, AT-038, AT-048, AT-050, AT-051. AT-016, AT-018, AT-025, AT-026 run as regression from R1 onward; partial milestones (AT-001, AT-017, AT-028, AT-033, AT-034) are reported as milestones, never as the scenario passing.
  - Common exit gates (§2.1) met.

### 2.1 Common exit gates (every release R1–R5)

One release record per release (OPS-007), completed in three stages. Each gate depends only on earlier stages, so there is no circular dependency between authorization, deployment evidence and acceptance (S1R3-04).

**PRE_DEPLOYMENT** (complete before the Owner is asked to authorize deployment):
1. Acceptance criteria of the release's requirements pass at the exact commit; outcome-only criteria have their executable tests defined in the release FSD.
2. Scenarios whose full execution is targeted at this release pass; regression scenarios carried forward pass; a scenario that cannot run is BLOCKED with its reason and keeps only its own requirements from acceptance (OPS-008).
3. No open BLOCKING finding in the ChatGPT review record; MAJOR findings resolved or carried with the Owner's knowledge.
4. Restore drill (OPS-003) from the Drive backup files (OPS-009) into an isolated environment, with evidence committed.
5. **Rollback gate:** a written migration and rollback plan, tested against a restored copy; for schema changes, a backward-compatible step or a tested reverse migration.
6. Commits, artifacts and hashes, builder and independent evidence or explicit NOT_EXECUTED/BLOCKED recorded; synthetic data only.

**DEPLOYED** (after the Owner's authorization): authorization reference, deployed commit, deployment result, post-deployment verification.

**ACCEPTED:** the Owner's acceptance or refusal, recorded last.

A local BLOCKED or INCOMPLETE item never stops unrelated development or the operator's financial work (OD-033); mandatory financial-integrity and authorization controls are never bypassed.

### R2: Accounting operations

Goal: monthly accounting work for a company, including the itemized office workpapers.

| Area | Content | Requirements (main) |
|---|---|---|
| Email connector | Mailbox connection (read and send separately authorized); folder map @Corp/Banking, CPA, CRA, Invoice, read-only, with incremental cursor; invoices stored as Drive files; message and attachment intake; approved sending of ledger invoices; email evidence linked to AR/AP | EML-*, SRC-001, SRC-002, AR-015, AR-019, AR-020 |
| Receivables and payables depth | Customer and supplier registers, payment states, aging, settlement matching, batch review | AR-001, AR-004, AR-005, AR-008…AR-010, AP-005, AP-010…AP-012 |
| Office rent and itemized utilities | Rent workpaper; itemized utility workpaper per OD-007; area ratio; double-claim checks; monthly ledger-entry files | OFC-001…OFC-015 |
| Vehicle and parking | Vehicle registry, mileage (including ZIP exports), parking receipts from Drive and email with service date, net/HST/gross and monthly parking report (OD-032), no double claims | VEH-001…VEH-016, VEH-018 |
| Fixed assets | Register and lifecycle, book depreciation, CCA/UCC continuity | FA-001…FA-009 |
| Investments | Accounts, holdings, income, GICs, book versus market | INV-001…INV-003, INV-005, INV-006, INV-008, INV-010…INV-012 |
| Shareholder account | Continuity per shareholder, withdrawal classification, 15(2) flags | SHL-001…SHL-004, SHL-008 |
| HST working | HST working paper per period | TAX-006 (first part) |
| Reports | Report outputs with sources and decisions | UI-006 |

- **Exit criteria:**
  - Synthetic months for each area reconcile line items to totals and to ledger readback.
  - The OD-007 utility tests pass.
  - Acceptance scenarios whose full execution is targeted at R2 pass with synthetic fixtures: AT-003, AT-004, AT-005, AT-006, AT-007, AT-008, AT-010, AT-014, AT-017, AT-020, AT-021, AT-028, AT-036, AT-039, AT-040. Partial milestones of AT-001, AT-011, AT-027, AT-042 are reported as milestones only.
  - Yearly-Intake reports the R2 domains complete (YIN-008).
  - Common exit gates (§2.1) met.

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
- **Exit criteria:** payslips and remittances match the oracle to the cent; posting instructions balance; restricted fields never leave their scope; a draft payslip never authorizes a payment, remittance or filing (PAY-013); scenarios AT-001, AT-002, AT-009, AT-032, AT-043, AT-044 pass; common exit gates (§2.1) met.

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
- **Exit criteria:** drafts match the oracles within the stated rounding; unsupported years are blocked; nothing is labelled filed or certified; the CPA package contains exactly the components applicable to each synthetic profile (CLS-003, TAX-023); retention classes and legal holds exist before any disposal capability (NFR-013, SET-009); scenarios AT-011, AT-012, AT-026, AT-027, AT-029, AT-033, AT-034, AT-041, AT-042, AT-045, AT-046, AT-047 pass; common exit gates (§2.1) met.

### R5: Corporate records, planning and advanced AI

- **Content:**
  - Legal profile, minute book and annual obligations.
  - Planning scenarios with preserved disagreement.
  - Optional server-side AI execution with independent reviewer (only if the Owner approves the cost).
  - Scheduled and custom Skills.
  - Dashboards.
  - Notifications.
- **Requirements:** LEG-*, PLN-*, AI-002, AI-004, AI-005, AI-011, AI-012…AI-018, AI-021…AI-025, AI-028, SKL-003, SKL-006, SKL-007, UI-003, UI-009.
- **Note:** AI-012, AI-013, AI-018, AI-021…AI-024 have their outcome delivered in R1 on the AI-host path; only their server-side runtime part is here and it is conditional on the Owner approving server-side AI and its cost. SKL-010 and PST-002 are conditional in the same way.
- **Exit criteria:**
  - Legal obligations for two synthetic corporate profiles (federal and Ontario) determined separately against a legal-source oracle (AT-037).
  - Planning disagreement between two configured providers retained and nothing executed (AT-052).
  - If server-side AI is enabled: hard cost ceiling and provider switch pass (AT-049); otherwise AT-049 is recorded as NOT_APPLICABLE_CONDITIONAL.
  - Common exit gates (§2.1) met.

### Deferred (no release)

- U11 Advanced CPA Workspace (multi-staff practices, CPA Administrator and CPA Staff roles, practice dashboards): child row SET-001.D.
- The Company User role: child row SET-012.D.

### Conditional (no release until verified support and separate approval)

- Ledger API posting.
- Ledger API invoice creation.
- Electronic filing.
- Bank APIs.
- In-product server-side AI runtime (runtime part of AI-012, AI-013, AI-018, AI-021…AI-024; SKL-010; PST-002).

## 3. Counts by release (from the register)

| Release | Original requirements | New requirements | Total |
|---|---|---|---|
| R0 (no further delivery) | 101 | 0 | 101 |
| R1 | 80 | 47 | 127 |
| R2 | 77 | 14 | 91 |
| R3 | 11 | 5 | 16 |
| R4 | 23 | 4 | 27 |
| R5 | 28 | 0 | 28 |
| Ongoing governance | 10 | 0 | 10 |
| Deferred child rows | 0 | 2 | 2 |
| **Total** | **330** | **72** | **402** |

Text changes are counted apart from delivery (S1R2-04): 51 original rows have revised text (Text_Change = YES); 10 of them need no delivery and stay in R0. Split deliveries are listed in the register column Milestones (for example TAX-006: R2 HST working paper, R4 return draft).

R1 is the largest. Its increments can each be reviewed separately, but the release is accepted once.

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

## 6. Requirement IDs per release (generated from the register)

This list is authoritative where it differs from the "main requirements" columns above.

- **R0 (no further delivery)** (101): CORE-001, CORE-002, CORE-003, CORE-004, CORE-005, CORE-008, CORE-013, CORE-014, SET-002, SET-010, SRC-005, SRC-008, INT-008, INT-009, INT-010, INT-011, INT-012, INT-013, DOC-001, DOC-002, DOC-003, DOC-007, DOC-008, DOC-009, DOC-010, DOC-011, DOC-012, BNK-001, BNK-003, BNK-007, BNK-012, LED-001, LED-007, AR-007, AR-013, AR-014, AR-017, AR-018, AR-019, AR-020, EML-005, EML-006, AP-004, AP-007, AP-008, AP-009, OFC-007, VEH-014, FA-008, INV-009, TAX-007, TAX-010, TAX-011, TAX-013, TAX-015, TAX-017, PAY-007, SHL-010, LEG-008, PLN-007, AI-003, AI-006, AI-007, AI-008, AI-009, AI-015, AI-016, AI-017, AI-020, AI-027, SKL-004, SKL-011, GATE-002, GATE-003, GATE-005, GATE-007, GATE-008, PST-001, PST-003, PST-004, PST-005, PST-006, PST-007, PST-008, PST-009, EXC-006, EXC-007, EXC-009, UI-004, NFR-001, NFR-002, NFR-003, NFR-004, NFR-005, NFR-008, NFR-009, NFR-010, NFR-011, NFR-012, NFR-014, NFR-016
- **R1** (127): CORE-006, CORE-007, CORE-009, CORE-011, CORE-015, SET-001, SET-004, SET-005, SET-006, SET-008, SET-011, SET-012, SET-013, SET-014, SRC-007, SRC-009, INT-001, INT-002, INT-003, INT-004, INT-005, INT-006, INT-007, INT-014, INT-015, INT-016, DOC-005, DOC-006, DOC-013, BNK-002, BNK-004, BNK-005, BNK-006, BNK-008, BNK-009, BNK-010, BNK-011, BNK-013, BNK-014, LED-002, LED-003, LED-004, LED-005, LED-006, LED-008, LED-009, CLS-001, AP-001, AP-002, AP-003, AP-006, TAX-002, TAX-003, TAX-025, PAY-010, AI-001, AI-010, AI-012, AI-013, AI-014, AI-018, AI-019, AI-021, AI-022, AI-023, AI-024, AI-026, AI-029, AI-030, AI-031, AI-032, AI-033, SKL-001, SKL-002, SKL-005, SKL-008, SKL-009, GATE-004, GATE-006, EXC-001, EXC-002, EXC-003, EXC-004, EXC-005, EXC-008, UI-001, UI-002, UI-005, UI-007, UI-008, UI-010, UI-011, UI-012, UI-013, UI-014, UI-015, UI-016, NFR-006, NFR-007, NFR-013, NFR-015, NFR-017, NFR-018, NFR-019, NFR-020, REL-005, YIN-001, YIN-002, YIN-003, YIN-004, YIN-005, YIN-006, YIN-007, YIN-009, YIN-010, OPS-001, OPS-002, OPS-003, OPS-004, OPS-005, OPS-006, OPS-007, OPS-008, OPS-009, OPS-010, OPS-011, OPS-012
- **R2** (91): CORE-010, SET-003, SRC-001, SRC-002, SRC-003, SRC-004, SRC-006, DOC-004, AR-001, AR-004, AR-005, AR-006, AR-008, AR-009, AR-010, AR-011, AR-015, AR-016, EML-001, EML-002, EML-003, EML-004, EML-007, EML-008, EML-009, EML-010, EML-011, EML-012, EML-013, EML-014, AP-005, AP-010, AP-011, AP-012, OFC-001, OFC-002, OFC-003, OFC-004, OFC-005, OFC-006, OFC-008, OFC-009, OFC-010, OFC-011, OFC-012, OFC-013, OFC-014, OFC-015, VEH-001, VEH-002, VEH-003, VEH-004, VEH-005, VEH-006, VEH-007, VEH-008, VEH-009, VEH-010, VEH-011, VEH-012, VEH-013, VEH-015, VEH-016, VEH-018, FA-001, FA-002, FA-003, FA-004, FA-005, FA-006, FA-007, FA-009, INV-001, INV-002, INV-003, INV-005, INV-006, INV-008, INV-010, INV-011, INV-012, TAX-006, PAY-005, SHL-001, SHL-002, SHL-003, SHL-004, SHL-008, GATE-001, UI-006, YIN-008
- **R3** (16): AR-002, AR-003, AR-012, VEH-017, PAY-001, PAY-002, PAY-003, PAY-004, PAY-006, PAY-008, PAY-009, PAY-011, PAY-012, PAY-013, PAY-014, PAY-015
- **R4** (27): CORE-012, SET-009, CLS-002, CLS-003, AP-013, AP-014, INV-004, INV-007, TAX-001, TAX-004, TAX-005, TAX-008, TAX-009, TAX-012, TAX-014, TAX-016, TAX-018, TAX-019, TAX-020, TAX-021, TAX-022, TAX-023, TAX-024, SHL-005, SHL-006, SHL-007, SHL-009
- **R5** (28): LEG-001, LEG-002, LEG-003, LEG-004, LEG-005, LEG-006, LEG-007, LEG-009, LEG-010, PLN-001, PLN-002, PLN-003, PLN-004, PLN-005, PLN-006, AI-002, AI-004, AI-005, AI-011, AI-025, AI-028, SKL-003, SKL-006, SKL-007, SKL-010, PST-002, UI-003, UI-009
- **Ongoing governance** (10): SET-007, REL-001, REL-002, REL-003, REL-004, REL-006, REL-007, REL-008, REL-009, REL-010
- **Deferred child rows** (2): SET-001.D, SET-012.D
