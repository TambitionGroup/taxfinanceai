# TFAI-NVR-001 — Requirements recorded for the next major version

| Field | Value |
|---|---|
| Document ID | TFAI-NVR-001 |
| Revision | 0.4 (2026-12-25) |
| Maintained by | Claude (builder) |
| Status | RECORD of the Owner's message of 2026-12-24 18:00 UTC, with the builder's sizing. It authorizes no work. The small parts are authorized separately by the Owner's choice of 18:08 UTC (section 7) |
| Code read for the sizing | `main` at `58b343a` and the open packets up to `4daf997` (WP-07, WP-09b, WP-10) |

## 1. The Owner's order

"If these items are big work, write them down and do them in the next major version", followed by five items. Later order: TFAI-DEC-R1C-001 (OD-116) builds the choice of all years or one year on the pages Inbox, Processed and Invoices, a shared Inbox of the client registered by its folder address, and the checks of a whole year. The rest stays recorded here.

The Owner writes in Chinese; every quotation here is an English rendering, and the message itself stays in the project thread.

"Next major version" is read as the first version after all R1b packets are in production. Its place in the release roadmap is decided when the Owner authorizes its scope. Numbers OD-111 to OD-115 are reserved here and are entered in the Owner Directive Register (TFAI-ODR-001) after pull request #64 is merged.

**Sizing rule.** An item is large when it changes read functions of the database across several pages, the custody or company isolation rules, or an earlier Owner decision. An item is small when it uses what the tools already return, or changes one component without a database migration.

| No. | Owner's item (English rendering) | Size | Place |
|---|---|---|---|
| OD-111 | Should the whole PWA be designed with All or YYYY, two ways of display | Large | Next major version |
| OD-112 | The company folder and its subfolders may be shortcuts that point to a Drive folder shared by the customer | Large | Next major version |
| OD-113 | The Inbox page shows its content by subfolder | Small | Small update after the open R1b packets |
| OD-114 | 30-Processed gets a folder level YYYY | Small, needs a new paste of the agent script | Small update after the open R1b packets |
| OD-115 | Home shows six areas: office rent, vehicle, reconciliation, payroll, CPA worksheets, corporate reports | Split: cards and links small, one reconciliation across all sources large | Cards in the small update; the rest in the next major version |

**Fiscal year.** The Owner added at 18:09 UTC: "Every one-click generation must be by fiscal year, otherwise it has no meaning." In this document YYYY is therefore the fiscal year, named by the year in which it ends, for every item and every button. The builder's reading, told to the Owner: only the T4, T4A and T5 slips stay by calendar year, because the CRA requires it.

## 2. OD-111 All or one year, on every page

**The item.** "Should the whole PWA be designed with All | YYYY, two ways of display"

**Reading.** One switch in the page frame with two ways of display: All (every year) or one year YYYY. The choice stays while the user moves between pages. The Owner asks whether this should be done; the builder recommends it.

**Today.**

- Costs, invoices, GST/HST, registers, CPA and payroll show one year at a time, each with its own year buttons. The tools behind them return one year for each call.
- Confirmation, Worklist, Decisions, Workpapers, Inbox, Calendar and AI tasks have no year. Their tools take no year as input.
- The year has two meanings. The ledger, costs, GST/HST, registers and the CPA page use the fiscal year. The page Payroll uses the calendar year at the commit read; its correction to the fiscal year is separate work that follows the rule in section 1.

**Why it is large.** About twelve read functions need a year or an all-years form, every page changes, and totals over several years need a rule.

**To design.**

1. YYYY is the fiscal year by the year it ends in, as in 40-CPA-Worksheets/YYYY and 50-Corp-Reports/YYYY. Payroll follows it too. Only the T4, T4A and T5 slips are by calendar year, and their page says so. A rate that the CRA sets by calendar year is applied by the date of each entry inside the fiscal year.
2. An open question never disappears because another year is chosen: the page names how many wait in other years.
3. Under All, amounts stand by year beside each other. A sum over years is shown only where it has a meaning.
4. An action that writes for a year asks for the year under All.

**Acceptance (draft).** With a synthetic company of two fiscal years: the chosen year stays on every page; All shows both years; each page's figures for YYYY equal the figures of its tool for that year. Negative: a year outside the settings is refused, and no open question of the other year is hidden without a count.

## 3. OD-112 Shortcuts to a Drive folder shared by the customer

**The item.** "The company folder and its subfolders support shortcuts that point to a drive shared by the customer"

**Today.** Shortcuts are not followed. A shortcut in the Inbox is refused as a type that cannot be read (`E-VERIFY-TYPE`), and a file or folder in a shared drive is refused (`E-VERIFY-CHAIN`). The database accepts a document only when its complete chain of parent folders leads to the registered folder of that same company. The output folders are written only when the company folder lies in TaxFinanceAI.

**Fact from Google.** A shortcut is a file of its own that holds the id of its target (`shortcutDetails.targetId`). It breaks when the target is deleted or the user loses access to it ([Google Drive API, shortcuts](https://developers.google.com/workspace/drive/api/guides/shortcuts), page of 2026-09-03, read 2026-12-24).

**Risks.**

| Risk | Effect | Proposed rule |
|---|---|---|
| A shortcut points to the wrong customer's folder | Documents of one company reach another | The target is registered by its id, shown to the user and confirmed once. One target belongs to one company only. A changed target stops the intake until it is confirmed again |
| The customer changes, removes or stops sharing | Evidence is lost | Every accepted document gets a verified copy in the Owner's own 30-Processed, as today. The copy is the evidence |
| The system writes into the customer's Drive | Payroll data, tax drafts and reports become visible to everyone the folder is shared with | Shortcuts serve reading only: the Inbox and its subfolders. 30, 40, 50, 70 and 90 stay real folders in the Owner's Drive |
| The customer adds files or folders at will | Unwanted or very many files | The limits on depth, number and size stay. A shortcut inside a target is not followed |

**Open for the Owner when this is planned.** The proposed rule answers the item for the Inbox only. A company folder that is itself a shortcut would put the output folders into the customer's Drive; the builder advises against it.

**Why it is large.** It changes the custody and isolation rules of H-2, the registration of folders, the agent, the set-up of a company and the recovery. It needs tests with two Google accounts.

**Acceptance (draft).** With two synthetic companies and a second account: a file in a shared target is registered for the right company and copied into its own 30-Processed. Negative: a target of another company, a changed target, a removed share and a shortcut inside a target are each refused with a message, and nothing is written into the shared folder.

## 4. OD-113 The Inbox page by subfolder

**The item.** "The Inbox display is to be arranged by subfolder"

**Today.** The page has one table with the counts per folder and, below it, one long list of documents with the folder as a column. `intake_status` already returns the folder of each document.

**Change.** The documents are grouped under year and subfolder (for example 2026, 21-Banking), each group with its counts, closed at first and open when a document in it failed. Documents directly in the Inbox form their own group. Only `worker/src/inbox_view.js` and its Chinese sentences change; no migration.

**Acceptance.** Every document of the last request stands in exactly one group, and the counts of the groups add up to the counts of the request. Negative: a folder name with HTML in it is shown as text.

## 5. OD-114 30-Processed by year

**The item.** "Below 30-Processed, add a YYYY folder level"

**Today.** The agent puts every copy directly into 30-Processed. The database accepts a copy at any depth below the registered Processed folder (`tfai_intake_chain_reason`), so a year folder needs no migration.

**Change.** The agent (`agent/k4/intake.js`) makes and uses 30-Processed/YYYY at the four places that write a copy. Before it writes, it looks for an earlier copy in the year folder and directly in 30-Processed, so that no second copy is made.

**Rules.**

1. YYYY is the year folder of the Inbox the document lies in. A document without one stays directly in 30-Processed: its content is not read yet when it is copied, and a year is not guessed.
2. Copies made before the change stay where they are. Moving them touches the evidence of real documents, so it is a separate step with its own consent.

**Effort for the Owner.** One new paste of the agent script. Best taken together with a production update that needs a paste anyway.

**Acceptance.** A document in 20-Inbox/2026/… has its verified copy in 30-Processed/2026, and a second run makes none. Negative: with two year folders of the same name the oldest one is used and no third one is made, and a copy from before the change is found and used again.

## 6. OD-115 Home with six areas

**The item.** "The PWA home page shows", followed by the six areas below.

| Area | Today | Missing |
|---|---|---|
| 1 Office rental expense | Page Office and vehicle; report 21 (WP-17) | A card on Home |
| 2 Vehicle expense | The same page; report 23 (WP-17) | A card on Home |
| 3 Reconciliation of statement, ledger report, invoices and email, with AI | Statement against ledger through an AI assistant (WP-05, WP-06). Invoices against ledger and bank by a button on the page Invoices (WP-13). E-mail only as saved EML files in the Inbox | One run and one result for all four sources; a button for the statements; the mailbox connection, which the roadmap places in R3 |
| 4 Payroll: make the payroll sheet, with AI | Page Payroll: timesheets, calculation, pay slips, period summary (WP-14) | A card on Home |
| 5 CPA worksheets of the year, one button, repeatable | The button on the page CPA writes every worksheet of the year together with the package (WP-16) | A card on Home; a button for the worksheets without the ZIP |
| 6 Corporate reports, one button, repeatable | "All of them" on the page Registers orders 14 reports (WP-15). The reports of the invoice, cost, GST/HST and payroll pages are ordered there | A card on Home; one button for all of them |

A repeated run is safe: an unchanged paper is not written again, and a changed one becomes a new version while the earlier one goes to 90-Archive.

**Small part.** Six cards on Home for one year: the main figure or state, what is missing, the button that exists, and the link to the page.

**Large part, next major version.** One reconciliation across statements, ledger, invoices and e-mail with one list of differences, and the mailbox connection it needs. Mail is read only from the mapped folders (OD-024, OD-026).

**"Calls the AI".** On 2026-12-24 the Owner decided that the web app connects no AI model (OD-110). The item is therefore read as a handover: the button makes an AI task (WP-07) that Claude or ChatGPT takes up, and the result comes back to the page. A model called directly from the web app would reverse that decision and add cost and a new recipient of company data. Amounts are always calculated by the database (product rule 8); the AI reads documents, explains and proposes.

**Acceptance (draft).** Each card's figure equals the figure of its page for the same year. A second press without a change writes nothing new. Negative: a card without data says what is missing and shows no zero.

## 7. What the Owner decides

1. Decided on 2026-12-24 at 18:08 UTC: the small parts (OD-113, OD-114 and the cards of OD-115) come as one small update after the open R1b packets. Merge and production update need a separate consent. The record is TFAI-DEC-R1B-003, in the pull request of that update.
2. Open: when the next major version is planned: the scope, and the rule for shortcuts in section 3.
3. Added on 2026-12-25: the Owner's requirements for the next version are recorded in [TFAI-NVR-002](TFAI_Next_Version_Bookkeeping.md) (OD-117 to OD-136). OD-111 and the reconciliation of OD-115 stay open and belong to that version. For OD-112 the Inbox on the website of OD-132 is proposed as its replacement. The wording above is unchanged.

## 8. Change log

| Revision | Date | Change |
|---|---|---|
| 0.1 | 2026-12-24 | First issue: OD-111 to OD-115 |
| 0.2 | 2026-12-24 | The Owner's choice of a small update; YYYY is the fiscal year for every one-click generation; OD-114: the oldest of two equal year folders is used |
| 0.3 | 2026-12-24 | Reference to TFAI-DEC-R1C-001 (OD-116) |
| 0.4 | 2026-12-25 | Section 7, point 3: reference to TFAI-NVR-002 (OD-117 to OD-136) |
