TFAI-MVP-REV-CHATGPT-018
1. Independent delta design review record
Field	Value
Record ID	TFAI-MVP-REV-CHATGPT-018
Review date	2026-11-30, America/Toronto
Repository	walter-luo/taxfinanceai
Branch	dev/sprint-04
Pull request	PR #10
Commit reviewed	af6e077b46801234d2df5efc9a2e99ec401ed2df
Design	Architecture H-2, revision 3
Previous review	TFAI-MVP-REV-CHATGPT-017
Governing decisions	TFAI-DEC-MVP-DEV-06F, D-01–D-15
Review stage	Pre-implementation delta design review
Verdict	REQUEST_CHANGES
Product Owner acceptance	NOT ACCEPTED
Implementation and testing	NOT EXECUTED

2. Executive assessment
Revision 3 represents a substantial architectural improvement over revision 2. Moving Google Drive verification from the Cloudflare Worker to an Owner-operated deterministic CLI is a sound architectural direction.

The revised architecture reduces runtime credential exposure, improves source provenance, reduces Workers Free resource consumption, and establishes a clearer separation between AI-generated claims and independently verified financial evidence.

However, several design contracts remain incomplete, and revision 3 introduces concrete incompatibilities with the Google Drive API.
Delta review results
Closed2

Partially closed7

Open1






10 previous blocking findings submitted for closure.
New blocking findings5

New non-blocking recommendations4



Architectural recommendation: retain H-2 revision 3 as the foundation for revision 4. Neither a return to R2 nor another fundamental architecture change is necessary.

3. Architecture assessment
Proposed H-2 revision 3 trust boundaries. Design assessment only; not an implemented architecture.
The fundamental distinction is correct:
- Claude creates claims.
- The Owner-operated verifier establishes evidence.
- PostgreSQL enforces financial and authorization invariants.
- The Worker provides application and MCP interfaces.
The remaining findings concern whether these boundaries are sufficiently enforceable and whether the specified operations can actually work.

4. Previous blocking findings — delta disposition
Finding	Disposition	Design evidence
H2-B01	PARTIALLY_CLOSED	§§2.2, 3.2
H2-B02	PARTIALLY_CLOSED	§§3.3, 4
H2-B03	CLOSED	§3.2
H2-B04	PARTIALLY_CLOSED	§§2.2, 3.1, 3.2
H2-B05	CLOSED	§5 H-05, §8.1
H2-B07	PARTIALLY_CLOSED	§§5–6
H2-B08	PARTIALLY_CLOSED	§5 H-04, H-06
H2-B09	PARTIALLY_CLOSED	§7.1
H2-B10	PARTIALLY_CLOSED	§§7.2, 9
H2-B11	OPEN	§9

All section references below refer to the pinned H-2 revision 3 design.
H2-B01 — Original-to-copy evidence verification
PARTIALLY_CLOSED
Resolved: §§2.2 and 3.2 now require verification of both file identities, both revisions, complete byte counts, matching SHA-256 hashes, company roots and an atomic database verification receipt.

This addresses the principal evidence substitution defect in revision 2.

Remaining: The specified revision download mechanism has an unmet Google Drive API prerequisite. Ordinary unpinned binary revisions cannot be assumed downloadable through the specified endpoint.

See H2R3-B01.
H2-B02 — Use-time integrity and failure classification
PARTIALLY_CLOSED
Resolved:
- Explicit evidence lifecycle states.
- Database-transaction integrity checks.
- Persisted integrity exceptions.
- Direct and transitive consumers identified.
- Most transient API errors distinguished from confirmed source changes.
Using verified database text rather than live Drive content for CSV imports is a legitimate architectural solution. I do not require reintroducing Drive access into the Worker.

Remaining:
1. Section 4 classifies a 404 for a previously Owner-owned file as MISSING. Google access failure cannot always establish deletion, even when previous ownership is recorded.
2. The sweep does not specify what happens when folder ancestry changes without a content revision change.
3. Transitive consumers explicitly refuse CHANGED and MISSING, rather than uniformly requiring VERIFIED.
4. A source may remain indefinitely VERIFIED despite repeated unsuccessful sweeps.
The design must distinguish historical byte verification from current custody availability and specify the required freshness or recovery predicate for actions that depend on recoverable evidence.
H2-B03 — Untrusted deferred promotion and S03R-05 preservation
CLOSED
Section 3.2 removes the arbitrary local-file promotion path and establishes a single trusted verification mechanism.

The design preserves the critical S03R-05 requirements:
- Complete byte verification.
- Strict UTF-8 decoding.
- Byte-preserving line endings and BOM handling.
- Database-side hash and length validation.
- Rejection of oversized, Google-native and shortcut objects.
- Separation of PDF extracted text from original evidence.
The original finding is closed at the design level. The implementation must still demonstrate these properties through independent testing.
H2-B04 — Company authorization and Drive authorization
PARTIALLY_CLOSED
Owner-registered company roots and the separation of AI claims from verified records are appropriate.

However, revision 3 does not fully define how registered roots remain mutually exclusive across companies, how root changes affect previous receipts, or how the verifier validates ancestry after reading the bytes.

The new root registry introduces an additional tenant-isolation requirement. See H2R3-B03.
H2-B05 — Credential lifecycle and browser approval
CLOSED
The principal revision 2 weaknesses are addressed:
- No runtime Drive grant or refresh token.
- Owner-confirmed first identity binding.
- Stable Google subject-based identity.
- Server-side revocable web sessions.
- OAuth state, nonce and PKCE.
- Session-bound CSRF and same-origin checks.
- Secure host-only session cookies.
- Escaping, CSP and no-store.
- Database authorization and exact-version approval checks.
The local CLI credential file remains sensitive and requires normal operating-system secret protection. This is recorded as non-blocking implementation advice.
H2-B07 — Deployment binding, rollback and real-data authorization
PARTIALLY_CLOSED
Moving instance and schema compatibility checks to the database action boundary is correct. The maintenance fence and epoch invalidation are also improvements.

Two remaining weaknesses prevent closure.

Rollback: Listing transactions after a backup branch point does not preserve those transactions. The abandoned branch must remain available until later financial writes and authorization changes are reconciled. Epoch invalidation must also prevent reuse of pre-rollback grants, even if the restored database contains an earlier epoch value.

Real-data authorization: Section 6 validates a governance document hash and a release-record assertion of no open findings. File existence and hash equality do not independently establish that every D-15 predicate has been satisfied.

The latter is expanded in H2R3-B05.
H2-B08 — Atomic DCR limits and free-tier operation
PARTIALLY_CLOSED
The PostgreSQL-based reservation resolves the original KV concurrency defect. Removing Drive downloads and hashing from the Worker also substantially improves the resource budget.

Remaining design issues:
- The daily counter requires an atomic initialization path when no row exists for the current UTC day.
- An instance rollback must not reset consumed daily registration reservations.
- An uncertain reservation result must never authorize an unreserved registration.
- Section 11 should include deployed free-tier resource measurements and failure tests.
The design is close to closure. A separate rate-limiting service is unnecessary.
H2-B09 — Database restoration and evidence recoverability
PARTIALLY_CLOSED
Section 7.1 correctly separates database archive integrity from evidence recoverability and preserves the REV-012 controls in principle.

D-13 and D-15 establish the previously missing independent backup requirement.

However, the restore sweep described in §4 is primarily a metadata inspection. Section 7.1 does not specify a complete byte-level recovery process using the Owner's independent backup.

Consequently, the restored database could remain valid while its recorded evidence cannot be recovered or rebound to restored Drive objects.

See H2R3-B04.
H2-B10 — Export completion and R2 removal
PARTIALLY_CLOSED
The destination readback, matching hash and size, explicit export completion states and idempotent resume requirements are appropriate.

The R2 removal trace in §9 is materially improved, including quarantine rather than unconditional deletion of existing blob records.

Remaining blockers:
- The proposed export operation cannot execute using the specified read-only OAuth scope.
- files.copy does not provide the historical-revision selection assumed by §7.2.
- A full export cannot silently omit non-verified sources relevant to retained financial records.
- The expected export inventory must remain fixed throughout retries and completion.
See H2R3-B02.
H2-B11 — Google access compliance and bill-free operation
OPEN
Revision 3 removes the direct AI-triggered Drive access path from the TaxFinanceAI runtime. That is a meaningful improvement.

However, §9 explicitly leaves the applicability of Google's Workspace AI Tools Addendum unresolved. D-14 requires a compliant real-data design rather than a time-limited synthetic trial.

Google's November 24, 2026 Addendum defines access tools broadly and imposes conditions on AI-driven access and retention after disconnection. Moving execution outside the Worker does not, by itself, establish that the entire workflow is outside those conditions. 

workspace.google.com+1

Required change:

Document the compliance boundary for each of these paths:
Access path	Required determination
Claude Drive connector	Applicable provider terms and Google MCP requirements
Owner-run deterministic CLI	Applicable Google API and user-data policies
PostgreSQL financial records	Permitted durable retention
Independent backup	Permitted retention and recovery
Connector disconnection	Required data lifecycle and isolation

The resolution should distinguish independently acquired accounting records from AI-accessed data.

This is an unresolved compliance question, not a determination that the proposed architecture violates Google's terms.

Primary sources: Workspace AI Tools Addendum and Google Workspace API usage tiers.

5. Previous non-blocking findings
Finding	Disposition	Reason
H2-N01	ADDRESSED	Batch confirmation, batch_id, pair verification and orphan reporting in §3.1.
H2-N02	ADDRESSED IN DESIGN	Separate lock metadata, sweep coverage and oldest verification time in §§2.3 and 4. Actual lock enforcement remains to be specified.
H2-N03	ADDRESSED IN DESIGN	Worker release, catalogue digest, fresh-conversation procedure and retired-tool refusal in §5 H-07. Execution evidence remains pending.


6. New blocking findings introduced by revision 3
H2R3-B01 — Exact-revision download requires a prerequisite unavailable to the read-only verifier
BLOCKING
Financial data integrity · §§3.0, 3.2
Evidence

Revision 3 specifies:
- OAuth scope drive.readonly.
- Download of both exact revisions through revisions.get?alt=media.
- No separate revision-pinning operation.
Google documents that downloading binary-file revisions through this mechanism requires those revisions to be marked Keep Forever. 

developers.google.com+1

Failure scenario

An Owner uploads a normal bank statement to Inbox. Claude creates a processed copy. Both files are valid, but their revisions have not been pinned.

The verifier cannot complete its specified download path. A legitimate source is rejected or the implementation introduces an undocumented workaround.

This affects the fundamental evidence ingestion mechanism.

Required change

Choose and specify a supported revision-binding protocol. The preferred minimal-change approach is:
1. Read current metadata and authorized ancestry.
2. Download current binary content using the supported files.get?alt=media path.
3. Compute SHA-256 and complete byte count.
4. Re-read metadata and ancestry.
5. Reject the result if revision identity, size, checksum or authorization-relevant metadata changed.
6. Record the observed revision identity and verification interval.
Apply this independently to both files.

Alternatively, specify a separately authorized revision-pinning workflow or another supported revision-specific download mechanism, with appropriate scope and retention constraints.

The verifier must never claim stronger revision guarantees than the actual API protocol establishes.

Required tests: ordinary unpinned binary file, revision changed during download, partial download, metadata mismatch and checksum mismatch.
H2R3-B02 — Export write operations conflict with the verifier's read-only authority
BLOCKING
Authorization and data integrity · §§2.1, 3.2, 7.2
Evidence

Section 3.2 gives the Owner-run verifier drive.readonly. Section 7.2 instructs the same verifier to create Drive copies using files.copy.

Google's API lists write-capable scopes for files.copy; the specified drive.readonly scope is not supported. The endpoint also has no historical source-revision selector. 

developers.google.com

Failure scenario

An Owner requests a full company export. The database export completes, but the evidence copy operation fails authorization.

Alternatively, the copy operation acts on the current file revision rather than the revision identified by the export manifest.

Destination readback should detect the second case, but the proposed design cannot reliably complete the required export.

Required change

Separate read-only evidence verification from export materialization.

A suitable design would have an explicitly authorized export writer, while the read-only verifier independently validates each destination.

The export contract must bind:
- Company and export ID.
- Fixed database snapshot and complete expected inventory.
- Source revision and expected SHA-256.
- Authorized destination folder and destination file ID.
- Verified destination bytes.
- Explicit treatment of missing, rejected, changed and unrecoverable evidence.
Only a complete matching inventory may enter EXPORT_COMPLETE.

Do not grant general Drive write access to the normal verification command merely to resolve this export defect.
H2R3-B03 — Company-root registration lacks non-overlap and version invariants
BLOCKING
Tenant isolation · §§2.2, 3.2, 4
Evidence

Revision 3 introduces trusted company-specific root registration, but does not define constraints preventing different companies from registering identical or nested roots.

Failure scenario

Company A and Company B are accidentally configured with the same Inbox root, or Company B's root is located beneath Company A's registered root.

A file belonging to Company B can satisfy the ancestry check for Company A. The Owner's Google credential can read both files, so the Google authorization layer does not prevent the cross-tenant registration.

A similar failure can occur when a company root changes while verification is in progress.

Required change

The trusted root registry must enforce:
- Distinct and non-overlapping company roots.
- Distinct Inbox and Processed roots.
- Validation of actual folder type and ancestry.
- Versioned root configuration.
- Root-binding version recorded in the verification receipt.
- Root-binding revalidation before committing VERIFIED.
- An audited disposition for existing receipts following root changes.
- Company-scoped export destination validation.
Revalidate authorization-relevant ancestry after the media read, rather than checking only the content revision.

Root configuration must remain unavailable to ordinary MCP tools.
H2R3-B04 — Restored evidence has no verified rebinding protocol
BLOCKING
Financial data integrity · §§6, 7.1
Evidence

Revision 3 introduces the independent backup requirement and a restore sweep, but the evidence states CHANGED and MISSING are terminal under §3.3.

There is no defined recovery workflow when independent backup restoration creates different Drive file IDs or revision IDs.

Failure scenario

The Owner loses access to the original Google account or permanently loses a Drive file.

The independent backup contains the correct historical bytes. Restoring those bytes into Drive creates a new file identity.

The database still references the old file identity. The sweep reports MISSING, and the affected financial obligations cannot be released despite the existence of recoverable evidence.

An ad hoc update of the old identifiers would compromise evidence lineage.

Required change

Specify a controlled evidence-recovery workflow:
Original verification receipt
Historical identity and expected SHA-256

Independent backup recovery
Recover and hash the exact historical bytes

Authorized replacement custody
Verify new file IDs, roots and revisions

Append-only recovery receipt
Link original evidence to recovered evidence

Re-evaluate release eligibility
Preserve historical evidence and REV-012 obligations

The original verification receipt must remain immutable. Recovery must establish a new custody event rather than silently rewriting historical evidence.

The independent backup and restore drill must demonstrate actual byte recovery, not merely metadata availability.
H2R3-B05 — The new real-data gate does not fully enforce D-15
BLOCKING
Authorization · §6
Evidence

The proposed gate checks a governance record hash, a backup attestation and a release-record indication that no blocking findings remain.

D-15 explicitly requires implementation, independent closure of the relevant blocking findings, and a tested independent backup before real data admission.

Failure scenario

A release contains a valid Owner decision file and its SHA-256, but its release metadata incorrectly claims that all blocking findings are closed.

The proposed command can rely on that assertion without independently binding the actual review dispositions or completed implementation evidence.

The document hash proves document identity, not satisfaction of the admission conditions.

Required change

Define an auditable real-data admission record with mandatory evidence references.
Admission predicate	Required evidence
H-2 implementation complete	Exact implementation commit and deployed release
Independent blocking closure	Pinned independent review records and finding dispositions
Independent backup exists	Backup manifest and Owner attestation
Tested recovery	Restore-drill evidence and result
Deployment verified	Instance UID, contract digest and deployment evidence
Owner authorization	Explicit authorization of the exact admission action

The database gate must require the approved admission record and reject incomplete or mismatched evidence.

The builder must not be able to substitute its own finding-closure assertion for an independent review disposition.

This implements the existing D-15 decision; it does not introduce a synthetic trial phase or another business approval policy.

7. New non-blocking recommendations
ID	Section	Recommendation
H2R3-N01	§3.2	Protect local OAuth credentials through OS credential storage or restrictive filesystem permissions. Exclude credentials and document bytes from logs, crash reports and diagnostics.
H2R3-N02	§3.2	Record verifier version, release digest, receipt schema version and execution identifier. This improves reproducibility and incident analysis.
H2R3-N03	§§3.2, 11	Define deterministic supported document types and test the 20 MiB boundary against Neon storage, serialization and resource consumption. Include PDF parser failure handling.
H2R3-N04	§11	Add fault-injection tests for interruption after media download, uncertain database commit, credential expiry during verification and duplicate receipt submission.

These recommendations do not require new infrastructure or architectural components.

8. Required revision 4 scope
I recommend a focused correction cycle rather than another comprehensive H-2 redesign.
Work package	Required correction	Findings
H2R4-01	Supported revision-bound byte verification	B01, H2R3-B01
H2R4-02	Integrity freshness, failure classification and root enforcement	B02, B04, H2R3-B03
H2R4-03	Rollback preservation, epoch and DCR lifecycle	B07, B08
H2R4-04	Independent recovery and append-only custody rebinding	B09, H2R3-B04
H2R4-05	Export authorization and fixed-inventory completion	B10, H2R3-B02
H2R4-06	Google access and retention compliance determination	B11
H2R4-07	Enforceable D-15 real-data admission	H2R3-B05

No additional architecture research is required for the findings already closed, unless revision 4 changes the corresponding controls.
9. Review evidence and limitations
The following four repository documents were retrieved at the exact requested commit:
Evidence	GitHub link
Previous independent review	TFAI-MVP-REV-CHATGPT-017
H-2 revision 3	Drive Custody and Hardening Design
Owner decisions D-01–D-15	TFAI-DEC-MVP-DEV-06F
Delta review request	TFAI-MVP-REV-REQ-H2R3

The commit was independently resolved through GitHub. The Google Drive API incompatibilities were independently checked against current official Google documentation.

Review limitations and reviewer decisions:
- This is a static delta design review, not an implementation review.
- The four reference repositories were not independently re-inspected during this delta cycle. Their previous review evidence in REV-017 was carried forward under D-11.
- No connector capability retesting, live Google OAuth execution, deployment, backup restoration or runtime testing was performed.
- Google policy applicability remains unresolved; this review is not a legal opinion.
- The correction mechanisms proposed above are reviewer recommendations, not approved design decisions.
- No repository, branch, pull request, issue or governance record was modified.
10. Final disposition
Gate	Status
H-2 architectural direction	SOUND
H-2 revision 3 design review	REQUEST_CHANGES
Implementation authorization	NOT GRANTED BY THIS REVIEW
Independent implementation verification	NOT EXECUTED
Real-data admission	BLOCKED
Deployment approval	NOT GRANTED
Product Owner acceptance	NOT ACCEPTED
Repository modifications	NONE

Conclusion: H-2 revision 3 should be retained and corrected incrementally. The Owner-run verifier architecture is preferable to the revision 2 Worker-based Drive integration. The principal remaining task is to make its verification, authorization, recovery, export and real-data admission contracts executable and enforceable.

End of record — TFAI-MVP-REV-CHATGPT-018.