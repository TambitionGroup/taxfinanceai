# TFAI-FD-R1B2-001 — Functional design of the remaining R1b functions (supplement to FSD 1.0)

Revision 0.2, 2026-12-24. Status: PROPOSED detail of the plan the Owner approved on 2026-12-24 ([TFAI-DEC-R1B-002](../../governance/decisions/TFAI-DEC-R1B-002.md)). FSD 1.0 keeps its wording; where this supplement says more, it applies to the packets named here. Requirements and criteria: [TFAI_R1B_Full_Acceptance_Criteria.csv](TFAI_R1B_Full_Acceptance_Criteria.csv). Sections are added packet by packet.

## 0. Rules for every packet

- The database calculates and decides; the agent in the Owner's Google account (K4) writes what the database ordered and proves it; an AI host proposes and records.
- Money is held in minor units; no floating point figure enters a calculation.
- Every tax output carries the line "DRAFT - prepared for CPA review - not filed".
- YYYY in a folder name is the year in which the fiscal year ends; payroll and T4 files use the calendar year.
- A list never hides what it cannot answer: a part without data is listed as missing or not applicable, with the reason.

## 1. WP-12: output into Drive, folders, temporary requirements, event log

### FU-36 Files written into Google Drive

**Request.** `output_request(report, fiscal_year)` builds a report from the database as it is now. The answer names the version, or says that nothing changed since the last written version (no new file is then made). `output_list` shows the reports there are, and for each year the versions, their state and their files.

**Specification.** A report function returns one structured specification: title, subtitle lines, one or more sheets (columns with a type and an optional sum, rows), notes, and a trace (for each figure or group of figures: its sources and the rule used, NFR-021). The database checks its shape, refuses one without a trace (`E-TRACE-MISSING`), computes the control total of every sum column itself and stores the specification with its SHA-256. Nothing outside the database can change it.

**Writing.** K4 asks for the next order (`agent_desk_next`), checks the hash of the specification, adds up every sum column again and compares it with the database's total, then builds one XLSX (one sheet per sheet of the specification plus a sheet "Trace"; totals are formulas with the value beside them) and one PDF. It writes both as new files, tagged with the order, reads them back from Drive, and reports name, size, SHA-256, folder and totals (`agent_desk_ack`). The database compares all of it with the order; a difference fails the order with its code and nothing is reported as written. A run whose answer was lost finds its files by the tag and does not write a second pair.

**Versions.** The file name is `<number> <title> <year> v<version>`. When version n is written, K4 moves the files of version n-1 into 90-Archive/YYYY. K4 moves a file only when it carries K4's own tag for that order and still lies where K4 wrote it; one that the Owner moved, changed or removed is left alone and reported. Nothing is deleted.

**Kinds.** Each kind of file names its folder, its formats (XLSX, PDF or both) and what its year is: the year a fiscal year ends in, a calendar year, or none. A kind without a year lies directly in its folder and its older versions stay there. A kind that a step of the work makes, such as a pay slip, cannot be asked for with `output_request`. A report that has nothing to show for the company answers NOT_APPLICABLE and no file is made. Two layouts differ from the plain report: FORM, one sheet to fill in without the trace, and SLIP, one upright page whose trace is headed "How it was calculated".

**Faults.** An order that failed, or whose answer never came, is handed out again after ten minutes; other orders go first. After the third try it is closed as FAILED and logged as a fault. The Owner or the AI requests the report again.

### FU-37 Folders

| Level | Folder | Year level | Holds |
|---|---|---|---|
| TaxFinanceAI | 10-Governance | no | the Google Doc "Temporary Requirements" |
| TaxFinanceAI | 60-Daily-Logs | no | one Google Doc per calendar year |
| Company | 40-CPA-Worksheets | yes | tax drafts and working papers |
| Company | 50-Corp-Reports | yes | corporate reports |
| Company | 70-Employee-Private | no | employee list (WP-14) |
| Company | 90-Archive | yes | replaced versions; closed-year packages (WP-16) |

The company folder is the parent of the registered Inbox root, the main folder is the parent of the company folder, both from the folder chain the root was registered with. The Processed root must lie in the same company folder, all companies in one main folder, and the main folder must be named TaxFinanceAI; otherwise nothing is written and the fault `E-OUTPUT-LAYOUT` says so. K4 finds a folder by the id the database holds (a folder the Owner renames stays the same folder), else by its exact name, else makes it. Two folders of the same name are refused (`E-DESK-DOUBLE`), never guessed; the agent asks again after ten minutes. A folder the Owner put into the trash is made again. The folders of a company, with the years of its latest three fiscal periods, are made without a request once both roots are registered. A failed folder stops only what belongs into it. No company may be created with the name of a main folder (`E-COMPANY-NAME-RESERVED`). A set-up that makes a new Inbox adds the kind Tax-Form.

### FU-38 Temporary requirements

`requirement_add(words, understanding, effect, for_all_companies)` records what the Owner said, as said, and how the AI understood it; the answer has the number and the text to show the Owner. `effect` is one of:

| Effect | Meaning |
|---|---|
| AT_ONCE | way of working, order of work, layout, names, wording, reminder times: followed from now on |
| NEEDS_CONFIRMATION | rates, tolerances, accounts, matching rules, company facts: recorded; the matching setting still has to be proposed and confirmed |
| NOT_POSSIBLE | posting, paying, filing, showing a full SIN outside its places, mixing companies, skipping a confirmation, deleting data: recorded as refused, never active |
| UPGRADE | not supported by the software yet: recorded, and an upgrade request is logged |

`requirement_change` corrects the understanding or the effect, withdraws a line, or marks it absorbed in a release; the earlier text stays in the history. `requirement_list` returns the lines; the server instructions tell every AI host to read the active lines before work. A line holds for all companies or for one; a line of another company is not shown. A line has no authority: no function of the database reads it, so a line that tries to switch off a rule has no effect whatever its text. A text with a social insurance number is refused (`E-INPUT-PRIVATE`). Every addition and change is logged at once and copied into the Google Doc "Temporary Requirements".

FU-12 (AI instruction file) stays with WP-07 and will read the same lines.

### FU-39 Event log

One table holds the log; an entry gets its number and the time of its event at once.

| Kind | Written by |
|---|---|
| EVENT | the database itself, from the audit events listed in the registry `tfai_log_rule` (files registered, statements and reports imported, reconciliations, confirmations, decisions, settings, reports written, backups); the AI for what happens outside the database |
| REMINDER | the AI now; the calendar in WP-11 |
| FAULT | the database, from refused calls of the agent, refused files and folders, an Inbox that was not read or not read completely, failed orders and a folder layout that allows no writing; the AI for what the database does not see. The same fault raises the count and the last time of its open entry instead of filling the log, and the next success of the same work closes it. A failed night of the backup keeps its own notice (WP-09a): it can fail before it reaches the database |
| UPGRADE_REQUEST | the AI, and every requirement with the effect UPGRADE |
| CORRECTION | `log_correct`: names the wrong entry, says what is right and why |

`log_add`, `log_correct`, `log_close` (a fault or reminder is done) and `log_list` are the tools. The AI corrects its own errors with `log_correct` without asking. The wrong entry stays readable and is marked as corrected; it can be corrected again through its correction. An entry the database wrote about a confirmed figure or a ledger entry is a fact, not an opinion: `log_correct` on it is refused (`E-LOG-CONFIRMED`) and the refusal is logged; the figure is changed only by its own confirmation. An entry holds no amount, no account number and no social insurance number.

The entries are copied into the Google Doc of their year in 60-Daily-Logs in their order. Each line starts with its number (`L-<n>`; for a requirement `T-<number>.<revision>`), and the agent does not append a line whose number the document already holds, so that an entry is never written twice even when an answer is lost. K4 copies them at every run and every night. After a call that left something to write, the Worker wakes K4, at most once in ten minutes for log entries and at once for a requested report or a requirement.

This log is the product's. The Daily Log of the development sessions (OPS-013, FU-26) stays a separate document.
