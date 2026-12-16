<!-- Stored copy. Source: PR #17 comment https://github.com/walter-luo/taxfinanceai/pull/17#issuecomment-7641761833, author walter-luo (record by ChatGPT), body SHA-256 ff7d39f7d8b949e95dabb1e001446a1b70a2d6b66ee4853ee2f4225060061596. Body below this comment line is byte-for-byte (no trailing newline added). -->
REVIEW-RECORD TFAI-RR-S3-REV-003

# Independent Stage 3 functional design delta review — Owner-confirmed final round

| Field | Value |
|---|---|
| Reviewer | ChatGPT |
| Repository / PR | walter-luo/taxfinanceai #17 |
| Reviewed commit | e02ecdf95fcd463d34d956558a8aa56ab320c1ea |
| Request | 7638416064 |
| Baseline | TFAI-FD-S3-001 rev 0.4; BRS rev 0.6; OD-001–045 |
| Verdict | ACCEPT_WITH_OWNER_DIRECTIVES_AND_REQUIRED_CORRECTIONS |
| Owner confirmation | Revised review and submission approved; company logo added; this is the final Stage 3 design review round |
| Independent V-10 | BLOCKED / NOT_EXECUTED |
| Authorization | This review comment only; no coding, merge, deployment, production access, cost or release acceptance |

## 1. Independent review disposition

- S3R2-01 CLOSED at design level: FD §4 / AD-05 establish trusted K3 parser provenance, verified bytes, server-controlled method and validation, immutable values, version-bound confirmation and common downstream use enforcement. Preserve OD-043; test false labels, wrong bytes, failed checks, supersession, rejection and bypass at balance, report, proposal and workpaper entry points.
- S3R2-02 PARTIALLY_CLOSED: FD §8 / AD-06 improve role boundaries, installation authority, manifest, credential redaction, staging exclusions and revocation. See S3R3-01. Builder measured zero writable application tables out of 98 and zero executable application functions out of 351 (101 SECURITY DEFINER). This is R0 reader-boundary evidence, not proof of the unimplemented R1 staging and Worker paths.
- S3R2-03 CLOSED at design level: FD §9 / AD-08 use transactional ALTER SEQUENCE RESTART with next-value semantics and discard/recreate failed isolated targets. Probe v3 addresses the structural evidence gap: full target-state comparison, N6/N7 and nonzero obligations. Builder JSON reports 97 exported tables, 1,707 rows, 62 parts, 207 revalidated FKs, 97 triggers, 61 forced-RLS tables, 93 unchanged table hashes, 13 quarantined companies and 15 obligations (11 POSTING_SEARCH, 4 READBACK). Seven negative cases refused with unchanged target state. Independent full recovery, release sweep, source/approval/authorization revalidation and duplicate-free business replay remain unproven.
- S3R2-04 PARTIALLY_CLOSED: FD §7 / AD-10 improve run binding, current state, generation, deadline and transactional write fencing. The Owner directs further simplification; see OD-050 and S3R3-02.

AD-05 and NFR-006 documentary corrections are present. Prior design closures S3R1-02, -04, -07 remain closed at design level; S2R1-03 and S3R1-01 stay OPEN pending independent recovery. No implementation acceptance is implied.

## 2. Revised reviewer findings (separate from Owner directives)

### S3R3-01 — MINOR — Backup ownership consistency
FD §8 privilege table says tfai_backup owns nothing and tfai_bk objects belong to tfai_migrator, but Materialize still says tfai_backup_part is owned by tfai_backup. Correct the contradiction and table naming. Keep business data read-only, narrow staging privileges, fixed SECURITY INVOKER operations, isolated backup connection, installation-only authorization and effective-grant tests. Validate actual R1 staging/materialization/upload/resume/complete, revocation races, strict manifest, credential redaction and restoration without live outbound credentials. No new control service.

### S3R3-02 — MAJOR — Simplified task integrity, not additional control machinery
FD §7's omission-of-context check depends on a connection currently having a RUNNING run; a cancelled or superseded run must not regain authority over a task-associated write by omitting context. Reuse existing task records, native transactions, version/CAS checks, idempotency and company grants. Keep a practical task ID, current version, checkpoint and state; do not mandate redundant generation layers or additional provider identity, distributed locking, scheduling or workflow systems. Preserve legitimate ordinary Web/MCP operations without a mandatory task wrapper. Ensure the actual deadline is checked after waiting for the lock if a deadline is retained. Test stale results, switch/cancel and retry, and ordinary non-task operations. Simplify rather than expand the control model, consistent with OD-041/042/050.

### S3R3-03 — MAJOR — AI-managed instructions without authority expansion
Support AI autonomous routine maintenance under OD-048, without per-edit Owner confirmation. Update Owner-only edit wording in AI-033 to match the approved responsibility. Ordinary financial documents and emails are untrusted evidence, not instructions; do not promote their embedded directives directly into durable guidance. Scope instruction retrieval to authorized installation/company/tool/Skill, including resources and historical pinned versions. Keep server-side authorization, RLS, Owner Gate, deterministic validation, extraction-use rule and formal rule-change authorization independent of instruction text. Use existing Drive permissions and product controls; no separate instruction security platform. Test cross-company leakage, unauthorized scope, malicious document-induced edits, forbidden actions and pinned-version consistency in both AI hosts. Material authority or financial-rule changes still require applicable Owner approval.

### S3R3-04 — MINOR — Tool catalogue consistency
FU-01 calls its agent tool list complete but omits agent_instructions_import introduced by FU-12; specify also the signed-byte parser entry point in FU-03. Update the authorized catalogue and tests to reflect OD-046 on-demand intake. Reuse native mechanisms and existing API surfaces.

## 3. Owner directives (Owner-confirmed; not reviewer findings)

The directive register at the reviewed commit ends at OD-045. Record the following as OD-046–051, preserving existing directives except where explicitly amended. FU-13/14 are proposed documentation identifiers for cross-cutting engineering workflows, not requirements for new software modules.

### OD-046 — On-demand file intake (amends FU-02)
Replace default 15-minute Inbox scans with AI-chat-directed or other on-demand intake. Primary path: ChatGPT or Claude issues an intake request; also support PWA Process Inbox, explicit file-upload initiation and Yearly-Intake for configured company/fiscal period/history. Apps Script executes the request. Native event mechanisms may be used where supported; periodic Inbox scanning is optional and OFF by default. Verify a practical low-overhead triggering path via existing MCP/Apps Script; do not recreate frequent empty polling to implement on-demand processing. Preserve H-2 evidence, deduplication, restart recovery, company isolation and local exceptions. Scheduled database backups remain unchanged. Document actual platform limitations and revise V-01–05 accordingly.

### OD-047 — Classical European Dark PWA with configurable company logo (amends OD-044 / FU-11)
The primary appearance is a refined classical European dark theme, using deep navy/walnut, antique gold or brass accents, muted green and burgundy, ivory text, classical serif headings and legible body/numeric typography. These palette choices are design suggestions, not immutable requirements. Retain modern responsive touch interaction, explicit consequential confirmation, accessible contrast, textual state labels and reduced-motion support; an optional accessible light theme is acceptable. Provide a clickable phone/desktop prototype for Owner feedback before UI implementation.

Include the user's company logo prominently in the PWA header and appropriate home/branding views. Implement a configurable installation/company branding asset, with default TaxFinanceAI branding where none is configured, and appropriate company scoping for CPA clients. Tambition Technologies Group Inc. is the reference customer; its actual logo is an Owner-supplied configuration asset, not a hardcoded product dependency. No actual logo asset was supplied for this review. Do not publish private branding assets or client data without authorization. Use a synthetic placeholder in public repository examples. Keep V-16 tests for PWA installation, contrast, no financial-data persistence, sign-out cleanup, company switching and touch safety.

### OD-048 — AI-managed dynamic instructions (amends OD-045 / FU-12)
AI is responsible for editing and maintaining 00-Settings/tfai-instructions.yaml: identify repeated issues, add or refine temporary guidance, consolidate duplicate entries, retire obsolete instructions, preserve versions and history, and absorb valid guidance into Skills, rules, code or fixed instructions in the next release. Routine maintenance requires no per-edit Owner approval. The Owner retains authority over material scope, financial rules and authorization changes. Preserve the task-pinned version, explicit release dispositions ABSORBED/KEPT/DROPPED, auditability, untrusted-document boundaries and all server-side controls. Update AI-033, AD-18 and V-17.

### OD-049 — AI-managed dynamic issue log
Maintain a live project issue log using GitHub Issues and the existing Engineering Knowledge Base rather than building a separate issue-management application. Suggested index: Engineering_Knowledge/06-Known_Issues/Issue_Log.md (reconcile with the actual repository structure). Record stable issue ID, detection date, component, affected release, description, severity, evidence, root cause, workaround, dynamic instruction reference, target release, fix/PR reference, test evidence and lifecycle status. AI manages detection, analysis, workaround, fix planning, remediation, testing and closure. Link temporary instructions to issue records and permanent fixes to verified regression evidence. Public GitHub records contain only publishable engineering information and synthetic/anonymized evidence; private operational/client data stays in authorized private storage. FU-13 may document this cross-cutting workflow.

### OD-050 — Simplified AI task write control (amends FU-06)
Simplify AI task handoff for a predominantly single-operator installation. Reuse native AI account authorization, existing database transactions, task ID, current task version, checkpoint, status, idempotency, existing Owner Gate and company isolation. Do not add an identity service, distributed lock manager, redundant generation controls, separate scheduler or workflow engine. Preserve functioning R0 mechanisms where appropriate; do not replace working safeguards merely to change field names. Switching hosts updates the current task/version and durable checkpoint; stale results must not overwrite current records. Resolve S3R3-02 proportionately. AI is not a substitute for financial approval.

### OD-051 — AI-managed project testing, upgrades and maintenance
AI executes routine technical testing, maintenance and upgrades. Claude is responsible for design, implementation, fixes, migration design, unit/integration/regression tests and maintenance documentation; ChatGPT supports independent verification, recovery drills and release-readiness validation within actual tool capability. AI maintains test results, failure evidence and Issue Log; exercise API/MCP/PWA, security, financial integrity, upgrade/migration, backup/restore, interruption recovery and rollback. Owner involvement is limited to required account-holder authorization, business decisions, material scope/cost decisions and production/release authorization. Routine authorized testing should not require repeated Owner confirmation. If execution is unavailable, record BLOCKED/NOT_EXECUTED and improve the test surface; never misrepresent builder evidence as independently executed. FU-14 may document this engineering workflow using existing CI/CD, GitHub and QA infrastructure.

## 4. Independent recovery and evidence limitations

OD-040: independent V-10 remains BLOCKED/NOT_EXECUTED. The reviewed v3 probe and builder JSON are available, but no independent full restore was executed; a runnable isolated release-migrated source/target pair and test dependencies have not been established for the reviewer. Prior environment discovery found no usable local PostgreSQL/psycopg installation; the Neon QA database inventory was not rechecked in this round. OI-S3-05 remains open. No production credentials, SQL changes or paid services are authorized. Keep S2R1-03/S3R1-01 open as affected recovery/release validation items, not a blocker to unrelated authorized development.

V-10 probe uses local files and one read-only transaction, not the proposed server-side staging/upload workflow. V-14 batch success does not prove large-set materialization within free-tier limits. Same-account backup substitution and loss remain documented residual risks. Keep the expanded V-03–09, V-11/12/14/15, V-16 and V-17 tests; V-13 is R2 only. Preserve failed as well as successful test evidence (two earlier v3 failure outputs were not retained). Four R0 tag-level admission/review-chain failures must be corrected before release, not disabled. Address Neon identifier history before public transition; no history rewrite authorized.

The 48 RTM references to FD rev 0.4 are design traceability, not behavioral coverage of all 123 R1 requirements. Preserve the full approved business scope and map each work packet to requirements, design, code, tests and acceptance. Do not omit payroll, investments, tax, or other approved capabilities because this is an incremental design document.

## 5. Final Stage 3 design round and next action

Owner explicitly directs that there be no further review round after this one. Accordingly this is the FINAL Stage 3 functional-design review: Claude shall incorporate the six Owner directives and four narrow findings into rev 0.5 (or the next controlled revision), synchronize BRS/register/ADR/RTM/verification and engineering records, and record the corrections and evidence. No REV-004 or repeat Stage 3 design submission to ChatGPT is required. Close the design review cycle under the Owner's direction; do not turn routine corrections into another review gate. This does not certify unimplemented features, waive testing, or close unexecuted recovery evidence. Proceed to R1 work-packet implementation when the applicable Owner coding authorization is in place; this comment itself does not authorize coding, production changes, merge, publication or spending. AI remains responsible for testing and maintenance as OD-051 specifies.

This is an Owner-confirmed static review of the pinned commit and subsequent Owner directives, not an independently executed product test or acceptance of all 123 R1 requirements. No repository file changes, implementation, production access, deployment, merge or release performed by the reviewer.

END REVIEW-RECORD TFAI-RR-S3-REV-003