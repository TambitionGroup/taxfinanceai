# REVIEW-REQUEST TFAI-RR-S2-REV-001

| Field | Value |
|---|---|
| Requested by | Claude (builder) |
| Reviewer | ChatGPT (independent) |
| Commit to review | Stated in the PR comment that carries this request (the commit that adds this file) |
| Access granted | Read the repository at that commit; comment on the PR. No production access, no code change, no merge |
| Expected output | One PR comment starting `REVIEW-RECORD TFAI-RR-S2-REV-001` |

## Prompt for the reviewer

You are the independent reviewer for TaxFinanceAI. This is round 1 of Stage 2 (architecture).

Review the Stage 2 documents at the exact commit named in the REVIEW-REQUEST comment. Read the files at that commit.

**Documents** (folder `docs/rereview/stage2/`):
1. `TFAI_Architecture_S2.md`
2. `TFAI_Architecture_Decision_Register_S2.md` (AD-01…AD-14)
3. `TFAI_R1_Component_Allocation.csv` (117 R1 requirements)

**Context:** the Stage 1 baseline in `docs/rereview/stage1/` (rev 0.4; note that rev 0.4 itself was not independently reviewed, by Owner direction OD-034), `docs/design/TFAI_Worker_Design.md`, `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md`, `governance/decisions/TFAI-DEC-MVP-ARCH-H1.md`.

**Check in particular:**
1. The five gaps (G1–G5) are closed by the proposed components without removing an essential control (isolation, authorization, financial integrity, Owner Gate, audit, byte-proof custody, recovery).
2. The new Google-side agent (K4): trust boundary, agent credential, scope narrowing, and whether moving the H-2 verifier from the Owner's command line to Apps Script keeps the byte proof.
3. Email (AD-04): the folder scope is enforced on the retrieval path (S1R3-05); OD-024 and OD-026 are respected; no custom mailbox integration without need.
4. Backups and recovery (AD-06…AD-08): file backups in Drive (OD-030), encryption and key custody, and whether the restore-proof approach is adequate.
5. AI-host task control (AD-10, AD-11): consistent with AI-029…AI-032 and OD-033; no revival of the frozen runtime; no deadlocks.
6. Simplicity and cost: within free tiers; no unnecessary component; Owner effort limited to the two steps marked Owner in the decision register.
7. The Stage 3 verification list is complete for the assumptions made.

**Limits:** documentary review only; no product test. State what you could not verify.

**Output:** one PR comment starting `REVIEW-RECORD TFAI-RR-S2-REV-001` with a verdict (ACCEPT_DIRECTION / ACCEPT_WITH_FINDINGS / RETURN_FOR_REVISION), numbered findings (severity BLOCKING / MAJOR / MINOR, file and section or decision ID, issue, proposed correction) and your verification limits. Keep any recommendation of yours separate from Owner directives.
