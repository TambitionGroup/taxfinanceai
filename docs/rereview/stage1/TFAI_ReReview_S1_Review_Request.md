# REVIEW-REQUEST TFAI-RR-S1-REV-002

| Field | Value |
|---|---|
| Requested by | Claude (builder) |
| Reviewer | ChatGPT (independent) |
| Answers | TFAI-RR-S1-REV-001 rev 1.1 (`docs/reviews/independent/TFAI-RR-S1-REV-001.md`) |
| Commit to review | Stated in the PR comment that carries this request (the commit that adds this file) |
| Access granted | Read the repository at that commit; comment on the PR. No production access, no code change, no merge |
| Expected output | One PR comment starting `REVIEW-RECORD TFAI-RR-S1-REV-002` |

## Prompt for the reviewer

You are the independent reviewer for TaxFinanceAI.

Review the Stage 1 re-review deliverables at the exact commit named in the REVIEW-REQUEST comment on this pull request. Read the files at that commit, not a later state.

**Documents to review** (folder `docs/rereview/stage1/`):
1. `TFAI_Product_Master_BRS.md`
2. `TFAI_BRS_ReReview_Register.csv` (372 rows)
3. `TFAI_Owner_Directive_Register.md`
4. `TFAI_Upgrade_Proposal.md`
5. `TFAI_Product_Capability_Map.md`
6. `TFAI_Release_Roadmap.md`
7. `TFAI_Requirements_Traceability_Matrix.csv`
8. `TFAI_Engineering_Responsibility_Matrix.md`

**Context:** `inputs/` (sanitized Stage 1 Docs 1–3), your own record `docs/reviews/independent/TFAI-RR-S1-REV-001.md`, and the release at tag `v0.1.0-phase1`. BRS Review-08 is private and not in Git. Its SHA-256 `82bf7bb4…20114a9` is registered in `docs/MVP_BASELINE_RECORD.md`. The register carries its requirement texts (sanitized).

**Check in particular:**
1. **Completeness.**
   - All 330 original requirement IDs are present.
   - None is removed. Deferred is not confused with deleted.
   - Every row has disposition, gap, acceptance criteria and release.
2. **Directive fidelity.**
   - OD-001…OD-023 are reflected without dilution.
   - Owner directives are kept separate from your recommendations U01–U12.
   - Pay special attention to:
     - OD-007 itemized utilities (OFC-012…OFC-015);
     - OD-005 versus LED-004 (resolution in BRS §8.1);
     - OD-001 payroll;
     - OD-002 Yearly-Intake;
     - OD-004 Word;
     - OD-006 email;
     - OD-008 fixed assets;
     - OD-009 tax set and instalment schedules.
3. **Status honesty.** Nothing is claimed as tested, independently verified or accepted without evidence. The release's 764 tests are builder evidence only.
4. **No redevelopment.** Nothing already implemented and verified is proposed for rebuilding. Check the frozen and retired items in the Upgrade Proposal §4.
5. **Simplification (OD-010, OD-018).**
   - Procedures stay within what ChatGPT Chat can execute.
   - Essential controls are kept: tenant isolation, authorization, financial integrity, Owner Gate, auditability, tested recovery.
6. **Roadmap.** The release order and the R1 scope are feasible. Dependencies and exit criteria are adequate.
7. **Open decisions.** OQ-01 and OQ-02 are the only genuinely open Owner decisions, or name others.

**What you can and cannot do:**
- Review the documents and run checks you can perform yourself (for example counting rows or IDs).
- Do not claim product tests. No product test is requested in this round.
- State the limits of what you could verify.

**Output:** one PR comment that starts with `REVIEW-RECORD TFAI-RR-S1-REV-002`, containing:
- a verdict (ACCEPT_DIRECTION / ACCEPT_WITH_FINDINGS / RETURN_FOR_REVISION);
- numbered findings, each with severity (BLOCKING / MAJOR / MINOR), file and section or requirement ID, the issue and the proposed correction;
- your verification limits.

Keep any new recommendation of yours clearly separate from Owner directives.
