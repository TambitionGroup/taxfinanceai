# **TFAI-MVP-REV-CHATGPT-012**

## **B-21 — Independent Consolidated Blocking Review**

REQUEST_CHANGES

Static source review · Independent execution not completed

| Review field       | Value                                                                                                                          |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| Product            | TaxFinanceAI                                                                                                                   |
| Repository         | [walter-luo/taxfinanceai](https://github.com/walter-luo/taxfinanceai?utm_source=chatgpt.com)                                   |
| Architecture       | H-1                                                                                                                            |
| Work packet        | DEV-06D — B-12 through B-20                                                                                                    |
| Review gate        | B-21                                                                                                                           |
| Branch             | `dev/sprint-04`                                                                                                                |
| Base               | `dev/sprint-03` — PR #9                                                                                                        |
| Reviewed code head | [`53ed9c6`](https://github.com/walter-luo/taxfinanceai/commit/53ed9c698c63b6be0cffff2331c414a6aef32eb3?utm_source=chatgpt.com) |
| Reviewer           | ChatGPT — independent reviewer                                                                                                 |
| Review date        | 2026-11-26, America/Toronto                                                                                                    |
| Authority          | TFAI-DEC-MVP-DEV-06C §2; TFAI-DEC-MVP-DEV-06D                                                                                  |
| Acceptance status  | **NOT_ACCEPTED**                                                                                                               |

Blocking findings

# **5**

Financial data integrity

# **3**

Authorization

# **2**

The implementation demonstrates substantial coverage of the DEV-06D requirements. However, the restore-release procedure, backup verification, restore transaction boundary and offboarding authorization contain blocking defects identifiable through static source inspection.

No architectural preference is classified as a blocking finding.

## **1. Evidence and review provenance**

### **1.1 Governing documents**

The following repository documents were retrieved and inspected:

| Document                                                                                                                                                                          | Status                               |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| [DEV-06D Blocking Review Request](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/docs/reviews/TFAI-MVP-REV-REQ-DEV06D_Blocking_Review_Request.md?utm_source=chatgpt.com) | Reviewed                             |
| [DEV-06D B-12–B-20 Build Note](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/docs/design/TFAI_DEV06D_B12_B20_Build_Note.md?utm_source=chatgpt.com)                      | Reviewed                             |
| [FSD MVP 0.3 Candidate](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/docs/TFAI_FSD_MVP_0.3_Candidate.md?utm_source=chatgpt.com)                                        | Relevant requirements inspected      |
| [TFAI-DEC-MVP-DEV-06D](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/governance/decisions/TFAI-DEC-MVP-DEV-06D.md?utm_source=chatgpt.com)                               | Reviewed                             |
| [S03R corrections SQL](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/proposals/sql/s03r_corrections.sql?utm_source=chatgpt.com)                                         | Relevant integration paths inspected |

The review request committed at `53ed9c6` still references the earlier code head `ef4cc57`. I used the explicitly requested `53ed9c6` as the authoritative review target.

### **1.2 Builder evidence**

Evidence directory: [20261127T021602Z-869d44](https://github.com/walter-luo/taxfinanceai/tree/dev/sprint-04/evidence/runs/20261127T021602Z-869d44?utm_source=chatgpt.com).

BUILDER PASS

Not independent acceptance

Pytest results

# **491 / 491**

Pass rate

# **100%**

Derived TEST 0.3 requirement-level status

PASS: 182

PARTIAL: 11

NOT_EXECUTED: 2

| Environment         | Recorded result        |
| ------------------- | ---------------------- |
| PostgreSQL          | 17.12                  |
| Python              | 3.12.3                 |
| Django              | 5.2.19                 |
| psycopg             | 3.3.9                  |
| Test scope          | FULL                   |
| Working tree        | Clean before and after |
| Test duration       | 193.95 seconds         |
| Fresh-install smoke | SMOKE_OK               |

The builder's `run_validation.json`, `environment.json`, `derived_status.json`, `test_run.log` and `fresh_install_smoke.log` were inspected. The evidence identifies the exact reviewed commit:

```
53ed9c698c63b6be0cffff2331c414a6aef32eb3
```

The evidence directory was committed after the tested code head and was retrieved from `dev/sprint-04`.

**Independent test execution:** `NOT_EXECUTED`. The available execution environment does not have PostgreSQL installed, and direct GitHub access from the local execution container failed DNS resolution. Repository source retrieval through the GitHub connector was successful.

The findings below are static source findings, not independently reproduced test failures.

## **2. Blocking findings register**

| ID           | Class                    | File:line                                                          | Failure scenario                                                                                                                                                                                  | Required correction                                                                                                                    |
| ------------ | ------------------------ | ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| **D06D-R01** | Financial data integrity | `b19_quarantine.sql:354–371, 495–498, 511–555`                     | An approved proposal at restore time can disappear from the mandatory release-check population through an allowed exception invalidation. A possible external posting is consequently missed.     | Preserve the restore-time proposal/version population and evaluate all required checks before release.                                 |
| **D06D-R02** | Financial data integrity | `backup.py:262–273, 287–317`                                       | Concurrent restore operations can both pass the empty-target check. The second can subsequently truncate the first restored database or overwrite its blobs.                                      | Acquire an exclusive restore fence before checking target emptiness, retaining it through completion and recovery.                     |
| **D06D-R03** | Financial data integrity | `backup.py:227–245, 274–311`                                       | A hash-consistent archive can omit a blob referenced by its database records. Verification succeeds and restore can commit incomplete financial evidence.                                         | Cross-validate database rows, manifest entries, blob sizes, hashes and counts before committing restore.                               |
| **D06D-R04** | Authorization            | `b20_export.sql:161–173, 237–238`; `b19_quarantine_call.sql:62–64` | Offboarding selects active non-Owner memberships before acquiring the exclusive company lock. A concurrent membership operation can leave an active non-Owner absent from the revocation set.     | Acquire the exclusive company lock before selecting the complete revocation population and recheck authorization after locking.        |
| **D06D-R05** | Authorization            | `b19_quarantine.sql:79–80, 102–107, 618–625`; `integrity.py:22–26` | The runtime role can execute the SECURITY DEFINER `tfai_op_blob_inventory()` function and retrieve cross-company blob metadata, contrary to the explicit Operator/runtime separation requirement. | Isolate startup inventory access or obtain explicit approval for a narrowly defined authorization exception with appropriate controls. |

### **D06D-R01 — Restore-time posting exposure can escape release checks**

BLOCKING

**Source:** [operations/sql/b19_quarantine.sql](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/sql/b19_quarantine.sql?utm_source=chatgpt.com)

The release function selects its mandatory posting-search population using the proposal's current status:

```
WHERE x.status = 'APPROVED_PENDING_POSTING'
```

However, the quarantine allowlist permits exception raising and resolution. A HIGH exception can trigger the validity cascade at lines 354–371 and change an approved proposal to `PENDING_APPROVAL`.

The member-accessible `BANK_DETAIL_CHANGE` exception is explicitly classified HIGH in [exceptions/sql/h1_tools.sql:31–37](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/exceptions/sql/h1_tools.sql?utm_source=chatgpt.com#L31-L37).

A valid failure sequence is:

**Restore**

P1 = APPROVED_PENDING_POSTING

**Allowed HIGH exception**

Confirmation superseded; P1 → PENDING_APPROVAL

**Owner resolves the exception**

P1 remains PENDING_APPROVAL

**Company release**

P1 is omitted from posting-token search.

**Financial integrity failure**

Existing external posting may remain undetected when P1 is approved again.

The release procedure therefore does not reliably preserve the financial exposure existing at restoration.

**Required correction:** Record or reconstruct an immutable restore-time population containing proposal ID, version, confirmation identity, posting state and relevant reference token. Subsequent exception invalidation must not remove an item from the mandatory D4-R checks.

**Required regression test:** Restore an approved proposal, invalidate it through an allowed HIGH exception, resolve that exception, and import a snapshot containing its posting token. Release must detect the posting and retain the required HIGH flag.

Also test a proposal verified using one quarantine-period snapshot followed by release using another snapshot, ensuring the original required readback obligation cannot silently disappear.

### **D06D-R02 — Restore target is not exclusively fenced**

BLOCKING

**Source:** [operations/backup.py:255–320](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/backup.py?utm_source=chatgpt.com#L255-L320)

Backup correctly acquires the exclusive advisory lock before establishing the snapshot. Restore does not implement an equivalent exclusive execution boundary.

The restore emptiness check occurs at lines 264–267, before the destructive truncate at line 273.

Two concurrent restore sessions can therefore both observe an empty target before either obtains the table locks required by `TRUNCATE`.

The second operation can overwrite the first completed restore. Its exception cleanup can also remove blob paths that are no longer exclusively owned by the second operation.

**Required correction:** Establish exclusive restore execution before testing emptiness. Include database and blob-volume fencing, protection against application startup during restore, and unambiguous ownership of staged files.

The recovery procedure must also distinguish a transaction that rolled back from a database commit whose outcome is uncertain because the connection failed.

**Required regression test:** Run two restores against the same disposable empty target. Exactly one may succeed. The losing operation must not modify or delete the winning operation's database or blob evidence.

### **D06D-R03 — Backup verification does not establish database-to-blob completeness**

BLOCKING

**Source:** [operations/backup.py:203–245](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/backup.py?utm_source=chatgpt.com#L203-L245)

The verification procedure checks archive members against their listed SHA-256 hashes. It also checks that the manifest's blob list agrees with the manifest's member hashes.

It does not establish that the blob inventory extracted from `tfai_source_blob` in the backed-up database agrees with the manifest's blob inventory.

Consequently, a structurally valid encrypted archive with internally consistent member hashes can pass verification despite containing a database blob record for which no corresponding blob member exists.

Restore then loads the database rows and copies only the blobs enumerated by the manifest.

The startup integrity check can subsequently detect missing files, but that happens after the restore has already committed.

**Required correction:** Before restore commits, establish the following invariant:

\\[ B\_{\text{database}}=B\_{\text{manifest}}=B\_{\text{archive}} \\]

The comparison must include storage keys, SHA-256 values, sizes, uniqueness and counts. Verification should also validate the declared table row counts.

**Required regression test:** Construct a synthetic, validly encrypted archive with recalculated member hashes but inconsistent database and blob inventories. Both verification and restoration must reject it. No target business data may be committed.

This is a completeness defect, not a recommendation to replace `age` or JSON Lines.

### **D06D-R04 — Offboarding membership selection occurs before serialization**

BLOCKING

**Source:** [operations/sql/b20_export.sql:150–174](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/sql/b20_export.sql?utm_source=chatgpt.com#L150-L174)

The offboarding function performs:

```
PERFORM public.tfai_require('FULL_EXPORT');

FOR m IN
    SELECT id
    FROM public.tfai_membership
    WHERE status = 'ACTIVE'
      AND role <> 'OWNER'
    ORDER BY id
LOOP
    PERFORM public.tfai_change_membership(
        public.tfai_ctx_company_id(),
        m.id, 'REVOKE', NULL
    );
END LOOP;
```

The catalogue marks this tool `locks_company = true`, exempting it from the call contract's ordinary company-lock acquisition.

The function relies on membership-change operations inside the loop for locking. The initial selection has already occurred by that point. When the selection is empty, no membership-change lock is acquired at all.

A concurrent membership activation can therefore occur between population selection and lock acquisition, leaving an active non-Owner outside the selected population.

**Required correction:** Serialize offboarding at the company boundary before selecting memberships. Revalidate the acting Owner's authority after obtaining that lock. Revoke the complete applicable population and establish the offboarding postcondition within the protected transaction.

**Required regression test:** Concurrently activate a non-Owner membership and perform company offboarding. A membership activated before the serialized offboarding boundary must be included in revocation. Test both empty and nonempty initial membership populations.

This does not introduce a new requirement that offboarding permanently prohibit future, separately authorized invitations.

### **D06D-R05 — Runtime access to an Operator-prefixed global inventory function**

BLOCKING

**Source:** [operations/sql/b19_quarantine.sql:79–107](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/sql/b19_quarantine.sql?utm_source=chatgpt.com#L79-L107), lines 618–625.

The function is defined as:

```
CREATE FUNCTION public.tfai_op_blob_inventory()
RETURNS TABLE (
    storage_key text,
    sha256 text,
    size_bytes bigint
)
LANGUAGE sql STABLE SECURITY DEFINER
```

It reads the global source blob inventory using the service role's unrestricted SELECT policy and is explicitly granted to `tfai_app`.

The runtime invokes this function in [operations/integrity.py:22–26](https://github.com/walter-luo/taxfinanceai/blob/53ed9c6/operations/integrity.py?utm_source=chatgpt.com#L22-L26).

The distinction is important:

| Capability                           | Source-review result                     |
| ------------------------------------ | ---------------------------------------- |
| Operator table-copy functions        | No product-role EXECUTE grant identified |
| Operator truncate/load functions     | No product-role EXECUTE grant identified |
| Operator sequence functions          | No product-role EXECUTE grant identified |
| Global blob inventory function       | EXECUTE granted to runtime               |
| Catalogue exposure of blob inventory | Not identified                           |

This is an intentional startup implementation choice, not a demonstrated cross-company disclosure through a normal authenticated catalogue call.

Nevertheless, it conflicts directly with the review's explicit requirement that `tfai_op_*` functions must not be reachable by the runtime role.

**Required correction:** Either separate the startup integrity principal from the runtime principal, or obtain an explicit Owner-approved exception defining the minimal permitted global inventory capability and its authorization boundary.

Renaming the function alone is insufficient.

## **3. Mandatory review areas — disposition**

The following dispositions describe source inspection results, not independent test acceptance.

| Area                            | Static review disposition                                                | Evidence                                    |
| ------------------------------- | ------------------------------------------------------------------------ | ------------------------------------------- |
| Quarantine call contract        | No additional blocking defect identified                                 | `b19_quarantine_call.sql:22–82`             |
| Company release and D4-R        | BLOCKING                                                                 | D06D-R01                                    |
| Backup lock-before-snapshot     | Satisfactory on inspected path                                           | `backup.py:134–178`                         |
| Backup verification and restore | BLOCKING                                                                 | D06D-R02, R03                               |
| Operator/runtime separation     | BLOCKING                                                                 | D06D-R05                                    |
| Invoice delivery                | No blocking defect identified                                            | `b15_delivery.sql:11–103, 229–371, 424–503` |
| Provider switching              | No blocking defect identified                                            | `b17_handoff.sql:253–348`                   |
| Settings change decisions       | No blocking defect identified                                            | `b18_settings.sql:196–250, 263–290`         |
| Full export isolation           | No blocking defect identified on inspected catalogue path                | `b20_export.sql:79–148`                     |
| Offboarding                     | BLOCKING                                                                 | D06D-R04                                    |
| RLS and grants                  | New tenant-table definitions inspected; runtime verification outstanding | B-13, B-15, B-17, B-18, B-19, B-20          |
| Catalogue authority consistency | Source and builder inventory test inspected                              | `test_b11_inventory.py:61–77`               |

### **3.1 Controls positively identified**

**Quarantine:** The call contract retrieves only catalogue functions, establishes authenticated user and company context, checks active membership and applies the quarantine allowlist before executing mutating tools. The per-company predicate permits a released company to continue operating while other companies remain quarantined.

**Invoice delivery:** The unique invoice-of-record constraints, append-only comparison grants, recomputation guard, MATCH-linked preparation, Owner-only attestations and absence of a send operation are present.

**Provider switching:** The running task is terminalized before the epoch is incremented. The new epoch requires a corresponding checkpoint. The old-epoch result rejection and nondecreasing budget guards are present.

**Settings:** The Owner-only decision function calls the actual profile, ledger, provider-policy or membership operation. The generated invitation token is excluded from the persisted applied-reference object.

**Export:** The inspected export path applies current-company filtering in addition to RLS, marks approvals and activations non-executable, performs its implemented secret scan before returning and contains no deletion operation.

These controls do not override the five blocking findings.

## **4. Non-blocking notes**

| ID       | Observation                                                                                                                                                                               | Disposition                                                                                           |
| -------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| D06D-N01 | Review request references the earlier code head and evidence run.                                                                                                                         | Update review-request provenance.                                                                     |
| D06D-N02 | Concurrent release of the last two quarantined companies could leave the instance in `RESTORED_QUARANTINE` if both transactions observe the other company's uncommitted quarantine state. | Serialize final instance-mode normalization. No additional financial authorization bypass identified. |
| D06D-N03 | The startup integrity check has an environment-variable bypass, `TFAI_STARTUP_BLOB_CHECK=0`.                                                                                              | Restrict to the documented test or external-storage deployment context.                               |
| D06D-N04 | The export scan covers a sentinel and selected secret patterns rather than every possible credential format.                                                                              | Document its exact coverage and extend regression tests. No actual credential disclosure verified.    |
| D06D-N05 | JSON Lines restore schema fingerprint covers table and column names/types, not every constraint, policy, function or trigger definition.                                                  | Consider a complete release-schema fingerprint.                                                       |
| D06D-N06 | PostgreSQL sequence changes and filesystem operations do not share ordinary database rollback semantics.                                                                                  | Document recovery semantics and test interrupted restore operations alongside R02.                    |
| D06D-N07 | Builder TEST status remains 11 PARTIAL and 2 NOT_EXECUTED.                                                                                                                                | Preserve existing classifications and exit criteria.                                                  |
| D06D-N08 | MCP Worker, OAuth, R2 storage integration, ZIP assembly, B-22 and B-23 remain outside this packet.                                                                                        | Do not expand DEV-06D scope.                                                                          |
| D06D-N09 | S03R corrections are present in the reviewed integration paths, but their independent finding-by-finding closure is a separate review responsibility.                                     | Do not infer closure of S03R-01 through S03R-07 from this record.                                     |

## **5. FSD deviations — build note §3**

The eight proposed FSD adjustments were assessed separately from implementation acceptance.

| Proposed deviation                                                  | Review disposition                                                                                                          |
| ------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `delivery_comparison.mismatch_fields`                               | **May document**                                                                                                            |
| `task_run.checkpoint_version`, `revalidation`                       | **May document**                                                                                                            |
| Settings request `proposed_at`, `applied_ref`                       | **May document**                                                                                                            |
| `company_quarantine.backup_created_at`                              | **May document**                                                                                                            |
| Additional release-check, offboarding, sentinel and instance fields | **Conditional** — revise as necessary to close the blocking findings                                                        |
| Provider switch uses `ACTIVATE_SKILL`, Owner only                   | **May document**                                                                                                            |
| JSON Lines backup replaces `pg_dump`                                | **Conditional** — close R02, R03 and R05 before confirming implementation equivalence                                       |
| Export tool result replaces streamed ZIP                            | **May document as H-1 architectural adaptation** — actual ZIP assembly and end-to-end artifact verification remain deferred |

**FSD decision:** Non-blocking schema and authority documentation corrections may be written into the candidate FSD. The underlying requirements, financial controls, test priorities and acceptance criteria must not be weakened.

The deviations do not justify changing any affected FSD implementation or acceptance status to `ACCEPTED`.

## **6. Required B-21 delta regression tests**

| Proposed test ID | Required assertion                                                                                | Status       |
| ---------------- | ------------------------------------------------------------------------------------------------- | ------------ |
| DEV06D-R01-T01   | Exception invalidation cannot remove a restore-time posting-search obligation.                    | NOT_EXECUTED |
| DEV06D-R01-T02   | Snapshot replacement cannot silently remove a mandatory readback obligation.                      | NOT_EXECUTED |
| DEV06D-R02-T01   | Concurrent restores cannot overwrite one another.                                                 | NOT_EXECUTED |
| DEV06D-R02-T02   | Interrupted restore does not destroy previously committed evidence.                               | NOT_EXECUTED |
| DEV06D-R03-T01   | Missing database-referenced blob causes verification and restore refusal.                         | NOT_EXECUTED |
| DEV06D-R03-T02   | Blob size, hash, row-count and inventory contradictions are refused.                              | NOT_EXECUTED |
| DEV06D-R04-T01   | Concurrent membership activation and offboarding serialize correctly.                             | NOT_EXECUTED |
| DEV06D-R04-T02   | Offboarding with an initially empty revocation population remains correctly fenced.               | NOT_EXECUTED |
| DEV06D-R05-T01   | Runtime principal cannot invoke Operator-only capabilities outside its explicitly approved scope. | NOT_EXECUTED |

These are proposed regression identifiers. Claude should map them to the existing TEST 0.3 IDs without replacing or weakening baseline assertions.

## **7. Final review decision**

## **B-21 Review Gate**

Implementation

IMPLEMENTED

Builder verification

491 PASSED

Independent static review

5 BLOCKERS

Independent execution

NOT_EXECUTED

Acceptance

NOT_ACCEPTED

# **REQUEST_CHANGES**

Claude should correct D06D-R01 through D06D-R05, add focused regression coverage, run the complete builder suite against PostgreSQL 17, and submit a blocking-only delta review against the corrected immutable code head.

No broader architectural redesign is required.

**Reviewer limitations and disclosures:** This record is based on retrieved source inspection and builder evidence. The complete executable repository was not available in the local environment, independent PostgreSQL execution was not possible, and the supplied builder evidence hashes were not independently recomputed. D06D-R05 applies the explicit runtime-role restriction in the review request; it does not assert a demonstrated end-user exploit.

No repository files were modified. No GitHub review was submitted, no branch was merged, no deployment was performed, and no acceptance status was changed.

**End of record — TFAI-MVP-REV-CHATGPT-012.**