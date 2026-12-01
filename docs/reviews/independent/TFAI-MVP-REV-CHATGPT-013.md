# **TFAI-MVP-REV-CHATGPT-013**

## **Independent Blocking-Only Delta Review**

| Field                    | Value                                                                                                                        |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------- |
| Repository               | [walter-luo/taxfinanceai](https://github.com/walter-luo/taxfinanceai?utm_source=chatgpt.com)                                 |
| Pull request             | [PR #9](https://github.com/walter-luo/taxfinanceai/pull/9?utm_source=chatgpt.com)                                            |
| Branch                   | `dev/sprint-03` → `main`                                                                                                     |
| Reviewed code commit     | [baf7dfa](https://github.com/walter-luo/taxfinanceai/commit/baf7dfa039ebdf7695ebf5203677842ba583f7a3?utm_source=chatgpt.com) |
| Previous reviewed commit | `b1b36d4`                                                                                                                    |
| Previous review          | TFAI-MVP-REV-CHATGPT-011                                                                                                     |
| Findings under review    | S03R-01 through S03R-07                                                                                                      |
| Reviewer                 | ChatGPT — Independent Reviewer                                                                                               |
| Review scope             | Tenant isolation, financial data integrity, authorization                                                                    |
| Execution mode           | Read-only                                                                                                                    |

### **1. Review baseline and version control**

The requested code commit has been verified against GitHub:

`baf7dfa039ebdf7695ebf5203677842ba583f7a3`

**Version discrepancy:** PR #9 currently points to `25a17b255d6a6424dac459a9fed1efc8dc2c77d5`, rather than `baf7dfa`. The review request also references a subsequent S03R-02 follow-up.

Accordingly, this review assesses the explicitly requested code commit, not the later PR head. The review request document is retrieved from the later commit because it was not available at the requested code commit.

No verdict on subsequent code changes is implied.

### **2. Builder evidence verification**

Evidence run: [20261127T015247Z-d6be27](https://github.com/walter-luo/taxfinanceai/tree/b317340356fe0894beb3d73a671465374e058701/evidence/runs/20261127T015247Z-d6be27?utm_source=chatgpt.com)

Builder tests passed

# **436 / 436**

FULL scope

S03R regression cases

# **34 / 34**

Including parameterized cases

Fresh installation

# **SMOKE_OK**

PostgreSQL 17.12

Evidence classification

# **BUILDER**

Not independent acceptance

The evidence package contains all eleven expected artifacts. The environment record, run-validation record, JUnit results, collection log and execution log agree on the tested commit and total test count. JUnit records zero failures, errors or skips.

The builder-derived requirements test status remains:

| Status       | Count   |
| ------------ | ------- |
| PASS         | 120     |
| PARTIAL      | 10      |
| BLOCKED      | 1       |
| NOT_EXECUTED | 64      |
| **Total**    | **195** |

The passing suite is relevant evidence, but it does not independently demonstrate the absence of untested invariant violations or concurrency defects.

### **3. Independent disposition register**

| Finding | Disposition      | Blocking class                      |
| ------- | ---------------- | ----------------------------------- |
| S03R-01 | PARTIALLY_CLOSED | Financial integrity / authorization |
| S03R-02 | PARTIALLY_CLOSED | Financial integrity                 |
| S03R-03 | CLOSED           | —                                   |
| S03R-04 | CLOSED           | —                                   |
| S03R-05 | CLOSED           | —                                   |
| S03R-06 | PARTIALLY_CLOSED | Financial integrity                 |
| S03R-07 | PARTIALLY_CLOSED | Authorization                       |

Finding closure

3 / 7

Closed: 3

Partially closed: 4

Open: 0

For the following sections, line references refer to these immutable code versions unless otherwise stated:

- **SQL:** [proposals/sql/s03r_corrections.sql](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa039ebdf7695ebf5203677842ba583f7a3/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com)
- **TEST:** [tests/test_s03r_corrections.py](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa039ebdf7695ebf5203677842ba583f7a3/tests/test_s03r_corrections.py?utm_source=chatgpt.com)
- **FSD:** [docs/TFAI_FSD_MVP_0.3_Candidate.md](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa039ebdf7695ebf5203677842ba583f7a3/docs/TFAI_FSD_MVP_0.3_Candidate.md?utm_source=chatgpt.com)

### **4. Detailed findings**

#### **S03R-01 — I-13 commit invariants and authenticated actor binding**

PARTIALLY_CLOSED

**Verified corrections**

| Evidence                                                                                                                                | Assessment                                                                                  |
| --------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| [SQL L6–25](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L6-L25)   | Authenticated actor binding added; direct validity-event insertion revoked.                 |
| [SQL L61–84](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L61-L84) | Reciprocal confirmation, attestation and validity-event linkage substantially strengthened. |
| [SQL L95–98](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L95-L98) | Deferred checks extended to both missing tables.                                            |
| TEST L61–161                                                                                                                            | Six regression functions covering the principal original failure scenarios.                 |

**Remaining blocking defect: incorrect exit from approved state.**

SQL L61–66 checks that a posted proposal has an attestation consuming its confirmation. However, the reverse condition does not require a consumed confirmation and its attestation to leave the proposal in a posted state.

SQL L70–84 checks reciprocal references without enforcing the resulting proposal status.

The existing transition trigger in [`b06_proposals.sql` L822–832](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/b06_proposals.sql?utm_source=chatgpt.com#L822-L832) permits `APPROVED_PENDING_POSTING → PENDING_APPROVAL`.

Consequently, a defective runtime transaction could insert a valid attestation, consume its correct confirmation and move the proposal back to `PENDING_APPROVAL`. The revised deferred predicate would not necessarily reject that combination.

This violates FSD I-06 and I-13. A recorded posting could subsequently enter another approval cycle.

TEST L73–87 covers attestation without consumption, but not correct consumption followed by an incorrect status transition.

**Required correction:** enforce the relationship between consumption and the posted lifecycle, including the exact approved-state exit type. Add the missing negative regression without invalidating legitimate historical confirmations.

#### **S03R-02 — Serialization of validity-changing operations**

PARTIALLY_CLOSED

**Verified corrections**

| Evidence               | Assessment                                           |
| ---------------------- | ---------------------------------------------------- |
| SQL L124–131           | Company-scoped validity lock.                        |
| SQL L144–146, L183–185 | Shared locks before approval and attestation checks. |
| SQL L218–219, L273–274 | Exclusive locks for profile and designation changes. |
| SQL L305–324           | HIGH/CRITICAL exception cascade serialized.          |
| TEST L186–222          | Six forced approval-versus-change interleavings.     |

The principal locking mechanism addresses the original approval race.

However, the requested commit contains a confirmed stale-read problem:

- [SQL L242–249](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L242-L249): `tfai_profile_write` initializes profile-dependent values before taking its validity lock.
- [SQL L267–274](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L267-L274): `tfai_tool_ledger_designate` reads the profile before acquiring the exclusive lock.
- SQL L298 subsequently writes the previously captured profile fields.

A designation waiting behind a concurrent profile update can silently restore older financial configuration.

**Subsequent builder correction identified:** [8e83869](https://github.com/walter-luo/taxfinanceai/commit/8e83869492ae15a0d1dce81169eb0a2b5a278682?utm_source=chatgpt.com).

The builder explicitly acknowledges this defect and reports a correction with a new 437-test run. That correction is outside the requested code baseline and is not independently closed by this record.

Required action: independently verify the follow-up commit, including designation-versus-attestation serialization and preservation of the latest profile.

#### **S03R-03 — Proposal evidence lineage, BILL validation and fiscal period**

CLOSED

| Evidence                                                                                                                                    | Assessment                                                                         |
| ------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| [SQL L328–351](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L328-L351) | Proposal subject closure includes manual-record receipts and BILL unpaid evidence. |
| SQL L408–420                                                                                                                                | Current-version evidence and open exceptions revalidated.                          |
| SQL L439–443                                                                                                                                | BILL revision cannot omit valid unpaid evidence.                                   |
| SQL L355–371, L412–416                                                                                                                      | Both fiscal-period boundaries enforced.                                            |
| TEST L248–285                                                                                                                               | Receipt invalidation, BILL evidence and fiscal-date regressions.                   |

Company-qualified joins preserve the relevant tenant boundary. The expanded subject closure is used by the exception cascade and proposal validation.

The original blocking defects are adequately addressed. No new blocking defect identified within this correction.

#### **S03R-04 — Statement identity, parsing and currency integrity**

CLOSED

| Evidence                                                                                                                                    | Assessment                                                                                                        |
| ------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| [SQL L510–529](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L510-L529) | Source kind, account serialization and company profile checks.                                                    |
| SQL L574–584                                                                                                                                | Debit/credit pair handling and negative/ambiguous amount refusal.                                                 |
| SQL L594–596                                                                                                                                | Identity derived from unmasked transaction data.                                                                  |
| SQL L609–637                                                                                                                                | Exact duplicate requires matching blob, row occurrence and identity; other matching transactions remain distinct. |
| SQL L644–648                                                                                                                                | Functional currency obtained from company profile.                                                                |
| SQL L682–693                                                                                                                                | Event currency and amount consistency.                                                                            |
| TEST L318–409                                                                                                                               | Concurrent reimport, masked twins, debit/credit, currency and event regressions.                                  |

The correction eliminates the previously identified silent duplicate suppression and mixed-currency event defect. Ambiguous matching transactions are retained rather than automatically discarded.

No new blocking defect identified within the reviewed scope.

#### **S03R-05 — Authoritative CSV byte binding**

CLOSED

| Evidence                                                                                                                                    | Assessment                                                                                  |
| ------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| [SQL L758–770](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L758-L770) | Import-time verification of original hash, stored body hash, byte size and character count. |
| SQL L773–783                                                                                                                                | Content-addressed text insertion guard.                                                     |
| SQL L835–840                                                                                                                                | Registration rejects reconstructed or altered authoritative CSV.                            |
| SQL L529, L949                                                                                                                              | Both importers invoke the verification function.                                            |
| SQL L1465–1466                                                                                                                              | Text insertion trigger installed.                                                           |
| TEST L429–459                                                                                                                               | Altered text, incorrect size, tampered stored text and forged hash regressions.             |

The database now distinguishes authoritative machine-readable financial data from document extraction evidence.

The original-byte verification obligation at the external storage boundary remains a separate Worker go-live requirement, as stated in REV-011. It is not a reason to keep this database-specific finding open.

#### **S03R-06 — Contradictory readback keys and stable ledger-entry identity**

PARTIALLY_CLOSED

**Verified corrections**

| Evidence                                                                                                                                        | Assessment                                                         |
| ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------ |
| SQL L1137–1155                                                                                                                                  | Full entry selection rather than token-carrier-only comparison.    |
| [SQL L1180–1185](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L1180-L1185) | Contradictory external key refused in both readback modes.         |
| SQL L1158–1179                                                                                                                                  | Historical identity overlap and comparability checks.              |
| TEST L467–488                                                                                                                                   | Contradictory memo-mode key and incomparable identity regressions. |

**Remaining blocking defect: identity-form comparability is not necessarily identity-namespace comparability.**

SQL L1176 determines whether identities are comparable using their two-character prefixes, `K:` or `G:`.

However, two group identifiers produced under different mappings are not necessarily from the same stable identifier namespace.

Consider the following synthetic sequence:

| Field                 | Earlier verified snapshot | Later snapshot |
| --------------------- | ------------------------- | -------------- |
| Ledger identity       | Same ledger               | Same ledger    |
| Actual ledger entry   | Entry A                   | Entry A        |
| External entry ID     | `JE-001`                  | Not exported   |
| Group identifier      | `G100`                    | `BATCH-A100`   |
| Stored entry identity | `K:JE-001`                | `G:BATCH-A100` |

If redesignation changes which grouping field is exported, the predicate can consider the two group identifiers comparable merely because both carry `G:`. Their values do not overlap, so the historical check can pass.

The same actual ledger entry may consequently become eligible to verify another proposal.

The unique index in [`ledger/sql/b07_ledger.sql` L92–95](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/ledger/sql/b07_ledger.sql?utm_source=chatgpt.com#L92-L95) cannot prevent this when the stored entry keys differ. The readback guard at L763–775 recomputes the same predicate.

TEST L476–488 tests identity forms with no common prefix, but not group identifiers from different mapping namespaces.

**Required correction:** establish that compared identifiers retain the same meaning across redesignation, or return `UNSUPPORTED` when this cannot be demonstrated. Add a regression for changed grouping fields on the same ledger.

#### **S03R-07 — Actual lease clock, policy serialization and result relay**

PARTIALLY_CLOSED

**Verified corrections**

| Evidence                   | Assessment                                                   |
| -------------------------- | ------------------------------------------------------------ |
| SQL L1230–1236             | Actual clock replaces transaction-start timestamp.           |
| SQL L1255–1256, L1282–1283 | Exclusive policy and activation locks.                       |
| SQL L1325–1327, L1398–1403 | Shared locks for run start and result.                       |
| SQL L1410–1413, L1442–1448 | Lease checks after lock acquisition and before draft writes. |
| TEST L511–572              | Forced expiry and policy/activation interleavings.           |

The original lease and policy concurrency defects are corrected.

**Remaining authorization issue: initiating-session contract.**

SQL L1414–1419 binds a live result to the initiating user account, not the initiating logical connection.

The builder changed FSD L517 to permit this behavior. TEST L576–581 explicitly validates same-user result submission without requiring the original session.

The explanation that H-1 calls use separate database connections does not establish that logical connection binding is impossible.

[`api/sql/h1_api_call.sql` L73–82](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/api/sql/h1_api_call.sql?utm_source=chatgpt.com#L73-L82) authenticates a persistent logical `connection_id` and checks its revocation status. This is distinct from the physical PostgreSQL connection.

Two valid logical connections belonging to the same user are therefore distinguishable at authentication.

**Required disposition:** either retain the original initiating-session authorization rule or obtain explicit Owner approval for the authenticated-user relay rule.

This is not a request for a new architecture. It concerns whether an existing authorization boundary may be relaxed through a builder-authored specification change.

If the Owner approves authenticated-user binding as the intended contract, the remaining portion of this finding can be closed without requiring connection-level binding.

### **5. New blocking findings introduced by the corrections**

Only defects attributable to this delta are included.

#### **S03R-D01 — Incorrect profile hash can evade the deferred invariant in a non-approved state**

BLOCKING — Financial integrity

**Evidence:** [SQL L53–60](https://github.com/walter-luo/taxfinanceai/blob/baf7dfa/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com#L53-L60).

The revised invariant counts actionable approvals only when their profile hash matches the current profile.

The subsequent invalid-confirmation predicate checks incorrect version and content hash, but omits incorrect profile hash.

An unconsumed, non-superseded APPROVE confirmation with the correct version and content hash but incorrect profile hash can therefore satisfy the deferred predicate while its proposal remains `PENDING_APPROVAL`:

| Predicate                                | Evaluation |
| ---------------------------------------- | ---------- |
| Count of matching actionable approvals   | 0          |
| Proposal is `APPROVED_PENDING_POSTING`   | False      |
| Wrong-version or wrong-content predicate | False      |
| Explicit wrong-profile predicate         | Missing    |

This is a regression from the previous invariant, which counted the actionable confirmation independently of its profile hash and would have rejected the pending-state combination.

It violates I-04 and I-13 and can also occupy the unique actionable-confirmation slot.

**Required correction:** count actionable confirmations independently of validity filtering, then separately enforce exact version, content and profile binding. Add a negative test that inserts an incorrect-profile approval without changing the proposal to the approved state.

#### **S03R-D02 — Stale profile overwrite after designation lock wait**

BLOCKING — Financial integrity

This is the defect described under S03R-02, introduced by the lock placement at SQL L271–274.

It is recorded separately as a delta regression but is not counted twice when determining the overall verdict.

Builder fix `8e83869` has been identified. Independent closure remains pending because it is outside the requested commit.

### **6. Non-blocking observations**

| Item                                                        | Classification                                 |
| ----------------------------------------------------------- | ---------------------------------------------- |
| External R2 original-byte verification                      | Separate Worker go-live obligation             |
| Duplicate-candidate resolution tooling                      | Functional enhancement                         |
| Mutation testing                                            | Builder-reported; not independently reproduced |
| Remaining PARTIAL, BLOCKED and NOT_EXECUTED test assertions | Existing QA tracking                           |
| Later correction carry to PR #10                            | Outside this review                            |

No additional blocking tenant-isolation defect was identified in the inspected delta. No architectural preference or unrelated implementation enhancement is raised as a blocking finding.

### **7. Final independent review verdict**

TFAI-MVP-REV-CHATGPT-013

# **REQUEST_CHANGES**

Closed

**3**

Partially closed

**4**

Open

**0**

New blocking delta defects

**2**

Merge recommendation

HOLD

Owner acceptance

Not granted

### **8. Required next action**

The builder should use the latest PR #9 code baseline, preserve the existing S03R-02 follow-up correction, and narrowly address:

| Work item     | Required action                                                |
| ------------- | -------------------------------------------------------------- |
| S03R-01 / D01 | Complete the I-13 exit-state and confirmation-hash predicates. |
| S03R-02 / D02 | Independently verify the existing follow-up correction.        |
| S03R-06       | Close the remaining identity-namespace ambiguity.              |
| S03R-07       | Resolve the session-versus-user authorization contract.        |

A further blocking-only delta review should assess these remaining items without reopening S03R-03, S03R-04 or S03R-05 unless subsequent changes introduce regressions.

### **9. Review limitations and execution declaration**

This review was conducted through independent static source inspection and documentary evidence verification. The remaining failure scenarios are static findings, not independently reproduced PostgreSQL execution results.

The 436 builder results were inspected, but the test suite, mutation tests and evidence SHA-256 calculations were not independently rerun. The subsequent S03R-02 correction was identified but not independently verified.

No repository files were modified. No GitHub review submission, merge, CI dispatch, deployment, external publication or Owner acceptance was performed.

**Record status: Independent review completed for&#x20;**`baf7dfa`**&#x20;— REQUEST_CHANGES.**