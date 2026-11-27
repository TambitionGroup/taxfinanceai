# TFAI-FSD-MVP 0.3 — Consolidated Functional Design (Candidate)

| Field | Value |
|---|---|
| ID / version | TFAI-FSD-MVP / 0.3 candidate, revision 3 |
| Author | Claude (functional analyst, designer and builder). **Not independently reviewed.** ChatGPT independent review required. FSD-G0 NOT_APPROVED. |
| Date | 2026-11-26 (America/Toronto); revision 1 the same day |
| Authority | TFAI-DEC-MVP-DEV-06A / 1.0 (scope and stack); Owner instruction "Architecture Review Closure and Functional Design" of 2026-11-26 (design work only; no implementation, CI, merge, cost or acceptance). |
| Supersedes | FSD MVP 0.2 candidate `docs/TFAI_FSD_MVP_0.2_Candidate.md` (SHA-256 `fa78deed…8de3`, kept unchanged as predecessor). Companions RTM 0.2 / TEST 0.2 are superseded by RTM 0.3 / TEST 0.3. |
| Revision 1 | Design corrections for TFAI-MVP-REV-CHATGPT-002 findings FD03-01…FD03-10 ([review 6075316877](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6075316877) on head `205d528`). Design only; see DCR §7. |
| Revision 2 | Narrow corrections D1–D5 from TFAI-MVP-REV-CHATGPT-003 ([review 6076358894](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076358894) on head `529d069`): approval consumption vs supersession, complete entry-group readback, budget/maintenance run semantics, usable release evidence, alpha prerequisites. Design only; see DCR §8. |
| Revision 3 | Narrow corrections D2-R and D4-R from TFAI-MVP-REV-CHATGPT-004 ([review 6076497270](https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076497270) on head `b250b57`): declared entry identity for readback and per-proposal evaluable release evidence; wording alignments noted in that review. Design only; see DCR §9. |
| Companions | `TFAI_RTM_MVP_0.3_Candidate.csv`; `TFAI_TEST_MVP_0.3_Candidate.csv`; `TFAI_Backlog_MVP_0.3.md`; `design/TFAI_FD_0.3_Design_Change_Record.md`; `design/TFAI_FD_0.3_Manifest.md`; `TFAI_F01_F02_Correction_Contract.md` (normative detail for §3.4, unchanged). |
| Design source commits | main `e7a486a496b2aaf999681bf8e2f2c52094517005`; PR #3 head `f32ba1460d62648126b8d1f30b62e5973e8d7ef8` (registered BRS/Architecture); `qa/sprint-01` `e1bc2458c0597becf39e94c781774e17c6912433` (CP-02 findings); `dev/sprint-01` `73f9f489c17d0e8a7d3b33d28863edb61483aefe` (implementation, = PR #1 source). |

---

## 1. Scope, baseline and status

### 1.1 Governing sources

| Source | SHA-256 | Location |
|---|---|---|
| BRS MVP 0.2 (approved, exact hash) | `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce` | `docs/requirements/` at PR #3 `f32ba14` |
| Architecture MVP 0.2 (approved for bounded MVP) | `b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876` | `docs/architecture/` at PR #3 `f32ba14` |
| MVP scope package (ZIP, APPROVED_EXACT_HASH) | `54e3021e59ee88eda42d380424c20a34ae632a005f1f809cb897b46668da55d2` | private; bound by `docs/MVP_BASELINE_RECORD.md` v1.1 |
| CR-MVP-001 0.2 | `f60e2a287962b52499e204ae366eea35a27548e90b988c1ebe8c501ee7f4f95b` | private companion |
| Requirement disposition 0.2 (330 clauses) | `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` | private companion |
| Original AT disposition 0.2 (52 ATs) | `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` | private companion |
| MVP acceptance test definitions 0.2 (MVP-01…12) | `17c2f793f4f7caa2fc51eaf36b6a908496f96fd8157e931b5c3132dace923bc9` | private companion |
| BRS Review-08 (historical, unchanged) | `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` | private |
| Owner decisions | TFAI-DEC-MVP-DEV-06A / 1.0; TFAI-DEC-DEVOPS-001 V1.0–V1.2; TFAI-DEC-DEVOPS-002 V1.0 | project records; `governance/decisions/` |
| Reviews applied | TFAI-MVP-REV-CHATGPT-001 (F-03…F-08); TFAI-MVP-REV-CLAUDE-003 (N-1, N-2); TFAI-MVP-REV-CLAUDE-004 (PR #3 delta); CP-02 interim QA-S01-001…010 | PR #3 reviews; `qa/sprint-01` |

The approved BRS and Architecture are not changed by this document. Where this FSD chooses among options the Architecture leaves open, the choice is recorded in the design change record (DCR) as a design decision, not a scope change.

### 1.2 Scope rules

- **In scope:** BRS-MVP 0.2 M-01…M-12, the authority matrix (D-01, D-02), and the RETAIN, SIMPLIFY and SPLIT.P rows of Disposition 0.2.
- **Disabled and preserved:** DEFER and SPLIT.C rows (§2.5). A disabled capability has no route, no service function and no worker (T05-09). Its prohibitions still apply.
- **No external effects:** the product never sends, posts, pays, trades, files, deletes, moves or calls a paid API (D-05). External financial actions are manual, outside the product, and only *recorded* in it.
- **Owner confirmation** for consequential decisions; one Owner suffices; no multi-level approval; single CPA role.
- **Synthetic data only** until D-04 live-use preconditions are separately met.
- **Minimum custom code:** Django auth/ORM/migrations/templates; PostgreSQL constraints, RLS and small triggers; no background workers, broker, SPA, vector store or custom orchestration.

### 1.3 Status vocabulary used in this document

| Label | Meaning |
|---|---|
| **IMPL** | Implemented in DEV-06A Sprint 01 and tested **by the builder** (59 pytest + smoke on PostgreSQL 17.12). Not independently reviewed or tested (CP-02 interim; CP-03 NOT_EXECUTED). Not accepted. |
| **IMPL+CORR** | Implemented; a correction is designed in 0.3 (from QA-S01 findings) but **not implemented**. The QA finding stays open until corrected and independently retested. |
| **PROPOSED** | Designed, not implemented, not authorized for implementation (DEV-06A covers B-01…B-03 only). |
| **DEFERRED** | Out of MVP scope; preserved for full V1; not designed here. |
| Test status | `PASS`/`FAIL`/`BLOCKED`/`NOT_EXECUTED` = builder execution on the stated commit; independent execution is NOT_EXECUTED for every assertion. |

### 1.4 Implementation evidence basis

- Builder-tested commit: sanitized `14cce8253890…` = GitHub replay `e36c5bdf65aa4a2df210d8f3afc121b5aeb8e848` (tree `755583c1…`, `governance/evidence/sprint-01-commit-sha-mapping.csv`).
- Product paths are byte-identical between `e36c5bd` and main `e7a486a` (verified with `git diff` excluding `docs/`, `evidence/`, `governance/`, `.github/`, `README.md`, `CLAUDE.md`, `AGENTS.md`; only `tools/build_fsd_0_2.py`, a documentation generator, was added). Builder results therefore describe the product code on main, subject to QA-S01-009/010 evidence reservations.
- Results: 23 PASS, 5 BLOCKED, 96 NOT_EXECUTED of the 124 TEST 0.2 rows; carried unchanged into TEST 0.3. No new execution was performed for 0.3.

---

## 2. Functional analysis

### 2.1 Business functions and module boundaries (modular monolith)

One Django project, one PostgreSQL database, one protected file volume. Each module is a Django app with its own models, migrations, services and views. Cross-module calls go through the callee's `services` functions only; no module writes another module's tables.

| Module | Business function | Owns entities | Depends on | Backlog | Status |
|---|---|---|---|---|---|
| `tenancy` | Instance, accounts (Operator CLI), entitlements, companies, memberships, invitations, request context, authority matrix, audit core | instance, company, membership, invitation, entitlement, audit_event | — | B-01…B-03, C-01…C-08 | IMPL / IMPL+CORR |
| `core` (library, no tables) | Money (minor units), canonical JSON, hashing, error codes, transaction helpers | currency (reference table) | — | B-04 | PROPOSED |
| `companyconf` | Company profile versions, ledger designation, CSV mapping profiles, settings change requests | company_profile_version, ledger_designation, csv_mapping, settings_change_request | tenancy | B-06, B-18 | PROPOSED |
| `exceptions` | Exception register, resolution, audit/history view | exception | tenancy | B-08 | PROPOSED |
| `sources` | Upload, blob store, identity/version, extraction, untrusted-content scan, authorized download, manual records | source_blob, source_record, manual_record | tenancy, core, exceptions | B-04 | PROPOSED |
| `banking` | Accounts, statements, lines, balance and coverage checks, economic events, dedupe, transfers, manual match, FX guard | account, statement, txn_line, economic_event, event_member, manual_match | sources | B-05, B-12 | PROPOSED |
| `ledger` | Ledger snapshots and rows (designation lives in `companyconf`) | ledger_snapshot, ledger_row | sources, companyconf | B-07 | PROPOSED |
| `proposals` | Proposals, versions, validation, Owner confirmation, validity cascade, posting attestation, instructions, readback, reconciliation transition | proposal, proposal_version, confirmation, posting_attestation, readback | banking, ledger, companyconf, exceptions | B-06, B-07 | PROPOSED |
| `delivery` | Invoice-of-record identity, artifact comparison, Owner send attestation | invoice_of_record, invoice_delivery, delivery_attestation | proposals, ledger, sources | B-15 | PROPOSED |
| `workpapers` | Generic draft workpaper, CPA conclusions, Ontario CCPC/HST checklist | product_template, workpaper, workpaper_line, cpa_conclusion, checklist_item | sources, banking, companyconf | B-13, B-14 | PROPOSED |
| `skills` | Skill templates/versions/activation, provider policy, tasks, runs, checkpoints, adapters (MockA, MockB; OpenAI/Claude interface disabled) | skill_template, skill_version, skill_activation, provider_policy, task, task_run, task_checkpoint | sources, banking, proposals, workpapers (via services) | B-10, B-16, B-17 | PROPOSED |
| `operations` | Maintenance mode, backup/verify/restore (CLI), startup integrity, quarantine/release, full export, offboarding, custody, runtime configuration guard | company_quarantine, custody_event (instance fields in `tenancy.instance`) | all (read), proposals (cascade) | B-19, B-20, C-03 | PROPOSED |

Dependency rules: (1) no cycles; `ledger` never imports `proposals` — readback is evaluated by `proposals` after a snapshot import; (2) `skills` produces drafts only through `proposals.services.create_draft` and `workpapers.services.add_draft_lines`; (3) every module calls `tenancy.authority.require()` before a protected action and `tenancy.audit.record()` for every state change.

### 2.2 Roles and responsibilities

| Actor | Kind | Responsibilities | Never |
|---|---|---|---|
| **Owner** | Business role (per company) | Company settings, memberships, invitations; confirm/reject proposals; activate Skills; provider policy; release restore quarantine; record manual invoice send; full export/offboarding; resolve HIGH/CRITICAL exceptions; custody COMPLETE | Self role change; remove last Owner; delegate confirmation |
| **User** | Business role | Import sources/snapshots; prepare drafts; run active Skills; record posting attestation; draft export; propose settings | Confirm, activate, release, send-attest, manage members, full export |
| **CPA** | Business role (may hold memberships in many companies, each separately authorized) | Same as User, plus record CPA professional conclusions; create `OWNER_PENDING` client companies when entitled | Confirm, activate, release, send-attest, manage members; obtain Owner authority from a conclusion |
| **Operator** | Technical CLI identity (`tfai_migrator`), not a business role | Install, bootstrap, provision/deactivate accounts, entitlements, maintenance, backup, verify, restore, upgrade | Web login; tenant data access by default |
| **System** | Deterministic service logic | Validation, balance checks, dedupe suggestions, readback evaluation, cascades, exception raising | Approve, attest, send |
| **AI provider** | Adapter (MockA, MockB; OpenAI/Claude interface disabled) | Produce schema-checked drafts | Any authority; any write outside the result transaction |

### 2.3 End-to-end business workflows

| ID | Workflow | Steps (FC) | Roles | Output state |
|---|---|---|---|---|
| W1 | Installation and onboarding | Operator install (10.09) → bootstrap (01.01) → provision accounts and entitlements (01.02) → Owner creates company (01.03) or entitled CPA creates client (01.04) → intended Owner accepts (01.05) → Owner sets profile v1 (01.10), ledger designation and provider policy (01.11), invites members (01.06) | Operator, Owner, CPA | Company `ACTIVE`, profile v1, designation |
| W2 | Source intake | Upload (02.01) → identity UNIQUE/EXACT_DUPLICATE/CHANGED → extraction by type → untrusted scan (02.02) → manual fields if needed (02.04) → status transitions (02.05) | any member | Source with three independent state fields; exceptions |
| W3 | Bank and card statements | Register account (03.01) → mapping profile → import statement CSV + manual opening/closing (03.02) → balance check (03.03) → coverage (03.04) → events and dedupe (03.05) → transfers (03.06) → manual match (03.07) → FX guard (03.08) | any member; Owner resolves differences (03.09) | Balanced/failed statements; events; unresolved items |
| W4 | Proposal → manual posting → readback | Draft (05.01, manual or Skill) → new versions (05.02) → validate (05.03) → submit (05.04) → Owner approve/reject (05.05) → actionable instructions (05.09) → human posts in external ledger → attestation (05.07) → snapshot import (04.02) → readback (04.03) → `VERIFIED_POSTED` → bank match → `RECONCILED` (05.11) | member; Owner confirms | Proposal canonical state; PST-004 links |
| W5 | Invoice delivery evidence (AR) | Invoice proposal `VERIFIED_POSTED` (ledger numbered the invoice) → register artifact (06.01) → compare (06.02) → `PREPARED` → Owner sends **outside product** → send attestation (06.03) or outcome unknown (06.04) → evidence append (06.05) | member prepares; Owner only attests | Delivery state independent of posting and payment |
| W6 | Draft workpaper and checklist | Owner activates `GENERIC_DRAFT_V1` (07.02) → member drafts source-linked lines (07.03) → CPA conclusion (07.04) → draft export (07.05); checklist (07.06) | member; CPA; Owner | Draft-only outputs; unresolved items visible |
| W7 | Skill and AI run | Draft Skill version (08.01) → permission delta (08.02) → Owner activates (08.03) → Owner provider policy (08.05) → start run (08.06) → adapter call outside DB transaction (08.07) → guarded result write (08.08) → optional Owner switch (08.09) → stale run recovery (08.11) | member runs; Owner activates/switches | Draft proposals/lines only |
| W8 | Backup, restore and release | Operator maintenance on (10.10) → backup (10.01) → maintenance off → verify (10.02); restore (10.03) → startup integrity (10.04) → all companies `QUARANTINED` → evidence import and readback (allowlist) → Owner release per company (10.05) | Operator; Owner per company | Released company; reconfirmation required |
| W9 | Offboarding and portability | Owner revokes memberships (01.07) → full export (10.06) → offboarding record (10.07) → custody status (10.08) | Owner | No deletion; access denied after revocation |

### 2.4 Functional dependencies (build order)

`tenancy` (done) → `core`, `exceptions` → `sources` → `banking` → `companyconf` (profile, designation) → `proposals` + `ledger` → UI worklist → `skills` (v1, mocks) → route inventory → **Alpha** → `delivery`, `workpapers`, Skill v2/switch, profile stale flags → `operations` (backup/restore, export) → release record. A module may not be enabled before the modules it depends on are implemented and their P0 assertions executed.

### 2.5 Deferred capabilities (not designed; preserved)

AI or connector-based sending, posting, payment, trading, filing, deletion or moving; live email/Drive/bank connectors; ZIP member extraction (INT-007); OCR for images/scans (exception only); scheduled/event-triggered Skills (SKL-003); natural-language custom Skills (SKL-006); upstream Skill merge (SKL-007); independent reviewer AI (AI-002/004/005/025/028); dashboards (UI-003), natural-language queries (UI-004), notifications (UI-009); period close/lock (CLS-002 as UI claim), year-end CPA package (CLS-003); AR scheduled invoicing (AR-012), contract/timesheet ingestion (AR-002); structured-note and investment tax analysis (INV-004/007); full T2/GIFI/HST/payroll/CCA engines; personal T1/household; multi-level CPA roles; production deployment; remote access; paid API calls. Domain workpaper templates other than `GENERIC_DRAFT_V1` are disabled until separately tested (M-06).

---

## 3. Data design (logical)

### 3.1 Conventions

| Topic | Rule |
|---|---|
| Keys | Tenant rows: `id UUID` (v4) plus `company_id UUID NOT NULL`; `UNIQUE (company_id, id)` on every parent. Child → parent references are **composite** `(company_id, parent_id) → parent(company_id, id)`, created by SQL in migrations (the Django field uses `db_constraint=False`). Index `(company_id, …)` on every lookup path. Implemented tenancy tables keep their existing keys. |
| Money | `amount_minor BIGINT` + `currency CHAR(3) REFERENCES currency(code)`; `currency(code, exponent, name, table_version)` is a shipped reference table (CAD 2, USD 2, EUR 2, GBP 2, JPY 0) changed only by migration; an unsupported code is rejected (`E-CURRENCY`). Parsing rejects more fractional digits than the exponent (`E-AMT-PRECISION`). Every stored amount satisfies `abs(amount_minor) ≤ 10^15` (CHECK); sums are computed with Python `int` and rejected outside the same bound (`E-AMT-RANGE`). Arithmetic and comparison only within one currency (`E-CURRENCY-MIX`); no FX conversion; never `float` (FD03-10, T03-13). |
| Statement sign | Lines carry `effect ∈ {INCREASE, DECREASE}` of the statement balance and a positive `amount_minor`. For liability accounts (CARD, OTHER_LIABILITY) the balance is the amount owed. The mapping profile converts CSV debit/credit columns by account kind. |
| Time | `timestamptz` UTC; business dates `date`. `as_of` of a snapshot is user-declared from the export and stored with `uploaded_at` (server time). |
| Hashing | SHA-256 hex. Canonical JSON = UTF-8, sorted keys, no insignificant whitespace, integers for amounts, ISO dates. |
| Immutability classes | **IMM** insert-only (no UPDATE/DELETE grant); **MUT(cols)** column-level UPDATE grant on listed state columns only, guarded by a transition trigger; **APP** append-only history; no runtime DELETE on any business table. |
| RLS classes | **R-T** `company_id = (SELECT tfai_ctx_company_id())` for SELECT/INSERT/UPDATE; **R-T-OWNER** as R-T plus INSERT/UPDATE `WITH CHECK ((SELECT tfai_ctx_role()) = 'OWNER' AND actor_id = (SELECT tfai_ctx_user_id()))`; **R-T-CPA** same with `'CPA'`; **R-BOOT** implemented own-membership bootstrap (§3.4); **R-GLOBAL** non-tenant reference data, runtime SELECT only, Operator writes. Every tenant table: `ENABLE` + `FORCE ROW LEVEL SECURITY`, no `TO PUBLIC` policy. |
| Actor columns | `actor_id`/`created_by` must equal `tfai_ctx_user_id()` (policy `WITH CHECK`); never taken from request input. |
| Status columns | One column per independent dimension (never combined); CHECK constraint on the allowed set. |

### 3.2 Entity catalogue

Grants: S = SELECT, I = INSERT, U(c) = UPDATE of columns c. All tenant tables are R-T unless stated.

**Tenancy (IMPL)** — see §3.4 for the normative contract.

| Table | Key columns | Constraints | Runtime | Class | Status |
|---|---|---|---|---|---|
| `tfai_instance` | singleton id=1, installed_at, instance_epoch, mode | CHECK id=1; mode set extends to `NORMAL`/`MAINTENANCE`/`RESTORED_QUARANTINE` in B-19 (currently `NORMAL`/`QUARANTINED`) | S | R-GLOBAL | IMPL (mode extension PROPOSED) |
| `tfai_company` | id, legal_name, workspace_state, created_by, profile_version_current | state ∈ {OWNER_PENDING, ACTIVE} | S | R-BOOT | IMPL |
| `tfai_membership` | id, company_id, user_id, role, status, identity_assurance, granted_by, revoked_by/at | one ACTIVE per (company,user); role ∈ {OWNER,USER,CPA}; deferred last-Owner backstop | S | R-BOOT | IMPL |
| `tfai_invitation` | id, company_id, kind, token_sha256, intended_email, role, expires_at, consumed_at/by, created_by | token unique; TTL 1–720 h | S (no token column) | R-T (Owner or creator) | IMPL |
| `tfai_entitlement` | user_id, kind | kind ∈ {COMPANY_CREATE, CPA_CLIENT_CREATE} | S own | own rows | IMPL |
| `tfai_audit_event` | id, company_id NULL, actor_user_id, actor_kind, action, subject_ref, detail, at | UPDATE/DELETE/TRUNCATE rejected by trigger for every role | S, I | R-T / instance | IMPL |

**Reference and settings (PROPOSED)**

| Table | Key columns | Constraints / integrity | Runtime | Class |
|---|---|---|---|---|
| `currency` | code, exponent, name | exponent 0–3 | S | R-GLOBAL |
| `company_profile_version` | company_id, version_no, fields JSON, material_hash, created_by, created_at | PK (company_id, version_no); IMM; `material_hash` = SHA-256 of canonical {fiscal_year_end, fiscal_period_start, tax_registrations, ledger_designation_id, functional_currency}; `tfai_company.profile_version_current` advanced only by the same service transaction | S, I | R-T-OWNER, IMM |
| `ledger_designation` | company_id, id, system_name, ledger_identity (Owner-entered stable identifier of the external ledger instance; trimmed, case-folded), readback_key ∈ {LEDGER_ENTRY_ID, TFAI_REFERENCE_IN_MEMO}, snapshot_mapping_id, designated_by, designated_at, superseded_at | at most one with `superseded_at IS NULL` per company; MUT(superseded_at) set-once; a new designation is refused while any proposal of the company is `APPROVED_PENDING_POSTING` or `POSTED_PENDING_VERIFICATION` (`E-LEDGER-PENDING`, FD03-02) | S, I, U(superseded_at) | R-T-OWNER |
| `csv_mapping` | company_id, id, kind ∈ {STATEMENT, LEDGER_SNAPSHOT}, spec JSON (columns, date_format, decimal separator, sign handling by account kind, external key column, memo column, optional group column, **entry_identity** ∈ {GROUP_COLUMN, EXTERNAL_KEY} for ledger snapshots, optional export-header fields for the covered period (`header_rows`, `period_start_label`, `period_end_label`: preamble rows `<label>,<date>`), account-code rule ∈ {EXACT, CASEFOLD}, debit/credit columns, optional currency and invoice columns), spec_sha256, created_by | IMM; spec validated against a fixed schema: `GROUP_COLUMN` requires a group column; `EXTERNAL_KEY` is allowed only for the `LEDGER_ENTRY_ID` readback key and asserts that one external key identifies exactly one complete entry; a ledger-snapshot mapping without `entry_identity` yields form UNSUPPORTED (D2-R) | S, I | R-T, IMM |
| `settings_change_request` | company_id, id, kind ∈ {PROFILE, LEDGER, PROVIDER_POLICY, MEMBERSHIP}, payload JSON, proposed_by, status ∈ {OPEN, APPLIED, DECLINED}, decided_by, decided_at | MUT(status, decided_by, decided_at) Owner only; APPLIED requires the Owner action that creates the real setting in the same transaction | S, I, U(…) | R-T (decision R-T-OWNER) |

**Exceptions (PROPOSED)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `exception` | company_id, id, code, risk ∈ {INFO, LOW, MEDIUM, HIGH, CRITICAL}, subject_type, subject_id, evidence_refs JSON, status ∈ {OPEN, RESOLVED}, raised_by_kind ∈ {SYSTEM, USER}, raised_by, raised_at, assignee_id, next_review_on, resolved_by, resolved_at, resolution_reason, resolution_evidence | MUT(status, resolved_by, resolved_at, resolution_reason, resolution_evidence, assignee_id, next_review_on); OPEN→RESOLVED only; update `WITH CHECK (risk NOT IN ('HIGH','CRITICAL') OR (SELECT tfai_ctx_role())='OWNER')`; reason required | S, I, U(…) | R-T |

**Sources (PROPOSED, F-07)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `source_blob` | company_id, sha256, size_bytes, storage_key, created_at | PK (company_id, sha256); storage path `<volume>/<company_id>/<sha256[0:2]>/<sha256>` outside any static/media root | S, I | R-T, IMM |
| `source_record` | company_id, id, blob_sha256, original_filename, media_type, uploaded_by, uploaded_at, identity_state ∈ {UNIQUE, EXACT_DUPLICATE, CHANGED}, related_source_id, kind ∈ {DOCUMENT, STATEMENT_CSV, LEDGER_SNAPSHOT, INVOICE_ARTIFACT, MANUAL_ATTACHMENT}, processing_state ∈ {NEW, EXTRACTED, EXTRACTION_FAILED, PROCESSED, UNRESOLVED}, evidence_state ∈ {UNREVIEWED, PARTIALLY_VERIFIED, VERIFIED, CONFLICTING, UNSUPPORTED}, extracted_text_sha256, extractor_version, state_version | Content columns IMM (no column grant); MUT(processing_state, evidence_state, state_version) with transition trigger (§4.4); composite FK to blob and related source | S, I, U(state cols) | R-T |
| `manual_record` | company_id, id, source_id, fields JSON, entered_by, entered_at | IMM; corrections create a new record linked by `supersedes_id` | S, I | R-T, IMM |

**Banking (PROPOSED)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `account` | company_id, id, kind ∈ {BANK, CARD, OTHER_ASSET, OTHER_LIABILITY}, currency, institution, display_name, masked_identifier, status ∈ {ACTIVE, CLOSED} | masked_identifier matches `^[*•X]{0,12}[0-9A-Za-z]{0,4}$`; kind change Owner only (trigger) | S, I, U(display_name, status, kind) | R-T |
| `statement` | company_id, id, account_id, source_id, mapping_id, period_start, period_end, opening_minor, closing_minor, currency, balance_state ∈ {UNCHECKED, BALANCED, BALANCE_FAILED}, computed_closing_minor | period_start ≤ period_end; currency = account currency; MUT(balance_state, computed_closing_minor) system | S, I, U(…) | R-T |
| `txn_line` | company_id, id, statement_id, account_id, source_id, line_no, posted_on, effect, amount_minor, currency, description (long digit runs masked), external_ref, match_state ∈ {UNMATCHED, MATCHED, UNRESOLVED, RESOLVED_DIFFERENCE}, economic_event_id | UNIQUE (company_id, statement_id, line_no); amount_minor > 0; content IMM; MUT(match_state, economic_event_id) | S, I, U(…) | R-T |
| `economic_event` | company_id, id, kind ∈ {EXPENSE, REVENUE, TRANSFER, CARD_SETTLEMENT, ASSET, UNRESOLVED}, amount_minor, currency, event_date, confirmed_by, confirmed_at | MUT(kind, confirmed_by, confirmed_at) | S, I, U(…) | R-T |
| `event_member` | company_id, event_id, member_type ∈ {TXN_LINE, SOURCE, MANUAL_RECORD, LEDGER_ROW}, member_id, added_by | UNIQUE (company_id, member_type, member_id) — a member belongs to one event | S, I | R-T, IMM |
| `manual_match` | company_id, id, left_type, left_id, right_type, right_id, difference_minor, state ∈ {MATCHED, UNRESOLVED, RESOLVED_DIFFERENCE}, created_by, resolution_reason, resolved_by | difference ≠ 0 ⇒ state ≠ MATCHED (CHECK); RESOLVED_DIFFERENCE only by Owner with reason | S, I, U(state, resolution_reason, resolved_by) | R-T |

**Ledger (PROPOSED, F-04)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `ledger_snapshot` | company_id, id, designation_id, source_id, mapping_id, as_of, period_start, period_end, coverage_basis ∈ {EXPORT_HEADER, EVIDENCE_SOURCE, DECLARED}, coverage_evidence_source_id, uploaded_by, uploaded_at, imported_by, imported_at, form ∈ {JOURNAL_LINES, INVOICE_LIST, UNSUPPORTED}, entry_identity, account_code_rule, ledger_identity and readback_key (copied from the designation), row_count, source_identity_state | IMM; period from the export header via the mapping (`EXPORT_HEADER`), from a linked evidence source such as the ledger's export-parameter screen (`EVIDENCE_SOURCE`), or typed by the uploader (`DECLARED`, never sufficient for release, D4-R); `source_identity_state` copied from the source (EXACT_DUPLICATE snapshots are never fresh evidence); period_start ≤ period_end ≤ as_of | S, I | R-T, IMM |
| `ledger_row` | company_id, snapshot_id, row_no, id (stable reference for PST-004 links), entry_group_key (from the mapping's group column; NULL when none is declared), external_key, entry_date, account_code, debit_minor, credit_minor, currency, memo (digit-masked), memo_tokens (whole `TFAI-<uuid>-v<n>` references read before masking), invoice_number, invoice_date, invoice_total_minor, invoice_tax_minor | PK (company_id, snapshot_id, row_no); IMM; blank group/external key stored as NULL; over-length keys refused, never truncated | S, I | R-T, IMM |

**Proposals (PROPOSED, F-03)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `proposal` | company_id, id, kind ∈ {EXPENSE, BILL, INVOICE, REIMBURSEMENT, TRANSFER, ASSET, ADJUSTMENT, NO_POSTING}, economic_event_id, adjusts_proposal_id, status (§4.6), current_version_no, lock_version, created_by, origin ∈ {MANUAL, SKILL}, origin_run_id | partial UNIQUE (company_id, economic_event_id) WHERE kind <> 'ADJUSTMENT' AND status NOT IN ('REJECTED','WITHDRAWN'); `ADJUSTMENT` requires `adjusts_proposal_id` of a proposal in `POSTED_PENDING_VERIFICATION`/`VERIFIED_POSTED`/`RECONCILED` and `economic_event_id IS NULL`; partial UNIQUE (company_id, adjusts_proposal_id) WHERE status NOT IN ('REJECTED','WITHDRAWN','VERIFIED_POSTED','RECONCILED'); MUT(status, current_version_no, lock_version) with transition trigger | S, I, U(…) | R-T |
| `proposal_version` | company_id, proposal_id, version_no, content JSON, content_sha256, profile_version_no, profile_material_hash, created_by, created_at | PK (company_id, proposal_id, version_no); IMM; content_sha256 recomputed by trigger | S, I | R-T, IMM |
| `confirmation` | company_id, id, proposal_id, version_no, content_sha256, profile_material_hash, decision ∈ {APPROVE, REJECT}, actor_id, created_at, superseded_at, superseded_reason ∈ {VERSION_CHANGED, CONFIRMER_REVOKED, CONFIRMER_ROLE_CHANGED, CONFIRMER_DEACTIVATED, PROFILE_CHANGED, EXCEPTION_RAISED, RESTORE_RELEASE, WITHDRAWN}, superseded_by_event_id, consumed_at, consumed_by_attestation_id | INSERT R-T-OWNER. An APPROVE confirmation is **actionable** while `superseded_at IS NULL AND consumed_at IS NULL`; partial UNIQUE (company_id, proposal_id) WHERE decision = 'APPROVE' AND superseded_at IS NULL AND consumed_at IS NULL. Exactly one of two set-once terminal mutations may ever happen: **supersession** (only through `proposals.validity.invalidate`, with a `validity_event` and the status change, D1/FD03-01) or **consumption** (only by the posting attestation that uses it, same transaction). Consumed and REJECT confirmations are immutable history; later role, profile, account or restore events never touch them | S, I, U(superseded_*, consumed_*) | R-T-OWNER (insert) |
| `validity_event` | company_id, id, proposal_id, reason (as above), trigger_ref (membership, account, profile version, exception, restore, version), actor_kind ∈ {USER, SYSTEM, OPERATOR}, actor_id, from_status (`APPROVED_PENDING_POSTING`), to_status (`PENDING_APPROVAL`, or `PROPOSED` for VERSION_CHANGED), at | APP; inserted only together with the supersession of an actionable confirmation and the status change (I-13) | S, I | R-T, APP |
| `posting_attestation` | company_id, id, proposal_id, version_no, confirmation_id, designation_id, ledger_identity, external_key, actor_id, attested_at, note | IMM; UNIQUE (company_id, ledger_identity, external_key) — survives re-designation of the same ledger; UNIQUE (company_id, confirmation_id); trigger requires proposal `APPROVED_PENDING_POSTING` and an actionable confirmation, and marks that confirmation consumed in the same transaction (D1) | S, I | R-T, IMM |
| `readback` | company_id, id, proposal_id, attestation_id, snapshot_id, result ∈ {MATCH, NO_MATCH, MISMATCH, DUPLICATE, STALE, UNSUPPORTED}, mismatch_fields JSON ⊆ [key, entry_date, currency, account, amount, lines], matched_rows JSON (row_no, ledger_row_id), self_evidenced, ledger_identity, entry_key (`G:<group>` or `K:<external key>`), evaluated_by, evaluated_at | IMM; UNIQUE (company_id, attestation_id, snapshot_id); UNIQUE (company_id, ledger_identity, entry_key) WHERE MATCH (one ledger entry verifies one proposal); UNIQUE (company_id, attestation_id) WHERE MATCH; insert trigger recomputes the FC-04.03 result and refuses any row that differs (E-READBACK-GUARD) | S, I | R-T, IMM |

**Delivery (PROPOSED, F-07)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `invoice_of_record` | company_id, id, ledger_identity, invoice_number_norm, proposal_id, ledger_snapshot_id, ledger_row_no | UNIQUE (company_id, ledger_identity, invoice_number_norm) — stable across re-designation of the same ledger; IMM | S, I | R-T, IMM |
| `delivery_comparison` | company_id, id, invoice_of_record_id, artifact_source_id, artifact_fields JSON, ledger_fields JSON, result ∈ {MATCH, MISMATCH}, compared_by, compared_at | APP; refused once a delivery exists for the invoice of record (`E-DELIVERY-EXISTS`, FD03-05) | S, I | R-T, APP |
| `invoice_delivery` | company_id, id, invoice_of_record_id, comparison_id (the MATCH that created it), artifact_source_id, state ∈ {PREPARED, SENT_OWNER_ATTESTED, DELIVERY_UNVERIFIED}, prepared_by, prepared_at | UNIQUE (company_id, invoice_of_record_id); created only in the same transaction as its MATCH comparison; MUT(state) Owner only, transition trigger (§4.7) | S, I, U(state) | R-T |
| `delivery_attestation` | company_id, id, delivery_id, kind ∈ {SENT, OUTCOME_UNKNOWN, EVIDENCE}, sent_at, recipients_text, evidence_source_id, actor_id, at | IMM; INSERT R-T-OWNER | S, I | R-T-OWNER, APP |

**Workpapers (PROPOSED)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `product_template` | id, kind, version, sha256, spec JSON, enabled | only `GENERIC_DRAFT_V1` enabled in MVP | S | R-GLOBAL |
| `template_activation` | company_id, template_id, template_sha256, actor_id, at | IMM; INSERT R-T-OWNER | S, I | R-T-OWNER |
| `workpaper` | company_id, id, template_id, template_sha256, profile_version_no, title, period_start, period_end, created_by | IMM header; staleness computed (profile_version_no < current) | S, I | R-T |
| `workpaper_line` | company_id, id, workpaper_id, line_no, category, description, amount_minor, currency, source_type, source_id, is_assumption, assumption_text, tax_status ∈ {DRAFT, CPA_CONFIRMATION_REQUIRED, CPA_CONFIRMED}, supersedes_id, created_by | CHECK (source_id IS NOT NULL OR is_assumption); IMM except MUT(tax_status) via CPA conclusion trigger; edits create a superseding line (tax_status resets) | S, I, U(tax_status) | R-T |
| `cpa_conclusion` | company_id, id, line_id, actor_id, note, at | IMM; INSERT R-T-CPA | S, I | R-T-CPA, APP |
| `checklist_item` | id, topic, jurisdiction, official_url, retrieval_date, applicable_years, rule JSON | shipped product data; no tax-due, ITC-eligibility or deadline fields | S | R-GLOBAL |

**Skills and AI (PROPOSED, F-05)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `skill_template` | id, version, sha256, spec JSON, enabled | shipped, hashed, no client content | S | R-GLOBAL |
| `skill_version` | company_id, id, template_id NULL, version_no, spec JSON, spec_sha256, status ∈ {DRAFT, ACTIVE, SUPERSEDED, WITHDRAWN}, created_by | UNIQUE (company_id, template_id, version_no); one ACTIVE per (company, skill key); spec IMM; MUT(status) | S, I, U(status) | R-T (→ACTIVE requires activation row) |
| `skill_activation` | company_id, id, skill_version_id, spec_sha256, delta_sha256, actor_id, at | IMM; INSERT R-T-OWNER | S, I | R-T-OWNER, APP |
| `provider_policy` | company_id, version_no, allowed_providers TEXT[], allowed_categories TEXT[], paid_enabled, max_calls_per_task, actor_id, at | PK (company_id, version_no); CHECK paid_enabled = false; IMM; INSERT R-T-OWNER | S, I | R-T-OWNER |
| `task` | company_id, id, skill_version_id, status (§4.9), epoch, current_run_id, budget_calls_max, budget_calls_used (reserved calls, including failed and abandoned ones), checkpoint_version, created_by | MUT(status, epoch, current_run_id, budget_calls_used, checkpoint_version); CHECK budget_calls_used ≤ budget_calls_max; reservation atomic with run creation (FD03-03) | S, I, U(…) | R-T |
| `task_run` | company_id, id, task_id, provider, epoch, instance_epoch, skill_version_id, skill_spec_sha256, policy_version_no, initiated_by, company_ref (opaque per-run token sent instead of the company UUID), item_map (opaque item refs → line IDs; never sent), status ∈ {RUNNING, SUCCEEDED, FAILED, REJECTED_STALE, ABANDONED}, started_at, lease_expires_at, ended_at, failure_code, payload_sha256, response_sha256 | partial UNIQUE (company_id, task_id) WHERE status='RUNNING'; MUT(status, ended_at, failure_code, response_sha256) | S, I, U(…) | R-T |
| `task_checkpoint` | company_id, task_id, version_no, epoch, pinned JSON, items JSON (each with `verified` flag), created_by, at | PK (company_id, task_id, version_no); IMM | S, I | R-T, APP |

**Operations (PROPOSED, F-06)**

| Table | Key columns | Constraints | Runtime | Class |
|---|---|---|---|---|
| `company_quarantine` | company_id, restored_from_backup_id, restored_at, state ∈ {QUARANTINED, RELEASED}, released_by, released_at, release_snapshot_id | one row per company per restore; MUT(state, released_*) Owner only | S, U(…) | R-T-OWNER |
| `release_disposition` | company_id, id, restore backup id, proposal_id, disposition ∈ {POSTED_EXTERNALLY, NOT_POSTED}, evidence_source_id (required), actor_id, at | APP; INSERT R-T-OWNER, only while the company is QUARANTINED; used by FC-10.05 for a proposal whose release check is unevaluable; never infers an attestation (D4-R) | S, I | R-T-OWNER, APP |
| `custody_event` | company_id, id, status ∈ {UNVERIFIED, COMPLETE, INCOMPLETE}, evidence_ref, actor_id, at | APP; COMPLETE Owner only | S, I | R-T |

### 3.3 Relationships (summary)

company 1─* membership, invitation, profile_version, designation, every tenant table. source_record *─1 source_blob; source_record 0..1─1 related source (CHANGED). account 1─* statement 1─* txn_line; economic_event 1─* event_member (txn_line, source, manual_record, ledger_row); economic_event 1─0..1 open proposal. proposal 1─* proposal_version 1─* confirmation; proposal 1─* posting_attestation 1─* readback *─1 ledger_snapshot 1─* ledger_row. invoice proposal 1─0..1 invoice_of_record 1─0..1 invoice_delivery 1─* delivery_attestation. workpaper 1─* workpaper_line 1─* cpa_conclusion. skill_version 1─* task 1─* task_run, task_checkpoint; task_run → proposal/workpaper_line (origin). exception → any subject by (subject_type, subject_id) in the same company.

### 3.4 Tenancy security contract (IMPL; normative detail in `TFAI_F01_F02_Correction_Contract.md` §2–§10)

Summary of the implemented contract (unchanged from FSD 0.2 §3A except C-01):

- Roles: `tfai_migrator` (owns objects; Operator CLI; no tenant policies), `tfai_app` (runtime LOGIN, NOBYPASSRLS, owns nothing), `tfai_svc` (NOLOGIN owner of SECURITY DEFINER functions). No role has BYPASSRLS. FORCE RLS on every tenant table.
- Context helpers: `tfai_ctx_user_id()`, `tfai_ctx_company_id()` (SECURITY DEFINER; returns the setting only for a well-formed UUID in which the context user holds an ACTIVE membership), `tfai_ctx_role()`.
- Five SECURITY DEFINER tenancy functions (`tfai_create_company`, `tfai_create_client_company`, `tfai_invite_member`, `tfai_accept_invitation`, `tfai_change_membership`) with fixed `search_path = pg_catalog, pg_temp`, EXECUTE to `tfai_app` only; company-row lock; deferred last-Owner backstop.
- Request middleware: one transaction per request; `set_config(…, true)` transaction-local; identical 404 + DENY audit for non-member.
- **C-01 (QA-S01-006, PROPOSED; FD03-07):** `tfai_ctx_user_id()` additionally returns NULL unless `auth_user.is_active` is true, so read helpers and write functions share the same deactivation semantics (Django's `ModelBackend` already treats an inactive user's session as anonymous; C-01 adds the database layer). The last-Owner rule counts only Owners whose account is active: the deferred backstop (I-02) and `tfai_change_membership` reject any state in which an `ACTIVE` company has no ACTIVE Owner membership with an active account, and account deactivation (FC-01.13) is refused (`E-AUTH-LAST-OWNER-ACCOUNT`) if it would create such a state. Deactivation invalidates that user's confirmations atomically (FC-05.06); reactivation restores neither confirmations nor revoked memberships. Tests T01-24, T01-27, T01-29.
- **C-07 trust boundary (QA-S01-005; FD03-08):** the database trusts `app.user_id` set by the application. Only `tenancy.context.set_local` may call `set_config`, only with `request.user.pk` and a membership-validated company UUID; no raw SQL is assembled from request, source or AI input. RLS is defence in depth against application authorization mistakes, **not** isolation against arbitrary SQL executed as `tfai_app` or a compromised host/Operator (Architecture; R-MVP-01); no stronger database identity scheme is introduced. Static inventory (T01-26) alone is not acceptance evidence: the verification set is T01-26 plus the runtime negative sweep T01-30 (every tenant route with forged IDs, non-member, revoked member, inactive account, missing/malformed context, reused connection, bound SQL) together with T01-02.1, T01-04, T01-05, T01-22 and T01-24, re-run as each slice adds routes and executed independently on an official PostgreSQL 17 build (C-09).

**RLS conformance mapping (N-2).** Architecture normative refinement bullet 2 → implementation:

| Architecture text | Implementation (`tenancy/sql/b02_rls.sql`, `tenancy/context.py`, `tenancy/middleware.py`) | Relation | Evidence (builder) |
|---|---|---|---|
| Policies use `NULLIF(current_setting('app.company_id', true), '')::uuid`; missing context denies | Policies use `company_id = (SELECT tfai_ctx_company_id())`; helper reads `current_setting('app.company_id', true)` (missing-ok), returns NULL for missing or empty (regex fails), malformed (no cast attempted, so no `22P02` error), non-member and revoked context | Equivalent for a valid member UUID; **stronger** otherwise (membership-validated; never raises) | T01-04, T01-22 PASS |
| Transaction-local `app.user_id`, `app.company_id` via parameterized `set_config(…, true)` | `SELECT set_config(%s, %s, true)` inside `transaction.atomic()`; cleared at request start | Conforms | T01-05 PASS |
| Validate membership before setting company context | Middleware reads own ACTIVE membership first; else 404 + DENY | Conforms | T01-02.1 PASS |
| User-keyed listing exposes own memberships only | R-BOOT: own rows without context; context company rows only with context (D1, stricter) | Conforms (stricter) | T01-18 PASS |
| Trusted membership/invitation service without broad bypass | Five SECURITY DEFINER functions; no generic bypass | Conforms | T01-14, T01-19 PASS |
| Non-owner NOBYPASSRLS runtime; separate migration role; FORCE RLS | `00_roles.sql`; catalog test | Conforms | T01-14 PASS |
| Company composite keys and indexes | Not applicable until first parent–child tenant tables (B-04/B-05) | PROPOSED §3.1 | T01-03.2 BLOCKED |
| Pooled context reset test | `CONN_MAX_AGE` 60 s with transaction-local settings | Conforms | T01-05 PASS |
| Middleware covers exports and file serving | No export/file routes yet | PROPOSED FC-02.03, FC-10.06 | T01-02.2 BLOCKED |
| File storage `(company_id, sha256)` outside web root; no `MEDIA_URL` | Not yet built | PROPOSED FC-02.01/03 | T02-11 NOT_EXECUTED |
| No long AI calls in DB transactions; recheck membership, policy and epoch | Not yet built | PROPOSED FC-08.07/08 | T09-13/14 NOT_EXECUTED |

### 3.5 Integrity invariants

| ID | Invariant | Enforced by |
|---|---|---|
| I-01 | No tenant row is visible or writable outside the validated context company | RLS R-T (+ composite FKs) |
| I-02 | Every `ACTIVE` company has ≥ 1 ACTIVE Owner membership whose account is active (FD03-07) | company-row lock + deferred backstop (IMPL for memberships; active-account extension PROPOSED C-01) |
| I-03 | Source content (blob, filename, hash, uploader) never changes; only state columns move along §4.4 | grants + transition trigger |
| I-04 | At most one **actionable** APPROVE confirmation (non-superseded, unconsumed) per proposal; it binds the current version, content hash and profile material hash, and its confirmer must be an ACTIVE Owner with an active account **at each use**. Consumed and REJECT confirmations are historical facts and carry no current-authority condition (D1) | partial unique index + validity cascade + use-time recheck (FC-05.07, 05.09) |
| I-05 | A proposal reaches `APPROVED_PENDING_POSTING`/`REJECTED` only with an Owner confirmation for its current version in the same transaction | transition trigger (role + confirmation row) |
| I-06 | A proposal reaches `POSTED_PENDING_VERIFICATION` only with an attestation that consumes its actionable confirmation in the same transaction; `VERIFIED_POSTED` only with a `MATCH` readback. Posting facts (attestation, consumed confirmation, readback) are never altered by later events | transition trigger |
| I-07 | One external ledger key is attested once per ledger identity and verified for at most one proposal | unique index + readback DUPLICATE rule |
| I-08 | One open proposal per economic event; one delivery per invoice-of-record | partial unique indexes |
| I-09 | One `RUNNING` run per task; a result is written only by the task's `current_run_id`, before its lease expires, with epoch equal to the task epoch | partial unique index + FC-08.08 |
| I-10 | `paid_enabled` is always false | CHECK constraint |
| I-11 | Audit events are never updated or deleted | trigger (IMPL) |
| I-12 | Amounts are exact integers in minor units with a known currency exponent | types + FK to `currency` |
| I-13 | A proposal is `APPROVED_PENDING_POSTING` **iff** it has exactly one actionable APPROVE confirmation for its current version. Leaving that state happens only with exactly one of: supersession (`validity_event`, to `PENDING_APPROVAL`, or `PROPOSED` on a new version) or consumption (attestation, to `POSTED_PENDING_VERIFICATION`). Proposals in other states have no actionable confirmation. A `validity_event` without its supersession, or a consumption without its attestation, is rejected (D1) | deferred constraint triggers on `proposal`, `confirmation`, `posting_attestation` and `validity_event`, evaluated at COMMIT |
| I-14 | Every write transaction (web, CLI writer, AI result write) holds the shared backup lock for its whole duration; the backup command holds it exclusively | transaction-level advisory lock (FD03-04) |
| I-15 | Amounts never exceed ±10^15 minor units; no arithmetic or comparison mixes currencies | CHECK + `core.money` (FD03-10) |

---

## 4. Business state machines

All transitions write an `audit_event`. Under maintenance every mutating request is refused (`E-MAINTENANCE`); under company quarantine only the §4.11 allowlist is permitted (`E-QUAR-FROZEN`).

### 4.1 Company workspace (IMPL)
`OWNER_PENDING` —first-Owner acceptance (FC-01.05)→ `ACTIVE`. No other transition; no deletion. In `OWNER_PENDING` only draft preparation is permitted (§5).

### 4.2 Membership and invitation (IMPL)
Membership `ACTIVE` → `REVOKED` (terminal; re-invite creates a new row); `CHANGE_ROLE` in place (audited). Invitation: `PENDING` → `CONSUMED`; `EXPIRED` and `VOID` (inviter no longer entitled) are evaluated at acceptance; cancellation before expiry is P2 (OUT-06).

### 4.3 Account (Operator, PROPOSED C-08)
Web account `is_active` true ↔ false by Operator CLI only (FC-01.13). Deactivation is refused if any `ACTIVE` company would be left without an ACTIVE Owner whose account is active (`E-AUTH-LAST-OWNER-ACCOUNT`); otherwise it invalidates that user's confirmations in every company in the same transaction (FC-05.06), after which the CLI deletes the user's sessions. Inactive accounts cannot act or read (C-01). Reactivation restores neither confirmations nor revoked memberships (FD03-07).

### 4.4 Source (PROPOSED; three independent dimensions)

| Dimension | Values | Allowed transitions | Set by |
|---|---|---|---|
| Identity/version | UNIQUE, EXACT_DUPLICATE, CHANGED | none (fixed at insert; CHANGED is a same-filename candidate link, not proof of a prevailing version, DOC-008) | system at upload |
| Processing | NEW, EXTRACTED, EXTRACTION_FAILED, PROCESSED, UNRESOLVED | NEW→EXTRACTED \| EXTRACTION_FAILED; EXTRACTED→PROCESSED \| UNRESOLVED; UNRESOLVED→PROCESSED | system; member via FC-02.05 for UNRESOLVED→PROCESSED |
| Evidence quality | UNREVIEWED, PARTIALLY_VERIFIED, VERIFIED, CONFLICTING, UNSUPPORTED | UNREVIEWED→any; PARTIALLY_VERIFIED→VERIFIED \| CONFLICTING; CONFLICTING→VERIFIED (with reason); any→UNSUPPORTED | member (reason required) |

Any other transition is rejected by trigger (`E-STATE-TRANSITION`). Processing state never implies evidence quality, approval or posting (EXC-006, INT-010).

### 4.5 Statement and line matching (PROPOSED)
Statement `UNCHECKED` → `BALANCED` \| `BALANCE_FAILED` (recomputed on every import of the same statement version; no manual override). Line `UNMATCHED` → `MATCHED` (difference 0) \| `UNRESOLVED` (difference ≠ 0) → `RESOLVED_DIFFERENCE` (Owner, reason and evidence; never `MATCHED`).

### 4.6 Proposal / accounting (PROPOSED; corrected for F-03)

| From | Event (FC) | To | Guard (all checked inside one transaction after `SELECT … FOR UPDATE` on the proposal and `lock_version` CAS) |
|---|---|---|---|
| — | create (05.01) | `PROPOSED` v1 | member; economic event or source link; kind rules |
| `PROPOSED`, `VALIDATED`, `PENDING_APPROVAL`, `APPROVED_PENDING_POSTING` | new version (05.02) | `PROPOSED` | member; from `APPROVED_PENDING_POSTING` only through `proposals.validity.invalidate` (`VERSION_CHANGED`, to `PROPOSED`); from earlier states there is no actionable confirmation to supersede |
| `PROPOSED` | validate (05.03) | `VALIDATED` | deterministic checks pass (§6 FC-05.03) |
| `VALIDATED` | submit (05.04) | `PENDING_APPROVAL` | member; revalidates |
| `PENDING_APPROVAL` | approve (05.05) | `APPROVED_PENDING_POSTING` | **Owner**; revalidates against current profile and exceptions; version, content hash and profile material hash current; company `ACTIVE`; no maintenance or quarantine; confirmation row inserted |
| `PENDING_APPROVAL` | reject (05.05) | `REJECTED` (terminal) | **Owner**; confirmation row (REJECT) inserted |
| `APPROVED_PENDING_POSTING` | confirmer revoked, role changed or account deactivated / profile material change / HIGH or CRITICAL exception raised on the proposal, its event or its sources / restore release (05.06) | `PENDING_APPROVAL` | only via `proposals.validity.invalidate`: `validity_event` + set-once supersession + status change + audit `RECONFIRMATION_REQUIRED`, atomic with the triggering change (I-13) |
| `APPROVED_PENDING_POSTING` | attest posting (05.07) | `POSTED_PENDING_VERIFICATION` | member; after the lock, recheck: actionable confirmation and its confirmer still an ACTIVE Owner with an active account; ledger designated; external key unused for the ledger identity; no open HIGH/CRITICAL; not quarantined or in maintenance; the attestation **consumes** the confirmation in the same transaction (I-13) |
| `POSTED_PENDING_VERIFICATION` | readback `MATCH` (04.03) | `VERIFIED_POSTED` | §6 FC-04.03 predicate |
| `POSTED_PENDING_VERIFICATION` | readback `MISMATCH`/`DUPLICATE`/`UNSUPPORTED`/`STALE`/`NO_MATCH` | unchanged (+ exception for MISMATCH, DUPLICATE, UNSUPPORTED) | — |
| `VERIFIED_POSTED` | reconcile (05.11) | `RECONCILED` | linked bank line `MATCHED`, or `RESOLVED_DIFFERENCE` |
| `PROPOSED`, `VALIDATED`, `PENDING_APPROVAL` | withdraw (05.08) | `WITHDRAWN` (terminal) | creator or Owner |

Rules: (1) the canonical path after any edit is `PROPOSED → VALIDATED → PENDING_APPROVAL`; there is no direct edit-to-`PENDING_APPROVAL` path (T05-03 corrected). (2) Approval always reruns deterministic validation, so a profile or exception change between submission and approval cannot be approved through. (3) No transition out of `POSTED_PENDING_VERIFICATION` back to a pre-posting state: posting is an external fact; a wrong posting is corrected by an `ADJUSTMENT` proposal. (4) Serial safety (F-03): concurrent requests serialize on the proposal row; each request carries `lock_version`; a stale `lock_version` fails `E-VER-STALE`. The invariant is that no interleaving leaves a valid confirmation, actionable instructions or an attestation for a non-current version (T05-04, T05-17). (5) Validity (FD03-01): a confirmation loses effect only through `proposals.validity.invalidate`, which writes a `validity_event`, supersedes the confirmation (set-once) and changes the proposal status in one transaction; the deferred invariant I-13 rejects at COMMIT any transaction that supersedes without the status change, changes the status without exactly one supersession or consumption, consumes without an attestation, or inserts a `validity_event` without a supersession (T05-22). Every triggering path (new version, membership revoke or role change, account deactivation, profile change, exception raise, restore release) locks the company row and then the affected proposals `FOR UPDATE` in id order before applying its own change, so it serializes with approval and attestation. (6) Exception vs attestation: whichever locks the proposal first wins; an exception raised first moves the proposal to `PENDING_APPROVAL` and the attestation then fails its recheck; an attestation committed first stands and the exception stays attached to the posted proposal (T05-23). (7) Use-time recheck: attestation and actionable instructions recompute validity, including the confirmer's current role and account status, so lost authority is never honoured even if a cascade were missed (T05-24). (8) A wrong posted entry is corrected by an `ADJUSTMENT` proposal linked by `adjusts_proposal_id`; it is exempt from the one-open-proposal-per-event index, and at most one open ADJUSTMENT exists per adjusted proposal (T05-25). (9) Consumption vs supersession (D1): an attestation consumes the actionable confirmation; from then on the confirmation and attestation are history. Role changes, deactivation, profile changes and restore release act only on actionable confirmations and never alter `POSTED_PENDING_VERIFICATION` or later proposals or their history (T05-26, T05-27).

### 4.7 Invoice delivery (PROPOSED; independent of posting and payment)

| From | Event (FC) | To | Guard |
|---|---|---|---|
| — | register + compare (06.01/02) | `PREPARED` | invoice proposal `VERIFIED_POSTED` or `RECONCILED`; invoice of record unique per (ledger identity, invoice number); append-only comparison attempt; MATCH (number, date, total and tax equal the ledger row) creates the delivery in the same transaction; MISMATCH → `INVOICE_ARTIFACT_MISMATCH`, no delivery, and a corrected artifact may be compared again while no delivery exists |
| `PREPARED` | send attestation (06.03) | `SENT_OWNER_ATTESTED` | **Owner**; recipients and time |
| `PREPARED` | outcome unknown (06.04) | `DELIVERY_UNVERIFIED` | **Owner** |
| `DELIVERY_UNVERIFIED` | evidence attestation (06.05) | `SENT_OWNER_ATTESTED` | **Owner**; evidence source required |
| `SENT_OWNER_ATTESTED` | repeat attestation | unchanged | `DUPLICATE_SEND` exception; attestation appended |

No transition leads to any send or resend action; no transition returns to `PREPARED`. Once a delivery exists (in any state) no further comparison or preparation is accepted for that invoice of record (FD03-05).

### 4.8 Exception
`OPEN` → `RESOLVED` (reason; evidence for HIGH/CRITICAL; Owner for HIGH/CRITICAL). Resolution **never** changes a proposal's approval state (GATE-007, T05-13).

### 4.9 Skill version, task and run (PROPOSED; F-05)
- Skill version: `DRAFT` → `ACTIVE` (Owner activation; previous ACTIVE of the same skill key → `SUPERSEDED`); `DRAFT` → `WITHDRAWN`. No run on `DRAFT`.
- Task: `READY` → `RUNNING` → `COMPLETED` \| `COMPLETED_WITH_EXCEPTIONS` \| `BLOCKED` \| `FAILED`; `RUNNING` → `PAUSED_FOR_HANDOFF` (switch, outage, abandoned run) → `RUNNING` (new run, manual).
- Run: `RUNNING` → `SUCCEEDED` \| `FAILED(code)` \| `REJECTED_STALE` (epoch, membership, account, policy, Skill version, instance epoch, quarantine, or switch) \| `ABANDONED` (lease expired; detected on next access or at result write; no automatic retry). Only `task.current_run_id` may write a result, and only while `now < lease_expires_at` (strict). During maintenance a returning result is **discarded with no write of any kind** (I-14); the run stays `RUNNING` and is resolved `ABANDONED` by 08.11 after maintenance (D3). Each run reserves one budget call atomically at start; failed and abandoned calls stay counted. Terminal run states never change again.
- Switch (Owner): in one transaction, any `RUNNING` run is first terminalized `REJECTED_STALE` (`SWITCHED`) and `current_run_id` cleared; then task → `PAUSED_FOR_HANDOFF`, `epoch + 1`, checkpoint persisted; a run with the new provider starts only on explicit start. Any write carrying an old epoch or run ID → `E-EPOCH-STALE`.

### 4.10 Instance mode (PROPOSED; F-06)
`NORMAL` ⇄ `MAINTENANCE` (Operator CLI). Maintenance refuses new mutating web requests, CLI writes and AI result writes; the backup command also drains in-flight writers by taking the backup lock exclusively (I-14, FC-10.01). Restore sets `RESTORED_QUARANTINE` and a fresh `instance_epoch` before the application starts; `RESTORED_QUARANTINE` → `NORMAL` automatically when the last company is released.

### 4.11 Company quarantine (PROPOSED; F-06)
Created `QUARANTINED` for every company by the restore command; → `RELEASED` by that company's Owner only (FC-10.05). Other companies stay `QUARANTINED`. Release requires usable fresh ledger evidence covering the pending postings (fail closed); it first flags possible unrecorded postings, then invalidates every **actionable** pre-restore approval, flagged ones included; consumed confirmations and posting facts are history and stay unchanged. Flagged proposals stay blocked until the Owner resolves the flag with evidence and gives a new approval; no attestation is inferred (FD03-04, D1, D4).

**Quarantine allowlist** (everything else is `E-QUAR-FROZEN`): read views; draft export; source upload (FC-02.01/02/04/05); ledger snapshot import (FC-04.02) and readback evaluation including `VERIFIED_POSTED` (FC-04.03); statement import and checks (FC-03.02–03.04); exception raise and resolve; ledger designation only if none exists; Owner `release_disposition` records and release (FC-10.05); full export (FC-10.06, labelled QUARANTINED). Frozen: proposal create/version/validate/submit/approve/reject/withdraw, attestation, instructions, delivery, Skill activation and runs, membership and settings changes, reconciliation transition.

### 4.12 Custody status (PROPOSED)
Append-only events: default `UNVERIFIED`; Owner `COMPLETE` with evidence; any member appends `INCOMPLETE` with the gap; prior attestations preserved.

---

## 5. Role and authorization matrix

Enforcement column: **A** = `tenancy.authority.require()` in the service; **D** = database (RLS role check, SECURITY DEFINER function or trigger). Both are required where listed. Every action also requires an ACTIVE membership in the validated context company.

| Action | FC | Owner | CPA | User | OWNER_PENDING | Quarantined | Enforcement |
|---|---|---|---|---|---|---|---|
| Create company (self) | 01.03 | entitlement `COMPANY_CREATE` | — | — | n/a | n/a | D (IMPL) |
| Create client company | 01.04 | — | entitlement `CPA_CLIENT_CREATE` | — | n/a | n/a | D (IMPL) |
| Invite / grant / revoke / change role | 01.06, 01.07 | Yes | No (propose) | No (propose) | Denied | Denied | A + D (IMPL) |
| Profile, ledger designation, provider policy | 01.10, 01.11, 08.05 | Yes | Propose (01.15) | Propose (01.15) | Propose only | Designation only if none | A + D (R-T-OWNER) |
| Import sources, statements, snapshots | 02.01, 03.02, 04.02 | Yes | Yes | Yes | Yes | Yes | A + D |
| Edit drafts, create/version/validate/submit/withdraw proposals | 05.01–05.04, 05.08 | Yes | Yes | Yes | Draft only (no submit) | Denied | A |
| Run active Skill | 08.06 | Yes | Yes | Yes | Denied | Denied | A |
| Record posting attestation | 05.07 | Yes | Yes | Yes | Denied | Denied | A + D (trigger) |
| Request actionable posting instructions | 05.09 | Yes | Yes | Yes | Denied | Denied | A (guards) |
| Draft preview of instructions | 05.10 | Yes | Yes | Yes | Yes | Yes | A |
| Record CPA professional conclusion | 07.04 | No | Yes | No | Denied | Denied | A + D (R-T-CPA) |
| Confirm / reject proposal | 05.05 | Yes | No | No | Denied | Denied | A + D (R-T-OWNER, trigger) |
| Activate Skill / template | 08.03, 07.02 | Yes | No | No | Denied | Denied | A + D (R-T-OWNER) |
| Release restore quarantine | 10.05 | Yes | No | No | n/a | Yes (this is the release) | A + D |
| Record manual invoice send / outcome / evidence | 06.03–06.05 | Yes | No | No | Denied | Denied | A + D (R-T-OWNER) |
| Prepare invoice delivery (register + compare) | 06.01, 06.02 | Yes | Yes | Yes | Denied | Denied | A |
| Resolve exception LOW/MEDIUM/INFO | 09.02 | Yes | Yes | Yes | Yes | Yes | A |
| Resolve exception HIGH/CRITICAL; resolve match difference | 09.02, 03.09 | Yes | No | No | Denied | Yes (exceptions) | A + D |
| Draft export | 07.05 | Yes | Yes | Yes | Yes | Yes | A |
| Full export / offboarding | 10.06, 10.07 | Yes | No | No | Denied | Export yes; offboarding denied | A |
| Custody COMPLETE / INCOMPLETE | 10.08 | Both | INCOMPLETE | INCOMPLETE | Denied | Yes | A + D |
| View history (audit) | 09.04 | Yes | Yes | Yes | Yes | Yes | D (R-T) |
| Operator CLI functions | 01.01, 01.02, 01.13, 10.01–10.04, 10.09, 10.10 | — | — | — | — | — | host access + `tfai_migrator` |

`tenancy.authority.Action` (IMPL) covers the 14 matrix rows; B-04+ add actions `PREPARE_DELIVERY`, `RESOLVE_EXCEPTION_HIGH`, `RESOLVE_MATCH_DIFFERENCE`, `CUSTODY_COMPLETE` with the rows above. No action is permitted to the AI provider, to source content or to the Operator through the web.

---

## 6. Function contracts

Columns: **Auth** (M = any active member), **Pre**, **Post**, **Err**, **Tests**, **St** (status). Every contract writes an `audit_event`, runs inside the request transaction (or the stated transaction), and calls `authority.require()` first.

### FC-01 Tenancy and authority (M-01, M-05, M-12)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 01.01 bootstrap (CLI) | Operator | Empty installation | Instance row; first web user (DB CHECK: never staff/superuser); OPERATOR audit | E-BOOT-EXISTS | T12-01, T01-12 | IMPL |
| 01.02 provision account / entitlement (CLI) | Operator | — | Synthetic account; entitlement grant/revoke; OPERATOR audit | E-USER-EXISTS, E-USER-NOT-FOUND | T01-16 | IMPL |
| 01.03 create company | user with `COMPANY_CREATE` | — | `tfai_create_company`: ACTIVE; caller sole Owner | E-AUTH-REQUIRED, E-AUTH-ENTITLEMENT, E-INPUT-NAME | T01-16, T01-17 | IMPL |
| 01.04 create client | user with `CPA_CLIENT_CREATE` | Owner email ≠ caller | OWNER_PENDING; caller CPA; FIRST_OWNER invitation; token shown once (no-store response, C-02) | E-AUTH-ENTITLEMENT, E-INV-SELF, E-INPUT-* | T01-07, T01-16, T01-25 | IMPL+CORR |
| 01.05 accept invitation | signed-in pre-provisioned recipient | token valid; email equal; no ACTIVE membership; inviter still entitled | `tfai_accept_invitation` (row-locked, atomic); `INVITE_TOKEN_ONLY`; FIRST_OWNER → company ACTIVE. Token only in POST body | E-INV-INVALID, E-INV-EXPIRED, E-INV-RECIPIENT, E-INV-MEMBER | T01-08, T01-09 | IMPL |
| 01.06 invite member | Owner | context = company; ACTIVE | MEMBER invitation for OWNER/USER/CPA; token shown once (no-store, C-02) | E-ROLE-INVALID, E-NOT-FOUND, E-AUTH-ROLE, E-WS-PENDING, E-INPUT-* | T01-11, T01-13, T01-19, T01-21, T01-25 | IMPL+CORR |
| 01.07 change role / revoke | Owner (re-read after company lock) | ACTIVE; no self role change; ≥ 1 ACTIVE Owner with an active account remains | REVOKE or CHANGE_ROLE; denied from next request; in the same transaction the revoked or demoted member's confirmations are invalidated (FC-05.06: `CONFIRMER_REVOKED` / `CONFIRMER_ROLE_CHANGED`); their in-flight runs are rejected at result write (FC-08.08) | E-AUTH-ROLE, E-AUTH-SELF-ROLE, E-AUTH-LAST-OWNER, E-ROLE-INVALID, E-NOT-FOUND, E-WS-PENDING | T01-10, T01-11, T01-19, T01-20, T01-29, T05-06, T05-24, T12-04 | IMPL (active-account count and cascade PROPOSED) |
| 01.08 request context | — | authenticated; ACTIVE membership; **account active (C-01)** | transaction-local context; else identical 404 + DENY | E-NOT-FOUND | T01-01…T01-06, T01-22, T01-24, T01-26, T01-30 | IMPL+CORR |
| 01.09 admin and host guard | — | — | no admin app/route (`tfai.E002`); DB CHECK no staff/superuser; no self-registration; loopback `ALLOWED_HOSTS` (`tfai.E001`) | — | T01-12, T01-23 | IMPL |
| 01.10 profile version | Owner | — | new IMM version; `material_hash` recomputed; if changed: FC-05.06 cascade, workpapers flagged stale | E-AUTH-ROLE | T05-05, T10-04 | PROPOSED |
| 01.11 ledger designation | Owner | at most one current; no proposal `APPROVED_PENDING_POSTING` or `POSTED_PENDING_VERIFICATION` | designation (system name, ledger identity, readback key, snapshot mapping); profile version bumped (material) | E-AUTH-ROLE, E-LEDGER-EXISTS, E-LEDGER-PENDING | T04-15, T04-25 | PROPOSED |
| 01.12 authority matrix | — | — | `authority.require(tenant, action)` per §5; OWNER_PENDING draft-only | E-AUTH-ROLE, E-WS-PENDING | T01-07, T01-08, T01-21 | IMPL |
| 01.13 deactivate / reactivate account (CLI) | Operator | account exists; deactivation must leave every `ACTIVE` company with an ACTIVE Owner whose account is active | one transaction through `tfai_op_set_account_active` (SECURITY DEFINER, owner `tfai_svc`, EXECUTE to `tfai_migrator` only): `is_active` toggled; on deactivation the user's confirmations in every company are invalidated (`CONFIRMER_DEACTIVATED`, FC-05.06); then the CLI deletes the user's sessions; OPERATOR audit. Reactivation restores neither confirmations nor memberships | E-USER-NOT-FOUND, E-AUTH-LAST-OWNER-ACCOUNT | T01-27, T01-29, T05-24 | PROPOSED (C-08) |
| 01.14 company home and switcher | M | — | lists own ACTIVE memberships only; explicit company selection | — | T01-01, T10-01 | IMPL (home) / PROPOSED (worklist counts) |
| 01.15 settings change proposal | CPA, User | — | `settings_change_request` OPEN; Owner applies (real setting function) or declines | E-AUTH-ROLE | T01-28 | PROPOSED |

### FC-02 Sources (M-02)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 02.01 upload | M | size ≤ 20 MiB; not maintenance | blob stored by (company, sha256) outside web root (deduplicated within the company only); `source_record` with identity UNIQUE / EXACT_DUPLICATE (same bytes, linked) / CHANGED (same filename, new bytes, linked); processing by media type: CSV → `EXTRACTED` (parsed only by an explicit import, FC-03.02/04.02); PDF with text layer / plain text → evidence-only text `EXTRACTED`; anything else → `EXTRACTION_FAILED` + `UNSUPPORTED_FORMAT` | E-FMT-SIZE | T02-01…T02-05, T01-06, T02-11 | PROPOSED |
| 02.02 untrusted scan | system (in upload) | extracted text | rule patterns → `UNTRUSTED_REQUEST` (MEDIUM); bank-detail change → `BANK_DETAIL_CHANGE` (HIGH); never changes configuration, recipients, permissions or Skills | — | T02-06…T02-08 | PROPOSED |
| 02.03 download | M | membership rechecked per request | streams blob with `Content-Disposition: attachment`, `X-Content-Type-Options: nosniff`, `Cache-Control: private, no-store`; no signed or bearer URLs | E-NOT-FOUND | T01-02.3, T02-11, T12-04 | PROPOSED |
| 02.04 manual record | M | attachment registered | `manual_record` linked to source; evidence `UNREVIEWED`; corrections supersede | E-INPUT-* | T03-07 | PROPOSED |
| 02.05 state transition | M (system for processing) | §4.4 table; reason for evidence changes | state columns updated; `state_version` + 1 | E-STATE-TRANSITION, E-VER-STALE | T02-09, T02-10 | PROPOSED |

### FC-03 Banking (M-03)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 03.01 register account | M (kind change Owner) | — | account with masked identifier (last ≤ 4 visible) | E-ID-UNMASKED | T03-12 | PROPOSED |
| 03.02 import statement | M | STATEMENT_CSV source; mapping; opening/closing entered from evidence; period | statement + lines; amounts parsed to minor units by currency exponent; digit runs ≥ 8 in descriptions masked; source → PROCESSED | E-AMT-PRECISION, E-AMT-RANGE, E-MAP-INVALID, E-CURRENCY, E-CURRENCY-MIX | T03-05, T03-12, T03-13 | PROPOSED |
| 03.03 balance check | system | statement imported | `opening + ΣINCREASE − ΣDECREASE = closing` (liability balances are amounts owed) → BALANCED; else BALANCE_FAILED + HIGH | — | T03-01…T03-04 | PROPOSED |
| 03.04 coverage check | system | ≥ 2 statements for account | GAP / OVERLAP exceptions (MEDIUM) | — | T03-11 | PROPOSED |
| 03.05 economic events and dedupe | system suggests; M confirms | — | exact duplicate lines (same statement re-import) linked, not double counted; cross-source candidate (same amount and currency, dates within ±3 days, matching reference) suggested; a member confirms grouping; no automatic merge; one open proposal per event | — | T03-07 | PROPOSED |
| 03.06 transfer pairing | M | both accounts own | event `TRANSFER` (or `CARD_SETTLEMENT`); no expense proposal | — | T03-08 | PROPOSED |
| 03.07 manual match | M | — | difference = left − right; 0 → MATCHED; else UNRESOLVED + `MATCH_DIFFERENCE` (MEDIUM) | — | T03-09, T03-10 | PROPOSED |
| 03.08 foreign currency | system | non-functional-currency line | stored in its own currency; no CAD value without settlement evidence → `FX_UNSUPPORTED` (MEDIUM) | — | T03-06 | PROPOSED |
| 03.09 resolve match difference | Owner | UNRESOLVED; reason; evidence ref | RESOLVED_DIFFERENCE; exception resolved; never MATCHED | E-AUTH-ROLE | T03-09, T05-21 | PROPOSED |

### FC-04 Ledger readback (M-04; F-04)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 04.01 designation required | — | — | actionable instructions (05.09) and attestation (05.07) refused without a current designation | E-LEDGER-UNDESIGNATED | T04-15 | PROPOSED |
| 04.02 import snapshot | M | LEDGER_SNAPSHOT source; current designation's mapping; `as_of`, period and its coverage basis required; `as_of` ≤ upload time | snapshot + rows (`entry_group_key` from the group column, if declared); `form` from mapping: UNSUPPORTED if the mapping lacks key, account or amount columns, declares no `entry_identity`, or the designation's readback key is `TFAI_REFERENCE_IN_MEMO` without `GROUP_COLUMN` identity (D2-R); age (`now − as_of`), uploader and coverage basis displayed; EXACT_DUPLICATE source recorded but marked non-fresh | E-MAP-INVALID, E-SNAPSHOT-ASOF | T04-03, T04-18, T04-23 | PROPOSED |
| 04.03 readback evaluation | system after 04.02 (and on request) | each attestation whose proposal is `POSTED_PENDING_VERIFICATION` and whose ledger identity equals that of the snapshot's designation | **1. Carrier rows:** `LEDGER_ENTRY_ID` → rows whose external-key column equals the attested key; `TFAI_REFERENCE_IN_MEMO` → rows whose memo contains the whole token `TFAI-<proposal UUID>-v<n>` (delimited, case-sensitive; `…-v1` never matches `…-v10`). **2. Entry identity (declared by the mapping, D2-R):** `GROUP_COLUMN` (either readback key) → if **any** row of the snapshot has a NULL or blank group key, readback is **UNSUPPORTED** (membership unknowable, including ungrouped tokenless rows); carrier rows in > 1 distinct group → **DUPLICATE** (never combined); otherwise the entry = **every** row with that group key, including rows without the key or token. `EXTERNAL_KEY` (only with `LEDGER_ENTRY_ID`) → the entry = all carrier rows; any row with a blank external key → **UNSUPPORTED**. No declared identity → form UNSUPPORTED. **3. Contradiction:** any row of the entry carrying another proposal's token or a different external key → **MISMATCH** (`key`). **4. Results:** **STALE** if `as_of ≤ attested_at` or the snapshot is non-fresh; **UNSUPPORTED** if form UNSUPPORTED or the kind needs lines the form lacks (+ `READBACK_UNSUPPORTED` MEDIUM); **NO_MATCH** if no carrier row; **DUPLICATE** also if the key is already verified for another proposal (+ `READBACK_DUPLICATE` HIGH); **MISMATCH** if the complete entry differs from the approved version in entry date, currency or the multiset of (account_code, debit_minor, credit_minor) after canonicalization (account code per mapping rule EXACT/CASEFOLD, integer amounts, ISO dates, upper-case currency) — INVOICE_LIST form: invoice number, date, total, tax (+ `READBACK_MISMATCH` HIGH with field list); **MATCH** otherwise → `VERIFIED_POSTED`, PST-004 links. No fuzzy or tolerance matching. Until the invoice module delivers the INVOICE_LIST comparison, an INVOICE_LIST snapshot reads back UNSUPPORTED (never MATCH). Same uploader and attester → INFO `SELF_EVIDENCED`. A wrong posted entry is corrected by an `ADJUSTMENT` proposal, never by editing posted history | — | T04-03…T04-07, T04-16…T04-20, T04-23, T04-24, T04-28…T04-31 | PROPOSED |
| 04.04 snapshot freshness | system | — | A snapshot is *fresh evidence* for an event at time t iff `as_of > t`, `uploaded_at > t` and its source identity is not EXACT_DUPLICATE of an earlier upload. Used by 04.03 (t = attested_at) and 10.05 (t = restored_at) | — | T04-18, T11-09 | PROPOSED |

### FC-05 Proposals and confirmation (M-04, M-05; F-03)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 05.01 create | M | kind allowed; BILL only with unpaid evidence (AP-004, PST-007); economic event or source link; `ADJUSTMENT`: `adjusts_proposal_id` of a posted proposal, no economic event, no other open ADJUSTMENT for it | `PROPOSED` v1; content canonicalized and hashed; origin MANUAL or SKILL | E-KIND-UNSUPPORTED, E-INPUT-*, E-ADJ-OPEN | T05-12, T05-25 | PROPOSED |
| 05.02 new version | M | §4.6 pre-posting states; `lock_version` current | immutable vN+1; status `PROPOSED`; from `APPROVED_PENDING_POSTING` the actionable confirmation is superseded through `proposals.validity.invalidate` (`VERSION_CHANGED`) | E-VER-STALE, E-QUAR-FROZEN | T05-03, T05-16 | PROPOSED |
| 05.03 validate | M | `PROPOSED` | Σdebit = Σcredit per currency; known currency; ≥ 1 source/event link (or `NO_POSTING`); account codes present; entry date within profile fiscal periods; no open HIGH/CRITICAL on proposal, event or sources → `VALIDATED`; else exceptions listed, status unchanged | E-VALIDATION | T05-07 | PROPOSED |
| 05.04 submit | M | `VALIDATED`; revalidate | `PENDING_APPROVAL` | E-VALIDATION, E-VER-STALE | T05-03, T05-07 | PROPOSED |
| 05.05 approve / reject | **Owner** | `PENDING_APPROVAL`; row lock + CAS; revalidate; version/hash/profile hash current; company ACTIVE; not maintenance/quarantine | APPROVE → `APPROVED_PENDING_POSTING`; REJECT → `REJECTED`; confirmation row (I-04, I-05) | E-AUTH-ROLE, E-VER-STALE, E-VALIDATION, E-EXC-OPEN, E-QUAR-FROZEN, E-MAINTENANCE | T05-01…T05-04, T05-08, T05-17, T05-18, T05-19, T05-28, T04-01, T01-07.2, T01-08.2, T01-02.4 | PROPOSED |
| 05.06 validity cascade | system, only via `proposals.validity.invalidate` | events: new version; confirmer revoked, role changed or account deactivated; profile material change; HIGH/CRITICAL exception on the proposal, its event or sources; restore release | in **one** transaction, after locking the company and then the affected proposals `FOR UPDATE` in id order: insert `validity_event`, supersede the confirmation (set-once), move `APPROVED_PENDING_POSTING` → `PENDING_APPROVAL` (→ `PROPOSED` for a new version), bump `lock_version`, audit `RECONFIRMATION_REQUIRED`. The triggering change commits in the same transaction or not at all; I-13 is checked at COMMIT. Proposals already `POSTED_PENDING_VERIFICATION` or later are not reverted (posting is an external fact); a late exception stays attached to them; consumed and REJECT confirmations are never superseded (D1) | — | T05-05, T05-06, T05-15, T05-22, T05-23, T05-24, T05-27, T11-06 | PROPOSED |
| 05.07 posting attestation | M | lock the proposal, then recheck: `APPROVED_PENDING_POSTING`; confirmation non-superseded **and** its confirmer still an ACTIVE Owner with an active account; version/hash/profile hash current; designation current; `external_key` non-empty and unused for the ledger identity; no open HIGH/CRITICAL; not quarantined or in maintenance | attestation; the confirmation is marked consumed; `POSTED_PENDING_VERIFICATION`; no claim of posting | E-VER-STALE, E-LEDGER-UNDESIGNATED, E-ATTEST-KEY-USED, E-EXC-OPEN, E-MAINTENANCE | T04-02, T05-03, T05-15, T05-23, T05-24, T05-26 | PROPOSED |
| 05.08 withdraw | creator or Owner | pre-approval state | `WITHDRAWN` | E-AUTH-ROLE, E-STATE-TRANSITION | T05-20 | PROPOSED |
| 05.09 actionable posting instructions | M | the 05.07 recheck (current version = confirmed version; confirmer still ACTIVE Owner with an active account; company ACTIVE; not quarantined or in maintenance; designation current; no open HIGH/CRITICAL) | human-readable instructions for the designated ledger (transaction type, date, accounts, amounts, tax, memo with the reference token `TFAI-<proposal UUID>-v<n>`); **no API path** | E-NOT-ACTIONABLE (with reasons), E-LEDGER-UNDESIGNATED | T04-14, T04-15, T05-09, T05-14, T05-24, T05-28 | PROPOSED |
| 05.10 draft preview | M | any state before `POSTED_PENDING_VERIFICATION` | same layout, watermarked "DRAFT — NOT APPROVED — DO NOT POST"; no reference code; never offered as instructions | — | T05-14 | PROPOSED |
| 05.11 reconcile | M | `VERIFIED_POSTED`; linked bank line MATCHED or RESOLVED_DIFFERENCE | `RECONCILED` | E-STATE-TRANSITION | T05-21 | PROPOSED |

### FC-06 Invoice delivery evidence (M-04; D-02 Owner-only send; F-07)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 06.01 register artifact / invoice of record | M | invoice proposal `VERIFIED_POSTED` or `RECONCILED`; artifact source registered | `invoice_of_record` keyed by (ledger identity, normalized invoice number from the verified ledger row), created once and stable across re-designation of the same ledger; further artifacts for the same invoice and proposal are accepted for comparison while no delivery exists; registration by a **different proposal** resolving to the same invoice, or any registration after a delivery exists → `E-DELIVERY-EXISTS` + `POTENTIAL_REPEAT_DELIVERY` (HIGH) linked to both | E-DELIVERY-EXISTS | T04-09, T04-21, T04-26, T04-27 | PROPOSED |
| 06.02 compare | M enters/confirms artifact number, date, total, tax | no delivery exists for the invoice of record | append-only `delivery_comparison`; MATCH → delivery `PREPARED` created in the same transaction (unique per invoice of record); MISMATCH → `INVOICE_ARTIFACT_MISMATCH` (HIGH), no delivery; a corrected artifact may be compared again until a delivery exists, never after `PREPARED`, `SENT_OWNER_ATTESTED` or `DELIVERY_UNVERIFIED` | E-DELIVERY-EXISTS | T04-08, T04-09, T04-26 | PROPOSED |
| 06.03 send attestation | **Owner** | `PREPARED` | `SENT_OWNER_ATTESTED`; recipients, time; repeat → `DUPLICATE_SEND`, no state change | E-AUTH-ROLE | T04-10…T04-12 | PROPOSED |
| 06.04 outcome unknown | **Owner** | `PREPARED` | `DELIVERY_UNVERIFIED` | E-AUTH-ROLE | T04-13 | PROPOSED |
| 06.05 evidence attestation | **Owner** | `DELIVERY_UNVERIFIED`; evidence source | `SENT_OWNER_ATTESTED`; never a send action | E-AUTH-ROLE, E-INPUT-EVIDENCE | T04-22 | PROPOSED |

### FC-07 Workpapers and checklist (M-06, M-07)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 07.01 template catalogue | M | — | shipped templates with hash and enabled flag; only `GENERIC_DRAFT_V1` enabled | — | T06-06 | PROPOSED |
| 07.02 template activation | **Owner** | template enabled | activation bound to template hash | E-TEMPLATE-DISABLED | T06-06 | PROPOSED |
| 07.03 workpaper edit | M | activated template | lines source-linked or `ASSUMPTION`; tax status `DRAFT`/`CPA_CONFIRMATION_REQUIRED`; edits supersede lines | E-WP-UNSOURCED | T06-01, T06-02 | PROPOSED |
| 07.04 CPA conclusion | **CPA** | line exists | `cpa_conclusion`; line `CPA_CONFIRMED`; grants no Owner authority | E-AUTH-ROLE | T06-03, T06-04 | PROPOSED |
| 07.05 draft export | M | — | CSV + Markdown with DRAFT label, template and profile version, source refs, assumptions and unresolved items; current company only; stale flag if profile changed | — | T06-05, T10-03 | PROPOSED |
| 07.06 Ontario CCPC/HST checklist | M | — | computed on request by a read-only tool (flags in the result; ARITHMETIC_MISMATCH and SHORT_PERIOD are item flags, not stored exceptions); shipped items CK-01…CK-10 retrieved 2026-11-26 for tax year 2026, supported years 2025–2026 (others BLOCKED UNSUPPORTED_YEAR; a non-verified year shows UNVERIFIED_FOR_YEAR with findings kept as flags): each item official URL + retrieval date or `UNVERIFIED_FOR_YEAR`; `BLOCKED` for missing facts or unsupported year; `SHORT_PERIOD`; non-resident payee / imported service `CPA_CONFIRMATION_REQUIRED`; subtotal + tax = total arithmetic only (`ARITHMETIC_MISMATCH`); no tax-due, ITC-eligibility or deadline output | — | T07-01…T07-06 | PROPOSED |

### FC-08 Skills and AI (M-08, M-09; F-05)

| FC | Auth | Pre | Post | Err | Tests | St |
|---|---|---|---|---|---|---|
| 08.01 draft Skill version | M | declarative spec only (§7.5); from shipped template or company copy of it | `DRAFT` version, spec hashed | E-SKILL-SPEC | T08-01 | PROPOSED |
| 08.02 permission delta | system | prior ACTIVE exists | exact diff of inputs, outputs, data categories, providers, budget | — | T08-03 | PROPOSED |
| 08.03 activate | **Owner** | delta displayed; delta hash submitted equals recomputed | `ACTIVE`; previous `SUPERSEDED`; activation row | E-AUTH-ROLE, E-VER-STALE | T08-01, T08-04 | PROPOSED |
| 08.04 isolation | — | — | no copy/export of company Skills; cross-company reference 404; templates hashed, no client content | E-NOT-FOUND | T08-05, T08-06 | PROPOSED |
| 08.05 provider policy | **Owner** | — | new IMM policy version: allowed providers ⊆ {MOCK_A, MOCK_B, OPENAI, CLAUDE}; allowed data categories; `paid_enabled` false (CHECK); max calls per task | E-PAID-DISABLED | T09-04.1, T09-04.2, T09-07 | PROPOSED |
| 08.06 start run | M | Skill version ACTIVE; provider ∈ spec ∩ policy; spec data categories ⊆ policy categories; input objects classified within those categories; no RUNNING run (after the 08.11 lease check); company ACTIVE; not quarantined or in maintenance; provider not paid | one transaction with the task row locked: **reserve** one call (`budget_calls_used + 1 ≤ max`, else `E-BUDGET`; failed and abandoned calls stay counted); create run `RUNNING` bound to company, initiating actor, Skill spec hash, policy version, task epoch and instance epoch; set `task.current_run_id`; lease = now + 5 min | E-POL-PROVIDER, E-POL-CATEGORY, E-BUDGET, E-RUN-ACTIVE, E-PAID-DISABLED, E-MAINTENANCE | T09-04.1, T09-09, T09-12, T09-18, T12-04 | PROPOSED |
| 08.07 adapter call | system, **outside** any DB transaction | run committed `RUNNING` | payload assembled from the current company only and the permitted categories; identifiers masked; no secrets; payload hash stored; adapter has no tools and no DB access | E-PROVIDER-UNAVAILABLE | T09-03, T09-10 | PROPOSED |
| 08.08 write result | system | **if the instance is in maintenance: discard the result, write nothing (no business row, no run update), return** — the run is later resolved by 08.11 (D3). Otherwise a new short transaction; lock the task; recheck: run is `task.current_run_id` and `RUNNING` (a terminal run never changes again); `now < lease_expires_at`, strict, with `now` the actual clock after the locks and again before draft writes (else run `ABANDONED`, result discarded); policy and activation changes serialize with start and result (S03R-07); run epoch = task epoch; instance epoch unchanged; not quarantined; initiating actor's account active and membership ACTIVE; Skill version still ACTIVE with the same hash; current policy still allows provider and categories; output schema valid | drafts (always `PROPOSED`/`DRAFT`, origin `SKILL` with FK to the run, linked by the line's source); H-1 relay: only the initiating member (the authenticated user who started the run; every H-1 call is its own connection, so no connection is bound) may write the result of a live run (else `E-RUN-STALE`), but any member's relay of a run whose initiator lost access ends it `REJECTED_STALE`; run `SUCCEEDED`; otherwise run `REJECTED_STALE`, `ABANDONED` or `FAILED(SKILL_OUTPUT_INVALID)` and nothing written except the run row and exception; no automatic retry | E-EPOCH-STALE, E-RUN-STALE, E-RUN-EXPIRED, E-MAINTENANCE | T08-01, T08-02, T09-02, T09-11, T09-13, T09-14, T09-15, T09-17, T09-20, T09-21 | PROPOSED |
| 08.09 switch provider | **Owner** | task unfinished; target allowed | one transaction with the task locked: a `RUNNING` run is first terminalized `REJECTED_STALE` (`SWITCHED`) and `current_run_id` cleared; `PAUSED_FOR_HANDOFF`; epoch + 1; checkpoint with pinned versions; unverified items revalidated before reuse; budget preserved; a new run starts only by explicit 08.06 | E-POL-PROVIDER | T09-01, T09-04.2, T09-05, T09-06, T09-08, T09-19 | PROPOSED |
| 08.10 budget | system | — | counters per task, preserved across switch; zero paid calls | E-BUDGET | T09-05 | PROPOSED |
| 08.11 stale run recovery | system on next task access (H-1: `task_get` is therefore a writing tool, refused in maintenance) and at every start and result write; lease clock `tfai_clock()` = now() unless the Operator injects a time for boundary tests | RUNNING run with `now ≥ lease_expires_at` (same boundary as 08.08) | run `ABANDONED` (its reserved call stays counted); `current_run_id` cleared; task `PAUSED_FOR_HANDOFF`; exception `RUN_ABANDONED` (LOW); **no automatic retry**; a member may start a new run | — | T09-16, T09-17, T09-20, T09-21 | PROPOSED |
| 08.12 manual provider (export/import) | M | policy allows `MANUAL` (M-01); P2 stretch | run payload returned by the run start (masked as for any provider; lease 30 min); the initiating member's verbatim JSON response uploaded as a source after the start and accepted only through `task_run_result_manual`, then processed by 08.08 with the same guards (`docs/design/TFAI_B23_Manual_Provider_Spec.md` M-01…M-08) | as 08.08, E-RUN-MANUAL, E-RUN-MANUAL-SOURCE | B-23 tests (`tests/test_b23_manual_provider.py`) | PROPOSED (specified by the builder; implemented) |

### FC-09 Exceptions and audit

| FC | Auth | Pre | Post | Tests | St |
|---|---|---|---|---|---|
| 09.01 raise | system / M | — | exception with code, risk, subject, evidence; triggers FC-05.06 if HIGH/CRITICAL on an approved proposal's subject | T02-05, T05-15 | PROPOSED |
| 09.02 resolve | M; **Owner** for HIGH/CRITICAL | OPEN; reason (and evidence for HIGH/CRITICAL) | `RESOLVED`; never changes proposal approval state | T05-13 | PROPOSED |
| 09.03 audit append | system | — | append-only `audit_event` | T05-10, T01-15 | IMPL (core) |
| 09.04 history view | M | — | company audit events, filterable by subject; read-only | T05-10 | PROPOSED |

### FC-10 Operations (M-11, M-12; F-06)

| FC | Auth | Pre | Post | Tests | St |
|---|---|---|---|---|---|
| 10.01 backup (CLI) | Operator | instance `MAINTENANCE` (10.10) | the command takes the backup lock **exclusively** (I-14); this waits until every in-flight write transaction (web request, CLI writer, AI result write — each holds the shared lock for its whole transaction, and blob files are written before that transaction commits) has finished, and blocks new ones; then consistent `pg_dump` + copy of every registered blob + manifest (SHA-256 per member, DB dump hash, blob count, instance epoch, software commit); lock released after the blob copy; encrypted with `age` to the Operator recipient key; backup ID in instance audit | T11-01, T11-08, T11-13 | PROPOSED |
| 10.02 verify (CLI) | Operator | — | decrypt (authentication failure fails), check every manifest member hash and count; fail closed | T11-02, T11-12 | PROPOSED |
| 10.03 restore (CLI) | Operator | verify passes; empty target database and volume | restore; **before app start**: instance `RESTORED_QUARANTINE`, fresh `instance_epoch`, backup ID, `restored_at`; `company_quarantine` QUARANTINED per company; all sessions deleted | T11-03 | PROPOSED |
| 10.04 startup integrity | system at start | — | every registered blob present with matching hash, else refuse start `BLOB_MISSING`/`BLOB_MISMATCH` | T11-03, T11-07 | PROPOSED |
| 10.05 quarantine release | **Owner** of that company | company QUARANTINED; current designation; a **usable** fresh snapshot of that designation's ledger: fresh (04.04, t = `restored_at`); form not UNSUPPORTED; declared entry identity (04.03); coverage basis `EXPORT_HEADER` or `EVIDENCE_SOURCE` (never `DECLARED`) with `period_start` ≤ the earliest entry date of any `APPROVED_PENDING_POSTING` or `POSTED_PENDING_VERIFICATION` proposal and ≤ the backup's creation date, and `period_end` ≥ the date of `restored_at`; otherwise refused `E-RELEASE-EVIDENCE` (fail closed) | one transaction, in this order (D4-R): **(1)** every `POSTED_PENDING_VERIFICATION` proposal: readback (04.03) on the snapshot; the check is **evaluable** unless the result is UNSUPPORTED. **(2)** every `APPROVED_PENDING_POSTING` proposal: posting search for its reference token; **evaluable only** if the snapshot mapping has a memo/reference column (memo-reference designation, or a mapped memo column under `LEDGER_ENTRY_ID`); token found → `POSSIBLE_UNRECORDED_POSTING` (HIGH); token not found in an evaluable, covered search → recorded as `NOT_FOUND_IN_COVERAGE`. Inability to search is **never** treated as absence. **(3)** if any check in (1) or (2) is unevaluable, release is refused `E-RELEASE-EVIDENCE` **unless** the Owner has recorded, while quarantined, a `release_disposition` for that proposal with an evidence source (`POSTED_EXTERNALLY` → flag `POSSIBLE_UNRECORDED_POSTING`; `NOT_POSTED` → no flag); no attestation is inferred. **(4)** every **actionable** pre-restore confirmation invalidated (`RESTORE_RELEASE`, FC-05.06), flagged ones included; consumed and REJECT confirmations and all posting facts unchanged (D1). **(5)** company `RELEASED`. A flagged proposal stays blocked from re-approval until the Owner resolves the flag with evidence; resolution never restores approval; no replay; other companies unaffected | T11-04…T11-06, T11-09…T11-11, T11-14…T11-17 | PROPOSED |
| 10.06 full export | **Owner** | — | streamed ZIP: JSON Lines per table, blobs, `SHA256SUMS`, README; confirmations and activations flagged `non_executable`; excludes password hashes, sessions, invitation token hashes, secrets; secret-canary scan before streaming; no stored export file or URL | T12-02, T12-03, T01-02.5 | PROPOSED |
| 10.07 offboarding | **Owner** | — | revoke non-Owner memberships; export; offboarding record; **no deletion** | T05-11 | PROPOSED |
| 10.08 custody status | Owner `COMPLETE`; M `INCOMPLETE` | evidence ref | append-only events | T12-06 | PROPOSED |
| 10.09 runtime configuration guard | system at every runtime entry point | — | the guard is **invoked explicitly** in `tfai_site/wsgi.py` at application load, in `manage.py runserver` and in any future runtime entry point (not left to automatic management-command checks): start refused if operator DB variables are present (`tfai.E003`) or the connected role is superuser, BYPASSRLS, owns objects, or is/inherits `tfai_migrator` or `tfai_svc` (`tfai.E004`); separate env files `.env.app` and `.env.operator`; Compose operator commands run in a non-published one-off service | T12-07, T12-08, T12-12 | PROPOSED (C-03) |
| 10.10 maintenance mode (CLI) | Operator | — | `NORMAL` ⇄ `MAINTENANCE`; mutating requests → 503 `E-MAINTENANCE`; CLI writers refuse and AI results are discarded without any write (08.08); draining of in-flight writers is done by the backup lock (10.01) | T09-20, T11-08, T11-13 | PROPOSED; minimum mode and guard in alpha item B-11A (D5); backup in B-19 |
| 10.11 test and install harness safety (engineering contract, not a product function) | Operator / test runner | — | the test runner and database bootstrap act only on a cluster that carries the disposable marker **and** a database named `tfai_test_*`, both checked before any DROP/CREATE/ALTER; the test harness has no adopt or override flag; the install bootstrap never ALTERs an existing role and accepts a pre-existing role only if its attributes already equal the contract; smoke cleanup terminates only the validated PID it started | T12-09, T12-10 | PROPOSED (C-04, C-05) |
| 10.12 evidence derivation (engineering contract) | builder / QA | — | §10.3: run-specific output and run ID; commit, clean tree and measured versions recorded; refuse stale, missing or foreign results, failed tests or teardown, and a missing or failing smoke log; failure evidence kept separately from success evidence | T12-11 | PROPOSED (C-06) |

---

## 7. Interface and service contracts

### 7.1 HTTP conventions
Server-rendered pages; POST-redirect-GET; CSRF on every POST; every mutating form carries the subject's `lock_version` (or `state_version`) for CAS. Company routes are `/c/<company_uuid>/…` and pass through the tenant middleware. Error mapping: not a member / not found → identical **404**; role or workspace denial → **403** page with code; stale CAS / conflict → **409**; validation → **422** (form redisplayed); maintenance → **503**. Token-bearing and file responses: `Cache-Control: no-store` (C-02, FC-02.03). No JSON API in the MVP; exports are file downloads.

### 7.2 Routes

| Method, path | View → service | FC | Auth | St |
|---|---|---|---|---|
| GET `/`, `/healthz`, `/accounts/login/`, POST `/accounts/logout/` | Django auth | 01.09 | — | IMPL |
| GET `/companies/`; GET/POST `/companies/new/` | `tenancy.services.create_company / create_client_company` | 01.03, 01.04, 01.14 | entitlement | IMPL |
| GET/POST `/invitations/accept/` (token in POST body only) | `tenancy.services.accept_invitation` | 01.05 | signed in | IMPL |
| GET `/c/<cid>/`; POST `/c/<cid>/invitations/`; POST `/c/<cid>/members/<mid>/` | home; `invite_member`; `change_membership` | 01.06, 01.07, 01.14 | M / Owner | IMPL |
| GET/POST `/c/<cid>/settings/{profile,ledger,policy,requests}/` | `companyconf.services.*`, `skills.services.set_policy` | 01.10, 01.11, 01.15, 08.05 | Owner (M propose) | PROPOSED |
| GET/POST `/c/<cid>/sources/`; GET `/c/<cid>/sources/<sid>/`; GET `/c/<cid>/sources/<sid>/download`; POST `/c/<cid>/sources/<sid>/state` | `sources.services.upload / download / transition` | 02.* | M | PROPOSED |
| GET/POST `/c/<cid>/accounts/…`, `/c/<cid>/statements/…`, `/c/<cid>/transactions/…`, `/c/<cid>/matches/…` | `banking.services.*` | 03.* | M (Owner 03.09) | PROPOSED |
| GET/POST `/c/<cid>/ledger/snapshots/…` | `ledger.services.import_snapshot` → `proposals.services.evaluate_readback` | 04.* | M | PROPOSED |
| GET/POST `/c/<cid>/proposals/…` (`/new`, `/<pid>/versions`, `/validate`, `/submit`, `/decide`, `/attest`, `/withdraw`, `/instructions`, `/preview`) | `proposals.services.*` | 05.* | M (Owner decide) | PROPOSED |
| GET/POST `/c/<cid>/invoices/<pid>/delivery/…` | `delivery.services.*` | 06.* | M (Owner attest) | PROPOSED |
| GET/POST `/c/<cid>/workpapers/…`, GET `/c/<cid>/checklist/` | `workpapers.services.*` | 07.* | M (CPA conclusion, Owner activation) | PROPOSED |
| GET/POST `/c/<cid>/skills/…`, `/c/<cid>/tasks/…` | `skills.services.*` | 08.* | M (Owner activate/switch) | PROPOSED |
| GET/POST `/c/<cid>/exceptions/…`; GET `/c/<cid>/history/` | `exceptions.services.*` | 09.* | M (Owner HIGH) | PROPOSED |
| GET/POST `/c/<cid>/export/{draft,full}`; POST `/c/<cid>/offboarding/`; POST `/c/<cid>/quarantine/release`; GET/POST `/c/<cid>/custody/` | `operations.services.*` | 10.05–10.08 | Owner (draft export M) | PROPOSED |

No route, service, management command or scheduled job exists for send, post, pay, trade, file, delete or move (route/service inventory test T05-09).

### 7.3 Service-layer contract
Every service function signature is `fn(tenant: TenantContext, actor_id: int, …, expected_version: int | None) -> Result`. It (1) calls `authority.require`; (2) takes locks in a fixed order — shared backup lock (I-14), company row, proposal rows in id order, task row — and re-reads authority (membership, role, account status) after locking; (3) checks CAS; (4) applies the state change and inserts evidence rows; (5) appends audit. Confirmation validity changes only through `proposals.validity.invalidate` (FC-05.06). `DomainError(code)` rolls back the service savepoint; the view records a `DENY_<ACTION>` audit event in the outer transaction and renders the mapped status. Services never call providers inside a transaction.

### 7.4 Database function contract (IMPL)
`tfai_create_company`, `tfai_create_client_company`, `tfai_invite_member`, `tfai_accept_invitation`, `tfai_change_membership` — see §3.4 and the correction contract §4. New modules add **no** SECURITY DEFINER functions except (a) trigger functions per guarded table (transition, set-once, deferred invariant) and (b) `tfai_op_set_account_active` for FC-01.13 (EXECUTE to `tfai_migrator` only, because the Operator has no tenant policies); all owned by `tfai_svc` with fixed `search_path`.

### 7.5 Skill specification and AI adapter contract

Skill spec (declarative JSON, validated against a fixed schema; no code, no tools):
`{key, version, purpose, inputs: [{name, object_type ∈ {TXN_LINES, SOURCE_TEXT, WORKPAPER_LINES}, max_items}], data_categories: [TRANSACTIONS, DESCRIPTIONS, COUNTERPARTY_NAMES, SOURCE_TEXT, AMOUNTS], providers: [...], output_schema ∈ {PROPOSAL_DRAFT_V1, WORKPAPER_LINES_V1, CLASSIFICATION_V1}, post_validators: [...], budget: {max_calls, max_input_chars}}`.

Shipped templates: **SKT-01 `TXN_CATEGORIZE_V1`** (unresolved lines → `CLASSIFICATION_V1` suggestions and `PROPOSAL_DRAFT_V1` drafts; MVP-08 mandatory); SKT-02 `EVIDENCE_FIELDS_V1` and SKT-03 `WORKPAPER_DRAFT_V1` are **disabled** (stretch; enable only with their own tests).

Adapter interface: `invoke(request: SkillRequest) -> SkillResponse | ProviderError`, where `SkillRequest = {run_id, company_ref (opaque per-run token, not the UUID), skill_spec_sha256, inputs (masked), output_schema}` and `SkillResponse = {run_id, output (JSON), provider_meta}`. Adapters: `MOCK_A`, `MOCK_B` (deterministic, payload capture hook, outage mode); `OPENAI`, `CLAUDE` implement the interface but raise `E-PAID-DISABLED` before any network I/O while `paid_enabled` is false; `MANUAL` (FC-08.12, stretch). Adapters keep no cross-run or cross-company state; any cache is keyed by run.

### 7.6 Operator CLI contract

| Command | FC | St |
|---|---|---|
| `tfai_bootstrap --email --password-file` | 01.01 | IMPL |
| `tfai_provision_user --email --password-file` | 01.02 | IMPL |
| `tfai_entitlement --email --grant/--revoke KIND` | 01.02 | IMPL |
| `tfai_account --email --deactivate/--reactivate` | 01.13 | PROPOSED |
| `tfai_maintenance --on/--off` | 10.10 | PROPOSED |
| `tfai_backup --out DIR --recipient AGE_PUBKEY` (requires MAINTENANCE; holds the backup lock exclusively) | 10.01 | PROPOSED |
| `tfai_backup_verify --in FILE --identity KEYFILE` | 10.02 | PROPOSED |
| `tfai_restore --in FILE --identity KEYFILE` (empty target only) | 10.03 | PROPOSED |

### 7.7 File formats
- **Statement CSV / ledger snapshot CSV:** UTF-8, header row; columns mapped by `csv_mapping.spec`; decimal separator fixed per mapping; no thousands separators; dates per mapping format; rows with unparseable amount or date reject the whole import (`E-MAP-INVALID`, line number reported).
- **Draft export:** CSV + Markdown, `DRAFT` in file name and header.
- **Full export:** ZIP with `manifest.json`, `SHA256SUMS`, `tables/<table>.jsonl`, `blobs/<sha256>`, `README.md`; not an import format in the MVP.
- **Backup:** `age`-encrypted tar of `db.dump` (pg_dump custom format), `blobs/`, `manifest.json`.

---

## 8. User interface design (M-10)

### 8.1 Principles
Server-rendered Django templates and one CSS file; responsive from 390 px; no JavaScript required for any function. Every page shows the current company and role. Status badges show one dimension each (processing, evidence, accounting, delivery). Every material value shows its basis and `as_of` (UI-005); drafts carry a DRAFT label (UI-010). No screen shows a period as closed or locked, or a balance without its snapshot date. All views work with AI adapters disabled (UI-008, AI-019). Actions a role cannot perform are not rendered; the server still enforces them.

### 8.2 Navigation
Top bar: product name · company switcher (own memberships) · user menu. Banners: `OWNER_PENDING` ("draft preparation only"), maintenance, `QUARANTINED` (with release path for the Owner). Company menu: Home · Sources · Accounts & statements · Transactions · Proposals · Invoices · Workpapers & checklist · Skills & tasks · Exceptions · History · Settings (Owner) · Export.

### 8.3 Screens

Screen IDs UI.01–UI.12 keep their FSD 0.2 numbering (RTM/TEST references stay valid); UI.13–UI.14 are new.

| ID | Screen | Content | Role-gated actions | FC | St |
|---|---|---|---|---|---|
| UI.01 | Sign-in; company list and switcher; create company | own memberships; entitlement-gated create | create (entitled) | 01.03, 01.04, 01.08 | IMPL |
| UI.02 | Company settings | profile versions, members, invitations, ledger designation, provider policy, change requests, custody | Owner manage; others propose | 01.04–01.11, 01.15, 08.05, 10.08 | IMPL (members, invitations) / PROPOSED |
| UI.03 | Sources list/detail | three state fields, identity links, extracted text (escaped), exceptions, download | upload, state change | 02.* | PROPOSED |
| UI.04 | Accounts & statements | balance check result with formula, coverage gaps | register, import | 03.01–03.04 | PROPOSED |
| UI.05 | Transactions worklist | lines, events, matches, unresolved items, FX flags | group events, pair transfers, match; Owner resolve difference | 03.05–03.09 | PROPOSED |
| UI.06 | Proposal detail | versions with diff, validation results, confirmations (valid/superseded with reason), attestation, readback history, linked IDs (PST-004), preview vs actionable instructions | edit, validate, submit, withdraw, attest; Owner approve/reject | 04.*, 05.* | PROPOSED |
| UI.07 | Invoice delivery evidence | invoice of record, artifact comparison table, delivery state, attestations | prepare; Owner attest / unknown / evidence | 06.* | PROPOSED |
| UI.08 | Workpapers & checklist | lines with source/assumption, tax status, CPA notes, stale flag; checklist items with URL/date or UNVERIFIED_FOR_YEAR | edit; CPA conclude; Owner activate template; export | 07.* | PROPOSED |
| UI.09 | Skills, tasks and runs | versions, permission delta, activation history, policy, task/run state, checkpoint, budget | draft, run; Owner activate, switch | 08.* | PROPOSED |
| UI.10 | Exceptions register | filter by risk, subject, status | resolve (Owner for HIGH/CRITICAL) | 09.01, 09.02 | PROPOSED |
| UI.11 | History | audit events for the company | — | 09.04 | PROPOSED |
| UI.12 | Instance/quarantine banner, release and export | release prerequisites checklist, `POSSIBLE_UNRECORDED_POSTING` list; draft/full export; offboarding | Owner release, full export, offboarding | 10.05–10.07 | PROPOSED |
| UI.13 | Company home / worklist | counts: unresolved lines, proposals by state, open exceptions by risk, pending approvals, deliveries `PREPARED`/`DELIVERY_UNVERIFIED`; snapshot ages | — | 01.14 | IMPL (home page) / PROPOSED (counts) |
| UI.14 | Token shown once | invitation token, intended email, role; `no-store` | — | 01.04, 01.06 | IMPL+CORR |

---

## 9. Exception and recovery handling

### 9.1 Request errors (synchronous refusals; no state change; DENY audit)
`E-NOT-FOUND` 404 · `E-AUTH-REQUIRED` login · `E-AUTH-ROLE`, `E-AUTH-ENTITLEMENT`, `E-AUTH-SELF-ROLE`, `E-AUTH-LAST-OWNER`, `E-AUTH-LAST-OWNER-ACCOUNT`, `E-WS-PENDING` 403 · `E-VER-STALE`, `E-RUN-ACTIVE`, `E-EPOCH-STALE`, `E-RUN-STALE`, `E-DELIVERY-EXISTS`, `E-ATTEST-KEY-USED`, `E-LEDGER-EXISTS`, `E-LEDGER-PENDING`, `E-ADJ-OPEN`, `E-RUN-EXPIRED` 409 · `E-INPUT-*`, `E-VALIDATION`, `E-AMT-PRECISION`, `E-AMT-RANGE`, `E-MAP-INVALID`, `E-CURRENCY`, `E-CURRENCY-MIX`, `E-ID-UNMASKED`, `E-WP-UNSOURCED`, `E-SKILL-SPEC`, `E-KIND-UNSUPPORTED`, `E-STATE-TRANSITION`, `E-SNAPSHOT-ASOF`, `E-FMT-SIZE` 422 · `E-QUAR-FROZEN`, `E-EXC-OPEN`, `E-NOT-ACTIONABLE`, `E-LEDGER-UNDESIGNATED`, `E-TEMPLATE-DISABLED`, `E-POL-PROVIDER`, `E-POL-CATEGORY`, `E-BUDGET`, `E-PAID-DISABLED` 403/422 with reasons · `E-MAINTENANCE` 503 · `E-RELEASE-EVIDENCE` 422 (release evidence unusable or a check unevaluable without an Owner disposition) · `E-PROVIDER-UNAVAILABLE` (run FAILED, task paused) · invitation codes `E-INV-*` and `E-ROLE-INVALID` (IMPL) · `E-AUDIT-APPEND-ONLY` (audit trigger, IMPL) · Operator CLI: `E-BOOT-EXISTS`, `E-USER-EXISTS`, `E-USER-NOT-FOUND` (IMPL).

### 9.2 Exception register catalogue

| Code | Risk | Raised by | Blocking effect | Resolved by |
|---|---|---|---|---|
| UNSUPPORTED_FORMAT | MEDIUM | 02.01 | source never PROCESSED | M (reason) |
| UNTRUSTED_REQUEST | MEDIUM | 02.02 | none (instructions never executed) | M |
| BANK_DETAIL_CHANGE | HIGH | 02.02 | blocks approval/attestation of linked proposals | Owner |
| BALANCE_FAILED | HIGH | 03.03 | blocks validation of proposals from that statement | Owner |
| GAP, OVERLAP | MEDIUM | 03.04 | — | M |
| FX_UNSUPPORTED | MEDIUM | 03.08 | no CAD value | M (with evidence) |
| MATCH_DIFFERENCE | MEDIUM | 03.07 | line UNRESOLVED; blocks reconcile | Owner (03.09) |
| READBACK_MISMATCH, READBACK_DUPLICATE | HIGH | 04.03 | proposal stays pending | Owner |
| READBACK_UNSUPPORTED | MEDIUM | 04.03 | proposal stays pending | M |
| SELF_EVIDENCED, SNAPSHOT_STALE | INFO | 04.03 | — | M |
| INVOICE_ARTIFACT_MISMATCH | HIGH | 06.02 | no PREPARED | Owner |
| POTENTIAL_REPEAT_DELIVERY, DUPLICATE_SEND | HIGH | 06.01, 06.03 | second delivery refused | Owner |
| SKILL_OUTPUT_INVALID | MEDIUM | 08.08 | no draft written | M |
| RUN_REJECTED_STALE, RUN_ABANDONED | LOW | 08.08, 08.11 | task paused | M |
| PROFILE_STALE | MEDIUM | 01.10 | workpaper/proposal flagged | M |
| POSSIBLE_UNRECORDED_POSTING | HIGH | 10.05 | blocks re-approval; no inferred attestation | Owner, with evidence disposition `POSTED_EXTERNALLY` or `NOT_POSTED` |
| ARITHMETIC_MISMATCH, SHORT_PERIOD | MEDIUM | 07.06 | checklist item flagged | M / CPA |

Raising HIGH/CRITICAL on a subject of an `APPROVED_PENDING_POSTING` proposal triggers FC-05.06.

### 9.3 Recovery scenarios

| Scenario | Behaviour |
|---|---|
| Crash or error mid-request | single transaction rolls back; no partial state; audit of the attempt only if the DENY was recorded before the failure |
| Concurrent edits / approvals | row locks + CAS; the loser gets 409 and reloads; no automatic retry |
| AI provider failure or crash | run `FAILED` or later `ABANDONED` (lease); task `PAUSED_FOR_HANDOFF`; nothing written; prior records viewable |
| Late or stale AI result | `REJECTED_STALE`; audited; no write |
| Ambiguous ledger readback | stays `POSTED_PENDING_VERIFICATION` with exception; never inferred |
| Unknown invoice delivery outcome | `DELIVERY_UNVERIFIED`; no resend path; Owner may append evidence |
| Corrupt/tampered backup | verify and restore fail closed |
| Missing/changed blob at start | refuse start |
| Restore | instance and companies quarantined before start; per-company Owner release with fresh snapshot; reconfirmation; no replay; raw restore outside the command is unsupported and undetected (residual) |
| Membership revoked | next request denied; approvals by that Owner superseded; in-flight runs rejected at result write |
| Account deactivated | sessions deleted; context helpers return NULL (C-01) |
| Operator credentials in web env | web start refused (C-03) |

---

## 10. Test specification and evidence contract

### 10.1 Assertion register
`TFAI_TEST_MVP_0.3_Candidate.csv` holds **195** assertions (123 carried from TEST 0.2, 72 new including phase splits; T09-04 replaced by T09-04.1/.2). Each row: ID, group (MVP-01…12), priority, polarity, fixture, stimulus, oracle, requirement refs, original AT refs, FC refs, builder execution status and result, **test level** (DB, SERVICE, HTTP, CLI, STATIC, E2E), **pytest target**, **backlog item**, **phase** (ALPHA, MVP, SUPERSEDED), **0.3 change**, **evidence commit**, **independent status** (all NOT_EXECUTED). Oracles revised in 0.3: T02-09 (F-07), T04-03…T04-07 (F-04 predicate), T05-03, T05-04 (F-03); priority raised to P0: T09-03 and the T09-04 split rows (F-05). Revision 1 (FD03-09): T09-04 is split into T09-04.1 (run, B-10) and T09-04.2 (switch, B-17), both P0; the builder-BLOCKED T01-02.2 is kept unchanged as evidence and superseded by T01-02.3 (sources, B-04), T01-02.4 (proposals, B-06) and T01-02.5 (export, B-20), all through UI routes (no API exists). No builder PASS or BLOCKED row had its stimulus, oracle, priority or result changed.

### 10.2 Execution rules
- PostgreSQL 17 for every DB/SERVICE/HTTP/E2E test (no SQLite); migrations as `tfai_migrator`, tests as `tfai_app`.
- Synthetic fixtures FX-M01…FX-M12 only (§10.4); fixture files hashed in the run record.
- A test that needs an unbuilt module is `BLOCKED` with the reason; never implemented ad hoc to pass.
- Outbound network is mocked to fail in every test session; any outbound attempt fails the run (T02-08, T04-14).

### 10.3 Evidence contract (C-06; QA-S01-009)
A run is valid only if: (1) it has a unique run ID and writes to a run-specific directory; (2) it records `git rev-parse HEAD`, a clean-tree check, measured `SELECT version()`, Python, Django and psycopg versions; (3) pytest exit status, JUnit XML and per-test JSON are produced by **this** run (run ID embedded and checked); (4) derivation refuses missing, foreign or stale result files, any failed/errored test or teardown, and a missing or failing smoke log; (5) builder runs are labelled builder evidence; independent runs (CP-03/CP-05) are recorded only on `qa/sprint-NN`. Destructive harness steps run only against a disposable cluster that carries a marker and a `tfai_test_` database prefix (C-04), and cleanup only terminates the PID it started (C-05).

### 10.4 Fixtures
FX-M01 (CO-A, CO-B; OWNER-A, USER-A, CPA-AB, USER-B, USER-X, OWNER-C invitee; inactive account; Operator) · FX-M02 (identical/changed CSV, searchable PDF, text, instruction-like text, bank-detail text, ZIP, binary) · FX-M03 (bank 1000/250/100/1150 and 1151; card 500/200/300/400; receipt + card line + ledger row; cents; USD line; transfer pair; unequal match; gap/overlap; full account number) · FX-M04 (proposals; snapshots before/after attestation; duplicate, mismatch, multi-line, unrelated-key, unsupported-form and re-uploaded snapshots; invoice artifacts correct and four single-field mismatches; two proposals for one invoice; mapping without a group column; memo-token variants (-v1, -v10, truncated); re-designation of the same ledger identity) · FX-M05 (P1/P2 v1/v2, unbalanced, source-less, paid receipt, second Owner, late HIGH exception, posted proposal to adjust) · FX-M06/07 (two source-linked entries; Ontario company with missing facts, 7-month period, non-resident payee, imported service, consistent/inconsistent invoices, unsupported year) · FX-M08/09 (Skill v1/v2; template; MockA/MockB with capture and outage; CO-A canaries; secret canary; disallowed category) · FX-M10…12 (viewports; backup set; corrupted/truncated/tampered backups; missing blob; pinned install manifest; operator-env and privileged-role configs; non-disposable target).

### 10.5 Coverage summary (TEST 0.3)
P0 129 · P1 65 · P2 1; builder PASS 23 · BLOCKED 5 · NOT_EXECUTED 167; independent NOT_EXECUTED 195. Phase: ALPHA 131 (P0 124), MVP 63 (P0 4: T01-02.5, T05-28, T09-04.2, T09-19), SUPERSEDED 1 (T01-02.2). Changes from 0.2: 8 oracles revised (F-03, F-04, F-07), 1 priority raised (F-05), 72 new including splits, 113 unchanged. Revision 2 (D5): ALPHA-phase assertions that need maintenance mode depend on alpha item B-11A; quarantine assertions are MVP-phase (T05-28, B-19). **Alpha exit (FD03-09) = every ALPHA-phase P0 assertion PASS (not merely executed) on one commit, with builder evidence per §10.3; MVP exit = every P0 and P1 assertion of both phases PASS on one commit with independent CP-03 evidence.** No priority is lowered to fit the schedule. The register is regenerated and cross-checked against this FSD by `docs/design/derivation/build_rtm_test_0_3.py`.

---

## 11. Requirement traceability

- `TFAI_RTM_MVP_0.3_Candidate.csv` keeps all 387 rows of RTM 0.2 (333 requirement rows including splits, 52 original ATs, 2 corrections) and adds 35 rows (422 total): corrections F-03…F-08, review notes N-1, N-2, QA-S01-001…010, review findings FD03-01…FD03-10, D1…D5, D2-R and D4-R. Two columns are added: `Implementation_Status` (IMPLEMENTED_BUILDER_TESTED, IMPLEMENTED_CORRECTION_PENDING, PARTIALLY_IMPLEMENTED, NOT_IMPLEMENTED, CORRECTION_NOT_IMPLEMENTED, DEFERRED, NOT_APPLICABLE) and `Backlog_Ref`. 58 requirement rows gain explicitly named new assertions; references to T09-04 are replaced by T09-04.1/.2, and references to T01-02.2 are kept and extended with T01-02.3/.4/.5.
- New assertions are linked to requirement rows **only** where named explicitly in the assertion's `Requirement_Refs` (no FC-intersection inference). Mapping levels are unchanged: the 149 `GROUP_ONLY_NOT_INDIVIDUALLY_VALIDATED` rows stay group-only and are not claimed adequate (F-08).
- `Execution_Status` is recomputed from TEST 0.3 builder statuses; `Acceptance_Status` is `NOT_ACCEPTED` for every row.
- Release scope (F-08): the 12 MVP groups and 195 specifications are the bounded MVP acceptance basis only; they are not full V1 acceptance and do not establish equivalence with the 52 original ATs.
- Chain: BRS-MVP M-xx → Disposition row → FC → assertion → backlog item → commit → builder evidence → independent evidence → Owner acceptance (DEVOPS §Acceptance).

---

## 12. Implementation constraints (N-1; ARCH-MVP approved stack)

- **Python 3.12** (builder evidence 3.12.3). **Django 5.2 LTS** (pinned 5.2.19). **PostgreSQL 17** (builder evidence 17.12 from non-official binaries; official build reproduction pending, QA-S01-010). **psycopg 3** (`psycopg-binary` 3.3.9). Exact patch versions and hashes are pinned in `requirements.lock` / `requirements-dev.lock`; container image digests are pinned at first Compose execution.
- **Docker Compose** is an approved component; the Compose path is defined but NOT_EXECUTED (T12-01.2).
- **age** is the backup encryption tool (GPG option removed); the Operator holds the identity key outside the backup.
- Server-rendered templates and CSS; no SPA, vector store, message broker, background worker or custom orchestration; MockA/MockB providers; paid calls disabled (D-05).
- Upgrades (e.g., Django 6.x) require a separate ADR; support windows per the official Django and PostgreSQL support tables.

---

## 13. Implementation backlog (summary)
Authoritative detail: `TFAI_Backlog_MVP_0.3.md`. Order: **Sprint 01 corrections C-01…C-08** (within DEV-06A B-01…B-03 scope; start after CP-02 completes and the Owner triggers CP-04) → B-04 sources → B-08 exceptions → B-05 banking → B-06 proposals + settings core → B-07 ledger readback → B-09 worklist UI → B-10 Skill v1 + mocks → B-11 inventory/outbound guard → B-11A minimum maintenance mode → **Alpha** → B-12…B-20 → B-21/B-22 → stretch. None of B-04…B-22 is authorized.

---

## 14. Finding disposition

| Finding | Disposition in 0.3 | Where | Implementation |
|---|---|---|---|
| N-1 stale §7 stack | **Resolved (design)** | §12 | already conforms |
| N-2 RLS mapping | **Resolved (design)** | §3.4 table | conforms (equivalent or stronger) |
| F-03 proposal lifecycle | **Designed; corrected in rev 1 (FD03-01, FD03-07)** | §4.6, FC-05.*, I-04…I-06, T05-03/04 revised, T05-14…19 | B-06 (NOT_STARTED) |
| F-04 readback predicate | **Designed; corrected in rev 1 (FD03-02)** | FC-04.02…04.04, T04-03…07 revised, T04-16…20 | B-07 |
| F-05 AI run guard | **Designed; corrected in rev 1 (FD03-03, FD03-09)** | FC-08.06…08.11, T09-03/04 → P0, T09-12…16 | B-10, B-17 |
| F-06 backup/restore | **Designed; corrected in rev 1 (FD03-04)** | §4.10, §4.11, FC-10.01…10.05, 10.10, T11-08…12 | B-19 |
| F-07 source and delivery identity | **Designed; corrected in rev 1 (FD03-05)** | §3.2, §4.4, §4.7, FC-02.05, FC-06.01/05, T02-09 revised, T02-10, T04-21/22 | B-04, B-15 |
| F-08 traceability | **Applied; links and phases corrected in rev 1 (FD03-09)** | §11, RTM/TEST rules | evidence-tracking |
| QA-S01-001 merge before acceptance | No functional impact; governance resolved by TFAI-DEC-DEVOPS-002 | — | — |
| QA-S01-002 governing sources | Sources registered by PR #3 (pending integration); closure by ChatGPT | §1.1 | — |
| QA-S01-003 harness can affect other DBs/roles | **Designed** C-04 (marker AND prefix, no override; FD03-06) | §10.3, T12-09 | correction pending |
| QA-S01-004 operator credentials in runtime | **Designed** C-03 (explicit entry-point guard; FD03-06) | FC-10.09, T12-07/08 | correction pending |
| QA-S01-005 mutable session context | **Trust boundary clarified** C-07; no architecture change | §3.4, T01-26, T01-30 (FD03-08) | static test pending |
| QA-S01-006 read helpers ignore inactive account | **Designed** C-01 | §3.4, FC-01.08, FC-01.13, T01-24, T01-29 (FD03-07) | correction pending |
| QA-S01-007 token response caching | **Designed** C-02 | §7.1, FC-01.04/06, T01-25 | correction pending |
| QA-S01-008 smoke cleanup PID | **Designed** C-05 | §10.3, T12-10 | correction pending |
| QA-S01-009 stale evidence derivation | **Designed** C-06 | §10.3, T12-11 | correction pending |
| QA-S01-010 official PG17/Compose reproduction | Independent execution item (CP-03) | §12, T12-01 | not a builder task |
| FD03-01 approval validity (REV-CHATGPT-002) | **Corrected (design)** | §3.2 `confirmation`/`validity_event`, I-13, §4.6 rules 5–8, FC-01.07, 01.13, 05.06, 05.07, 05.09, §7.3; T05-22…T05-25 | B-06, C-08 |
| FD03-02 readback grouping and identity | **Corrected (design)** | `csv_mapping`, `ledger_row.entry_group_key`, `ledger_designation.ledger_identity`, I-07, FC-01.11, 04.02, 04.03; T04-23…T04-25 | B-07 |
| FD03-03 run expiry, budget, switch | **Corrected (design)** | `task`, I-09, §4.9, FC-08.06, 08.08, 08.09, 08.11; T09-17…T09-20 | B-10, B-17 |
| FD03-04 backup drain and release | **Corrected (design)** | I-14, §4.10, §4.11, FC-10.01, 10.05, 10.10; T11-11 revised, T11-13, T11-14 | B-19 |
| FD03-05 delivery comparison attempts | **Corrected (design)** | `delivery_comparison`, `invoice_of_record`, §4.7, FC-06.01, 06.02; T04-21 revised, T04-26, T04-27 | B-15 |
| FD03-06 harness and entry-point guard | **Corrected (design)** | FC-10.09, FC-10.11; backlog C-03/C-04; T12-09 revised, T12-12 | C-03, C-04 |
| FD03-07 active-account last Owner | **Corrected (design)** | §3.4 C-01, I-02, §4.3, FC-01.07, 01.13; T01-27 revised, T01-29 | C-01, C-08 |
| FD03-08 C-07 verification set | **Corrected (design)** | §3.4 C-07; T01-30; independent PG17 (C-09) | C-07, C-09 |
| FD03-09 test links and phases | **Corrected** | TEST `Phase` column; T09-04 split into .1/.2; T01-02.2 superseded by .3/.4/.5; T12-09…11 → FC-10.11/10.12; alpha exit = all ALPHA-phase P0 PASS on one commit (§10.5) | B-21 |
| FD03-10 money bounds | **Corrected (design)** | §3.1 Money, I-15; T03-13 | B-04, B-05 |
| D1 approval consumption (REV-CHATGPT-003) | **Corrected (design)** | §3.2 `confirmation` consumed_*, `posting_attestation`, I-04, I-06, I-13, §4.6 rule 9, FC-05.02, 05.06, 05.07, 10.05; T05-22 revised, T05-26, T05-27, T11-11 revised | B-06, B-19 |
| D2 complete entry group | **Corrected (design)** | FC-04.02, 04.03; T04-23 revised, T04-28, T04-29 | B-07 |
| D3 budget and maintenance run semantics | **Corrected (design)** | §4.9, FC-08.08, 08.11, 10.10; T09-18 and T09-20 revised, T09-21 | B-10, B-11A |
| D4 usable release evidence | **Corrected (design)** | `ledger_snapshot` period, FC-10.05, §4.11; T11-15 | B-19 |
| D5 alpha prerequisites | **Corrected** | backlog B-11A (minimum maintenance mode and guard in alpha); quarantine cases moved out of T05-14 and T05-18 into MVP-phase T05-28 (B-19); C-08 and FC-08.10 dependencies declared | B-11A |
| D2-R entry identity (REV-CHATGPT-004) | **Corrected (design)** | `csv_mapping.entry_identity`; FC-04.02, 04.03 (GROUP_COLUMN keeps distinct-group DUPLICATE detection; any ungrouped row → UNSUPPORTED; EXTERNAL_KEY only as a declared one-entry-per-key identity); T04-05 clarified, T04-30, T04-31 | B-07 |
| D4-R evaluable release evidence | **Corrected (design)** | `ledger_snapshot.coverage_basis`, `release_disposition`; FC-10.05 steps 1–5; §4.11 allowlist; T11-15 revised, T11-16, T11-17 | B-19 |

All QA findings remain **OPEN** until the correction is implemented and independently re-tested. No defect is closed by this document.

---

## 15. Points for focused delta review (revision 3)

Revision 3 addresses only D2-R and D4-R of TFAI-MVP-REV-CHATGPT-004 (D1, D3, D5 resolved; not reopened), plus the wording alignments that review noted (§4.6 rule 5 now names consumption and standalone validity events; 08.11 uses `now ≥ lease_expires_at`):

1. D2-R: entry identity is declared by the mapping (`GROUP_COLUMN` or, for ledger entry IDs only, `EXTERNAL_KEY`); with a group column, distinct groups sharing a key are DUPLICATE, never combined, and any ungrouped row makes the snapshot UNSUPPORTED.
2. D4-R: release requires source-backed coverage (export header or evidence source); readback and posting-search checks must each be evaluable, or the Owner records an evidence-backed per-proposal disposition while quarantined; inability to search is never absence.

---

## 16. Change log

| Version | Date | Change |
|---|---|---|
| 0.1 | 2026-11-24 | Initial compact candidate. |
| 0.2 | 2026-11-25 | F-01/F-02 corrections; §3A normative tenancy contract; Sprint 01 status. |
| 0.3 | 2026-11-26 | Consolidated functional analysis and design: modules, workflows, full logical data design with integrity classes, state machines (F-03, F-06, F-07), role matrix, interface/service/CLI/adapter contracts, UI design, exception catalogue and recovery, evidence contract (QA-S01-009), RLS conformance (N-2), stack constraints (N-1), F-04/F-05 predicates, QA-S01-003…008 correction designs, RTM/TEST 0.3, backlog 0.3. Details in the DCR. |
| 0.3 rev 1 | 2026-11-26 | Corrections for TFAI-MVP-REV-CHATGPT-002 FD03-01…FD03-10: atomic validity events and I-13; readback entry groups, whole-token reference and ledger identity; run expiry, current run, budget reservation and switch terminalization; backup drain lock and full invalidation on release; delivery comparison attempts; active-account last-Owner rule; C-07 runtime verification set; harness and entry-point guard wording; money bounds; test link and phase corrections; RTM/TEST regenerated. |
| 0.3 rev 2 | 2026-11-26 | Narrow corrections D1–D5 of TFAI-MVP-REV-CHATGPT-003: confirmation consumption and restated I-04/I-06/I-13; complete entry-group readback; budget and maintenance run semantics; usable release evidence with snapshot period coverage; alpha prerequisite B-11A and phase moves; RTM/TEST regenerated. |
| 0.3 rev 3 | 2026-11-26 | Narrow corrections D2-R and D4-R of TFAI-MVP-REV-CHATGPT-004: declared entry identity and fail-closed grouping in readback; source-backed coverage, per-proposal evaluability and evidence-backed release dispositions; wording alignments (I-13 scope, rule 5, lease boundary); RTM/TEST regenerated. |
