# TaxFinanceAI — MVP 0.2 Baseline Record

Record: TFAI-MVP-BASELINE-RECORD-001 / 1.1
Classification: PRIVATE — not authorized for public release
Recorded: 2026-11-26 (America/Toronto)

## Authority and precedence

The Product Owner explicitly approved the exact MVP 0.2 scope and simplified architecture and stack on 2026-11-25, as documented by TFAI-DEC-MVP-DEV-06A / 1.0. The Owner separately confirmed the documentation-only GitHub submission on 2026-11-26 (decision reference TFAI-DEC-DEVOPS-001-DOCS-01, assigned here to the existing confirmation for traceability; not an amendment to the infrastructure migration decision). This record documents those decisions; it is not a cryptographic signature or a new approval.

The two baseline documents below retain their exact original bytes, filenames and historical candidate/proposed wording. The Owner approval record governs their approval status and applicable scope. Historical wording about pending approval, risk acceptance and development authorization describes the state at document issuance, not a current gate status.

| Document | Repository path | Approved SHA-256 |
|---|---|---|
| BRS MVP 0.2 | [Business requirements](requirements/TFAI_BRS_MVP_0.2_Candidate.md) | 18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce |
| Architecture MVP 0.2 | [System architecture](architecture/TFAI_Architecture_MVP_0.2_Candidate.md) | b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876 |

Source package: TFAI_MVP_Scope_Reset_0.2_Private.zip
SHA-256: 54e3021e59ee88eda42d380424c20a34ae632a005f1f809cb897b46668da55d2

The approved MVP scope is bound to this exact ZIP SHA-256, not merely to the two registered documents. On 2026-11-26 the exact ZIP and all 13 entries in its internal `SHA256SUMS.txt` were re-verified (13/13 MATCH). This repository registers the original BRS and Architecture bytes and binds the remaining private companions by their full manifest hashes below. The scope-bearing companions are read together with the approved BRS and Architecture, subject to the subsequent explicit Owner decisions in TFAI-DEC-MVP-DEV-06A / 1.0. Historical and supporting evidence do not independently expand scope, acceptance, or authorization.

### Companion scope documents (private, not in repository)

The remaining 11 manifest entries are listed for completeness. Their contents are not submitted by this PR; historical, review, and validation records are identified separately from operative scope constraints.

| Filename (exact manifest entry) | Version | Role | Verified SHA-256 |
|---|---|---|---|
| `TFAI_CR_MVP_001_0.2_Proposed.md` | 0.2 | Scope change, TFAI-CR-MVP-001 | `f60e2a287962b52499e204ae366eea35a27548e90b988c1ebe8c501ee7f4f95b` |
| `TFAI_MVP_330_Requirement_Disposition.csv` | 0.2 | Requirement scope disposition | `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` |
| `TFAI_MVP_52_Original_AT_Disposition.csv` | 0.2 | Original acceptance-test disposition | `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` |
| `TFAI_MVP_Acceptance_Test_Definitions_0.2.md` | 0.2 | MVP acceptance criteria | `17c2f793f4f7caa2fc51eaf36b6a908496f96fd8157e931b5c3132dace923bc9` |
| `TFAI_MVP_0.2_Delta_and_Decisions.md` | 0.2 | Scope delta, decisions and limitations | `49d4f8666166b04e5ed0efc57044d4b9ee95aa1dcb3aef01509b74347da56dad` |
| `TFAI_10_Day_Delivery_and_Claude_Handoff_0.2.md` | 0.2 | Delivery and review constraints (historical authorization status superseded by later Owner decisions) | `267f8ba0f1e0f27f468adb37c49ff9bdcd6f8460a25ee4dc9a3bd809fa607c76` |
| `Approved_BRS_Review08.txt` | Review-08 | Historical governing requirements, unchanged | `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` |
| `Baseline_0.1_Private.zip` | 0.1 | Historical predecessor | `cd17cb39762da973c6c901fbfff3223b3bcb2d03a2b9b7c9ec6da8bdf852988b` |
| `TFAI-C2R_All_330_Requirement_Trace.csv` | C2R | Historical trace evidence | `ac919e112f294dcc2865f9015f7178e95ff8c04c066d34e343ce5c857f97ffeb` |
| `TFAI-MVP-REV-CLAUDE-001_Focused_Review.md` | REV-CLAUDE-001 | Advisory review evidence | `030664061b31747430afc6f05229838c90c239d47018dc9bcbba6656716eea16` |
| `TFAI_MVP_0.2_Static_Validation.txt` | 0.2 | Static file verification evidence, not executed product tests | `59758c9b1f9fbd4836db2d2ad2387c10a6f4bd88c3671d74451d9a751b26a9e6` |

FSD 0.2 governing-source cross-check: the full hashes in `docs/TFAI_FSD_MVP_0.2_Candidate.md` line 9 at reviewed head `493febea7337cae22898a879c8e6173c052645ce` match all four specified companion hashes (CR, requirement disposition, AT disposition and MVP test definitions): 4/4 MATCH, zero mismatches. The same line also matches the registered BRS, Architecture, historical Review-08 and REV-CLAUDE-001 hashes (8/8 referenced hashes match the verified manifest). This is a scope-binding verification, not acceptance of the FSD or product.

Historical approved BRS Review-08 remains unchanged and privately archived:
SHA-256: 82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9

The MVP is an approved bounded scope, not a deletion of the original requirements. Historical traceability and deferred features remain in the private project records. Do not use superseded enterprise architecture as current MVP authority.

## Approved MVP profile

- Three business roles: Owner, User and CPA; no CPA hierarchy or multi-level approval.
- Modular monolith; Python 3.12, Django 5.2 LTS, PostgreSQL 17, psycopg 3, Django Templates/CSS, Docker Compose, Git, mock AI providers, age for backup encryption.
- Essential company isolation, authorization, deterministic financial calculations, source lineage, duplicate detection, operation history and recoverability.
- Manual external financial actions; Owner-only manual invoice sending and attestation. No automatic posting, sending, payment, trading or filing.
- Synthetic-data development only; D-04 accepts R-MVP-01 through R-MVP-09 for that environment only. Paid AI API calls remain disabled.
- DEV-06A authorizes B-01 through B-03 only in its stated scope. Full FSD-G0, full DEV-G0, real-client use, production deployment and public release are not established by this record.

## GitHub review scope

This submission is limited to these three documentation files. It does not authorize unrelated code changes, settings changes, merge, publication, paid services or additional development. Previous local-only authorization is not retroactively expanded beyond this separately approved documentation submission.

Claude independently reviews document integrity, MVP scope consistency and material discrepancies with the existing implementation, using the exact PR head commit. ChatGPT maintains BRS and Architecture; Claude maintains FSD, RTM, TEST and implementation. Report material findings with file/section references and proposed corrections; do not silently alter the approved baseline. Any change to approved scope requires explicit Owner authorization. Do not represent documentary verification as product testing or acceptance.

Repository base at documentation branch creation: cf8e1a8c1586fa98bfc1a22739fb8766e8083a4c. This base contains DEV-06A Sprint 01 B-01 through B-03 product code merged through PR #1 on 2026-11-26T12:03:43Z (GitHub merge metadata). Product status: Implemented and Tested by the builder only; independent review and testing (CP-02/CP-03) pending; not Accepted (CP-06). This record does not change that status or establish authorization for the earlier product merge. O-1 (reconciliation with DEVOPS.md and TFAI-DEC-DEVOPS-001) remains a separate Owner decision; no governance change is made here.
