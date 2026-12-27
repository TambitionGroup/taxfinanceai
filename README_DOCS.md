# README_DOCS — TaxFinanceAI document index

This file answers one question: **which document governs?** It is updated in the same pull request that changes any document's status. If this file and a document header disagree, the Owner decision record named here wins; approved documents keep their original wording and bytes (see [`docs/MVP_BASELINE_RECORD.md`](docs/MVP_BASELINE_RECORD.md)).

Status words: **APPROVED** (an Owner decision names the exact hash or commit), **APPROVED v1.0** (part of baseline v1.0, approved by the Owner at commit `fa60bab` on 2026-12-16, [TFAI-DEC-BASELINE-V1-001](governance/decisions/TFAI-DEC-BASELINE-V1-001.md); the files keep their PROPOSED v1.0 header wording and bytes, and this index and that record state their status), **PROPOSED** (builder document, not approved), **RECORD** (decisions, reviews, evidence), **SUPERSEDED**, **HISTORICAL**.

Index revision: 2.2 (2026-12-27): step 3 of the next version approved and step 4 authorized (TFAI-DEC-NEXT-003). 2.1 (2026-12-26): build note of step 3 of the next version (TFAI-FD-NEXT-003). 2.0 (2026-12-26): step 3 of the next version authorized (TFAI-DEC-NEXT-002). 1.9 (2026-12-26): step 2 of the next version authorized (TFAI-DEC-NEXT-001). 1.8 (2026-12-24): version for two kinds of users (TFAI-DEC-R1C-001). 1.7 (2026-12-24): requirements recorded for the next major version (TFAI-NVR-001). 1.6 (2026-12-24): all remaining R1b functions authorized, with parts of later releases (TFAI-DEC-R1B-002); supplement to the functional design. 1.5 (2026-12-20): R1b split; WP-04, WP-05 and WP-06 authorized; R1a released together with R1b part 1 (TFAI-DEC-R1B-001). 1.4 (2026-12-19): FU-15 correction draft for a dependency change deferred to R1b (TFAI-DEC-R1A-003). 1.3 (2026-12-18): WP-02 and WP-03 authorized (TFAI-DEC-R1A-002). 1.2 (2026-12-16): WP-01 documents added (hosting and recovery targets, installation guide, QA test script, WP-01 build note and rule verification). 1.1 (2026-12-16): baseline v1.0 approved (TFAI-DEC-BASELINE-V1-001); WP-00, WP-01 and WP-09a authorized by D-13. Earlier: 1.0 (2026-12-16), created by re-baseline step C-5 from draft TFAI-RB-05.

## 0. Release numbering

Decision D-12 renumbered the releases. "R1" stays the umbrella name for R1a and R1b; each of R1a and R1b has its own authorization, release record, deployment and acceptance.

| Earlier name | Current name | Content |
|---|---|---|
| R0 | R0 | Phase 1 as deployed (`v0.1.0-phase1`): deployed, not accepted |
| R1 | R1a | Foundation: governance files and scope guard, OR-13 cleanup, settings forms and field rules, early backup and Owner reset, on-demand intake, extraction with balance checks, figure traces (WP-00, WP-01, WP-09a, WP-02, WP-03) |
| R1 | R1b | Yearly-Intake and coverage, bank and card reconciliation, external ledger loop, AI handoff, compliance calendar with Todoist, PWA, final recovery drill (WP-04…WP-08, WP-09b, WP-10, WP-11) |
| — | R2 (new) | Year-end and Owner decisions: CPA package, compensation optimizer, shareholder loan monitoring, prior-year acceptance run |
| R2 | R3 | Accounting operations, including mail intake |
| R4 | R4 | T2 and tax |
| R3 | R5 | Payroll and timesheets |
| R5 | R6 | Corporate records, planning and advanced AI |

**Owner decision [TFAI-DEC-R1B-001](governance/decisions/TFAI-DEC-R1B-001.md) (2026-12-20):** R1b is split. **R1b part 1** (WP-04, WP-05, WP-06: Yearly-Intake and opening balances, bank and card reconciliation, external ledger loop) goes to production **together with R1a as one release**; **R1b part 2** (WP-07, WP-11, WP-08, WP-09b, WP-10) is a later release. This deviates from the roadmap rule that R1a and R1b are released separately; the roadmap keeps its approved wording.

**Owner decision [TFAI-DEC-R1B-002](governance/decisions/TFAI-DEC-R1B-002.md) (2026-12-24):** R1b part 2 is built as three updates of the first release line and grows by payroll, invoices, office and vehicle costs, GST/HST, corporate reports and the CPA package (WP-12 to WP-18). These parts leave R2 to R6; what the decision does not name stays there.

**Owner decision [TFAI-DEC-R1B-003](governance/decisions/TFAI-DEC-R1B-003.md) (2026-12-24):** one small update after them (Inbox page by subfolder, 30-Processed/YYYY, six areas on Home), and every one-click generation is by fiscal year; only T4, T4A and T5 slips follow the calendar year.

**Owner decision [TFAI-DEC-R1C-001](governance/decisions/TFAI-DEC-R1C-001.md) (2026-12-24):** version for two kinds of users with the same screens, the Owner (CPA) and one client per company. It replaces "one user, one role" (OD-070, SET-012) where they differ; approved documents keep their wording. Authorized for building; merge and go-live need the Owner's separate consent.

**Owner decision [TFAI-DEC-NEXT-001](governance/decisions/TFAI-DEC-NEXT-001.md) (2026-12-26):** step 2 of the next version (pages, buttons and speed) is authorized for building, with invented data only; merge and go-live need the Owner's separate consent.

**Owner decision [TFAI-DEC-NEXT-002](governance/decisions/TFAI-DEC-NEXT-002.md) (2026-12-26):** step 3 of the next version (rights of the four roles, kinds of company, structure of the ledger, states of the fiscal year) is authorized for building, with invented data only; merge and go-live need the Owner's separate consent.

**Owner decision [TFAI-DEC-NEXT-003](governance/decisions/TFAI-DEC-NEXT-003.md) (2026-12-26):** step 3 is approved with its known limits; step 4 (exchange rates, whole-year import, bank statements with one confirmation, review of invoices, timesheets and pay slips, office and vehicles) is authorized for building, with invented data only; merge and go-live need the Owner's separate consent.

Requirement counts per release are generated from the register; see the [Release Roadmap §3](docs/rereview/stage1/TFAI_Release_Roadmap.md).

**Owner decision OD-109 (2026-12-24), a deviation from FSD 1.0 FU-3 item 4 (INT-015) and OD-043:** a bank or card statement read by an AI host is used without the user's confirmation when two readings agree and its balances, period and continuity hold. Every other value read by OCR or AI still needs the confirmation. The approved documents keep their wording; the rule and its limits are in the [build note, section 25](docs/design/TFAI_REL_R1_Review_Build_Note.md).

## 1. Governing documents

| Area | Releases | Document | Status | Path |
|---|---|---|---|---|
| Product scope | R0 | BRS MVP 0.2 (subset of Review-08) | APPROVED 2026-11-25 (TFAI-DEC-MVP-DEV-06A; [`docs/MVP_BASELINE_RECORD.md`](docs/MVP_BASELINE_RECORD.md)) | [`docs/requirements/TFAI_BRS_MVP_0.2_Candidate.md`](docs/requirements/TFAI_BRS_MVP_0.2_Candidate.md) |
| Product scope | R1a onward | Product Master BRS TFAI-PMBRS-001 rev 0.9 and requirement register rev 1.0 (421 rows), with RTM and acceptance scenario inventory | APPROVED v1.0 | [`TFAI_Product_Master_BRS.md`](docs/rereview/stage1/TFAI_Product_Master_BRS.md), [`TFAI_BRS_ReReview_Register.csv`](docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv), [`TFAI_Requirements_Traceability_Matrix.csv`](docs/rereview/stage1/TFAI_Requirements_Traceability_Matrix.csv), [`TFAI_Acceptance_Scenario_Inventory.csv`](docs/rereview/stage1/TFAI_Acceptance_Scenario_Inventory.csv) |
| Capability view | R1a onward | Product Capability Map rev 0.6 | APPROVED v1.0 (derived view; the register governs) | [`TFAI_Product_Capability_Map.md`](docs/rereview/stage1/TFAI_Product_Capability_Map.md) |
| Owner directives | all | Owner Directive Register TFAI-ODR-001 rev 0.11 (OD-001…OD-071; re-baseline decisions D-01…D-13 in §3.13) | RECORD | [`TFAI_Owner_Directive_Register.md`](docs/rereview/stage1/TFAI_Owner_Directive_Register.md) |
| Release plan | R1a onward | Release Roadmap TFAI-ROADMAP-001 rev 0.7 | APPROVED v1.0 | [`TFAI_Release_Roadmap.md`](docs/rereview/stage1/TFAI_Release_Roadmap.md) |
| Recorded requirements | next major version | Requirements recorded for the next major version TFAI-NVR-001 rev 0.2: OD-111 to OD-115 with sizing (entered in the Owner Directive Register after PR #64) | RECORD; authorizes no work | [`TFAI_Next_Version_Requirements.md`](docs/requirements/TFAI_Next_Version_Requirements.md) |
| Architecture | R0 | Architecture MVP 0.2, amended by H-1 (serverless MCP) and H-2 (Drive custody) | APPROVED (TFAI-DEC-MVP-ARCH-H1; H-2 rev 6) | [`docs/architecture/`](docs/architecture/), [`TFAI_H2_Drive_Custody_and_Hardening_Design.md`](docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md) |
| Architecture | R1a onward | Architecture S2 TFAI-ARCH-S2-001 rev 0.3, decision register TFAI-ADR-S2-001 rev 0.6, backup and DR design TFAI-BDR-S3-001 rev 0.1 | APPROVED v1.0 without a further review (OD-071); per their headers, each decision controls only through the release authorization that uses it | [`docs/rereview/stage2/`](docs/rereview/stage2/), [`TFAI_Backup_Disaster_Recovery_Design.md`](docs/rereview/stage3/TFAI_Backup_Disaster_Recovery_Design.md) |
| Hosting and recovery targets | R1a onward | Hosting locations and recovery targets TFAI-ARCH-HOST-001 rev 0.1 (NFR-015): database region, Worker deployment, Drive location, RPO and RTO; companion to Architecture S2 §7 | PROPOSED (WP-01) | [`TFAI_Hosting_and_Recovery_Targets.md`](docs/architecture/TFAI_Hosting_and_Recovery_Targets.md) |
| Functional design | R0 | FSD MVP 0.3 revision 3 with RTM, TEST, backlog, DCR, manifest | APPROVED as FSD-G0 at `8351177` (TFAI-DEC-MVP-FSD-G0-001); 10 lines edited later during B-07…B-23, not re-gated | [`docs/TFAI_FSD_MVP_0.3_Candidate.md`](docs/TFAI_FSD_MVP_0.3_Candidate.md) and companions |
| Functional design | all, consolidated | Consolidated FSD 1.0 TFAI-FSD-1.0: FSD 0.3 as built + FD-S3 rev 0.6 + OR-01…OR-13 amendments; acceptance criteria for every R1a and R1b requirement | APPROVED v1.0; FU-15 amended for R1a by [TFAI-DEC-R1A-003](governance/decisions/TFAI-DEC-R1A-003.md) | [`docs/design/TFAI_FSD_1.0.md`](docs/design/TFAI_FSD_1.0.md), [`TFAI_FSD_1.0_Acceptance_Criteria.csv`](docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv) |
| Functional design (R1b, all remaining functions) | R1b, updates 3 to 5 | Supplement TFAI-FD-R1B2-001 to FSD 1.0, with its acceptance criteria; sections are added packet by packet | PROPOSED detail of the plan the Owner approved ([TFAI-DEC-R1B-002](governance/decisions/TFAI-DEC-R1B-002.md)) | [`docs/design/TFAI_R1B_Full_Functional_Design.md`](docs/design/TFAI_R1B_Full_Functional_Design.md), [`TFAI_R1B_Full_Acceptance_Criteria.csv`](docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv) |
| Functional design (small update 1) | R1b | Build note TFAI-FD-R1B2-003 with its acceptance criteria: the Inbox page by subfolder, 30-Processed/YYYY, six areas of one fiscal year on Home (OD-113, OD-114, small part of OD-115) | PROPOSED detail of the Owner's choice ([TFAI-DEC-R1B-003](governance/decisions/TFAI-DEC-R1B-003.md)) | [`docs/design/TFAI_SU1_Build_Note.md`](docs/design/TFAI_SU1_Build_Note.md) |
| Functional design (two kinds of users) | R1C | TFAI-FD-R1C-001 with its acceptance criteria: client table, Inbox acceptance, invoices from the mailbox of the Owner, to-dos, reminders, checks of a fiscal year, two generation buttons, installation and notifications (OD-116); field rules F-363 to F-379 | PROPOSED details under TFAI-DEC-R1C-001 | [`TFAI_R1C_Two_Roles_Design.md`](docs/design/TFAI_R1C_Two_Roles_Design.md), [`TFAI_R1B_Field_Rule_Table.csv`](docs/design/TFAI_R1B_Field_Rule_Table.csv) |
| Functional design (next version, step 3) | Next version | Build note TFAI-FD-NEXT-003 with its acceptance criteria: four roles and three kinds of installation, own companies and companies of CPAs, the holder of a company, data structure of the ledger, confirmation of statement lines, chart of accounts with CRA codes, identity and state of a fiscal year; field rules F-380 to F-400. In the code, not in production | PROPOSED details under TFAI-DEC-NEXT-002 | [`TFAI_NEXT3_Rights_Ledger_Build_Note.md`](docs/design/TFAI_NEXT3_Rights_Ledger_Build_Note.md), [`TFAI_R1B_Field_Rule_Table.csv`](docs/design/TFAI_R1B_Field_Rule_Table.csv) |
| Functional design (R1 delta) | R1a, R1b | FD-S3 TFAI-FD-S3-001 rev 0.6 | APPROVED v1.0 as FSD 1.0 Annex B, where FSD 1.0 Part B amends it | [`TFAI_Functional_Design_S3.md`](docs/rereview/stage3/TFAI_Functional_Design_S3.md) |
| Field rules (PWA) | R1a onward | PWA field rule table (82 fields, 4 generic types; 3 rules TO_VERIFY; release per row) | APPROVED v1.0 | [`docs/design/TFAI_PWA_Field_Rule_Table.csv`](docs/design/TFAI_PWA_Field_Rule_Table.csv) |
| Field rules (R1b, updates 3 to 5) | R1b | Companion field rule table, rows from F-158 on, added packet by packet; checked by the browser constraints and the database functions named per row | PROPOSED (builder additions) | [`docs/design/TFAI_R1B_Field_Rule_Table.csv`](docs/design/TFAI_R1B_Field_Rule_Table.csv) |
| Build plan | R1a, R1b | R1 work-packet plan TFAI-R1-WPP-001 rev 0.2 and work-packet map | APPROVED v1.0; packets start only by Owner authorization: WP-00, WP-01 and WP-09a authorized by D-13 (TFAI-DEC-BASELINE-V1-001 §4); WP-02 and WP-03 by [TFAI-DEC-R1A-002](governance/decisions/TFAI-DEC-R1A-002.md); WP-04, WP-05 and WP-06 by [TFAI-DEC-R1B-001](governance/decisions/TFAI-DEC-R1B-001.md), which also changes the release grouping (R1a with R1b part 1); WP-07, WP-08, WP-09b, WP-10 to WP-18 by [TFAI-DEC-R1B-002](governance/decisions/TFAI-DEC-R1B-002.md) | [`TFAI_R1_Work_Packet_Plan.md`](docs/rereview/stage3/TFAI_R1_Work_Packet_Plan.md), [`TFAI_R1_Work_Packet_Map.csv`](docs/rereview/stage3/TFAI_R1_Work_Packet_Map.csv) |
| Detailed design and build notes | R0 | Worker design, build and correction notes | Implemented, builder-tested | [`docs/design/`](docs/design/) |
| Detailed design and build notes | R1a | WP-00 and WP-01 build notes; WP-01 field rule verification (F-013, F-020, F-022, F-053) | Builder-tested, not independently verified | [`TFAI_WP00_Build_Note.md`](docs/design/TFAI_WP00_Build_Note.md), [`TFAI_WP01_Build_Note.md`](docs/design/TFAI_WP01_Build_Note.md), [`TFAI_WP01_Rule_Verification.md`](docs/design/TFAI_WP01_Rule_Verification.md) |
| Operations | R0 | Runbook; go-live completion record, known issues, usage issue log, acceptance test plan | PROPOSED (runbook); RECORD (go-live) | [`docs/runbook/TFAI_Runbook.md`](docs/runbook/TFAI_Runbook.md), [`docs/golive/`](docs/golive/), [`docs/acceptance/`](docs/acceptance/) |
| Installation and QA | R1a onward | Installation guide (one path per profile: ORDINARY, CPA, MAINTAINER; OPS-010, SET-001); QA test script for the independent tester (OPS-006); QA run on the QA environment | PROPOSED (WP-01; QA run WP-00) | [`TFAI_Installation_Guide.md`](docs/runbook/TFAI_Installation_Guide.md), [`TFAI_QA_Test_Script.md`](docs/runbook/TFAI_QA_Test_Script.md), [`release/qa/README.md`](release/qa/README.md) |
| Process and authorizations | all | DEVOPS policy and Owner decision records | APPROVED (see note 1) | [`governance/DEVOPS.md`](governance/DEVOPS.md), [`governance/decisions/`](governance/decisions/) |
| Agent controls | all | Builder (Claude) and independent reviewer controls (TFAI-DEC-DEVOPS-005) | Current | [`CLAUDE.md`](CLAUDE.md), [`AGENTS.md`](AGENTS.md) |
| Independent reviews | all | Review records | RECORD | [`docs/reviews/independent/`](docs/reviews/independent/) |
| Issues | all | Issue log index | Current | [`Engineering_Knowledge/`](Engineering_Knowledge/) and GitHub Issues |
| Re-baseline 2026-12-16 | — | Baseline inventory, review with OR-01…OR-13, plan and decisions, instructions and index drafts, C-1 history scan, builder responses to independent review TFAI-RR-RB-001 and its delta verification TFAI-RR-RB-001-DV-001; generator script | RECORD | [`docs/rereview/rebaseline/`](docs/rereview/rebaseline/), [`tools/rebaseline/`](tools/rebaseline/) |

**Note 1 (DEVOPS scope line).** `governance/DEVOPS.md` is an approved policy and is not edited here, except its CI sentences, which follow the Owner decision [TFAI-DEC-DEVOPS-004](governance/decisions/TFAI-DEC-DEVOPS-004.md) (2026-12-25: only the related tests while a pull request is a draft, the full suite before a merge and each night). It replaces the triggers of [TFAI-DEC-DEVOPS-003](governance/decisions/TFAI-DEC-DEVOPS-003.md) (2026-12-18), whose other points stay in force (builder evidence only). Its review lines follow [TFAI-DEC-DEVOPS-005](governance/decisions/TFAI-DEC-DEVOPS-005.md) (2026-12-25). The sentence of the policy "Development baseline MVP 0.2; DEV-06A, B-01 through B-03" and the branch names `dev/sprint-01` and `qa/sprint-01` describe the Sprint 01 period. Current scope is set only by the latest Owner decision record in `governance/decisions/` (at present [TFAI-DEC-BASELINE-V1-001](governance/decisions/TFAI-DEC-BASELINE-V1-001.md): baseline v1.0 approved at `fa60bab`; D-13 authorizes WP-00, WP-01 and WP-09a; and [TFAI-DEC-R1A-002](governance/decisions/TFAI-DEC-R1A-002.md): WP-02 and WP-03 on the same terms; and [TFAI-DEC-R1B-001](governance/decisions/TFAI-DEC-R1B-001.md): WP-04, WP-05 and WP-06 on the same terms, R1a released with R1b part 1; and [TFAI-DEC-R1B-002](governance/decisions/TFAI-DEC-R1B-002.md): WP-07, WP-08, WP-09b and WP-10 to WP-18, on the same terms, released as updates 3 to 5; synthetic data only, no production change, deployment or cost). The rest of the policy (Owner controls scope, cost, acceptance, merge and release; synthetic data only; automatic CI only as TFAI-DEC-DEVOPS-003 and TFAI-DEC-DEVOPS-004 allow) stays in force.

**Note 1a (place of the tests).** All tests run on GitHub, none in the environment of an AI: Owner decision [TFAI-DEC-DEVOPS-006](governance/decisions/TFAI-DEC-DEVOPS-006.md) (2026-12-25). It changes the first sentence of "Testing and cost" in `governance/DEVOPS.md` and the testing paragraph of `CLAUDE.md`, and lists what GitHub cannot run.

## 2. Superseded and historical

| Document | Status | Replaced by |
|---|---|---|
| `docs/TFAI_FSD_MVP_0.2_Candidate.md`, `docs/TFAI_RTM_MVP_0.2_Candidate.csv`, `docs/TFAI_TEST_MVP_0.2_Candidate.csv`, `docs/baseline_0.1/*` | SUPERSEDED | FSD 0.3 |
| Django/local runtime of Architecture MVP 0.2 | SUPERSEDED | H-1 (Django remains only as migration runner and Operator command line) |
| FSD 0.3 parts on the Django web tier, roles Owner/User/CPA, invitations and membership administration | SUPERSEDED | FSD 1.0 Part A (dispositions) |
| FD-S3 YAML settings file (FU-4) and YAML AI instruction file (FU-12) | SUPERSEDED | FSD 1.0 FU-4 and FU-12 amendments, FU-28 (decision D-05) |
| `docs/rereview/stage1/TFAI_Upgrade_Proposal.md` | SUPERSEDED in detail | Architecture S2, FD-S3, FSD 1.0 |
| Project instructions V2.0 (Claude project) and the earlier root `CLAUDE.md` and `AGENTS.md` (DEV-06A text) | SUPERSEDED | Project instructions V3.0 (TFAI-RB-04 Part A, pasted by the Owner); current `CLAUDE.md` and `AGENTS.md` |
| `docs/TFAI_DEV_Sprint01_*`, `docs/TFAI_DEV_Next_Work_Packet_Proposal.md`, `governance/checkpoints/sprint-01.json`, `governance/evidence/*` | HISTORICAL | — |
| Tag `archive/qa-sprint-01` (created in re-baseline step C-7) | HISTORICAL independent QA evidence | — |

## 3. Kept outside the repository by rule

| Item | Where |
|---|---|
| Review-08 original requirements (SHA-256 `82bf7bb4…`) | Owner's private records; text carried in the register column `Original_Requirement` |
| Daily Log (persistent operating memory, OPS-013) | Google Doc "TaxFinanceAI Daily Log" in the Owner's Drive folder `TaxFinanceAI/00-Operations` (decision D-10) |
| Instance documents (company profile copy, AI instruction file, instance notes; OPS-014) | Google Docs in the Owner's Google Drive |
| Source documents, backups, production data | Owner's Google Drive and the production database |
| Credentials, Drive file IDs, Neon project and endpoint IDs | Never in Git |
