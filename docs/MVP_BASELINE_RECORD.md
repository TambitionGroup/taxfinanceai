# TaxFinanceAI — MVP 0.2 Baseline Record

Record: TFAI-MVP-BASELINE-RECORD-001 / 1.0
Classification: PRIVATE — not authorized for public release
Recorded: 2026-11-26 (America/Toronto)

## Authority and precedence

The Product Owner explicitly approved the exact MVP 0.2 scope and simplified architecture and stack on 2026-11-25, as documented by TFAI-DEC-MVP-DEV-06A / 1.0. The Owner separately confirmed the documentation-only GitHub submission on 2026-11-26. This record documents those decisions; it is not a cryptographic signature or a new approval.

The two baseline documents below retain their exact original bytes, filenames and historical candidate/proposed wording. The Owner approval record governs their approval status and applicable scope. Historical wording about pending approval, risk acceptance and development authorization describes the state at document issuance, not a current gate status.

| Document | Repository path | Approved SHA-256 |
|---|---|---|
| BRS MVP 0.2 | [Business requirements](requirements/TFAI_BRS_MVP_0.2_Candidate.md) | 18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce |
| Architecture MVP 0.2 | [System architecture](architecture/TFAI_Architecture_MVP_0.2_Candidate.md) | b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876 |

Source package: TFAI_MVP_Scope_Reset_0.2_Private.zip
SHA-256: 54e3021e59ee88eda42d380424c20a34ae632a005f1f809cb897b46668da55d2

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

Repository base at documentation branch creation: cf8e1a8c1586fa98bfc1a22739fb8766e8083a4c.
