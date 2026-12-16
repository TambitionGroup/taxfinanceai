# TaxFinanceAI — Release Roadmap (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ROADMAP-001 |
| Revision | 0.7 (2026-12-16): re-baseline v1.0. Release order revised by Owner decision D-12 (R1a, R1b, R2 year-end and Owner decisions, R3 accounting operations, R4 T2 and tax, R5 payroll, R6 planning and advanced AI); Owner requirements OR-01…OR-13 (OD-058…OD-070) placed; counts, lists and the old-to-new mapping generated from register rev 1.0. Earlier: 0.6 (2026-12-12) R1 work packets, backup and recovery design, OD-052…OD-057 |
| Prepared by | Claude (builder). Not independently reviewed; review route D-03 (one delta review, then Owner approval at the exact commit) |
| Status | **PROPOSED** (baseline v1.0 candidate). A release starts only with the Owner's authorization for that release; nothing here authorizes implementation, merge or deployment. No R1 work packet is authorized before the Owner approves baseline v1.0 (D-13) |
| Basis | Product Master BRS rev 0.9; BRS Re-Review Register rev 1.0 (column Delivery_Release; Milestones for split delivery); Owner Directive Register rev 0.10 (OD-001…OD-070); TFAI-FSD-1.0; Acceptance Scenario Inventory (AT-001…AT-078); decision record TFAI-DEC-REBASELINE-001 |
| Generated parts | Blocks between `<!-- GEN:… -->` markers are written by `tools/rebaseline/rebaseline_v1.py` from the register; `--check` verifies them |

## 0. Release numbering from rev 0.7 (D-12)

The Owner approved a revised release order on 2026-12-16 (D-12, TFAI-DEC-REBASELINE-001). R1 is split into two deployable increments, a new R2 brings the year-end deliverables and the Owner's decisions forward, and the later releases are renumbered.

| Roadmap rev 0.6 | Roadmap rev 0.7 | What changed |
|---|---|---|
| R0 | R0 | Unchanged. CORE-003, BNK-003 and SET-002 re-enter R1a for the scope amended by OD-058, OD-059 and OD-070 |
| R1 | **R1a** and **R1b** | Split by work packet: R1a = WP-00, WP-01, WP-09a, WP-02, WP-03; R1b = WP-04…WP-08, WP-09b, WP-10 and the new WP-11 (compliance calendar). "R1" stays the umbrella name for both |
| — | **R2** (new) | Year-end and Owner decisions: CPA package (CLS-003, from R4), shareholder loan monitoring (SHL-001…SHL-004 from old R2, SHL-011 new), owner compensation optimizer (PLN-008, PLN-009; salary/dividend part of PLN-003 from R5), prior-year acceptance run (YIN-011) |
| R2 | R3 | Accounting operations, without the shareholder account |
| R3 | R5 | Payroll and timesheets |
| R4 | R4 | T2 and tax, without the CPA package and without the TAX-012 deadline part (now TAX-026…TAX-028 in R1b) |
| R5 | R6 | Corporate records, planning and advanced AI |

Documents written before rev 0.7 (FD-S3-001 rev 0.6, the work-packet plan rev 0.1, review records and responses) use the old numbers; read them through this table. Row counts of the move, generated from the register:

<!-- GEN:release-mapping -->
| Register rev 0.9 release | Register rev 1.0 release | Rows |
|---|---|---|
| R0 | R0 | 98 |
| R0 | R1a | 3 |
| R1 | R1a | 52 |
| R1 | R1b | 75 |
| R2 | R2 | 4 |
| R2 | R3 | 87 |
| R3 | R5 | 16 |
| R4 | R2 | 1 |
| R4 | R4 | 26 |
| R5 | R6 | 28 |
| ONGOING | ONGOING | 10 |
| DEFERRED | DEFERRED | 1 |
| DEFERRED | REMOVED | 1 |
| (new in rev 1.0) | R1a | 8 |
| (new in rev 1.0) | R1b | 7 |
| (new in rev 1.0) | R2 | 4 |
<!-- /GEN:release-mapping -->

## 1. Principles

1. **Keep production stable** (OD-023). v0.1.0-phase1 (R0) keeps running. Between releases it receives only defect fixes from the usage issue log, each authorized separately.
2. **The whole original design, in increments** (OD-012). Every retained requirement has a release. Only U11 (Advanced CPA Workspace, SET-001.D) is deferred; the Company User role (SET-012.D) is removed from scope (OD-070).
3. **Scope boundary** (OD-058). TaxFinanceAI performs the company's finance and tax work outside bookkeeping. It never keeps the books, never posts to the ledger, never pays and never files (CORE-003, CORE-016). Every release is checked against this boundary (AT-065).
4. **One user, many companies** (OD-070). An installation serves one user (a company Owner, or one CPA) and any number of isolated companies; there are no staff accounts or approval hierarchies (SET-001, SET-012).
5. **Foundation first.** Every business capability needs extraction records, traces and ledger snapshots. R1a builds intake, verification, traceability and safe reset; R1b the reconciliation and ledger loop and the PWA; the domain releases follow.
6. **Reuse what is built and verified.** No redevelopment of implemented functions. The in-product AI runtime is frozen, not rebuilt.
7. **One Owner gate per review round, one authorization and one acceptance per release** (OD-022, OPS-004). R1a and R1b are separate releases for this purpose.
8. **Synthetic data only** in development and review environments. Real data only in the separate operations project.

## 2. Releases

### R0: v0.1.0-phase1 (in production, maintenance only)

- **Content:** what exists today. The rows that need no further delivery (delivered, prohibition holds, or delivered as revised with a stated rationale) are listed in §6. Every requirement that v0.1 delivers only partly is scheduled to the release that completes its gap (S1R2-01); none stays in R0. CORE-003, BNK-003 and SET-002 were delivered in R0 and re-enter R1a for their amended scope.
- **Work in this period:** usage-log defects (UL-xxx) and known issues (KI-xx), each with its own authorization.
- **Status:** DEPLOYED, NOT ACCEPTED (Owner decision 2026-12-11: real use without manual acceptance tests).

### R1: R1a and R1b

R1 is built in the work packets of TFAI-R1-WPP-001 rev 0.2 (`docs/rereview/stage3/TFAI_R1_Work_Packet_Plan.md`), with the requirement-to-packet map in `TFAI_R1_Work_Packet_Map.csv` (columns Release and FSD_1.0_Ref). The functional design is TFAI-FSD-1.0 (`docs/design/TFAI_FSD_1.0.md`); every R1a and R1b requirement has a specific acceptance criterion in its Part D (`docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv`).

Build order: R1a = WP-00 → WP-01 → WP-09a → WP-02 → WP-03; R1b = WP-04 → {WP-05 / WP-06, WP-07} → WP-08 → WP-09b → WP-10, with WP-11 (compliance calendar) after WP-04 and before WP-08. R1a and R1b each have their own authorization, release record, deployment and acceptance.

Backup and disaster recovery (OPS-003, OPS-009, NFR-006, NFR-018 as amended by OD-054…OD-056) follow TFAI-BDR-S3-001: at most one staged backup set in Neon, Drive keeps 14 daily, 8 weekly, 12 monthly and 7 yearly sets (the rotation is the Owner's standing policy, D-07), and a full recovery from Drive alone by the 18-step runbook.

#### R1a: Foundation

Goal: one user runs many isolated companies; documents go in and are verified, nothing is accepted silently, every figure is traced, and one company can be reset safely.

| Work packet | Content | Requirements (the map is authoritative) |
|---|---|---|
| WP-00 Engineering base | Evidence-ready base, release record, upgrade and rollback; scope guard test; Daily Log template; one-role constraint | CORE-003, CORE-016, SET-002, REL-005, OPS-002, OPS-004, OPS-007, OPS-008, OPS-011…OPS-013 |
| WP-01 Company configuration, settings and isolation | Settings by PWA form with a Google Doc rendition (D-05); instance documents as Google Docs; field rule file and K3 checks; OR-13 cleanup (one user, membership OWNER only); no self-deletion | CORE-015, SET-001, SET-004…SET-006, SET-008, SET-012…SET-014, GATE-006, NFR-013, NFR-015, NFR-017, NFR-020, OPS-006, OPS-010, OPS-014; UI-017 (rule file and K3 part) |
| WP-09a Backup and recovery, early | Nightly backup rotation and Drive retention; restore runbook steps 1-11 and 17 on QA; Owner reset, archive and delete of one company | OPS-009, OPS-015, OPS-016; first part of OPS-003 and NFR-006 |
| WP-02 On-demand intake | Intake without command line from every entry point; Google-native files | SRC-007, SRC-009, INT-016, INT-018, YIN-006, OPS-001 |
| WP-03 Extraction, dependencies and exceptions | All input formats including EML; statement balance and continuity checks that confirming values cannot clear; extraction records; dependency edges and stale flags; figure traces | CORE-006, CORE-007, CORE-009, INT-001…INT-007, INT-014, INT-015, INT-017, DOC-005, DOC-006, DOC-013, BNK-003, SKL-009, EXC-001…EXC-005, EXC-008, NFR-007, NFR-021 |

- **Exit criteria:**
  - One user works in several synthetic companies; no tool, web operation or command creates a second user; every membership is OWNER (AT-078 R1a milestone).
  - The scope guard test passes: no tool, web operation or job files, posts to a ledger or pays (AT-065).
  - Every supported input format gives an extraction record or a named exception; a statement balance or continuity failure is never silently accepted (AT-066).
  - A corrected source creates one new version and stale flags on its dependents only (AT-056, AT-061).
  - An output with an untraced figure is not produced (AT-074 R1a milestone).
  - An Owner reset of one company runs only after a verified backup and a second confirmation; other companies are untouched; restore reproduces the company (AT-075).
  - Nightly rotation keeps at most one set in Neon and the history in Drive (AT-053); restore runbook steps 1-11 and 17 pass on QA.
  - The Daily Log rule and template are in place (AT-067); instance documents round-trip as Google Docs (AT-069).
  - Field rules are enforced by K3 with the rule's error code (AT-068 R1a milestone).
  - Acceptance scenarios whose full execution is targeted at R1a pass (§7).
  - Common exit gates (§2.1) met.

#### R1b: Reconciliation, ledger loop and PWA

Goal: the bank and cards are reconciled to the ledger after one correction loop, all daily work is possible in the PWA without AI, and the compliance calendar is in Todoist.

| Work packet | Content | Requirements (the map is authoritative) |
|---|---|---|
| WP-04 Yearly-Intake, coverage, opening balances and tax history | Yearly-Intake for an explicit fiscal period (four modes, coverage inventory, idempotent re-runs, year status); opening balances against prior CPA-final statements; prior filed years as reference; close checklist | SET-011, LED-003, CLS-001, TAX-002, TAX-003, TAX-025, YIN-001…YIN-005, YIN-009, YIN-010 |
| WP-05 Banking, reconciliation and supplier documents | Statement lines from any format; 1:N matching and line kinds; bank and card reconciliation report; supplier document fields | BNK-002, BNK-004…BNK-006, BNK-008…BNK-011, BNK-013, BNK-014, AP-001…AP-003, AP-006, PAY-010 |
| WP-06 External ledger | Ledger exports as snapshots, GL detail snapshots from the Wave report export; correction loop with re-import and diff; direct-change detection; CPA adjusting entries verified by re-import (OD-027) | LED-002, LED-004…LED-006, LED-008…LED-010, YIN-007 |
| WP-07 AI handoff, tasks, instructions and Skills | Durable task record with cancel, restart, retry and timeout; generation fencing; idempotent external operations; quarantine; instruction Doc with provenance | AI-001, AI-010, AI-012…AI-014, AI-018, AI-021…AI-024, AI-026, AI-029…AI-033, SKL-001, SKL-002, SKL-005, SKL-008, NFR-018, NFR-019 |
| WP-11 Compliance calendar | Deadlines from company facts with rule IDs and CRA sources; versioned rule pack; Todoist sync without duplicates (D-09) | TAX-026…TAX-028 |
| WP-08 PWA | Views and operations without AI; classical dark theme and simplicity rules (OD-061); input filtering and field messages; logo upload; company selector for 100 companies | CORE-011, SET-015, AI-019, GATE-004, UI-001, UI-002, UI-005, UI-007, UI-008, UI-010…UI-018, OPS-005 |
| WP-09b Backup and recovery, final drill | All 18 runbook steps on the full R1 schema; RPO and RTO measured; independent drill | OPS-003, NFR-006 (OPS-009 re-run on the full schema) |
| WP-10 Integration and regression | End-to-end synthetic company-year across the fiscal year boundary | All R1 scenarios |

- **Exit criteria:**
  - A synthetic company-year runs end to end through tool calls and PWA views only; a second run creates nothing new.
  - The bank reconciles to the ledger after one correction loop; GL detail snapshots import without duplicates.
  - Every domain not yet delivered is reported as INCOMPLETE_CAPABILITY_NOT_DELIVERED; historical returns are stored as reference only, with no tax recomputation; email arrives as Inbox files (EML, INT-017).
  - Every UI-012 operation works with no AI connected (AT-024); field rules are enforced as typed in the PWA and by K3 with the same rule ID (AT-068); logos are uploaded and checked (AT-070); one user switches among 100 companies (AT-078).
  - The compliance calendar for six company profiles equals the expected table and Todoist sync creates no duplicates (AT-072).
  - Every figure on the R1 outputs is traced; 20 figures are recomputed independently (AT-074).
  - A competing-host, late-result, changed-source, unauthorized-provider and ambiguous-outcome test each pass (AI-029…AI-032).
  - Full recovery from Drive into a fresh database (AT-054); independent drill recorded or BLOCKED with its reason.
  - Acceptance scenarios whose full execution is targeted at R1b pass (§7). AT-016, AT-018, AT-025, AT-026 run as regression from R1a onward; partial milestones (AT-001, AT-017, AT-028, AT-033, AT-034) are reported as milestones, never as the scenario passing.
  - Common exit gates (§2.1) met.

### 2.1 Common exit gates (every release R1a–R6)

One release record per release (OPS-007), completed in three stages. Each gate depends only on earlier stages, so there is no circular dependency between authorization, deployment evidence and acceptance (S1R3-04).

**PRE_DEPLOYMENT** (complete before the Owner is asked to authorize deployment):
1. Acceptance criteria of the release's requirements pass at the exact commit; outcome-only criteria have their executable tests defined in the release FSD.
2. Scenarios whose full execution is targeted at this release pass; regression scenarios carried forward pass; a scenario that cannot run is BLOCKED with its reason and keeps only its own requirements from acceptance (OPS-008).
3. No open BLOCKING finding in the ChatGPT review record; MAJOR findings resolved or carried with the Owner's knowledge.
4. Restore drill (OPS-003) from the Drive backup files (OPS-009) into an isolated environment, with evidence committed.
5. **Rollback gate:** a written migration and rollback plan, tested against a restored copy; for schema changes, a backward-compatible step or a tested reverse migration.
6. Commits, artifacts and hashes, builder and independent evidence or explicit NOT_EXECUTED/BLOCKED recorded; synthetic data only.
7. **Scope boundary:** the CORE-016 guard test passes on the release's tool catalogue, routes and scheduled jobs (OD-058).

**DEPLOYED** (after the Owner's authorization): authorization reference, deployed commit, deployment result, post-deployment verification.

**ACCEPTED:** the Owner's acceptance or refusal, recorded last.

A local BLOCKED or INCOMPLETE item never stops unrelated development or the operator's financial work (OD-033); mandatory financial-integrity and authorization controls are never bypassed.

### R2: Year-end and Owner decisions (new in rev 0.7)

Goal: the CPA receives a complete, traceable package with one action; the Owner sees the shareholder-loan risk and the salary/dividend mix with the lowest total burden.

| Area | Content | Requirements |
|---|---|---|
| CPA package (OR-09) | One action produces the ZIP and Drive folder: trial balance, GL detail, adjusting entries, reconciliations, source documents with index, traces, exception and coverage reports, manifest with hashes; later components listed as "not yet available" (D-11 formats) | CLS-003 |
| Shareholder loan (OR-12) | Continuity per shareholder; withdrawals; repayment deadline per ITA 15(2.6) with warnings at 90, 30 and 7 days in the worklist, Todoist and the Daily Log; possible series of loans and repayments flagged; advisory only | SHL-001…SHL-004, SHL-011 |
| Owner compensation optimizer (OR-07) | Salary/dividend grid with corporate tax, CPP and CPP2, personal tax on the compensation and total burden; second ranking without CPP; effective-dated rate packs with sources; advisory only (D-08) | PLN-008, PLN-009 |
| Prior-year acceptance run (OR-11 d) | A prior filed year run against the CPA-prepared T2 at GIFI level (Schedules 100 and 125, net income, retained earnings); every difference listed | YIN-011 |
| Traces (OR-10) | Every figure of these outputs traced | NFR-021 (per output) |

- **Dependencies:** a CPA-prepared synthetic oracle for AT-071 and AT-077 before acceptance; ITA 15(2.6) and Income Tax Folio S3-F1-C1 read from the primary source before SHL-011 is coded (TO VERIFY); a verified rate pack for every year shown (PLN-009); R1b ledger snapshots and GL detail (LED-010).
- **Exit criteria:** AT-071, AT-073 and AT-077 pass; the R2 parts of AT-027, AT-034 and AT-076 and the shareholder part of AT-001 are reported as milestones only; every output is labelled advisory where OD-064 or OD-069 says so, and no output creates a proposal, task or payment that the Owner did not confirm; common exit gates (§2.1) met.

### R3: Accounting operations (was R2)

Goal: monthly accounting work for a company, including the itemized office workpapers.

| Area | Content | Requirements (main) |
|---|---|---|
| Email connector | Mailbox connection (read and send separately authorized); folder map @Corp/Banking, CPA, CRA, Invoice, read-only, with incremental cursor; invoices stored as Drive files; message and attachment intake; approved sending of ledger invoices; email evidence linked to AR/AP | EML-*, SRC-001, SRC-002, AR-015, AR-019, AR-020 |
| Receivables and payables depth | Customer and supplier registers, payment states, aging, settlement matching, batch review | AR-001, AR-004, AR-005, AR-008…AR-010, AP-005, AP-010…AP-012 |
| Office rent and itemized utilities | Rent workpaper; itemized utility workpaper per OD-007; area ratio; double-claim checks; monthly ledger-entry files | OFC-001…OFC-015 |
| Vehicle and parking | Vehicle registry, mileage (including ZIP exports), parking receipts from Drive and email with service date, net/HST/gross and monthly parking report (OD-032), no double claims | VEH-001…VEH-016, VEH-018 |
| Fixed assets | Register and lifecycle, book depreciation, CCA/UCC continuity | FA-001…FA-009 |
| Investments | Accounts, holdings, income, GICs, book versus market | INV-001…INV-003, INV-005, INV-006, INV-008, INV-010…INV-012 |
| Owner-paid costs | Owner-paid corporate costs into shareholder continuity, with the expense domains of this release | SHL-008 |
| HST working | HST working paper per period | TAX-006 (first part) |
| Reports | Report outputs with sources and decisions | UI-006 |

- **Exit criteria:**
  - Synthetic months for each area reconcile line items to totals and to ledger readback.
  - The OD-007 utility tests pass.
  - Acceptance scenarios whose full execution is targeted at R3 pass with synthetic fixtures (§7). The R3 parts of AT-002, AT-011 and AT-042 are reported as milestones only.
  - Yearly-Intake reports the R3 domains complete (YIN-008).
  - Common exit gates (§2.1) met.

### R4: T2 and tax

Goal: the CPA-compatible T2 draft and tax working papers (OD-009), added to the CPA package delivered in R2.

- **Content:**
  - Applicable form set per company and year.
  - T2 and GIFI draft workpapers, including prior filed years; the full T2 comparison of the prior-year acceptance run (YIN-011, AT-076).
  - Complete GST/HST return draft and reconciliation.
  - CCA schedule.
  - Dividends with resolutions, GRIP/LRIP/RDTOH/CDA links and T5 drafts.
  - Information-return register.
  - CRA account reconciliation; assessments and instalment amounts paid (TAX-012 as reduced by OD-065; deadlines are TAX-026…TAX-028 in R1b).
  - Next-year corporate income tax and GST/HST instalment schedules.
  - Period lock.
  - Tax components of the CPA package (CLS-003 delivered in R2).
  - Investment tax workpapers and structured notes.
- **Requirements:** TAX-001, TAX-004…TAX-006, TAX-012 (reduced), TAX-016, TAX-019, TAX-020, TAX-021…TAX-024, SHL-005…SHL-007, SHL-009, CLS-002, INV-004, INV-007 (full list in §6).
- **Dependency:** CPA-prepared synthetic oracles for AT-041, AT-042, AT-045, AT-046 and AT-076, and verified rule packs per year.
- **Exit criteria:** drafts match the oracles within the stated rounding; unsupported years are blocked; nothing is labelled filed or certified and every T2 output carries the DRAFT marker (CORE-016); the CPA package contains exactly the components applicable to each synthetic profile (CLS-003, TAX-023); retention classes and legal holds exist (NFR-013, SET-009), and the system still never deletes data on its own (OD-068); scenarios targeted at R4 pass (§7); common exit gates (§2.1) met.

### R5: Payroll and timesheets (was R3)

Goal: payroll from timesheet to T4 data, with employee and employer portions accounted separately (OD-001).

- **Content:**
  - Employee register with restricted fields.
  - Timesheet templates and collection, including scans.
  - Draft payslips (CPP, CPP2, EI, federal and Ontario tax).
  - Employee and employer accounting with posting instructions.
  - Remittance reconciliation; remittance drafts only (no payment is initiated, CORE-016).
  - T4 data and draft.
  - Customer-billable timesheets and contract billing (AR-002, AR-003, AR-012).
  - Mileage allowance impact on payroll (VEH-017).
- **Requirements:** PAY-001…PAY-015 (PAY-010 flagging delivered in R1b), AR-002, AR-003, AR-012, VEH-017.
- **Dependency:** verified effective-dated payroll rule packs. The CPA-prepared synthetic oracle for AT-043 and AT-044 must exist before the release can be accepted.
- **Exit criteria:** payslips and remittances match the oracle to the cent; posting instructions balance; restricted fields never leave their scope; a draft payslip never authorizes a payment, remittance or filing (PAY-013); scenarios targeted at R5 pass (§7); common exit gates (§2.1) met.

### R6: Corporate records, planning and advanced AI (was R5)

- **Content:**
  - Legal profile, minute book and annual obligations.
  - Planning scenarios with preserved disagreement (PLN-003 without the salary/dividend mix, which is PLN-008 in R2).
  - Optional server-side AI execution with independent reviewer (only if the Owner approves the cost).
  - Scheduled and custom Skills.
  - Dashboards.
  - Notifications.
- **Requirements:** LEG-*, PLN-001…PLN-007, AI-002, AI-004, AI-005, AI-011, AI-012…AI-018, AI-021…AI-025, AI-028, SKL-003, SKL-006, SKL-007, UI-003, UI-009.
- **Note:** AI-012, AI-013, AI-018, AI-021…AI-024 have their outcome delivered in R1b on the AI-host path; only their server-side runtime part is here and it is conditional on the Owner approving server-side AI and its cost. SKL-010 and PST-002 are conditional in the same way.
- **Exit criteria:**
  - Legal obligations for two synthetic corporate profiles (federal and Ontario) determined separately against a legal-source oracle (AT-037).
  - Planning disagreement between two configured providers retained and nothing executed (AT-052).
  - If server-side AI is enabled: hard cost ceiling and provider switch pass (AT-049); otherwise AT-049 is recorded as NOT_APPLICABLE_CONDITIONAL.
  - Common exit gates (§2.1) met.

### Deferred (no release)

- U11 Advanced CPA Workspace (multi-staff practices, CPA Administrator and CPA Staff roles, practice dashboards): child row SET-001.D. **Open point for the Owner:** OD-070 (one user per installation) points to removing SET-001.D from scope as well; it stays DEFERRED until the Owner confirms.

### Removed from scope (kept for traceability)

- The Company User role (a second person per company): child row SET-012.D, removed by OD-070.

### Conditional (no release until verified support and separate approval)

- Bank APIs.
- Wave API read for GL detail (LED-010; the report export is used until the API's capability and terms are verified).
- In-product server-side AI runtime (runtime part of AI-012, AI-013, AI-018, AI-021…AI-024; SKL-010; PST-002).

Ledger API posting and invoice creation (AP-009, AR-007, PST-005, PST-006), electronic filing (TAX-015) and payment initiation are outside the product scope (OD-058, CORE-016). Roadmap rev 0.6 listed the first two as conditional; register rev 1.0 records them as OUT OF SCOPE in column Deferred_or_Conditional_Part. None of them can be enabled without a new Owner directive that amends CORE-003 and CORE-016.

## 3. Counts by release (from the register)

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

Split deliveries are listed in the register column Milestones (for example TAX-006: R3 HST working paper, R4 return draft). R1a and R1b are reviewed and accepted separately.

## 4. Per-release procedure (OD-010, OD-011, OD-022)

| Step | Who | Owner effort |
|---|---|---|
| 1 Release authorization (scope = this roadmap row) | Owner | One decision |
| 2 Functional design (R1a and R1b: TFAI-FSD-1.0; later releases: the release FSD), RTM rows, test definitions | Claude | None |
| 3 Implementation, migrations, builder tests, evidence at an exact commit; restore drill | Claude | None |
| 4 REVIEW-REQUEST on the release PR | Claude | None |
| 5 Start of the review round: paste one prompt to ChatGPT | Owner | One paste |
| 6 Independent review and tests through GitHub and the review environment; record on the PR | ChatGPT | None |
| 7 Findings processed, corrections, next round if needed (each new round starts with step 5) | Claude, ChatGPT | One paste per round |
| 8 Merge and deploy authorization | Owner | One decision |
| 9 Deployment and production checks | Claude (authorized execution) | None, unless an identity or consent step is technically required |
| 10 Acceptance | Owner | One decision |

Every AI work session on TaxFinanceAI reads the Daily Log at its start and appends an entry at its end (OPS-013, OD-060). The Daily Log is a Google Doc in the Owner's Google Drive (`TaxFinanceAI/00-Operations/TaxFinanceAI Daily Log`), never in the repository.

## 5. Risks to the plan

| Risk | Effect | Mitigation |
|---|---|---|
| The AI host cannot read originals through a tool (images, scanned PDFs) | R1a extraction blocked | Checked in the Stage 3 feasibility work; retested in WP-03 |
| Intake without command line needs a server-side Drive token | Changes the custody design (H-2) | Decided in Stage 2; byte-proof preserved by hashing at copy |
| Mail provider access: Gmail uses labels rather than folders and its read scope may need Google app verification; Outlook.com may need Microsoft Graph consent | R3 email delayed | Verified against current documentation before R3; fallback is forwarding into a supported mailbox; EML files in the Inbox work from R1a (INT-017) |
| Free tiers (Cloudflare Workers, Neon) insufficient at higher volume | Cost decision | Measured in each release; any cost goes to the Owner first |
| No CPA-prepared synthetic oracle | AT-072 (R1b), AT-071 and AT-077 (R2), and the R4 and R5 scenarios cannot be accepted | Arrange the oracle before the release starts (Owner decision on the CPA, when due) |
| Rule packs for a year not verified | Tax, payroll, deadline and optimizer figures blocked for that year | Unsupported years are blocked by design (TAX-011, PLN-009, TAX-027) |
| Legal rules not yet read from the primary source (ITA 15(2.6), Folio S3-F1-C1, instalment thresholds, T2 month-end due-date rule) | Wrong deadline or warning | Marked TO VERIFY; read and cited before the affected unit is coded |
| Todoist API change or revoked token | Deadline tasks not synchronized | Deadlines stay authoritative in K3; SYNC_FAILED shown; idempotent sync by stable key (TAX-028) |
| Google-native export output changes between versions | Hash of an exported Doc or Sheet changes | Each export hashed per Drive revision (INT-018) |

## 6. Requirement IDs per release (generated from the register)

This list is authoritative where it differs from the "main requirements" columns above.

<!-- GEN:release-ids -->
- **R0 (no further delivery)** (98): CORE-001, CORE-002, CORE-004, CORE-005, CORE-008, CORE-013, CORE-014, SET-010, SRC-005, SRC-008, INT-008, INT-009, INT-010, INT-011, INT-012, INT-013, DOC-001, DOC-002, DOC-003, DOC-007, DOC-008, DOC-009, DOC-010, DOC-011, DOC-012, BNK-001, BNK-007, BNK-012, LED-001, LED-007, AR-007, AR-013, AR-014, AR-017, AR-018, AR-019, AR-020, EML-005, EML-006, AP-004, AP-007, AP-008, AP-009, OFC-007, VEH-014, FA-008, INV-009, TAX-007, TAX-010, TAX-011, TAX-013, TAX-015, TAX-017, PAY-007, SHL-010, LEG-008, PLN-007, AI-003, AI-006, AI-007, AI-008, AI-009, AI-015, AI-016, AI-017, AI-020, AI-027, SKL-004, SKL-011, GATE-002, GATE-003, GATE-005, GATE-007, GATE-008, PST-001, PST-003, PST-004, PST-005, PST-006, PST-007, PST-008, PST-009, EXC-006, EXC-007, EXC-009, UI-004, NFR-001, NFR-002, NFR-003, NFR-004, NFR-005, NFR-008, NFR-009, NFR-010, NFR-011, NFR-012, NFR-014, NFR-016
- **R1a** (63): CORE-003, CORE-006, CORE-007, CORE-009, CORE-015, CORE-016, SET-001, SET-002, SET-004, SET-005, SET-006, SET-008, SET-012, SET-013, SET-014, SRC-007, SRC-009, INT-001, INT-002, INT-003, INT-004, INT-005, INT-006, INT-007, INT-014, INT-015, INT-016, INT-017, INT-018, DOC-005, DOC-006, DOC-013, BNK-003, SKL-009, GATE-006, EXC-001, EXC-002, EXC-003, EXC-004, EXC-005, EXC-008, NFR-007, NFR-013, NFR-015, NFR-017, NFR-020, NFR-021, REL-005, YIN-006, OPS-001, OPS-002, OPS-004, OPS-006, OPS-007, OPS-008, OPS-009, OPS-010, OPS-011, OPS-012, OPS-013, OPS-014, OPS-015, OPS-016
- **R1b** (82): CORE-011, SET-011, SET-015, BNK-002, BNK-004, BNK-005, BNK-006, BNK-008, BNK-009, BNK-010, BNK-011, BNK-013, BNK-014, LED-002, LED-003, LED-004, LED-005, LED-006, LED-008, LED-009, LED-010, CLS-001, AP-001, AP-002, AP-003, AP-006, TAX-002, TAX-003, TAX-025, TAX-026, TAX-027, TAX-028, PAY-010, AI-001, AI-010, AI-012, AI-013, AI-014, AI-018, AI-019, AI-021, AI-022, AI-023, AI-024, AI-026, AI-029, AI-030, AI-031, AI-032, AI-033, SKL-001, SKL-002, SKL-005, SKL-008, GATE-004, UI-001, UI-002, UI-005, UI-007, UI-008, UI-010, UI-011, UI-012, UI-013, UI-014, UI-015, UI-016, UI-017, UI-018, NFR-006, NFR-018, NFR-019, YIN-001, YIN-002, YIN-003, YIN-004, YIN-005, YIN-007, YIN-009, YIN-010, OPS-003, OPS-005
- **R2** (9): CLS-003, SHL-001, SHL-002, SHL-003, SHL-004, SHL-011, PLN-008, PLN-009, YIN-011
- **R3** (87): CORE-010, SET-003, SRC-001, SRC-002, SRC-003, SRC-004, SRC-006, DOC-004, AR-001, AR-004, AR-005, AR-006, AR-008, AR-009, AR-010, AR-011, AR-015, AR-016, EML-001, EML-002, EML-003, EML-004, EML-007, EML-008, EML-009, EML-010, EML-011, EML-012, EML-013, EML-014, AP-005, AP-010, AP-011, AP-012, OFC-001, OFC-002, OFC-003, OFC-004, OFC-005, OFC-006, OFC-008, OFC-009, OFC-010, OFC-011, OFC-012, OFC-013, OFC-014, OFC-015, VEH-001, VEH-002, VEH-003, VEH-004, VEH-005, VEH-006, VEH-007, VEH-008, VEH-009, VEH-010, VEH-011, VEH-012, VEH-013, VEH-015, VEH-016, VEH-018, FA-001, FA-002, FA-003, FA-004, FA-005, FA-006, FA-007, FA-009, INV-001, INV-002, INV-003, INV-005, INV-006, INV-008, INV-010, INV-011, INV-012, TAX-006, PAY-005, SHL-008, GATE-001, UI-006, YIN-008
- **R4** (26): CORE-012, SET-009, CLS-002, AP-013, AP-014, INV-004, INV-007, TAX-001, TAX-004, TAX-005, TAX-008, TAX-009, TAX-012, TAX-014, TAX-016, TAX-018, TAX-019, TAX-020, TAX-021, TAX-022, TAX-023, TAX-024, SHL-005, SHL-006, SHL-007, SHL-009
- **R5** (16): AR-002, AR-003, AR-012, VEH-017, PAY-001, PAY-002, PAY-003, PAY-004, PAY-006, PAY-008, PAY-009, PAY-011, PAY-012, PAY-013, PAY-014, PAY-015
- **R6** (28): LEG-001, LEG-002, LEG-003, LEG-004, LEG-005, LEG-006, LEG-007, LEG-009, LEG-010, PLN-001, PLN-002, PLN-003, PLN-004, PLN-005, PLN-006, AI-002, AI-004, AI-005, AI-011, AI-025, AI-028, SKL-003, SKL-006, SKL-007, SKL-010, PST-002, UI-003, UI-009
- **Ongoing governance** (10): SET-007, REL-001, REL-002, REL-003, REL-004, REL-006, REL-007, REL-008, REL-009, REL-010
- **Deferred child rows** (1): SET-001.D
- **Removed from scope (kept for traceability)** (1): SET-012.D
<!-- /GEN:release-ids -->

## 7. Acceptance scenarios per target release (generated from the scenario inventory)

The target release is the release in which the FULL scenario is executed for acceptance; partial milestones are reported as milestones, never as the scenario passing.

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

<!-- GEN:scenario-targets -->
- **R1a** (13): AT-018, AT-022, AT-025, AT-053, AT-055, AT-056, AT-061, AT-063, AT-065, AT-066, AT-067, AT-069, AT-075
- **R1b** (25): AT-013, AT-015, AT-016, AT-019, AT-023, AT-024, AT-030, AT-031, AT-035, AT-038, AT-048, AT-050, AT-051, AT-054, AT-057, AT-058, AT-059, AT-060, AT-062, AT-064, AT-068, AT-070, AT-072, AT-074, AT-078
- **R2** (3): AT-071, AT-073, AT-077
- **R3** (15): AT-003, AT-004, AT-005, AT-006, AT-007, AT-008, AT-010, AT-014, AT-017, AT-020, AT-021, AT-028, AT-036, AT-039, AT-040
- **R4** (13): AT-011, AT-012, AT-026, AT-027, AT-029, AT-033, AT-034, AT-041, AT-042, AT-045, AT-046, AT-047, AT-076
- **R5** (6): AT-001, AT-002, AT-009, AT-032, AT-043, AT-044
- **R6** (3): AT-037, AT-049, AT-052
<!-- /GEN:scenario-targets -->
