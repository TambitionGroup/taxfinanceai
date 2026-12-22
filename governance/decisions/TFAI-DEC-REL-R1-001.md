# TFAI-DEC-REL-R1-001 — Release of R1a and R1b part 1 to production

Version: 1.0
Status: APPROVED — Product Owner decision (release authorization); the deployment itself waits for the Owner's confirmation of the deployment plan (point 3)
Date: 2026-12-21 (America/Toronto)
Authority: The Product Owner's message in the TaxFinanceAI project thread, 2026-12-21 12:52 UTC: "授权" ("Authorized"). It answered the builder's message of 12:38 UTC, which reported that WP-04, WP-05 and WP-06 were merged (main `a80a2cf`), that the next step was the release decision for R1a and R1b part 1 under TFAI-DEC-R1B-001 point 5, that this step needs the Owner's separate authorization, and that after it the builder drafts the release record and the deployment plan and gives them to the Owner to confirm before anything is executed. This record transcribes that message in English; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-R1B-001 (point 5: one release for R1a and R1b part 1, its gates), TFAI-DEC-BASELINE-V1-001 (D-13), TFAI-DEC-R1A-002, TFAI-DEC-R1A-003, TFAI-DEC-DEVOPS-003, `release/upgrade.md`, `docs/runbook/TFAI_Runbook.md` §5, §8 and §9, `release/R1/TFAI_R1_Deployment_Plan.md`.

## Background

- R1a (WP-00, WP-01, WP-09a, WP-02, WP-03) is on main since PR #60 (merge `11e2f02`, 2026-12-20). R1b part 1 (WP-04, WP-05, WP-06) is on main since PR #63 (merge `a80a2cf`, 2026-12-21 12:38 UTC).
- Phase reviews TFAI-RR-R1A-PHASE-001, TFAI-RR-R1A-PHASE-002 and TFAI-RR-R1B-PHASE-001 were corrected and closed. The Owner's QA run `20261221T114449Z` at `d37cec2` (code tree equal to `a80a2cf`) passed every phase.
- Production runs R0 (tag `v0.1.0-phase1`, schema head 4, data class REAL), deployed and not accepted.

## Approved decision

1. **R1a and R1b part 1 are released to production as one release** (TFAI-DEC-R1B-001 point 5), at release commit `a80a2cf` on main, from schema head 4 to schema head 33.
2. **The builder prepares the release:** this record; the release record (OPS-007) with the evidence of both parts at the release commit; the deployment plan with its rollback plan and its acceptance list (R1a and R1b part 1 listed separately). Evidence at another commit is stale and is not used (CLAUDE.md, OPS-007).
3. **Production changes only after both of these:** (a) the release record passes its PRE_DEPLOYMENT check (`tools/release_evidence.py check-release`), and (b) the Owner confirms the deployment plan in the project thread. The Owner runs every production step (Operator environment, Neon Console, Cloudflare, Google Drive); the builder reads production only through the steps the plan names and never changes it.
4. **Merging this record and the release record** to main follows the usual rule: the builder's explicit merge instruction, a merge commit.
5. **Not authorized by this record:** R1b part 2 (WP-07, WP-11, WP-08, WP-09b, WP-10), any new paid service or cost (the release stays on Neon Free, Cloudflare Workers Free and the Owner's Google account), and the acceptance itself, which is the Owner's separate step after use (OWNER_ACCEPTANCE in the release record).

## Consequences

- During the upgrade the production instance is fenced (`E-MAINTENANCE` for every mutating tool) for a few minutes; the R0 Worker refuses every database action once the migrations commit, until the new Worker is deployed (H-01 binding).
- The tool-catalogue digest changes, so the Claude and ChatGPT connections are refreshed after the deployment (H-07).
- The nightly encrypted backup to Drive (WP-09a) starts only after its K4 set-up in the Owner's production Drive; its set-up comes before the first real data (deployment plan rev 0.2: the Owner states production holds no Owner data, project thread 2026-12-21 14:54 UTC); until the first set is verified, the RPO rests on the verified pre-upgrade archive.

## Amendment 1 (2026-12-21): release commit after the release check

The independent release check TFAI-RR-REL-R1-001 (ChatGPT, PR #65, 17:22 UTC) required changes (REL-R1-REV-001 to -008). The builder's corrections were merged by the Owner as PR #66 (merge `1a101a5`, 19:23 UTC); they stay inside the released packets and the upgrade tooling and add no scope. The release commit of decision point 1 is therefore `1a101a5` on main, from schema head 4 to schema head **34**; `a80a2cf` (head 33) is superseded. The release record is rebuilt at `1a101a5`, with the Owner's QA run and rollback rehearsal at that commit (deployment plan rev 0.3, gates A-2 and A-4). Points 2 to 5 are unchanged.

## Amendment 2 (2026-12-21): release commit after the release verification

The narrow release verification TFAI-RR-REL-R1-002 (ChatGPT, PR #65, 21:27 UTC) of `1a101a5` required changes (REL-R1-VER-001 to -005). The Owner chose on the decision card in the project thread (21:32 UTC): the builder corrects the findings, the Owner verifies and merges, then one delta-only independent re-check is made at the merge commit; it closes the independent-review gate when only MINOR findings remain, and any BLOCKING finding goes back to the Owner. The Owner merged the corrections as PR #67 (merge `c690260`, 23:09 UTC); they stay inside the released packets and the upgrade tooling and add no scope. The release commit of decision point 1 is therefore `c690260` on main, from schema head 4 to schema head **35**; `1a101a5` (head 34) is superseded. The release record is rebuilt at `c690260`, with a new QA run and rollback rehearsal at that commit (deployment plan rev 0.5, gates A-2 and A-4); at the Owner's request (project thread, 23:49 UTC) the builder ran both on the Owner's workstation, on the QA project only, and they are recorded as builder-run. Points 2 to 5 are unchanged.

## Amendment 3 (2026-12-22): release commit after the release re-check

The delta-only re-check TFAI-RR-REL-R1-003 (ChatGPT, PR #65, 00:34 UTC) of `c690260` closed REL-R1-VER-002 to -004 and required one more change: REL-R1-DLT-001 (BLOCKING), a held statement set aside on an identifier that is not valid. REL-R1-DLT-002 (MINOR) states a limitation of the review. It agreed that the known issue REL-R1-KI-001 is MINOR. The Owner chose on the decision card in the project thread (00:39 UTC): the builder corrects REL-R1-DLT-001 together with REL-R1-KI-001, the Owner merges, the builder repeats the QA run and the rollback rehearsal, and the independent check that follows covers this change only (TFAI-RR-REL-R1-004). It closes the independent-review gate when only MINOR findings remain; any more serious finding goes back to the Owner. The Owner merged the corrections as PR #68 (merge `0c11ea8`, 01:03 UTC); they add no scope. The release commit of decision point 1 is therefore `0c11ea8` on main, from schema head 4 to schema head **36**; `c690260` (head 35) is superseded. The release record is rebuilt at `0c11ea8` (deployment plan rev 0.7). Points 2 to 5 are unchanged.

## Plan confirmation (2026-12-22, gate A-5)

The independent check TFAI-RR-REL-R1-004 (ChatGPT, PR #65, 02:06 UTC) of the change to `0c11ea8` ended PASS_WITH_FINDINGS with two MINOR findings, so the independent-review gate is closed under the rule of amendment 3. The Owner then confirmed the deployment plan TFAI-DEPLOY-R1-001 rev 0.8 for release commit `0c11ea8` on the decision card in the project thread (02:08 UTC), with the choice to start the preparation now. This is the OWNER_AUTHORIZATION entry of the release record. The Owner runs every production step.

## Execution (2026-12-22)

The Owner ran the preparation (step B) and the database upgrade (step D): `UPGRADE_OK schema_head=36` at 02:33 UTC. The Owner then handed over the Worker deployment in the project thread (02:35 UTC, after the builder had given the step's commands: "now you carry on"), and the builder ran step E on the Owner's workstation by Remote Control: Worker deployed at 02:37:55 UTC, `/healthz` with schema head 36, bindings ok and data class `REAL`. This departs from the sentence above and from the plan's "Who" row for step E only. Status: Deployed, not accepted. Open: steps G to I of the plan.

Step F (2026-12-22, 02:56 to 02:58 UTC): the Owner signed in to the web views, reported the connection and confirmed in the project thread that `/app/status` opens with the "Open the Daily Log" link. The builder checked through the connector in Claude, read-only: 151 tools, the same names as the catalogue of the release commit (none missing, none extra); one company, the synthetic test company; settings, fiscal periods, accounts, intake and backup answer and are empty. The ChatGPT connection was not checked by the builder. Nothing was created or changed.

Step G (2026-12-22, set-up): the Owner registered the backup key and the backup agent (03:03 UTC) and set up the Apps Script project; the first backup set was COMPLETE at 03:17 UTC, confirmed by the builder with `backup_status`. The first scheduled night released it at 07:47 UTC and completed a new set at 07:48 UTC; the first set then left retention (one set per UTC day) and is in the Drive trash (read with `backup_status` at 12:30 UTC). Open: a set opens with the offline key.

Step H (2026-12-22): the Owner permitted the intake agent (`AGENT_INTAKE` = `PERMITTED`, compliance decision 2, 03:40 UTC) and set up the intake agent (03:45 UTC). At 10:47 UTC the Owner recorded compliance decision 3: `AI_DRIVE_CONNECTOR` = `PERMITTED`, with the accepted risk that the assistant's Google Drive connector can technically open the whole Drive of the account; its scope is set by the instructions of the operations project (05:08 UTC). At 10:46 UTC the Owner also accepted that the Google Docs connector, used there for the Daily Log only, can technically change every document of the account. The text on disconnection that decision 3 carries over from decision 1 still says that the assistants do not use their own Drive connectors; the corrected text is step 6 of the plan of update 1.

## Update 1 (2026-12-22): prepared, not authorized

While the first real use was prepared, the builder found that ledger exports which arrive through the Inbox could not be imported (REL-R1-USE-001). The Owner stated in the project thread (04:20 to 04:36 UTC) that reading PDF statements and ledger reports directly from Drive is fundamental, and that PDF, CSV, HTML and email files of several accounting packages must be supported, as agreed from the start. The corrections REL-R1-USE-001 to -005 were merged by the Owner as PR #69 (merge `00915ef`, 10:35 UTC), schema head **37**; they stay inside the released packets.

The release check of that commit, TFAI-RR-REL-R1-005 (PR #65, 11:07 UTC), answered CHANGES_REQUIRED with nine findings, REL-R1-UPD-001 to -009. The Owner decided at 11:08 UTC (decision card in the project thread) to have all nine corrected and only this change checked again. The findings on the product (-001 to -005 and -009) were merged by the Owner as PR #70 (merge `da37cb6`, 2026-12-22 12:38 UTC), schema head **38**; those on the plan, the rehearsal and the text of the update (-006 to -008) are corrected on PR #65. `da37cb6` is the release commit of update 1; `00915ef` was never deployed, and its QA run and rehearsals are evidence of that commit only.

This section authorizes nothing. The update of production from `0c11ea8` to `da37cb6` has its own plan (`release/R1/TFAI_R1_Update1_Deployment_Plan.md`) and its own release record (`release/R1/TFAI_Release_Record_U1.json`), and starts only after the Owner's explicit authorization, which follows the QA run and the rollback rehearsal at `da37cb6` (agreed by the Owner at 12:38 UTC with the deletion of three QA rehearsal branches; builder-run on the Owner's workstation, QA project only) and an independent check of the corrections only (TFAI-RR-REL-R1-006). The runs at `00915ef` had been agreed at 10:40, 10:48 and 10:53 UTC.
