<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7298047161 ; author: walter-luo ; created: 2026-12-01T01:55:39Z ; body sha256: 79ba61e0949ae3d4101396d183e84bd5e2cd2c7e35d501bc04c9230a4f82c809. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-019

# Independent delta design review — H-2 revision 4

| Field | Value |
|---|---|
| Record | TFAI-MVP-REV-CHATGPT-019 |
| Date | 2026-11-30, America/Toronto |
| Repository / branch | walter-luo/taxfinanceai / dev/sprint-04 |
| PR | #10 |
| Commit reviewed | 359bd054bf75610a271dae18d1ac0a1a0376f898 |
| Baseline | REV-018; REV-017 for history |
| Authority | DEV-06F D-01–D-16, fixed |
| Verdict | **REQUEST_CHANGES** |
| Stage | Independent pre-implementation design review |
| Implementation / tests / acceptance | NOT EXECUTED / NOT EXECUTED / NOT ACCEPTED |

## 1. Summary

Revision 4 fixes the unsupported revision-download mechanism, establishes meaningful custody freshness, provides a scoped export writer, and materially strengthens rollback, recovery and admission. Retain the Owner-run verifier architecture. No return to R2 or runtime Google Drive access is required.

The remaining blockers are specific contract inconsistencies, not architectural preferences. In particular, the pre-admission restore drill requires a real source that cannot yet lawfully enter the instance; recovered evidence cannot consistently satisfy the new consumer predicates; and the legal determination promised by the design is missing from the actual admission gate.

Of the 13 findings submitted for closure: **4 CLOSED, 9 PARTIALLY_CLOSED, 0 OPEN**. Four new blocking findings are reported below. All four prior non-blocking recommendations are addressed in design.

## 2. Previous findings: independent dispositions

The following evidence refers to the [pinned revision 4 design](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md). Read §12 as the specified overrides of §§2–9; an unmodified predecessor requirement still applies.

| Finding | Disposition | Evidence and reason |
|---|---|---|
| H2-B01 | CLOSED | §§3.2, 12.1 establish complete original/copy reads, equal SHA-256 and size, M1/M2 metadata and ancestry checks, and observed rather than pinned revision claims. The unsupported API prerequisite is removed. Root authorization is separately assessed under B04. |
| H2-B02 | PARTIALLY_CLOSED | §12.2 resolves ambiguous 404 handling, relocation, uniform predicates, and finite freshness. However, §12.4 recovery cannot consistently satisfy those predicates and §7.1 still refers to a superseded MISSING state. See H2R4-B02. |
| H2-B04 | PARTIALLY_CLOSED | §12.2 adds unique roots, non-nesting at registration, versions, and post-read ancestry. The non-overlap check must also hold when roots are moved after registration and when two registrations race. For example, a registered B root moved beneath an A root can satisfy A's ancestry predicate unless the verifier rejects traversal through another company's registered root. Serialize root registration and validate the live full chain against the registry before media read and again before commit; recheck the company/root version in the transaction. |
| H2-B07 | PARTIALLY_CLOSED | §§5 H-01, 12.3 provide binding, retained abandoned branch and monotonic epoch/KV rotation. However, the abandoned-branch reconciliation is a condition of deletion, not of resuming financial writes. A restored branch can reintroduce a revoked membership or lose a posted transaction, then permit new actions before reconciliation. Require reconciliation of financial writes and authorization changes, or continued quarantine of affected scopes, before lifting the relevant fence. Fence both targets and validate the new epoch and old deployment rejection before resuming service. The admission defects below also remain. |
| H2-B08 | CLOSED | §12.3 adds atomic daily upsert, refusal on uncertain reservation, conservative exhaustion after restore and deployed measurements/fault tests. Closure is of the design, not proof of the live budget. The deployment fence in B07 must also cover /register, with UTC rollover and old-deployment denial verified before enabling service. |
| H2-B09 | PARTIALLY_CLOSED | §§7.1, 12.4 add independent byte recovery and immutable custody history. But the drill sequencing is circular and the effective custody/restore contract is incomplete. See H2R4-B01/B02. A database archive and proof of recoverable evidence must remain separate outcomes. |
| H2-B10 | PARTIALLY_CLOSED | §§9, 12.5 remove the old write-scope/API incompatibility, freeze the source inventory and require destination readback. However, the new export-root lifecycle is contradictory (H2R4-B03). Freeze the database package and evidence inventory at the same snapshot; bind each destination ID, company, export ID, root version, expected hash and size to that manifest. A disposition cannot make missing evidence required by retained financial records count as a complete custody transfer. Explicitly distinguish a complete inventory/report from a complete recoverable evidence package. |
| H2-B11 | PARTIALLY_CLOSED | §12.6 provides a useful path-by-path boundary and appropriately assigns legal determination to the Owner. It does not yet present the complete material conditions of the published rules, and §12.7 does not actually check the promised determination. See §3 below and H2R4-B04. No legal conclusion is made by this reviewer. |
| H2R3-B01 | CLOSED | §12.1 replaces revisions.get media download with supported current-content read between matching metadata observations; no Keep Forever write requirement, no claim of immutable pinned revision. |
| H2R3-B02 | CLOSED | §12.5 replaces files.copy with uploads by a separate drive.file writer, with independently verified bytes and destination readback. The original API/scope incompatibility is resolved. Remaining full-export lifecycle and completeness issues are tracked under H2-B10 and H2R4-B03, not counted again here. |
| H2R3-B03 | PARTIALLY_CLOSED | §12.2 resolves static overlap and version races with the stated registry design; it does not enforce non-overlap after external folder moves or serialize concurrent ancestry-dependent registration. See H2-B04. |
| H2R3-B04 | PARTIALLY_CLOSED | §12.4 provides append-only recovery events, matching historical hashes, and immutable original IDs. It does not define how recovered custody is subsequently resolved by sweep, export and release, especially when the source is CHANGED. See H2R4-B02. |
| H2R3-B05 | PARTIALLY_CLOSED | §12.7 substantially improves evidence and Owner authorization. The checks must bind the actual independently reviewed record bytes and all outstanding findings, not only Owner-confirmed disposition strings. Explicitly verify the release/test/deployment evidence, backup manifest and recovery drill linkage. The circular drill and missing compliance predicate are H2R4-B01/B04. |

For H2R3-B05, a SHA-256 and URL supplied alongside a disposition do not alone establish that the disposition appears in the referenced record. The Operator command should obtain the record or an Owner-supplied exact copy, verify its hash, validate the record identity and reviewed commit, and reconcile every required blocker against the independent record. REV-014 through REV-018 predate D-16; permit their pinned repository records as the evidence source rather than demanding nonexistent historical PR comments. REV-019 onward uses the D-16 comment/body-hash contract. Require a complete finding inventory including successor review findings. Bind the tested implementation commit, deployed contract and Owner admission authorization to the exact evidence bundle. This is a residual of REV-018, not a new finding.

## 3. H2-B11: factual basis for the Owner's determination

The review request expressly assigns legal determination to the Owner. I respect that boundary. The required correction is a complete, accurate decision input and enforceable disposition, not a reviewer legal opinion.

The [Workspace AI Tools Addendum](https://workspace.google.com/terms/ai-tools/) (last modified 2026-11-24) defines access tools broadly, distinguishes AI-driven access for the MCP requirement, and addresses authorized-task use, retention after disconnection/revocation, and retention of technical information. The [Google rollout roadmap](https://developers.google.com/workspace/guides/quota-usage-tiers) identifies 2027-02-01 for the Addendum/MCP requirement and 2027-04-01 for billing/quota enforcement. The [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy) and [Workspace user data and developer policy](https://developers.google.com/workspace/workspace-api-user-data-developer-policy) also need to be considered.

The Owner's decision input must identify actual account/project and access path applicability; determine the MCP/CLI requirement for the Claude integration; address metadata/file IDs as well as document content, derived records, exports and backups; and specify retention/disconnection handling compatible with mandatory accounting retention. The deterministic Owner-operated CLI is relevant to the analysis but is not proof of a blanket exemption. The [Drive scopes documentation](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) classifies drive.readonly as restricted and discusses verification/security assessment for server-stored or transmitted restricted data. Identify the applicable personal/internal/testing exception, if any, rather than assuming it; document any no-card implications. Maintain the §9 bill-free stop conditions.

If the Owner determines a path cannot be used consistently with the applicable terms, required retention and D-01, block that path and real-data admission pending a permitted alternative. Do not destroy finalized accounting records automatically. I am not concluding that the present personal-use workflow violates any terms.

## 4. New blocking findings introduced by revision 4

### H2R4-B01 — Circular pre-real-data recovery drill

**Class:** financial data integrity / admission authorization. **Sections:** §§12.4, 12.7; D-13–D-15.

**Failure scenario:** §12.4 requires the restore drill to recover at least one real source's bytes through tfai_source_recover. That command requires an existing verified source and recorded SHA-256. §12.7 requires the resulting RECOVERED receipt before setting data_class=real. D-15 forbids first real-data entry until the gate conditions hold. A newly installed instance has no such source. The gate is either permanently unsatisfiable or the Operator must bypass D-15.

**Required change:** use representative synthetic evidence for the pre-admission end-to-end backup/restore drill, in a fenced test context, and attest the independently controlled backup configuration and actual initial inventory. This is a technical acceptance test, not a synthetic business trial or change to D-14. Bind the drill receipt to the backup manifest, tested recovery procedure, instance/release and expected hashes. Define how subsequent real evidence is included in the independent backup and how coverage is tracked. Do not require importing real data to prove the precondition for importing real data.

**Acceptance tests:** empty/new instance can satisfy the gate after authorized technical recovery testing; missing/failed/mismatched drill refuses admission; no real-source creation before admission.

### H2R4-B02 — Recovery state is incompatible with the revised custody predicates

**Class:** financial data integrity. **Sections:** §§12.2, 12.4, 7.1.

**Failure scenario:** a previously VERIFIED source becomes CHANGED after the original/copy head changes. The backup contains the exact previously verified bytes. Recovery appends a correct receipt and sets custody_state=RECOVERED, but leaves integrity_state=CHANGED. Every consequential consumer still requires integrity_state=VERIFIED, so recovery cannot release the obligation. Even when integrity_state remains VERIFIED, the next sweep is defined against the original pair, not the effective recovered object, and custody_confirmed_at is not explicitly refreshed by recovery. The sweep can undo a valid recovery. §7.1 still marks unreadable revisions MISSING, a state removed by §12.2.

**Required change:** define one effective evidence-resolution contract for source, immutable original receipt, current custody event and recovery receipt. Preserve historical observations and the original IDs; do not rewrite history. Define the allowed recovery transition or equivalent derived eligibility predicate for successfully re-proven historical bytes, with recovery timestamp and root version. The sweep must resolve the active recovered custody, and restore, export, release and other consumers must use the same predicate. Distinguish historical byte identity from current location and accessibility; explicitly supersede the old MISSING logic. During restore require complete coverage of the restored source inventory and byte-level verification of evidence needed for release, not only metadata. Preserve REV-012 obligations and fences.

**Acceptance tests:** loss of original IDs; changed head with successful recovery; recovered copy later disappears or relocates; repeated sweep after recovery; incomplete restore inventory; stale recovery receipt; failed hash match.

### H2R4-B03 — Per-export roots conflict with the single current EXPORTS root

**Class:** tenant isolation / export integrity. **Sections:** §§12.2, 12.5.

**Failure scenario:** export E1 creates its own folder and registers it as the company's current EXPORTS root. A second export E2 creates another folder and registers its own root version. The registry permits only one current root per company/role. E1 becomes non-current or E2 cannot register. An interrupted E1 cannot safely resume or obtain destination readback under the same authorization rules; an implementation might bypass the root check to complete it.

**Required change:** distinguish stable company EXPORTS boundary from per-export destination registrations, or define export-specific immutable root bindings keyed by company and export ID with explicit lifecycle and non-overlap. The writer and verifier must validate the exact destination binding on every write/readback and finalization. The fixed manifest must reference the same database snapshot and export-specific binding across retries; never switch a retry to the newest company's export root. Preserve company-scoped output and offboarding serialization. The writer's drive.file grant must be used only for the explicitly authorized export destination; this scope is per-file and can also cover files intentionally opened/shared with the app, not exclusively files it created (Google Drive scopes documentation above).

**Acceptance tests:** two simultaneous exports for one company; two companies; interrupted E1 followed by E2 then E1 resume; moved or wrong-company destination; duplicate destination or missing manifest item; incomplete package cannot authorize custody transfer.

### H2R4-B04 — Required compliance determination is absent from the admission predicate table

**Class:** authorization. **Sections:** §§12.6, 12.7; D-14/D-15.

**Failure scenario:** §12.6 says the Owner's determination must be recorded before real data as admission evidence. §12.7's mandatory field/check table contains no determination ID, hash, applicability status or permitted-path predicate. Every listed condition can pass while the Owner has not made the required determination, or has determined that a required access path is not permitted.

**Required change:** add an explicit mandatory, Owner-authorized compliance decision to the admission bundle, bound to applicable access paths, account/project configuration, relevant terms/version/effective date and retained-data lifecycle. Require affirmative permitted disposition for each enabled required path; missing, unresolved, prohibited or configuration-mismatched decisions refuse admission. Make material changes/revocation trigger a recorded re-evaluation and disable affected access as appropriate. Do not equate legal risk acceptance with provider permission. The Owner, not the builder or reviewer, makes the applicability determination on the complete factual basis in §3.

**Acceptance tests:** absent decision; negative or unresolved path; wrong configuration/hash; affirmative decision with all other D-15 conditions; material policy or account change.

## 5. Prior non-blocking advice

| Finding | Disposition | Evidence |
|---|---|---|
| H2R3-N01 | ADDRESSED IN DESIGN | §12.8 OS credential store, owner-only fallback, no sensitive logging. |
| H2R3-N02 | ADDRESSED IN DESIGN | §12.8 verifier version, release digest, receipt schema and execution ID. |
| H2R3-N03 | ADDRESSED IN DESIGN | §12.8 explicit file types, boundary tests, PDF extraction failure state. |
| H2R3-N04 | ADDRESSED IN DESIGN | §12.8 interruption, unknown commit, credential expiry and duplicate receipt tests. |

## 6. New non-blocking advice

- H2R4-N01 (§12.1): record whether each provider checksum was present and compared; test unavailable checksum and missing revision metadata; do not describe M1/media/M2 as an atomic Drive snapshot. The observed interval is the correct claim.
- H2R4-N02 (§12.2): express freshness as an explicit database time predicate using the current root version and effective custody receipt. Display historical verification and current recoverability separately. The seven-day default is a design choice, not evidence of live immutability.
- H2R4-N03 (§12.8): consolidate the superseded paragraphs and contradictory terminology into one normative specification before implementation; retain the revision history and update RTM/TEST. This reduces accidental implementation of obsolete paths.

## 7. Evidence, scope and limitations

Read [REV-018](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-018.md), [REV-017](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-017.md) for history, [revision 4 §12](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md), [DEV-06F](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/governance/decisions/TFAI-DEC-MVP-DEV-06F.md), [exchange protocol](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md), [delta request](https://github.com/walter-luo/taxfinanceai/blob/359bd054bf75610a271dae18d1ac0a1a0376f898/docs/reviews/TFAI-MVP-REV-REQ-H2R4_Delta_Review_Request.md), and PR [response](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7297870515) and [request](https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7297870924). The target commit was resolved through GitHub. The review concentrates on §12 and its interaction with the revision-3 baseline read in REV-018; no independent re-audit of unchanged H-1 code or of the four reference repositories was performed. Prior reference evidence is carried forward under D-11. Current official Google sources were consulted for the factual policy and scope issues. No live OAuth, connector, Worker, Neon, backup or restore tests were executed. No legal determination was made. Proposed corrections are not Owner-approved design choices.

## 8. Final disposition

**REQUEST_CHANGES.** Keep H-2 architecture and close the remaining contracts in a focused correction, then independently verify the exact resulting design. The previously closed H2-B03 and H2-B05 are not reopened. No implementation or go-live authorization is issued by this record; no real-data admission or acceptance is implied. No repository mutation is authorized or performed by this review other than submission of this one requested PR conversation comment under D-16.

End of record — TFAI-MVP-REV-CHATGPT-019.