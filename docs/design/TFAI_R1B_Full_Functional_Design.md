# TFAI-FD-R1B2-001 — Functional design of the remaining R1b functions (supplement to FSD 1.0)

Revision 0.3, 2026-12-24. Status: PROPOSED detail of the plan the Owner approved on 2026-12-24 ([TFAI-DEC-R1B-002](../../governance/decisions/TFAI-DEC-R1B-002.md)). FSD 1.0 keeps its wording; where this supplement says more, it applies to the packets named here. Requirements and criteria: [TFAI_R1B_Full_Acceptance_Criteria.csv](TFAI_R1B_Full_Acceptance_Criteria.csv). Sections are added packet by packet.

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

## 2. WP-14: payroll

The Owner drops two files per pay period into 26-Timesheet-Payroll: the completed timesheets, then the final pay slips. Everything between is calculated here. Nothing is paid, remitted or filed.

### FU-40 Employee record and social insurance number

**Record.** An employee has a code (`E001` and so on, given by the system) and versions with an effective date: name, address, start and end date, pay basis (HOURLY with a rate per hour, or SALARY with an amount per pay period), pay frequency, normal hours per week, vacation percentage and whether it is paid each period or accrued, federal and Ontario TD1 claim amounts (or "basic"), additional tax asked for on the TD1, CPP status, EI status, whether overtime and public holiday rules of the Ontario ESA apply, and the relation to the owners. The version in force on the last day of a pay period applies to the whole period. The user confirms each version; an AI host may propose one, which waits in Decisions. The Payroll page of the company is the place for employees, pay periods, hours, remittances and reports.

**CPP and EI status.** CPP is NORMAL or EXEMPT with a reason, and the number of pensionable months of the year when the status changes within it. EI is INSURABLE, NOT_INSURABLE or OPEN. A person who controls more than 40 percent of the voting shares is not insurable: the relation CONTROLS_40 with INSURABLE is refused (`E-EMPLOYEE-EI`). Another related person needs the CPA's answer: with the relation RELATED the EI status stays OPEN until that answer is recorded as its reason (`E-EMPLOYEE-CPA-QUESTION`); while it is OPEN no pay is calculated for the employee and the question stands on the Payroll page (PAY-009). Family membership alone decides nothing.

**SIN.** The Owner types the SIN once, in the web application, never through an AI host. The Worker tests the nine digits and the check digit and encrypts it with AES-256-GCM, a fresh nonce, and the company and employee ids as associated data. The key is the Worker secret `SIN_KEY`, 64 hexadecimal characters (`openssl rand -hex 32`); the database never sees the key or the number. The database keeps the ciphertext, the key's fingerprint and the last three digits. Where a document needs the full number (T4 draft, employee list), its specification holds the placeholder `{{SIN:<employee id>}}`. The database hands the ciphertext over with the order, the Worker decrypts it in memory and adds the numbers to the agent's answer beside the specification, and the agent puts them into the cells. The specification, its hash, the logs and the audit never hold a number. A page, a pay slip, any other report and any tool answer show the last three digits only. Without the key, or with another key, the order fails with `E-SIN-KEY` and nothing is written.

**Text of files.** A source from the folders 26-Timesheet-Payroll and 25-Tax-Form may hold a SIN. The file stays as filed; the text the system keeps shows the last three digits of a number that passes the SIN check.

### FU-41 Rate packs

A pack holds the figures of CRA publication T4127 for one edition: brackets, basic amounts, CPP, CPP2, EI, Ontario surtax, health premium and tax reduction, with the address of the source, the edition and the date it was read. Packs for 2026 (122nd edition, January 1, and 123rd, July 1) and 2027 (124th edition, January 1) come with the software. The pack of a pay slip is the newest one whose effective date is not after the pay date and whose year is the year of the pay date. Without such a pack the calculation is refused (`E-PAYROLL-NO-RATES`); an earlier year's figures are never used instead. The user confirms a pack once per company before its first use (`E-PAYROLL-RATES-UNCONFIRMED`).

### FU-42 Pay periods and timesheets

**Period.** `payroll_period_open(start, end, pay_date)` opens a period for one pay frequency. Its length must fit the frequency, it must not overlap another period of the same frequency, and the pay date must not be before its last day (`E-PAYROLL-PERIOD`). For each active employee of that frequency it orders one timesheet.

**Timesheet.** One XLSX, one sheet, in 50-Corp-Reports/YYYY/Payroll, with the employee code and name (no SIN), the period, one row per day and the columns date, regular, overtime, public holiday, vacation and other unpaid hours. A line holds the reference `TFAI-<timesheet id>-v1`. The sheet has no formula, so that the converted file reads as typed.

**Reading.** When the agent converted a completed workbook and the database stored its text, the reference names the timesheet and the database reads the rows itself; no AI takes part. A scanned or photographed timesheet is read by the AI host, which proposes the hours with `timesheet_record`; they count only after the user confirmed them in Decisions (PAY-006). The same tool corrects a wrong timesheet. The user can also enter the hours on the page of the pay period, with a reason that says where they come from.

**Checks.** The timesheet is accepted when every check passes; otherwise its findings are listed and nothing is calculated for the employee.

| Finding | Meaning |
|---|---|
| WRONG_PERIOD | a date outside the period |
| MISSING_DAY | a day of the period without a row |
| DOUBLE_DAY | a day twice |
| BAD_HOURS | not a number, negative, more than two decimals, or more than 24 hours on one day |
| UNKNOWN_EMPLOYEE | the code on the sheet is not the employee of the reference |
| DUPLICATE | another accepted timesheet of the same employee and period with other hours; the same hours again are ignored |
| OVERTIME | the overtime differs from the hours above 44 in a work week (Sunday to Saturday), for an employee the overtime rule applies to |
| NOT_EMPLOYED | hours before the start or after the end of the employment |
| NO_HOURS | no hours at all for an hourly employee |

A customer timesheet is not an employee timesheet: only a file of folder 26 with a payroll reference is read here (PAY-002).

### FU-43 Calculation

`payroll_calculate(period_id)` calculates every employee of the period as a new draft version. It is refused while a timesheet is missing or not accepted. The rules are those of T4127, Option 1; money is rounded to the cent, half up, and ratios are not rounded.

| Step | Rule |
|---|---|
| Regular pay | HOURLY: hours x rate. SALARY: the amount of the period; the part for vacation hours is shown as vacation pay |
| Overtime | 1.5 x the regular rate; SALARY: weekly salary / 44 |
| Public holiday | HOURLY and the rule applies: public holiday pay = (regular wages of the four work weeks before the week of the holiday + vacation pay payable for them) / 20, and hours worked that day at 1.5 x. When the system does not hold those four weeks, the amount is asked for (`E-PAYROLL-HOLIDAY-BASE`) and entered as HOLIDAY_PAY, never guessed |
| Vacation | paid each period: percentage x gross without vacation pay, own line. Accrued: the balance grows by the percentage; vacation hours are paid from it; more than the balance is a finding |
| Additional amounts | BONUS, VACATION_PAYOUT, HOLIDAY_PAY, TAXABLE_BENEFIT (not cash), each with a reason, confirmed by the user (`payroll_amount_set`) |
| CPP | the smaller of (year maximum x months/12 - year to date) and rate x (pensionable pay - period exemption); CPP2 on pay above the first ceiling |
| EI | the smaller of (year maximum - year to date) and rate x insurable pay; the employer pays 1.4 times. A benefit that is not cash is not insurable |
| Tax | T4127 Option 1, federal and Ontario separately; bonus and vacation payout with the bonus method |

Pay from before the system started in a calendar year is entered once per employee as opening figures with the last pay date they include (`payroll_opening_set`), confirmed by the user; without them the first calculation in a year that is not the employee's first asks for them (`E-PAYROLL-OPENING`).

Each pay line keeps its inputs, the pack, the year-to-date figures before it and every intermediate factor, so that the pay slip can say how each figure was reached (NFR-021).

### FU-44 Pay slips and final state

The calculation orders one pay slip (PDF) per employee and one period summary (XLSX and PDF) into 50-Corp-Reports/YYYY/Payroll. The pay slip shows the period and pay date, employee code and name, wage rate, hours, gross pay and how it was calculated, each deduction with its purpose, vacation pay as its own line, net pay, the year to date and, for accrued vacation, the balance. It is a draft and says so; it is never permission to pay, remit or file.

The Owner pays, then drops the final pay slip into 26. When its bytes are those the system wrote, the line is final at once. Otherwise its printed figures are recorded with `payslip_return`, read by the AI host and confirmed by the user in Decisions, or entered by the user on the page of the pay period, always for a named document of folder 26; the database compares gross, vacation pay, CPP, CPP2, EI, tax and net. A match marks the line final, a difference is listed and the line stays a draft. When all lines are final the period is final.

A final line never changes. A draft period whose earlier period changed is marked STALE and must be calculated again. `payroll_reopen(period_id, reason)`, confirmed by the user, opens the latest final period of the year again; the earlier version stays on record.

### FU-45 Remittance, ledger entry, reports

**Remittance.** For each remitting period: employee and employer CPP and CPP2, employee EI, employer EI and tax of all pay dated in it. The remitter type is a payroll setting with an effective date: QUARTERLY, REGULAR (the start value), or ACCELERATED_1. Due: the 15th of the month after the quarter or month; for ACCELERATED_1 the 25th for pay of the 1st to 15th and the 10th of the next month for the rest. A due date on a Saturday, Sunday or public holiday the CRA recognizes moves to the next business day; both dates are shown. Accelerated threshold 2 is not supported and is said so. A month without pay is listed as a nil remittance to report. The user records a payment by naming the bank line that paid it (`payroll_remittance_match`); the report shows due, paid and difference (PAY-008, PAY-015).

**Ledger entry.** The period summary shows the entry: wages expense (gross), employer CPP and EI expense, payroll liabilities to the CRA (employee and employer parts), net pay. Employee deductions are never employer expense. The page of the pay period shows the entry; the AI host drafts it with `payroll_entry_propose` as a proposal with accounts of the company's chart; it goes through validation and the Owner's approval like every other proposal (PAY-014).

**Reports.** 14 Payroll register and 15 Payroll remittances (calendar year, XLSX and PDF), Employee list (XLSX only, 70-Employee-Private, no year level, older versions stay in that folder).

**Net pay in the bank.** A bank line that equals the net pay of a final pay slip and lies within ten days from its pay date is offered as its payment; the register shows PAID with the line or NOT_SEEN. An empty ledger payroll report proves nothing (PAY-007).

### FU-46 T4 drafts

`output_request(T4_DRAFTS, year)` writes one workbook and one PDF into 40-CPA-Worksheets/YYYY: a slip per employee and the T4 Summary, with full SIN and address, marked as a draft. Boxes 14, 16, 16A, 18, 22, 24, 26, 28 (only when exempt for the whole period of employment), 45, 54 and 10; Summary lines 88, 14, 16, 16A, 18, 19, 22, 27, 27A, 80, 82, 84 and 86. A box the system cannot know is listed as open for the CPA and not filled in: code 45 is a field of the employee record. Code 40 repeats the taxable benefits that are in box 14; box 24 stops at the EI maximum and box 26 at the second CPP ceiling, the latter for the pensionable months only. Periods that are not final, a missing SIN and a missing address are listed on the first sheet; the figures come from final lines and opening figures only. The due date is the last day of February, moved to the next business day.

**Going back.** The reverse migration refuses while a final or reopened pay, or a decision of the user made with a payroll tool, exists (`E-PAYROLL-HISTORY`).

Limits stated on the draft: Ontario only; no pension plan, union dues, garnishment, commission employee or Quebec rule; the Ontario tax reduction for dependants is not applied. Employer Health Tax and WSIB are not calculated; the period summary says that they are off.
