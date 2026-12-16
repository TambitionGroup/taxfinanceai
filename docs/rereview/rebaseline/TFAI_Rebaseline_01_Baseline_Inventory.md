<!-- Stored copy of the re-baseline report as delivered to the Owner on 2026-12-16 (project file rebaseline/TFAI_Rebaseline_01_Baseline_Inventory.md, SHA-256 d8f1e21e5454e2433fbc6c9e20005d76de71ebbd63152d235c1873638d983509). The Owner approved decisions D-01 to D-13 as recommended on 2026-12-16 (governance/decisions/TFAI-DEC-REBASELINE-001.md). Body below this comment is byte-for-byte; corrections are recorded in TFAI_Rebaseline_C1_History_Scan_Report.md and in FSD 1.0, not here. -->
# TaxFinanceAI — Re-baseline Step 1: Document Baseline Inventory

| Field | Value |
|---|---|
| Document ID | TFAI-RB-01 |
| Revision | 0.1 (2026-12-16) |
| Prepared by | Claude (builder). Read-only analysis; not independently reviewed |
| Status | REPORT for the Owner. Changes nothing in the repository |
| Repository | `TambitionGroup/taxfinanceai` (private; default branch `main`), fetched 2026-12-16 |
| Heads examined | `main` = `554159c` (tag `v0.1.0-phase1`); PR #17 head `b7e5caa`; PR #16 head `88db64e`; PR #15 `4decd5f`; PR #13 `04a66b9`; PR #12 `272d1ca`; all 19 remote branches |

Evidence labels used below: **[FACT]** read in the repository or GitHub at the heads above; **[INFERENCE]** concluded from facts; **[RECOMMENDATION]** builder proposal for the Owner.

## 1. Status vocabulary

| Status | Meaning in this inventory |
|---|---|
| APPROVED | An Owner decision record names this document (exact hash or commit). The approval covers only that hash or commit |
| PROPOSED | Builder document without an Owner approval record. May be "in use" as a working baseline by Owner direction |
| RECORD | Transcribed Owner directives, decisions, review reports, builder evidence. Not a requirement source by itself |
| SUPERSEDED | Replaced by a later document; kept for history |
| HISTORICAL | Describes an earlier phase; not used for new work |
| STALE | Still presented as current but contradicts later approved decisions |

Note on wording [FACT]: `docs/MVP_BASELINE_RECORD.md` states that approved documents keep their original bytes and their historical "candidate/proposed" wording, and that the Owner approval record governs status. A header that says "proposed" or "NOT_APPROVED" is therefore not by itself evidence of status.

## 2. Approved baseline on `main` (governs R0, v0.1.0-phase1)

| # | Path | Version | Status | Governs / governed by |
|---|---|---|---|---|
| M1 | (private, not in Git) `Approved_BRS_Review08.txt` | Review-08, SHA-256 `82bf7bb4…` | APPROVED, HISTORICAL | Original product requirements. Text is carried into the re-review register column `Original_Requirement` |
| M2 | `docs/MVP_BASELINE_RECORD.md` | — | RECORD | Binds M3 and M4 to the Owner approval of 2026-11-25 (TFAI-DEC-MVP-DEV-06A) |
| M3 | `docs/requirements/TFAI_BRS_MVP_0.2_Candidate.md` | MVP 0.2, SHA-256 `18c84e4c…` | APPROVED (header still says "proposed") | Current approved scope. Subset/override of M1 |
| M4 | `docs/architecture/TFAI_Architecture_MVP_0.2_Candidate.md` | MVP 0.2, SHA-256 `b68bc8fd…` | APPROVED; runtime and stack SUPERSEDED by M5 | Django/local architecture |
| M5 | `docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md` | H-1 | APPROVED 2026-11-26 (`governance/decisions/TFAI-DEC-MVP-ARCH-H1.md`) | Production architecture of R0: Cloudflare Worker MCP + Neon PostgreSQL 17, logic in DB functions, forced RLS |
| M6 | `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` | revision 6 | Independent APPROVE (REV-CHATGPT-021); built under DEV-06G/06H | Google Drive custody (H-2) |
| M7 | `docs/TFAI_FSD_MVP_0.3_Candidate.md` + `docs/TFAI_RTM_MVP_0.3_Candidate.csv` + `docs/TFAI_TEST_MVP_0.3_Candidate.csv` + `docs/TFAI_Backlog_MVP_0.3.md` + `docs/design/TFAI_FD_0.3_Design_Change_Record.md` + `docs/design/TFAI_FD_0.3_Manifest.md` | 0.3 revision 3 | APPROVED as FSD-G0 at commit `8351177` (`governance/decisions/TFAI-DEC-MVP-FSD-G0-001.md`). Header still says "FSD-G0 NOT_APPROVED" | Current approved functional design (R0) |
| M8 | `docs/design/TFAI_Worker_Design.md`, `docs/design/*Build_Note*.md`, `*Corrections*Note.md`, `TFAI_B23_Manual_Provider_Spec.md`, `TFAI_C01_Lock_Protocol.md`, `TFAI_Lock_Order.json` | various | PROPOSED → implemented and builder-tested; detailed design records under M7 | Detailed design of R0 increments |
| M9 | `docs/TFAI_F01_F02_Correction_Contract.md` | 0.2 | RECORD | DEV-06A correction contract |
| M10 | `docs/runbook/TFAI_Runbook.md` | builder draft | PROPOSED (Owner steps not all run) | R0 operations |
| M11 | `governance/DEVOPS.md`; `governance/decisions/TFAI-DEC-DEVOPS-001/002`, `-MVP-ARCH-H1`, `-MVP-DEV-06B…06H`, `-MVP-FSD-G0-001` | V1.x | APPROVED Owner decision records | Process and authorization history |
| M12 | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-012…036`, `-BUILDER-001/002`; `docs/reviews/*Review_Request*.md`; `docs/reviews/requests/*` | — | RECORD | Review trail of R0 |
| M13 | `docs/TFAI_FSD_MVP_0.2_Candidate.md`, `docs/TFAI_RTM_MVP_0.2_Candidate.csv`, `docs/TFAI_TEST_MVP_0.2_Candidate.csv`, `docs/baseline_0.1/*` | 0.1, 0.2 | SUPERSEDED by M7 | — |
| M14 | `docs/TFAI_DEV_Sprint01_*`, `docs/TFAI_DEV_Next_Work_Packet_Proposal.md`, `docs/TFAI_Synthetic_Fixtures_Sprint01.md`, `governance/checkpoints/sprint-01.json`, `governance/evidence/*` | — | HISTORICAL | DEV-06A Sprint 01 |
| M15 | `CLAUDE.md`, `AGENTS.md` (root) | — | STALE: "Work on dev/sprint-01 only for DEV-06A (B-01 to B-03)" | Agent controls; must be replaced |
| M16 | `README.md` (root) | — | To check and update with the README_DOCS index | — |

[FACT] `docs/TFAI_FSD_MVP_0.3_Candidate.md` on `main` differs from the approved commit `8351177` in 10 lines (data-model rows `csv_mapping`, `ledger_snapshot`, `ledger_row`, `readback`, `task_run` and steps 04.03, 07.06, 08.08, 08.11, 08.12), edited during B-07, B-10, B-14, B-23 and S03R. RTM, TEST and Backlog 0.3 are unchanged since `8351177`. I found no FSD-G0 delta decision for these edits in `governance/decisions/`.

## 3. Proposed successor baseline (PR #16 → PR #17; not on `main`)

All files below are additions only: PR #17 is `main` + 16 commits, 74 files, 11,209 inserted lines, 0 deleted lines [FACT]. No code, schema or configuration file is changed.

| # | Path (under `docs/`) | Document ID / version | Status | Governs / governed by |
|---|---|---|---|---|
| P1 | `rereview/stage1/TFAI_Product_Master_BRS.md` | TFAI-PMBRS-001 rev 0.8 (2026-12-12) | PROPOSED. "STAGE 1 CONCLUDED" by OD-034 and used as the working product baseline; requirement texts remain PROPOSED until the Owner approves the baseline (directive register header) | Successor to M3 for R1–R5. Governed by P3 |
| P2 | `rereview/stage1/TFAI_BRS_ReReview_Register.csv` | rev 0.9, 402 rows | PROPOSED | Requirement-level source of P1 (text, release, criterion). Releases: R0 101, R1 127, R2 91, R3 16, R4 27, R5 28, ONGOING 10, DEFERRED 2 |
| P3 | `rereview/stage1/TFAI_Owner_Directive_Register.md` | TFAI-ODR-001 rev 0.9 | RECORD (OD-001…OD-057) | Governs P1, P2, P4, P8–P12 |
| P4 | `rereview/stage1/TFAI_Release_Roadmap.md` | TFAI-ROADMAP-001 rev 0.6 | PROPOSED | Release plan R0–R5. Governed by P2 |
| P5 | `rereview/stage1/TFAI_Product_Capability_Map.md` | TFAI-CAPMAP-001 rev 0.5 (2026-12-11) | PROPOSED; generated before register rev 0.9 | Derived from P2 |
| P6 | `rereview/stage1/TFAI_Engineering_Responsibility_Matrix.md` | TFAI-ERM-001 rev 0.3 | PROPOSED | Roles of builder, reviewer, Owner |
| P7 | `rereview/stage1/TFAI_Upgrade_Proposal.md` | TFAI-UPG-001 rev 0.3 | PROPOSED; detailed decisions superseded by P8–P10 | Direction for Stages 2–3 |
| P7a | `rereview/stage1/TFAI_Acceptance_Scenario_Inventory.csv`, `TFAI_Requirements_Traceability_Matrix.csv` | — | PROPOSED | AT-001…AT-052; RTM of P2 |
| P7b | `rereview/stage1/TFAI_Stage1_Completion_Record.md`, review requests and responses, `inputs/` Doc1–Doc3 | — | RECORD | — |
| P8 | `rereview/stage2/TFAI_Architecture_S2.md` | TFAI-ARCH-S2-001 rev 0.3 | PROPOSED | Successor architecture (amends M5) |
| P9 | `rereview/stage2/TFAI_Architecture_Decision_Register_S2.md` | TFAI-ADR-S2-001 rev 0.6, AD-01…AD-23 | PROPOSED | Decisions under P8 |
| P9a | `rereview/stage2/TFAI_R1_Component_Allocation.csv`, review request and response | — | PROPOSED / RECORD | — |
| P10 | `rereview/stage3/TFAI_Functional_Design_S3.md` | TFAI-FD-S3-001 rev 0.6 (FU-1…FU-23) | PROPOSED R1 functional design; a **delta** over M7, not a consolidated FSD. No new review round by OD-057 | Governed by P1/P2/P8/P9 |
| P11 | `rereview/stage3/TFAI_Backup_Disaster_Recovery_Design.md` | TFAI-BDR-S3-001 rev 0.1 | PROPOSED; builder evidence V-19 only | Backup and DR (OD-054…OD-056) |
| P12 | `rereview/stage3/TFAI_R1_Work_Packet_Plan.md` + `TFAI_R1_Work_Packet_Map.csv` | TFAI-R1-WPP-001 rev 0.1 | PROPOSED; no packet authorized | Build order WP-00…WP-10 |
| P13 | `rereview/stage3/TFAI_R1_Readiness_Statement.md` | TFAI-R1-RDY-001 rev 0.1 | Builder statement | Conditions to start coding (repository move: now done; coding authorization: open) |
| P14 | `rereview/stage3/TFAI_Stage3_Feasibility_Results.md`, `apps_script_probe/`, `db_probe/`, `results/`, `test_worker/`, `prototype/index.html` | TFAI-S3-RES-001 rev 0.6 | RECORD (builder evidence, synthetic); prototype is not product code | Evidence for P10, P11 |
| P15 | `reviews/independent/TFAI-RR-S1-REV-001…003`, `-S2-REV-001`, `-S3-REV-001…003`, `-S3-CODEX-001` | — | RECORD (independent reviews) | Review trail of P1–P11 |

## 4. Other open pull requests and branches

| Item | Head | Content | Status | Disposition proposed (Step 3) |
|---|---|---|---|---|
| PR #16 `docs/brs-rereview-stage1-baseline` → `main` | `88db64e` | Stage 1 (P1–P7b, REV-001…003) | Fully contained in PR #17 | Close as included after PR #17 merges |
| PR #15 `qa/brs-rereview-stage1` → `main` | `4decd5f` | `docs/reviews/TFAI_Original_BRS_Independent_Review_Report.md` | SUPERSEDED: stored byte-identical (plus a provenance comment) as `docs/reviews/independent/TFAI-RR-S1-REV-001.md` in PR #16 | Close as superseded |
| PR #13 `docs/phase1-golive-completion` → `main` | `04a66b9` | R0 go-live records: completion record, known issues KI-01…KI-20, usage issue log UL-001…UL-006, operations setup guide, handoff, Owner steps, acceptance test plan, runbook change, `evidence/production/PAT-P1` | RECORD; not on `main` | Merge after a private-data scan (production evidence) |
| PR #12 `docs/engineering-knowledge-20261203` → `main` | `272d1ca` | `Engineering_Knowledge/` skeleton | PROPOSED; needed by OPS-011 / FU-13 issue log | Merge, or fold into WP-00 |
| PR #14 (closed, not merged) `docs/real-use-issue-log` | `e0b8a0c` | `docs/usage/TFAI_RealUse_Issue_Log.md` | SUPERSEDED (consolidated into PR #13) | Delete branch after PR #13 merges |
| `qa/sprint-01` (no PR) | `e1bc245` | CP-02 interim QA findings, checkpoint change | HISTORICAL independent QA evidence | Keep, or archive under a tag before deleting (repository rule: do not modify independent QA evidence) |
| `docs/codex-s3-review-001` (no PR) | `778aac1` | Codex S3 review input | Ancestor of PR #17 head | Delete after PR #17 merges |
| `design/fsd-mvp-0.3`, `dev/sprint-01…05`, `docs/mvp-baseline`, `governance/fsd-g0-dev-06b`, `governance/integration-acceptance` | — | Fully merged (0 commits ahead of `main`) | Obsolete | Delete |

## 5. Which BRS and FSD are current

| Question | Answer | Basis |
|---|---|---|
| Approved and in force today | **BRS MVP 0.2** (M3, approved 2026-11-25) with Review-08 as historical source, and **FSD MVP 0.3 revision 3** (M7, FSD-G0 at `8351177`), with architecture **H-1** (M5) and **H-2** (M6). These describe R0 as deployed | [FACT] M2, M7, M11 |
| Working baseline for R1 onward | **Product Master BRS rev 0.8 + register rev 0.9** (P1, P2) and **Functional Design S3 rev 0.6** (P10) with Architecture S2 rev 0.3, ADR rev 0.6, BDR rev 0.1 | [FACT] P1 status, OD-034, OD-057 |
| Is the working baseline approved? | **No.** No Owner decision approves P1, P2 or P10 as a baseline at an exact commit. OD-034 concluded Stage 1 and OD-057 ended Stage 3 reviews; neither approves the texts | [FACT] P3 header: "derived requirement texts … remain PROPOSED until the Owner approves that baseline" |
| Is there one consolidated FSD? | **No.** R0 behaviour is in M7 (plus build notes M8); R1 is a delta in P10 | [FACT] P10 §0 |

## 6. Where `main` differs from PR #17

| Area | `main` | PR #17 |
|---|---|---|
| Content | R0 code, R0 approved documents (M1–M16) | `main` + `docs/rereview/**` (stage1 18 files, stage2 6, stage3 42) + `docs/reviews/independent/**` (8 files) |
| Requirements | BRS MVP 0.2 (approved) | Adds Product Master BRS rev 0.8 + 402-row register (proposed) |
| Functional design | FSD 0.3 rev 3 (approved, R0) | Adds FD-S3 rev 0.6 (R1 delta, proposed) |
| Architecture | MVP 0.2 + H-1 + H-2 (approved) | Adds Architecture S2 rev 0.3 + ADR rev 0.6 + BDR rev 0.1 (proposed) |
| Code | v0.1.0-phase1 | Identical (no code change) |
| Merge mechanics | — | PR #17's base is PR #16's branch, not `main`. Merging into `main` requires retargeting PR #17 to `main` (one merge carries both) or merging #16 then #17. There are no deletions, so no content conflicts are expected |

## 7. Defects in the document set found during the inventory

| ID | Finding | Evidence |
|---|---|---|
| B-01 | Root `CLAUDE.md`, `AGENTS.md` and the project instructions (V2.0) still describe DEV-06A, Django 5.2, three roles, MockA/MockB, local Git only | M15; project instructions |
| B-02 | FSD 0.3 header says "FSD-G0 NOT_APPROVED" while FSD-G0 is approved; 10 lines changed after the approved commit without a recorded delta gate | §2 |
| B-03 | BRS MVP 0.2 file says "proposed" while approved | M2, M3 |
| B-04 | Roadmap rev 0.6 basis line still cites "Product Master BRS 0.4 … OD-001…OD-034" | P4 line 9 |
| B-05 | Product Master BRS §7 states 82 SPECIFIC and 313 OUTCOME_RESTATEMENT criteria (395); the register rev 0.9 has 402 rows: 92 SPECIFIC and 310 OUTCOME_RESTATEMENT | P1 §7; P2 |
| B-06 | Capability Map rev 0.5 predates register rev 0.9; its generated counts are not current | P5 |
| B-07 | No root index that tells a reader which document governs; the answer requires reading M2 and the decision records | — |
