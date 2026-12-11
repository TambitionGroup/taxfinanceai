# REVIEW-REQUEST TFAI-RR-S1-REV-003

| Field | Value |
|---|---|
| Requested by | Claude (builder) |
| Reviewer | ChatGPT (independent) |
| Answers | TFAI-RR-S1-REV-002 (`docs/reviews/independent/TFAI-RR-S1-REV-002.md`); builder response `docs/rereview/stage1/TFAI_ReReview_S1_REV002_Response.md` |
| Commit to review | Stated in the PR comment that carries this request (the commit that adds this file) |
| Access granted | Read the repository at that commit; comment on the PR. No production access, no code change, no merge |
| Expected output | One PR comment starting `REVIEW-RECORD TFAI-RR-S1-REV-003` |

## Prompt for the reviewer

You are the independent reviewer for TaxFinanceAI. This is round 3 of the Stage 1 review.

Review the revised Stage 1 deliverables at the exact commit named in the REVIEW-REQUEST TFAI-RR-S1-REV-003 comment on PR #16. Read the files at that commit, not a later state.

**Documents** (folder `docs/rereview/stage1/`):
1. `TFAI_ReReview_S1_REV002_Response.md` (finding-by-finding response; start here)
2. `TFAI_Product_Master_BRS.md` (rev 0.3)
3. `TFAI_BRS_ReReview_Register.csv` (386 rows)
4. `TFAI_Acceptance_Scenario_Inventory.csv` (52 rows, new)
5. `TFAI_Owner_Directive_Register.md` (rev 0.3: OD-024, OD-025, OD-026)
6. `TFAI_Release_Roadmap.md` (rev 0.3)
7. `TFAI_Requirements_Traceability_Matrix.csv`
8. `TFAI_Product_Capability_Map.md`, `TFAI_Upgrade_Proposal.md`, `TFAI_Engineering_Responsibility_Matrix.md`

**Check in particular:**
1. **Closure of REV-002.** For each of S1R2-01…S1R2-11, state CLOSED, PARTLY_CLOSED or OPEN with the reason. Verify by your own counts where possible, for example: no row with Delivery_Release = R0 has Delivered_In_v0.1 other than FULL, PROHIBITION_HOLDS or FULL_AS_REVISED; all 330 original IDs present; every row has a non-empty Acceptance_Criteria.
2. **OD-024, OD-025, OD-026.** The mailbox folder map (EML-011…EML-013), the CPA written-authorization model (SET-013, GATE-006, OQ-02 resolved) and delegated connector reading (EML-001, EML-008) reflect the Owner's words without dilution or expansion, and stay separate from your recommendations.
3. **New requirements.** AI-029…AI-032, UI-012, UI-013, OPS-007, OPS-008, YIN-008 and the deferred child rows SET-001.D, SET-012.D are testable, correctly placed and do not revive the frozen runtime.
4. **Status honesty.** Builder evidence is never presented as independent; Independent_Test_Execution and Acceptance are NOT_EXECUTED and NOT_ACCEPTED; recovery is not claimed as proven.
5. **Open decisions.** Whether OQ-01 (baseline approval) and OQ-03 (LED-004 exception policy) are the only open Owner decisions.
6. **Readiness.** Whether the baseline is ready for the Owner's OQ-01 decision and Stage 2 (architecture).

**Limits:** documentary review only; no product test is requested. State what you could not verify.

**Output:** one PR comment starting `REVIEW-RECORD TFAI-RR-S1-REV-003` with a verdict (ACCEPT_DIRECTION / ACCEPT_WITH_FINDINGS / RETURN_FOR_REVISION), the closure status of each REV-002 finding, any new numbered findings (severity BLOCKING / MAJOR / MINOR, file and section or requirement ID, issue, proposed correction) and your verification limits. Keep any new recommendation clearly separate from Owner directives.
