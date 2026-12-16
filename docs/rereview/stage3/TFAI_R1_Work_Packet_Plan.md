# TaxFinanceAI — R1 Work-Packet Plan (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-R1-WPP-001 |
| Revision | 0.2 (2026-12-16): re-baseline v1.0. R1 split into R1a (WP-00, WP-01, WP-09a, WP-02, WP-03) and R1b (WP-04…WP-08, WP-09b, WP-10, WP-11) by Owner decision D-12; Owner requirements OR-01…OR-13 (OD-058…OD-070) added to the packets (§3.0); new WP-11 compliance calendar; settings by PWA form instead of YAML files (D-05). Earlier: 0.1 (2026-12-12) |
| Prepared by | Claude (builder) |
| Status | PROPOSED plan. No work packet is authorized. The repository has moved to its new organization; coding starts only after the Owner approves baseline v1.0 (D-13) and authorizes the packet (OD-057) |
| Baseline | TFAI-FSD-1.0 (which consolidates FD-S3-001 rev 0.6 with the OR amendments); TFAI-BDR-S3-001 rev 0.1; register rev 1.0 (R1 = R1a + R1b; counts in §5) |
| Map | `TFAI_R1_Work_Packet_Map.csv`: every R1 requirement → FD-S3 reference → work packet → release (R1a or R1b) → FSD 1.0 units. Acceptance criteria per requirement: `docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv` (FSD 1.0 Part D) |
| Numbering note | §3 below keeps the rev 0.1 packet text; FD references "FD §n" point to FD-S3-001 rev 0.6, which FSD 1.0 carries as its Annex B. Release names in rev 0.1 text use the old numbers (roadmap rev 0.7 §0): "R2" mail intake is now R3 |

## 1. Rules that apply to every packet

- **Branch and PR.** One branch and one draft PR per packet, based on the newest merged packet; no merge without Owner authorization (OPS-004).
- **Data.** Synthetic fixtures only. No real client records, credentials, Drive or Neon identifiers in Git. The full reachable history is scanned before each handoff.
- **Evidence.** Each test run produces an evidence record (FD §17: SHA, requirement IDs, WP, executor, environment, command, expected, actual, PASS/FAIL/BLOCKED/NOT_EXECUTED, output location, issue and retest). Failed runs are kept. Builder evidence is never presented as independent.
- **Regression.** Each packet runs the full R0 suite plus every earlier packet's tests on the local PostgreSQL 17 cluster and, where the packet touches the Worker or Neon behaviour, on the QA Neon project and QA Worker.
- **Completion condition (common).** All packet tests PASS with records; R0 suite has no new failure; RTM rows of the packet's requirements updated with code and test references; migration applies on a fresh install and on a copy of the previous packet's database; no requirement of another packet regressed; PR description lists open items.
- **Upgrade safety.** Each migration is forward-only, transactional where PostgreSQL allows, and is tested on synthetic data from the previous release (R0 fixture) before the PR.
- **Backup early.** WP-09a runs right after WP-01 so every later packet's schema is covered by the backup and restore tests from the start.
- **Scope guard (OD-058).** From WP-00 on, the CORE-016 guard test runs in every packet: no tool, web operation or scheduled job files, posts to the external ledger or initiates a payment.
- **Field rules (OD-061).** Every new input field has one row in `docs/design/TFAI_PWA_Field_Rule_Table.csv` before the packet that adds it is handed off; K3 and the PWA read the same rule (UI-017).
- **Daily Log (OD-060).** Every work session on a packet reads the Daily Log at its start and appends an entry at its end (OPS-013). The Daily Log is a Google Doc in the Owner's Drive, never in the repository.

## 2. Sequence

```
R1a:  WP-00 ─► WP-01 ─► WP-09a ─► WP-02 ─► WP-03
                                              │  (R1a release: authorization, deployment, acceptance)
R1b:                                          ├─► WP-04 ─┬─► WP-05 ─┐
                                              │          ├─► WP-06 ─┤
                                              │          └─► WP-11 ─┤
                                              └─► WP-07 ────────────┼─► WP-08 ─► WP-09b ─► WP-10
```

R1a and R1b are separate releases (roadmap rev 0.7): R1a ends after WP-03 with its own release record, deployment and acceptance. WP-07 can run in parallel with WP-04…WP-06 after WP-03. WP-11 (compliance calendar) needs the fiscal periods and settings of WP-01 and WP-04. WP-08 (PWA) starts after the Owner's comments on the prototype and needs the APIs of WP-02…WP-07 and WP-11.

## 3. Work packets

### 3.0 Additions in rev 0.2 (Owner requirements OR-01…OR-13)

The packet tables below keep their rev 0.1 text. This table adds the re-baseline items; the map (`TFAI_R1_Work_Packet_Map.csv`) is the authoritative requirement list, and FSD 1.0 Part D gives every criterion.

| Packet | Release | Added requirements | Added deliverables | Added acceptance |
|---|---|---|---|---|
| WP-00 | R1a | CORE-003 (amended scope), CORE-016, SET-002 (one role), OPS-013 | Scope guard test over the tool catalogue, Worker routes and scheduled jobs; DRAFT marker rule; constraint that every membership role is OWNER; Daily Log template file (empty) and status-view link | AT-065; AT-067; AT-078 R1a milestone (role constraint) |
| WP-01 | R1a | SET-001, SET-012, SET-013, SET-014, GATE-006 as amended by OD-070; NFR-013 as amended by OD-068; OPS-014; UI-017 (rule file and K3 part) | OR-13 cleanup per the D-04 disposition table (invitation and membership tools removed, roles frozen at OWNER, client-company creation merged); company settings by PWA form with K3 authoritative and a generated Google Doc rendition (D-05) instead of `tfai-company.schema.json`/YAML files; instance documents as Google Docs; field rule file loaded by K3 | AT-069; AT-068 R1a milestone; AT-078 R1a milestone; no self-deletion test (AT-075 part) |
| WP-09a | R1a | OPS-015, OPS-016 | Owner reset, archive and delete of one company: backup first, verification, preview, second confirmation, one transaction, reset log (FSD 1.0 FU-33) | AT-075 |
| WP-02 | R1a | INT-018 | Google-native export (Docs to DOCX and PDF, Sheets to XLSX) hashed per Drive revision | AT-066 (Google-native part) |
| WP-03 | R1a | INT-001, INT-015 (amended), INT-017, BNK-003 (amended), DOC-005 (amended), NFR-021 | EML container parsing without remote fetch; image-region confirmation for OCR and AI-read amounts; balance and continuity checks that confirming values cannot clear; figure trace store and E-TRACE-MISSING | AT-066; AT-074 R1a milestone |
| WP-06 | R1b | LED-010 | GL_DETAIL snapshot from the Wave report export with a registered column mapping | AT-077 input fixture (GL detail import) |
| WP-08 | R1b | UI-014 (simplicity), UI-016 (logo upload), UI-017 (PWA part), UI-018, SET-015 | Input filtering on beforeinput and paste with IME safety; field hints and messages; logo upload with signature check; company selector for 100 companies | AT-068; AT-070; AT-078 |
| WP-11 | R1b | TAX-026, TAX-027, TAX-028 | New packet, see below | AT-072 |
| WP-10 | R1b | — | Scenario extended with the R1a and R1b additions | AT-074 (full, R1 outputs) |

### WP-00 Engineering base

| Item | Content |
|---|---|
| Objective | A clean, evidence-ready base for R1 on the moved repository |
| Requirements | REL-005, OPS-002, OPS-004, OPS-007, OPS-008, OPS-011, OPS-012 |
| FD | §16 FU-13, §17 FU-14 |
| Dependencies | Repository moved; R1 coding authorization; project instructions updated from the DEV-06A/Django text (stale) to the Worker/Neon baseline |
| Data model | None (release records as files) |
| Interfaces | `release/upgrade.sh`, `release/rollback.sh`, evidence record JSON schema, tool-contract check skeleton (FD §25) |
| Deliverables | Repaired R0 review-chain evidence and a clean R0 run at the R1 base commit; issue-log index; evidence-record schema and writer; release record template (OPS-007); upgrade and rollback scripts; ID-consistency check (register, RTM, FD map, tests) |
| Acceptance | R0 suite at base: 0 failed; upgrade R0 → R0+empty migration and interrupted upgrade with rollback PASS on the QA project; ID check PASS |
| Fixtures | R0 synthetic fixture database |
| Regression | Full R0 suite |
| Completion | Common conditions; R0 baseline record closed by a new clean record (the old FAIL record kept) |

### WP-01 Company configuration, settings and isolation

| Item | Content |
|---|---|
| Objective | Company profile and settings file with confirmation rules; single-operator model; CPA authorization record; last-four account rule |
| Requirements | CORE-015, SET-001, SET-004, SET-005, SET-006, SET-008, SET-012, SET-013, SET-014, GATE-006, OPS-006, OPS-010, NFR-013, NFR-015, NFR-017, NFR-020 |
| FD | §5 FU-4, §10 FU-9, §26 FU-23, §4 (account numbers) |
| Dependencies | WP-00 |
| Data model | `tfai_settings_version` (strict schema, states, materiality vs ACCEPTED); `tfai_cpa_authorization`; `tfai_account.account_last4`; masking function; deployment profile item |
| Interfaces | `agent_settings_import`, settings confirmation operation, `cpa_authorization_record`, `account_register` (extended) |
| Deliverables | Migration, functions, tool contracts, schema file `tfai-company.schema.json`, masking step, NFR-020 scan |
| Acceptance | AT-063; settings tests of FD §5; NFR-020 scan finds no digit run ≥ 8 in tables, logs, exceptions, audit, decrypted backup |
| Fixtures | Two synthetic companies (one CPA client), accounts sharing last four digits `0042` |
| Regression | R0 + WP-00 |
| Completion | Common conditions |

### WP-09a Backup and recovery, early

| Item | Content |
|---|---|
| Objective | The BDR mechanism in the product on the WP-01 schema, run on the QA Neon project with K4 and Drive |
| Requirements | OPS-003, OPS-009, NFR-006 (part) |
| FD / BDR | FD §8, §9; BDR §2–§11 |
| Dependencies | WP-01; Owner's Google account step for the QA K4 script (account-holder step) |
| Data model | `tfai_bk` schema, roles `tfai_bk_owner`, `tfai_backup`; table classes for every release table; `tfai_agent_secret` |
| Interfaces | Five agent backup tools; `agent_revoke`; `tfai-recover` CLI (steps 1–11, 17) |
| Deliverables | Migration, K4 backup module, K2 backup module with its own secret, recovery CLI, install check (class for every table, no app function executable by the backup login) |
| Acceptance | AT-053 (rotation ×3 with interrupt, capacity refusal, lost notice; at most one set in Neon; Drive keeps history), AT-054 steps 1–11 and 17 on a fresh QA database; K2 secret isolation test; storage, time and egress measured on Neon |
| Fixtures | R0 fixture + WP-01 companies; test OpenPGP key per run |
| Regression | V-19 probe re-run against the product schema |
| Completion | Common conditions; measured figures recorded in feasibility results |

### WP-02 On-demand intake

| Item | Content |
|---|---|
| Objective | Intake requests and items, wake-up, budget, recovery of interrupted runs, CPA common parent |
| Requirements | INT-016, OPS-001, YIN-006, SRC-007, SRC-009 |
| FD | §2 FU-1, §3 FU-2 |
| Dependencies | WP-01, WP-09a |
| Data model | `tfai_agent`, `tfai_agent_binding`, roots, `tfai_intake_request`, `tfai_intake_item` |
| Interfaces | `intake_request`, `intake_status`, `agent_run_requests`, `agent_intake_progress`, `agent_source_register`, wake-up endpoint |
| Deliverables | K3 functions, K4 intake module, signed wake-up |
| Acceptance | FD §3 test list; V-05 interruption cases; V-18 platform limits |
| Fixtures | Synthetic Drive tree in the QA account (two client roots, common parent with an unassigned file) |
| Regression | R0 H-2 custody suite |
| Completion | Common conditions |

### WP-03 Extraction, dependencies and exceptions

| Item | Content |
|---|---|
| Objective | Per-format extraction, parser path, value states, dependency graph, local blocking |
| Requirements | INT-001…INT-007, INT-014, INT-015, DOC-005, DOC-006, DOC-013, CORE-006, CORE-007, CORE-009, EXC-001…EXC-005, EXC-008, SKL-009, NFR-007 |
| FD | §4 FU-3, §18 FU-15, §24 FU-21 |
| Dependencies | WP-02 |
| Data model | `tfai_extraction_record`, `tfai_extracted_value`, `tfai_parser`, `tfai_derivation`, `tfai_dependency`, `dep_state` columns, exception dependency scope |
| Interfaces | `agent_parse_source`, extraction submit and confirm, `dependency_status`, `exception_raise` (extended) |
| Deliverables | Parser (CSV, derived XLSX), validators, masking, dependency triggers and `tfai_dep_check` |
| Acceptance | AT-056, AT-061; cross-format statement test; DOCM and ZIP guard tests |
| Fixtures | Same synthetic statement in CSV, XLSX, PDF; DOCM with macro; ZIP over each guard |
| Regression | R0 + WP-01…WP-02 |
| Completion | Common conditions; walk cost measured |

### WP-04 Yearly-Intake, coverage, opening balances and tax history

| Item | Content |
|---|---|
| Requirements | YIN-001…YIN-005, YIN-009, YIN-010, TAX-002, TAX-003, TAX-025, SET-011, LED-003, CLS-001 |
| FD | §6 FU-5, §19 FU-16, §23 FU-20 |
| Dependencies | WP-03 (and WP-06 snapshot kinds for the ledger side of the opening baseline; the TB kind is delivered in WP-04 if WP-06 has not started) |
| Data model | `tfai_fiscal_period` (exclusion constraint), `tfai_intake_run`, `tfai_expected_document`, `tfai_opening_baseline`, `tfai_year_status` |
| Interfaces | `coverage_report`, `opening_baseline_record`, year-status transitions |
| Acceptance | AT-057; filed year not silently changeable |
| Fixtures | June–May company with a short first year; calendar-year client |
| Completion | Common conditions |

### WP-05 Banking, reconciliation and supplier documents

| Item | Content |
|---|---|
| Requirements | BNK-002, BNK-004, BNK-005, BNK-006, BNK-008, BNK-009, BNK-010, BNK-011, BNK-013, BNK-014, AP-001, AP-002, AP-003, AP-006, PAY-010 |
| FD | §20 FU-17, §22 FU-19 |
| Dependencies | WP-03, WP-04 |
| Data model | Statement continuity, match pass and result class columns, FX fields, AP event fields |
| Interfaces | `reconciliation_run`, `reconciliation_report`, extended `statement_import`, `match_create`, `match_resolve`, `transfer_pair` |
| Acceptance | AT-058, AT-060 |
| Fixtures | Two accounts ending `0042`, a card, a USD line with and without settlement evidence, duplicate bill and card line, owner-paid receipt |
| Completion | Common conditions |

### WP-06 External ledger

| Item | Content |
|---|---|
| Requirements | LED-002, LED-004, LED-005, LED-006, LED-008, LED-009, YIN-007 |
| FD | §21 FU-18 |
| Dependencies | WP-03 (parallel with WP-05) |
| Data model | Snapshot kinds TB, AR/AP aging, COA; `tfai_coa_map`; `tfai_cpa_adjustment`; `tfai_ledger_change_request` |
| Interfaces | `snapshot_import` (extended), `ledger_compare`, `ledger_change_request`, `cpa_adjustment_record` |
| Acceptance | AT-059 |
| Fixtures | Synthetic Wave-format exports before and after a correction, with one unrequested change |
| Completion | Common conditions |

### WP-07 AI handoff, tasks, instructions and Skills

| Item | Content |
|---|---|
| Requirements | AI-001, AI-010, AI-012, AI-013, AI-014, AI-018, AI-021, AI-022, AI-023, AI-024, AI-026, AI-029, AI-030, AI-031, AI-032, AI-033, NFR-018, NFR-019, SKL-001, SKL-002, SKL-005, SKL-008 |
| FD | §7 FU-6, §15 FU-12, §25 FU-22, §26 FU-23 |
| Dependencies | WP-03 |
| Data model | Task states and pins, `detached_task_version`, instructions versions with provenance, tool contract files |
| Interfaces | `task_checkpoint`, `task_cancel`, `task_restart`, `instructions_get`, MCP `initialize` and resources, generated tool schemas |
| Acceptance | AT-062, AT-064, V-17 |
| Fixtures | Two-host handoff script (Claude and ChatGPT on the QA Worker) |
| Completion | Common conditions; every published schema equals the database contract |

### WP-08 PWA

| Item | Content |
|---|---|
| Requirements | CORE-011, UI-001, UI-002, UI-005, UI-007, UI-008, UI-010…UI-016, GATE-004, OPS-005, AI-019 |
| FD | §14 FU-11 |
| Dependencies | Owner's comments on `prototype/`; APIs of WP-02…WP-07 |
| Deliverables | Static app shell, service worker (shell only), views and operations, token stylesheet, logo import |
| Acceptance | V-16; AT-024; no-gesture-decision test; company-switch test; storage-after-logout test; WCAG 2.2 AA contrast check |
| Completion | Common conditions |

### WP-09b Backup and recovery, final drill

| Item | Content |
|---|---|
| Requirements | OPS-003, OPS-009, NFR-006 |
| Dependencies | WP-08 |
| Deliverables | All 18 runbook steps (18 as a dry run without production) on the full R1 schema and the WP-10 fixture; RPO and RTO measured; independent drill by ChatGPT (OD-040) |
| Acceptance | AT-054, AT-055; RESTORE_VERIFIED recorded; S2R1-03 and S3R1-01 closed only by the independent drill |
| Completion | Common conditions; independent execution recorded or BLOCKED with reason |

### WP-11 Compliance calendar (new in rev 0.2)

| Item | Content |
|---|---|
| Objective | Every applicable CRA deadline of each company is dated, sourced and in Todoist, without duplicates |
| Requirements | TAX-026, TAX-027, TAX-028 |
| FSD | TFAI-FSD-1.0 FU-30 |
| Dependencies | WP-01 settings (tax registration facts), WP-04 fiscal periods; Owner-provided Todoist token stored as a Worker secret (D-09); instalment thresholds and the T2 month-end due-date rule read from the CRA source before coding (TO VERIFY) |
| Data model | Deadline rule pack (versioned), deadline rows with rule ID and version, source URL, retrieval date and computation note; Todoist sync state per deadline (stable key `TFAI-DL-<id>`) |
| Interfaces | Deadline list in the PWA and through a tool; daily Worker sync with Todoist (one project, one section per company) |
| Deliverables | Rule pack for the fiscal years in the fixtures; deadline generator; regeneration on a new pack version with old and new dates recorded; idempotent Todoist sync that never deletes |
| Acceptance | AT-072 (six company profiles equal a hand-built table checked against the CRA pages; three syncs and one interrupted sync without duplicates; revoked token shows SYNC_FAILED and leaves the deadlines unchanged) |
| Fixtures | Six synthetic company profiles; Todoist test project (no real data) |
| Completion | Common conditions |

### WP-10 Integration and regression

| Item | Content |
|---|---|
| Objective | The review's end-to-end scenario on a cross-year Ontario synthetic company |
| Scenario | Registration; coverage gaps (missing month); opening balance comparison; bank reconciliation including FX and timing; ledger correction and re-import to VERIFIED_IN_LEDGER; CPA BOOK and TAX_ONLY adjustments; duplicate expense; unrecorded revenue; AI handoff between hosts; report; company isolation; backup, Drive-only recovery and quarantine release; re-running intake creates no duplicates |
| Acceptance | All AT scenarios targeted at R1 (inventory) PASS with records; no open HIGH defect |
| Completion | Release record PRE_DEPLOYMENT stage complete (OPS-007); ready for Owner release review |

## 4. Not in R1

Mail intake (R3, FU-10; EML files in the Inbox are R1a); CPA package, shareholder loan monitoring, owner compensation optimizer and prior-year acceptance run (R2); payroll beyond PAY-010 flagging (R5); payment, filing or posting (never, OD-058); automatic sending (never); any new paid service; customer AI provider choice (cancelled, OD-053); a second user or staff roles (removed, OD-070).

## 5. Requirements per release and packet (generated)

<!-- GEN:wp-release-counts -->
| Release | Work packet | Requirement rows |
|---|---|---|
| R1a | WP-00 | 11 |
| R1a | WP-01 | 17 |
| R1a | WP-09a | 2 |
| R1a | WP-02 | 6 |
| R1a | WP-03 | 26 |
| R1a | WP-09a/WP-09b | 1 |
| R1b | WP-04 | 13 |
| R1b | WP-05 | 15 |
| R1b | WP-06 | 8 |
| R1b | WP-07 | 22 |
| R1b | WP-08 | 18 |
| R1b | WP-09a/WP-09b | 2 |
| R1b | WP-11 | 3 |
| R1b | WP-01/WP-08 | 1 |
| **Total** | | **145** |
<!-- /GEN:wp-release-counts -->
