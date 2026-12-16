"""Data for the re-baseline v1.0 register update (TFAI-RB-03 step C-5, Owner decision TFAI-DEC-REBASELINE-001).

Source of every change:
- New and amended requirement texts and criteria: TFAI-RB-02 section 4 (OR-01 to OR-13), approved as recommended on 2026-12-16.
- Release renumbering: decision D-12 (R1a, R1b, R2 new, R3 = old R2, R4 = old R4, R5 = old R3, R6 = old R5).
- Specific acceptance criteria for R1a/R1b rows: TFAI-FSD-1.0 Part D (written in this step; RV-04).

Used by tools/rebaseline/rebaseline_v1.py. Plain data; no logic.
"""

BASE_COMMIT = "09e0fac"          # main after the merges of C-2...C-4
REG_REV = "1.0"                  # register revision introduced by this step

# ---------------------------------------------------------------------------
# Release renumbering (D-12). R1 rows are split by work packet (WP_RELEASE).
# ---------------------------------------------------------------------------
RELEASE_MAP = {"R0": "R0", "R2": "R3", "R3": "R5", "R4": "R4", "R5": "R6",
               "ONGOING": "ONGOING", "DEFERRED": "DEFERRED"}

WP_RELEASE = {"WP-00": "R1a", "WP-01": "R1a", "WP-09a": "R1a", "WP-02": "R1a", "WP-03": "R1a",
              "WP-04": "R1b", "WP-05": "R1b", "WP-06": "R1b", "WP-07": "R1b", "WP-08": "R1b",
              "WP-09b": "R1b", "WP-10": "R1b", "WP-11": "R1b"}

# Rows whose work packet spans both increments: release = where the requirement is complete.
SPLIT_WP_RELEASE = {
    "OPS-009": ("R1a", "R1a: nightly rotation and Drive retention (WP-09a); R1b: re-run on the full R1 schema (WP-09b)"),
    "OPS-003": ("R1b", "R1a: restore runbook steps 1-11 and 17 on QA (WP-09a); R1b: all steps, measured RPO/RTO, independent drill (WP-09b)"),
    "NFR-006": ("R1b", "R1a: restore runbook steps 1-11 and 17 on QA (WP-09a); R1b: all steps, measured RPO/RTO, independent drill (WP-09b)"),
    "UI-017": ("R1b", "R1a: field rule file and K3 checks (WP-01); R1b: PWA input filtering and messages (WP-08)"),
}

# Work packets for rows that enter R1 in this step (new rows and rows moved from R0).
NEW_WP = {
    "CORE-003": "WP-00", "CORE-016": "WP-00", "SET-002": "WP-00", "OPS-013": "WP-00",
    "INT-018": "WP-02",
    "INT-017": "WP-03", "BNK-003": "WP-03", "NFR-021": "WP-03",
    "OPS-014": "WP-01", "UI-017": "WP-01/WP-08",
    "OPS-015": "WP-09a", "OPS-016": "WP-09a",
    "UI-018": "WP-08", "SET-015": "WP-08",
    "LED-010": "WP-06",
    "TAX-026": "WP-11", "TAX-027": "WP-11", "TAX-028": "WP-11",
}

# Release forced for specific rows (Owner requirements that move rows between releases).
RELEASE_OVERRIDE = {
    "CORE-003": "R1a", "BNK-003": "R1a", "SET-002": "R1a",      # R0 rows amended for R1a
    "CLS-003": "R2",                                            # OR-09: R4 -> R2
    "SHL-001": "R2", "SHL-002": "R2", "SHL-003": "R2", "SHL-004": "R2",   # OR-12 / D-12
    "PLN-003": "R6", "TAX-012": "R4",                           # reduced scope, release kept
    "SET-012.D": "REMOVED",                                     # OR-13
}

# ---------------------------------------------------------------------------
# Text-cell release tokens: explicit per-row rewrites (no blind regex).
# (row, column) -> list of (old, new) replacements; each old must occur.
# ---------------------------------------------------------------------------
TOKEN_EDITS = {
    ("SET-008", "Milestones"): [("R1 settings editable through web views/tools; R5 schedules",
                                  "R1a settings editable through web views/tools; R6 schedules")],
    ("SRC-001", "Proposed_Revised_Requirement"): [("an email mailbox (R2)", "an email mailbox (R3)")],
    ("SRC-001", "Acceptance_Criteria"): [("an email mailbox (R2)", "an email mailbox (R3)")],
    ("INT-016", "Proposed_Revised_Requirement"): [("Until R2 delivers the mail connector", "Until R3 delivers the mail connector"),
                                                   ("follows the same rule from R2.", "follows the same rule from R3.")],
    ("CLS-001", "Milestones"): [("R1 bank/ledger/AP coverage checklist; R2–R4 checklist items added as each domain is delivered",
                                 "R1b bank/ledger/AP coverage checklist; R2-R5 checklist items added as each domain is delivered")],
    ("CLS-003", "Milestones"): [("R1 trial-balance bridge and AJE register as an INCOMPLETE package; R4 full package",
                                 "R1b trial-balance bridge and AJE register; R2 one-click CPA package (OD-066) with later components listed as not yet available; R4 tax schedules and T2 draft added")],
    ("AR-020", "Proposed_Revised_Requirement"): [("applies from R2 when EML-009", "applies from R3 when EML-009")],
    ("AP-001", "Milestones"): [("R1 field extraction into supplier-document records; R2 payment status tracking (AP-011)",
                                "R1b field extraction into supplier-document records; R3 payment status tracking (AP-011)")],
    ("VEH-011", "Milestones"): [("R2 together with VEH-018", "R3 together with VEH-018")],
    ("INV-002", "Milestones"): [("R2 transactions and positions;", "R3 transactions and positions;")],
    ("TAX-006", "Proposed_Revised_Requirement"): [("per period (R2)", "per period (R3)")],
    ("TAX-006", "Milestones"): [("R2 HST working paper per period;", "R3 HST working paper per period;")],
    ("SHL-001", "Milestones"): [("R2 continuity schedule; R4 dividend and T5 links",
                                 "R2 continuity schedule and repayment-deadline warnings (OD-069); R4 dividend and T5 links")],
    ("SKL-010", "Deferred_or_Conditional_Part"): [("CONDITIONAL (R5)", "CONDITIONAL (R6)")],
    ("GATE-001", "Milestones"): [("R2 external email sends; R3 payroll payments and remittances; R4 filings",
                                  "R3 external email sends; R5 payroll remittance drafts (no payment is initiated, CORE-016); R4 T2 draft for the CPA (no filing, CORE-016)")],
    ("PST-002", "Deferred_or_Conditional_Part"): [("(R5, Owner cost approval)", "(R6, Owner cost approval)")],
    ("NFR-008", "Full_As_Revised_Rationale"): [("server-side AI (R5)", "server-side AI (R6)")],
    ("NFR-013", "Milestones"): [("R1 records-location record and no-disposal rule; R4 retention classes",
                                 "R1a records-location record and no-self-deletion rule (OD-068); R4 retention classes")],
    ("OPS-007", "Acceptance_Criteria"): [("Pass: the R1 release record passes", "Pass: each release record (R1a, then R1b) passes")],
    ("REL-006", "Proposed_Revised_Requirement"): [("(R1..R5)", "(R1a..R6)")],
    ("REL-006", "Acceptance_Criteria"): [("(R1..R5)", "(R1a..R6)")],
    ("YIN-008", "Proposed_Revised_Requirement"): [(
        "R2 adds email, AP/AR, office, vehicle, assets, investments and shareholder continuity; R3 payroll; R4 tax workpapers, CRA reconciliation and the CPA package.",
        "R2 adds shareholder continuity, the CPA delivery package and the prior-year acceptance run (YIN-011); R3 adds email, AP/AR, office, vehicle, assets and investments; R4 tax workpapers and CRA reconciliation; R5 payroll.")],
}
for _ai in ["AI-012", "AI-013", "AI-018", "AI-021", "AI-022", "AI-023", "AI-024"]:
    TOKEN_EDITS[(_ai, "Proposed_Revised_Requirement")] = [("Owner approval (R5, conditional)", "Owner approval (R6, conditional)")]
    TOKEN_EDITS[(_ai, "Milestones")] = [("R5 server-side runtime", "R6 server-side runtime")]
    TOKEN_EDITS[(_ai, "Deferred_or_Conditional_Part")] = [("server-side AI (R5)", "server-side AI (R6)")]
    TOKEN_EDITS[(_ai, "Acceptance_Criteria")] = [("R5 runtime tests apply", "R6 runtime tests apply")]

# Deferred/conditional parts that OD-058 (never posts, never files) and OD-070 (one user) settle.
# rid -> (new text, Owner directive). Consistency consequences of approved directives, disclosed in the PR.
DEFERRED_PART_SET = {
    "SET-012": ("Company User role: REMOVED from scope by OD-070 (child SET-012.D kept for traceability)", "OD-070"),
    "AR-007": ("Ledger API invoice creation: OUT OF SCOPE by OD-058 and CORE-016 (register rev 0.9: CONDITIONAL)", "OD-058"),
    "AP-009": ("Ledger API posting: OUT OF SCOPE by OD-058 and CORE-016 (register rev 0.9: CONDITIONAL on verified API support and separate approval)", "OD-058"),
    "PST-005": ("Ledger API posting: OUT OF SCOPE by OD-058 and CORE-016 (register rev 0.9: CONDITIONAL)", "OD-058"),
    "PST-006": ("API partial-success handling: OUT OF SCOPE with PST-005 (register rev 0.9: CONDITIONAL with PST-005)", "OD-058"),
    "TAX-015": ("Electronic filing: OUT OF SCOPE by OD-058; filing is done by the CPA (register rev 0.9: CONDITIONAL)", "OD-058"),
}

# Milestones for rows that enter R1 or change scope in this step.
MILESTONE_SET = {
    "CORE-003": "R0 external-ledger designation and no-posting rule delivered; R1a amended scope statement and CORE-016 guard test (OD-058)",
    "BNK-003": "R0 balance check on CSV statements delivered; R1a every format and extraction method, continuity check, non-clearable exceptions (OD-059)",
    "SET-002": "R0 company-scoped CPA role delivered; R1a one role, every membership OWNER (OD-070, D-04)",
    "NFR-021": "R1a trace mechanism and R1 outputs; each later release traces its own outputs (OD-067)",
    "OPS-013": "Process rule effective on approval (2026-12-16); R1a template and status-view link (OD-060)",
    "OPS-016": "R1a company archive and delete in the product; installation removal by runbook only (D-06)",
    "YIN-011": "R2 GIFI Schedules 100 and 125, net income and retained earnings; R4 full T2 comparison (OD-068)",
    "LED-010": "R1b GL_DETAIL snapshots from the Wave report export; Wave API read CONDITIONAL (OD-069)",
}

# ---------------------------------------------------------------------------
# Amendments to existing rows (OR-01...OR-13). Columns not named are kept.
# 'text' replaces Proposed_Revised_Requirement; 'criterion' replaces Acceptance_Criteria
# (R1a/R1b rows take their criterion from CRITERIA below instead).
# ---------------------------------------------------------------------------
AMEND = {
    "CORE-003": {"od": "OD-058", "rv": "RV-13",
        "text": "Each company designates an external ledger (Wave for the reference company), which keeps the books. TaxFinanceAI performs the company's finance and tax work outside bookkeeping, including bank and card statement to ledger reconciliation, adjusting entries for the CPA, working papers, the compliance calendar, the CPA delivery package and T2 draft preparation. It never keeps the books, never posts to the ledger, never pays and never files; filing is done by the CPA."},
    "INT-001": {"od": "OD-059", "rv": "RV-11",
        "text": "Supported inputs in the Drive Inbox: PDF (text and scanned), JPG/JPEG and PNG images, Excel (XLSX; legacy XLS through validated conversion), Word (DOCX; legacy DOC through validated conversion; DOCM text only, macros never run), CSV, HTML files, email messages saved as EML with attachments (INT-017), ZIP containers (INT-007) and Google-native Docs and Sheets (INT-018). A format is claimed as supported only after a passing test; until then it is an explicit exception. Mailbox connection stays with the email release (R3)."},
    "INT-015": {"od": "OD-059", "rv": "RV-10",
        "text": "Every AI-extracted value carries its source reference, extraction method and version, and a confirmation state (EXTRACTED, VALIDATED, CONFIRMED, REJECTED) before it feeds a balance, proposal or workpaper. Account numbers in extracted values and descriptions are reduced to the last four digits before storage (OD-054). Amounts from images (JPG, PNG) and scanned PDFs, and any OCR or AI-read value, need the user's confirmation before use; the confirmation view shows the image region next to the value (OD-059)."},
    "BNK-003": {"od": "OD-059", "rv": "RV-10",
        "text": "Every statement read, in any format and by any extraction method, is checked in K3: opening balance + sum of lines = closing balance to the cent; opening balance = closing balance of the previous statement of the same account; every line date within the statement period. A failure creates a BALANCE_MISMATCH or CONTINUITY_GAP exception with the amounts. Confirming individual values does not clear it. It is cleared only by a superseding extraction that passes, or by the user's explicit disposition \"source statement defective\" with a note; in every case it stays listed in the reconciliation report, the coverage report and the CPA package."},
    "UI-014": {"od": "OD-061", "rv": "RV-09",
        "text": "Visual design (OD-044 as amended by OD-047): the primary appearance is a refined classical European dark theme (for example deep navy or walnut grounds, antique gold or brass accents, muted green and burgundy for states, ivory text, classical serif headings with legible body and numeric typography; the palette is a design suggestion, not fixed), with an optional accessible light theme. Colour carries meaning consistently but never alone: every record state also has a text label and an icon. Contrast meets WCAG 2.2 level AA for text and controls in every theme. Draft, approved, posted, filed, paid and reconciled states stay visually distinct (UI-010). Motion respects reduced-motion settings. The design system is one shared stylesheet with named tokens. A clickable phone and desktop prototype is shown to the Owner before UI implementation. Simplicity (OD-061): one primary action per screen; any daily task reachable in at most three taps from Home; every prompt at most two short sentences: what happened and what to do."},
    "UI-016": {"od": "OD-063", "rv": "RV-08",
        "text": "The user uploads logos in the PWA (Settings > Branding) and selects the active logo for the installation and for each company. PNG, JPEG or WebP only; at most 512 KiB; 64 to 2,048 pixels per side; type checked by file signature; SVG refused. Stored company-scoped in K3 with SHA-256 and copied to the company's Drive 00-Settings/branding/. Earlier logos stay selectable. A change is non-material and affects only later outputs; where no logo is selected the default TaxFinanceAI branding is shown (OD-047, OD-063)."},
    "DOC-005": {"od": "OD-067", "rv": "RV-16",
        "text": "Source Index links source identity, original bytes reference and hash, versions, extraction records, normalized records, proposals, approvals, ledger readback and reconciliations, and extends to figure level: every reported figure reaches its records through the index (NFR-021, OD-067)."},
    "NFR-013": {"od": "OD-068", "rv": "RV-07",
        "text": "Review-08 text retained (column Original_Requirement) with this amendment (OD-068): (a) the system never deletes data on its own: no automatic purge, expiry or retention deletion of records, sources, logs or backups. The only deletions are the Owner's reset, archive or delete commands (OPS-015, OPS-016) and the backup rotation recorded as a standing Owner policy (OD-055; decision D-07), each logged. Records cleared by an Owner reset or delete stay available in the verified backup kept in the Owner's Drive, and Drive originals are never deleted, so retention obligations continue to be met by the backup and the originals."},
    "SET-001": {"od": "OD-070", "rv": "RV-05",
        "text": "One installation serves one user (a company Owner, or one CPA) and any number of isolated companies (SET-012). Multi-user and multi-staff installations are not in product scope (OD-070)."},
    "SET-002": {"od": "OD-070", "rv": "RV-06",
        "text": "One user, one role (OD-070). Every company membership is OWNER; CPA, USER and staff sub-roles are not used. The membership row stays the internal company-access and isolation anchor and is never shown as \"members\" (D-04 items 5 and 6)."},
    "SET-012": {"od": "OD-070", "rv": "RV-05",
        "text": "One user per installation (a company Owner, or one CPA), with one role. The user manages any number of companies in the installation (design target: at least 100), each fully isolated, and switches between them from one company selector. No staff accounts, roles, reviewer levels, invitations or approval hierarchies (OD-070)."},
    "SET-013": {"od": "OD-070", "rv": "RV-05",
        "text": "A CPA engagement or authorization document may be recorded as a company record: the signed document as a registered Inbox source, a reference and its history (each change a new version). It has no effect on permissions, approvals or any operation (OD-052, OD-070)."},
    "SET-014": {"od": "OD-070", "rv": "RV-05",
        "text": "CPA authorization document preparation: from a template and the company and CPA profiles, TaxFinanceAI prepares a draft authorization document for the client to sign outside the system. The signed electronic copy is placed in the Inbox and recorded under SET-013 as a record only; generation and recording grant no permission and start no approval workflow (OD-052, OD-070)."},
    "GATE-006": {"od": "OD-070", "rv": "RV-05",
        "text": "Every confirmation is the single user's, recorded with user, time, object version and hash; no capacity distinction (Owner versus CPA) is recorded or displayed; the Owner Gate applies to every consequential proposal; a recorded CPA authorization (SET-013) is never consulted (OD-052, OD-070)."},
    "CLS-003": {"od": "OD-066", "rv": "RV-13",
        "text": "One action (\"Prepare CPA package\") for a company and fiscal year produces a ZIP and a Drive folder copy containing: trial balance (XLSX and CSV, with GIFI codes where mapped); general ledger detail by account (XLSX and CSV); adjusting entries: TaxFinanceAI-proposed entries and the CPA's recorded entries (XLSX journal: date, account, debit, credit, memo, reference; PDF summary); bank and card reconciliations per account and period (XLSX and PDF); all source documents byte-identical, organized by category, with an index (file name, SHA-256, period, account); the traceability note for every figure (XLSX \"Trace\" sheet and PDF); the exception and coverage reports; a manifest with the SHA-256 of every file and the snapshot versions used. Nothing is labelled final while exceptions are open. Components of later releases (fixed assets and CCA, tax schedules, T2 draft) are listed as \"not yet available\" until delivered. Formats XLSX, CSV and PDF unless the CPA names a specific tool (D-11).",
        "criterion": "Pass: (1) a synthetic company-year package contains every component or the reason it is absent; all manifest hashes verify; every source document hash equals its Drive original; (2) trial balance debits equal credits and equal the ledger snapshot; GL detail sums to the trial balance per account; each adjusting entry balances; (3) every numeric cell in the trial balance, adjusting entries and reconciliations has a trace row; removing one trace makes generation fail; (4) the package is produced from the PWA with no AI connected; a rerun on unchanged inputs gives identical file hashes (manifest timestamp kept outside the hashed files); (5) files open in Excel and LibreOffice without repair prompts. Scenario AT-073.",
        "type": "SPECIFIC"},
    "PLN-003": {"od": "OD-064", "rv": "RV-13", "scope": "REDUCED", "successors": "PLN-008",
        "text": "Evaluate appropriate corporate investment and tax scenarios within declared legal/tax coverage and personal-impact limitations. The salary/dividend mix is PLN-008 (R2, OD-064)."},
    "TAX-012": {"od": "OD-065", "rv": "RV-13", "scope": "REDUCED", "successors": "TAX-026;TAX-027;TAX-028",
        "text": "Track CRA assessments, instalment amounts paid, returns filed by the CPA (as reference) and authorizations, including next-year corporate tax (TAX-021) and GST/HST (TAX-022) instalment amount schedules. Deadline dates, reminders and Todoist tasks are TAX-026 to TAX-028 (R1b, OD-065)."},
    "SHL-001": {"od": "OD-069", "rv": "RV-13"},
    "SHL-002": {"od": "OD-069", "rv": "RV-13"},
    "SHL-003": {"od": "OD-069", "rv": "RV-13"},
    "SHL-004": {"od": "OD-069", "rv": "RV-13"},
    "GATE-001": {"od": "OD-058"},
    "SET-012.D": {"od": "OD-070", "scope": "REMOVED",
        "text": "Removed from product scope by OD-070 (OR-13): no second user and no Company User role. Kept as a row for traceability.",
        "criterion": "Not applicable (removed from scope). Covered by the negative test of SET-012: no tool, web operation or command creates a second user.",
        "type": "SPECIFIC"},
}

# ---------------------------------------------------------------------------
# New register rows (TFAI-RB-02 section 4).
# ---------------------------------------------------------------------------
NEW_ROWS = [
    {"id": "CORE-016", "family": "CORE", "cap": "C01", "od": "OD-058", "rv": "RV-13", "release": "R1a",
     "text": "No tool, web operation or scheduled job files a return or form with CRA or any government service, posts to the external ledger, or initiates a payment.",
     "gap": "R0 has no such tool (prohibition holds); no automated guard test exists.",
     "dep": "Depends on the tool catalogue and the Worker routes; risk: a later tool or integration adds an external action unnoticed."},
    {"id": "INT-017", "family": "INT", "cap": "C03", "od": "OD-059", "rv": "RV-11", "release": "R1a",
     "text": "EML container: the MIME structure is parsed; the body (HTML rendered to PDF for evidence, text extracted) and each attachment are registered as member sources linked to the message (INT-007); remote content in the HTML is never fetched; an unsupported attachment type becomes a named extraction exception.",
     "gap": "Full requirement (R0 refuses email files).",
     "dep": "Depends on INT-007 container linkage and the K4 agent; risk: hostile HTML or attachments, mitigated by no remote fetch and container guards."},
    {"id": "INT-018", "family": "INT", "cap": "C03", "od": "OD-059", "rv": "RV-12", "release": "R1a",
     "text": "Google-native files are exported (Docs to DOCX and PDF; Sheets to XLSX) and the export bytes are hashed and recorded as a derived stream of the Drive file revision.",
     "gap": "Full requirement.",
     "dep": "Depends on the Drive export API used by the K4 agent; risk: export output changes between Google versions, mitigated by hashing each export per revision."},
    {"id": "NFR-021", "family": "NFR", "cap": "C23", "od": "OD-067", "rv": "RV-16", "release": "R1a",
     "text": "Every figure on every report and working paper carries a trace to (a) its source records (extraction values, ledger snapshot rows, statement lines), (b) the computation (formula ID and version) and (c) the rule or rate used (rule-pack ID, version, source URL, retrieval date) where one applies. The trace is stored in K3, shown by drill-down in the PWA, as a \"Trace\" sheet in XLSX and as footnote references in PDF. An output with an untraced figure is not produced (E-TRACE-MISSING).",
     "gap": "Full requirement (R0 workpaper lines link sources, not figures).",
     "dep": "Depends on FU-15 dependency edges and DOC-005; risk: trace volume, measured in WP-03."},
    {"id": "OPS-013", "family": "OPS", "cap": "C23", "od": "OD-060", "rv": "RV-18", "release": "R1a",
     "text": "A Daily Log is kept as a Google Doc in the Owner's Google Drive, never in the repository. Each dated entry records operating events, current status, open items, unfinished work and planned items. Every AI work session on TaxFinanceAI (development or operation, Claude or ChatGPT) reads it at the start and appends an entry at the end. The repository holds only the rule and an empty template.",
     "gap": "Process requirement; Daily Log created 2026-12-16 (D-10).",
     "dep": "Depends on the AI hosts' Google Drive connectors; risk: a session that cannot reach Drive, handled by recording the gap in the next entry."},
    {"id": "OPS-014", "family": "OPS", "cap": "C23", "od": "OD-062", "rv": "RV-08", "release": "R1a",
     "text": "Instance documents (documents that belong to an installation or company and change in operation: Daily Log, company profile rendition, AI instruction file, instance notes) are Google Docs in the Owner's Drive. The product imports a Doc as a versioned input (Drive revision id and SHA-256 of the exported text) and validates its structure; material changes to the AI instruction Doc need the user's confirmation (FU-12 rule kept). Company settings are entered in PWA forms with K3 authoritative and a generated Google Doc rendition (D-05); the YAML settings and instruction files of FD-S3 are retired. Governance documents that do not change in operation (BRS, FSD, architecture, runbook, instructions, README_DOCS) stay Markdown in Git. CPA deliverables use CPA formats (OR-09).",
     "gap": "Full requirement (FD-S3 rev 0.6 used YAML files).",
     "dep": "Depends on INT-018 export and FU-4 versioning; risk: free-form Doc edits that do not parse, handled by structure validation and a targeted confirmation."},
    {"id": "OPS-015", "family": "OPS", "cap": "C23", "od": "OD-068", "rv": "RV-17", "release": "R1a",
     "text": "Owner reset of one company (D-06). Only the single user, with a sign-in no older than five minutes, can issue it. Steps: full backup of the company to the Owner's Drive (BDR set format; reuses the R0 full_export); verification that the backup is complete and readable (manifest row counts and file hashes; every file decrypted and parsed; counts and checksums equal the live data); a preview of what will be cleared (counts per record class; Drive originals are never deleted); a second explicit confirmation (typing the company legal name), bound to the backup ID and the preview hash and valid 15 minutes; execution in one transaction; an append-only reset log that survives the reset (time, scope, user, backup location, manifest hash, counts cleared), also appended to the Daily Log. Reset of a whole installation is done only by runbook with a separate Owner authorization (D-06).",
     "gap": "Full requirement.",
     "dep": "Depends on FU-7/FU-8 backup and verification and R0 full_export; risk: data loss if verification is weak, mitigated by restore-equivalence checks before clearing."},
    {"id": "OPS-016", "family": "OPS", "cap": "C23", "od": "OD-068", "rv": "RV-17", "release": "R1a",
     "text": "A fresh start can also be a new empty company. Archiving a company (read-only, hidden from the selector unless shown) or deleting it happens only by Owner command, with the same backup-first, verify, preview and second-confirmation rule as OPS-015. Deleting an installation's Neon project or Worker is a production change done by runbook with the Owner's authorization.",
     "gap": "Full requirement (R0 company_offboard and company_release are reused).",
     "dep": "Depends on OPS-015 and R0 offboarding; risk: accidental archive, mitigated by second confirmation and reversibility of archive."},
    {"id": "PLN-008", "family": "PLN", "cap": "C18", "od": "OD-064", "rv": "RV-14", "release": "R2",
     "text": "For a company and fiscal year, using actual profit before owner compensation from the latest accepted ledger snapshot (as-of date shown; an optional user forecast for the remaining months is labelled ESTIMATE), compare salary/dividend mixes over a grid that includes the YMPE, the second earnings ceiling and the small-business limit breakpoints. For each mix compute: corporate tax (federal and Ontario, small business deduction, salary and employer CPP deductible), employer CPP and CPP2, employee CPP and CPP2, personal tax on the salary and on the dividends (gross-up and dividend tax credit; federal and Ontario), and the total burden. Recommend the mix with the lowest total burden; show a second ranking without CPP for information (D-08). Personal tax is estimated only on the compensation amounts plus one declared other-income figure, never as a T1 return (D-08). Every figure shows its calculation and the CRA rule or rate with source URL and retrieval date. Advisory only, marked for CPA review; creates no proposal or payment.",
     "gap": "Full requirement (salary/dividend part taken from PLN-003).",
     "dep": "Depends on PLN-009 rate packs, LED snapshots and NFR-021; risk: result read as advice to execute, mitigated by advisory labelling and CPA review.",
     "criterion": "Pass: (1) golden cases: a synthetic company with FYE 2026-12-31 and three mixes (all salary, all dividend, one mix) computed by hand from the cited rate pack and checked by the CPA or the independent reviewer; the optimizer matches each figure within $1; (2) every figure has a trace (input record or rate ID with URL and retrieval date); a figure without trace stops the output; (3) a year without a verified pack returns BLOCKED with the reason and no figures; (4) the output is labelled advisory; no proposal, task or payment is created; assumptions and exclusions are listed; (5) changing one rate in the pack changes the affected figures and the pack version shown. Scenario AT-071."},
    {"id": "PLN-009", "family": "PLN", "cap": "C18", "od": "OD-064", "rv": "RV-14", "release": "R2",
     "text": "Rate packs are effective-dated and versioned; each value carries its source URL and retrieval date; values that change within a fiscal year are prorated by days. A year without a verified pack is BLOCKED (UNVERIFIED_FOR_YEAR) and shows no numbers.",
     "gap": "Full requirement.",
     "dep": "Depends on primary CRA sources read at pack creation; risk: stale or wrong rate, mitigated by source URL, retrieval date and BLOCKED years.",
     "criterion": "Pass: a pack for 2026 with the Ontario small-business rate changing on 2026-07-01 prorates by days for a fiscal year spanning that date (hand-computed check); every value shows URL and retrieval date; a request for a year with no verified pack returns UNVERIFIED_FOR_YEAR and no numbers; a new pack version leaves results of the old version unchanged and marks them superseded. Scenario AT-071."},
    {"id": "SET-015", "family": "SET", "cap": "C01", "od": "OD-070", "rv": "RV-05", "release": "R1b",
     "text": "Company selector for at least 100 companies: search by name, business number or short code; recent list; archived companies hidden unless shown; switch completes within one second with 100 companies; every response carries its company ID and the view drops mismatched responses (FU-11).",
     "gap": "Full requirement (R0 web page has no company selector).",
     "dep": "Depends on FU-11 company switch and R0 RLS; risk: data of one company shown under another, mitigated by response company check."},
    {"id": "SHL-011", "family": "SHL", "cap": "C15", "od": "OD-069", "rv": "RV-13", "release": "R2",
     "text": "For each designated shareholder loan account, track the running balance per shareholder from Wave data (LED-010); identify each amount owed to the company with its date; compute for each the repayment deadline under ITA 15(2.6) (one year after the end of the company's tax year in which the loan was made [TO VERIFY]); warn in the worklist, as a Todoist task (TAX-028 mechanism) and in the Daily Log at configurable lead times (default 90, 30 and 7 days) while a balance owed remains; at the deadline raise an exception for CPA review; flag a repayment followed by a similar new advance within a configurable window as a possible series of loans and repayments. Advisory only; the CPA decides.",
     "gap": "Full requirement.",
     "dep": "Depends on LED-010, SHL-001...SHL-004 and TAX-028; risk: legal rule misread; ITA 15(2.6) and Folio S3-F1-C1 not read from the primary source yet (TO VERIFY before coding).",
     "criterion": "Pass: (1) synthetic GL detail with advances on 2026-03-15 ($10,000) and 2026-09-01 ($5,000), FYE December 31, and a repayment on 2027-06-30 ($8,000): deadlines and remaining balances equal a hand-computed table reviewed by the CPA; warnings appear at 90, 30 and 7 days before the deadline while a balance remains; (2) a repayment on 2027-12-20 ($7,000) followed by an advance on 2028-01-05 ($7,000) raises the series flag; (3) each warning shows loan date, amount, deadline, computation and source citation; (4) a credit balance (company owes the shareholder) raises no warning. Scenario AT-077."},
    {"id": "LED-010", "family": "LED", "cap": "C06", "od": "OD-069", "rv": "RV-20", "release": "R1b",
     "text": "Ledger snapshot kind GL_DETAIL: account-level transaction detail imported from the Wave report export for designated accounts; Wave API read stays CONDITIONAL until its capability is verified.",
     "gap": "Full requirement.",
     "dep": "Depends on the Wave report export format; risk: format change, mitigated by a registered column mapping and import validation.",
     "deferred": "Wave API read: CONDITIONAL until its capability and terms are verified"},
    {"id": "TAX-026", "family": "TAX", "cap": "C16", "od": "OD-065", "rv": "RV-13", "release": "R1b",
     "text": "From the company's fiscal year-end and tax registration facts (CCPC status, small business deduction claimed, association, prior-year taxable income against the business limit, instalment basis, GST/HST registration and reporting period, annual-filer instalments, payroll account, dividends or interest paid), generate dated deadlines for the next 15 months: T2 filing, T2 balance due, corporate instalments, GST/HST returns and payments, GST/HST instalments, T4 and T5 filing. Each deadline carries its rule ID and version, the CRA source URL and retrieval date, and a computation note. A due date is never moved later; the next-business-day rule is shown as a note only.",
     "gap": "Full requirement (deadline part taken from TAX-012).",
     "dep": "Depends on fiscal periods (FU-5) and settings; risk: wrong rule; instalment thresholds and the month-end T2 rule are TO VERIFY before coding."},
    {"id": "TAX-027", "family": "TAX", "cap": "C16", "od": "OD-065", "rv": "RV-13", "release": "R1b",
     "text": "Deadline rules are a versioned rule pack. A new version regenerates only the affected deadlines and records the old and new dates with the reason.",
     "gap": "Full requirement.",
     "dep": "Depends on TAX-026; risk: silent date change, mitigated by recorded old and new dates."},
    {"id": "TAX-028", "family": "TAX", "cap": "C16", "od": "OD-065", "rv": "RV-13", "release": "R1b",
     "text": "Each applicable deadline is a Todoist task with a stable key (TFAI-DL-<id>) in its description; the Worker sync (D-09: Owner-provided token, daily, one Todoist project with one section per company) creates missing tasks, updates changed ones with a comment showing the old and new date and source, closes no-longer-applicable ones with a comment (never deletes), reads completion back as DONE, and never duplicates. A Todoist failure is shown as SYNC_FAILED and does not affect the deadlines in K3.",
     "gap": "Full requirement.",
     "dep": "Depends on the Todoist REST API and one stored Owner token; risk: duplicate or lost tasks, mitigated by the stable key and idempotent sync."},
    {"id": "UI-017", "family": "UI", "cap": "C22", "od": "OD-061", "rv": "RV-09", "release": "R1b",
     "text": "Every input field has exactly one rule in the field rule table (data type and business meaning). The PWA blocks invalid input as it is typed (input filtering on beforeinput, paste filtering with a message, safe with IME composition), validates on change, and the K3 function enforces the same rule and rejects with a field-level error code. The rule table is one machine-readable file read by both tiers (docs/design/TFAI_PWA_Field_Rule_Table.csv).",
     "gap": "Full requirement."},
    {"id": "UI-018", "family": "UI", "cap": "C22", "od": "OD-061", "rv": "RV-09", "release": "R1b",
     "text": "Each field has a label, a one-line hint and an error message of at most 120 characters that names the rule and the correction.",
     "gap": "Full requirement."},
    {"id": "YIN-011", "family": "YIN", "cap": "C04", "od": "OD-068", "rv": "RV-17", "release": "R2",
     "text": "Yearly intake of a prior filed year (records plus the CPA-prepared T2) is run as an acceptance run: the system computes its own figures and reports every difference against the filed return line by line (GIFI code or T2 line, filed value, computed value, difference, explanation status); no difference is hidden; differences of $1 or less from rounding are labelled ROUNDING, not dropped. The filed T2 stays reference (TAX-025).",
     "gap": "Full requirement.",
     "dep": "Depends on FU-16, TAX-025 and the CPA package; risk: comparison read as a filing check, mitigated by labelling as acceptance evidence.",
     "criterion": "Pass: a prior-year run on a synthetic filed T2 (GIFI Schedules 100 and 125) with three intentionally different lines lists exactly those three with filed value, computed value and difference; all other lines are MATCH; a $0.60 difference is labelled ROUNDING; the report is included in the CPA package (CLS-003). R4: the same on the full T2 draft. Scenario AT-076."},
]
for _r in NEW_ROWS:
    _r.setdefault("dep", "")
    _r.setdefault("deferred", "")

# Scenario references added per row (new AT-065...AT-078, see SCENARIOS_NEW).
ROW_SCENARIOS = {
    "CORE-003": "AT-065", "CORE-016": "AT-065",
    "INT-001": "AT-066", "INT-015": "AT-066", "INT-017": "AT-066", "INT-018": "AT-066", "BNK-003": "AT-066",
    "OPS-013": "AT-067",
    "UI-014": "AT-068", "UI-017": "AT-068", "UI-018": "AT-068",
    "OPS-014": "AT-069",
    "UI-016": "AT-070",
    "PLN-008": "AT-071", "PLN-009": "AT-071",
    "TAX-026": "AT-072", "TAX-027": "AT-072", "TAX-028": "AT-072",
    "CLS-003": "AT-073",
    "NFR-021": "AT-074", "DOC-005": "AT-074",
    "NFR-013": "AT-075", "OPS-015": "AT-075", "OPS-016": "AT-075",
    "YIN-011": "AT-076",
    "SHL-011": "AT-077", "LED-010": "AT-077",
    "SET-001": "AT-078", "SET-002": "AT-078", "SET-012": "AT-078", "SET-013": "AT-078", "SET-015": "AT-078", "GATE-006": "AT-078",
}

# ---------------------------------------------------------------------------
# FSD 1.0 Part D: specific acceptance criteria.
# Rows not listed keep their register rev 0.9 criterion (already SPECIFIC).
# source: NEW = written for FSD 1.0 (RV-04); OR = TFAI-RB-02 section 4; OR+ = register
# criterion kept and the OR criterion added.
# ---------------------------------------------------------------------------
CRITERIA = {
 # --- the 62 R1 rows whose criterion was an outcome restatement (RV-04) ---
 "CORE-006": ("NEW", "FU-21", "Fixture: one company with an EXTRACTED statement line, a CONFIRMED value, a user-entered ESTIMATE, a DRAFT and an APPROVED proposal and a correction VERIFIED_IN_LEDGER. Pass: each object returns its state from the defined state set through its tool and its PWA view; the PWA shows each state as a text label and an icon; every report that uses the ESTIMATE value labels it ESTIMATE. Negative: an output generator that drops the state of an ESTIMATE value fails its output test."),
 "CORE-009": ("NEW", "FU-15; FU-21", "Fixture: an OCR amount with host-reported confidence below the configured threshold and one line classified UNRESOLVED. Pass: both appear in the worklist with confidence and reason; a correction creates a new value version with reason; the dependent proposal is refused at approval (E-VALUE-UNCONFIRMED) until the value is confirmed; a HIGH uncertainty exception blocks only the outputs that depend on that value, while other outputs complete. Negative: final export of a dependent report while the exception is open returns E-DEP-BLOCKED."),
 "SET-001": ("NEW", "FU-35", "Pass: a fresh installation provisioned with one user creates three synthetic companies through company_create and the user works in all three; the installation guide describes only the single-user installation. Negative: no tool, web operation or command creates a second user (tfai_provision_user refuses a second user; member_invite returns E-TOOL-UNKNOWN)."),
 "SET-004": ("NEW", "FU-4; FU-28", "Fixture: the company settings form. Pass: legal name, business number, jurisdiction, fiscal year history (including filed years), CRA program accounts (last four digits only, OD-054), designated ledger and its chart-of-accounts snapshot reference and the first Yearly-Intake fiscal year are each stored as a settings version under their field rule IDs; a field left blank and marked unresolved is listed as UNRESOLVED in the profile view and the worklist; the generated Google Doc rendition shows the same values. Negative: a business number with eight digits is refused as typed (PWA) and by K3 with the rule's error code."),
 "SET-005": ("NEW", "FU-4", "Pass: a value typed in the form is ENTERED; matching it to a confirmed extracted value of a registered source sets SOURCE_VERIFIED; the user's confirmation sets USER_CONFIRMED (Review-08 Owner_Approved; one user, OD-070); a match to a CPA-prepared document (CPA-final statements, filed return) sets CPA_CONFIRMED with the document reference. Negative: a computation that needs a confirmed setting refuses an ENTERED-only value with E-SETTING-UNCONFIRMED naming the field."),
 "SET-006": ("NEW", "FU-4; FU-15", "Fixture: a company with an APPROVED proposal and a workpaper in fiscal 2026 and a FINALIZED fiscal 2025. Action: change the fiscal year end for 2027 and change one significant account mapping. Pass: before confirmation the impact list names every affected period, report, workpaper and proposal with its state; after confirmation the affected consumers are STALE, the approved proposal is APPROVED_STALE with a correction draft, and fiscal 2025 records are unchanged. Negative: a change that would alter the FINALIZED 2025 period is refused with E-PERIOD-FINALIZED."),
 "SET-008": ("NEW", "FU-4; FU-28", "Pass (R1a): company sources (accounts with statement frequency), Skill activation and report choices are editable in the PWA Settings view and through tools; each change is a settings version; a material change (FU-4 materiality list) takes effect only after the user's confirmation; no AI cost setting is offered because no paid AI service is used. Negative: a material change submitted without confirmation stays PENDING_CONFIRMATION and is not used by new computations. Schedules: R6."),
 "SET-011": ("NEW", "FU-16", "Fixture: prior-year CPA-final balance sheet (confirmed values) cash 10,000.00, receivables 2,500.00, shareholder loan 1,200.00 credit; opening trial-balance snapshot cash 10,000.00, receivables 2,450.00, no shareholder loan row. Pass: cash AGREED; receivables DIFFERENCE 50.00 with a HIGH exception; shareholder loan UNVERIFIED; each row shows both sources; periods before the baseline date appear in the coverage report as before-baseline with backfill required or incompleteness disclosed. Negative: the year cannot move to RECONCILED while a DIFFERENCE is unexplained."),
 "SRC-007": ("NEW", "FU-1; FU-2", "Pass (R1): a file the user uploads to the company's Drive Inbox is registered with its receipt after an intake request from the PWA or from an AI chat, with no command-line step; an EML file saved to the Inbox is handled as INT-017. Negative: a file under another company's Inbox root is not registered for this company (E-AGENT-COMPANY). Mailbox connector retrieval: R3."),
 "INT-002": ("NEW", "FU-3", "Fixture: the same synthetic statement as CSV, XLSX, a DOCX table, a text PDF, a scanned PDF and a JPG. Pass: CSV, XLSX, DOCX and text PDF give extraction records with method PARSER and the parser name and version; the scanned PDF and the JPG give method OCR or AI with the host and model label; after confirmation of the OCR/AI values all six give identical lines and balances; the balance check runs in K3 (BNK-003). Negative: a PARSER record whose input bytes differ from the receipt is refused (E-PARSER-BYTES); an unconfirmed OCR value cannot feed a proposal (E-VALUE-UNCONFIRMED)."),
 "INT-003": ("NEW", "FU-3", "Fixture: a synthetic supplier invoice PDF and a bank statement PDF with a known field table. Pass: the extraction records hold document type, dates, institution or supplier, entity, account (last four digits), business period, tax period, amounts, currency, tax identifiers and line items, each with a locator (page and region, or cell); payment status only when the document states it; absent fields are NOT_PRESENT, never guessed. Negative: a full account number in the document is stored as its last four digits only (NFR-020 scan)."),
 "INT-004": ("NEW", "FU-3", "Fixture: a bank statement saved as receipt_march.pdf in a folder named Receipts. Pass: the classification record gives kind BANK_STATEMENT with the content evidence used (institution header, statement period, balances); file name and folder are recorded as hints only. Negative: a file whose content cannot be classified is UNCLASSIFIED with an extraction exception, whatever its folder."),
 "INT-005": ("NEW", "FU-3", "Pass: raw descriptions are stored as read, except masking of digit runs of 8 or more (NFR-020); the original currency and amount stay next to any CAD figure; a source date-time with an offset keeps it (fixture: a card line at 23:30 -05:00 on a month end stays in its source date). Negative: an output showing a CAD figure for a USD line without the original amount fails its output test."),
 "INT-006": ("NEW", "FU-3", "Pass: a text-less PDF and a JPG enter the OCR/AI path (method OCR or AI) or, with no AI host connected, stay EXTRACTION_PENDING with a worklist item; an EML attachment of an unsupported type becomes a named exception (INT-017). Negative: the coverage report counts a file as processed only when it has an extraction record with at least one value or an explicit exception."),
 "INT-007": ("NEW", "FU-3", "Fixture: a ZIP with two PDFs and one XLSX, a nested ZIP, and one ZIP over each guard (member count, total size, depth, a member path containing ../). Pass: each member is registered as its own source with container linkage (container id, member path, member SHA-256) and is extracted independently; the nested ZIP is expanded to the configured depth. Negative: each guard violation returns E-CONTAINER-LIMIT and registers no member."),
 "DOC-005": ("NEW", "FU-3; FU-32", "Pass: for 20 sampled figures of a synthetic report, one query returns the chain to the Drive file revision and SHA-256, including the link source -> extraction record -> extracted value -> statement line (the R0 gap where a bridge CSV was linked by name only is closed). Negative: removing one extraction-record link makes the report generator stop with E-TRACE-MISSING. Scenario AT-074."),
 "DOC-006": ("NEW", "FU-3", "Pass: each extraction record stores method (PARSER, OCR, AI), method version (parser version, or host and model label), validation results with limitations (for example page 3 unreadable), processor (agent id or host connection), timestamps and review status; an OCR/AI value carries the host-reported confidence or NULL with the reason. Negative: an extraction record submitted without method or method version is refused."),
 "BNK-002": ("NEW", "FU-17", "Fixture: statements from three synthetic institutions as CSV, text PDF and scanned PDF. Pass: each statement record keeps period start and end, opening balance, every line with sign and description, and closing balance, equal to the fixture's expected table. Negative: a statement without a closing balance is held INCOMPLETE_STATEMENT and cannot be reconciled."),
 "BNK-004": ("NEW", "FU-17", "Fixture: account A monthly, account B quarterly, card C as issued; A missing March; B with overlapping periods; A's January uploaded again with a different hash; one identical duplicate file. Pass: A March MISSING; B E-STATEMENT-OVERLAP; A January E-STATEMENT-CHANGED with both versions kept; the duplicate ALREADY_REGISTERED once; B is not reported missing inside its quarter; an opening that differs from the previous closing gives CONTINUITY_GAP (BNK-003). Negative: none of these clears without the user's recorded disposition."),
 "BNK-005": ("NEW", "FU-17", "Fixture: one line of each class (operating expense, revenue receipt, card settlement, transfer, loan principal, capital expenditure, investment purchase, tax instalment, uncertain). Pass: each line is classified to the matching event kind with the rule ID or the confirmation that set it; the uncertain line stays UNRESOLVED in the worklist. Negative: a line with no rule match and no confirmation is never given a class other than UNRESOLVED."),
 "BNK-006": ("NEW", "FU-17", "Pass: the AT-058 fixture yields MATCHED_EXACT, MATCHED_REFERENCE, MATCHED_SPLIT (one deposit equal to three invoices), MATCHED_TRANSFER and MATCHED_TOLERANCE (a 2.50 bank fee within the configured tolerance, reason class recorded), each with its difference stored. Negative: a difference above the materiality threshold is never matched by tolerance; with the default CAD tolerance of 0, a 0.01 difference is not matched."),
 "BNK-008": ("NEW", "FU-17; FU-18", "Pass: each bank line of the fixture month is compared with the mapped ledger account rows of the newest snapshot (as-of shown) and with the invoice, bill and payroll evidence it references; the result class and evidence are stored per line. Negative: a ledger row already matched cannot be matched to a second bank line."),
 "BNK-009": ("NEW", "FU-17", "Pass: the reconciliation report lists BANK_ONLY, LEDGER_ONLY, TIMING_DIFFERENCE and classification exceptions with amounts and dates; a rerun keeps them unchanged. Negative: an unmatched item leaves the list only by a match, a recorded disposition with reason, or a ledger correction VERIFIED_IN_LEDGER."),
 "BNK-010": ("NEW", "FU-17", "Pass: reconciliation_report per company, account and month shows statement closing, ledger balance at the same date with the snapshot as-of, counts and amounts per result class and the unexplained difference; state COMPLETE only when the unexplained difference is 0.00 and every item is classed, otherwise INCOMPLETE. Negative: a report on a STALE reconciliation is labelled STALE and cannot be exported as final."),
 "BNK-011": ("NEW", "FU-17", "Pass: a reclassification creates a new event version with reason, user and time; the previous version stays readable; dependent results become STALE. Negative: no tool or web operation changes a classification without a reason; such a call is refused."),
 "BNK-013": ("NEW", "FU-17", "Fixture: a USD card line 100.00 with CAD settlement 137.12 on the card statement; a USD line without settlement evidence; a confirmed rate rule (source and date) in settings. Pass: the first line uses 137.12 from evidence; the second uses the rule rate and is marked FX_RATE_APPLIED with source and date; exchange differences appear in a separate FX section. Negative: without a confirmed rate rule the second line raises FX_UNSUPPORTED and the reconciliation cannot be COMPLETE."),
 "LED-002": ("NEW", "FU-18", "Pass: the user imports GL detail, trial balance, AR aging, AP aging and chart-of-accounts exports for a company; each snapshot shows kind, as-of, coverage and age; the status view warns when the newest snapshot is older than the configured age (default 31 days) or when a year-end snapshot is missing after year end. Negative: importing an older as-of for the same period never replaces the newer one as current; both are kept."),
 "LED-003": ("NEW", "FU-16; FU-18", "Pass: with the SET-011 fixture, the opening trial balance is compared with the prior CPA-final balance sheet per account (AGREED, DIFFERENCE, UNVERIFIED); each DIFFERENCE raises a HIGH exception at the top of the worklist. Negative: FINALIZED for the year is refused while a DIFFERENCE is open."),
 "LED-005": ("NEW", "FU-18", "Fixture: snapshot 1, then snapshot 2 containing one requested correction (memo token) and one unrequested edit. Pass: ledger_compare marks the requested change VERIFIED_IN_LEDGER and the other UNEXPECTED_LEDGER_CHANGE (MEDIUM); accepting it records a fact without a duplicate row; importing snapshot 2 again creates no new difference. Negative: no TaxFinanceAI record is overwritten by the unexpected change."),
 "LED-006": ("NEW", "FU-18", "Pass: every ledger-dependent figure in the PWA and in every export shows the snapshot as-of, age in days and coverage; readback results name the snapshot used. Negative: an output that omits the as-of of a ledger figure fails with E-TRACE-MISSING (NFR-021)."),
 "CLS-001": ("NEW", "FU-16", "Pass (R1b): for a synthetic month and year, the close checklist lists source coverage, each bank and card reconciliation state, AR/AP aging snapshots, opening baseline state, CPA adjustment state and open HIGH/CRITICAL exceptions, each linked to its evidence; a year-status transition is refused while an item is unsatisfied. Negative: moving to RECONCILED with one account INCOMPLETE is refused naming that account. Later releases add their items."),
 "AP-001": ("NEW", "FU-19", "Pass: synthetic bill and receipt PDFs produce supplier-document records with supplier, number, issue and due dates, lines, GST/HST amounts, total, currency, payer and payment status (UNPAID, PAID, UNKNOWN), each with a locator; OCR values need confirmation. Negative: a total that differs from lines plus taxes raises an exception and the record cannot feed a proposal."),
 "AP-002": ("NEW", "FU-19", "Pass: each AT-060 duplicate case (same supplier and number; same supplier, amount and date within 3 days; same SHA-256), checked against bills, expenses, bank and card lines, assets and reimbursements, raises SUSPECTED_DUPLICATE and creates no proposal. Negative: a different supplier with the same amount and date is not flagged."),
 "AP-003": ("NEW", "FU-19", "Pass: fixture documents are classified into each of the nine classes; the payer follows the payment evidence (a company card line gives the company; no company payment and an owner-paid receipt gives OWNER_PAID_REIMBURSEMENT). Negative: a document with no payment evidence and no owner-paid marking stays UNRESOLVED."),
 "AP-006": ("NEW", "FU-19", "Pass: a classified document produces a proposal with mapped accounts, tax codes and amounts, source link and open exceptions; the Owner Gate shows all of them; posting instructions are produced for the user to enter in the ledger; nothing is posted (CORE-016). Negative: an unmapped account returns E-ACCOUNT-UNMAPPED."),
 "TAX-002": ("NEW", "FU-5; FU-20", "Pass: fiscal periods, including a short first year and a changed year end, are recorded with start, end and reason; reports group by these periods; a June 2026 statement in a folder named 2025 is attributed by its statement period. Negative: overlapping fiscal periods are refused (exclusion constraint)."),
 "TAX-003": ("NEW", "FU-20", "Pass: a filed T2, its notice of assessment, a reassessment and the CPA-final statements are registered sources linked return -> assessment -> reassessment, CPA-final statements -> opening baseline, carryforwards -> next-year reference; originals never change. Negative: editing a filed value is refused with E-PERIOD-FINALIZED; a later difference raises POST_FINALIZATION_CHANGE."),
 "PAY-010": ("NEW", "FU-19; FU-20", "Pass: payments to individuals described as payroll, salary, contractor or similar, with no payroll register entry, are flagged UNRESOLVED_REMUNERATION and listed as blocking in any slip-related output. Negative: a classification of such a payment needs the user's confirmation with reason; until then no slip summary is final."),
 "AI-001": ("NEW", "FU-22", "Pass: a Claude session and a ChatGPT session each run a synthetic intake through tools only and read all state back from the database, with no chat history needed. Negative: a tool call carrying another company's ID, or text asking to skip the Owner Gate, is refused and changes nothing."),
 "AI-010": ("NEW", "FU-6; FU-22", "Pass: task_get for a half-done task returns company, period, source IDs with SHA-256, assumptions, review state, approval status, open issues and target purpose; a second host finishes the task using only that record. Negative: a checkpoint missing a required field is refused."),
 "AI-014": ("NEW", "FU-6; FU-22", "Pass: host B resumes from the checkpoint; values marked unconfirmed in it are revalidated (dependency check) before use; a source changed since the checkpoint forces revalidation (E-TASK-STALE). Negative: host B cannot use an intermediate value whose producer is STALE."),
 "AI-019": ("NEW", "FU-11", "Pass: with both AI hosts disconnected (MCP endpoint disabled for the test), the PWA shows records, pending approvals, reports and the worklist and completes every UI-012 operation; AI-dependent steps (OCR extraction) show \"AI not connected\". Negative: no stored record changes because of the outage."),
 "SKL-001": ("NEW", "FU-22", "Pass: each R1 Skill package contains identity and version, purpose, input and output schemas, an instructions document usable by both hosts, the K3 validators it uses, permissions, dependencies, evidence, exception states, tests and its activation record; a release check fails on any missing field. Negative: a Skill without a passing test record cannot be activated."),
 "SKL-005": ("NEW", "FU-22", "Pass: each Skill execution stores Skill version, configuration, source snapshot references, completion status, exception references and the host-reported cost or \"not reported\"; no reviewer policy applies (one user, OD-070). Negative: an execution record without a Skill version is refused."),
 "SKL-008": ("NEW", "FU-22", "Pass: the statement Skill run on the same statement as CSV, text PDF and scanned PDF returns outputs that validate against one output schema and are equal after confirmation. Negative: an output that does not validate is refused."),
 "SKL-009": ("NEW", "FU-15", "Pass: replacing an upstream value marks downstream results STALE, a rejected producer marks them BLOCKED and unrelated results stay CURRENT (AT-056). Negative: inserting a consumer row without dependency edges is refused."),
 "EXC-001": ("NEW", "FU-21", "Pass: K3 checks raise exceptions for statement balance (BNK-003), line items against document total, currency arithmetic, reconciliation difference, coverage gap, duplicate, and a tax-rule parameter outside its rule-pack range; each check has a fixture that triggers it and one that passes. Negative: no check result depends on the AI host."),
 "EXC-002": ("NEW", "FU-21", "Pass: exceptions carry INFO, LOW, MEDIUM, HIGH or CRITICAL; the user can raise business thresholds above the fixed floors. Negative: lowering a floor-protected exception (balance failure, receipt conflict, cross-company reference: at least HIGH) is refused."),
 "EXC-003": ("NEW", "FU-21", "Pass: a period with only LOW or MEDIUM open exceptions can complete as COMPLETED_WITH_EXCEPTIONS with the list printed on the output; one HIGH exception blocks only its dependents (AT-061). Negative: final export of an output with a HIGH exception in its dependencies returns E-DEP-BLOCKED."),
 "EXC-004": ("NEW", "FU-15; FU-21", "Pass: every calculation and report lists, by one query, the snapshot IDs, fact IDs, exception IDs and rule-pack versions it used (FU-15 edges). Negative: a calculation stored without its edges is refused."),
 "EXC-005": ("NEW", "FU-21", "Pass: each open exception shows owner (the user), status, evidence references, risk and next-review date (default CRITICAL 1 day, HIGH 7 days, MEDIUM 30 days); overdue exceptions are listed first in the worklist. Negative: an exception closes only with a resolution and reason or a superseding event."),
 "EXC-008": ("NEW", "FU-15", "Pass: changing a source, a material setting, a Skill version or a rule-pack version marks the dependent reports STALE with the reason. Negative: a STALE report cannot be exported as final."),
 "UI-002": ("NEW", "FU-11", "Pass: with no AI connected the PWA shows company, accounts, periods, invoices, bills, assets and investments where data exist, tax periods, source index, exceptions and approvals, each list filtered by company and period. Negative: no view needs SQL or spreadsheet editing; a URL of another company returns not found."),
 "UI-005": ("NEW", "FU-11; FU-32", "Pass: every material value in views and exports shows its as-of date, evidence (trace link), completeness and state, with warnings where they apply; 20 sampled values of the fixture each show all of these. Negative: a view that renders a material value without as-of fails its view test."),
 "UI-007": ("NEW", "FU-11", "Pass: reports and workpapers export as XLSX, CSV and PDF (D-11) with a version, as-of date and SHA-256 in a manifest; re-export of unchanged inputs gives identical bytes. Negative: export of a STALE report as final is refused."),
 "UI-008": ("NEW", "FU-11", "Pass: with the AI hosts unavailable, records, pending actions and historical reports are viewable; AI-dependent transformations show \"AI not connected\" with status. Negative: an AI outage changes no stored record and hides no pending approval."),
 "UI-010": ("NEW", "FU-11", "Pass: draft, approved, posted (user attestation), filed (reference), paid (evidence) and reconciled states are labelled and distinct in every view and export; every T2-related output carries the DRAFT marker (CORE-016). Negative: with colour removed every state is still distinguishable by label and icon."),
 "NFR-007": ("NEW", "FU-15", "Pass: rerunning a report with the same inputs (snapshot IDs, source hashes, Skill and rule versions, software release) gives byte-identical output, the manifest timestamp being outside the hashed content; the output records those versions. Negative: a new rule-pack version produces a new output version, never an in-place change."),
 "NFR-013": ("NEW", "FU-33", "Pass: (1) a static check finds DELETE, TRUNCATE and DROP on business tables only in allow-listed functions (Owner reset, archive and delete, backup rotation); (2) no scheduled job deletes records, sources, logs or backups other than the logged backup rotation (D-07); (3) after a company reset the verified backup in Drive and the Drive originals remain and restore the cleared data; (4) the R0 custody status record behaves as in R0. Negative: a migration that adds a DELETE outside the allow-list fails the build. Retention classes and legal holds: R4. Scenario AT-075."),
 "NFR-015": ("NEW", "BDR §6, §12", "Pass: the architecture and the recovery runbook state the database region, the Worker deployment, the Google Drive location and the RPO and RTO targets in plain terms; the WP-09b drill records measured RPO and RTO against them. Negative: a release record without these values fails its PRE_DEPLOYMENT check."),
 "NFR-017": ("NEW", "FU-4; FU-20", "Pass: the company profile records the books-and-records location (designated ledger, Drive folder, backup location, hosting regions) and the status view shows it; where any location is outside Canada the status shows \"CRA records arrangement required\" until the arrangement or permission is recorded. Negative: the production acceptance checklist stays blocked while that item is open."),
 "REL-005": ("NEW", "FU-14", "Pass: the ID-consistency check (WP-00) verifies that every requirement ID cited in code, migrations, tests, Skill packages and connectors exists in the register, and that every R1a/R1b row has RTM code and test references before the release record's PRE_DEPLOYMENT stage; the release PR shows the RTM diff. Negative: an unknown requirement ID in a test name fails the check."),
 # --- rows amended by the Owner requirements ---
 "CORE-003": ("OR", "FU-24", "Pass: Product Master BRS §1 contains the OR-01 scope statement verbatim; a designated ledger is required before any proposal (R0); the CORE-016 guard test passes. Negative: as CORE-016. Scenario AT-065."),
 "CORE-016": ("OR", "FU-24", "Pass: (1) an automated test enumerates every tool, every web operation and every scheduled job and fails if any has an action or external endpoint that files, posts to a ledger or pays; adding such an entry makes the test fail; (2) every T2-related output carries \"DRAFT - prepared for CPA review - not filed\" in the content and in the file name. Negative: the export function refuses a T2-related output without the marker. Scenario AT-065."),
 "INT-001": ("OR", "FU-3; FU-25", "Pass: one synthetic fixture per format (PDF text, PDF scanned, JPG, PNG, XLSX, XLS, DOCX, DOC, CSV, HTML, EML with a PDF and an XLSX attachment, Google Doc, Google Sheet) each produce an extraction record with method and locator, or a named extraction exception; none is marked processed without one. Negative: an unclaimed format produces an explicit exception. Scenario AT-066."),
 "INT-017": ("OR", "FU-25", "Pass: an EML with a PDF and an XLSX attachment registers the body and both attachments as member sources with container linkage; the HTML body is rendered to PDF for evidence. Negative: a network test shows no outbound request while the HTML body is processed; an unsupported attachment type becomes a named extraction exception. Scenario AT-066."),
 "INT-018": ("OR", "FU-25", "Pass: a Google Doc and a Google Sheet in the Inbox are exported (DOCX and PDF; XLSX), the export bytes are hashed and recorded as a derived stream of the Drive revision; a new Drive revision produces a new derived stream and the old one is kept. Negative: a derived stream without a Drive revision id is refused. Scenario AT-066."),
 "INT-015": ("OR+", "FU-3; FU-25", "{reg} Pass (OD-059): a proposal that references an unconfirmed OCR value is refused with E-VALUE-UNCONFIRMED and is accepted after confirmation; the confirmation view shows the image region next to the value. Scenario AT-066."),
 "BNK-003": ("OR", "FU-25", "Pass: (1) a statement with opening 1,000.00, lines 250.00 and closing 1,250.01 gives BALANCE_MISMATCH of 0.01; its values stay EXTRACTED; confirming one value leaves the exception open; the reconciliation report lists it; a corrected re-extraction that balances supersedes it and closes the exception; (2) statement 2 opening different from statement 1 closing gives CONTINUITY_GAP with both amounts; (3) a line dated outside the statement period raises an exception. Negative: no value confirmation clears either exception; a disposition \"source statement defective\" closes it with its note and it stays listed in the reconciliation report, the coverage report and the CPA package. Scenario AT-066."),
 "OPS-013": ("OR", "FU-26", "Pass: (1) the project instructions contain the start and end rule verbatim; (2) the Daily Log exists at the Drive location designated in D-10 with the five sections; (3) a secret and private-data scan of the repository history finds no Daily Log content and no Drive file identifier of it; (4) for a sampled session the Doc revision history shows an entry appended that day; (5) R1a: the repository holds an empty template and the status view links to the Log location by path. Scenario AT-067."),
 "UI-014": ("OR+", "FU-11; FU-27", "{reg} Pass (OD-061): a view audit of the prototype and the build finds one primary action per screen, every daily task within three taps from Home and every prompt at most two short sentences; the Owner's review comments are recorded. Scenario AT-068."),
 "UI-017": ("OR", "FU-27", "Pass: (1) coverage test: every input element in the PWA build and every K3 write parameter that comes from a user field maps to exactly one rule ID; an unmapped field fails the build; (2) front end: for each rule, generated invalid keystrokes (a letter in a numeric field, a leading 0 where prohibited, a third decimal digit, a fifth digit in a last-four field) leave the value unchanged and show the rule's message; invalid pasted text is refused with the message; Chinese IME input in a text field is not corrupted; (3) back end: the same invalid values sent directly to the API are refused with the rule's error code and no state change; valid values are accepted. Rules marked TO_VERIFY are not coded until verified. Scenario AT-068."),
 "UI-018": ("OR", "FU-27", "Pass: every field in the rule table has a label, a one-line hint and an error message of at most 120 characters that names the rule and the correction (automated length and presence check); the Owner reviews the field rule table and the prototype prompts and the comments are recorded. Negative: a field without a hint or with a longer message fails the build. Scenario AT-068."),
 "OPS-014": ("OR", "FU-28", "Pass: (1) in a synthetic installation every instance document created by the product has MIME type application/vnd.google-apps.document; none is .md or .yaml; (2) round trip: the AI instruction Doc is edited through the ChatGPT and Claude Google connectors (Owner check), the product imports the new revision with its revision id and SHA-256, shows the change and asks for confirmation when material; (3) company settings entered in the PWA form produce a Google Doc rendition with the same values; (4) README_DOCS lists the governance documents, all Markdown. Negative: an instruction Doc with an invalid structure is not imported and raises a targeted item. Scenario AT-069."),
 "UI-016": ("OR", "FU-11", "Pass: (1) a 200 KiB 512x512 PNG is accepted and, once selected, appears in the header; switching company shows that company's logo; a company without a logo shows the default branding; (2) a report produced before a logo change keeps its original logo hash. Negative: an SVG, a 600 KiB PNG, a .png file whose signature is JPEG or executable, and a 32x32 image are each refused with their own message and nothing is stored; company A's logo URL is refused in company B's context. Scenario AT-070."),
 "NFR-021": ("OR", "FU-32", "Pass: (1) all report generators run on fixtures; every emitted numeric cell has at least one record link and, where a rate is used, a rate link with URL and retrieval date; (2) from any figure in the PWA the user reaches the source document page or line in at most three taps; (4) an independent script recomputes 20 random figures from their traces alone and matches them. Negative (3): a generator changed to emit an untraced figure produces E-TRACE-MISSING and no output. Scenario AT-074."),
 "OPS-015": ("OR", "FU-33", "Pass: (4) after a company reset its record counts are zero; every other company's counts and checksums are unchanged; the reset log names the backup location; restoring that backup into an isolated database reproduces the pre-reset counts and checksums. Negative: (1) a reset from a sign-in older than five minutes, or by any other identity, is refused; (2) an injected backup failure (Drive write error, corrupted file) aborts the reset before anything is cleared and the log records ABORTED_BACKUP_UNVERIFIED; (3) a wrong typed name, an expired confirmation, or a data change after the preview (preview hash differs) is refused. Scenario AT-075."),
 "OPS-016": ("OR", "FU-33", "Pass: archiving a company makes it read-only and hidden from the selector unless archived companies are shown; deleting a company follows the OPS-015 backup, verify, preview and second-confirmation steps and its log survives; the other companies are unchanged. Negative: no tool or web operation deletes an installation's Neon project or Worker. Scenario AT-075."),
 "SET-002": ("OR", "FU-35", "Pass: every membership row of the R0 fixture and of a fresh installation has role OWNER; the single user can perform every consequential confirmation in every company, including companies created by the former company_create_client (closes RV-06). Negative: inserting a membership with role CPA or USER is refused by the constraint. Scenario AT-078."),
 "SET-012": ("OR", "FU-35", "Pass: (1) no tool or web operation can add a second user; calling a removed tool returns E-TOOL-UNKNOWN; tfai_provision_user refuses a second user; (2) with 100 synthetic companies the R0 isolation suite passes (cross-company reads return nothing for sampled pairs); (4) no user-visible text mentions roles, invitations or members. Scenario AT-078."),
 "GATE-006": ("OR", "FU-35", "Pass: a confirmation records user, time, object version and hash; no role or capacity field is offered or shown; approval succeeds in a company with no CPA authorization record and does not read that record. Negative: a request carrying a capacity value is refused as an unknown parameter. Scenario AT-078."),
 "SET-015": ("OR", "FU-35; FU-11", "Pass: with 100 synthetic companies the selector finds a company by name, business number or short code, keeps a recent list, hides archived companies unless shown, and completes a switch within one second; every response carries its company ID. Negative: a response whose company ID differs from the selected company is dropped by the view. Scenario AT-078."),
 "TAX-026": ("OR", "FU-30", "Pass: (1) for six synthetic company profiles (CCPC with SBD and FYE 12-31; non-qualifying with FYE 03-31; GST/HST monthly, quarterly, annual with instalments; payroll yes/no; dividends yes/no) the generated dates equal a hand-built expected table derived from the cited CRA pages, reviewed by the CPA or the independent reviewer; (2) every deadline shows rule ID, version, URL, retrieval date and computation note. Negative: (5) a non-applicable deadline (no payroll, so no T4) is NOT_APPLICABLE with the reason and is not created in Todoist; a computed date is never moved later by the weekend rule. Rules marked TO VERIFY are not coded until verified. Scenario AT-072."),
 "TAX-027": ("OR", "FU-30", "Pass: changing one rule in a new pack version regenerates only the deadlines that rule produces and records old date, new date and reason for each; other deadlines are untouched. Negative: a deadline changed without a recorded reason is refused. Scenario AT-072."),
 "TAX-028": ("OR", "FU-30", "Pass: changed deadlines update their Todoist tasks with a comment showing old and new date and source; completion in Todoist is read back as DONE; three consecutive syncs and one interrupted sync produce no duplicate (stable key TFAI-DL-<id>); a no-longer-applicable deadline closes its task with a comment and never deletes it. Negative: a revoked Todoist token shows SYNC_FAILED with the reason and the K3 deadlines are unchanged. Scenario AT-072."),
 "LED-010": ("OR", "FU-18; FU-34", "Pass: a synthetic Wave general-ledger report export for a shareholder loan account imports as a GL_DETAIL snapshot with as-of, account and every transaction row; re-importing the same file creates no duplicate; the running balance equals the export's closing balance. Negative: an export whose column mapping does not match is refused with the missing columns named; no Wave API call is made while the API read is CONDITIONAL. Scenario AT-077."),
 "SET-013": ("OR+", "FU-23; FU-35", "{reg} Pass (OD-070): no tool reads the record when deciding an operation. Scenario AT-078."),
 "SET-014": ("OR+", "FU-23; FU-35", "{reg}"),
}

# ---------------------------------------------------------------------------
# New acceptance scenarios AT-065...AT-078 (one per Owner requirement).
# ---------------------------------------------------------------------------
SCENARIOS_NEW = [
    ("AT-065", "Scope guard: no tool, web operation or job files, posts to a ledger or pays; T2 outputs carry the DRAFT marker", "OR-01", "R1a", "FULL", "", "SYNTHETIC", "Requirements: CORE-003 CORE-016", "CORE"),
    ("AT-066", "Every supported input format gives an extraction record or a named exception; a statement balance mismatch is never silently accepted", "OR-02", "R1a", "FULL", "", "SYNTHETIC", "Requirements: INT-001 INT-015 INT-017 INT-018 BNK-003", "BNK;INT"),
    ("AT-067", "Daily Log read at session start and appended at session end; nothing of it in Git", "OR-03", "R1a", "FULL", "Process rule effective 2026-12-16; R1a template and status link", "SYNTHETIC", "Requirements: OPS-013", "OPS"),
    ("AT-068", "Field rules enforced as typed in the PWA and by K3 with the same rule ID; prompts and simplicity measures", "OR-04", "R1b", "PARTIAL_MILESTONES + FULL", "R1a partial milestone: rule file and K3 checks; R1b full scenario with PWA input filtering", "SYNTHETIC", "Requirements: UI-014 UI-017 UI-018", "UI"),
    ("AT-069", "Instance documents are Google Docs; instruction Doc round trip through both AI hosts; settings entered by form with a Doc rendition", "OR-05", "R1a", "FULL", "", "SYNTHETIC", "Requirements: OPS-014", "OPS"),
    ("AT-070", "Logo upload, selection per company and refusal of SVG, oversized, mislabelled and tiny files", "OR-06", "R1b", "FULL", "", "SYNTHETIC", "Requirements: UI-016", "UI"),
    ("AT-071", "Owner compensation optimizer matches a hand-computed oracle for three mixes; unverified year blocked", "OR-07", "R2", "FULL", "", "CPA_ORACLE", "Requirements: PLN-008 PLN-009", "PLN"),
    ("AT-072", "Compliance calendar for six company profiles equals the expected table; Todoist sync without duplicates", "OR-08", "R1b", "FULL", "", "CPA_ORACLE", "Requirements: TAX-026 TAX-027 TAX-028", "TAX"),
    ("AT-073", "One-click CPA package complete, hashed, traced and reproducible", "OR-09", "R2", "FULL", "", "SYNTHETIC", "Requirements: CLS-003", "CLS"),
    ("AT-074", "Every figure traced to records and rules; untraced figure stops output; independent recomputation of 20 figures", "OR-10", "R1b", "PARTIAL_MILESTONES + FULL", "R1a partial milestone: trace mechanism; R1b full scenario on R1 outputs; each later release for its outputs", "SYNTHETIC", "Requirements: NFR-021 DOC-005", "DOC;NFR"),
    ("AT-075", "Owner reset of one company after a verified backup and a second confirmation; other companies untouched; restore reproduces", "OR-11", "R1a", "FULL", "", "SYNTHETIC", "Requirements: NFR-013 OPS-015 OPS-016", "NFR;OPS"),
    ("AT-076", "Prior filed year run as an acceptance run lists exactly the differing lines", "OR-11", "R4", "PARTIAL_MILESTONES + FULL", "R2 partial milestone: GIFI Schedules 100 and 125, net income, retained earnings; R4 full T2 comparison", "CPA_ORACLE", "Requirements: YIN-011", "YIN"),
    ("AT-077", "Shareholder loan repayment deadlines and warnings equal a hand-computed table; series flag", "OR-12", "R2", "FULL", "", "CPA_ORACLE", "Requirements: SHL-011 LED-010 SHL-001 SHL-002 SHL-003 SHL-004", "LED;SHL"),
    ("AT-078", "One user, 100 isolated companies, company selector, no second user, single-user confirmation everywhere", "OR-13", "R1b", "PARTIAL_MILESTONES + FULL", "R1a partial milestone: OR-13 cleanup and one-role constraint; R1b full scenario with the company selector", "SYNTHETIC", "Requirements: SET-001 SET-002 SET-012 SET-015 GATE-006", "GATE;SET"),
]

# Existing scenarios: target release and text cells under D-12 (explicit, by meaning).
SCENARIO_EDITS = {
    "AT-001": {"Target_Release": "R5",
               "Milestones": [("R1 partial milestone", "R1b partial milestone"), ("R3 payroll classification", "R5 payroll classification")],
               "Fixture_Note": [("completes in R2–R3", "completes in R2 (shareholder) and R5 (payroll)")]},
    "AT-002": {"Target_Release": "R5", "Milestones": [("R2 contract/invoice comparison; R3 contract records", "R3 contract/invoice comparison; R5 contract records")],
               "Fixture_Note": [("Needs AR (R2)", "Needs AR (R3)")]},
    "AT-004": {"Fixture_Note": [("(R2)", "(R3)")]},
    "AT-007": {"Milestones": [("R2 full scenario", "R3 full scenario")]},
    "AT-011": {"Milestones": [("R2 partial milestone", "R3 partial milestone")]},
    "AT-016": {"Milestones": [("regression from R1", "regression from R1a")]},
    "AT-017": {"Milestones": [("R1 partial milestone", "R1b partial milestone"), ("R2 full scenario", "R3 full scenario")],
               "Fixture_Note": [("needs R2", "needs R3")]},
    "AT-018": {"Milestones": [("regression from R1", "regression from R1a")]},
    "AT-025": {"Milestones": [("regression from R1", "regression from R1a")]},
    "AT-026": {"Milestones": [("regression from R1;", "regression from R1a;")]},
    "AT-027": {"Milestones": [("R2 partial milestone: loan continuity, debit balances, withdrawals;", "R2 partial milestone: loan continuity, debit balances, withdrawals, repayment-deadline warnings (OD-069);")]},
    "AT-028": {"Milestones": [("R1 partial milestone", "R1a partial milestone"), ("R2 full scenario", "R3 full scenario")],
               "Fixture_Note": [("Document path R1; email path R2", "Document path R1a; email path R3")]},
    "AT-033": {"Milestones": [("R1 partial milestone: no-disposal rule", "R1a partial milestone: no-self-deletion rule (OD-068)")],
               "Fixture_Note": [("R1 enforces no disposal", "R1a enforces no self-deletion")]},
    "AT-034": {"Milestones": [("R1 partial milestone: INCOMPLETE package; R4 full scenario", "R1b partial milestone: close checklist; R2 partial milestone: one-click CPA package (OD-066) with tax components listed as not yet available; R4 full scenario")],
               "Fixture_Note": [("Needs full package (CLS-003)", "Needs the CPA package (CLS-003, R2)")]},
    "AT-042": {"Milestones": [("R2 partial milestone", "R3 partial milestone")]},
    "AT-050": {"Milestones": [("R1 full scenario", "R1b full scenario")], "Fixture_Note": [("activation binding R1", "activation binding R1b")]},
    "AT-022": {"Fixture_Note": [("impact warnings in R1", "impact warnings in R1a")]},
    "AT-035": {"Fixture_Note": [("frequency rules R1", "frequency rules R1b")]},
    "AT-048": {"Fixture_Note": [("clean re-import R1", "clean re-import R1b")]},
}
# Old R1 scenarios: increment by the work packet that executes the full scenario.
SCENARIO_R1 = {"AT-013": "R1b", "AT-015": "R1b", "AT-016": "R1b", "AT-018": "R1a", "AT-019": "R1b", "AT-022": "R1a",
               "AT-023": "R1b", "AT-024": "R1b", "AT-025": "R1a", "AT-030": "R1b", "AT-031": "R1b", "AT-035": "R1b",
               "AT-038": "R1b", "AT-048": "R1b", "AT-050": "R1b", "AT-051": "R1b", "AT-053": "R1a", "AT-054": "R1b",
               "AT-055": "R1a", "AT-056": "R1a", "AT-057": "R1b", "AT-058": "R1b", "AT-059": "R1b", "AT-060": "R1b",
               "AT-061": "R1a", "AT-062": "R1b", "AT-063": "R1a", "AT-064": "R1b"}
