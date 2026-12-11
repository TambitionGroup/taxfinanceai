<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298223583 ; author: walter-luo ; created: 2026-12-01T02:05:28Z ; body sha256: 74fe90059b3d9d0b5c611cfa3844fe844dae3c778678e05e4fb9ab7c158a7e72. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-020

# Independent delta design review — H-2 revision 5

| Field | Value |
|---|---|
| Record | TFAI-MVP-REV-CHATGPT-020 |
| Date | 2026-11-30, America/Toronto |
| Repository / branch | walter-luo/taxfinanceai / dev/sprint-04 |
| PR | #10 |
| Commit reviewed | a51a1f4ee4175f439855702baf04193ec80fc085 |
| Baseline | REV-019, REV-017/018 for history |
| Authority | DEV-06F D-01–D-16, fixed |
| Verdict | **REQUEST_CHANGES** |
| Review stage | Independent pre-implementation delta design review |
| Implementation / tests / acceptance | NOT EXECUTED / NOT EXECUTED / NOT ACCEPTED |

## 1. Summary

The consolidated specification is a significant improvement. It resolves the circular recovery drill, immutable historical byte verification versus current custody, active recovery bindings, and the per-export versus stable-root conflict. Retain the architecture. The remaining corrections are narrow authorization, tenant-boundary and operational-contract issues. Do not redesign the system or introduce a business trial.

Of the 13 findings submitted for closure: **6 CLOSED, 7 PARTIALLY_CLOSED, 0 OPEN**. One new blocking finding and three non-blocking recommendations are recorded. Earlier closed findings are not reopened.

## 2. Delta dispositions

References below are to the [exact revision 5 specification](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md). Closure means design closure only.

| Finding | Disposition | Evidence and reason |
|---|---|---|
| H2-B02 | CLOSED | §§3, 5–7 separate immutable verified historical bytes from current custody, distinguish ambiguous access failures, require fresh AVAILABLE custody for consequential consumers, and use active recovery bindings. The former MISSING/CHANGED integrity-state contradiction is removed. |
| H2-B04 | PARTIALLY_CLOSED | §2.2 serializes registrations and checks root versions and ancestry. However, the stated file-to-claimed-root chain stops at the claimed root, so it cannot detect that the claimed root itself was subsequently moved beneath a different registered root. The claimed conclusion that such a move fails the chain rule does not follow from its definition. See §3.1 below. |
| H2-B07 | PARTIALLY_CLOSED | §9 H-02 fences both branches, retains the abandoned branch and quarantines affected companies until reconciliation. This resolves the prior ordinary company-write rollback defect. The affected-company calculation is not defined for instance-wide identity, grant, configuration or authorization changes without a company ID; restoring a revoked principal may therefore expose an allegedly unaffected company. See §3.2. |
| H2-B09 | CLOSED | §§6, 7, 10, 11.1 separate archive integrity from evidence recovery, preserve REV-012 controls, require complete restore inventory and byte verification of obligation sources, and provide a feasible independent-backup drill and tracked subsequent coverage. |
| H2-B10 | PARTIALLY_CLOSED | §8 now freezes the database package and inventory in one snapshot, distinguishes report and package completeness and requires the latter for custody transfer. However, it still lacks an explicit destination-file-to-manifest binding and root authorization at independent readback/completion. The new stable root also requires a usable writer grant (H2R5-B01). See §3.3. |
| H2-B11 | PARTIALLY_CLOSED | §§1, 11.2–11.3 and the compliance input document provide a materially improved factual basis and a mandatory admission predicate. The factual basis omits published OAuth verification exceptions and the single-user Personal mode; the post-admission reopen control blocks imports only rather than all affected access paths. See §3.4. No legal determination is made by the reviewer. |
| H2R3-B03 | PARTIALLY_CLOSED | §2.2 addresses serialized registration, unique roots, and version checking. The live non-overlap invariant still needs a complete ancestor chain above the claimed root. Same residual as H2-B04, not an additional new finding. |
| H2R3-B04 | CLOSED | §§3, 6–7 make original receipts immutable, use append-only recovered custody bindings, refresh confirmation on recovery and make later sweeps follow the active binding. |
| H2R3-B05 | PARTIALLY_CLOSED | §11.3 fetches review records directly, supports pre-D-16 pinned files and post-D-16 comments, builds a complete finding inventory, and binds the evidence bundle to typed Owner authorization. The independent record source and immutable expected record set still need a defined trust anchor and final transactional revalidation; checking only record ID, reviewed commit and supplied hash does not authenticate the independent disposition or prove the inventory is complete. See §3.5. |
| H2R4-B01 | CLOSED | §§10–11.1 use representative synthetic evidence in a fenced RECOVERY_DRILL company, bind the recovery drill to the backup manifest, procedure, instance and release, and permit no real source before admission. This is technical acceptance testing, not a synthetic business trial. |
| H2R4-B02 | CLOSED | §§3, 5–7, 10 provide a consistent active-binding model, historical integrity remains VERIFIED after a successful recovery, and the restore sweep checks the complete inventory and hashes obligation evidence. |
| H2R4-B03 | CLOSED | §8 establishes one stable company EXPORTS boundary plus immutable per-export destinations and fixed retry identity. The original conflicting current-root lifecycle is resolved. The separate writer's access prerequisite is H2R5-B01. |
| H2R4-B04 | PARTIALLY_CLOSED | §11.3 now explicitly refuses missing, unresolved, prohibited and mismatched compliance decisions at admission. However, the required post-admission path disablement on material change/revocation is not satisfied by disabling imports alone (§11.2). See §3.4. |

## 3. Residual corrections — existing findings only

### 3.1 H2-B04 / H2R3-B03: enforce the complete live root chain

§2.2 defines the chain as extending from the file to its claimed root. Consider company B's root moved underneath company A's root after registration: verification of B's file stops at B's root and never sees A's root. The reverse direction can also become unsafe if a nested registered boundary is ignored. Registration serialization does not prevent external Google Drive moves.

Define one complete chain from the observed file through its registered root to the trusted Drive top-level boundary, including ancestors above the registered root. Require exactly the intended registered root and no other current registered root in that chain. At registration, validate both ancestor and descendant overlap against the live chains of existing roots under the registration lock. At commit, recheck registry membership and versions using the observed complete chain. Do not imply that a database transaction makes the external Drive observation atomic.

This is a correction to the literal predicate, not a requirement for new infrastructure. The already planned moved-root and concurrent-registration tests must exercise both directions of nesting.

### 3.2 H2-B07: rollback must include instance-wide authorization changes

§9 H-02 now correctly quarantines companies with post-branch-point financial or authorization changes. However, a principal disablement, Google subject reassignment or global configuration change may not be scoped to one company. A restored branch can reinstate that principal or configuration even with old OAuth grants revoked; a new sign-in then obtains access.

Extend the reconciliation inventory to cover instance-level authorization and security configuration changes. If impact cannot be reliably mapped to companies, retain the instance-wide fence until the change is reconciled or its affected scopes are explicitly quarantined. Before reopening any company, enforce current effective authorization. A successful new epoch check is not equivalent to reconciling identity and membership state.

### 3.3 H2-B10: destination readback must prove the exported package

§8 requires matching destination bytes but does not specify the manifest entry's destination file identity or validation of its location at readback and completion. A same-hash file in an unrelated folder is not proof that the expected export package contains that file. This is particularly relevant to interrupted/resumed exports and a destination moved after upload.

Persist a company/export/source/expected hash/size/destination file ID/root version mapping. The independent verifier must inspect the actual destination file in the bound export folder, check ancestry and the active destination binding, and match bytes before marking the entry verified. Finalization must reconcile all required entries against the frozen snapshot and readback receipts. Do not allow stale readback evidence or a report-only disposition to authorize custody transfer. The database package and evidence package should have a single completion manifest; no need for another service.

### 3.4 H2-B11 / H2R4-B04: factual input and ongoing enforcement

The [compliance decision input](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/design/TFAI_H2_Compliance_Decision_Input.md) accurately identifies the Addendum, the 2027-02-01 effective date, the Google rollout and restricted-scope server-data issues. It appropriately reserves the applicability determination to the Owner.

However, the decision input should add the official Google Auth Platform documentation [When is verification not needed](https://support.google.com/cloud/answer/13464323?hl=en) and [Manage App Audience](https://support.google.com/cloud/answer/15549945?hl=en). Google documents verification exceptions for development/testing and limited-audience apps, and a separate Personal mode limited to the creator's Google Account. The latter does not require OAuth verification and is not subject to the seven-day test-user token expiration. Personal mode is selected when a project is created; it is not a publishing-status change available to existing External/Internal projects.

This is directly relevant to the intended single-user installed-app verifier. Do not assume that an OAuth verification exception necessarily settles the separate restricted-data security-assessment obligation, permitted application category, Addendum applicability, or retention rules. Present those distinctions for the Owner. Also verify the actual OAuth configuration and free-tier status before real data; Personal mode is an option to evaluate, not an imposed design choice.

The general policies also require appropriate data handling, disclosure, limited use and security, including where restricted-scope data is transmitted to Neon. See [Drive scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth), [API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), [Workspace user data and developer policy](https://developers.google.com/workspace/workspace-api-user-data-developer-policy), [AI Tools Addendum](https://workspace.google.com/terms/ai-tools/) and [rollout roadmap](https://developers.google.com/workspace/guides/quota-usage-tiers).

Enforcement residual: §11.2 only disables real-data imports on reopen. The verifier, export writer, connector-based acquisition and retained-data access may still be affected even where no import occurs. A revoked/prohibited path must refuse its affected operations before further access, including the Owner-run commands and evidence ingestion, and the Owner must disable the external connector if the system cannot enforce its revocation itself. Unaffected permitted accounting operations may continue under the recorded lifecycle policy. No automatic deletion of finalized records. Do not treat Owner acceptance of uncertainty as provider authorization.

### 3.5 H2R3-B05: trust and atomicity of admission evidence

The fetched independent records are a sound improvement. Complete the contract by defining the authoritative pinned pre-D-16 record list and the expected D-16 request/record relationships for the instance/release. For PR comments, verify the exact repository, PR, comment ID, first-line record ID, requested commit and authorized provenance; distinguish the Owner's permitted unchanged relay from a builder-created summary. D-16's Owner-relay workflow must remain supported; a different GitHub login is not necessarily required. A hash establishes byte identity, not independent authorship. The Owner must verify provenance where the platform does not distinguish the authors.

Reject a missing required record, duplicated/conflicting record identity, or an unreviewed successor change affecting an earlier disposition. The command must reconcile the expected set of findings, not just all findings appearing in whatever subset was fetched. Check the current release, instance, epoch, latest backup/drill evidence and compliance state again when admitting in the database transaction; prevent stale approved bundles from overriding a newly reopened decision. Explicitly enforce the data-class gate at real evidence entry and preserve the technical drill exception only for synthetic evidence. The Owner's authorization remains bound to the complete bundle hash.

## 4. New blocking finding introduced by revision 5

### H2R5-B01 — The stable export root is not necessarily accessible to the scoped export writer

**Class:** authorization / evidence export. **Sections:** §§2.1–2.2, 8.

**Evidence:** Revision 4 had the writer create its own root. Revision 5 introduces a pre-existing stable company EXPORTS root under which the separate drive.file app must create a subfolder. The writer is explicitly said to open nothing else. No initial per-file authorization of that parent folder is specified.

**Failure scenario:** The Owner registers an existing 40-Exports folder with the read-only Operator. The export writer has a separate drive.file grant and has neither created that folder nor obtained app-specific access to it. Knowing its folder ID and having the Owner's general Drive identity are not sufficient to establish the writer app's access. The writer may be unable to create the export subfolder or validate its parent; a workaround using broader access would defeat the design's scope separation.

**Required change:** Specify a one-time authorized bootstrap for the stable EXPORTS root: create that root with the export writer during controlled setup, or explicitly grant the writer app access to the selected existing folder through a supported mechanism such as Google Picker. The read-only verifier independently registers and validates the resulting folder identity and company boundary. Check the writer's actual access before use; fail closed on revocation or missing permission. Preserve the separate read-only verifier and restricted export-only writer. No general drive write scope is required by this correction.

**Primary source:** [Google Drive OAuth scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) describes the per-file scope and files created/opened/shared with the app.

**Acceptance tests:** pre-existing root not granted to writer refuses; authorized root allows creation of its export subfolder; revoked grant refuses; wrong-company root refuses; neither normal verifier nor writer accesses the other company's evidence.

## 5. Earlier closures and non-blocking findings

| Previously closed | Consolidation assessment |
|---|---|
| H2-B01, H2R3-B01 | NOT REOPENED — §4.2 retains both complete byte reads, checksums, observed revision intervals and fail-closed verification. |
| H2-B03 | NOT REOPENED — §4.2 preserves strict UTF-8 and S03R-05 database byte validation. |
| H2-B05 | NOT REOPENED — §9 H-05 and §13 retain Owner first binding, subject identity, server-side sessions, epoch, CSRF, secure cookies and exact approval checks. |
| H2-B08 | NOT REOPENED — §9 H-02/H-04/H-06 retain the atomic UTC cap, conservative rollback, uncertain-result refusal and measurement plan. |
| H2R3-B02 | NOT REOPENED — §8 retains separate writer scope, upload rather than unsupported revision copy, and verifier readback. H2R5-B01 is the new stable-root prerequisite, not a return to the original scope contradiction. |

H2-B06 remains outside the closure scope under D-12. No worsening identified.

| Previous non-blocking advice | Status |
|---|---|
| H2R4-N01 | ADDRESSED IN DESIGN — §§3, 4.2 provider-checksum presence and observed interval, no atomic snapshot claim. |
| H2R4-N02 | ADDRESSED IN DESIGN — §§3, 5 explicit freshness predicate and separate worklist presentation. |
| H2R4-N03 | ADDRESSED IN DESIGN — one consolidated normative document, with history and TEST/RTM update commitment (§§12, 16). |

## 6. New non-blocking advice

- H2R5-N01 (§§4.2, 11.2): restore the explicit OAuth refresh-token expiry and reauthentication runbook detail from revision 3, conditional on the selected OAuth mode; do not confuse Personal mode with External Testing.
- H2R5-N02 (§§3, 6–7): clarify the per-file revision fields in the original binding, initialize an observation for a new binding in the same transaction, and test an observation racing with a newer binding. Observations of superseded bindings must not change active eligibility. Use deterministic observation ordering.
- H2R5-N03 (§15): add regression tests for web session revocation, CSRF and exact approval checks, recovery-drill isolation, and pre-admission evidence entry, carrying forward already closed design controls. The D-16 protocol's reference to old §12.7 should be updated to §11.3 without changing the exchange rules.

## 7. Scope and evidence

Retrieved and reviewed at the exact commit: [revision 5](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md), [compliance input](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/design/TFAI_H2_Compliance_Decision_Input.md), [DEV-06F](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/governance/decisions/TFAI-DEC-MVP-DEV-06F.md), [REV-019](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-019.md), prior REV-017/018 records for history, and [D-16 protocol](https://github.com/walter-luo/taxfinanceai/blob/a51a1f4ee4175f439855702baf04193ec80fc085/docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md). Read PR [response](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298106299) and [request](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298106779). Resolved the target full SHA through GitHub. Consulted the official Google pages linked above for the specific policy and OAuth scope checks. No live Google account or project was inspected. No legal determination made. Earlier reference-repository evidence is carried forward under D-11; the four reference repositories were not independently re-audited in this cycle. No implementation, connector, live OAuth, restore, deployment or runtime testing was performed.

## 8. Final disposition

**REQUEST_CHANGES** for the residual contracts in §3 and the one new scope/bootstrap blocker in §4. Retain the consolidated revision 5 architecture. The six closed findings need no further correction unless their controls change. Recommended next step: a small, explicit correction to the normative specification and acceptance tests, followed by a blocking-only delta review. The recommendations are not Owner-approved decisions. No real-data admission, implementation acceptance, deployment or merge is implied. No repository writes other than this one requested PR comment.

End of record — TFAI-MVP-REV-CHATGPT-020.