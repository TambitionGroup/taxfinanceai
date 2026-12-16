> Sanitized copy for the repository (2026-12-11): reference-company names, mailbox and document specifics removed. Original: project file TFAI_ReReview_S1_Doc3_Gap_Report.md.

# TaxFinanceAI re-review Stage 1: requirements gap report

| Field | Value |
|---|---|
| Document | TFAI-RR-S1-DOC3, re-review Stage 1, document 3 of 3 |
| Date | 2026-12-11 |
| Prepared by | Claude (builder). Advisory; the Owner decides |
| Status | PROPOSED for Owner review and ChatGPT independent review. Changes nothing in the approved baselines, code or production |
| Compares | BRS Review-08 (330 requirements) ↔ MVP 0.2 disposition (`TFAI_MVP_330_Requirement_Disposition.csv`) ↔ release `v0.1.0-phase1` (`554159c`) |
| Register | `TFAI_ReReview_S1_Requirement_Register.csv`: one row per requirement with release status, restore class and evidence note |
| Companions | Doc 1, the original full design; Doc 2, what the release does today |

## 0. Summary

1. **The release kept the controls and cut the work.** Of 330 requirements, 118 are implemented: 64 as originally intended and 54 in the simplified MVP form. Another 31 are prohibitions that hold. Then 47 are partial, 116 are not implemented, 5 are implemented by a different mechanism, and 13 are governance items. Almost everything implemented is control: isolation, custody of originals, Owner Gate, posting readback, exceptions, audit, export, restore. Almost everything missing is the work the product was for: AI reading documents, and the domain modules for the year-end.
2. **The MVP itself was not delivered in full.** 79 SIMPLIFY requirements have *no* implementation, not even in their simplified form. The MVP boundary promised, for example, a "generic asset register draft/import", "investment source import and draft classification", a "shareholder continuity draft", a "generic draft expense allocation Skill" and a "generic mileage CSV and draft workpaper". None of these exists. The release has one generic workpaper template, and the domain templates are disabled. This is a delivery shortfall, separate from the deliberate scope cut.
3. **Seven requirements marked RETAIN (keep unchanged) are not or only partly met.** CORE-011, UI-008 and AI-019 require viewing that does not depend on an AI chat, but the release is chat-only apart from the approval page. SHL-005 (dividend evidence) has no module. CORE-007 lineage breaks at the extraction step. CORE-009 (visible uncertainty) and PAY-010 are partial.
4. **The cut that triggered this review is confirmed, and it is wider than PDF statements.** INT-001, INT-002, INT-003 and INT-006, BNK-002 and AP-001 were reduced to "CSV, text or searchable PDF as evidence only". In practice the AI cannot see scans or images at all, cannot turn a PDF statement into statement lines, and cannot record a receipt's fields as data.
5. **Recommendation:** restore eight packages in the next version (class A, §4.1) before treating the product as usable for a full 2025 year-end. Hold the rest as later versions (B) or keep them as built or deferred (C, D). Revise 18 requirement texts, and add 7 missing requirements (§3). Seven Owner questions (§5) decide the shape of Stage 2.

| Release status | Count | Meaning |
|---|---|---|
| IMPL | 64 | Meets the original intent |
| IMPL_S | 54 | Meets the MVP simplified boundary only |
| HELD | 31 | A prohibition or guard ("shall not…") that the release respects |
| PART | 47 | Partly; below the original and often below the MVP boundary |
| NONE | 116 | Not in the release |
| DIFF | 5 | Implemented by a different mechanism (AI host instead of in-product AI) |
| GOV | 13 | Process or governance requirement, not a product function |

| Restore class | Count | Meaning |
|---|---|---|
| A | 25 | Restore in the next version; the product does not stand without it |
| B | 103 | Restore in later versions (grouped into packages B1…B7) |
| C | 14 | Keep as built or simplified |
| D | 36 | Keep deferred |
| R | 18 | Requirement text to revise (obsolete or does not fit the deployed model) |
| – | 134 | No gap |

## 1. Method

1. **Requirement source.** All 330 requirement rows of the disposition CSV (Review-08 clause text and the MVP disposition) were read, together with Review-08 §1–§29, which I read in full.
2. **Implementation evidence.** For each requirement I checked the release at tag `v0.1.0-phase1`: the tool catalogue (`tfai_tool` inserts and deletes in the release SQL, 90 MCP tools), the tool function bodies where needed, the Worker source, the Owner/Operator commands, the design notes for the deployed design (ARCH-H1, Worker design, H-2 rev 6, P1), and the known-issue and usage logs. The status is **my reading of the code and design**, not a new test run. The release test run (764 passed) is builder evidence only.
3. **Classification criteria.** A requirement is class A when the Owner's stated first use, processing all records of the 2025 tax year for his own CCPC and handing the CPA a year-end package, cannot be done without it, or when it is a RETAIN requirement the release breaks. Class B is needed for the full original product but can follow. Class C is acceptable as built. Class D has no current need. Class R means the requirement text itself is wrong for the product as now decided.
4. **Limits.** The original enterprise architecture predating the MVP reset is not in the files, so this stage compares requirements only. Production behaviour is not verified beyond the 2026-12-11 checks. Class assignments are proposals for the Owner.

## 2. Main findings

### F1. AI document intake was cut to the point where the AI does not read documents

| Original | Release |
|---|---|
| Any format: PDF, scan, image, HTML email, spreadsheet, ZIP (INT-001) | CSV, text and PDF only; anything else refused at copy (`E-COPY-MEDIA`) |
| OCR or parsers where needed (INT-002), never "processed" without text (INT-006) | Text layer via `pypdf` on the Owner's PC; scanned PDF → `EXTRACTION_FAILED`. The AI cannot look at the original, because the Drive connector is off by design (KI-11) |
| Extract identity, dates, amounts, tax ids, **line items** (INT-003) | No extraction record. The AI reads the text in the chat and re-types the values into tools |
| Statements from any institution (BNK-002) | `statement_import` accepts only a CSV source. A PDF statement needs a manual re-typed CSV bridge, linked to its PDF only by file name (UL-006) |
| Supplier document fields and payment status (AP-001) | Not captured; only a manual record with one amount |

The cut was deliberate in BRS MVP 0.2 (M-02, M-03: "PDF/text evidence only"). The H-1 architecture then said "Claude reads PDFs/receipts and submits structured drafts", but no tool was ever built to receive those structured drafts as source-bound data. The design moved the reading into the chat and never closed the loop back into the database. **Class A** (package A1).

### F2. The MVP's own simplified promises for the domain modules were not built

The MVP disposition turned most domain requirements into SIMPLIFY with a concrete promise. The release contains none of them:

| Family | MVP promise (Proposed_Boundary) | Release |
|---|---|---|
| OFC (11) | Generic draft expense allocation Skill with an approved ratio | Nothing beyond free-form generic workpaper lines |
| VEH (17) | Generic mileage/expense CSV and draft workpaper | Nothing |
| FA (8) | Generic asset register draft/import | `ASSET` proposal kind only |
| INV (12) | Investment source import and draft classification | Nothing; brokerage PDFs are evidence only |
| PAY (10) | Restricted payroll evidence/import, reconciliation draft | Nothing |
| SHL (10) | Shareholder continuity draft and evidence links | Nothing |
| LEG (10) | Generic corporate-record checklist and document custody | Generic custody only |
| TAX (20) | Draft T2/GIFI/HST workpapers from entered validated figures | Checklist only; T2 and HST templates disabled |

Where the effort went instead: H-2 Drive custody (verifier with M1/M2 observation, sweep, recovery, root registry, export writer), restore quarantine and release, the in-product Skill runtime (leases, epochs, budgets, provider switch, manual provider), and 25+ correction rounds from reviews. These are real controls, but most of them protect data that the product cannot yet produce. **Mostly class B**, except the year-end items in F5.

### F3. Chat is the only way to see your data, contrary to three RETAIN requirements

CORE-011 ("ordinary authorized financial viewing and management shall not depend on an active AI chat connection"), UI-001 ("not a mandatory chat-only interface"), UI-008 and AI-019 were marked RETAIN or SIMPLIFY with a "responsive CRUD/worklist" boundary (M-10). The deployed design (ARCH-H1, the Balnexa pattern) dropped the Django UI. What remains is the `/app/` approval page, which lists pending approvals and lets you approve or reject. Everything else needs Claude or ChatGPT. The Owner accepted chat approval (2026-11-30), but no record shows that the Owner waived CORE-011. **Class A as an Owner decision** (Q-03): either build read-only web views, or formally amend these requirements.

### F4. Ordinary intake needs the command line for every file

This is not a numbered requirement, but it contradicts the first promised outcome ("no need for the Owner to normalize every source", §1) and SRC-007. In the release, every file needs: the file id copied by hand from the Drive web page → `tfai_drive_copy` in WSL → the chat records a candidate → `tfai_source_verify`. Each PDF statement adds a second round for its bridge CSV. On top of this come a Drive sign-in every 7 days (KI-02) and WSL loopback workarounds (KI-01). Review-08 has no requirement on operating effort, so the design could not be held to one. **Class A** (package A2) plus a new requirement N-01.

### F5. The year-end outcome cannot be produced

For the first real use (all of 2025, handed to the CPA), these are missing:

- **SET-011, LED-003:** no per-account opening balance tied to the CPA-final statements of the prior year.
- **CLS-001, CLS-003:** no close checklist and no Year_End_CPA_Package (trial-balance bridge, AJEs, schedules, evidence index, open issues).
- **SHL-001, SHL-002:** no shareholder loan continuity and no classification of owner withdrawals, which are central for an owner-managed CCPC with personally paid costs (15(2) exposure).
- **TAX-006:** no HST working (sales, ITC candidates, remittances).
- **INV-011:** GICs at the bank are not flagged as investments.

**Class A** (packages A3–A5).

### F6. Part of the built machinery serves a model that is not used

AI-012…AI-024 and SKL-001 assume the product itself calls AI providers through APIs, with checkpoints, leases, epochs and budgets. The release built this carefully, but paid API calls are disabled (D-05), runs accept only mock providers or a manual JSON round trip through the Inbox, and in daily use the AI host (Claude or ChatGPT) calls the ordinary tools directly. Switching AI in the deployed model simply means using the other assistant on the same database state. **Class R**: reword these requirements for the "AI host calls tools" model, and stop further investment in the in-product runtime until a real provider is in scope (Q-07).

### F7. The governing documents no longer describe the product

| Item | State |
|---|---|
| Project instructions (this Claude project) | Still say Django 5.2, Docker Compose, MockA/MockB, "DEV-06A authorizes B-01…B-03 only", "local Git only, no remote push". All are superseded by ARCH-H1, H-2 and DEV-06B…06H |
| Repository `CLAUDE.md` | Still says "work on dev/sprint-01 only for DEV-06A (B-01 to B-03)" |
| FSD MVP 0.3 | Still describes the Django monolith (§2.1, §7). The H-1/H-2 changes are in separate delta notes only |
| RTM 0.3 | Implementation status never maintained: the release-derived RTM still lists 262 of 330 requirements as NOT_IMPLEMENTED, including many implemented ones. REL-005 not met. This register replaces it for now |
| Disposition CSV (project copy) | Status column still `PROPOSED_0.2_PENDING_DELTA_REVIEW` on all rows, although MVP 0.2 was approved on 2026-11-25 |
| Architecture MVP 0.2 | Approved, but superseded by ARCH-H1 and H-2 rev 6 |

**Recommendation:** after Stage 3, issue one consolidated baseline (BRS 1.0, architecture, FSD) and update the project instructions and `CLAUDE.md`. Until then, treat the deployed design and the Owner decision records as current.

## 3. Requirements that should be improved

### 3.1 Texts to revise (class R, 18)

| Group | Requirements | Proposed revision |
|---|---|---|
| Reference-company specifics | CORE-004, AR-007, AR-017, PST-008 (and I-1 wording in AR-015, UI-009) | Move "the reference company / Wave / hosted-mail provider" into the company profile and fixtures; keep the requirements provider-neutral ("the designated ledger") |
| External ledger model | CORE-003 | Keep only if the Owner confirms that Wave (or another ledger) stays the book of record (Q-02). Otherwise rewrite as "TaxFinanceAI maintains the books" with its consequences |
| AI host model | AI-001, AI-012, AI-013, AI-018, AI-021…AI-024, SKL-001 | Restate for the deployed model: the AI assistant is an untrusted client of company-scoped tools. Switching assistant needs no in-product checkpoint because all state is in the database. The in-product run, lease and budget mechanism applies only if a server-side provider is enabled later. Operating procedures (how to process a statement or a receipt) become versioned Skill documents for Claude and ChatGPT |
| Provider workspaces | AI-007, AI-008 | Keep the no-cross-company rule; drop the folder names `ChatGPT-WS`, `90_ChatGPT-Knowledge` etc. |
| Configuration artefacts | SET-007 | Replace `AI-ENTRY.md`/`Project-Settings` by "assistant project instructions and the company profile" |
| Personal scope | TAX-013 | Keep T1 out, but state explicitly whether personal records of the Owner's household are handled at all (Q-04) |

### 3.2 Missing requirements (new, proposed)

| ID | Proposed requirement | Why |
|---|---|---|
| N-01 | Ordinary intake (adding documents for a period) shall need no command-line step from the Owner. Exceptional operations (recovery, restore) may | F4; the original "drop anything in" outcome had no measurable requirement |
| N-02 | A statement in any supported format, including PDF and scan, shall become statement lines bound to its original source, with the deterministic balance check and an Owner confirmation of the extraction before use | F1; closes UL-006 properly instead of the CSV bridge |
| N-03 | Every tool shall publish a machine-readable input schema (names, types, required fields) generated from the same definition the database enforces | UL-001, UL-003 |
| N-04 | The company shall have a chart-of-accounts map (ledger account codes, with optional GIFI mapping); proposals shall use only mapped accounts | Today any account code text is accepted; needed for readback quality, trial balance and GIFI |
| N-05 | Personal (household) records scope, per the Owner's answer to Q-04 | Open point in the operations guide §6 |
| N-06 | A tax-year work status per company (documents received, statements complete, proposals approved, posted, verified, CPA package issued), with Owner-visible completeness | Makes "process 2025" measurable; parts of CLS-001 |
| N-07 | AI-extracted values shall carry their source reference and an Owner/CPA confirmation state before they feed a balance, proposal or workpaper | Generalises CORE-002, CORE-009 for the AI-host model |

## 4. Decision list (consolidated, with recommendations)

### 4.1 Restore in the next version (class A)

| Package | Requirements | What it delivers | Recommendation |
|---|---|---|---|
| **A1 AI document intake and extraction** | INT-001, INT-002, INT-003, INT-006, BNK-002, AP-001, AP-003, DOC-005, CORE-007 (+ N-02, N-07) | The AI can see every original (PDF, scan, image; spreadsheet via conversion). It records extracted fields and lines as source-bound data. PDF and scanned statements become statement lines after the balance check and your confirmation. Receipts and bills become supplier-document records with fields, tax and payment status | **Restore.** This is the product's reason to exist. Mechanism to be decided in Stage 2/3 (for example, the AI reads the original through a read-only file view, or a vision-capable extraction step); deterministic checks stay in the database |
| **A2 Intake without command line** | SRC-007 (+ N-01) | You drop files in the Inbox; a listing and a single confirmation start registration and verification | **Restore.** Mechanism in Stage 2/3; it must keep the byte-proof of originals |
| **A3 Year start and year end** | SET-011, LED-003, CLS-001, CLS-003 (+ N-06) | Opening balances per account against the CPA-final prior year; close checklist; Year-End CPA Package (trial-balance bridge, proposed AJEs, evidence index, open items) | **Restore.** Needed to finish 2025 |
| **A4 Shareholder account** | SHL-001, SHL-002, INV-011 | Continuity schedule per shareholder; classification of owner withdrawals and receipts; investment-in-cash flag | **Restore.** Owner-managed CCPC essentials |
| **A5 HST working** | TAX-006 | HST draft workpaper per period from verified, approved items (sales, ITC candidates for CPA review, remittances) | **Restore as a draft workpaper,** not a return engine |
| **A6 Views without chat** | CORE-011, UI-001, UI-002, UI-008, AI-019 | Read-only web views (company home, sources, statements, proposals, exceptions, workpapers), or a formal requirement amendment | **Owner decision Q-03.** My recommendation is read-only views on the existing `/app/`. They are small and keep the product usable when an assistant is down |
| **A7 Proven recovery** | NFR-006 | Run the recovery drill and add one backup command covering Neon + Drive | **Restore before phase 2** (already planned, KI-09) |
| **A8 Traceability** | REL-005 | Keep this register as the requirement trace; update it with every release | **Adopt now** |

### 4.2 Later versions (class B), grouped

| Package | Requirements | Content |
|---|---|---|
| B1 AR/AP depth | AR-001, AR-004, AR-005, AR-008, AR-009, AR-010, AP-002, AP-005, AP-010, AP-011, AP-012, EML-002, EML-003, EML-007, GATE-004 | Customer and supplier registers, invoice and bill payment status, aging, batch approval and request-changes |
| B2 Domain workpapers | OFC-*, VEH-*, FA-*, INV-* (except deferred items) | Allocation schedules, mileage and parking, asset register with book depreciation and CCA, investment holdings and income |
| B3 Tax records | TAX-001 (GIFI-mapped trial balance), TAX-003, TAX-004, TAX-005, TAX-012, TAX-016, TAX-019, TAX-020, SHL-005…SHL-009 | CRA record links, instalments, deadlines, information-return register, dividend evidence and T5 drafts |
| B4 Bank completeness | BNK-005, BNK-006, BNK-008, BNK-009, BNK-010, BNK-013, LED-004, LED-005 | 1:N matching, more line kinds, bank-vs-ledger reconciliation report, FX with an approved rate source, CPA AJE register |
| B5 Reports | UI-003, UI-005, UI-006, UI-007, EXC-004, EXC-008, SKL-009 | Financial statements view, reconciliation and AP/AR reports, stale-output flags |
| B6 Legal register | LEG-* (except LEG-006) | Minute-book register and annual-return tracker |
| B7 Profile depth | SET-004, SET-005, CORE-006, CORE-009, INT-004, DOC-006 | Legal identity, CRA accounts, trust levels of profile values, extraction confidence |

### 4.3 Keep as built (C, 14) and keep deferred (D, 36)

- **C (as built):** a single CPA role (SET-002); email through PDF in the Inbox (EML-001, EML-004); no reviewer AI in the product, with the ChatGPT project cross-checking by hand (AI-002); natural-language queries through the assistant (UI-004); handoff through database state (AI-010); provider policy for runs only (AI-026); no COMPLETED_WITH_EXCEPTIONS state, no exception due date (EXC-003, EXC-005); CORE-010, SET-003, SET-006, SET-008.
- **D (deferred):** planning (PLN), AI invoice sending (AR-015, AR-020), scheduled or custom Skills (SKL-003, SKL-006, SKL-007), the connector framework (SRC-001, SRC-002), ZIP (INT-007, VEH-003), period lock (CLS-002), reviewer AI (AI-004, AI-005, AI-011, AI-025, AI-028), notifications (UI-009), contracts and timesheet billing (AR-002, AR-003, AR-012), payroll pending Q-06, LEG-006, INV-004, INV-007.

## 5. Questions for the Owner (these decide Stage 2)

| ID | Question | Why it matters | My recommendation |
|---|---|---|---|
| Q-01 | Do you agree with packages A1–A8 as the content of the next version? | Fixes the Stage 2 target | Yes |
| Q-02 | For 2025, does Wave (or another ledger) stay your book of record, with TaxFinanceAI preparing and verifying entries? Or should TaxFinanceAI keep the books itself (trial balance, statements)? | Decides CORE-003 and most of the architecture (an internal ledger is a major change) | Keep the external ledger for 2025. Add a trial-balance view built from the ledger snapshot for the CPA package (A3) |
| Q-03 | Is chat-only use acceptable, or do you want read-only web views (A6)? | CORE-011, UI-001 are RETAIN today | Read-only web views |
| Q-04 | Are personal or household records (you, family) to be processed at all, for example as a separate "company"? | Scope and privacy design | Out of scope for the next version, except related-party items of the company |
| Q-05 | Which document types do you actually have for 2025: scans or photos of receipts, TripLog ZIPs, emails, Excel exports? | Sizes A1 and decides whether ZIP or email intake moves from D to A | Please list them roughly |
| Q-06 | Did the company run payroll, pay dividends or hold investments in 2025? | Moves PAY, SHL-005…009 and INV between A, B and D | Please answer yes or no for each |
| Q-07 | Should the in-product AI Skill runtime (mock and manual providers, leases, budgets) be frozen, with AI requirements reworded for the "assistant calls tools" model (§3.1)? | Avoids further effort on unused machinery | Freeze and reword |

## 6. Next step (Stage 2 preview)

After your answers, Stage 2 will review the whole architecture against packages A1–A8 and your Q-02…Q-07 answers. Key questions for Stage 2:

- how the AI sees originals with the Drive connector off;
- whether the verifier and copy must stay on your PC;
- how extraction results enter the database with their lineage;
- where read-only views live;
- how a year-end package is assembled;
- whether the free tiers still suffice.

Stage 3 will then test whether the chosen technologies and connectors can actually do this, and whether better methods exist. I will also try to recover the pre-MVP enterprise architecture from the original project's chats for Stage 2.

## Appendix A. Status by requirement family

| Family | IMPL | IMPL_S | HELD | PART | NONE | DIFF | GOV |
|---|---|---|---|---|---|---|---|
| CORE (14) | 7 | 3 | 1 | 2 | 1 | | |
| SET (11) | 1 | 4 | | 3 | 2 | | 1 |
| SRC (8) | 1 | 3 | 1 | 1 | 2 | | |
| INT (13) | 4 | 2 | 2 | 3 | 2 | | |
| DOC (12) | 8 | 1 | 1 | 2 | | | |
| BNK (13) | 4 | 3 | | 6 | | | |
| LED (7) | 1 | 3 | | 1 | 2 | | |
| CLS (3) | | | | 1 | 2 | | |
| AR (20) | 4 | 4 | 3 | 3 | 6 | | |
| EML (7) | | | 2 | 1 | 4 | | |
| AP (14) | 3 | 3 | 1 | 4 | 3 | | |
| OFC (11) | | | 1 | | 10 | | |
| VEH (17) | 1 | | | | 16 | | |
| FA (8) | | | 1 | | 7 | | |
| INV (12) | | | 1 | 1 | 10 | | |
| TAX (20) | 1 | 5 | 5 | 2 | 7 | | |
| PAY (10) | | | 1 | 2 | 7 | | |
| SHL (10) | | | 1 | | 9 | | |
| LEG (10) | | | 1 | | 9 | | |
| PLN (7) | | | 1 | | 6 | | |
| AI (28) | 6 | 6 | 4 | 3 | 5 | 4 | |
| SKL (11) | 2 | 5 | | 1 | 3 | | |
| GATE (8) | 5 | 2 | | 1 | | | |
| PST (9) | 5 | 1 | 3 | | | | |
| EXC (9) | 2 | 2 | 1 | 4 | | | |
| UI (10) | | 1 | | 5 | 3 | 1 | |
| NFR (18) | 9 | 6 | | 1 | | | 2 |
| REL (10) | | | | | | | 10 |
| **Total (330)** | **64** | **54** | **31** | **47** | **116** | **5** | **13** |

MVP disposition × release status (selected): SIMPLIFY → NONE 79 (delivery shortfall); DEFER → NONE 35 (as planned); RETAIN → IMPL/HELD/IMPL_S 76; RETAIN → PART/NONE 7 (§0 item 3).
