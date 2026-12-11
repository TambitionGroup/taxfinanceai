> Sanitized copy for the repository (2026-12-11): reference-company names, mailbox and document specifics removed. Original: project file TFAI_ReReview_S1_Doc2_Release_Today.md.

# TaxFinanceAI: what the released version does today

| Field | Value |
|---|---|
| Document | TFAI-RR-S1-DOC2, re-review Stage 1, document 2 of 3 |
| Date | 2026-12-11 |
| Prepared by | Claude (builder) |
| Release examined | Tag `v0.1.0-phase1` = `main` `554159c` (tree of release commit `865c443`), release run `20261205T024244Z-a60656`. Deployed with data class REAL; **not accepted** |
| Evidence used | Repository at that tag: database SQL (tool catalogue `tfai_tool`), Worker source `worker/src/*.js`, Operator commands `*/management/commands/`, design notes (ARCH-H1, Worker design, H-2 rev 6, P1 build note), runbook; builder test run of the release (764 tests, 764 passed, builder evidence only); production checks of 2026-12-11 (`golive/2026-12-11_automated_results.md`); known issues KI-01…KI-20; usage log UL-001…UL-006; operations guide |
| Not used | No production data was read. Nothing was changed |

Status words: **Implemented** = the code exists in the release and the builder's tests pass. That is not the same as independently tested or accepted. Only the Owner can accept.

---

## 1. The product in one paragraph

The release is a **controlled financial record-keeping back end that you operate by talking to Claude or ChatGPT**. It has no screens of its own except one approval page. Your originals stay in your own Google Drive. A command-line tool on your Windows/WSL computer proves each original's exact bytes. The AI assistant then calls about 90 TaxFinanceAI tools to import bank statements (CSV), check balances, pair transfers, prepare journal-entry proposals, and take your approval. After you post an entry in your real ledger (for example Wave), it tracks the posting and verifies it against a ledger export. It also keeps draft workpapers, an Ontario CCPC/HST evidence checklist, exceptions and an audit history. It does **not** read scans or images, does not turn PDF statements into transactions, does not calculate any tax, and has none of the domain modules (assets, investments, payroll, shareholder loan, office or vehicle allocation, legal records).

## 2. How it is built (as deployed)

| Part | What it is | Where it runs | Cost |
|---|---|---|---|
| Interface | Claude or ChatGPT conversation, connected through a custom MCP connector | Anthropic / OpenAI | Your existing plan |
| API | Cloudflare Worker `taxfinanceai`: MCP endpoint, Google sign-in (OAuth), one small web approval page `/app/` | Cloudflare Workers Free | 0 |
| Logic and data | Neon PostgreSQL 17. **All business rules are database functions**: one tool = one function, with row-level security per company | Neon Free | 0 |
| Originals | Your Google Drive: `20-Inbox` (yours only), `TFAI-Processed-<company>` (exact copies), `TFAI-Exports-<company>` | Google Drive | 0 |
| Owner tools | Python/Django **command-line programs on your computer (WSL)**: Drive sign-in, copy Inbox file, verify batch, sweep, recover, export, backup manifest and attestation, compliance and admission records | Your PC | 0 |

The AI assistant **does not touch your Drive**: the Drive connector is deliberately off (`AI_DRIVE_CONNECTOR = NOT_USED`, KI-11). The Worker and database never call Google either. Only your local command-line programs read and write Drive.

## 3. What you can do today, by scenario

Legend: ✅ works as designed · ◐ works with significant limits or manual steps · ✗ not in the release.

### 3.1 Set up a company and people

| Capability | State | How |
|---|---|---|
| Create your company, or a CPA creates a client company pending its Owner | ✅ | `company_create`, `company_create_client`, `invitation_accept` |
| Invite an Owner or CPA, change roles, revoke | ✅ | `member_invite`, `membership_change`, `member_list`. A new person's Google account must first be provisioned and bound by you on the command line (`tfai_provision_user`, `tfai_identity_bind`) |
| Company profile (fiscal year, period start, currency, tax registrations), versioned | ✅ | `profile_set`, `profile_get`. Profile changes force re-approval of pending proposals |
| Designate the external ledger (for example Wave) | ✅ | `ledger_designate` |
| Users or CPA propose settings changes for you to apply | ✅ | `settings_change_propose/list/decide` |
| Legal identity, CRA accounts, chart of accounts, opening balances per account, trust levels (Entered / Verified / Owner / CPA) | ✗ | Not modelled |
| Roles | Owner and CPA in use. User exists in the database but no production tool offers it (ARCH-H1 §3) | |

### 3.2 Bring in documents

| Capability | State | How |
|---|---|---|
| Keep originals in your own Drive, untouched, with exact-byte proof | ✅ | You put files in `20-Inbox`, then `tfai_drive_copy` copies each file. The AI records a batch (`source_batch_open`, `source_candidate`), then `tfai_source_verify` proves the bytes (SHA-256, MD5, size, revision, folder chain) and marks the source VERIFIED |
| Weekly check that copies and originals are unchanged; recovery from your backup | ✅ | `tfai_source_sweep`, `tfai_source_recover` (command line) |
| Accepted formats | ◐ | **CSV, plain text and PDF only.** Images, Word, Excel, email and ZIP files are refused (`E-COPY-MEDIA`) |
| AI reads the document | ◐ | Only the **text layer** of a PDF, extracted by the verifier on your PC (`pypdf`, digit runs of 8 or more masked). The AI reads it through `source_get include_text`. **A scanned PDF gets `EXTRACTION_FAILED`, and the AI cannot see it at all** |
| AI finds new files in the Inbox by itself | ✗ | With the Drive connector off, you copy each file id from the Drive web page into the command (UL-005) |
| Duplicate and changed-version detection by bytes | ✅ | Identity UNIQUE / EXACT_DUPLICATE / CHANGED |
| Suspicious instructions in documents ("pay this new account") flagged | ✅ | `UNTRUSTED_REQUEST` (MEDIUM), `BANK_DETAIL_CHANGE` (HIGH) |
| Email intake (mailbox) | ✗ | Save the email as PDF and put it in the Inbox |
| Extraction of fields (supplier, date, tax, lines) into structured records | ✗ | There is no extraction record. The AI reads the text in the conversation and types the values into the next tool |

### 3.3 Bank and credit-card accounts

| Capability | State | How |
|---|---|---|
| Account registry (bank, card, other asset or liability), last 4 digits only | ✅ | `account_register`, `account_list` |
| Import a statement | ◐ | `mapping_create`, then `statement_import`. **Only from a CSV source.** A PDF statement goes through a manual bridge: the AI types the lines into a CSV, you check it, put it into the Inbox, and copy and verify it again (guide §5a). The CSV is not bound to its PDF by the system |
| Balance check opening + movements = closing, card sign convention, exact minor units | ✅ | Automatic in `statement_import` |
| Coverage: gaps and overlaps between statements | ✅ | `statement_coverage` |
| Duplicate lines; "same economic event" suggestions, confirmed by a person | ✅ | `event_candidates`, `event_confirm` |
| Transfer and card-payment pairing (never an expense) | ✅ | `transfer_pair` |
| One-to-one manual match with an explicit difference | ✅ | `match_create`, `match_resolve` (Owner, with evidence) |
| One-to-many or many-to-one matching | ✗ | |
| Line classification (expense, revenue, transfer, card settlement, asset, unresolved) | ◐ | On economic events. Loan principal, investment purchase and tax instalment are not separate kinds |
| Foreign currency | ◐ | Stored in the original currency. No CAD conversion: an `FX_UNSUPPORTED` exception is raised |
| Bank reconciliation report | ◐ | `statement_coverage`, `transaction_list` and `worklist` give the data. There is no formatted report |

### 3.4 Proposals, your approval, posting and verification

| Capability | State | How |
|---|---|---|
| Journal-entry proposal (expense, bill, invoice, reimbursement, transfer, asset, adjustment, no posting), versioned and hashed | ✅ | `proposal_create`, `proposal_revise`. The AI fills in the account codes, amounts and tax codes. The product has **no chart of accounts** to check them against |
| Deterministic validation (balanced, currency, source link, period, no open high exception) | ✅ | `proposal_validate`, `proposal_submit` |
| Your approval of the exact version, in chat or on the web page | ✅ | `proposal_decide`, or `/app/` (Google sign-in, Approve / Reject). Any later change, role change or profile change cancels the approval |
| Request changes, defer, batch approve | ✗ | Approve or reject only |
| Posting instructions with a reference token, after approval only | ✅ | `posting_instructions`. You post by hand in Wave and copy the token into the memo |
| Record that you posted | ✅ | `posting_attest` → POSTED_PENDING_VERIFICATION |
| Verify against a ledger export (readback) | ✅ | `snapshot_import` of a CSV ledger export → VERIFIED_POSTED, or MISMATCH / DUPLICATE / NO_MATCH |
| Reconcile to the bank line | ✅ | `proposal_reconcile` → RECONCILED |
| AI creates proposals in bulk from bank lines | ◐ | The AI in the chat calls `proposal_create` one at a time. The built-in "Skill" runner only accepts mock providers or a manual JSON round trip through the Inbox (see 3.9) |

### 3.5 Customer invoices (AR)

| Capability | State | How |
|---|---|---|
| Invoice proposal, posted in Wave, verified by readback | ✅ | As 3.4 |
| Compare the invoice PDF with the ledger invoice (number, date, total, tax) before sending | ✅ | `delivery_prepare` |
| You send it yourself and record the send; repeat sends flagged; "outcome unknown" state | ✅ | `delivery_attest`, `delivery_get`, `delivery_list` |
| AI sends the invoice by email | ✗ | Deferred by the MVP |
| Contracts, timesheets, rate checks, payment status, aging, collections | ✗ | |

### 3.6 Supplier bills, receipts and expenses (AP)

| Capability | State | How |
|---|---|---|
| Record a receipt or bill as a manual record linked to its original | ✅ | `manual_record_create` (one call per document) |
| A BILL proposal is refused unless there is unpaid evidence | ✅ | |
| AI extracts supplier, invoice number, tax and lines into a structured record; AP classification (unpaid bill, owner-paid reimbursement, shareholder payable, prepayment…) | ✗ | Only the proposal kind is recorded |
| Non-resident (Reg. 105) and imported-service HST flags | ◐ | As checklist flags only (`checklist_ontario`) |

### 3.7 Workpapers, tax and year-end

| Capability | State | How |
|---|---|---|
| Generic draft workpaper: each line linked to a source or marked as an assumption; a CPA conclusion per line; draft export (Markdown and CSV) | ✅ | `workpaper_template_activate` (`GENERIC_DRAFT_V1`), `workpaper_create`, `workpaper_line_add`, `workpaper_conclude`, `workpaper_export` |
| Domain templates (T2, HST return) | ✗ | Present in the catalogue but **disabled** (`ONTARIO_CCPC_T2_V1`, `HST_RETURN_V1`) |
| Ontario CCPC/HST evidence checklist for tax years 2025–2026, with official sources and missing facts; short-period and non-resident flags; invoice arithmetic | ✅ | `checklist_ontario`. It never gives a tax figure, deadline or ITC eligibility |
| T2/GIFI, HST return, CCA, payroll or T5 calculation or draft | ✗ | |
| CRA deadline, instalment and NOA tracking | ✗ | |
| Year-end CPA package; period close or lock | ✗ | |
| Fixed assets, investments, payroll, shareholder loan, office or vehicle allocation, legal records, planning | ✗ | Only as free-form lines of a generic workpaper |

### 3.8 Exceptions, history, reports

| Capability | State | How |
|---|---|---|
| Exceptions with risk level; HIGH/CRITICAL resolved only by you, with evidence | ✅ | `exception_list`, `exception_raise`, `exception_resolve` |
| Full audit history per company | ✅ | `history` |
| Company "home" (what needs attention, balances with as-of dates, snapshot age) | ✅ | `worklist` |
| Dashboards, financial statements, aging, reports in the sense of BRS §20.1 | ✗ | Workpaper export and full export only |

### 3.9 AI Skills

| Capability | State | Comment |
|---|---|---|
| Skill templates, versions, Owner activation with exact permission delta | ✅ | `skill_template_list`, `skill_draft`, `skill_delta`, `skill_activate`. One enabled template: `TXN_CATEGORIZE_V1` |
| Provider policy, tasks, runs, 5-minute lease, budget, provider switch, stale-result rejection | ✅ (mechanism) | `provider_policy_set`, `task_*`, `task_switch_provider` |
| A real AI actually executing a Skill run | ✗ in practice | Runs accept only `MOCK_A`/`MOCK_B` (test doubles) or `MANUAL`: the run payload is shown, you save the AI's JSON answer as a file in the Inbox, it is copied and verified, and then `task_run_result_manual` reads it. OpenAI/Claude API calls are disabled (no paid API, D-05). **In daily use the AI simply calls the ordinary tools directly in the conversation.** |
| Natural-language custom Skills, scheduled Skills | ✗ | |

### 3.10 Backup, recovery, export, offboarding

| Capability | State | How |
|---|---|---|
| Full company export (tables, members, README, SHA256SUMS, sources) into your Drive | ✅ | `full_export`, `export_open`, `export_status`, then the command-line `tfai_export_write`/`tfai_export_finalize` |
| Offboarding (revoke non-Owner members, export, record; nothing deleted) | ✅ | `company_offboard` |
| Ledger custody status (UNVERIFIED / COMPLETE / INCOMPLETE) | ✅ | `custody_record`, `custody_status` |
| Restore with quarantine and Owner release | ✅ (tested by the builder) | `tfai_restore`, `quarantine_status`, `release_disposition_record`, `company_release`. **The recovery drill was waived for phase 1 (KI-09)** |
| Database backup | ◐ | Neon point-in-time recovery plus your own backup of the Inbox (manifest and attestation commands). There is no single "backup everything" command for Neon + Drive |

## 4. What a normal working session looks like today

1. You put the year's files into `20-Inbox` (CSV, text or PDF only) and copy them to your own backup.
2. You sign in to Drive on WSL, **once a week**: the tokens expire after 7 days (KI-02, KI-01 workaround).
3. For **each file**, you copy its id from the Drive web page and run `tfai_drive_copy` (UL-005).
4. You paste the results to Claude. Claude shows the batch plan and you confirm. Claude records the candidates.
5. You run `tfai_source_verify --batch …`.
6. For each **PDF statement**, Claude reads the text, writes a CSV and gives it to you. You check it, put it into the Inbox, and repeat steps 3–5 for the CSV. Then Claude imports the statement (UL-006).
7. Claude pairs transfers, suggests events and creates proposals one by one. You approve in chat or on `/app/`.
8. You post each approved entry in Wave with the token. Later you export the Wave ledger as CSV into the Inbox (steps 3–5 again), and Claude imports the snapshot to verify the postings.
9. Claude runs the Ontario checklist and builds generic draft workpapers for the CPA.
10. You run the sweep weekly and keep your independent backup.

Tool parameters are not published (UL-001), so the assistant sometimes guesses and gets refused once.

## 5. Size and quality facts

- 90 published MCP tools (93 catalogue entries in the release SQL minus 3 retired), 33 Owner/Operator commands, one 160-line web page.
- 764 builder tests, all passing at the release commit (builder evidence only). Production checks on 2026-12-11 covered health, the tool list, company listing, one isolation refusal and history only (`golive/2026-12-11_automated_results.md`). Production isolation, roles, custody and the Owner Gate are **not verified in production**.
- Twenty known issues (KI-01…KI-20) and six usage issues (UL-001…UL-006) are recorded.
- The requirement trace (RTM 0.3) was **never updated for implementation**: the release's own derived RTM still lists 262 of 330 requirements as NOT_IMPLEMENTED, including many that are implemented. Doc 3 and the register replace it for this review.

## 6. In plain terms

The release built the **control skeleton** of the original design very thoroughly: company isolation, exact-byte custody of originals, versioned proposals, Owner approval bound to the exact version, manual posting with ledger readback, invoice delivery evidence, exceptions, audit, export, restore quarantine, and a Skill governance mechanism. It built almost none of the **AI work and the domain content** that the original design promised. There is no reading of scans or images, no transactions extracted from PDF statements, no structured document fields, and no modules for assets, investments, payroll, shareholder account, office, vehicle, HST, T2, legal or year-end package. Ordinary intake still needs several command-line steps from you for every file.

Doc 3 lists these differences one by one and recommends which to restore.
