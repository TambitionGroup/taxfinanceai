<!-- Stored copy of the re-baseline report as delivered to the Owner on 2026-12-16 (project file rebaseline/TFAI_Rebaseline_02_Functional_Design_Review.md, SHA-256 6de413340297316d49fefda3c969563589630e54a16501061c9c4670c2855d7e). The Owner approved decisions D-01 to D-13 as recommended on 2026-12-16 (governance/decisions/TFAI-DEC-REBASELINE-001.md). Body below this comment is byte-for-byte; corrections are recorded in TFAI_Rebaseline_C1_History_Scan_Report.md and in FSD 1.0, not here. -->
# TaxFinanceAI — Re-baseline Step 2: Functional Design Review and Owner Requirements OR-01…OR-13

| Field | Value |
|---|---|
| Document ID | TFAI-RB-02 |
| Revision | 0.1 (2026-12-16) |
| Prepared by | Claude (builder). Not independently reviewed |
| Status | PROPOSED. Report and proposed requirement texts for the Owner's decision. Changes nothing in the repository |
| Basis | TFAI-RB-01 (inventory); Product Master BRS rev 0.8; register rev 0.9 (402 rows); Owner Directive Register rev 0.9; Release Roadmap rev 0.6; FD-S3 rev 0.6; R1 work-packet plan and readiness statement rev 0.1; R0 code at `main` `554159c`; CRA pages listed in §6 |
| Companion files | `TFAI_Rebaseline_02a_PWA_Field_Rule_Table.csv` (OR-04 field rules); TFAI-RB-03 (plan and decisions) |

Evidence labels: **[FACT]** read in the repository or on an official page in this session; **[INFERENCE]** concluded from facts, not executed; **[RECOMMENDATION]** builder proposal; **[TO VERIFY]** a legal or rate fact not read from a primary source in this session, to be verified before it is coded.

## 1. Product statement from first principles

**Proposed statement.** TaxFinanceAI is a single-user finance and tax workbench for one or more Canadian (Ontario) corporations. The designated ledger (Wave for the reference company) keeps the books. TaxFinanceAI takes the company's source documents in, verifies them, reconciles bank and card statements to the ledger, prepares drafts for the user and the CPA (adjusting entries, working papers, T2 draft, compensation scenarios, compliance calendar, CPA delivery package) with every figure traced to its records and rules, and never posts, pays or files.

**Invariants** (each becomes a negative test in every release):

| # | Invariant | Source |
|---|---|---|
| I-1 | No autonomous external financial action: no ledger posting, payment or filing; filing is done by the CPA | OR-01, CORE-003, R0 |
| I-2 | Every figure traces to its source records and to the rule or rate used | OR-10 |
| I-3 | Nothing is accepted silently: balance mismatches, OCR/AI values and conflicting facts stay visible until resolved | OR-02, OD-043, FU-5 |
| I-4 | The system never deletes data on its own; only the Owner's reset, archive or delete command does, after a verified backup | OR-11 |
| I-5 | Each company's data is fully isolated | OR-13, R0 RLS |
| I-6 | One user, one role | OR-13 |
| I-7 | Calculations are deterministic in the database tier (K3); AI extracts and proposes, never decides | AD-01, OD-043 |

## 2. Review findings

Severity: **BLOCKING** = must be resolved before the baseline is approved or R1 coding starts; **MAJOR** = resolve in the baseline update; **MINOR** = fix when touched.

| ID | Class | Finding | Evidence | Recommendation | Severity |
|---|---|---|---|---|---|
| RV-01 | Governance | No approved successor baseline. Product Master BRS rev 0.8, register rev 0.9 and FD-S3 rev 0.6 are PROPOSED; the approved baseline (BRS MVP 0.2, FSD 0.3) describes R0 and the Django-era model | RB-01 §5 | Owner approves one consolidated baseline v1.0 (BRS + register + FSD) at an exact commit after the merge and the OR amendments | BLOCKING |
| RV-02 | Contradiction | Project instructions V2.0, root `CLAUDE.md` and `AGENTS.md` describe DEV-06A, Django 5.2, three roles, MockA/MockB, local Git only and "FSD MVP 0.1". They contradict ARCH-H1, OD-053, OR-13 and the new repository | RB-01 B-01 | Replace (draft in TFAI-RB-04) | BLOCKING |
| RV-03 | Gap | No consolidated functional design. R0 is described by FSD 0.3 plus build notes; R1 by the delta FD-S3. The standing rule "maintain one consolidated functional design baseline" is not met | FD-S3 §0 | Produce FSD 1.0: FSD 0.3 as built (Django web parts marked obsolete) + FD-S3 + OR amendments, one section per functional unit, each tagged with its release | MAJOR |
| RV-04 | Untestable | 310 of 402 acceptance criteria are OUTCOME_RESTATEMENT ("Pass when a synthetic test at an exact commit shows: <requirement text>"). In R1, 62 of 127. Vague terms remain in requirement texts: "appropriate" (PLN-003), "meaningful exceptions" (TAX-012), "legally sufficient" (NFR-013), "potentially relevant" (SHL-003) | Register columns `Acceptance_Criterion_Type`, `Test_Definition_Status` | Definition of ready per work packet: every requirement in the packet has a specific criterion (input, action, expected result, negative case) in FSD 1.0 before the packet starts. The R1 62 are converted while drafting FSD 1.0 | BLOCKING for each packet, not for the baseline |
| RV-05 | Contradiction | Role model: BRS §3.1 keeps Owner and CPA roles; SET-002 "one CPA role"; SET-012 "Active roles are Owner and CPA; the Company User role is DEFERRED"; GATE-006 distinguishes Owner and CPA confirmations; R0 code has OWNER/USER/CPA, invitations and membership changes | Register; §4 OR-13 | Amend per OR-13 (one role) | BLOCKING |
| RV-06 | Defect (inference) | `company_create_client` gives its creator a `CPA` membership (`tenancy/sql/b03_membership_admin.sql:140`, `c01b_lock_protocol.sql:84`), while about 16 policies and functions require `tfai_ctx_role() = 'OWNER'` for consequential writes (proposals, settings, delivery, export, quarantine, banking). A single CPA user would be unable to confirm in companies created that way | `git grep tfai_ctx_role()` on `main` | Every membership is OWNER; merge `company_create_client` into `company_create`; prove with a test per company kind | MAJOR |
| RV-07 | Contradiction | "Nothing is disposed of by TaxFinanceAI" (BRS) and NFR-013 no-disposal part (R1) conflict with OR-11 Owner reset. Also, the backup rotation of OD-055 (14 daily, 8 weekly, 12 monthly, 7 yearly) deletes older backup sets automatically, which conflicts with OR-11(a) "never deletes data on its own" unless the rotation is treated as a standing Owner command | BRS; OD-055; OR-11 | Amend NFR-013; record the rotation as a standing Owner policy with each pruning logged (decision D-07) | MAJOR |
| RV-08 | Contradiction | Settings and the AI instruction file are YAML files in Drive (FU-4 `00-Settings/tfai-company.yaml`, FU-12 `tfai-instructions.yaml`); the logo is set only through the settings file and imported by K4 (FU-11, UI-016). OR-04 needs validated input fields, OR-05 needs Google Docs for instance documents, OR-06 needs upload and selection in the PWA | FD-S3 §5, §14, §15 | Company settings are entered in PWA forms (validated on both ends; K3 authoritative; FU-4 versioning, materiality and confirmation rules kept); a generated Google Doc rendition is written to Drive for reading; the AI instruction file becomes a Google Doc; logo upload in the PWA (decision D-05) | MAJOR |
| RV-09 | Gap | No input-field validation specification. FU-11 defines appearance, touch and operations, not field rules; R0 web app has approve and reject only | FD-S3 §14 | Field rule table `02a` (OR-04) | MAJOR |
| RV-10 | Gap | Statement balance check: FU-3 validates opening + lines = closing and continuity, but a failed check "raises a targeted confirmation", after which the operator can confirm the values. Nothing keeps the mismatch reported | FD-S3 §4 line 163 | BALANCE_MISMATCH and CONTINUITY_GAP exceptions that value confirmation cannot clear (OR-02) | MAJOR |
| RV-11 | Gap | HTML email with attachments: INT-001 (R1) lists "HTML email", but FD-S3 FU-3 defines no `.eml` / MIME handling | FD-S3 §4 | Add EML container handling to R1 (INT-017) | MAJOR |
| RV-12 | Gap | Google-native files in the Drive Inbox (Docs, Sheets) have no export rule; only XLSX→CSV conversion is designed | FD-S3 §4 | INT-018 | MINOR |
| RV-13 | Release mapping | OR items sit late: CPA package CLS-003 R4; salary/dividend mix PLN-003 R5; deadline tracking TAX-012 R4; shareholder loan SHL-003 R2 (flag only, no deadline warning, no ledger read) | Register | Re-sequence (TFAI-RB-03 §2) | MAJOR |
| RV-14 | Scope tension | OR-07 needs personal tax per mix; TAX-013 excludes personal T1 preparation | Register TAX-013 | Personal tax is estimated only on the compensation amounts, with declared assumptions, never as a T1 return (decision D-08) | MAJOR |
| RV-15 | Scope creep | Live R0 tools outside OR-13 and OD-053: `member_invite`, `invitation_accept`, `membership_change`, `member_list`, `company_create_client`, `provider_policy_get/set`; requirement SET-012.D (Company User role) | Tool catalogue; register | Table in §4 OR-13 | MAJOR |
| RV-16 | Gap | Figure-level traceability is not required. DOC-005 links sources to records, proposals, readback and reconciliation, but no requirement says each reported figure carries its records and its rule or rate | Register DOC-005 | NFR-021 (OR-10) | MAJOR |
| RV-17 | Ambiguity | OR-11 "instance": an installation (Neon database + Worker + Drive root) or one company? Under OR-13 one installation holds many companies | OR-11 | Decision D-06 | BLOCKING for OR-11 design |
| RV-18 | Gap | No requirement for a session log or persistent operating memory | — | OR-03 as a project rule and OPS-013 | MINOR |
| RV-19 | Plan risk | R1 holds 127 requirements in one release; the OR additions raise it further | Roadmap §3 | Deliver R1 in two deployable increments R1a and R1b (TFAI-RB-03 §2) | MAJOR |
| RV-20 | Dependency | Reading Wave data: R0/R1 import ledger exports as snapshots (TRIAL_BALANCE, AR/AP aging, COA). OR-12 and OR-09 need general-ledger detail by account. Wave publishes API terms ([Wave API terms](https://www.waveapps.com/legal/terms-of-service-api-by-wave)); whether its API exposes the account-level detail needed is **not verified** | FD-S3 §21 | Add snapshot kind GL_DETAIL from Wave's report export (R1); Wave API read stays CONDITIONAL until verified | MAJOR |
| RV-21 | Stale document data | Roadmap basis line (BRS 0.4, OD-034), BRS §7 criterion counts, Capability Map counts | RB-01 B-04…B-06 | Regenerate in the baseline update | MINOR |

## 3. What stays as designed

[RECOMMENDATION] The following FD-S3 decisions are sound for a single-user product and need no change beyond the OR amendments: agent registration and binding (FU-1); on-demand intake (FU-2, OD-046); extraction records with PARSER/AI/OCR methods and confirmation states (FU-3, OD-043); fiscal periods and conflict handling (FU-5); task handoff between AI hosts (FU-6); backup and disaster recovery (FU-7, FU-8, TFAI-BDR-S3-001), reused by OR-11; reconciliation passes (FU-17); ledger snapshots and correction loop (FU-18); dependency invalidation (FU-15); PWA app shell, theme, touch rules and company switch (FU-11).

## 4. Owner requirements OR-01…OR-13

Each OR is recorded as an Owner directive (proposed numbers OD-058…OD-070) and turned into requirement rows of the register. New IDs continue the existing families (next free: CORE-016, INT-017, LED-010, NFR-021, OPS-013, PLN-008, SET-015, SHL-011, TAX-026, UI-017, YIN-011). Releases refer to the revised plan in TFAI-RB-03 §2 (R1a, R1b, R2 new "Year-end and Owner decisions", R3 accounting operations, R4 T2 and tax, R5 payroll, R6 corporate records and planning).

### OR-01 Scope statement (OD-058)

| Req ID | Requirement | Release |
|---|---|---|
| CORE-003 (amended) | Each company designates an external ledger (Wave for the reference company), which keeps the books. TaxFinanceAI performs the company's finance and tax work outside bookkeeping, including bank and card statement to ledger reconciliation, adjusting entries for the CPA, working papers, the compliance calendar, the CPA delivery package and T2 draft preparation. It never keeps the books, never posts to the ledger, never pays and never files; filing is done by the CPA | R1a (text) |
| CORE-016 (new) | No tool, web operation or scheduled job files a return or form with CRA or any government service, posts to the external ledger, or initiates a payment | R1a |

Acceptance criteria:
1. An automated test enumerates every row of `tfai_tool`, every web operation and every scheduled job, and fails if any has an action or external endpoint that files, posts to a ledger or pays. Adding such an entry makes the test fail.
2. Every T2-related output carries "DRAFT — prepared for CPA review — not filed" in the content and in the file name; the export function refuses an output without the marker (negative test).
3. Product Master BRS §1 contains the scope statement verbatim.

### OR-02 Input formats and balance verification (OD-059)

| Req ID | Requirement | Release |
|---|---|---|
| INT-001 (amended) | Supported inputs in the Drive Inbox: PDF (text and scanned), JPG/JPEG and PNG images, Excel (XLSX; legacy XLS through validated conversion), Word (DOCX; legacy DOC through validated conversion), CSV, HTML files, email messages saved as EML with attachments, and Google-native Docs and Sheets. Mailbox connection stays with the email release | R1a |
| INT-017 (new) | EML container: the MIME structure is parsed; the body (HTML rendered to PDF for evidence, text extracted) and each attachment are registered as member sources linked to the message (INT-007); remote content in the HTML is never fetched; an unsupported attachment type becomes a named extraction exception | R1a |
| INT-018 (new) | Google-native files are exported (Docs → DOCX and PDF; Sheets → XLSX) and the export bytes are hashed and recorded as a derived stream of the Drive file revision | R1a |
| INT-015 (amended) | Amounts from images (JPG, PNG) and scanned PDFs, and any OCR or AI-read value, need the user's confirmation before use; the confirmation view shows the image region next to the value | R1a |
| BNK-003 (amended) | Every statement read, in any format and by any extraction method, is checked in K3: opening balance + sum of lines = closing balance to the cent; opening balance = closing balance of the previous statement of the same account; every line date within the statement period. A failure creates a BALANCE_MISMATCH or CONTINUITY_GAP exception with the amounts. Confirming individual values does not clear it. It is cleared only by a superseding extraction that passes, or by the user's explicit disposition "source statement defective" with a note; in every case it stays listed in the reconciliation report, the coverage report and the CPA package | R1a |

Acceptance criteria:
1. One synthetic fixture per format (PDF text, PDF scanned, JPG, PNG, XLSX, XLS, DOCX, DOC, CSV, HTML, EML with a PDF and an XLSX attachment, Google Doc, Google Sheet) each produce an extraction record with method and locator, or a named extraction exception; none is marked processed without one.
2. A proposal that references an unconfirmed OCR value is refused with `E-VALUE-UNCONFIRMED`; after confirmation it is accepted.
3. Statement with opening 1,000.00, lines 250.00, closing 1,250.01 → BALANCE_MISMATCH of 0.01; values stay EXTRACTED; confirming one value leaves the exception open; the reconciliation report lists it; a corrected re-extraction that balances supersedes it and closes the exception.
4. Statement 2 opening ≠ statement 1 closing → CONTINUITY_GAP with both amounts.
5. EML: both attachments are registered as members with container linkage; a network test shows no outbound request while processing the HTML body.

### OR-03 Daily log and persistent memory (OD-060)

| Req ID | Requirement | Release |
|---|---|---|
| OPS-013 (new) | A Daily Log is kept as a Google Doc in the Owner's Google Drive, never in the repository. Each dated entry records operating events, current status, open items, unfinished work and planned items. Every AI work session on TaxFinanceAI (development or operation, Claude or ChatGPT) reads it at the start and appends an entry at the end. The repository holds only the rule and an empty template | Effective on approval (process); R1a for the template and the status-view link |

Acceptance criteria:
1. The project instructions (TFAI-RB-04) contain the start and end rule verbatim.
2. The Daily Log exists at the Drive location the Owner designates (decision D-10), with the five sections.
3. A secret and private-data scan of the repository history finds no Daily Log content and no Drive file identifier of it.
4. For a sampled session, the Doc revision history shows an entry appended that day.

### OR-04 PWA simplicity and field validation (OD-061)

| Req ID | Requirement | Release |
|---|---|---|
| UI-014 (amended) | Appearance as OD-047 (classical European dark, artistic, restrained). Simplicity measures: one primary action per screen; any daily task reachable in at most three taps from Home; every prompt at most two short sentences: what happened and what to do | R1b |
| UI-017 (new) | Every input field has exactly one rule in the field rule table (data type and business meaning). The PWA blocks invalid input as it is typed (input filtering on `beforeinput`, paste filtering with a message, safe with IME composition), validates on change, and the K3 function enforces the same rule and rejects with a field-level error code. The rule table is one machine-readable file read by both tiers | R1a (rule file, K3 checks), R1b (PWA) |
| UI-018 (new) | Each field has a label, a one-line hint and an error message of at most 120 characters that names the rule and the correction | R1b |

Acceptance criteria:
1. Coverage test: every input element in the PWA build and every K3 write parameter that comes from a user field maps to exactly one rule ID; an unmapped field fails the build.
2. Front end: for each rule, generated invalid keystrokes (a letter in a numeric field, a leading 0 where prohibited, a third decimal digit, a fifth digit in a last-four field) leave the value unchanged and show the rule's message; invalid pasted text is refused with the message; Chinese IME input in a text field is not corrupted.
3. Back end: the same invalid values sent directly to the API are refused with the rule's error code and no state change; valid values are accepted.
4. The Owner reviews the field rule table (02a) and the prototype prompts; comments recorded.

Field rule table: `TFAI_Rebaseline_02a_PWA_Field_Rule_Table.csv`: 4 generic types (amount, date, text, whole number) and 82 fields on 13 screens, each with data type, what is blocked as typed, format and range, business rule, cross-field rule, error message, back-end enforcement and basis. Examples of the two kinds of rule the Owner named: a numeric field refuses letters (T-AMOUNT, T-INT); fields whose first digit cannot be 0 refuse it (phone area code and exchange F-022, whole-number fields), while the last-four account field F-064 keeps leading zeros (OD-054). Three rules are marked TO_VERIFY because they depend on an external specification not read from a primary source in this session (business number check digit, postal code letter sets, telephone numbering plan citation); they are not coded until verified.

### OR-05 Instance documents as Google Docs (OD-062)

| Req ID | Requirement | Release |
|---|---|---|
| OPS-014 (new) | Instance documents (documents that belong to an installation or company and change in operation: Daily Log, company profile rendition, AI instruction file, instance notes) are Google Docs in the Owner's Drive. The product imports a Doc as a versioned input (Drive revision id and SHA-256 of the exported text) and validates its structure; material changes to the AI instruction Doc need the user's confirmation (FU-12 rule kept). Governance documents that do not change in operation (BRS, FSD, architecture, runbook, instructions, README_DOCS) stay Markdown in Git. CPA deliverables use CPA formats (OR-09) | R1a |

Acceptance criteria:
1. In a synthetic installation, every instance document created by the product has MIME type `application/vnd.google-apps.document`; none is `.md` or `.yaml`.
2. Round trip: the AI instruction Doc is edited through the ChatGPT and Claude Google connectors (Owner check), the product imports the new revision, shows the change and asks for confirmation when material.
3. README_DOCS lists the governance documents, all Markdown.

### OR-06 Company logo upload and selection (OD-063)

| Req ID | Requirement | Release |
|---|---|---|
| UI-016 (amended) | The user uploads logos in the PWA (Settings → Branding) and selects the active logo for the installation and for each company. PNG, JPEG or WebP only; at most 512 KiB; 64 to 2,048 pixels per side; type checked by file signature; SVG refused. Stored company-scoped in K3 with SHA-256 and copied to the company's Drive `00-Settings/branding/`. Earlier logos stay selectable. A change is non-material and affects only later outputs | R1b |

Acceptance criteria:
1. A 200 KiB 512×512 PNG is accepted and, once selected, appears in the header; switching company shows that company's logo.
2. An SVG, a 600 KiB PNG, a `.png` file whose signature is JPEG or executable, and a 32×32 image are each refused with their own message; nothing is stored.
3. Company A's logo URL is refused in company B's context.
4. A report produced before a logo change keeps its original logo hash.

### OR-07 Owner Compensation Optimizer (OD-064)

| Req ID | Requirement | Release |
|---|---|---|
| PLN-008 (new; takes the salary/dividend part of PLN-003) | For a company and fiscal year, using actual profit before owner compensation from the latest accepted ledger snapshot (as-of date shown; an optional user forecast for the remaining months is labelled ESTIMATE), compare salary/dividend mixes over a grid that includes the YMPE, the second earnings ceiling and the small-business limit breakpoints. For each mix compute: corporate tax (federal and Ontario, small business deduction, salary and employer CPP deductible), employer CPP and CPP2, employee CPP and CPP2, personal tax on the salary and on the dividends (gross-up and dividend tax credit; federal and Ontario), and the total burden. Recommend the mix with the lowest total burden. Every figure shows its calculation and the CRA rule or rate with source URL and retrieval date. Advisory only, marked for CPA review; creates no proposal or payment | R2 |
| PLN-009 (new) | Rate packs are effective-dated and versioned; each value carries its source URL and retrieval date; values that change within a fiscal year are prorated by days. A year without a verified pack is BLOCKED (`UNVERIFIED_FOR_YEAR`) and shows no numbers | R2 |

Assumptions and exclusions to be shown with every result (decision D-08): personal tax is computed only on the compensation amounts plus one declared "other income" figure; no T1 return; excluded: RRSP room effects, value of CPP benefits, OAS recovery, tax on split income, passive-income grind, EI (to be confirmed: controlling shareholders are generally not in insurable employment [TO VERIFY], [CRA page](https://www.canada.ca/en/revenue-agency/services/tax/canada-pension-plan-cpp-employment-insurance-ei-rulings/employee-self-employed/determine-employment-pensionable-insurable.html)).

Rates read from CRA in this session [FACT]:
- CPP 2026: employee and employer rate 5.95%; YMPE $74,600; basic exemption $3,500; maximum contributory earnings $71,100; maximum contribution $4,230.45 each ([CRA CPP rates](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/payroll-deductions-contributions/canada-pension-plan-cpp/cpp-contribution-rates-maximums-exemptions.html), modified 2026-11-09).
- CPP2 2026: rate 4%; additional maximum pensionable earnings $85,000; maximum contribution $416 each ([CRA CPP2](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/calculating-deductions/making-deductions/second-additional-cpp-contribution-rates-maximums.html), modified 2026-11-09).
- Corporate: federal net 9% after the small business deduction, 15% general; Ontario lower rate 2.2% (page footnote: reduced from 3.2% effective July 1, 2026), higher rate 11.5%, business limit $500,000 ([CRA corporation tax rates](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/corporations/corporation-tax-rates.html), modified 2026-10-21). The mid-year Ontario change makes proration (PLN-009) necessary for fiscal years that span July 1, 2026.
- Personal brackets and dividend gross-up / credit: sources identified, values not read in this session [TO VERIFY]: [CRA tax rates and brackets](https://www.canada.ca/en/revenue-agency/services/tax/individuals/tax-rates-brackets/current-year.html); [CRA lines 12000 and 12010](https://www.canada.ca/en/revenue-agency/services/tax/individuals/topics/about-your-tax-return/tax-return/completing-a-tax-return/personal-income/line-12000-taxable-amount-dividends-eligible-other-than-eligible-taxable-canadian-corporations.html).

Acceptance criteria:
1. Golden cases: a synthetic company with FYE 2026-12-31 and three mixes (all salary, all dividend, one mix) computed by hand from the cited rate pack and checked by the CPA or the independent reviewer; the optimizer matches each figure within $1.
2. Every figure has a trace (input record or rate ID with URL and retrieval date); a figure without trace stops the output.
3. A year without a verified pack returns BLOCKED with the reason and no figures.
4. The output is labelled advisory; no proposal, task or payment is created; assumptions and exclusions are listed.
5. Changing one rate in the pack changes the affected figures and the pack version shown.

### OR-08 Compliance calendar with Todoist tasks (OD-065)

| Req ID | Requirement | Release |
|---|---|---|
| TAX-026 (new; takes the deadline part of TAX-012) | From the company's fiscal year-end and tax registration facts (CCPC status, small business deduction claimed, association, prior-year taxable income against the business limit, instalment basis, GST/HST registration and reporting period, annual-filer instalments, payroll account, dividends or interest paid), generate dated deadlines for the next 15 months: T2 filing, T2 balance due, corporate instalments, GST/HST returns and payments, GST/HST instalments, T4 and T5 filing. Each deadline carries its rule ID and version, the CRA source URL and retrieval date, and a computation note. A due date is never moved later; the next-business-day rule is shown as a note only | R1b |
| TAX-027 (new) | Rules are a versioned rule pack. A new version regenerates only the affected deadlines and records the old and new dates with the reason | R1b |
| TAX-028 (new) | Each applicable deadline is a Todoist task with a stable key (`TFAI-DL-<id>`) in its description; the sync creates missing tasks, updates changed ones with a comment showing the old and new date and source, closes no-longer-applicable ones with a comment (never deletes), reads completion back as DONE, and never duplicates. A Todoist failure is shown as SYNC_FAILED and does not affect the deadlines in K3 | R1b |

Deadline rules read from CRA in this session [FACT] (dates of modification in brackets):

| Deadline | Rule | Source |
|---|---|---|
| T2 return | Within six months of the tax year-end | [CRA 2027 business deadlines](https://www.canada.ca/en/services/taxes/resources-for-small-and-medium-businesses/2026-tax-deadlines-canadian-businesses-self-employed-individuals.html) (2026-10-16) |
| T2 balance due | Two months after the tax year-end; three months if the corporation is a CCPC throughout the year, claimed the small business deduction for the current or previous year, and its previous-year taxable income (with associated corporations, their total) does not exceed its business limit | [CRA instalment and balance-due dates](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/corporations/corporation-payments/paying-instalments/instalment-dates.html) (2026-01-21) |
| Corporate instalments | Monthly: first due one month less a day after the start of the tax year, then the same day each month. Quarterly if the corporation is a CCPC with a perfect compliance history for the past 12 months and, with associated corporations, taxable income ≤ $500,000 and taxable capital employed in Canada ≤ $10 million for the current or previous year: first due one quarter less a day after the start, then each quarter | same page |
| GST/HST monthly or quarterly | Return and payment due one month after the end of the reporting period | [CRA GST/HST deadlines](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/file-gst-hst-return/reporting-requirements-deadlines.html) (2026-05-13) |
| GST/HST annual (corporation) | Return and payment due three months after the fiscal year-end (the June 15 / April 30 rule applies only to individuals with business income and a December 31 year-end) | same page |
| GST/HST annual-filer instalments | Due within one month after the end of each fiscal quarter | CRA 2027 business deadlines page |
| T4 | Last day of February after the calendar year | CRA 2027 business deadlines page |
| T5 | Last day of February following the calendar year | [CRA T5 due date](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/completing-slips-summaries/financial-slips-summaries/return-investment-income-t5/t5-information-return/date.html) (2026-12-01) |
| Weekend or holiday | Received or postmarked on the next business day is on time (note only) | GST/HST and T5 pages |

[TO VERIFY] before coding: the corporate instalment threshold and the GST/HST annual-filer instalment threshold ([Corporation Instalment Guide](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t7b-corp/corporation-instalment-guide.html)); the "last day of the month" rule for the T2 due date when the year ends on a month end ([T4012](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/t2-corporation-income-tax-guide-before-you-start.html)). Payroll remittance deadlines and the Ontario annual return are not in OR-08 and are not included.

Acceptance criteria:
1. For six synthetic company profiles (CCPC with SBD and FYE 12-31; non-qualifying with FYE 03-31; GST/HST monthly, quarterly, annual with instalments; payroll yes/no; dividends yes/no) the generated dates equal a hand-built expected table derived from the cited pages, reviewed by the CPA or the independent reviewer.
2. Every deadline shows rule ID, version, URL, retrieval date and computation note.
3. Changing one rule regenerates only the affected deadlines; Todoist tasks are updated with a comment; three consecutive syncs and one interrupted sync produce no duplicate.
4. A revoked Todoist token shows SYNC_FAILED with the reason; K3 deadlines are unchanged.
5. A non-applicable deadline (no payroll → no T4) is NOT_APPLICABLE with the reason and is not created in Todoist.

### OR-09 One-click CPA delivery package (OD-066)

| Req ID | Requirement | Release |
|---|---|---|
| CLS-003 (amended; R4 → R2) | One action ("Prepare CPA package") for a company and fiscal year produces a ZIP and a Drive folder copy containing: trial balance (XLSX and CSV, with GIFI codes where mapped); general ledger detail by account (XLSX and CSV); adjusting entries: TaxFinanceAI-proposed entries and the CPA's recorded entries (XLSX journal: date, account, debit, credit, memo, reference; PDF summary); bank and card reconciliations per account and period (XLSX and PDF); all source documents byte-identical, organized by category, with an index (file name, SHA-256, period, account); the traceability note for every figure (XLSX "Trace" sheet and PDF); the exception and coverage reports; a manifest with the SHA-256 of every file and the snapshot versions used. Nothing is labelled final while exceptions are open. Components of later releases (fixed assets and CCA, tax schedules, T2 draft) are listed as "not yet available" until delivered | R2 |

Acceptance criteria:
1. A synthetic company-year package contains every component or the reason it is absent; all manifest hashes verify; every source document hash equals its Drive original.
2. Trial balance debits equal credits and equal the ledger snapshot; GL detail sums to the trial balance per account; each adjusting entry balances.
3. Every numeric cell in the trial balance, adjusting entries and reconciliations has a trace row; removing one trace makes generation fail.
4. The package is produced from the PWA with no AI connected; a rerun on unchanged inputs gives identical file hashes (manifest timestamp kept outside the hashed files).
5. Files open in Excel and LibreOffice without repair prompts.

Decision D-11: does the CPA need a specific import format (for example a trial-balance layout for CaseWare or TaxCycle)? Default: XLSX/CSV/PDF only.

### OR-10 Figure traceability (OD-067)

| Req ID | Requirement | Release |
|---|---|---|
| NFR-021 (new, cross-cutting) | Every figure on every report and working paper carries a trace to (a) its source records (extraction values, ledger snapshot rows, statement lines), (b) the computation (formula ID and version) and (c) the rule or rate used (rule-pack ID, version, source URL, retrieval date) where one applies. The trace is stored in K3, shown by drill-down in the PWA, as a "Trace" sheet in XLSX and as footnote references in PDF. An output with an untraced figure is not produced (`E-TRACE-MISSING`) | R1a mechanism and R1 outputs; each later release for its outputs |
| DOC-005 (amended) | The Source Index extends to figure level | R1a |

Acceptance criteria:
1. All report generators run on fixtures; every emitted numeric cell has at least one record link and, where a rate is used, a rate link with URL and retrieval date.
2. From any figure in the PWA the user reaches the source document page or line in at most three taps.
3. A generator changed to emit an untraced figure produces `E-TRACE-MISSING` and no output.
4. An independent script recomputes 20 random figures from their traces alone and matches them.

### OR-11 Clean start, Owner-controlled reset and yearly intake (OD-068)

| Req ID | Requirement | Release |
|---|---|---|
| NFR-013 (amended) | (a) The system never deletes data on its own: no automatic purge, expiry or retention deletion of records, sources, logs or backups. The only deletions are the Owner's reset, archive or delete commands (OPS-015, OPS-016) and the backup rotation recorded as a standing Owner policy (OD-055; decision D-07), each logged | R1a |
| OPS-015 (new) | (b) Owner reset of an instance (scope per decision D-06). Only the single user, with a sign-in no older than five minutes, can issue it. Steps: full backup of the scope to the Owner's Drive (BDR set format; company scope reuses the R0 `full_export`); verification that the backup is complete and readable (manifest row counts and file hashes; every file decrypted and parsed; counts and checksums equal the live data); a preview of what will be cleared (counts per record class; Drive originals are never deleted); a second explicit confirmation (typing the company legal name, or "RESET INSTALLATION"), bound to the backup ID and the preview hash and valid 15 minutes; execution in one transaction; an append-only reset log that survives the reset (time, scope, user, backup location, manifest hash, counts cleared), also appended to the Daily Log | R1a |
| OPS-016 (new) | (c) A fresh start can also be a new empty instance. Archiving (read-only, hidden from the selector unless shown) or deleting an old instance happens only by Owner command, with the same backup-first, verify, preview and second-confirmation rule. Deleting an installation's Neon project or Worker is a production change done by runbook with the Owner's authorization | R1a (company scope); runbook for installation |
| YIN-011 (new) | (d) Yearly intake of a prior filed year (records plus the CPA-prepared T2) is run as an acceptance run: the system computes its own figures and reports every difference against the filed return line by line (GIFI code or T2 line, filed value, computed value, difference, explanation status); no difference is hidden; differences of $1 or less from rounding are labelled ROUNDING, not dropped. The filed T2 stays reference (TAX-025) | R2: GIFI Schedules 100 and 125, net income, retained earnings; R4: full T2 draft |

Acceptance criteria:
1. A reset from a session older than five minutes, or by any other identity, is refused.
2. An injected backup failure (Drive write error, corrupted file) aborts the reset before anything is cleared; the log records `ABORTED_BACKUP_UNVERIFIED`.
3. Wrong typed name, expired confirmation, or a data change after the preview (preview hash differs) → refused.
4. After a company reset its record counts are zero; every other company's counts and checksums are unchanged; the reset log names the backup location; restoring that backup into an isolated database reproduces the pre-reset counts and checksums.
5. Static check: `DELETE`, `TRUNCATE` and `DROP` on business tables appear only in allow-listed functions (reset, archive/delete, backup rotation).
6. Prior-year run on a synthetic filed T2 with three intentionally different lines lists exactly those three with their values; all others are MATCH; the report is included in the CPA package.

### OR-12 Shareholder loan monitoring (OD-069)

| Req ID | Requirement | Release |
|---|---|---|
| LED-010 (new) | Ledger snapshot kind GL_DETAIL: account-level transaction detail imported from the Wave report export for designated accounts; Wave API read stays CONDITIONAL until its capability is verified | R1b |
| SHL-011 (new; with SHL-001…SHL-004) | For each designated shareholder loan account, track the running balance per shareholder from Wave data; identify each amount owed to the company with its date; compute for each the repayment deadline under ITA 15(2.6) (one year after the end of the company's tax year in which the loan was made [TO VERIFY]); warn in the worklist, as a Todoist task (TAX-028 mechanism) and in the Daily Log at configurable lead times (default 90, 30 and 7 days) while a balance owed remains; at the deadline raise an exception for CPA review; flag a repayment followed by a similar new advance within a configurable window as a possible series of loans and repayments. Advisory only; the CPA decides | R2 |

Sources [TO VERIFY; both pages could not be fetched in this session]: [ITA s.15](https://laws-lois.justice.gc.ca/eng/acts/I-3.3/section-15.html) (subsections 15(2), 15(2.6)); [CRA Income Tax Folio S3-F1-C1, Shareholder Loans and Debts](https://www.canada.ca/en/revenue-agency/services/tax/technical-information/income-tax/income-tax-folios-index/series-3-property-investments-savings-plans/folio-1-shares-shareholders-security-transactions/income-tax-folio-s3-f1-c1-shareholder-loans-debts.html). The repayment-ordering rule (which advance a repayment settles) is also TO VERIFY with the CPA.

Acceptance criteria:
1. Synthetic GL detail with advances on 2026-03-15 ($10,000) and 2026-09-01 ($5,000), FYE December 31, and a repayment on 2027-06-30 ($8,000): deadlines and remaining balances equal a hand-computed table reviewed by the CPA; warnings appear at 90, 30 and 7 days before the deadline while a balance remains.
2. A repayment on 2027-12-20 ($7,000) followed by an advance on 2028-01-05 ($7,000) raises the series flag.
3. Each warning shows loan date, amount, deadline, computation and source citation.
4. A credit balance (company owes the shareholder) raises no warning.

### OR-13 Single user, many isolated companies (OD-070)

| Req ID | Requirement | Release |
|---|---|---|
| SET-012 (amended) | One user per installation (a company Owner, or one CPA), with one role. The user manages any number of companies in the installation (design target: at least 100), each fully isolated, and switches between them from one company selector. No staff accounts, roles, reviewer levels, invitations or approval hierarchies | R1a |
| SET-001, SET-002, GATE-006 (amended) | CPA role and capacity distinctions removed; confirmations are the user's | R1a |
| SET-012.D | Company User role removed from product scope | R1a (register) |
| SET-013, SET-014 (amended) | A CPA engagement or authorization document may be recorded as a company record; it has no effect on permissions (OD-052) | R1b |
| SET-015 (new) | Company selector for at least 100 companies: search by name, business number or short code; recent list; archived companies hidden unless shown; switch completes within one second with 100 companies; every response carries its company ID and the view drops mismatched responses (FU-11) | R1b |

Acceptance criteria:
1. No tool or web operation can add a second user; calling a removed tool returns `E-TOOL-UNKNOWN`; `manage.py tfai_provision_user` refuses a second user.
2. With 100 synthetic companies the R0 isolation suite passes (cross-company reads return nothing for sampled pairs) and the selector meets the one-second switch.
3. The single user can perform every consequential confirmation in every company, including companies created by the former `company_create_client` (closes RV-06).
4. No user-visible text mentions roles, invitations or members.

**Existing multi-user features and proposed disposition (for the Owner's decision D-04):**

| # | Feature in R0 | Location on `main` | Proposal | Reason |
|---|---|---|---|---|
| 1 | `member_invite` tool, `tfai_invitation` table, audit `INVITATION_CREATED` | `workspace/sql/b09_workspace.sql:300`; `tenancy/migrations/0004_b03_invitation_entitlement.py`; `proposals/sql/b18_settings.sql` | **Remove** the tool from the catalogue; keep table rows and audit read-only as history | No second user |
| 2 | `invitation_accept` tool; Django `AcceptInvitationForm` | `b09_workspace.sql:298`; `tenancy/forms.py` | **Remove** | Same |
| 3 | `membership_change` (role change, revoke), last-Owner backstop, audits `MEMBERSHIP_REVOKED` / `MEMBERSHIP_ROLE_CHANGED` | `b09_workspace.sql:302`; `tenancy/sql/b03_membership_admin.sql`, `c01_active_account.sql`, `c01b_lock_protocol.sql` | **Remove** the tool; keep audit history | One role |
| 4 | `member_list` tool | `b09_workspace.sql:304` | **Remove**; the status view shows the single user | No members |
| 5 | Role values OWNER/USER/CPA: `tfai_membership.role` and its CHECK constraints; `tfai_ctx_role()` in about 16 policies and functions; per-tool `roles` in `api/sql/h1_api_call.sql:25` | `tenancy/sql/b02_rls.sql` and module SQL | **Freeze**: keep the mechanism, constrain every membership and every tool to OWNER | Rewriting 16 policies adds risk without functional gain; one value satisfies OR-13 |
| 6 | Membership table as company-access binding and RLS anchor | `tenancy/sql/b02_rls.sql` | **Keep** (internal, never shown as "members") | Isolation depends on it |
| 7 | `company_create_client` (creates a CPA membership; entitlement `CPA_CLIENT_CREATE`) | `b09_workspace.sql:296`; `b03_membership_admin.sql:126–140` | **Merge** into `company_create` with OWNER membership; remove the tool | RV-06 |
| 8 | Entitlements `COMPANY_CREATE`, `CPA_CLIENT_CREATE` (`manage.py tfai_entitlement`) | `b03_membership_admin.sql`; runbook line 41 | **Keep** `COMPANY_CREATE` as bootstrap guard; **remove** `CPA_CLIENT_CREATE` | One kind of company |
| 9 | `manage.py tfai_provision_user` (runbook provisions `cpa@example.com`) | runbook line 40 | **Freeze**: refuse a second user; update runbook | OR-13 |
| 10 | Maintenance locks for `member_invite`, `membership_change` | `api/sql/b11a_maintenance.sql:12` | **Remove** with the tools | — |
| 11 | Proposal invalidation on membership change | `proposals/sql/b06_proposals.sql:912` | **Keep** (dormant) | Harmless |
| 12 | Custody check `m.role IN ('OWNER','CPA')` | `sources/sql/h2_i2_custody.sql:75` | **Keep** (OWNER satisfies it) | Harmless |
| 13 | Export of `members.json` including invitations | `operations/sql/b20_export.sql` | **Keep** | Exports keep history |
| 14 | `provider_policy_get` / `provider_policy_set` (per-company AI provider policy) | `skills/sql/b10_skills.sql:854–856` | **Freeze** (remove from catalogue; policy fixed to the supported hosts) | OD-053 |
| 15 | `task_switch_provider` | `skills/sql/b17_handoff.sql:377` | **Keep** | Handoff between AI hosts (FU-6) |
| 16 | `company_offboard`, `company_release` | `operations/sql/b20_export.sql:237`; `b19_quarantine.sql:653` | **Keep**; offboarding becomes part of OR-11(c) | — |
| 17 | AI host connections (Claude, ChatGPT) for the one user | Worker OAuth | **Keep** | Hosts are not users |

Note [FACT]: Django remains in the repository as the schema migration runner (`*/migrations/*.py` wrap the SQL files) and as the Operator command line (`manage.py tfai_bootstrap`, `tfai_channel_key`, `tfai_contract`, `tfai_entitlement`). It is not a production web tier. It is therefore kept, minus items 2 and 9.

## 5. Register impact summary

| Change | Rows |
|---|---|
| New | CORE-016, INT-017, INT-018, NFR-021, OPS-013, OPS-014, OPS-015, OPS-016, PLN-008, PLN-009, SET-015, SHL-011, LED-010, TAX-026, TAX-027, TAX-028, UI-017, UI-018, YIN-011 (19) |
| Amended | CORE-003, INT-001, INT-015, BNK-003, UI-014, UI-016, DOC-005, NFR-013, SET-001, SET-002, SET-012, SET-013, SET-014, GATE-006, CLS-003 (release), PLN-003 (scope reduced), TAX-012 (scope reduced), SHL-001…SHL-004 (release) |
| Removed from scope | SET-012.D |
| Owner directives to record | OD-058…OD-070 (OR-01…OR-13) |

## 6. Sources consulted in this session

Read (date modified as shown on the page): CRA 2027 business deadlines (2026-10-16); CRA instalment and balance-due dates (2026-01-21); CRA GST/HST reporting deadlines (2026-05-13); CRA CPP rates (2026-11-09); CRA CPP2 rates (2026-11-09); CRA corporation tax rates (2026-10-21); CRA T5 due date (2026-12-01). Links are in §4.

Not read (fetch refused): Justice Laws ITA s.15; CRA Folio S3-F1-C1. Identified, not read: CRA individual rates and brackets, CRA dividend lines 12000/12010, Corporation Instalment Guide, T4012, Wave API terms. Every value from these is TO VERIFY.
