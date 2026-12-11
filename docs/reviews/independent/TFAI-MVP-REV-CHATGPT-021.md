<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298370050 ; author: walter-luo ; created: 2026-12-01T02:13:03Z ; body sha256: adf8e2f9da2febb491e145c3018663128b604f32c617ced2f534fbde7c8e7f88. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-021

# Independent blocking-only delta design review — H-2 revision 6

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-021 |
| Review date | 2026-11-30, America/Toronto |
| Repository / branch | walter-luo/taxfinanceai / dev/sprint-04 |
| PR | #10 |
| Commit reviewed | 25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397 |
| Baseline | REV-020, H-2 revision 5 |
| Governing decisions | TFAI-DEC-MVP-DEV-06F, D-01–D-16 |
| Stage | Independent pre-implementation blocking-only delta design review |
| Verdict | **APPROVE** |
| Implementation / tests / acceptance | NOT EXECUTED / NOT EXECUTED / NOT ACCEPTED |

## 1. Executive disposition

Revision 6 addresses the residual corrections in REV-020 §3 and the new export-writer bootstrap finding in §4. The revised normative specification supplies the previously missing tenant-boundary, rollback, export, compliance and admission contracts.

**All eight findings submitted for closure are CLOSED at the design level. No previously closed finding is reopened. No new blocking defect introduced by revision 6 was identified in this scoped static review.**

The design is suitable to advance to implementation, subject to the existing Product Owner authorization and engineering controls. This is an independent design verdict, not implementation approval, test evidence, release acceptance, permission to admit real data, or authorization to deploy.

## 2. Finding-by-finding disposition

All section references are to the [exact H-2 revision 6 specification](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md).

| Finding | Disposition | Independent reason and evidence |
|---|---|---|
| H2-B04 | CLOSED | §2.2 now defines the complete live chain to the Owner's My Drive root, including ancestors above the claimed root, and requires exactly one current registered root of the correct company and role. Registration checks live overlap in both directions under one advisory lock; M1/M2 and commit checks bind the observations to current registry versions. Shared-drive and multi-parent items are refused. This resolves the moved-root and concurrent-registration cases in REV-020 §3.1. |
| H2-B07 | CLOSED | §9 H-02 explicitly inventories both company-scoped changes and instance-level authorization/security/configuration changes from the abandoned branch. Both branches remain fenced during rollback; affected companies stay quarantined; any unreconciled instance-level item retains the instance-wide maintenance fence. Current effective authorization, including revocations, is restored before reopening. Epoch, old-deployment rejection and abandoned-branch retention remain mandatory. This resolves REV-020 §3.2. |
| H2-B10 | CLOSED | §§8.2–8.3 define the frozen database and evidence inventory, immutable export destination, exact source-to-destination entry mapping, independent byte readback of the recorded destination ID, direct parent and complete-chain validation, readback ordering relative to upload, and unified completion manifest. Finalization reconciles the frozen inventory against current matching readback receipts. Custody transfer requires EVIDENCE_PACKAGE_COMPLETE, never a report-only disposition. §8.1 resolves the remaining writer-access prerequisite. |
| H2-B11 | CLOSED | The compliance decision input adds the relevant published OAuth verification exceptions and Personal mode (F9), preserves the distinction between verification and restricted-data security assessment, and requires confirmation of the actual OAuth configuration and no-billing status. §11.2 requires path-specific Owner determination, treats uncertainty as UNRESOLVED, and refuses affected operations on reopen before further access or evidence entry; §11.3 gates admission. Closure concerns the adequacy of the design and decision input, not a determination that any actual configuration is legally or contractually permitted. |
| H2R3-B03 | CLOSED | §2.2 addresses the full remaining root-registry invariant: serialized registration, both-direction live overlap checks, unique current roots, complete chain, exactly one authorized root, versioned receipts, and registry revalidation at commit. The design correctly limits its assertion to the observed M1–M2 interval rather than claiming external Drive atomicity. |
| H2R3-B05 | CLOSED | §§4.2 and 11.3 specify an Owner-approved required-record and required-finding trust anchor, exact pinned legacy records or D-16 request/record linkage, fetched record identity and body integrity, explicit Owner provenance confirmation, missing/duplicate/conflicting-record rejection, successor-change validation, and a typed authorization bound to the evidence-bundle hash. The admission transaction rechecks current evidence versions, instance, epoch, release and compliance state. §4.2 includes the pre-admission evidence-commit gate with a dedicated synthetic recovery-drill exception. These resolve the residual trust and transactional requirements in REV-020 §3.5. |
| H2R4-B04 | CLOSED | §§11.2–11.3 explicitly bind the compliance decision to enabled paths and live configuration. Reopening disables affected paths, with start and commit checks for Operator commands and an Owner-confirmed external Claude connector disconnection procedure. Missing, prohibited, unresolved, mismatched or reopened decisions cannot authorize real-data admission. Finalized accounting records are not automatically deleted. |
| H2R5-B01 | CLOSED | §8.1 replaces the pre-existing-parent assumption with controlled creation of the stable EXPORTS root by the export writer itself, then independent registration by the read-only verifier. The writer checks its own access before each export, refuses missing or revoked permission, and never reads Inbox or Processed. This resolves the drive.file parent authorization prerequisite without widening the verifier or writer scope. |

Totals: **CLOSED 8; PARTIALLY_CLOSED 0; OPEN 0.**

## 3. Previously closed findings — regression assessment

| Previously closed finding(s) | Revision 6 assessment |
|---|---|
| H2-B01, H2R3-B01 | NOT REOPENED — §4.2 retains the supported current-content read, both original and copy byte hashes, observed revision intervals and fail-closed comparison. |
| H2-B02, H2R4-B02 | NOT REOPENED — §§3, 5–7 retain immutable historical verification, active custody binding, observation history and recoverability predicates. |
| H2-B03 | NOT REOPENED — §4.2 retains strict UTF-8 and S03R-05 database hash/text checks. |
| H2-B05 | NOT REOPENED — §9 H-05 and §13 preserve first-binding authority, stable subject, revocable sessions, CSRF and exact approval binding. |
| H2-B08 | NOT REOPENED — §9 preserves atomic daily DCR reservation, conservative rollback handling and failure/measurement requirements. |
| H2-B09, H2R3-B04 | NOT REOPENED — §§6–7, 10 preserve restore inventory, obligation byte verification, immutable recovery history and independent backup coverage. |
| H2R3-B02, H2R4-B03 | NOT REOPENED — §8 preserves separate scoped writer, independent readback, stable company root and immutable per-export destination. |
| H2R4-B01 | NOT REOPENED — §11.1 retains a fenced synthetic recovery drill before admission, without requiring a real source or introducing a synthetic business trial. |

H2-B06 remains an Owner risk acceptance under D-12, not an independently closed finding. No worsening identified in §13. No new determination about that accepted risk is made.

## 4. New blocking findings

**NONE.**

Within the requested blocking-only delta scope, no additional blocker introduced by revision 6 is established. Do not initiate another design correction cycle merely to elaborate already adequate design requirements.

## 5. Limited non-blocking implementation advice

Only the following clarification points are retained to prevent likely implementation mistakes. They do not condition design closure or require another independent design review.

- **H2R6-N01 — OAuth configuration (§1 and §4.2).** §1 still labels installed-app OAuth as Testing status, whereas §4.2 permits either Personal or External/Testing. Treat the Owner-selected and compliance-approved mode in §4.2 as authoritative. Keep development/testing separate from the actual deployment configuration in accordance with Google's OAuth policy. Ensure actual account, project, client and scopes match the approved configuration; never infer compliance from the mode alone.
- **H2R6-N02 — Export receipt validity (§§8.2–8.3).** Implement "current readback receipt" as an explicit binding to the exact entry, destination ID, upload generation, destination binding and applicable current root version; invalidate it on a replacement upload or observed destination/root change. Revalidate authorization at finalization and custody transfer. Test a move or replacement between readback and finalization. This implements the already specified current matching readback invariant, not a new architecture requirement.
- **H2R6-N03 — Admission and path enforcement (§§4.2, 11.2–11.3).** Test the negative cases as well as successful admission: a missing required record/finding, wrong PR or request linkage, conflicting disposition, unreviewed functional change, stale evidence bundle after a compliance reopen, and ordinary evidence entry while synthetic. Keep RECOVERY_DRILL isolated and synthetic-only; distinguish pre-D-16 file parsing from post-D-16 comment-header parsing. Implement the required-review list as Owner-approved configuration, not a builder-controlled exemption mechanism. Test compliance refusal for bootstrap/recovery as well as routine verification, sweep and export.

REV-020's non-blocking recommendations are substantially incorporated in §§3, 4.2, 15 and the updated D-16 protocol. Test execution and detailed implementation choices remain subsequent-stage work.

## 6. Evidence and review limitations

Read at the pinned commit:

- [REV-020 independent record](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-020.md)
- [H-2 revision 6 normative specification](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md)
- [H-2 compliance decision input](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/docs/design/TFAI_H2_Compliance_Decision_Input.md)
- [DEV-06F, D-01–D-16](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/governance/decisions/TFAI-DEC-MVP-DEV-06F.md)
- [D-16 exchange protocol](https://github.com/walter-luo/taxfinanceai/blob/25f6473ffcd0c4c99a9e02e3fa04c4ed717e1397/docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md)
- PR [REV-020 response](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298262980) and [REV-021 request](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298263455).

Resolved the full target SHA independently through GitHub. Cross-checked the specific revised OAuth facts against Google's official [Manage App Audience](https://support.google.com/cloud/answer/15549945?hl=en), [When is verification not needed](https://support.google.com/cloud/answer/13464323?hl=en), and [Choose Google Drive API scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) documentation. These substantiate the Personal mode and scoped-access distinctions; they do not settle applicability to the actual deployment. Other compliance facts are carried forward from the decision input and earlier review scope. No actual Google account, Cloud project, billing configuration or contract applicability was verified.

This is a design-only delta review. Earlier reference-repository evidence is carried forward under D-11; the four reference repositories were not independently re-audited. No connector retests, live OAuth, implementation tests, backup/restore drills, rollback drills or free-tier measurements were executed. The required-review trust anchor and runtime authorization controls are reviewed as proposed specifications, not implemented mechanisms. The reviewer makes no legal determination and does not approve any actual Owner compliance decision.

## 7. Final disposition and next gate

| Gate | Status |
|---|---|
| H-2 revision 6 independent design review | APPROVE |
| REV-020 remaining design blockers | CLOSED (8/8) |
| New blocking findings | NONE IDENTIFIED |
| Implementation | NOT EXECUTED |
| Independent implementation verification | NOT EXECUTED |
| Owner acceptance | NOT ACCEPTED |
| Real-data admission | NOT AUTHORIZED BY THIS RECORD |
| Deployment / merge | NOT AUTHORIZED BY THIS RECORD |

**Recommendation:** proceed to the separately authorized implementation stage using revision 6 as the reviewed design baseline. Preserve the existing requirement/design/code/test/acceptance traceability, D-01 no-card constraints, D-12 exception and D-15 real-data admission sequencing. The next independent review should examine the implementation and test evidence against this design rather than repeat the closed design review.

No repository mutation is performed by this review other than submission of the single requested PR conversation comment under D-16.

End of record — TFAI-MVP-REV-CHATGPT-021.