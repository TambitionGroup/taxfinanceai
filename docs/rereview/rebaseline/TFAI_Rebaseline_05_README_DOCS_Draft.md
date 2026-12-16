<!-- Stored copy of the re-baseline report as delivered to the Owner on 2026-12-16 (project file rebaseline/TFAI_Rebaseline_05_README_DOCS_Draft.md, SHA-256 1cfe0b60e5fdc01afb65f348c1fbdfb1ea22c61fb621736049ef0fa4b13d7dfe). The Owner approved decisions D-01 to D-13 as recommended on 2026-12-16 (governance/decisions/TFAI-DEC-REBASELINE-001.md). Body below this comment is byte-for-byte; corrections are recorded in TFAI_Rebaseline_C1_History_Scan_Report.md and in FSD 1.0, not here. -->
# README_DOCS — TaxFinanceAI document index

<!-- Draft TFAI-RB-05 rev 0.1 (2026-12-16) for the root README_DOCS.md. Paths of PR #17, #13 and #12 files assume those PRs are merged (plan TFAI-RB-03, C-2…C-4). Statuses in angle brackets are set by the Owner's decisions. -->

This file answers one question: **which document governs?** It is updated in the same pull request that changes any document's status. If this file and a document header disagree, the Owner decision record named here wins; approved documents keep their original wording and bytes (see `docs/MVP_BASELINE_RECORD.md`).

Status words: **APPROVED** (an Owner decision names the exact hash or commit), **PROPOSED** (builder document, not approved), **RECORD** (decisions, reviews, evidence), **SUPERSEDED**, **HISTORICAL**.

## 1. Governing documents

| Area | Releases | Document | Status | Path |
|---|---|---|---|---|
| Product scope | R0 | BRS MVP 0.2 (subset of Review-08) | APPROVED 2026-11-25 (TFAI-DEC-MVP-DEV-06A; `docs/MVP_BASELINE_RECORD.md`) | `docs/requirements/TFAI_BRS_MVP_0.2_Candidate.md` |
| Product scope | R1 onward | Product Master BRS TFAI-PMBRS-001 and requirement register | <PROPOSED → APPROVED as baseline v1.0 at commit …> | `docs/rereview/stage1/TFAI_Product_Master_BRS.md`, `docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv` |
| Owner directives | all | Owner Directive Register TFAI-ODR-001 (OD-001…OD-070) | RECORD | `docs/rereview/stage1/TFAI_Owner_Directive_Register.md` |
| Release plan | R1 onward | Release Roadmap TFAI-ROADMAP-001 | <PROPOSED / APPROVED> | `docs/rereview/stage1/TFAI_Release_Roadmap.md` |
| Architecture | R0 | Architecture MVP 0.2, amended by H-1 (serverless MCP) and H-2 (Drive custody) | APPROVED (TFAI-DEC-MVP-ARCH-H1; H-2 rev 6) | `docs/architecture/`, `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` |
| Architecture | R1 onward | Architecture S2 TFAI-ARCH-S2-001, decision register TFAI-ADR-S2-001, backup and DR design TFAI-BDR-S3-001 | <PROPOSED / APPROVED> | `docs/rereview/stage2/`, `docs/rereview/stage3/TFAI_Backup_Disaster_Recovery_Design.md` |
| Functional design | R0 | FSD MVP 0.3 revision 3 with RTM, TEST, backlog, DCR, manifest | APPROVED as FSD-G0 at `8351177` (TFAI-DEC-MVP-FSD-G0-001); 10 lines edited later during B-07…B-23, not re-gated | `docs/TFAI_FSD_MVP_0.3_Candidate.md` and companions |
| Functional design | R1 onward | Consolidated FSD 1.0 (until it exists: FD-S3 TFAI-FD-S3-001 rev 0.6) | <PROPOSED / APPROVED> | `docs/<FSD 1.0 path>`, `docs/rereview/stage3/TFAI_Functional_Design_S3.md` |
| Field rules (PWA) | R1 onward | PWA field rule table | <PROPOSED / APPROVED> | `docs/design/TFAI_PWA_Field_Rule_Table.csv` |
| Build plan | R1 | R1 work-packet plan TFAI-R1-WPP-001 and map | PROPOSED; packets start only by Owner authorization | `docs/rereview/stage3/TFAI_R1_Work_Packet_Plan.md` |
| Detailed design and build notes | R0 | Worker design, build and correction notes | Implemented, builder-tested | `docs/design/` |
| Operations | R0 | Runbook; go-live completion record, known issues, usage issue log, acceptance test plan | PROPOSED (runbook); RECORD (go-live) | `docs/runbook/TFAI_Runbook.md`, `docs/golive/`, `docs/acceptance/` |
| Process and authorizations | all | DEVOPS policy and Owner decision records | APPROVED | `governance/DEVOPS.md`, `governance/decisions/` |
| Agent controls | all | Builder (Claude) and independent QA (ChatGPT, Codex) controls | Current | `CLAUDE.md`, `AGENTS.md` |
| Independent reviews | all | Review records | RECORD | `docs/reviews/independent/` |
| Issues | all | Issue log index | Current | `Engineering_Knowledge/` and GitHub Issues |
| Re-baseline 2026-12-16 | — | Baseline inventory, review with OR-01…OR-13, plan and decisions | RECORD | `docs/rereview/rebaseline/` |

## 2. Superseded and historical

| Document | Status | Replaced by |
|---|---|---|
| `docs/TFAI_FSD_MVP_0.2_Candidate.md`, `docs/TFAI_RTM_MVP_0.2_Candidate.csv`, `docs/TFAI_TEST_MVP_0.2_Candidate.csv`, `docs/baseline_0.1/*` | SUPERSEDED | FSD 0.3 |
| Django/local runtime of Architecture MVP 0.2 | SUPERSEDED | H-1 (Django remains only as migration runner and Operator command line) |
| `docs/rereview/stage1/TFAI_Upgrade_Proposal.md` | SUPERSEDED in detail | Architecture S2, FD-S3 |
| `docs/TFAI_DEV_Sprint01_*`, `docs/TFAI_DEV_Next_Work_Packet_Proposal.md`, `governance/checkpoints/sprint-01.json`, `governance/evidence/*` | HISTORICAL | — |
| Tag `archive/qa-sprint-01` | HISTORICAL independent QA evidence | — |

## 3. Kept outside the repository by rule

| Item | Where |
|---|---|
| Review-08 original requirements (SHA-256 `82bf7bb4…`) | Owner's private records; text carried in the register column `Original_Requirement` |
| Daily Log (persistent operating memory) | Google Doc in the Owner's Google Drive |
| Instance documents (company profile copy, AI instruction file, instance notes) | Google Docs in the Owner's Google Drive |
| Source documents, backups, production data | Owner's Google Drive and the production database |
| Credentials, Drive file IDs, Neon project and endpoint IDs | Never in Git |
