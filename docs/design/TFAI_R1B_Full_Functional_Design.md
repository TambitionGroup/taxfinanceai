# TFAI-FD-R1B2-001 — Functional design of the remaining R1b functions (supplement to FSD 1.0)

Revision 0.9, 2026-12-24. Status: PROPOSED detail of the plan the Owner approved on 2026-12-24 ([TFAI-DEC-R1B-002](../../governance/decisions/TFAI-DEC-R1B-002.md)). FSD 1.0 keeps its wording; where this supplement says more, it applies to the packets named here. Requirements and criteria: [TFAI_R1B_Full_Acceptance_Criteria.csv](TFAI_R1B_Full_Acceptance_Criteria.csv). Sections are added packet by packet.

## 0. Rules for every packet

- The database calculates and decides; the agent in the Owner's Google account (K4) writes what the database ordered and proves it; an AI host proposes and records.
- Money is held in minor units; no floating point figure enters a calculation.
- Every tax output carries the line "DRAFT - prepared for CPA review - not filed".
- YYYY in a folder name is the year in which the fiscal year ends. This holds for every report made at one click (Owner, 2026-12-24), payroll included: a pay file lies in the fiscal year that holds its pay date. Only the drafts of the slips T4, T4A and T5 use the calendar year, because the CRA does.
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

FU-12 (AI instruction file) is WP-07 and reads the same lines (section 9).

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

**Timesheet.** One XLSX, one sheet, in 50-Corp-Reports/YYYY/Payroll of the fiscal year that holds the pay date, with the employee code and name (no SIN), the period, one row per day and the columns date, regular, overtime, public holiday, vacation and other unpaid hours. A line holds the reference `TFAI-<timesheet id>-v1`. The sheet has no formula, so that the converted file reads as typed.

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

Pay from before the system started in a calendar year is entered once per employee as opening figures with the last pay date they include (`payroll_opening_set`), confirmed by the user; without them the first calculation in a year that is not the employee's first asks for them (`E-PAYROLL-OPENING`). They are not asked for when the pay before this one was in the year before: the start of a year is not a gap for a person paid every month.

Each pay line keeps its inputs, the pack, the year-to-date figures before it and every intermediate factor, so that the pay slip can say how each figure was reached (NFR-021).

### FU-44 Pay slips and final state

The calculation orders one pay slip (PDF) per employee and one period summary (XLSX and PDF) into 50-Corp-Reports/YYYY/Payroll. The pay slip shows the period and pay date, employee code and name, wage rate, hours, gross pay and how it was calculated, each deduction with its purpose, vacation pay as its own line, net pay, the year to date and, for accrued vacation, the balance. It is a draft and says so; it is never permission to pay, remit or file.

The Owner pays, then drops the final pay slip into 26. When its bytes are those the system wrote, the line is final at once. Otherwise its printed figures are recorded with `payslip_return`, read by the AI host and confirmed by the user in Decisions, or entered by the user on the page of the pay period, always for a named document of folder 26; the database compares gross, vacation pay, CPP, CPP2, EI, tax and net. A match marks the line final, a difference is listed and the line stays a draft. When all lines are final the period is final.

A final line never changes. A draft period whose earlier period changed is marked STALE and must be calculated again. `payroll_reopen(period_id, reason)`, confirmed by the user, opens the latest final period of the year again; the earlier version stays on record.

### FU-45 Remittance, ledger entry, reports

**Remittance.** For each remitting period: employee and employer CPP and CPP2, employee EI, employer EI and tax of all pay dated in it. The remitter type is a payroll setting with an effective date: QUARTERLY, REGULAR (the start value), or ACCELERATED_1. Due: the 15th of the month after the quarter or month; for ACCELERATED_1 the 25th for pay of the 1st to 15th and the 10th of the next month for the rest. A due date on a Saturday, Sunday or public holiday the CRA recognizes moves to the next business day; both dates are shown. Accelerated threshold 2 is not supported and is said so. A month without pay is listed as a nil remittance to report. The user records a payment by naming the bank line that paid it (`payroll_remittance_match`); the report shows due, paid and difference (PAY-008, PAY-015).

**Ledger entry.** The period summary shows the entry: wages expense (gross), employer CPP and EI expense, payroll liabilities to the CRA (employee and employer parts), net pay. Employee deductions are never employer expense. The page of the pay period shows the entry; the AI host drafts it with `payroll_entry_propose` as a proposal with accounts of the company's chart; it goes through validation and the Owner's approval like every other proposal (PAY-014).

**Fiscal year.** The register, the remittances, the folder of timesheets, pay slips and period summaries, and the Payroll page go by the fiscal year that holds the pay date. Two fiscal years that end in one calendar year are told apart by the last day (`period_end`). A pay period cannot be opened while no fiscal year holds its pay date (`E-OUTPUT-YEAR`): the user completes the year end on Settings. The sums by employee add the pay dates of the fiscal year, over the turn of the calendar year. Opening figures are added only when the time they cover lies wholly in the fiscal year; otherwise a note names them. A remitting period stands once, in the fiscal year in which it ends, and a note names a period that also holds days of the year before or after. The calculation itself stays by calendar year, as the CRA prescribes it: year to date, maximum CPP and EI, rates, opening figures, the T4 drafts and the summary of the T4.

**Reports.** 14 Payroll register and 15 Payroll remittances (fiscal year, XLSX and PDF), Employee list (XLSX only, 70-Employee-Private, no year level, older versions stay in that folder).

**Net pay in the bank.** A bank line that equals the net pay of a final pay slip and lies within ten days from its pay date is offered as its payment; the register shows PAID with the line or NOT_SEEN. An empty ledger payroll report proves nothing (PAY-007).

### FU-46 T4 drafts

`output_request(T4_DRAFTS, year)` writes one workbook and one PDF into 40-CPA-Worksheets/YYYY: a slip per employee and the T4 Summary, with full SIN and address, marked as a draft. Boxes 14, 16, 16A, 18, 22, 24, 26, 28 (only when exempt for the whole period of employment), 45, 54 and 10; Summary lines 88, 14, 16, 16A, 18, 19, 22, 27, 27A, 80, 82, 84 and 86. A box the system cannot know is listed as open for the CPA and not filled in: code 45 is a field of the employee record. Code 40 repeats the taxable benefits that are in box 14; box 24 stops at the EI maximum and box 26 at the second CPP ceiling, the latter for the pensionable months only. Periods that are not final, a missing SIN and a missing address are listed on the first sheet; the figures come from final lines and opening figures only. The due date is the last day of February, moved to the next business day.

**Going back.** The reverse migration refuses while a final or reopened pay, or a decision of the user made with a payroll tool, exists (`E-PAYROLL-HISTORY`).

Limits stated on the draft: Ontario only; no pension plan, union dues, garnishment, commission employee or Quebec rule; the Ontario tax reduction for dependants is not applied. Employer Health Tax and WSIB are not calculated; the period summary says that they are off.

## 3. WP-13: invoices

The Owner drops income invoices into 27 and expense invoices into 28. An AI host reads them and the Owner confirms the values, as for every reading. From there the system registers, checks and reconciles them on one command. Every invoice ends in one stated result, against the ledger and against the bank, and one list holds the real problems.

### FU-47 Invoice register

**Sides.** EXPENSE: a reading of kind BILL or RECEIPT, registered as a supplier document (WP-05). INCOME: a reading of kind INVOICE, the company's own invoice, registered as a customer invoice: customer, number, dates, service period, currency, amounts, lines. `invoice_reconcile` registers every active reading whose values are confirmed. A reading that cannot be registered is listed with its reason; one that only waits for the confirmation is counted, not reported as a problem. A reading whose kind contradicts its folder gets the finding WRONG_FOLDER.

**Values of a reading.** `supplier` or `customer`, `document_number`, `issue_date`, `due_date`, `terms`, `service_from`, `service_to`, `buyer`, `description`, `line.<n>.description`, `line.<n>.amount`, `subtotal`, `tax_amount` (GST or HST only), `tax_rate`, `tax_included` (YES when the document says so), `other_tax_amount` (QST or PST), `tip_amount`, `total`, `supplier_gst_hst_number` (the number printed by whoever issued the document), `customer_place` (province code, or the country). Subtotal, GST/HST, other tax and tip together are the total. The description of `extraction_submit` names these keys, so that every AI host uses the same ones.

**Currency.** The figures of a foreign invoice are kept in its currency. Its value in CAD is the settled amount when a statement line shows the payment, else the amount at the confirmed rate of the invoice date from the reconciliation rules; for a weekend or a holiday the last business day before it, at most seven days earlier. Without either the finding is RATE_MISSING and no value is assumed (OD-074, OD-075).

### FU-48 Compliance check

Amounts are in CAD with tax. The levels are those of the Input Tax Credit Information (GST/HST) Regulations.

| Finding | Expense invoice |
|---|---|
| NO_TAX_STATEMENT | $100 or more with the supplier's GST/HST number printed, and neither the tax charged nor a statement that it is included |
| NO_SUPPLIER_NUMBER | $100 or more with GST/HST, and no GST/HST number of the supplier |
| NO_BUYER | $500 or more without the buyer's name |
| NO_DESCRIPTION, NO_TERMS | $500 or more with GST/HST, without a description, or without the terms of payment. A receipt that shows it is paid needs no other terms |
| OTHER_BUYER | the buyer named is not the company |
| BAD_ARITHMETIC | the parts do not add up to the total |
| WRONG_RATE | GST/HST above every rate in force on the date. A lower amount is only noted, because part of a purchase can be zero-rated |
| DUPLICATE | the same number, or the same amount within three days, of the same supplier; or the same file |
| SUPPLIER_NOT_REGISTERED | GST/HST is charged and the user answered that the supplier's number is not in the registry |
| ASSET_OR_EXPENSE | a net amount of $500 or more that reads like equipment: the Owner says once whether it is an asset |

On both sides: WRONG_FOLDER (the kind of the document contradicts its folder), RATE_MISSING (a foreign amount without a settled value and without a confirmed rate) and NOT_REGISTERED (a confirmed reading that could not be registered, with the reason).

A supplier number seen for the first time gives the task CHECK_REGISTRY with the address of the CRA registry. It is asked once per supplier and does not hold anything back.

| Finding | Income invoice |
|---|---|
| NO_OWN_NUMBER, WRONG_OWN_NUMBER | the company is registered, tax is charged, and the company's GST/HST number is missing or another one |
| NO_TAX_CHARGED | the company is registered, the customer is in Canada or the place is not known, and no GST/HST is charged |
| TAX_NOT_REGISTERED | tax charged before the registration date or without registration |
| WRONG_RATE | the tax is not the rate of the customer's province; without a place, not a rate in force |
| BAD_ARITHMETIC, DUPLICATE | as for expense invoices; one number used twice is always a duplicate |
| NUMBER_GAP | numbers missing between the first and the last invoice number of the fiscal year, per prefix. A series is looked at only when its range is less than ten times the count of its invoices; at most 50 numbers are listed |

**Input tax credit.** For each expense invoice the check states the GST/HST that the document can support: the tax, half of it for meals and entertainment, times the business share, and nothing while NO_TAX_STATEMENT, NO_SUPPLIER_NUMBER, NO_BUYER, NO_DESCRIPTION, NO_TERMS, OTHER_BUYER, BAD_ARITHMETIC, WRONG_RATE, SUPPLIER_NOT_REGISTERED or DUPLICATE stands, for a personal cost, or for a date before the company's own registration. Accepting a finding does not bring the credit back; only an accepted DUPLICATE does, because it says that there are two purchases. Tax that is included and not printed is computed from the rate. The return itself is WP-18.

**Kind of cost.** EXPENSE, ASSET or MEALS. Meals are recognised by words of the supplier's name and the description and shown as such; the Owner can change it.

### FU-49 Reconciliation

**Ledger side.** The rows of the general ledger exports (GL_DETAIL). For each day and account the newest export that covers it counts. Rows of one day and one description are one posting; its cost or income, tax and other side follow from the role of each account. The role comes from the type and name in the chart of accounts, and the user can set it (`invoice_settings_set`): COST, INCOME, ASSET, TAX, RECEIVABLE, PAYABLE, BANK, SHAREHOLDER, NO_INVOICE (bank charges, interest, payroll, amortization, income tax, exchange) or OTHER.

**Matching.** Each document and each posting is used once. The passes run in this order, the nearest date first, and give the same result for the same data. Equal invoices of one party are interchangeable.

| Pass | A posting belongs to an invoice when | Result |
|---|---|---|
| ACCEPTED | the user accepted it; a match the user rejected is never made again | sure |
| REFERENCE | its text holds the reference `TFAI-…` of a correction instruction | sure |
| NUMBER | its text holds the invoice number, with the same amount or the party's name | sure |
| NAME | the amount is the same, its text shows a word of the party's name, and its date is from five days before to 45 days after the invoice | sure |
| PAYMENT_DAY | the amount is the same, and its date is the day of the statement line that settles the invoice | sure |
| TOGETHER | it has the sum of all invoices that one statement line settled, within five days of that line | sure |
| AMOUNT, NUMBER_ONLY, NEAR | only the amount and the date fit; only the number is there; or the name and the date fit and the amount differs by at most $5 or 5 percent | PROPOSED, waits for the user |

| Ledger result | Meaning |
|---|---|
| MATCHED | found, amount and tax agree |
| DIFFERENCE | found, with AMOUNT, TAX, DATE (more than seven days apart, unless posted on the day of payment), WRONG_YEAR, PERSONAL (a private cost stands on a cost account) or ACCOUNT (an asset stands on a cost account) |
| PROPOSED | probably found; accept or reject |
| MISSING | not in the ledger, although an export covers the date |
| INSTRUCTED | a correction instruction is on its way; it is closed by the next export that shows its reference |
| NOT_CHECKED | no export covers the date |
| NOT_NEEDED | personal cost, duplicate, or classed as needing no entry |

Every posting of the year on a cost, asset or income account is in one class: MATCHED, DIFFERENCE, PROPOSED, OTHER_YEAR (its invoice belongs to another fiscal year), NO_INVOICE_NEEDED (by the role of its account), ANSWERED (the user said that it needs no invoice), REVERSED (a posting and its reversal within 60 days) or LEDGER_ONLY.

LEDGER_ONLY is a problem: a posting without an invoice. The user can state that it needs none.

**Payment.** Bank and card lines are the proof of payment; no receipt is asked for. One line may settle several invoices of one party that follow each other in date, and several lines may settle one invoice. A line in CAD that shows a foreign amount settles the invoice in that currency. Results: PAID, PARTLY_PAID, UNPAID, OVERDUE, OWNER_PAID, PROPOSED (the amount fits, the name does not show), PAID_NO_LINE (the document says paid, the statements of that time are there, and no line fits) and NOT_CHECKED (the statements of that time are missing). The user can mark an invoice DISPUTED or WRITTEN_OFF; that word stands beside the payment state and never replaces it.

**Ageing.** The newest receivable or payable ageing dated in the fiscal year is compared with the invoices open on its date: AGEING_PAID (listed as open, but paid), AGEING_AMOUNT (another open amount), AGEING_MISSING (open, but not listed), AGEING_NO_INVOICE (listed, and no such invoice registered).

**Tie.** The income, or the cost and assets, of the ledger for the year is the sum of the classes above. It is added up a second time from the rows of the export themselves; a run that does not tie is refused (`E-INVOICE-TIE`).

### FU-50 Problems, answers, corrections and reports

**One command.** `invoice_reconcile(fiscal_year, side)` registers, checks and matches, keeps a new run only when something changed, and orders the report. Without `side` it does both. `invoice_list` shows the latest run: counts, problems, tasks and, on request, every invoice, posting, open instruction and kind of account. Without a year it takes the year last checked, else the present one, else the newest. It says STALE when a record changed since.

**Answers.** `invoice_answer` takes a list of 1 to 200 answers with one reason for all, or a reason for each. When an AI host gives it, the user confirms the whole list once in the web application. If one answer of the list is wrong, nothing is recorded and the refusal names its row.

| Question | About | Answers |
|---|---|---|
| LEDGER, BANK_LINE | an invoice and one posting or statement line | ACCEPT, REJECT |
| COST | an expense invoice | COMPANY, PERSONAL, MIXED with the business share in percent |
| KIND | an expense invoice | EXPENSE, ASSET, MEALS |
| REGISTRY | a supplier's number | REGISTERED, NOT_REGISTERED |
| NO_INVOICE | a posting | YES, NO |
| STATUS | an invoice | DISPUTED, WRITTEN_OFF, NORMAL |
| FINDING | a problem of the list, by its code | ACCEPT (it leaves the list), REOPEN |

An answer holds for later runs until another replaces it, and only as long as the document is the same.

**Corrections.** `invoice_correct` turns an invoice that is MISSING or has a DIFFERENCE into a ledger instruction, after the user's confirmation when an AI host asks: the complete correct entry with its date and balanced lines, the reason with the posting it replaces, and the reference for its memo. The cost account is given by the user or the AI host; tax, payable, bank and shareholder accounts follow from the kinds, and E-INVOICE-ACCOUNT names the kind that has none or several. The Owner posts it. The next export with the reference makes the result MATCHED; nothing else does.

**Reports.** 08 Income invoice register and 09 Expense invoice register, fiscal year, XLSX and PDF, in 50-Corp-Reports/YYYY: summary with the tie to the ledger, one row per invoice with its results, the problems, ledger postings without invoice, and the trace. Report 09 states the supported tax per invoice.

**Page.** Invoices, one page per company with both sides and the year, in English and Chinese: what to do now, one list of problems answered with one button, the corrections with their entries, the control total, every invoice, and the kinds of the accounts. The fields are F-180 to F-190 of the companion field rule table.

**Going back.** With a registered customer invoice or an answer of the user the migration is not reversed (`E-INVOICE-HISTORY`).

## 4. WP-17: office at home, vehicle, tolls and parking

The Owner drops the bills of the home, the 407 bills, parking receipts and the mileage report of a tracking app into 28. The system knows what each bill is for, takes the business share by area, computes the vehicle allowance by kilometre, and proposes one ledger entry for each month. The documents run through the same register, check, matching and list of problems as every other expense invoice (WP-13).

### FU-51 Settings of the home and the vehicle; what a bill is for

**Home.** `office_set` keeps, from a start date on: the rooms with their area in one unit (square feet or square metres) and their use (business, personal, or shared with a percent), an own percent of the user when it differs, an own share for a kind of cost, who pays the bills (the company or its owner), the rent (landlord, amount for a month, day, payer, what it includes, the lease as source), the names on the bills and the ledger account of each kind. Only a rented home is built; the costs of an owned home (mortgage interest, property tax) are not.

**Share.** Business share = business area / whole area, a shared room counted by its percent. The own percent replaces it and both are shown. A bill that covers several days takes the average of the shares in force on each of its days. Without a setting for one of its days no share is assumed (OFFICE_SHARE_MISSING).

**Vehicle.** `vehicle_set` keeps, from a start date on: whose vehicle it is (the owner's, the company's, none), its description, who pays tolls and parking, whether at least 90 percent of the kilometres are in Ontario, the business kilometres of a calendar year before the first report, names and accounts.

**A new version replaces nothing.** Each setting keeps its start date, its reason and who set it. Every version stays readable (OFC-011).

**Use of a bill.** RENT, ELECTRICITY, GAS, WATER, INTERNET, HOME_INSURANCE, OTHER_UTILITY; TOLL, PARKING, VEHICLE_COST. It is read from the words of the document whatever the provider; words of a vehicle go first, so that "gas" of a fuel station is not heating. The user's answer USE wins, NONE makes it an ordinary purchase.

### FU-52 Mileage

**Report.** Any CSV with a date and a distance is read when it arrives in 28, directly or as a member of a ZIP. TripLog is the first one; no software is required. The columns are known by their titles. Each trip keeps the date, distance and unit as written, beside the kilometres (1 mile = 1.609344 km). The original file stays untouched in custody.

**Nothing is guessed.** A report stays OPEN when the unit is not said, when day and month cannot be told apart, when a row cannot be read or when the file is not whole. `mileage_record` tells the system what is missing, or carries the trips of a PDF or paper report that an AI host read and the user confirmed. A row that appears twice counts once and is reported; a distance that does not fit the odometer, or a total that differs from the rows, is a problem of the list.

**Days covered.** The two dates above the table, or the days the user states; otherwise the whole months of the first and last trip. A later report replaces an earlier one for the days it covers. One report for each part of a calendar year is enough: a fiscal year that spans two calendar years takes two.

**Class of a trip.** PERSONAL or BUSINESS as the report says; UNRESOLVED when it does not. A place alone never makes a trip business. Unresolved trips are asked as one question for each group of the same words, answered once with TRIP.

**Allowance.** For an owner's vehicle: business kilometres of the month at the rate of the calendar year, the first 5,000 km of the calendar year at the first rate and the rest at the second one, also when the fiscal year changes in between. Rates are the limits of Income Tax Regulation 7306 for the provinces, each with its official page and the day it was read:

| Calendar year | First 5,000 km | After |
|---|---|---|
| 2024 | 70 cents | 64 cents |
| 2025 | 72 cents | 66 cents |
| 2026 | 73 cents | 67 cents |
| 2027 | 77 cents | 71 cents |

A later year waits for `vehicle_rate_set` with a page of canada.ca or of the laws of Canada. A month has an amount only when every day of its calendar year up to its end is known and none of its trips is open; otherwise it says HELD, MISSING, OPEN_TRIPS, NO_RATE or NOT_ENDED. No report is no figure.

### FU-53 Documents of a month and their problems

**Rent and allowance.** Nobody issues them each month, so the system makes the document itself: the agreed rent of a month, unless a rent invoice for that month is there, and the allowance of a finished month. Each has a fixed identity by company, kind and month; no month is ever proposed twice.

**Tax.** Home rent is exempt: no credit. The allowance holds 13/113 of tax when at least 90 percent of the kilometres are in Ontario (Excise Tax Act, section 174); otherwise 5/105 (CRA, GST/HST Memorandum 9-3). Tolls of highway 407 are exempt. Parking takes the tax its receipt shows and nothing when it shows none. Every credit goes through the checks of WP-13; a share of the cost gives the same share of the tax.

| Problem | When | Answer |
|---|---|---|
| OFFICE_NOT_SET | bills of a home, and nothing said about the home | the settings, or accept once for a company with its own premises |
| OFFICE_SHARE_MISSING | a bill for days no setting covers | an earlier start date |
| INCLUDED_IN_RENT | a utility that the rent includes | leave out, or count it |
| IN_ALLOWANCE | fuel, repair, insurance or lease of the owner's vehicle, which the allowance covers | leave out, or count it |
| NO_TRIP | a toll or parking on days a report covers and that show no business trip | accept with the reason, or private |
| PARKING_TAX_UNKNOWN | parking receipts without a word about tax, one line for all | accept |
| VEHICLE_NOT_SET, VEHICLE_RATE_MISSING, KM_BEFORE_UNKNOWN | the allowance cannot be computed | the settings |
| MILEAGE_MISSING | days without a report, asked when that part of the calendar year has ended | the report |
| MILEAGE_NOT_READ, MILEAGE_CHECK | the report is open, or its figures do not agree | the missing fact, or accept |
| TRIPS_UNRESOLVED | trips without a class | business with the purpose, or personal |
| TRIPS_NO_PURPOSE | business trips without a purpose, one line for all | accept, or a better report |
| COST_DOCUMENT_GAP | a hole in a series of at least three bills of one provider | the missing bill, or accept |

A cost with an open INCLUDED_IN_RENT, IN_ALLOWANCE or NO_TRIP counts nowhere twice: the first two are not needed in the ledger until the user counts them, the third is held back from the entry.

### FU-54 Ledger entry, work papers and page

**Payer.** The company's own payment is matched with the bank as every invoice. What the owner paid is OWNER_PAID and becomes a debt of the company to the owner. The allowance of the owner's vehicle is always owed to the owner. The system does not judge whether a cost is deductible or a benefit; the share is arithmetic, and the notes of the work papers name what the CPA decides (home office conditions, taxable parking or personal use for payroll).

**Entry.** `cost_entry` makes one balanced instruction for each month from what waits and has no open question: cost accounts by kind, GST/HST, and the shareholder account. The user confirms and enters it in the ledger. The next export with its reference closes all its documents at once; another amount is a DIFFERENCE for each. The same month has nothing left afterwards (`E-COST-NOTHING`).

**Reports.** 21 Office rent, 22 Utilities, 23 Vehicle parking and tolls, by fiscal year, XLSX and PDF, in 50-Corp-Reports/YYYY: totals by month, each document with supplier, service days, amount, tax, basis of the share, areas, ratio, business and private part, account and state of the entry; the versions of the basis; kilometres by month, every trip and the reports. They are ordered with the check of the expense side.

**Page.** Office and vehicle, one page per company in English and Chinese: what to do now, the entry of a month, the settings, rates, reports and the kilometres by month. Questions stay in the one list on the page Invoices. The fields are F-191 to F-204 of the companion field rule table.

**Going back.** With a setting, a mileage report or an answer about a use or a trip the migration is not reversed (`E-COST-HISTORY`).

## 5. WP-18: GST/HST return and refund

For each reporting period the system prepares the figures of the return from the invoices of WP-13, says what is missing, keeps what the user filed and follows the money until it is on the bank statement. The user or the CPA hands the return in. A refund is not a separate process: it is a return whose net tax is below zero.

### FU-55 Registration, method and rates

**Settings.** Registration, GST/HST account, effective date and reporting period are F-036 to F-040 of the settings. Without a registration there is no return (`E-GST-NOT-REGISTERED`); an incomplete one is named (`E-GST-SETTINGS`).

**Method.** The regular method applies until the user records another one with `gst_method_set`. An election that is only applied for changes nothing: the draft shows the other method beside it. A method starts on the first day of a reporting period (`E-GST-START`), not in a period that is filed (`E-GST-FILED`), and stays for a year at least (`E-GST-ONE-YEAR`). For the Quick Method the user states the kind of business (services, or goods bought for resale), that it is none of the kinds the guide excludes (`E-GST-EXCLUDED`), the sales of associated companies and the letter of the CRA from folder 29. Without a letter the method works and GST_METHOD_NO_LETTER stays in the list.

**Rates.** The 32 remittance rates of the CRA guide RC4058(E) Rev. 25 (date modified 2025-07-21, read 2026-12-24) by kind of business, rate at the place of the company and rate charged. For services in Ontario: 1.8, 8.8, 9.6 and 10.4 percent of sales charged at 5, 13, 14 and 15 percent.

**Limit.** Taxable sales with tax, with the associated companies, of the first four or of the last four of the five fiscal quarters before the period: one of the two at or below $400,000 is enough. The quarters the system does not know are counted and shown. Above the limit: GST_QUICK_LIMIT.

### FU-56 Periods and figures

**Periods.** Fiscal months, quarters or years from the registration on. Due one month after a month or quarter, three months after a year. A filed period keeps its days when the reporting period changes.

**Documents.** The register of WP-13 is the only source; a return keeps no second one. A sale counts by its invoice date. A credit counts when WP-13 says that the document supports it (section 3, Input tax credit), at the business share.

| Line | Regular method | Quick Method |
|---|---|---|
| 101 | sales without tax, whole dollars | taxed sales with tax, whole dollars |
| 103 | tax charged | sales by the rate charged x remittance rate |
| 104, 107 | adjustments the user recorded | the same; 107 also holds 1 percent of the first $30,000 of taxed sales of the fiscal year, when the method was in force at its beginning |
| 106 | credits of the documents | credits of capital assets, and the credit that belongs to a rate of zero |
| 109 | 103 + 104 - 106 - 107 | the same |
| 110, 114, 115 | instalments recorded, refund, amount owing | the same |

One rate applies to all taxed sales when at least 90 percent of them were charged at it.

**Credits of earlier periods.** A document that comes in after its period was filed gives its credit in the next return, until the return of the last period that ends within four years. A credit held by a filed return is never used again. The method in force on the day of the document decides, so tax from before the Quick Method stays claimable.

### FU-57 Checks of a draft

- **Held back**: each document whose tax is not in the return, with the reason and the amount at stake; sales without tax, with a wrong rate or written off.
- **Ledger**: tax on sales and tax credits of the documents beside the tax accounts of the ledger export; NOT_CHECKED without an export for the period.
- **Not confirmed**: readings that wait for the user.
- **Both methods** beside each other, and the limit of the Quick Method.

A check stops nothing. The draft says what it lacks.

### FU-58 What happened, and the account with the CRA

`gst_record` takes a list and records all of it or nothing: FILED, ASSESSED, PAID, REFUND, INSTALMENT, ADJUSTMENT, BALANCE (as the CRA states it) and VOID, which takes a record back with a reason. Nothing is overwritten. A payment or a refund can name its bank line, which gives day and amount and is used once (`E-GST-LINE-USED`). The page proposes the bank lines that name GST/HST, or the CRA with an amount that fits an open period.

**A filed return stays.** The figures of its draft are kept. When the documents say something else later, the difference is shown line by line (GST_CHANGED_AFTER_FILING): added, gone or changed sales, credits that are gone or changed. With `amend` the system drafts the changed return, which the user asks the CRA for. A return prepared elsewhere is recorded with its net tax; the system then does not know its credits and adds none from its period to a later return.

**Account.** One row for each movement: filed return, difference of an assessment with interest and penalty, payment, instalment, refund, and the balance after it. A balance the CRA states is compared with it (GST_BALANCE_DIFFERS).

| State of a period | Meaning |
|---|---|
| RUNNING, TO_PREPARE, OVERDUE | not ended; ended without a filed return; the same after the due date |
| PREPARED | a draft is there; it says when documents changed since |
| TO_PAY, REFUND_OPEN, SETTLED | filed or assessed, with an amount open to the CRA, to the company, or none |

Problems: GST_OVERDUE, GST_DUE, GST_PAYMENT_OPEN, GST_REFUND_WAITING, GST_CHANGED_AFTER_FILING, GST_ASSESSED_DIFFERS, GST_BANK_LINES, GST_BALANCE_DIFFERS, GST_METHOD_NO_LETTER, GST_QUICK_LIMIT.

### FU-59 Instalments, work papers and page

**Instalments.** Only for an annual filer whose net tax of the year before is $3,000 or more, a short first year raised to a full one: a quarter of it within one month after each fiscal quarter. A year that is not filed is taken from its draft and says so. Every other company gets no schedule.

**Work papers.** "GST-HST return to YYYY-MM-DD" in 40-CPA-Worksheets/YYYY: figures, sales, credits by supplier and one by one, held back, checks, Quick Method. "12 HST continuity" in 50-Corp-Reports/YYYY: by period, account with the CRA, changes after filing, instalments. XLSX and PDF, a new version only when something changed, every figure with its source and rule, marked "DRAFT - prepared for CPA review - not filed".

**Tools.** `gst_prepare`, `gst_record`, `gst_method_set` and `gst_list`. The method and the records wait for the confirmation of the user when an AI host proposes them.

**Page.** GST/HST, one page per company in English and Chinese: what to do now, the returns of the year, records and bank lines, account, method, instalments. The fields are F-205 to F-214 of the companion field rule table.

**Going back.** With a method, a draft or a record the migration is not reversed (`E-GST-HISTORY`).

## 6. WP-11: tax calendar, reminders and Todoist

This section details FU-30 of FSD 1.0. Its requirements TAX-026, TAX-027 and TAX-028 and their criteria stay as the acceptance criteria file of FSD 1.0 states them. FU-60 to FU-63 name the parts.

### FU-60 Rules, dates and changes

**Rules.** Seven rules: T2 return, corporate tax balance, corporate tax instalment, GST/HST return and payment, GST/HST instalment, T4 slips, T5 slips. Each has a version, the CRA page, the day the page was changed and the day it was read. A new version names its reason, and only the deadlines of that rule are worked out again.

**Facts.** The accepted settings, the recorded fiscal years, the GST/HST periods and records of WP-18, and the pay runs of WP-14. A fact that is missing gives no date. It is listed as a gap with its field, because a guessed deadline is worse than none.

| Deadline | Day |
|---|---|
| T2 return | 6 months after the tax year-end |
| Corporate tax balance | 2 months after the year-end; 3 months when the corporation is a CCPC, claims the small business deduction, and its taxable income of the year before is within the business limit |
| Corporate tax instalment | monthly or quarterly as the settings say, a month (a quarter) less a day after the start of the tax year; none in the first tax year of a new corporation |
| GST/HST return | 1 month after a month or a quarter, 3 months after a year |
| GST/HST instalment | annual filers only: 1 month after each fiscal quarter, when the settings say so or WP-18 finds a net tax of $3,000 or more |
| T4, T5 | the last day of February after the calendar year |

A period that ends on the last day of a month gives the last day of a month (guide T4012, chapter 1).

**A day is never moved.** On a weekend day or a holiday the page adds until when the CRA takes it as on time. The day itself stays.

**Window.** Deadlines from today to 15 months ahead. A deadline that does not apply is listed with its reason. Payroll remittances are not deadlines of this calendar (FU-30); the open ones of WP-14 are shown beside it and get the same reminders.

**States.** OPEN, DONE and NOT_APPLICABLE. A deadline is done by the user, by its task in Todoist, or by the record of a filed GST/HST return (`gst_record`). The last one opens again only when that record is taken back (`E-CALENDAR-STATE`). What the user or Todoist closed is not changed by a later calculation.

**Changes.** The database refuses a changed day or state without a line that says old day, new day and reason (`E-CALENDAR-REASON`). Deadlines that the settings do not give any more become NOT_APPLICABLE; nothing is removed.

### FU-61 Daily run and reminders

The Worker runs once a day at 10:00 UTC (5 a.m. in winter and 6 a.m. in summer in Toronto). For each active company with accepted settings the database works out the calendar again and writes the reminders into the Daily Log of the company (FU-39). A company that fails is logged as a fault (`E-CALENDAR`), and the others go on. Then the Todoist sync runs, and the automation agent is woken for the log lines that wait.

**Reminders.** 30, 7 and 1 days before a deadline, or up to six other numbers from 0 to 120, and once when it is late. A later reminder closes the earlier one, and all close when the deadline is done or its day changes. Once a week: decisions that wait for more than two days, and documents that an ended period lacks.

### FU-62 Page and tools

**Page Calendar**, one per company, in English and Chinese: what to do now, what the settings and records change, the deadlines with the way each day was worked out, its CRA page and its changes, what is done, what does not apply and why, payroll remittances, reminders and Todoist, and the rules. The fields are F-215 to F-218 of the companion field rule table.

**Home page.** Three matters come with this packet: deadlines and payroll remittances that are late or due within 30 days, the steps of the payroll that wait, and the questions the last check of each invoice side left open. A deadline that is late or due within seven days stands above the documents, a later one below the figures. Nothing is worked out again for the Home page: it shows what the last run stored.

**Tools.** `calendar_list`, `calendar_update`, `calendar_mark` and `calendar_set`. The last two wait for the confirmation of the user when an AI host proposes them.

### FU-63 Todoist

FU-30 (4) of FSD 1.0 applies. The interface is the Todoist API v1: `/sync` for changes, `/projects`, `/sections`, `/tasks` and `/tasks/completed/by_completion_date` for reading.

**Off until the user turns it on**, company by company. The token is the Worker secret `TODOIST_TOKEN`. The database is only told whether there is one.

**Project and section.** The project is called TaxFinanceAI. The sync uses the one with that name or makes it, so F-121 of the field rule table needs no choice. A company has one section, named by its short code (F-012).

**One run.** The run takes the lock `tfai-todoist-sync` and a lease of five minutes. It reads the project, tells the database what is there, receives the changes, sends them and reports the result, at most 60 changes at a time and five times in a run. No database transaction is open while Todoist is asked. The database decides every change; the Worker only carries it.

| What is found | What happens |
|---|---|
| no task for an open deadline | a task with the key `TFAI-DL-<id>`, due day, rule and CRA page |
| the day changed here | the task gets the new day and a comment with old day, new day, reason and source |
| the day changed in Todoist | it is set back, with a comment that TaxFinanceAI keeps the day |
| the task was completed in Todoist | the deadline is DONE |
| the task was opened again in Todoist | the deadline is OPEN again |
| the deadline is done or does not apply any more | a comment, then the task is closed |
| the user removed the task of an open deadline | a new one is made |
| a second task with the same key | the oldest stays; the other gets the comment "duplicate of <id>; not used" and is shown on the page |
| a task of another company in this section | shown on the page, never changed |

**Lost answers.** A new task keeps its command number until its outcome is known, and Todoist does not carry out the same number twice. The next run reads back whether the task is there before it asks again.

**Faults.** `SYNC_FAILED` with NO_TOKEN, AUTH, RATE_LIMIT, NETWORK, UNKNOWN_OUTCOME or REFUSED goes into the Daily Log of the installation and closes itself with the next complete run. The deadlines here are never affected.

**Going back.** With a calendar setting, a deadline marked as done, a Todoist task or a decision of the user the migration is not reversed (`E-CALENDAR-HISTORY`). Deadlines that were only worked out are no history.

## 7. WP-15: registers and the reports of 50-Corp-Reports

Requirements: SHL-001 to 005, 007 to 009 and 011, FA-001 to 006 and 008, INV-001 to 003, 005, 006, 008 and 010 to 012, TAX-004, TAX-012, TAX-020 and TAX-024 in part, PAY-008 rest. The ledger stays the book of record. A register keeps what a ledger cannot say: which asset, which person, which loan, until when, and by which document.

### FU-64 Registers

**One entry** is one fact of one kind with its evidence. An entry is never overwritten: a change is a new version with a reason, and an entry that was wrong is withdrawn, not removed. The same content said twice makes no second version.

| Kind | What it holds |
|---|---|
| ASSET | name, category, day and way of acquisition, cost, supplier, in service since, place, serial number, way of book depreciation, tax class as the CPA stated it, ledger account, disposal |
| DEFERRAL | prepaid cost, accrued cost, deferred or accrued income: party, amount, first and last day it belongs to |
| INVESTMENT | GIC, term deposit, savings, shares, fund, bond, linked note: institution, account, currency, cost, tax cost, rate, maturity, last value with its day, sale |
| LOAN | loan, lease, credit line, or money lent: party, principal, rate, payment, first payment, last stated balance |
| SHAREHOLDER | person or related company, ledger account of that person only, percentage, opening balance, reminder days, days to look for a series |
| MOVEMENT | what one posting on a shareholder account is |
| DIVIDEND | declared, paid, recipient, class of shares, amount, designation, resolution |
| PAYEE | whether a supplier needs a T4A |
| CRA | assessment, instalment, payment, refund, interest, penalty or balance of the corporate tax or payroll account; GST/HST has its own page (FU-58) |
| SLIP | a T5, T3, T5008 or other slip the company received: issuer, calendar year, boxes |

**Who confirms.** An AI host reads documents and proposes a batch. The user confirms the batch once. On the page the user enters or corrects an entry directly.

**Checks.** Type, range and length of every field, the fields a kind needs, and the rules between fields: nothing is disposed before it was acquired, a percentage total is at most 100, one ledger account belongs to one shareholder, and a currency other than CAD needs its value in CAD before the entry enters a total in CAD. Money is typed with a decimal point and kept in minor units.

### FU-65 Fixed assets, prepaid and accrued amounts (reports 01 and 02)

**Book depreciation** is a proposal for the CPA. Straight line: (cost less residual value) over the months of life, from the month the asset is in service, none in the month of the disposal. Declining balance: the yearly rate on the book value at the start of the fiscal year, by months in the first and in a short year, never below the residual value. NONE: no depreciation, for example land. Sums are rounded once per fiscal year on the cumulative amount, so the years add up to the total.

What the ledger already booked can be stated with its day; the calculation then goes on from there. Tax depreciation (CCA) is a different figure and stands in the CPA worksheets (WP-16). The register shows only the class that the user or the CPA stated.

**Checks.** A purchase that the invoice check (WP-13) put on an asset account and that no entry names is listed. An asset without an invoice is listed. The cost of the register is compared with the balance of each asset account.

**Prepaid and accrued amounts** are split by days over the period they belong to. The report shows for each entry what belongs to the years before, this year and later, and the entry the CPA may post at year-end.

### FU-66 Investments and slips received (report 03)

**Holdings** at the year-end by currency and type, with cost, value, difference and the day of the value. A value older than the last statement month is marked as old, and never shown as a market price. Cost, book value, tax cost and value stay four figures. A change in value is not income.

**Slips.** Files in 25-Tax-Form are read by the AI host, the user confirms the batch. Boxes follow the CRA pages for the T5 (modified 2025-12-05), T3 (2026-05-12) and T5008 (2026-05-19), read 2026-12-24.

**Comparison** per calendar year of three sources: income boxes of the slips, income posted on the ledger accounts for interest, dividends and investment income, and the receipts on the bank statements that name the issuer. A difference is a question, not a correction. Income without a slip and a slip without income are listed. Banks need not issue a slip for small amounts, so income without a slip is never called an error.

**Fiscal year.** A slip covers a calendar year. For a fiscal year that is not the calendar year its amount is split by days and marked as an estimate; the ledger holds the exact amounts.

**Interest not yet received** on a GIC, term deposit, bond or note is estimated by days from the stated rate, as a question for the CPA. The CPA decides the tax treatment.

### FU-67 Loans and leases (report 04)

A schedule by the stated principal, yearly rate, payment and rhythm: interest of a period is balance times rate over periods per year, the rest is principal, the last payment closes the balance. A stated balance of the lender replaces the calculated one from its day on. The report shows the balance at the start and the end of the year, interest and principal of the year, payments of the next twelve months, and the difference to the ledger account. A credit line has no schedule. A lease without a rate lists its payments only: interest, principal and balance stay empty. It ends with its number of payments or with a stated balance of zero; without either it goes on, and the forecast says so. Any other loan without a rate counts as free of interest.

### FU-68 Shareholders, owner-paid expenses and dividends (reports 05, 06 and 07)

**Account per person.** The movements are the postings on the ledger account of the person, in the order of the days. The balance is what the company owes the person; below zero the person owes the company. Without an exported ledger there is no movement, and the report says so.

**What a movement is.** The nine words of SHL-002. The description gives a proposal; only the user's answer counts, and an open one stays UNRESOLVED.

**Repayment day.** Money that a person owes gets the day "one year after the end of the tax year in which it was advanced" (SHL-011; Income Tax Act 15(2.6)). Every day on which the balance falls below zero, or further below, makes an amount owed with that day. A credit repays the oldest amount first. The CPA confirms the order, the exceptions and any inclusion in income; the report concludes nothing.

**Warnings.** Each open amount is a deadline of the calendar (FU-60) with the reminder days of the person, 90, 30 and 7 when nothing else was set. So it stands on the Home page, in the Daily Log and in Todoist. The task names neither the person nor the amount. A new advance soon after a repayment (30 days, can be changed) of at least half its size is listed as a possible series of loans and repayments. A person who owes the company also gives the question about a deemed interest benefit (SHL-004). A balance the company owes gives no warning.

**Owner-paid expenses.** From the invoice check: receipts paid by the owner, and what was posted and paid back. The amount enters the account of a person through the ledger only.

**Dividends.** Final only with a resolution on file, a declaration day, the recipient, the class, the amount and the designation. What is missing is listed. Each dividend is compared with the ledger and the bank. T5 drafts come with WP-16.

### FU-69 Customers, suppliers and recurring payments (reports 10 and 11)

**Totals per party** for the fiscal year: documents, amount without tax, tax, open, share of the total. A disputed invoice stays open; one that is written off does not. A party with more than a quarter of the total is marked.

**T4A question.** Per calendar year, suppliers with more than $500 paid, without tax. A payment in part, or in the currency of the invoice, counts for its part of the invoice. The CRA asks for a slip (box 048) for services, not for goods, also when the payee is a corporation (pages read 2026-12-24). The system does not know what was a service: the user answers per supplier once. No answer keeps the question open. A payee outside Canada is a question for the CPA (T4A-NR).

**Recurring payments.** Bank and card lines with the same payee at a steady interval: weekly, every two weeks, monthly, quarterly or yearly, three times or more (yearly: twice). Shown: last amount, change of the price, next expected day, and payments that stopped.

### FU-70 CRA accounts, reconciliation, foreign currency (reports 13, 16 and 18)

**CRA accounts.** Corporate income tax from the register, payroll from the pay runs and their payments, GST/HST from FU-58. For each: what was assessed or owed, what was paid, the balance, and the last balance the CRA stated with the difference.

**Reconciliation summary.** Every bank and card account by month: state of the reconciliation, closing balance of the statement and of the ledger, what is unexplained, and months without a statement.

**Foreign currency.** Every bank and card line and every invoice in another currency with its rate, the day and source of the rate, its value in CAD, and the exchange difference. A line without a rate is listed, not filled in.

### FU-71 Monthly results and the 13-week cash forecast (reports 19 and 20)

**Monthly results.** Income, cost and result by month from the ledger export, by the type of the account, beside the same month of the year before; the bank balance at each month end from the statements. A month outside the export is empty, not zero.

**Forecast.** From today, 13 weeks. Start: the last closing balance of every bank account in CAD with its day; payments due between that day and today are taken as made and stand in the first week. The day is that of the account the payment comes from, when the statements show it; an account whose statements stopped two months before the others does not count otherwise. In: open income invoices on their due day, late ones two weeks from now. Out: open supplier bills, recurring payments that no bill or loan covers (one open bill covers one payment of about its amount, a difference of up to half; a loan covers a series of its own payment, with up to 20% on top for HST), payroll remittances, GST/HST that is due, loan payments, dividends with a day of payment, the balance of the corporate income tax with the CRA, and the balance of a card in two weeks, less what the bank shows as paid to it since its last statement. Disputed invoices are left out and counted. Each amount names its source. A late payment and an unknown amount are assumptions and are listed. Only the fiscal year that holds today has a forecast.

Both reports are management estimates and are marked so.

### FU-72 Page, tools and problems

**Page Registers**, one per company, in English and Chinese. For the chosen fiscal year: the open questions first, then one part per kind with its entries and a form for a new one, files in 25-Tax-Form and 29-CRA-Notices that no entry names, and proposals from the invoices. A document is chosen from the files the company already has; files of the payroll folder are not offered. After a refusal the form opens again with what was typed. Fields: F-219 to F-312 of the companion field rule table.

**Tools.** `register_set` takes a batch and waits for the confirmation of the user when an AI host proposes it. `register_list` reads. The reports are ordered with `output_request` like the others.

**Problems** are listed once, together: asset or slip or CRA letter without an entry, movement without an answer, amount owed that is due, possible series, dividend without a resolution or designation, income without a slip and the reverse, investment that matures in 30 days, old value, missing value in CAD, supplier without an answer for the T4A.

**Going back.** With an entry in a register or a decision of the user the migration is not reversed (`E-REGISTER-HISTORY`).

## 8. WP-16: 40-CPA-Worksheets, the T2 draft, the CPA package and the archive

Requirements: CLS-002, CLS-003, YIN-011, AR-010 rest, FA-003, FA-006, FA-007, FA-008 and FA-009 rest, SHL-006, SHL-007 rest, TAX-001, TAX-003 to 005, TAX-009 to 011, TAX-016 to 021, TAX-023 and TAX-025. Every paper of this section says "DRAFT - prepared for CPA review - not filed". The system calculates; it decides no status, election, designation or claim. The CPA files.

### FU-73 What the CPA decides, and the rates

**Answers for the tax year** are entries of the registers (FU-64), with the same form, versions, evidence and tools:

| Kind | What it holds |
|---|---|
| TAX_YEAR | one per fiscal year: CCPC all year, associated corporations, personal services business, all establishments in Ontario, business limit after assignment, taxable capital, passive income of the group in the year before, active business income when the CPA sets it, losses and donations to use, whether the CPA wants the largest CCA, perfect compliance for instalments |
| TAX_BALANCE | GRIP, LRIP, eligible and non-eligible RDTOH, CDA, non-capital loss, net capital loss, donations: amount, day, year of origin, and where it comes from |
| CCA_CLASS | one per class and fiscal year: UCC at the start and the claim, each only if the CPA gives it |
| TAX_LINE | one per fiscal year, form and line: the filed or assessed amount |
| ASSOCIATE | associated or related corporation, business number, allocated limit |
| RETURN | a return or slip set per year: not needed, prepared, filed by the CPA, accepted, rejected, amended |

A balance is final only when its source is the filed return, an assessment or the CPA. An estimate, also of the cost of a class or of a claim, stands as an open question and is not used in the tax calculation.

**Confirmation required.** Without an answer on CCPC, associated corporations, personal services business, establishments and the passive income of the year before, no figure of tax is shown. An associated corporation also needs the allocated business limit. The place says CPA_CONFIRMATION_REQUIRED and names what is missing. The worksheets up to net income for tax purposes do not depend on the status and are shown.

**Rates** are a list with first day, last day, value, source address and the day it was read. A rate that changes inside a tax year is weighted by days. A tax year with a day outside the list is marked UNSUPPORTED: the worksheets are written, the tax is not calculated. The list covers tax years that begin on or after 2022-04-07 and end by 2027-12-31. An establishment outside Ontario is UNSUPPORTED as well.

### FU-74 Trial balance, general ledger and adjusting entries

**Trial balance** at the fiscal year-end from the ledger export of that day, with the GIFI code of each account and whether the code came from the export or from the user, as XLSX, CSV and PDF. Debits equal credits, or the paper says by how much they differ. An export of another day is named with its day and is an open question.

**General ledger detail** by account, as XLSX and CSV: day, description, debit, credit. The rows are split over sheets of 20,000 rows. A year that does not fit in one file (more than 30,000 rows) is not cut: the paper names the export in the evidence part instead.

**Adjusting entries** in two parts: the entries the CPA gave (WP-06), with their state in the ledger, and the proposals of the system: depreciation, prepaid and accrued amounts, office and vehicle costs, invoice corrections. An accrued income and its later settlement stay two facts. A closed year is not changed: a later finding stands as a proposed correction in the year in which it was found.

### FU-75 Capital cost allowance (Schedule 8)

One line per class, and one line per vehicle of class 10.1. The columns follow the schedule: UCC at the start, additions, disposals at no more than cost, the immediate or first-year factor, the half-year rule, the rate, recapture, terminal loss, the claim and the UCC at the end.

**Start.** The UCC the CPA gives, else the end of the year before when it was calculated here, else zero only when no asset of the class is older than the year. Otherwise it is an open question and no claim is worked out for the class.

**Additions** are assets of the register that are available for use in the year. An asset without the day of use is not counted and is listed. An asset without a tax class is listed; the system proposes no class. Classes 13 and 14 follow the life of the lease or right and are left to the CPA, and so are the classes for zero-emission vehicles, manufacturing and energy equipment.

**Rates and factors** belong to the class and to the days of acquisition and first use. A class or a day that the list does not know is listed as unsupported. A measure that is announced but not enacted (2026-09-15, first-year deduction for most property) is named as a question and never applied.

**Claim.** The largest amount, a stated amount up to it, or none, as the answer for the year says; without an answer the largest amount is shown as a proposal. A short tax year is counted by days.

### FU-76 T2 draft, comparison with the filed return

**What applies.** Each schedule is APPLICABLE, NOT_APPLICABLE or UNCERTAIN, with the reason, from the facts of the company: 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 23, 50, 53, 55, 100, 125 and 141, and Ontario 500 and 510. Schedules the system does not know are named as not checked.

**Schedules 100 and 125** are the trial balance by GIFI code, with the entries of the CPA that are not in the ledger yet. Assets equal liabilities and equity with the result of the year, or the difference is shown. An account without a code stands in the list of questions, never in another code.

**Schedule 1** begins with the net result after tax. Added: income tax, book amortization, half of meals and entertainment, donations, book losses, taxable capital gain, recapture. Deducted: book gains, CCA, terminal loss. The tax-only adjustments of the CPA follow with their text. Which GIFI code gives which line is part of the paper.

**Calculation.** Taxable income after the losses, donations and dividends to use, a loss up to the income that is left and donations up to 75% of net income; the federal tax with abatement, small business deduction, general reduction and the refundable tax on investment income; Part IV tax; the dividend refund; the Ontario tax with its small business deduction. The business limit is reduced for a short year, for taxable capital and for passive income; Ontario follows the first two only. Each step is a row with its rule. Instalments and payments come from the entries of the CRA account.

**Filed return.** Lines typed from the filed T2 or read by the AI host and confirmed are compared with the figure calculated here: form, line, filed, calculated, difference and state: EQUAL, ROUNDING (one dollar or less), DIFFERENT, NOT_CALCULATED or NOT_FILED. No difference is hidden and no filed line is changed. An assessment is compared the same way, by its own tax year, never by the day of the letter.

### FU-77 Slips, returns and instalments

**T5 drafts** per calendar year and recipient from dividends that are final (FU-68): boxes 10 to 12 or 24 to 26, type of recipient, summary. The taxable amount and credit are left empty for a corporation. A dividend that is not final gives a line in the open points and no slip. The social insurance number of the recipient is not known to the system and stays a marked empty field for the CPA.

**T4A drafts** per calendar year for suppliers answered YES: box 048, summary. No answer gives an open point. A supplier outside Canada is a question (T4A-NR).

**Register of returns** per year: T2, GST/HST, T4, T4A, T5, T4A-NR and NR4: whether it applies and why, the due day, the draft, and the outcome that the user or the CPA states. Only that answer says "filed".

**Instalments of the next year.** Whether they are required (the federal and the provincial tax are each tested against $3,000, in the year and in the year before; the first tax year, the one of the incorporation, has none), the three bases with their amounts and due days, monthly, and quarterly when the conditions are met. The first two years of tax come from this calculation or the filed lines. The lowest base is not chosen; the CPA chooses.

### FU-78 CPA package

**One action.** "Prepare CPA package" for a company and fiscal year writes every paper of 40-CPA-Worksheets, brings the reports of 50-Corp-Reports that belong to it up to date, then writes the index, and last the ZIP. A paper that is up to date is not written again. The parts:

| Part | Contents |
|---|---|
| A Index | contents with version, reason of every absent paper, open questions, coverage, SHA-256 of every file |
| B Ledger | trial balance, general ledger detail, adjusting entries |
| C Reconciliations | bank and card, customers and suppliers, shareholder accounts, investments |
| D Schedules | fixed assets, prepaid and accrued amounts, loans, foreign currency |
| E T2 draft | worksheets, CCA, comparison with the filed return |
| F Other returns | register of returns, GST/HST, T4, T4A and T5 drafts |
| G Next year | instalments and the days of the calendar |
| H Evidence | index of source documents, and the documents themselves in ZIP files of their own |

**Order and safety.** The step from papers to index to ZIP happens in the database when the agent asks for work. The agent reads each member by its file id, compares its SHA-256 with the record and stops the ZIP when one differs; the next order of the package then writes its own papers anew. Any other file (a timesheet, a payslip, a GST/HST return, a report that only the archive holds, a source document) is put back by the user from its versions in Google Drive. Documents go in byte for byte, by category, up to 40 MB or 100 files in one ZIP; the next ones follow in another. The private employee list is never a member. The T4 drafts hold social insurance numbers, so the index says that the package is for the CPA only.

**Close checklist.** A finished package satisfies the item CPA package of the year (CLS-001), so the year can become CPA_PACKAGE_READY.

**Private.** Files of the folder 26-Timesheet-Payroll are listed, not packed.

**Absent.** A paper that does not apply, has no data or could not be written stands in the index with the reason. The package is never called complete while a paper is missing for want of data.

### FU-79 Archive, page and tools

**A closed year.** Its papers can be written again, but a paper that differs is a new version with its day; the package of the year and the archive keep the earlier one (CLS-002, FA-008).

**Archive of a closed year** on request only, and only when the year has the state FINALIZED. The final papers of 40 and 50, the index and the checksums are copied into one ZIP in 90-Archive/YYYY. Nothing is moved or removed; the originals stay where they are, and the index names them. A later correction makes a new version beside the old one.

**Kept until.** Six years after the end of the last tax year the records relate to. The index names the day for this year and says that share records and papers of long-term property are kept longer.

**Page CPA**, one per company, in English and Chinese: the fiscal year, what is missing, what applies, the figures of the T2 draft in one table, the state of the package with links to the files, and the two buttons. The answers of FU-73 are entered on the page Registers. Fields: F-313 to F-354 of the companion field rule table.

**Tools.** tax_worksheets gives the same to an AI host. cpa_package orders the package or the archive.

## 9. WP-07: AI tasks, handover between assistants, packages, instructions and the contract of the tools

Requirements: AI-001, AI-010, AI-012, AI-013, AI-014, AI-018, AI-021 to AI-024, AI-026, AI-029 to AI-033, SKL-001, SKL-002, SKL-005, SKL-008, NFR-018 and NFR-019. The units are FU-6, FU-12, FU-22 and FU-23 of FSD 1.0 with Annex B sections 7, 15, 25 and 26; their criteria in `TFAI_FSD_1.0_Acceptance_Criteria.csv` apply unchanged. This section says how they are built and where the build differs.

### 9.1 The task (FU-6)

A task holds everything the next assistant needs: company, period, purpose, the package and its version, the sources with their SHA-256, the rules and the version of the instructions at the start, the last checkpoint, the records it made, the steps outside the system, the open exceptions, the limits with what is used, and the history. `task_get` returns all of it. A chat history is never needed.

| State | Meaning | Goes on with |
|---|---|---|
| OPEN | created, or opened again | `task_run_start` |
| RUNNING | one assistant works, until the deadline | `task_checkpoint`, `task_switch_provider` |
| WAITING_OPERATOR | only the user can answer the question | the answer (`task_restart`, or the page) |
| TIMED_OUT, CANCELLED | stopped; what it made stays | `task_restart`, one attempt more |
| DONE | finished with an outcome and a checked output | nothing |

**Checkpoint.** Six lists that are always sent and may be empty: done, pending, assumptions, unconfirmed, open issues, evidence. Each checkpoint sets the deadline again.

**Write control.** Every tool that writes for a company passes one gate in the database, before the tool runs and in the same transaction. A write that names a task carries the task version and a key. Under the lock of the task the gate checks in this order: state, deadline, version, pins, limits, records that wait for a check, steps of unknown outcome. A refusal is an answer, so its audit record `TASK_STALE_REJECTED` stays. After the write the task version is one higher and the answer is kept under the key; the same key with the same input gets the first answer again.

**Records.** A proposal, reading, supplier document, workpaper, workpaper line or reconciliation made by a task belongs to it. While the task is open, running or waiting, a host writes to such a record only through the task (`E-TASK-CONTEXT-REQUIRED`). The user's own pages need no task. A switch, a stop, a time-out and the end raise the version of every record that is still open, so a result worked out before is refused with or without the task. After a switch or a restart the next assistant looks at each open record again and names it in `checked_records` before it uses it. A new version of the package marks the records the same way; the task itself goes on with the version it began with.

**Steps outside the system.** The assistant announces a step with a key before it does it; `proceed` is true once. A lost answer is recorded as UNKNOWN and blocks the record it concerns, the steps that depend on it and the end of the task, for every caller. The user or an assistant looks at the other system and records what happened. Nothing is repeated on its own. Another task goes on.

### 9.2 Packages (FU-22)

Five packages come with the release: bills and receipts, statements, a month against the ledger, a payroll, the year for the CPA. A package names purpose, input and output schema, the checks of the database it rests on, its tools, dependencies, evidence, exceptions, sample outputs and limits; `SKILL.md` holds the text for both assistants. A task can use only the tools of its package (`E-SKILL-TOOL`), and it ends only with an output that fits the schema (`E-SKILL-OUTPUT`).

An assistant can write a new version: another text, fewer tools, lower limits, more samples. The database tests the exact content: all fields present, every tool and check exists, not wider than the release, each sample passes or fails as it says. Only the user puts a version into use, on the page, after a passed test and with the changes shown. The version before stays in use until then. The five packages are put into use per company with one button.

### 9.3 Instructions (FU-12)

The instructions are the lines of the temporary requirements (FU-38). The version is the number of the last line the reader may see; every earlier version can be read again. They reach an assistant in three ways: in the text the server sends when it connects, as the resource `tfai://instructions/current` (with `/<company>` for one company), and with `instructions_get`. A task keeps the version it started with; `task_get` and `worklist` name the current one.

A line for all companies holds no company name, no run of six digits, no amount of money and no e-mail address (`E-INSTRUCTIONS-COMPANY-DATA`). No line holds a credential (`E-INPUT-CREDENTIAL`). A line gives no permission: no function that decides reads it.

### 9.4 One contract for every tool (NFR-019)

The database holds the parameters of a tool and their types and gives the JSON Schema. `tools/build_contracts.py` writes one file per tool to `contracts/tools/` and the part the Worker needs; `--check` compares them. The schema goes into the digest that the Worker compares with the database at every call, so a changed parameter without a new Worker stops the service instead of failing silently.

### 9.5 Page AI tasks

In the menu, in English and Chinese: what waits for the user (a question, a step of unknown outcome, a time-out), all tasks, one task with everything the next assistant gets, the packages, the instructions. The user answers, records how a step ended, stops a task, opens it again and puts packages into use. The Worklist names the number of tasks that wait. Fields: F-355 to F-362.

### 9.6 Differences from FSD 1.0

| FSD 1.0 | Built | Reason |
|---|---|---|
| Annex B section 7 reuses `tfai_task`, `tfai_task_run`, `tfai_task_checkpoint` | Own tables `tfai_work_*`; the R0 tables and their rules stay | The R0 records belong to the frozen provider runtime, whose constraints do not fit a task without a run |
| Annex B section 15: a file, later a Google Doc, imported by the agent | The lines of the temporary requirements, which the agent copies into the Google Doc "Temporary Requirements" | The Owner's order of 2026-12-24 made these lines the place for run-time instructions, written by the AI. Two sources would contradict each other |
| Fields `issue_ref` and `absorb_by` of an entry | Not kept as fields; an absorbed line names the release | Follows from the line above |
| Contract files as the source, the database compared with them | The database is the source, the files are generated and compared | One definition where the rule is enforced |
| Refusal codes `E-STALE-VERSION` and `E-VER-STALE` for an old record version | `E-VER-STALE` | The code R0 already uses |

**Going back.** Once a company has a task or a package for the assistants, the migration is not reversed (`E-HANDOFF-HISTORY`).

## 10. WP-09b: the complete recovery and its drill

FSD 1.0 FU-7 and FU-8 and TFAI-BDR-S3-001 §11 and §12 stay as they are. WP-09a built the sets and steps 1 to 11; this packet adds steps 12 to 17, the measurement and one record. The commands are in the runbook, section 8.4.

**What is new.**

- `tfai_recovery_run` leads through the steps and keeps one drill file. Steps 13 to 17 read only the restored database, in read-only transactions, as the Operator. The answers hold ids, hashes and counts.
- **Lineage (NFR-006).** One query gives, for 20 transactions of each company, the source file with its SHA-256, the statement, the transaction, the business event, the versions of the proposal and the approvals. Transactions with an approval come first; the rest is chosen by a hash, so the same ones are taken every time. The record made before the loss is compared field by field.
- **Results.** The balance of every statement is added up again from its lines. An approval must carry the hash of the version it approved. The stored result of every report, return and invoice comparison must have its recorded hash, and the last reconciliation of each account and month its recorded input.
- **Unknown outcomes.** Approved entries that may have been posted after the set was made, posted entries that were not verified yet, steps of a task that are waiting or unknown, open tasks, outputs and intakes.
- **Intake.** A dry run by the SHA-256 of the files. Nothing is registered.
- **Mark.** `<set>.RESTORE_VERIFIED.json` is written only when steps 1 to 17 passed. The retention rule keeps the newest marked set.

**Correction: the user can sign in again after a restore.** A restore revokes every connection. Until now a revoked connection kept its Google identity for good, so the same account could not be bound again and nobody could enter the restored installation. Now the Operator binds the same identity to the same account again. The connection is new, so a token from before the loss stays without effect. An identity that is in use, or that belonged to another account, is refused as before.

**Going back.** Once an identity was bound again, the migration is not reversed (`E-RECOVERY-HISTORY`).

## 11. WP-10: one company through the whole release

WP-10 adds no function. `tests/test_wp10_end_to_end.py` takes one synthetic company through all packets of R1: registration, statements with a missing month, opening balances, reconciliation in CAD and USD, a correction in the ledger, the adjustments of the CPA, one bill twice, a task that goes from one AI host to another, a report, the separation of two companies, the loss of the database, its recovery from Google Drive, and a second intake that creates nothing.

The run found two errors of earlier packets. Both are corrected here.

- **The month after a correction (WP-05, WP-06).** A correction request that was verified in the ledger closes the bank line it corrects. The next run of the month took the closed line over, so the new ledger entry found no line and stood as an open entry with an unexplained difference of its whole amount. Now the line is not taken over when an entry of the same amount within 3 days waits for it. The two are proposed as an exact match, and the user confirms it like every other match. A line that the user closed in words is taken over as before.
- **The end of a drill (WP-09b).** When the last company is released, the installation is a normal one again, and step 17 and the end of the drill refused it. An installation with one company could never finish its drill. Now the steps read every database that was restored from the set of the drill.
