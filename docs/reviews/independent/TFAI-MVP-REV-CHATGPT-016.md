<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7401080069 ; author: walter-luo ; created: 2026-12-04T04:19:11Z ; body sha256: 3ccf2edc8d7ccd38a28df680f68360638ac0cd54205f21c6640b60e32795ef3a. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-016

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-016 |
| Commit reviewed | b9f845e5628ca5568f2ac81b9b3b63fbb3e5fcd4 |
| Review date | 2026-12-03, America/Toronto |
| Stage | Independent blocking-only delta review of the REV-012 corrections at the current head |
| Verdict | REQUEST_CHANGES |
| Tests executed by reviewer | NOT EXECUTED |

### Scope disposition

| Item | State |
|---|---|
| D06D-R01 | OPEN — the restore-time obligation population is now preserved by operations/backup.py:334–340 and operations/sql/rev012_corrections.sql:5–23,86–139; the readback and posting-search obligations no longer disappear following changes to proposal status. However, the fallback MATCH path introduces the residual H-2 custody integration finding R16-B01. |
| D06D-R02 | CLOSED — operations/backup.py:292–358 acquires an exclusive database restore fence before inspecting target emptiness and retains it through transaction completion. Uncertain commit is separately reported; the former filesystem/blob lock and staging requirements are superseded by database-only restore. Static regression inspection covers competing restores, existing target protection and uncertain commit in tests/test_rev012_corrections.py. |
| D06D-R03 | SUPERSEDED — the original database-to-blob inventory requirement was replaced by H-2 database-only backup. Reviewed the replacement inventory/reconciliation path at operations/backup.py:50–71,179–197,218–281: archive member hashes, table row counts and source/receipt/binding inventory are checked. Original bytes remain independently recoverable through the H-2 custody and backup controls, already reviewed through REV-029. No independent restore was executed. |
| D06D-R04 | CLOSED — operations/sql/rev012_corrections.sql:171–180 acquires the company lock before membership selection and revalidates required authority after locking. The inspected regression covers both empty and nonempty membership populations. |
| D06D-R05 | SUPERSEDED — the old Operator blob inventory and integrity functions were removed at sources/sql/h2_i1_custody.sql:19–20 and the legacy operations/integrity.py path no longer exists at this SHA. The replacement uses Operator-only H-2 verification and custody functions; tests/test_rev012_corrections.py:152–160 checks runtime denial of Operator functions. No actual runtime-role execution by reviewer. |

### Blocking findings

| ID | State | Class | Location | Finding and required correction |
|---|---|---|---|---|
| R16-B01 | OPEN | Financial data integrity / evidence recoverability | operations/sql/rev012_corrections.sql:86–112,149ff; sources/sql/h2_i2_custody.sql:350–372,466–481; proposals/sql/s03r_corrections.sql:339–361 | The restored READBACK obligation may be discharged using a MATCH from an earlier post-restore snapshot instead of the snapshot supplied for release. The selected evidence snapshot is recorded in tfai_release_check.snapshot_id. However, the H-2 release trigger checks the obligation proposals' lineage and only NEW.release_snapshot_id; the lineage function does not include the fallback ledger snapshot's source. A prior snapshot can provide a MATCH, subsequently lose recoverability, and then be relied upon during release using a different recoverable snapshot. The actual evidence satisfying the obligation is omitted from the release-time recoverability gate. Include every evidence snapshot actually relied upon by the current backup/company release checks, with explicit company/backup binding, in the transactional recoverability check. Preserve the intended fallback behavior when its evidence remains recoverable. Add a regression extending the prior-MATCH/different-release-snapshot case in tests/test_rev012_corrections.py:27–58: invalidate custody of the MATCH source while keeping the release snapshot and proposal lineage recoverable; release must fail atomically, then succeed when the MATCH evidence is recoverable again. This is the REV-012 fallback integration path, not a reopening of the already-disposed H-2 general custody/restore gate findings. |

### Non-blocking advice

None.

### Evidence and limitations

Independent static source review at the pinned commit. B-17/B-19 initiating-connection binding survives in the current dispatch and run-result path; the REV-013 ports are separately disposed in REV-015. H-2 prior blocking findings, including the deployment-bound backup attestation and general custody/restore fence, retain their REV-029 disposition. Builder evidence: evidence/runs/20261204T033428Z-691ccb/run_validation.json identifies 3cd1accc6157dc3517509ee89fa5c1b5a6968995, FULL, 733 collected, 731 passed, two environment-optional Docker skips; environment.json reports successful pytest and smoke exits. The comparison to the reviewed SHA shows evidence, documentation and proposed admission configuration changes only, with no production code changes. The builder evidence and its digests were not independently reproduced. No backup/restore, migration, concurrent execution or live integration tests were executed by reviewer. The legacy integrity.py path requested in the historical scope is unavailable because that implementation has been removed; the replacement H-2 source paths were inspected instead.

REQUEST_CHANGES is confined to R16-B01. No merge, deployment, release, Owner acceptance or permission to use real financial data is granted.