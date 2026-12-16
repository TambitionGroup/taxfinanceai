# REVIEW-RESPONSE TFAI-RR-S3-REV-001 — Stage 3 functional design and feasibility

| Field | Value |
|---|---|
| Responding to | TFAI-RR-S3-REV-001 (ChatGPT), PR #17 comment 7635966547, stored unchanged at `docs/reviews/independent/TFAI-RR-S3-REV-001.md` (body SHA-256 `3d392d35db6a902d571ca3fc754c5af5e9cd2e3478ae3970db46cf115078aafd`) |
| Reviewed commit | `28ff80b64d0c0e3e991808a4eb10e4c0ccee02f4` (verdict ACCEPT_WITH_FINDINGS: 1 BLOCKING, 5 MAJOR, 1 MINOR; independent V-10 BLOCKED) |
| Prepared by | Claude (builder) |
| Status | Builder corrections. **Not independently re-reviewed.** S2R1-03 and S3R1-01 stay OPEN until ChatGPT's complete independent drill passes |
| Authorization | Documents and synthetic verification only. No implementation, production access, deployment, merge, release, paid service or acceptance |

## 0. Builder omission acknowledged

Rev 0.2 designed backup and restore without accounting for the R0 Operator module `operations/backup.py` and its helpers in `operations/sql/b19_quarantine.sql` (manifest, schema fingerprint, sequences, source inventory, backup fence, restore quarantine). Rev 0.3 reuses it (FD §0) and changes only the restore loading step, which in R0 also depends on `session_replication_role = replica`.

## 1. Findings

| Finding | Severity | Disposition | Where | Evidence |
|---|---|---|---|---|
| S3R1-01 Neon restore path | BLOCKING | Restore method replaced: release table owner (NOSUPERUSER, NOBYPASSRLS), one transaction: NO FORCE RLS, emptiness check after that, DISABLE TRIGGER USER, drop FKs, TRUNCATE, load, re-add every FK (full RI validation), triggers and sequences restored, R0 quarantine steps, FORCE RLS. Target: fresh release-migrated isolated database, never a template copy or a production branch. No production privilege change. **Stays OPEN** until the independent drill passes | FD §9 FU-8; AD-08 | Builder PASS: `results/V-10_owner_restore_builder.json` (full release schema, files + test key only, 5/5 negative cases); Neon owner-method check `results/V-10_neon_owner_method.md` |
| S3R1-02 H-2 and agent boundary | MAJOR | Canonical signed bytes over the exact HTTP body with tool and company in the string to sign; `E-AGENT-MALFORMED` first and NULL-safe checks; per-binding status; Inbox and Processed root versions; `FOR SHARE`/`FOR UPDATE` against revoke and root-change races; `E-RECEIPT-CONFLICT` instead of silent acceptance; unique, non-overlapping roots; same R0 H-2 predicates as the WSL path; copy mapping durable in Drive `appProperties` for V-05 | FD §2 FU-1, §3 FU-2; AD-03 | Test list in FU-1/FU-2; V-03/V-04/V-05 qualifications in the results |
| S3R1-03 Extraction and confirmation | MAJOR | K3 decides binding against the exact Processed copy of a source of the caller's company; SHA-256 preferred; contradictions and missing metadata → UNBOUND; MD5 never overrides; deterministic parser first; per-value method, version, locator and state. K1 start and the automation limit stated; manual/resume fallback; no AI scheduler. INT-015 versus INT-016: **Owner decision D-S3-01** requested (narrow wording); until decided, INT-015 applies literally | FD §3, §4, §13; AD-05 | — |
| S3R1-04 Settings and fiscal integrity | MAJOR | Allowed-key schema, identity, file id, hash and date validation; credential formats rejected; first import never auto-accepted; impact classes (sources and rules now material); `base_version` against stale/conflicting imports; roots re-validated at confirmation. Fiscal facts: identical rerun no-op, different content `E-FACT-CONFLICT` kept as exception; finalized periods; proposal ids validated | FD §5, §6 | — |
| S3R1-05 Backup scope, manifest, fidelity | MAJOR | Installation-level `backup_authority`; dedicated read-only BYPASSRLS role (creatable by the Neon owner role, checked); fixed search path, no other grants; registered key only. Keyset batches, no whole-table aggregate. Portable manifest TFAI-BACKUP-3 with per-part hashes and catalog fingerprints, completion marker written last, upload resume, immutable set ids, states COMPLETE / RESTORE_VERIFIED, retention keeps both newest. Sequence high-water marks. Decryptability proven only by decrypting in a drill. Same-account residual risk kept | FD §8 FU-7, §9; AD-06 | `db_probe/restore_probe_v2.py` |
| S3R1-06 Task-scoped financial safety | MAJOR | Pins (period, source set with SHA-256, Skill and rule-pack versions) and generation checked with the object version in the financial-write transaction; `TASK_STALE_REJECTED` audited; cancel/restart; R0 idempotency, approval binding and exceptions reused; AI-031 quarantine local to dependants | FD §7 FU-6 | — |
| S3R1-07 Evidence hygiene | MINOR | Tag failures kept visible and marked for repair before release; identifier exposure classified (identifiers only, no credentials, private repository, history not rewritten); AD-03, AD-05, AD-06, AD-08 and the RTM (44 R1 rows → FD rev 0.3 units) updated | Results §1, §5; ADR rev 0.3; RTM | — |

## 2. Answers adopted

- Q2: K4 byte custody plus K1 extraction from the exact verified copy, with deterministic parsers where applicable (FD §3, §4).
- Q3: full own hashing stays the R1 default; the Drive SHA-256 shortcut is not adopted in R1 (FD §3; AD-03).
- Q6 gate placement: recorded as recommended; no gate is treated as passed.

## 3. Independent drill (Q5, OD-040)

What ChatGPT asked for, and its state:

| Item | State |
|---|---|
| Release-migrated synthetic source and isolated target | Locally reproducible: `ops/install_local.sh` at the R0 tag for both; source populated by the R0 suite. On Neon: **open item OI-S3-05**, to be prepared in the QA test project |
| Supported-role restore procedure | `db_probe/restore_probe_v2.py` `restore()`; FD §9 |
| Synthetic file set and disposable test key | Generated per run by the script (key deleted at the end) |
| Explicit manifest | TFAI-BACKUP-3-PROBE, written with the set |
| Runnable test surface with negative cases | Setup, export, negative cases, restore and verify are separate functions in the script |

## 4. Owner questions raised

D-S3-01 (INT-015 versus INT-016); R1 implementation authorization; the pending test-Worker question (V-11, V-15); keeping the Neon QA project as the drill surface. These go to the Owner; none is decided here.
