# Governing source document intake — Claude review

Status: BLOCKED_MISSING_SOURCE. The following digests are transcribed from pinned `docs/TFAI_FSD_MVP_0.2_Candidate.md` line 9; they are expected values, not newly verified originals. No original BRS or architecture source file is included in this record.

| Source | Expected SHA-256 |
|---|---|
| BRS Review-08 | `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` |
| CR-MVP-001 0.2 | `f60e2a287962b52499e204ae366eea35a27548e90b988c1ebe8c501ee7f4f95b` |
| BRS-MVP 0.2 | `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce` |
| Architecture-MVP 0.2 | `b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876` |
| Disposition 0.2 | `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` |
| AT register 0.2 | `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` |
| MVP tests 0.2 | `17c2f793f4f7caa2fc51eaf36b6a908496f96fd8157e931b5c3132dace923bc9` |

## Intake and handoff
Obtain original bytes and approval records from the Product Owner's source location. Verify each digest, independently screen for secrets/private client data and private workspace identifiers. Store approved originals in docs/baseline/ on a documentation-only branch; preserve source versions. Record any mismatch, missing approval or necessary sanitization as a blocker; do not silently edit authoritative files. Do not treat the FSD/RTM/TEST candidate as the approved BRS/architecture. Claude is to independently audit ChatGPT-authored business requirements and architecture against the approved scope, authority matrix, risk/acceptance requirements, and traceability. Report findings, requirement references and proposed corrections; do not approve on behalf of Owner, revise source baselines, change product code, run CI, merge or deploy. Review results go to GitHub as a separate review report. CP-02 code-review results remain separate.
