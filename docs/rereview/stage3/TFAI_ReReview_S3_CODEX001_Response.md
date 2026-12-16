# REVIEW-RESPONSE to TFAI-RR-S3-CODEX-001

| Field | Value |
|---|---|
| Review | TFAI-RR-S3-CODEX-001 (Codex, independent), branch `docs/codex-s3-review-001` at `778aac1`, file `docs/reviews/independent/TFAI-RR-S3-CODEX-001.md` (not modified) |
| Reviewed baseline | TFAI-FD-S3-001 rev 0.5 at `06d23c0` |
| Disposition received | CHANGES_REQUIRED: BLOCKING CX-03…CX-06, MAJOR CX-07…CX-17, MINOR CX-18; CX-01 and CX-02 cancelled by the Owner |
| Owner instructions | Consolidated Owner instructions of 2026-12-12 13:25 UTC, recorded as OD-052…OD-057 (directive register rev 0.9) |
| Response by | Claude (builder). Builder evidence only; nothing here is independent verification or acceptance |
| Outputs | FD rev 0.6; `TFAI_Backup_Disaster_Recovery_Design.md`; `TFAI_R1_Work_Packet_Plan.md` and `TFAI_R1_Work_Packet_Map.csv`; `TFAI_R1_Readiness_Statement.md`; `prototype/`; governing documents (register rev 0.9, RTM, BRS rev 0.8, Architecture rev 0.3, ADR rev 0.6, component allocation, acceptance inventory, feasibility results rev 0.6, responsibility matrix, roadmap) |
| Next review | None by Owner direction (OD-057): no new Stage 3 review round. Independent verification happens per work packet and in the recovery drill |

Status words: **CANCELLED** (Owner withdrew the finding), **CLOSED IN DESIGN** (the design answers the finding fully; implementation tests still have to pass), **CLOSED IN DESIGN, EVIDENCE PARTIAL** (design answered and part of it executed by the builder on synthetic data), **OPEN** (not answered, with the reason).

## Summary

| ID | Severity | Status | Where |
|---|---|---|---|
| CX-01 | — | CANCELLED by the Owner (OD-052) | FD §26 FU-23 |
| CX-02 | — | CANCELLED by the Owner (OD-053) | FD §26 FU-23 |
| CX-03 | BLOCKING | CLOSED IN DESIGN | FD §18 FU-15 |
| CX-04 | BLOCKING | CLOSED IN DESIGN | FD §7 FU-6 |
| CX-05 | BLOCKING | CLOSED IN DESIGN, EVIDENCE PARTIAL (V-19 run 7 PASS, local PostgreSQL 17) | BDR §2–§4; FD §2, §8 |
| CX-06 | BLOCKING | CLOSED IN DESIGN, EVIDENCE PARTIAL (V-19 run 7 PASS) | BDR §9–§10; FD §2, §9 |
| CX-07 | MAJOR | CLOSED IN DESIGN | FD §15 |
| CX-08 | MAJOR | CLOSED IN DESIGN | FD §5 |
| CX-09 | MAJOR | CLOSED IN DESIGN | FD §3 |
| CX-10 | MAJOR | CLOSED IN DESIGN | FD §4 |
| CX-11 | MAJOR | CLOSED IN DESIGN | FD §19–§21 |
| CX-12 | MAJOR | CLOSED IN DESIGN | FD §22–§24 |
| CX-13 | MAJOR | CLOSED IN DESIGN | FD §25 |
| CX-14 | MAJOR | CLOSED IN DESIGN, EVIDENCE PARTIAL (states, lost-notice reconciliation in V-19) | BDR §3, §4, §12 |
| CX-15 | MAJOR | CLOSED IN DESIGN; free-tier figures are vendor facts plus synthetic measurements, real-scale measurement open (WP-09a) | BDR §6, §7; FD §3, §4 |
| CX-16 | MAJOR | CLOSED IN DESIGN; prototype delivered for the Owner's look | FD §14; `prototype/` |
| CX-17 | MAJOR | CLOSED IN DESIGN | FD §17 |
| CX-18 | MINOR | CLOSED (documents corrected) | FD header, §2, §7; Architecture rev 0.3; component allocation |

Counts: 18 findings. Cancelled 2. Blocking 4 of 4 closed in design (2 with partial builder evidence). Major 11 of 11 closed in design. Minor 1 of 1 closed. Open: 0 findings; open verification items are listed in the readiness statement (§5 there).

## Owner decisions (not findings)

**CX-01 (CPA authorization approval) — CANCELLED, OD-052.** CPA authorization is record-keeping only: document, company association, reference and history. No approval, activation or per-transaction workflow. SET-013, SET-014 and GATE-006 amended in the register (old text kept in `Text_Change`); OD-025 and OD-028 marked "amended by OD-052" in the directive register. Financial confirmations and the Owner Gate are unchanged. Design: FD §26. Test: AT-063.

**CX-02 (customer AI provider selection) — CANCELLED, OD-053.** No customer AI choice. The operator uses the supported hosts. Kept: per-connection authentication, revocation, company isolation; switching hosts never widens access. AI-026, AI-032 and NFR-018 amended (NFR-018 REDUCED), AD-11 amended.

## Blocking findings

### CX-03 — financial dependency invalidation

- **Evidence checked.** FD rev 0.5 §4 checks `tfai_value_usable` only when a line is written; §6 has no rule for results computed earlier. R0 has no dependency table. The review's example (10,000 → 9,500) is correct.
- **Root cause.** No record of which result used which input version, so a later change cannot reach earlier results.
- **Solution.** FU-15: `tfai_dependency` edges written by K3 in the consumer's transaction; `dep_state` CURRENT, STALE, BLOCKED on every consumer table; a recursive walk in the producer's transaction marks transitive consumers; `tfai_dep_check` revalidates at approval, batch approval, formal export, reconciliation completion, year-status finalization and posting instructions. Recompute creates a new consumer version; approved items become APPROVED_STALE with a correction draft; finalized periods are never recomputed (POST_FINALIZATION_CHANGE exception). OD-043 is kept.
- **Simpler alternative considered.** Revalidation only at use points (no propagation): rejected as the only mechanism because the operator would not see that a report has gone stale until trying to use it; kept as the second line.
- **Transaction rules, states, failure handling, tests, limits.** FD §18. Tests: AT-056. Limitation: dependencies on facts outside the system are not tracked.

### CX-04 — writes after cancellation or timeout

- **Evidence checked.** FD rev 0.5 §7 point 4: after CANCELLED, objects become ordinary records; the cancel raises only the task version. The review's 5→6 / object 3 example is correct.
- **Root cause.** Termination did not change the versions of the task's open objects.
- **Solution (OD-050 kept; no lease or generation manager).** Detach bump: the cancel, timeout, done or host-switch transaction raises the object version of each open object of the task. Lazy timeout returns `E-TASK-STALE` as a committed result. New objects need task id, task version and idempotency key. WAITING_OPERATOR accepts operator operations only (`E-TASK-WAITING`). Check order under the task row lock fixed.
- **Tests.** Both orders of cancel and submit, timeout while waiting for the lock, host switch, duplicate submit, re-read and edit after cancel, AI write in WAITING_OPERATOR; AT-064. FD §7.

### CX-05 — backup privileges not executable

- **Evidence checked.** Confirmed in R0: `api/sql/b11a_maintenance.sql:32-39` grants EXECUTE on `tfai_backup_lock_key()` only to `tfai_app` and `tfai_migrator`; FOR SHARE needs UPDATE privilege. V-10 v3 did not exercise the begin/part/complete path.
- **Root cause.** The rev 0.5 role design mixed read-only business access with SECURITY INVOKER functions that needed privileges the role could not have.
- **Solution.** NOLOGIN definer owner `tfai_bk_owner` (BYPASSRLS, `pg_read_all_data` WITH INHERIT TRUE, CONNECT, EXECUTE on the fence key only) owns the SECURITY DEFINER `tfai_bk.*` functions with a fixed search path; the login `tfai_backup` (NOBYPASSRLS) can only EXECUTE five functions; agent authority by shared advisory lock, revoke exclusive; single staged set enforced by a unique partial index; capacity pre-check. AD-06 amended. BDR §2–§4.
- **Evidence (builder, synthetic, local PostgreSQL 17).** V-19 run 7 PASS: login has 0/104 table privileges and 0/351 application functions; direct reads and writes refused; READ COMMITTED, company-only agent, fence held, concurrent begin, open set, unreleased set, wrong Drive report and revoked agent all refused; snapshot consistency under 118 concurrent writes (1,135 audit rows at the snapshot = 1,135 in the set); revoke during an open set → ABANDONED. Runs 1–6 failed and are kept; runs 2–4 found the CONNECT and inherit-option requirements now in the design.
- **Not yet covered.** Execution on Neon, the real K4/Drive path, the K2 secret separation test (WP-09a).

### CX-06 — identity and sessions after restore

- **Evidence checked.** Confirmed in R0: `tfai_channel_key.key` NOT NULL length 32 (`h2_r24_corrections.sql`); web login and session tables (`h2_i5_admission.sql`); `tfai_web_session_verify` checks `deploy_epoch` (`h2_r22_corrections.sql:206-217`); `tfai_connection`, `tfai_invitation`, `tfai_instance` epochs.
- **Root cause.** Rev 0.5 proposed exporting credential columns as NULL (violates NOT NULL) and changed only `instance_epoch`.
- **Solution.** Table classes (BUSINESS_HISTORY, REINIT, session, nonce, call, CREDENTIAL, STAGING); credential and session tables are not exported and stay empty; REINIT tables are restored then neutralized (connections revoked, unconsumed invitations expired, `deploy_epoch + 1`, new instance epoch); the operator registers a new channel key and agent; agent secrets moved to `tfai_agent_secret`. AD-08 amended. BDR §9.
- **Evidence (builder).** V-19 run 7 restore and verify: excluded tables 0 rows; 39 connections revoked, 1 invitation expired, 0 open; deploy epoch 2; no source web token verifies; catalog equal; 207/207 foreign keys validated; quarantine 13 companies; new channel key accepted; tampered part, extra file and second restore refused.

## Major findings

**CX-07 — dynamic instructions.** Accepted. OD-048 kept. Shared entries refused if they contain company data; company entries served by company authorization; provenance (agent, Drive revision, last modifying user, K4 run, diff, issue); retirement and reversion as new versions; financial rules and permissions server-side. FD §15. Tests added to V-17.

**CX-08 — settings.** Accepted. Unified strict schema with profile, ledger, sources, rules, Skills, reports and branding; materiality always against ACCEPTED; first import always pending (the rev 0.2 spike's auto-accept is superseded); impact list through FU-15; CPA document is not a setting. FD §5.

**CX-09 — intake requests.** Accepted. `tfai_intake_request` (coalesced per company and scope hash) and `tfai_intake_item`; wake-up retries without a scheduler; end-of-run recheck for lock conflicts; time-budget estimate per file; lost-response handling per step; root move, revoke, common-parent UNASSIGNED report, cancel. FD §3.

**CX-10 — file formats.** Accepted. Per-format table (CSV/TXT parser; XLSX via Drive conversion to a derived CSV with a derivation record, parsed by K3; DOC/DOCX text with the original kept; DOCM text only; ZIP members registered with guards; PDF and images by the AI host with confirmation). The XLSX choice is the builder's within OD-043 and is marked as such. FD §4.

**CX-11 — annual accounting cycle.** Accepted. FU-16 (modes, expected documents, coverage report, opening baseline, year status and close checklist), FU-17 (accounts by internal id and last four digits, statement chain, five matching passes, tolerance never over materiality, bank-only, ledger-only, timing, FX with evidence or approved rate, report), FU-18 (GL, TB, aging, COA snapshots; comparison; direct-change detection; CPA BOOK versus TAX_ONLY; correction loop to VERIFIED_IN_LEDGER). The review's cross-year scenario becomes the WP-10 fixture. No automatic payment, filing, posting or sending.

**CX-12 — AP, tax history, exceptions.** Accepted. FU-19 (AP fields, duplicate keys, AP-003 classes, payer by evidence, UNRESOLVED_REMUNERATION), FU-20 (filed years as reference, never rewritten), FU-21 (one exception model with dependency scope; HIGH/CRITICAL block only dependents).

**CX-13 — AI handoff and tool contract.** Accepted. External host path separated from the frozen internal runtime; checkpoint content including cumulative budget; one schema definition per tool generating MCP, web and database checks. FD §25.

**CX-14 — backup completion and recovery.** Accepted. States MATERIALIZED, UPLOADING, COMPLETE, RELEASED, ABANDONED, RESTORE_VERIFIED; lost notice reconciled from the Drive marker (V-19); protection of newest COMPLETE and RESTORE_VERIFIED; the drill decrypts every part and checks lineage, ledger, approvals and replay; RPO 24 h and RTO 2 working days measured in WP-09. BDR §3, §4, §11, §12.

**CX-15 — free tier.** Accepted. Vendor facts re-read 2026-12-11/12 (Neon Free: 1 GB per project, 5 GB egress per month, 100 CU-hours); limits per run and per file; capacity pre-check, skip-unchanged, egress budget, zero-cost attended fallback; no automatic purchase. Real-scale figures are measured in WP-09a and WP-10. BDR §6, §7; FD §3, §4.

**CX-16 — PWA.** Accepted. All UI-011/012 views and operations without AI, batch and defer, company-switch rules (abort, drop mismatched responses, close decision views). Clickable prototype in `prototype/` for the Owner before UI work. FD §14.

**CX-17 — engineering evidence.** Accepted. Evidence record fields, FAIL records kept, GitHub Issues primary, QA entry, upgrade and rollback scripts, R0 baseline record stays open until WP-00 repairs it. FD §17.

## Minor finding

**CX-18 — document consistency.** Accepted. FD header now names Results rev 0.6; one tool list (FD §2) replaces the inconsistent lists, "new generation" removed; Architecture rev 0.3 §4.1 (on-demand wake-up instead of polling), §4.2 (binding by K3 per AD-05) and §4.4 (VERIFIED replaced by COMPLETE/RESTORE_VERIFIED, single Neon set); component allocation gains AI-033, UI-014…UI-016, OPS-011, OPS-012 and NFR-020. The release check of FD §25 compares IDs, tools, release assignment and acceptance references automatically from WP-00 on.

## Points where the builder chose differently from the review's wording

| Review suggestion | Builder choice | Reason |
|---|---|---|
| CX-05: a restricted role holding only the permissions for fixed checks and locks | Two roles: a NOLOGIN definer owner and a login with EXECUTE only | Equivalent intent; a login with no table privilege at all is a smaller surface and was measured |
| CX-09: K3 keeps request state, triggers only wake | Same, plus wake-up retry on the next touching call instead of any timer | No scheduler (OD-041, OD-050) |
| OD-055 point 5 alternative: controlled client exports from one snapshot to Drive | The R0 Operator CLI backup (`operations/backup.py`) as the attended fallback | Already built and tested in R0; zero cost; needs no new client |
