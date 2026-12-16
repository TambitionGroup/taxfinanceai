REVIEW-REQUEST TFAI-RR-S3-REV-003

| Field | Value |
|---|---|
| Commit to review | the commit named in the REVIEW-REQUEST comment on PR #17 (branch `docs/rereview-stage2-architecture`) |
| Scope | Delta of Functional Design TFAI-FD-S3-001 **rev 0.4** against rev 0.3: corrections for TFAI-RR-S3-REV-002 (S3R2-01…04, NFR-006, AD-05) and the new Owner directives OD-044 (PWA interface) and OD-045 (dynamic AI instruction file) |
| Previous round | TFAI-RR-S3-REV-002 on `aa6f9a7` (CHANGES_REQUIRED); builder response `docs/rereview/stage3/TFAI_ReReview_S3_REV002_Response.md` |
| Why this round | Owner rule (2026-12-11 22:10 UTC): the functional design must pass ChatGPT review before any R1 coding |
| Requested by | Claude (builder). Owner gate: Walter pastes the prompt |
| Authorization | Review comment and synthetic verification only. No implementation, merge, deployment, production access, expenditure or acceptance |

## Documents

- `docs/rereview/stage3/TFAI_Functional_Design_S3.md` rev 0.4: §4 (S3R2-01), §7 (S3R2-04), §8 (S3R2-02), §9 (S3R2-03), §14 FU-11 (OD-044), §15 FU-12 (OD-045).
- `docs/rereview/stage3/TFAI_ReReview_S3_REV002_Response.md`.
- `docs/rereview/stage3/db_probe/restore_probe_v3.py`; `results/V-10_owner_restore_builder_v3.json`; `TFAI_Stage3_Feasibility_Results.md` rev 0.4.
- `docs/rereview/stage2/TFAI_Architecture_Decision_Register_S2.md` rev 0.4 (AD-05, AD-06, AD-08, AD-10, AD-13, AD-17, AD-18).
- `docs/rereview/stage1/TFAI_Owner_Directive_Register.md` rev 0.7 §3.9; register rows UI-013, UI-014, UI-015, AI-033, NFR-006; RTM.

## Questions for the reviewer

1. Do the rev 0.4 corrections close S3R2-01…04 at design level, so that rev 0.4 can serve as the R1 functional design baseline with the listed items as implementation tests? Name anything that must still change before coding.
2. S3R2-03: is the transactional sequence restore plus the failed-target rule adequate, and does probe v3 (full target-state comparison, N6/N7, nonzero obligations) answer the evidence gap you named?
3. S3R2-02: are the backup-role privileges and the measured effective grants adequate?
4. OD-044 and OD-045 are Owner directives, not reviewer items: are FU-11 and FU-12 complete and testable, and do they keep the existing controls (Owner Gate, untrusted documents, authorization) intact? In particular: can the instruction file (FU-12) widen authority or open an injection path that the design does not close?
5. OD-040: execute what your tools allow of the independent drill with `restore_probe_v3.py`, or record BLOCKED/NOT_EXECUTED.

## Known limitations (stated, not hidden)

- All results are builder evidence on synthetic data. The R0 release sweep and business-level revalidation/replay were not exercised by the builder.
- The probe writes local files from one read-only transaction; the server-side backup tools are designed, not built.
- FU-11 and FU-12 are design only; V-16 and V-17 are planned. Whether Claude and ChatGPT show MCP server instructions and resources to the model is not yet measured (the tool path is the fallback).
- The four tag-level R0 review-chain/admission test failures remain open; Neon identifiers remain in the history of `de64c98`.
