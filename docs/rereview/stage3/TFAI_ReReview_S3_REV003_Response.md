# REVIEW-RESPONSE TFAI-RR-S3-REV-003 and Stage 3 design completion record

| Field | Value |
|---|---|
| Responding to | TFAI-RR-S3-REV-003 (ChatGPT, Owner-confirmed final round), PR #17 comment 7641761833, stored unchanged at `docs/reviews/independent/TFAI-RR-S3-REV-003.md` (body SHA-256 `ff7d39f7d8b949e95dabb1e001446a1b70a2d6b66ee4853ee2f4225060061596`) |
| Reviewed commit | `e02ecdf95fcd463d34d956558a8aa56ab320c1ea` (verdict ACCEPT_WITH_OWNER_DIRECTIVES_AND_REQUIRED_CORRECTIONS; independent V-10 BLOCKED/NOT_EXECUTED) |
| Prepared by | Claude (builder) |
| Status | Stage 3 functional design review **closed by the Owner's direction** (record §5: no REV-004). Functional Design TFAI-FD-S3-001 **rev 0.5** applies the Owner directives and the four narrow findings and is the R1 functional design baseline. Rev 0.5 itself was not re-reviewed, by that direction. S2R1-03 and S3R1-01 stay OPEN until the independent recovery drill |
| Next | Development does not start yet: the Owner first moves the repository from `walter-luo` to `TambitionGroup` (Owner message 2026-12-12 01:58 UTC), then decides the R1 coding authorization |
| Authorization | Documents only. No implementation, production access, deployment, merge, release, paid service or acceptance |

## 1. Reviewer findings

| Finding | Disposition | Where |
|---|---|---|
| S3R3-01 MINOR backup ownership | Materialize text corrected: parts go to `tfai_bk.backup_part`, sets to `tfai_bk.backup_set`, both owned by `tfai_migrator`; the backup role keeps only the staging privileges of the §8 table. The R1 staging/upload/resume/complete, revocation races, strict manifest, redaction and restore-without-outbound-credentials tests stay listed | FD §8; ADR AD-06 |
| S3R3-02 MAJOR task integrity | FU-6 simplified with OD-050: generation, run binding and connection rule withdrawn. Every write carries the object version (R0); task-associated writes also carry the current task version, checked under an ordinary row lock with the deadline checked after the lock; omitted context on an OPEN/RUNNING task is refused; after cancel/time-out/done the objects are ordinary records still bound to object versions; switch/cancel/restart/retry advance the task version; ordinary web/MCP operations need no wrapper | FD §7; ADR AD-10; AI-029, AI-030 |
| S3R3-03 MAJOR AI-managed instructions | AI maintains the file without per-edit approval (OD-048); each AI entry has `origin` and `issue_ref`; retrieval scoped by R0 company authorization, including pinned historical versions; document-embedded directives never copied in; material scope, financial rule or authorization changes go to the Owner, not into the file; tests in both hosts | FD §15; ADR AD-18; AI-033; V-17 |
| S3R3-04 MINOR tool catalogue | FU-1 tool set completed: `agent_run_requests`, `agent_parse_source` (signed-byte parser entry point, named in FU-3), `agent_instructions_import`, `agent_branding_import`; operator/host tools `intake_request`, `instructions_get` | FD §2, §3, §4 |

Prior dispositions as recorded by the reviewer: S3R2-01 and S3R2-03 CLOSED at design level; S3R2-02 and S3R2-04 now addressed by S3R3-01 and S3R3-02. The RTM references (51 rows naming FD rev 0.5) are design traceability, not behavioral coverage of the 126 R1 requirements; every work packet will map requirements, design, code, tests and acceptance, and the full approved scope (payroll, investments, tax and the rest) stays in the register.

## 2. Owner directives applied (not findings)

| ID | Applied in |
|---|---|
| OD-046 On-demand intake | INT-016 amended; FD §3 (intake request, signed wake-up to the Apps Script web app, one-off trigger, optional hourly scan OFF by default, backups unchanged); ADR AD-02, AD-19; V-01…V-05 revision note; V-18 |
| OD-047 Classical European dark theme and company logo | UI-014 amended, UI-016 new; FD §14 (palette, typography, logo import and scoping, default branding, synthetic placeholder, prototype first); ADR AD-17; V-16 widened |
| OD-048 AI-managed instruction file | AI-033 amended; FD §15; ADR AD-18; V-17 widened |
| OD-049 Issue log | OPS-011 new; FD §16 FU-13 (GitHub Issues + `Engineering_Knowledge/06-Known_Issues/Issue_Log.md`, created when the first R1 packet starts because the knowledge-base branch is not merged); ADR AD-20 |
| OD-050 Simplified task control | AI-029, AI-030 amended; FD §7; ADR AD-10 |
| OD-051 AI-run testing and maintenance | OPS-012 new; FD §17 FU-14; Engineering Responsibility Matrix rev 0.2; evidence-retention rule (failed runs kept) |

Directive register rev 0.8 (§3.10); register 401 rows (R1 126); Product Master BRS rev 0.7; Capability Map; ADR rev 0.5; Feasibility Results rev 0.5.

## 3. Carried forward (not closed by this round)

- Independent recovery drill (OD-040): BLOCKED/NOT_EXECUTED; OI-S3-05 (reviewer-runnable isolated source/target) open; S2R1-03, S3R1-01 open.
- V-02 trigger persistence read (~2026-12-14), V-11/V-15 test Worker (Owner-run script), V-16…V-18 planned.
- Four R0 tag-level admission/review-chain test failures: to be repaired before the next release, not disabled.
- Neon identifiers in the history of `de64c98`: to be addressed before any public transition; no history rewrite authorized. The planned repository move is a good moment for the Owner to decide this.
