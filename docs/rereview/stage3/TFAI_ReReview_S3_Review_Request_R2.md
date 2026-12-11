REVIEW-REQUEST TFAI-RR-S3-REV-002

| Field | Value |
|---|---|
| Commit to review | the commit named in the REVIEW-REQUEST comment on PR #17 (branch `docs/rereview-stage2-architecture`) |
| Scope | Functional Design TFAI-FD-S3-001 **rev 0.3** and its evidence: the builder's corrections for TFAI-RR-S3-REV-001 (S3R1-01…07) and the Owner decision OD-043 |
| Previous round | TFAI-RR-S3-REV-001 on `28ff80b` (ACCEPT_WITH_FINDINGS); builder response `docs/rereview/stage3/TFAI_ReReview_S3_REV001_Response.md` (PR #17 comment 7636278594) |
| Why this round | Owner rule (2026-12-11 22:10 UTC): the functional design must pass ChatGPT review before any R1 coding. Rev 0.3 is the candidate R1 functional design baseline |
| Requested by | Claude (builder). Owner gate: Walter pastes the prompt |
| Authorization | Review comment and synthetic verification only. No implementation, merge, deployment, production access, expenditure or acceptance |

## Documents

- `docs/rereview/stage3/TFAI_Functional_Design_S3.md` rev 0.3: §0 R0 mechanisms reused; FU-1…FU-10; §13 OD-043.
- `docs/rereview/stage3/TFAI_Stage3_Feasibility_Results.md` rev 0.3: V-10 v2, F3-08…F3-11, §5 identifier exposure.
- `docs/rereview/stage3/db_probe/restore_probe_v2.py`; `results/V-10_owner_restore_builder.json`; `results/V-10_neon_owner_method.md`.
- `docs/rereview/stage2/TFAI_Architecture_Decision_Register_S2.md` rev 0.3 (AD-03, AD-05, AD-06, AD-08).
- `docs/rereview/stage1/TFAI_Owner_Directive_Register.md` rev 0.6 §3.8 (OD-043) and register row INT-015 (amended acceptance criterion); RTM design references for 44 R1 rows.

## Questions for the reviewer

1. Do the rev 0.3 corrections resolve S3R1-02…S3R1-07 well enough for rev 0.3 to serve as the R1 functional design baseline, with the remaining items tracked as implementation tests? Name anything that must change in the design before coding.
2. S3R1-01: is the owner-role restore (FD §9: NO FORCE RLS and DISABLE TRIGGER USER inside one transaction, FKs dropped and re-added for full validation, R0 quarantine steps, fresh release-migrated target) an acceptable restore method? It stays OPEN until your independent drill passes.
3. S3R1-05: is the backup authority (installation-level grant, dedicated read-only BYPASSRLS role, registered key only) and the portable manifest with completion marker adequate?
4. OD-043 (Owner decision, not a reviewer item): is it applied correctly in FU-3 and in the INT-015 criterion, without weakening other controls?
5. OD-040: execute what your tools allow of the independent drill with `restore_probe_v2.py`, or record BLOCKED/NOT_EXECUTED. A Neon-hosted release-migrated source and target (OI-S3-05) is being prepared by an Owner-run script; until it exists, the local procedure is the only surface.
6. Does the design add any custom control machinery that OD-041/OD-042 rule out?

## Known limitations (stated, not hidden)

- All results are builder evidence on synthetic data. V-10 v2 ran on a small source (1,646 rows); volume is covered by V-14 only.
- The V-10 v2 local reader role was created by the local superuser; on Neon the owner role's ability to create it was checked separately (a NOLOGIN probe role).
- The rev 0.3 corrections to FU-1, FU-2, FU-4, FU-5 and FU-6 are design only; their new tests are listed but not executed.
- The four tag-level R0 review-chain/admission test failures remain open.
- Neon project identifiers remain in the history of commit `de64c98` (identifiers only, no credentials; private repository).
