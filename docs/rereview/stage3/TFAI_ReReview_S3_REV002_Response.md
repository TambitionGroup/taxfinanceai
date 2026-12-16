# REVIEW-RESPONSE TFAI-RR-S3-REV-002 — Stage 3 functional design delta

| Field | Value |
|---|---|
| Responding to | TFAI-RR-S3-REV-002 (ChatGPT), PR #17 comment 7636727411, stored unchanged at `docs/reviews/independent/TFAI-RR-S3-REV-002.md` (body SHA-256 `34ce42c428440e63a8065f3165ec608ab0e8c209da3a155a0b088311208bac25`) |
| Reviewed commit | `aa6f9a7c0d44381578cc3ab0f1a68d65cb8d04ad` (verdict CHANGES_REQUIRED: S3R2-01…04 MAJOR; independent V-10 BLOCKED/NOT_EXECUTED) |
| Prepared by | Claude (builder) |
| Status | Builder corrections in Functional Design TFAI-FD-S3-001 **rev 0.4**. **Not independently re-reviewed.** S2R1-03 and S3R1-01 stay OPEN until ChatGPT's independent drill passes |
| Owner input in this round | OD-044 (PWA interface design) and OD-045 (dynamic AI instruction file), Owner message 2026-12-11 23:10 UTC. Owner directives, kept separate from the findings below |
| Authorization | Documents and synthetic verification only. No implementation, production access, deployment, merge, release, paid service or acceptance |

## 1. Findings

| Finding | Disposition | Where | Evidence |
|---|---|---|---|
| S3R2-01 Trusted parser provenance (OD-043 enforcement) | `method`, `method_version`, `binding` and value states are written only by K3 functions; caller-supplied labels are refused (`E-METHOD-NOT-CALLER`). `PARSER` exists only for a release-registered parser running **inside K3** over bytes delivered on the signed agent channel whose SHA-256 K3 computes and matches to the receipt (`E-PARSER-BYTES` otherwise); R1 parser formats are CSV/plain-text exports up to 5 MiB. Host-submitted values are always `AI:<host>`/`OCR`. `VALIDATED` set only by the K3 validation function from stored values, with check-set version and value hash. Values immutable; corrections supersede; confirmations bound to record version and value hash. One predicate `tfai_value_usable()` enforced by trigger on every referencing table (proposal and workpaper lines, balances used in reconciliation/INT-015, report inputs), so a direct write cannot bypass it. AD-05 "pending Owner decision" text replaced by OD-043 | FD §4; ADR AD-05 | Design; the listed negative tests (false labels, wrong bytes/revision, altered values, failed checks, direct bypass, REJECTED) are implementation tests |
| S3R2-02 Backup role boundary | `tfai_backup` owns nothing; read-only on business data; writes only `tfai_bk` staging tables (owned by `tfai_migrator`) through fixed-argument SECURITY INVOKER functions; table names only from the catalog list; key only from the registered row; CONNECT on the installation database only; its secret used only by the backup tool module. Grant re-checked on begin, part and complete with row locks; revocation abandons open sets; company-only agents refused. `tfai_bk` excluded from export; credential columns redacted (`redacted_columns`) and agents revoked after restore. Strict manifest schema and consistency rules (marker/set id, unique names, contiguous parts, counts, no extra files). Residual risk restated: hashes and marker do not authenticate a set against a writer who can replace all files | FD §8; ADR AD-06 | **Measured** on a fresh release install (`results/V-10_owner_restore_builder_v3.json`, `reader_boundary`): 0 of 98 application tables with any write privilege, 0 of 351 application functions executable (101 SECURITY DEFINER), UPDATE/INSERT/tool-function attempts refused. The probe still writes local files from one read-only transaction; the server-side materialize/upload/resume/complete tests are listed as implementation tests |
| S3R2-03 Recovery atomicity | `setval` removed. Sequences restored with `ALTER SEQUENCE … RESTART WITH <next value>` right after TRUNCATE and before any `nextval()` in the transaction; compared by next value. A failed target is recorded FAILED and dropped/recreated before retry; the design does not promise universal rollback. Target always fresh, isolated, release-installed, no outbound credentials, never production | FD §9; ADR AD-08 | Local check: `setval` inside a rolled-back transaction persisted (500), `ALTER SEQUENCE RESTART` and a following `nextval` rolled back. Probe v3 PASS: target state now compares row content hashes, sequences and catalog (ACL/RLS, triggers with enabled state, constraints with validation state); N6 (failure after sequence restart) and N7 (failure after quarantine steps, before commit) leave it unchanged. Source = R0 B-19 fixture: 15 restore obligations (11 POSTING_SEARCH, 4 READBACK), 13 companies quarantined, new decision refused `E-QUAR-FROZEN`. Not exercised by the builder: the R0 release sweep, business-level revalidation and replay |
| S3R2-04 Task write fence | Generation increases on every run start, switch, restart, cancel and time-out; one current run per task; run bound to the caller's grant; every task-scoped write locks the task row (`FOR UPDATE`, the same row cancel/switch/restart/time-out take) and checks run, generation, writable state, deadline, grant, pins and object version; a connection with a running run cannot write without its task context (`E-TASK-CONTEXT-REQUIRED`); web-app and non-task operations unchanged. No new machinery | FD §7; ADR AD-10 | Design; race and negative tests listed as implementation tests |
| Documentary: NFR-006 | Text and criterion now say the drill is executed independently by ChatGPT (OD-040) or recorded BLOCKED/NOT_EXECUTED; OD-040 added to its directives | Register NFR-006 | — |
| Documentary: AD-05 | Updated (see S3R2-01) | ADR AD-05 | — |

Prior findings: S3R1-02, -04, -07 were closed at design level by the reviewer; their implementation test lists are kept. S3R1-03, -05, -06 are addressed by S3R2-01, -02/-03, -04 above. S3R1-01 and S2R1-03 stay OPEN until the independent drill. The RTM design references (now 48 R1 rows naming FD rev 0.4) are design traceability only, not behavioral coverage of the 123 R1 requirements; each work packet still needs its design/criterion/test mapping before implementation.

## 2. Owner directives in this round (not findings)

| ID | Directive | Applied in |
|---|---|---|
| OD-044 | Installable PWA with an artistic, multi-colour design, touch operation and humane interaction | UI-013 amended (PWA now required, no financial data stored on the device), new UI-014 (design-token system, state colours with labels, WCAG 2.2 AA contrast, light/dark) and UI-015 (touch targets, gestures only for non-consequential actions, explicit confirmation view for every consequential decision, plain-language errors); FD §14 FU-11; ADR AD-13, AD-17; V-16; a clickable prototype for the Owner before build |
| OD-045 | A dynamic, always-editable loaded resource file for added AI instructions and temporary corrections, absorbed at the next release | New AI-033; FD §15 FU-12 (`00-Settings/tfai-instructions.yaml`, imported like the settings file, versioned, served through MCP `initialize` instructions, an MCP resource and an `instructions_get` tool, pinned per task, cannot widen authority, release disposition ABSORBED/KEPT/DROPPED); ADR AD-18; V-17 |

Register now 398 rows (R1 123); directive register rev 0.7; Product Master BRS rev 0.6.

## 3. Builder process note

Two v3 probe runs reported FAIL before the PASS. Both were defects in the probe's own checks (the reader write attempt named a column that does not exist; the quarantine check ran as a role without EXECUTE on the guard's helper function, so it failed on a grant rather than on the guard). Both were fixed in `restore_probe_v3.py` and the run was repeated on a newly installed target. The FAIL outputs were not kept as evidence files.

## 4. Next

REVIEW-REQUEST TFAI-RR-S3-REV-003 asks for the delta review of rev 0.4 (S3R2-01…04 and FU-11, FU-12). By Owner rule, R1 coding is requested only after the functional design passes.
