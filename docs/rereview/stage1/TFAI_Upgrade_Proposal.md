# TaxFinanceAI — Upgrade Proposal (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-UPG-001 |
| Revision | 0.3 (2026-12-11): Drive backup files (OD-030), staged release record (S1R3-04), task control without persistent locks (S1R3-01) |
| Prepared by | Claude (builder) |
| Status | **PROPOSED.** Direction for Stage 2 (architecture) and Stage 3 (design and technology). No implementation, merge or deployment authorized |
| Basis | Product Master BRS 0.4, Stage 1 gap findings F1–F7 (Doc 3), Owner directives, reviewer recommendations U01–U12 |

## 1. Why upgrade

The phase 1 release built the controls and left out the work the product exists for (Stage 1, Doc 3):

- **Missing work.** The AI cannot read scans or images. A PDF statement cannot become statement lines. Every file needs a command-line step on the Owner's PC. Nothing can be seen without an AI chat. None of the domain modules exist: office, vehicle, assets, investments, payroll, shareholder, tax and legal.
- **Directives.** The Owner has now directed:
  - build the whole original design (OD-012);
  - keep it to one operator (OD-013);
  - keep the books in Wave or another ledger (OD-014);
  - make Yearly-Intake routine (OD-002);
  - keep procedures within what ChatGPT Chat can execute (OD-010, OD-018).

## 2. What stays (reuse, no redevelopment)

| Built and deployed in v0.1.0-phase1 | Use in the upgrade |
|---|---|
| Neon PostgreSQL 17 with all business rules in PL/pgSQL tool functions; forced RLS per company | Kept as the core. New capabilities are new tool functions on the same pattern |
| Cloudflare Worker: stateless MCP, OAuth 2.1 with Google sign-in, `/app/` page | Kept. `/app/` grows read-only views (UI-011) |
| Owner Gate bound to version and hash, readback with token, POSTED_PENDING_VERIFICATION | Kept unchanged |
| Statements, balance check, coverage, transfer pairing, matching | Kept; statement lines gain a second entry path from extraction (INT-014) |
| Ledger snapshot import and readback | Kept; extended to more export types and to diff after re-import (LED-008) |
| Source custody: content-addressed verified copies of originals in the operator's Drive | Kept as the evidence model. Only the way a file gets in changes (no command line) |
| Exceptions, audit, export, offboarding, restore quarantine | Kept |
| Workpaper framework (GENERIC_DRAFT_V1) and the disabled T2/HST templates | Kept as the frame for itemized office, payroll and tax workpapers |
| 764 builder tests | Kept as the regression suite |

## 3. What changes

| # | Change | Requirements | Why |
|---|---|---|---|
| U-1 | **Intake without command line.** The operator drops files in the Drive Inbox or they arrive by email. A tool lists new files; one confirmation registers and verifies a batch. The hash is recorded when the file is copied, so the byte-proof of the original stays | INT-016, SRC-007, OPS-001 | F4; OD-010, OD-018 |
| U-2 | **The AI reads originals.** A read-only tool gives the AI host the original file (PDF page images, scans, photos, Word, spreadsheets). Deterministic parsers are used where the format allows. Results go into extraction records, and the operator confirms them | INT-001, INT-002, INT-014, INT-015, DOC-013 | F1; OD-004 |
| U-3 | **Yearly-Intake.** One routine per company-year with four modes. It drives coverage, opening balances, filed-year comparison, year status and company Knowledge | YIN-001…YIN-007 | OD-002 |
| U-4 | **Ledger loop.** Ledger exports are imported as snapshots. A discrepancy produces a correction request; after re-import, the diff verifies the change. The CPA AJE register is ledger-first | LED-002, LED-004, LED-008, LED-009, BNK-014 | OD-005 |
| U-5 | **Read-only web views** of all records on `/app/` | UI-011, CORE-011 | F3 |
| U-6 | **Email connector** for AR/AP: folder map @Corp/Banking, CPA, CRA, Invoice set in Settings and read-only; incremental cursor; invoices stored as Drive files; send authorized separately | EML-008…EML-013 | OD-006, OD-024 |
| U-7 | **Domain modules**, in releases R2–R5: itemized office workpapers, vehicle, assets, investments, shareholder, payroll, tax set, legal, planning | See the Release Roadmap | OD-001, OD-007, OD-008, OD-009, OD-012 |
| U-8 | **Single-operator mode** with a recorded approval basis per company | SET-012, SET-013 | OD-013 |

## 4. What is frozen or retired (simplification without losing controls)

| Item | Proposal | Control kept |
|---|---|---|
| In-product Skill runtime: mock and manual providers, leases, epochs, budgets, provider switch | **Freeze**: keep the code and tests, add nothing, no operating procedure depends on it. Reconsider only if server-side AI is approved (R5) | Approval and isolation rules do not depend on the runtime. The runtime's safety outcomes (no lost work, no stale writes, no unauthorized provider) are delivered on the AI-host path in R1 by AI-029…AI-032 |
| Manual provider JSON round trip through the Inbox | Retire from operating procedures | — |
| Owner command-line custody steps (`tfai_drive_copy`, `tfai_source_verify` as routine) | Replace by U-1. Keep the CLI for exceptional recovery only | Hash at copy; verification on demand |
| Owner-run attestations, admission manifests and the phase-1 waiver as routine release steps | Replace by one staged release record (PRE_DEPLOYMENT, DEPLOYED, ACCEPTED) produced by Claude at an exact commit, and one Owner authorization per release | Independent review; Owner authorization; evidence |
| 7-day connector sign-in expiry (KI-02) | Long-lived sign-in; status view warns before expiry (OPS-005) | OAuth scopes unchanged |
| Restore never drilled (KI-09) | Scheduled backup files in Google Drive (OPS-009, OD-030) and an automated restore drill from them per release into an isolated environment (OPS-003) | Restorability to be proven by the first drill; until then REQUIRED_NOT_YET_EXECUTED. No drill has been executed for the deployed release |
| Separate Skill-specific folder names and configuration artefacts | Assistant project instructions, Skill documents and the profile (SET-007, AI-007) | Company isolation of knowledge |

## 5. Architecture direction for Stage 2 (questions, not decisions)

1. **Drive access without the Owner's PC.**
   - Option: the Worker holds a server-side Google token for the Inbox (read) and the TFAI folders (file scope), and copies and hashes files itself.
   - Stage 2 decides how the H-2 byte-proof is kept.
2. **How the AI host sees an original.**
   - Option: an MCP tool returns page images or text for one source under the company's scope.
   - Stage 3 tests this for both Claude and ChatGPT.
3. **Email.**
   - The connector type (IMAP, Gmail API, Outlook API).
   - Where the mailbox credential lives.
4. **Read-only views** on the existing Worker page, using the same tool functions.
5. **Review environment**: a Neon branch plus a second Worker, with synthetic data.
6. **Backups**:
   - Neon restore window and its limits;
   - a scheduled logical export;
   - where the export is stored.
7. **Free-tier fit**: Cloudflare Workers and Neon limits against Yearly-Intake volumes.
   - Current limits will be read from the providers' documentation in Stage 3, for example [Workers limits](https://developers.cloudflare.com/workers/platform/limits/) and the [Neon plans](https://neon.com/docs/introduction/plans).
   - No figures are assumed here.

## 6. Cost and authorization

- No paid API or added cost is proposed. AI work runs in the operator's Claude or ChatGPT subscription.
- If Stage 3 shows that a capability needs a paid tier or service, the cost goes to the Owner as a decision with figures before any work depends on it.
- Nothing in this proposal authorizes implementation, production changes, merge or deployment (OD-023).

## 7. Effect on the Owner's effort

| Today (v0.1.0-phase1) | After R1 |
|---|---|
| Per file: copy the Drive id by hand, run a command in WSL, then verify | Drop files in the Inbox; confirm the batch in chat or on the web page |
| PDF statement: type a CSV bridge by hand | Confirm the extracted lines |
| Re-sign Drive every 7 days | Warning only when needed |
| See data only through an AI chat | Web views at any time |
| Release: Owner-run checks and attestations | One authorization and one acceptance per release; one prompt per review round |
