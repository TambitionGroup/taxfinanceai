# DEV-06D corrections for TFAI-MVP-REV-CHATGPT-012 (D06D-R01 to R05)

| Field | Value |
|---|---|
| Status | Implemented and builder-tested on `dev/sprint-04`. Not independently reviewed |
| Review | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-012.md` (verbatim), REQUEST_CHANGES on `53ed9c6` |
| Code | `operations/sql/rev012_corrections.sql` (migration `operations/0003_rev012`), `operations/backup.py`, `operations/integrity.py`, `operations/management/commands/tfai_integrity_check.py` |
| Tests | `tests/test_rev012_corrections.py`, plus new scenarios `exc` and `ver` in `tests/b19_world.py` |

## Rules changed (FSD 0.3 FC-10.03, FC-10.04, FC-10.07)

### D06D-R01: release obligations are fixed at restore

Restore now writes one row per proposal into `tfai_restore_obligation`, in the same transaction as the data load. A row is written for each proposal that was `APPROVED_PENDING_POSTING` or `POSTED_PENDING_VERIFICATION` in the backup. Each row records:
- the version;
- the status at restore;
- the kind: `POSTING_SEARCH` for an approved proposal, `READBACK` for one posted and pending verification;
- the reference token `TFAI-<proposal>-v<version>`.

`company_release` no longer derives its population from current statuses. Instead:
- **Every `POSTING_SEARCH` obligation is searched** in the release snapshot, using the token recorded at restore, whatever the proposal's status is now. An exception invalidation during quarantine can no longer remove the search. A `FOUND` result still raises the HIGH `POSSIBLE_UNRECORDED_POSTING` exception.
- **Every `READBACK` obligation is satisfied in one of two ways:**
  - by the release snapshot's readback, when it is usable;
  - otherwise by the latest `MATCH` from a fresh post-restore snapshot of the same designation (`as_of` and `uploaded_at` after the restore, not an exact duplicate, identity complete).

  The release check records that snapshot. A verification made during quarantine therefore remains the evidence. Replacing the snapshot cannot silently drop the obligation.

  If neither source applies, a disposition is still required (`E-RELEASE-EVIDENCE` otherwise).
- **The coverage-start test** now uses the earliest entry date of the obligation versions.

### D06D-R02: exclusive restore

Two fences are taken before the emptiness check:
- an OS lock on `.<blob root>.restore-lock`, which sits beside the blob volume, not inside it;
- `pg_try_advisory_xact_lock(tfai_backup_lock_key())`, held until commit.

The losing restore gets `E-RESTORE-TARGET` before it changes anything.

Blob files are handled as follows:
- each file is copied to a unique temporary name;
- it is published with a hard link, which fails if the file already exists;
- an existing destination is refused.

A rollback removes only files written by this restore. A failed `COMMIT` (outcome unknown) raises `E-RESTORE-UNCERTAIN` and keeps every file. The Operator then runs `tfai_integrity_check` before any retry.

### D06D-R03: database-to-blob completeness

`verify` (and therefore `restore`) now reconciles, after the member hashes:
- the row count of every table copy against the manifest;
- the `tfai_source_blob` table copy against the manifest blob list, by key, SHA-256 and size, with keys unique on both sides;
- the size of every archived blob.

Any contradiction raises `E-BACKUP-INVENTORY`. A forged archive with re-computed member hashes that drops a registered blob is refused, and the target stays empty.

### D06D-R04: offboarding is serialized with membership changes

`company_offboard` first takes the strong company lock `tfai_lock_company_for_membership()` (lock protocol L1, FOR UPDATE, SECURITY DEFINER) and only then reads the memberships. A concurrent activation therefore either commits first and is revoked, or waits and sees the revoked state.

A postcondition then requires that no ACTIVE non-Owner membership remains (`E-OFFBOARD-INCOMPLETE`). This also holds when the initial population is empty.

### D06D-R05: runtime and Operator capabilities

`tfai_app` no longer has EXECUTE on `tfai_op_blob_inventory()`, which is granted to `tfai_migrator` only. No `tfai_op_*` function is executable by `tfai_app`.

The runtime start check (FC-10.04) works as follows:
- the runtime hashes the files under `TFAI_BLOB_ROOT`;
- it sends them to the new `tfai_blob_store_check(jsonb)` (SECURITY DEFINER, owner `tfai_svc`);
- that function returns counts only: registered, missing, mismatch.

The runtime still refuses to start on any difference. The Operator CLI `tfai_integrity_check` uses the Operator alias and names the affected keys.

## Regression tests (REV-012 §6)

| REV-012 ID | Test | TEST ID | Watched fail first |
|---|---|---|---|
| DEV06D-R01-T01 | `test_r01_t01_exception_invalidation_cannot_remove_a_restore_time_posting_search` | T11-11 | yes (no POSTING_SEARCH check) |
| DEV06D-R01-T02 | `test_r01_t02_a_quarantine_period_verification_keeps_its_readback_obligation` | T11-11 | yes (no READBACK check) |
| DEV06D-R02-T01 | `test_r02_t01_concurrent_restores_of_one_target_cannot_overwrite_each_other` | T11-02 | yes (loser failed inside TRUNCATE, not fenced) |
| DEV06D-R02-T02 | `test_r02_t02_an_uncertain_commit_keeps_the_restored_blob_files` | T11-02 | yes (files unlinked) |
| DEV06D-R02-T02 | `test_r02_t02_a_failed_restore_never_destroys_previously_committed_evidence` | T11-02 | no: guard for behaviour that already held (emptiness refusal) |
| DEV06D-R03-T01 | `test_r03_inventory_contradictions_fail_verify_and_restore[db_blob_without_member]` | T11-02 | yes (BACKUP_VERIFIED) |
| DEV06D-R03-T02 | `test_r03_…[size_contradiction]`, `test_r03_…[row_count]` | T11-02 | yes (BACKUP_VERIFIED) |
| DEV06D-R04-T01 | `test_r04_offboarding_serializes_with_a_concurrent_membership_activation[nonempty]` | T05-11 | yes (one ACTIVE CPA left) |
| DEV06D-R04-T02 | `test_r04_offboarding_serializes_with_a_concurrent_membership_activation[empty]` | T05-11 | yes (one ACTIVE CPA left) |
| DEV06D-R05-T01 | `test_r05_t01_the_runtime_role_cannot_execute_any_operator_function` | T05-09 | yes (`tfai_op_blob_inventory` executable) |

T11-07 (startup integrity) still passes with the counts-only check.
