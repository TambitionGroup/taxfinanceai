# Next version, step 7: bookkeeping and invoicing — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-007 |
| Requirement | TFAI-NVR-002 revision 0.17 (OD-174, OD-175, OD-184 to OD-208); the requirements R-… and the criteria (numbers such as 9.36) are those of the private design, revision 11 of 2026-12-30. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-007](../../governance/decisions/TFAI-DEC-NEXT-007.md) (Owner orders of 2026-12-30). Invented data only; merge, go-live, production data and every new cost each need a separate Owner authorization |
| Branch | stacked on `feat/next-step6-platform` at `8839a2d` (pull request #108) |
| Schema | banking 0068, schema head 82 |
| Status | All blocks are in the code, not in production; section 1 lists them. Which tests ran, on which commit and with which result stands in the pull request |

## 1. Blocks

| Block | Content | State |
|---|---|---|
| 7.0 | Corrections before anything new | In the code |
| 7.0a | One press that matches the invoices of the Inbox; purchases without an invoice; Outlook | In the code; the entries in own books came with block 7.4 (section 11) |
| 7.1 | Customers, suppliers, products, sales tax, look and texts, lists as CSV | In the code (section 8) |
| 7.2 | Quotes, invoices, recurring invoices, credit notes | In the code (section 9) |
| 7.3 | Payments, deposits, credits, refunds, receipts, statements of account, write-off | In the code (section 10) |
| 7.4 | Bills, bank lines, posting | In the code: bills, what is to be paid, payments to suppliers (section 11); all transactions on one page, entries by hand, parts, lines that belong together, one change for many (section 12); accounts, reconciliation, files in the formats OFX, QBO and QFX, investment accounts (section 13) |
| 7.5 | Entries of payroll, GST/HST and the year-end, entries of the CPA in own books; change to own books | In the code: the entries (section 14); the change to own books (section 15) |
| 7.6 | The 15 reports | In the code (section 16) |
| 7.7 | Internal reports, dividend plan | In the code (section 17) |
| 7.8 | List of the new standard, look, one invented year, lines of the T2 draft, every field rule | In the code (section 18) |

All blocks share one migration. `trade_out.sql` closes it, and `trade_reverse.sql` takes everything back. Sections 2 and 3 describe the blocks 7.0 and 7.0a, the sections from 8 on the blocks after them.

## 2. Corrections before anything new (block 7.0)

The comparison of a filed return with the program found no error of calculation. It showed five places where the program stopped or stayed silent. They and six small points come first, because the own books use the same functions.

**Decisions of a company of a CPA.** The user of a CPA read the amount of a proposal before the CPA had confirmed it. Now the page and the answer of the server give the kind, the state and the day, and "Waits for your CPA". The full answer is for whoever may confirm.

**Open questions of the tax.** The calculation of the T2 said `CALCULATED` although an asset without a first day of use got no depreciation. It now says `QUESTIONS_OPEN` while a question can change a line, names each question with its record, and marks the lines that depend on it.

**A second reading.** Notices of assessment, T2 returns, statements made by a CPA and statements of investment accounts can be read a second time. The second reader is not shown the first reading. Equal figures finish the paper. If one differs, a person sees both beside the picture and chooses (`reading_choose`, in the web app only); the result is a new record, and both readings stay in the history. Until then a paper holds only what uses it: a return holds the comparison, a statement of investments holds its own account.

**Several invoices, one question.** The list can be filtered by a finding. Up to 50 invoices with the same single finding are accepted with one reason, rejected with one reason, or marked as no invoice with one kind. The server checks each one again. One that changed, or has a second finding, or a finding that forbids acceptance, stays and is named. Each accepted invoice has its own number and its own line in the history.

**An entry of the CPA without a chart.** Where no chart of accounts was imported, the accounts of the trial balance and of the earlier entries of the CPA serve as the list. A new account needs a group and a CRA code, and the code must fit the group.

**Small points.**

1. A difference of up to 1.00 between the lines of an invoice and its printed total can be accepted with a reason. The printed total counts.
2. A currency for which the Bank of Canada does not answer is named, and the other currencies go on.
3. The step "Ledger" of a year stays open while a report of the ledger is stopped, and names it.
4. A link in a list leads to the page that was meant.
5. The standard accounts have the codes of the CRA's list: dividends declared 2962, exchange differences 8231, vehicle costs 9281, income received in advance 2770. An account whose code a person chose, and a closed year, stay as they were.

| Part | SQL | Worker |
|---|---|---|
| All of block 7.0 | `first_run.sql` | `decision_view.js`, `review_view.js`, `invoice_review_view.js`, `invoice_view.js`, `cpa_view.js`, `cpa_year_view.js`, `cpa_papers_view.js`, `rates.js`, `rates_view.js`, `home_view.js` |

## 3. Match invoices, purchases without an invoice, mail (block 7.0a)

### 3.1 One press, one list, one confirmation

The button **Match invoices** stands on the pages of the expense and the income invoices, for the fiscal year that is open. A press takes the new files of the invoice folders in and shows one list; a person confirms the list once.

| Group | What stands there | Marked by the program |
|---|---|---|
| Payment found | The number of the invoice or the name stands on the bank line, and the amount is the same. One line may pay several invoices, and several lines one invoice | Yes, when an account is known |
| No payment found | "Not paid yet", unless the person chooses cash, a person or a bank line | Yes, when an account is known |
| Question | A check speaks against the invoice, or only the amount fits, or several lines fit | Never |
| On the statement, no invoice | A cost that was paid by bank or card and has no paper | Never |
| Waiting to be read | Files that nobody has read or checked yet | – |

- **Nothing is stored before the confirmation.** The list is calculated at each look. `tfai_invoice_press` keeps each confirmed list: person, time, rows with their bank lines, and the counts.
- **Each row is checked again when it is confirmed.** What the page showed goes back with the row. A row that changed, was already confirmed or lacks something stays on the list and is named with its reason; the others go. Up to 50 rows go in one call, and what one bank line pays stays together.
- **Who confirms.** The owner or the CPA. An AI connection may look and is refused at the confirmation; a user of a CPA sees the list grey.
- **Only what nobody decided on.** A confirmed or rejected invoice does not come back. One thing does: an invoice that was confirmed as not paid and whose payment stands on a later statement. Then only the payment is confirmed.
- **Files of the Inbox.** The copy in Processed is made when a file has been checked, as before (OD-202). The press of the person is also the decision on the file: a new invoice file that nothing speaks against is taken in with it. A file with a finding, such as a second copy, still waits for its own decision on the page Inbox.
- **A company with its books in Wave.** Everything is the same except the booking. An invoice that the last report of Wave lacks goes to the list of entries to make there. Nothing is sent to Wave.

### 3.2 A purchase without an invoice

A row of the group "On the statement, no invoice" can be confirmed as such, with its account. It then counts as a paid purchase with the whole amount as cost and without GST/HST, stands in one list with its sum for the CPA, and its paper is no longer asked for. The mark belongs to the bank line (`tfai_line_no_invoice`) and has versions. When the paper arrives later, the press finds the same line, or the person chooses the paper for the line; the mark ends, and the cost counts once, with its tax. The mark can also be taken back.

### 3.3 The name of the copy

Number, underscore, sign, amount: `T-Y25-0001_$113.00.pdf`. `$` is CAD, `Y` is CNY, `U` is USD; any other currency has its three letters; a credit note has a minus after the sign. A corrected total changes the name; a rejected invoice gives the copy its former name back and its number is void. The original in the Inbox keeps its name. An archive, a message or another file that holds several invoices keeps its name, and the page shows the numbers beside it. The files of earlier versions keep their names until a person presses **Rename earlier files** on the page Processed, which shows the old and the new names first.

### 3.4 Invoices from the mailbox

Only the owner of the installation, only for own companies, only by reading. Gmail works as before, with its label for each company.

**Outlook, way 1: the server.** The owner connects the mailbox once in the settings. The mark is a mail folder named `Invoice <company code>`. When the Inbox is read, the agent in Google asks the Worker for the new messages of that folder and saves each attached file, or the text of the message as a PDF, in the folder for expense invoices. The agent never gets the permission or the address of the mailbox.

**Outlook, way 2: started in Claude.** The task package `MAIL_INTAKE_V1` tells Claude how to search and read the same folder through the owner's own connector, and to ask TaxFinanceAI for each message whether it is new (`mail_check`, `mail_take`, `mail_saved`). It may not send, move, mark or delete a message.

Both ways share one list. A message is known by its sender, the second it was received and its subject, so it counts once, whichever way saw it first.

| Rule | Where |
|---|---|
| Sign-in with authorization code, PKCE, state and nonce; the token of the sign-in is checked | `outlook.js` |
| Asked for: `Mail.Read` and `offline_access`. An access that could change or send mail is refused, at the sign-in and at each renewal; nothing is read with it (`E-MAIL-WIDE`) | `outlook.js` |
| Six reading calls of Microsoft Graph are known; no other address is asked, also when a list names one | `outlook.js` |
| Any method but GET is refused at that host | `egress.js` |
| The permission is stored encrypted, stands in no answer, log or backup, and is overwritten when the connection ends | `seal.js`, `mail_run.sql` |
| The page shows the mailbox only in part | `outlook_view.js` |

The registration at Microsoft is shared with two other programs for now (OD-207). Its limits, the trial of the real connection and the way to a registration of its own stand in the runbook, section 3.3; the risk is RK-01 in TFAI-NVR-002, section 7. The values of the registration stand nowhere in this repository.

| Part | SQL | Worker, agent, package |
|---|---|---|
| Match invoices, no invoice, file names | `trade_base.sql`, `press_run.sql` | `match_view.js`, `files_view.js` |
| Mail | `trade_base.sql`, `mail_run.sql` | `outlook.js`, `outlook_view.js`, `egress.js`, `seal.js`; `agent/k4/desk.js`, `agent/k4/intake.js`; `skills/packages/MAIL_INTAKE_V1` |

## 4. Acceptance criteria

Builder tests, written from the criteria. Names beginning with `test_` are in `tests/`, the others in `worker/test/`.

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 5.35 | A user of a CPA sees that a proposal waits, its kind and its day | An amount in the page or in the answer | `test_platform_areas`: a user sees that a proposal waits; `decisions.test.mjs` |
| 7.23 | Four kinds of paper can be read a second time and are then read | The first reading is shown to the second reader | `test_statement_accept`: every paper with figures |
| 7.24 | A figure that differs waits for a person; the choice counts | One of the values counts alone | `test_statement_accept`: a figure that differs; the same figure in another form; `review.test.mjs`, `home_view.test.mjs` |
| 7.25 | The reconciliation runs, the account of the statement is named; the comparison waits and names the return | The whole year is held | `test_reconcile_year`: an investment statement; `test_t2_draft`: the comparison waits |
| 9.36 to 9.38 | Same finding, one reason, a number for each; the others stay and are named | One that forbids or that changed is accepted | `test_invoice_review`: invoices with the same question; `invoice_review.test.mjs` |
| 9.39 | Papers are rejected or marked together, without a number, and can be changed back | More than 50 in one press | `test_invoice_review`: papers are rejected |
| 9.40 | A difference up to 1.00 is accepted with a reason, a larger one refused with the difference | A larger one is accepted | `test_invoice_review`: a small difference |
| 9.41 | The silent currency is named, the others are stored | One currency stops all | `test_exchange_rates`: a currency; `rates.test.mjs` |
| 12.25, 12.26 | The question with its asset and lines; gone when it is answered | "Calculated" with an empty list | `test_t2_draft`: an open question; `cpa_papers.test.mjs` |
| 12.27, 12.28 | The entry is stored and counts once; an account without a fitting code is refused | An account without a code in the T2 draft | `test_t2_draft`: the CPA corrects the books; `cpa_papers.test.mjs` |
| 12.29 | "Ledger" is open and names the stopped report | Shown as done | `test_year_import`; `settings_papers.test.mjs` |
| 14.14 | Each event of the table in section 14 writes exactly its lines, with source and person | An event without its entry | `test_owed_entries`: each event writes exactly its lines; an approved pay run is booked; `test_year_end`: confirmed lines and approved pay runs are booked later; `yearend.test.mjs` |
| 14.15 | "Issue", "Accept", "Approve" and a payment whose entry the books refuse leave neither act nor entry, and the page says why | Half of a step is stored | `test_owed_entries`: an act whose entry the books refuse |
| 14.16 | Each event that arrives twice at the same moment has one entry | Two entries | `test_owed_entries`: an event sent twice at the same moment |
| 14.17 | A pay run that is opened, changed and approved again has one entry in its second version; after the bank lines "Wages owed" and "Payroll deductions owed" are 0.00 | The wages count twice | `test_owed_entries`: a pay run opened again; the payment to the CRA; two wages of the same amount; `yearend.test.mjs`, `step7_browser.mjs` |
| 14.18 | 420.00 of 1,300.00 is other income, and "HST" is 0.00 after the payment of 880.00 | The kept part stays owed | `test_owed_entries`: the part kept under the Quick Method; the regular method; `yearend.test.mjs` |
| 15.17 | The new codes from the open year on | A code chosen by a person, or a closed year, is changed | `test_ledger_book`: a new code of the ready chart |
| 15.18 | The same lines in both windows; the sum above the list equals the lines | A filter is lost on the next page | `test_transactions`: the list filters, adds up and reads the same; the list finds an entry; `entry.test.mjs` |
| 15.19 | Cost 100.00 and HST 13.00; with the invoice the HST stands in the return, without it it waits and the paper is on the missing list | HST without a paper | `test_transactions`: the tax of a cost counts only with its invoice; `entry.test.mjs`, `step7_browser.mjs` |
| 15.20 | One transfer with two proofs, no income and no cost | Two transfers | `test_transactions`: a transfer between two own accounts; `entry.test.mjs` |
| 15.21 | "Debit is 0.10 higher than credit.", on the page and in the call | It is stored | `test_transactions`: a journal must balance; `entry.test.mjs`, `step7_browser.mjs` |
| 15.22 | The third part is 33.34; three purposes, one bank line | Parts that add up to something else | `test_transactions`: a bank line is split; `entry.test.mjs`, `step7_browser.mjs` |
| 15.23 | One entry, then both again with their history; two payments of the same amount become one only when a person says so | A payment disappears | `test_transactions`: an entry by hand and its bank line; a line that stands on two statements; `entry.test.mjs`, `settle.test.mjs` |
| 15.24 | 58 of 60 are changed, two are named with the reason | All or nothing without a word | `test_transactions`: many lines get their purpose at once; `entry.test.mjs` |
| 15.25 | The entry by hand stays readable as taken out; for a bank line the control is grey and the call refused | A bank line is gone | `test_transactions`: an entry by hand is changed and taken out; `entry.test.mjs` |
| 15.26 | Reviewed: a reason is asked for and the mark is taken away. Closed: refused | A reviewed year changes without a trace | `test_transactions`: a reviewed year asks a reason; `entry.test.mjs` |
| 15.27 | The account below "Office" takes over group and code; a code of another group and an account with a balance are refused with the reason | An account without a group | `test_book_accounts`: an account below another one; every field names its fault; archived at nil; `accounts.test.mjs`, `step7_browser.mjs` |
| 15.28 | Difference 0.00 with the payment of 50.00 listed; then a difference of 10.00, and the mark "reviewed" is refused | A difference hidden in a balancing entry | `test_book_accounts`: the books agree with the statement or the year stays open; `accounts.test.mjs` |
| 15.29 | 35 lines; the 5 are recognised by the number of the bank | A line twice | `test_bank_files`: the lines of two files that overlap |
| 15.30 | Both files stop with the figures or the currencies, and nothing is taken over | Lines of a file that does not fit | `test_bank_files`: a balance that does not follow; a file in US dollars; `accounts.test.mjs` |
| 15.31 | Average cost 11.00, gain 400.00, 100 units with a cost of 1,100.00 in the register, cash as on the statement | A purchase counted as a cost | `test_securities`: two purchases and a sale; `accounts.test.mjs` |
| 15.32 | The 21st file is refused with the limit; the copy has the day of today and no paper | A copied proof | `test_transactions`: an entry holds twenty files; `entry.test.mjs` |
| 15.33 | An AI proposes a purpose; everything else is refused | An entry caused by an AI | `test_transactions`: an AI proposes a purpose |
| 15.34 | One entry; the form shows its number | Two entries | `test_transactions`: the same request makes one entry; `entry.test.mjs` |
| 15.35 | A page of 50 opens within 300 milliseconds at 20,000 entry lines | A page that holds all lines | `test_book_speed`: a page of fifty, ten times each in five filters |
| 16.13 | Three messages beside the three fields; what was typed stays | One general message, or a lost entry | `test_trade_records`: every field; a form with three faults; `trade.test.mjs`, `step7_browser.mjs` |
| 16.14 | "Open it, or add a second one"; a customer with an invoice offers only Archive | An invoice without a customer | `test_trade_records`: the same name is a question; `trade.test.mjs` |
| 16.15 | 47 of 50 are taken, three lines come back with their reasons, a name that begins with "=" is text | A formula reaches a later export as a formula | `test_trade_records`: fifty customers from a file; `trade.test.mjs` |
| 16.16 | 8.00 on 30 June and 9.00 on 1 July; the tax on top counts on 108.00 and 109.00 | The rate of today is used for both | `test_sale_papers`: an own tax takes the rate of the day; the rates themselves: `test_trade_records` |
| 16.17 | The invoice of 28 February with HST is refused with the day of the registration | It is stored in any way | `test_sale_papers`: before the day of the registration |
| 16.18 | Both invoices keep 80.00; a new line takes 90.00 | A stored invoice changes | `test_sale_papers`: a new price of a product; `sale.test.mjs` |
| 15.36 | 1,000.00 is cost and 200.00 prepaid; the gain on US$5,000.00 is 100.00; a second press after a change replaces the first set | Two sets of entries | `test_year_end`: one press books the set; by months or by days; accrued and prepaid amounts; open invoices and bills; a missing rate; `yearend.test.mjs`, `step7_browser.mjs` |
| 15.37 | Left after the second step and continued the next day; one opening entry with the whole trial balance, every open invoice and bill can be paid here, the year before stays as it was | Rows of the earlier program and own entries in one year | `test_change_over`: five steps over two days; known invoices, credits and foreign papers; an account in US dollars; the reports from the folder; `change.test.mjs`, `step7_browser.mjs` |
| 15.38 | Unequal sides, invoices that differ by 50.00, a bank balance that differs by 10.00, a year that has begun: each refused by page and by call, with its figures or the next possible day | Opening balances with a difference | `test_change_over`: every difference stops the change; the ledger of the year before; `change.test.mjs` |
| 15.39 | The account that differs is named and the entry of the CPA is offered; 75.00 on "To be clarified" are named, do not stop, and stay as a question of the year | The old opening is replaced without a word; the entry counts twice with a newer trial balance | `test_change_over`: an entry of the CPA; `change.test.mjs` |
| 15.40 | Taken back before the first entry, with a reason; afterwards refused with the numbers of the entries | Entries without an opening | `test_change_over`: the change can be taken back; `change.test.mjs` |
| 15.41 | Bank accounts, shares and the beginning of the invoice numbers, then the books are open | A trial balance is asked for | `test_change_over`: a new company; `change.test.mjs` |
| 16.19 | 150.00, 15.00, 17.55, 152.55 on the page, on the paper and in the entry | A second calculation somewhere else | `test_sale_papers`: an invoice shows and books the same amounts; `sale.test.mjs`, `step7_browser.mjs` |
| 16.20 | Tax 0.02, total 0.17 | 0.03 from rounding each line | `test_sale_papers`: the tax is counted once |
| 16.21 | Number, second version with the first one readable, the file beside the answer, one invoice draft | A second draft; a version is lost | `test_sale_papers`: a quote from the draft to the invoice; an answer counts for the version; `sale.test.mjs`, `platform_people.test.mjs` |
| 16.22 | "Expired" | An amount in a report or in the books | `test_sale_papers`: a quote past its last day |
| 16.23 | Number and entry at once, the PDF later from the fixed content | A second number | `test_sale_papers`: the PDF comes later; `sale.test.mjs` |
| 16.24 | One number, one entry; the second window says who issued it | Two numbers | `test_sale_papers`: two people who issue at once; `sale.test.mjs` |
| 16.25 | The draft is there, issuing is refused | An invoice of an AI | `test_sale_papers`: an AI prepares |
| 16.26 | Each draft names what is missing | A number is used | `test_sale_papers`: an invoice names what is missing; `sale.test.mjs`, `step7_browser.mjs` |
| 16.27 | Refused with the reason and the next day that is possible | An entry in a closed year | `test_sale_papers`: the day of an invoice |
| 16.28 | 1,400.00 CAD with rate, source and day; without a rate the invoice waits | An amount without a rate | `test_sale_papers`: a foreign invoice; `sale.test.mjs` |
| 16.29 | 600.00 is refused with 565.00 left; "Correct" credits 565.00 and makes the draft | The invoice itself changes | `test_sale_papers`: a credit note over a part; a whole credit; `sale.test.mjs` |
| 16.30 | One draft for 28 February and one for 31 March | A month is missing or doubled; something is issued by itself | `test_sale_papers`: a monthly plan; `sale.test.mjs` |
| 16.31 | Nine papers with everything the CRA asks for; a logo that is too large and a pale colour are refused with the reason | A paper without the tax number | `test_sale_papers`: nine papers; `sale.test.mjs`, `trade.test.mjs`; the look of the finished PDF: go-live trial |
| 16.32 | The own mailbox opens with address, text and language; for the user of a CPA the control is grey | The server writes to a mail service | `test_sale_papers`: the mail; a user of a CPA; `sale.test.mjs`, `platform_people.test.mjs` |
| 16.33 | 600.00 closes the older invoice of 400.00 and 200.00 of the younger one; both shares can be changed, 100.00 stays open | A share above what is open | `test_settle_papers`: one payment goes to the oldest invoices first; `settle.test.mjs`, `step7_browser.mjs` |
| 16.34 | 35.00 becomes a credit, is offered at the next invoice and used; 65.00 stays open | 35.00 as income | `test_settle_papers`: money above the invoice; a deposit; `settle.test.mjs` |
| 16.35 | The payment by hand and its bank line are one entry with two proofs, "Checked"; the bank rises once | 1,130.00 in the bank | `test_settle_papers`: a payment by hand and its bank line; two equal payments by hand |
| 16.36 | The page asks which of two invoices of 113.00 is paid; until then the line stands in "To be clarified" | The older one is taken in silence | `test_settle_papers`: two invoices of the same amount; `settle.test.mjs` |
| 16.37 | The page asks: bank fee of 15.00 or part payment; the answer decides the entry | The difference disappears | `test_settle_papers`: a difference; `settle.test.mjs`, `step7_browser.mjs` |
| 16.38 | A payment that the bank proves is not taken out; it can go to another invoice with a reason, and the history shows it | A bank line without its entry | `test_settle_papers`: a proved payment stays; `settle.test.mjs` |
| 16.39 | After the refund the credit is 0.00 and the bank went down by 113.00 once | The refund is a cost | `test_settle_papers`: a refund lowers the credit |
| 16.40 | Opening balance, movements and closing balance add up; the closing balance is what the ledger says the customer owes | Different sums on two papers | `test_settle_papers`: the receipt and both statements; `settle.test.mjs` |
| 16.41 | Without the conditions the cost is 565.00; with them the cost is 500.00 and 65.00 stands in the next return; a later payment turns both around | HST comes back without a confirmed condition | `test_settle_papers`: a write-off with the conditions; without a confirmed condition; `settle.test.mjs` |
| 16.42 | Nothing on day 6, a prepared reminder on Home on day 7, gone when the invoice is paid | A mail leaves the system | `test_settle_papers`: the reminder stands on Home |
| 16.43 | A bill of 339.00 without tax takes three lines with their accounts; the entry has three costs and one tax | 330.00 is stored; the program changes an amount in silence | `test_bill_papers`: a bill with three lines; `bill.test.mjs`, `step7_browser.mjs` |
| 16.44 | 226.00 is owed from its day and stands on the list of missing papers; the paper of 226.00 joins it and brings the tax; a paper of 236.00 waits for a person | Tax without the paper; a second bill | `test_bill_papers`: a bill whose paper follows; a paper that differs; another number and a similar name; `bill.test.mjs` |
| 16.45 | Six open bills by week with their sums, the bank balance beside them; one recorded as paid waits for its bank line | A payment is ordered anywhere | `test_bill_papers`: what is to be paid by week; `bill.test.mjs`, `step7_browser.mjs` |
| 16.46 | A computer of 2,000.00 asks for the first day of use and the class; then bill, entry and register in one step | The entry without the register | `test_bill_papers`: a computer; a list leaves the invoice that needs an answer; the press asks for the first day of use; `bill.test.mjs`, `match.test.mjs` |
| 16.47 | A credit of 56.50 for an open bill of 113.00 leaves 56.50 | A negative bill; a credit that is lost | `test_bill_papers`: a credit note lowers the open bill; the rest is a credit and is paid back; `bill.test.mjs`, `settle.test.mjs` |
| 16.48 | The groups cover every file of the year; only what the program found is marked | A file is missing in the sum; a question is marked | `test_match_invoices`: fifteen files; a wrong call; `match.test.mjs` |
| 16.49 | One line pays three invoices, two lines pay one | A bank line is used twice | `test_match_invoices`: one line pays three invoices; `match.test.mjs` |
| 16.50 | The marked rows have number, file name and confirmed bank lines | The row without a mark changes | `test_match_invoices`: twelve of thirteen; `match.test.mjs` |
| 16.51 | The next press holds what is left and what is new | A decided paper comes back; a number or a name changes | `test_match_invoices`: the next press; the press takes in new invoice files; `match.test.mjs` |
| 16.52 | One acceptance and one number; the second device hears it | Two numbers | `test_match_invoices`: two devices |
| 16.53, 16.54 | The five forms of the name; a correction and a rejection change it | The original gets another name | `test_match_invoices`: the name is number, sign and amount |
| 16.55, 16.57 | Own books: an open bill, an open invoice, and what is owed to the owner, a shareholder or an employee | A payment is made up | `test_bill_papers`: one press enters what is open; an invoice and its line together; a shareholder who paid; the part without own books: `test_match_invoices`, cash and a person |
| 16.56 | A later payment comes without a second number | The cost counts twice | `test_match_invoices`: the payment of an earlier bill; `test_bill_papers`: the next press only the payment |
| 16.58 | What Wave lacks stands on the list of entries to make there | An entry in own books; anything is sent to Wave | `test_match_invoices`: what Wave lacks; `match.test.mjs` |
| 16.59 | The AI is refused, the user sees it grey and is refused, the CPA confirms | An AI or a user confirms | `test_match_invoices`: an AI only looks; a user of a CPA; `match.test.mjs` |
| 16.60 | Old and new names first, then the press | A name changes without it | `test_match_invoices`: the copies of an earlier version; `match.test.mjs` |
| 16.61 | A paid purchase without GST/HST in the list of the CPA; its paper is not asked for | Tax without a paper; a transfer or a fee is offered | `test_match_invoices`: a purchase without an invoice; the next line of the same shop; `match.test.mjs`; the entry in own books: `test_bill_papers` |
| 16.62, 16.65 | The paper that comes later joins the purchase, with its tax | A second purchase; the cost counts twice | `test_match_invoices`: the receipt that arrives later; a paper with another party name; `match.test.mjs`; the entry in own books: `test_bill_papers` |
| 16.63 | Gmail: two files, each once; the message without the label is not opened | The mailbox changes | `k4_desk.test.mjs`: only the messages with the label; a message is saved once |
| 16.64 | Outlook: two files, each once, in both ways; after Disconnect nothing is asked | The third message is opened; the permission is seen; another user connects | `test_outlook`; `outlook.test.mjs`, `platform_mail.test.mjs`, `k4_desk.test.mjs`. The real connection: NOT_EXECUTED |
| 16.66 | A permission that is too wide is refused at the sign-in and at the renewal; only known reading calls are made | Something is read with it; another method or address | `outlook.test.mjs`, `egress.test.mjs` |
| 16.12 | A bank account of US$5,000.00 on a Sunday, the last day of the year, with Friday's 1.3800: 6,900.00 in the review of the year and in the report, with the day of the rate | Entries of the year are converted again | `test_year_end`; `test_book_reports`: a bank account in dollars |
| 17.1, 17.25 | Page, PDF and CSV have the same lines and figures, with dates, comparison, tag and the brand; a name that begins with "=" is a text in the CSV | A formula in a file | `test_book_reports`: a comparison with a tag; the files have the figures of the page; an amount in a currency without cents; `report.test.mjs`: page, PDF and CSV; the PDF has the brand; a long report. The PDF as a picture: section 16, last paragraph |
| 17.2, 17.17 | The invented year: all reports by invoice and by payment equal the figures that were worked out by hand; the reports agree with each other | A figure taken from the program as the expected one | `test_book_reports`: the reports of the invented year; the tax lines; the account transactions; the checks |
| 17.3, 17.18 | Every figure of all 15 reports opens the entries that add up to it; an entry opens its paper or says who entered it and why | A figure that opens nothing | `test_book_reports`: every figure opens the entries; `test_pay_reports`: every figure opens the pay runs; `report.test.mjs`: no figure stands without a way; every other source |
| 17.7 | The parts of a report are those of the fiscal year, counted from its first day | A day is left out; a calendar quarter | `test_book_reports`: the parts of a year; a year that begins on 31 August; `report.test.mjs`: the quarters and months |
| 17.9, 17.12, 17.13, 17.15 | Wages: totals equal the employees, the pay slips and the T4 Summary line by line; the day of the pay decides; the head has the account of the CRA and the paydays | The period of work decides; the benefit in the net pay; an employer's share is missing | `test_pay_reports`: the report of a year; the day of the pay; the month with a benefit; `test_wp01_settings`: a wrong payroll account; `report.test.mjs` |
| 17.10 | Each kind with the number of its pay runs, then by payday; an employee without any and a period without pay are named | An empty table | `test_pay_reports`: each kind; a period without any pay |
| 17.11 | Each CRA code with its accounts; an account without a code and one left out on purpose stand in their own lists; equal to the Schedules 100 and 125 | An account disappears | `test_book_reports`: an account without a code; `test_book_accounts`: left out on purpose; `accounts.test.mjs` |
| 17.14 | Two payroll accounts make two reports | – | NOT_EXECUTED: the settings hold one payroll account (section 7, number 24) |
| 17.16, 17.26 | A check that fails stands at the top with both amounts, also in the PDF; a company on Wave sees the figures of Wave and the two reports of wages | A report that hides its fault | `test_book_reports`: a check that fails; a year in Wave; `test_pay_reports`: each kind (a payment notice that was changed); `report.test.mjs` |
| 17.19 | 100.00 plus 13.00, paid with 37.67, 37.67 and 37.66: 33.34, 66.68, 100.00 and HST 13.00 | A cent is left | `test_book_reports`: an invoice paid in three parts |
| 17.20 | "HST refund due" 200.00 among the assets, both sides equal | A negative debt | `test_book_reports`: more HST paid than collected |
| 17.21 | Loan, computer, sales, dividend: financing, investing, operating, financing; no transfer; the end equals the bank | An asset among the costs | `test_book_reports`: the cash flow |
| 17.22 | Sales tax of a quarter equals the draft of the return, line by line | Two answers for one quarter | `test_book_reports`: the sales tax of a quarter; a sale without tax that was entered by hand |
| 17.23 | Each of the eight due days in its column | A day in the wrong column | `test_book_reports`: the days since an invoice was due; `report.test.mjs` |
| 17.24 | A credit note lowers the income of its customer; a deposit stands only among the credits | A deposit as income | `test_book_reports`: a credit note and a deposit |
| 17.4 | The internal reports of the invented year: nine parts, each figure from the ledger and with a way into it; the charts stand above a table with the same figures | A figure made by the AI | `test_internal_reports`: the nine parts; the cash; every figure opens; a quarter; `pack.test.mjs`; `test_step7_browser`: the charts |
| 17.5, 17.31 | One company for each limit: no dividend, the limit and its amount are named | A plan of 0.01 | `test_dividends`: each limit stops a dividend alone; `dividend.test.mjs` |
| 17.6 | The holder changes the amount and accepts: the draft of the resolution has the changed amount; register and books are as before | A draft without an acceptance; a debt in the books | `test_dividends`: a plan changes neither register nor books; `dividend.test.mjs` |
| 17.8 | Proposed, declared with the signed resolution, payable, paid by a bank line, verified; register and debt with the declaration, the T5 draft with the payment | A state is skipped; a bank line alone makes a dividend | `test_dividends`: from proposed to verified; a bank line called dividend |
| 17.27 | A sentence with a number that is in no figure is left out and the part says so; the others are marked as written by AI | A number made by the AI | `test_internal_reports`: a sentence holds only numbers of its part; what the AI got wrong; an old sentence |
| 17.28 | Open invoices, bills, pay runs, GST/HST and a recurring plan of the next 90 days, each on its day; the balance of each week opens | An amount without its source | `test_internal_reports`: everything known of the next ninety days; `pack.test.mjs` |
| 17.29 | A double payment, a journal of a Sunday and a balance on the unusual side, each with the rule that found it | An ordinary entry in the list | `test_internal_reports`: a double payment |
| 17.30 | 78,000; 79,900; 23,000: at most 23,000.00, with all three amounts and their parts | 78,000 is proposed | `test_dividends`: the lowest of three limits |
| 17.32 | Declared 20,000.00; on the day of payment 5,000.00 are free: a warning with the new figures, a person decides | The figures of the plan count for the day of payment | `test_dividends`: counted again on the day of payment; on the day of the resolution |
| 17.33 | 60 and 40 shares of 10,000.00: 6,000.00 and 4,000.00; "eligible" is refused without a balance of the GRIP | A rest of a cent without a rule | `test_dividends`: the amount follows the shares; the parts add up to the cent; the pool is counted again when a second eligible dividend is declared |
| 5.36 | Every PDF of the step in three languages, drawn and looked at one by one; the look list names each with "in order" or its fault | A paper that nobody looked at; a fault without a line | `test_step7_pictures`, `test_invented_year` (the last test) draw them; [look list](TFAI_NEXT7_Look_List.md) |
| 5.37 | Every page of the step at 390, 1,100 and 1,440 pixels, in three languages and three styles: no text is cut off or covered, nothing goes sideways except wide reports in their own frame, contrast at least 4.5 to 1 | A page that only one width shows whole | `test_step7_browser`: no page goes sideways; `test_standard`: no page hides a text |
| 5.38 | Each link and button is pressed, also with the keyboard, and does what its line in the list says | A link that leads to another page from another list | `test_standard`: every link and button does what its line says; the keyboard reaches each |
| 12.30 | Each line that a draft of the T2 return prints stands in the table with its form, its revision and this name | A line that no form has; a line of the table that no draft prints | `test_t2_draft`, the three tests of 12.30, with `TFAI_T2_Line_Table.csv` |
| 22.14 | The list of the standard and the program name the same pages, buttons, fields and figures; each has its test, and what does not meet the standard is named | A list that is longer or shorter than the program | `test_standard` |
| 22.15 | Each field rule of the step (F-468 to F-527) gets a right and a wrong value, by page and by call; the sentence stands beside the field in three languages | Something is stored by a wrong value | `test_field_rules` |
| 22.16 | The invented year goes from the change to own books to the draft of the return and the review, with every figure of the test plan | A step that was set in the database; something open that the plan does not name | `test_invented_year`, nine chapters |
| 22.17 | The scope guard runs over the tools and the addresses the program may call | A tool that pays, files or posts outside; an address of Wave or of a bank | `test_wp00_scope_guard`; `tools/scope_guard.py` |

## 5. Rollback

0068 goes back while nothing of its own kind is stored: no paper read twice, no confirmed list of invoices, no purchase marked as without an invoice, no message of Outlook, no use of the package `MAIL_INTAKE_V1`, no record of a customer, supplier, product, sales tax or look, no list as CSV, no logo, no quote, invoice or recurring invoice made here, no payment, credit, refund or write-off, no bill in the books, no transaction by hand, no proposal of a purpose and no change to own books, also none that was only begun or was taken back. A connected mailbox alone does not stop it; its permission is erased with it. After that the retained database branch is used. The Worker of the step before works only with schema head 81.

## 6. What the go-live needs (only with the Owner's separate consent)

1. The three secrets of the registration at Microsoft and the redirect URI there (runbook, section 3.3). The Owner enters and checks both. Without them everything else works, and **Connect Outlook** stays grey.
2. The current `agent/k4/desk.js` (version `k4-desk-11`) and `agent/k4/intake.js` in the Apps Script project.
3. The task package `MAIL_INTAKE_V1` is switched on for each own company on the page of the AI tasks.
4. The trial of the real connection (runbook, section 3.3, step 5). Until it has passed, Outlook does not count as working.
5. The look of the finished PDF, in both kinds of installation: the three layouts, a logo, a receipt, a statement of account, and a paper in Chinese. Google makes the PDF, so no builder test shows it.

## 7. Known limits

1. A statement of an investment account whose balance moves with the market fails the check of its totals and waits for a person. Block 7.4 reads such statements by their own rule.
2. An entry of the CPA that was recorded while the year was kept in Wave stays a request for Wave, also when the year changes to own books later. It is taken back and entered again.
3. A vehicle of class 10.1 that was sold is a question that the CPA answers outside the program.
4. Match invoices: with books in Wave the entries to make are written only after one run of the invoice check of that year; before it they come with the next run. An employee who paid is treated like a shareholder in that list.
5. Outlook: more than 2,000 messages in one folder are not looked through; a link to a file in a cloud store is counted as not taken; the same paper sent in two different messages is found by the check for second copies, not by the mail list.
6. `MAIL_INTAKE_V1` also stands in the list of packages of a company of a CPA. Its first step is refused there.
7. Payments (block 7.3): a deposit that is kept because the customer withdrew is subject to GST/HST by the rule of the CRA; the program does not offer this case, the CPA enters it. A tax other than GST/HST that stands in a written-off invoice becomes part of the cost. Under the Quick Method no write-off changes the return, also not for the rare sales that the method leaves out; the CPA enters such an adjustment.
8. Payroll and GST/HST (block 7.5): what an assessment adds to a return, interest and penalties reach the books when a person enters them; an adjustment that a person types into the lines 104 or 107 of a return is not booked either. A payment to the CRA with a credit card, or one without a bank line, stays a fact on the page of the payroll or the GST/HST. A filed return that is changed after its year was closed leaves its entry as it was, and a pay slip that is corrected on its own asks for a new approval of the pay run.
9. A credit in another currency is carried at the average rate of its receipts.
10. A payment for an invoice that was written off later can be changed only after the write-off was taken back. An invoice that was credited in full and whose payment is then taken out stays "Credited" with an open amount; a new payment closes it.
11. Bills (block 7.4): the lines that a person entered win over an account that the review of the invoice gets later; the person changes the lines. A credit note asks for no class and changes no entry of the register of assets; the CPA enters the return of an asset.
12. A payment of a bill may be dated before the bill. When a year ends between the two days, "We owe suppliers" shows an amount on the other side at that year-end.
13. A bill in another currency takes a credit note only as a credit of the supplier, not as a share of the bill.
14. A year that is marked as reviewed: a change of a transaction, a bill or a payment asks for a reason, which stands beside the end of the mark. Accepting an invoice, confirming bank lines, issuing an invoice, joining a paper and taking a bank line as the proof of a transaction ask for none; there the mark ends by itself, because the figures of the year are no longer those that were reviewed.
15. A transfer between two accounts in different currencies takes its rate from the two amounts. Customer deposits, credits at suppliers and securities in another currency are not valued at the year-end; they keep the amount of their day, and the CPA adjusts them where a rule asks for it.
16. Files of the bank (block 7.4): a file fills days that no statement covers. A line that the bank adds later to a day that is covered already stops the file; a person checks the day and enters the line by hand, or sets the file aside. A file with new lines before and after a stored statement is downloaded again in two parts. The monthly PDF of an account whose files came first covers the same days; it waits as an overlap for a person.
17. Investment accounts: the amount of a purchase or a sale holds its commission, as the statement prints it. Units that were misread cannot be corrected by hand; the paper is read again. A return of capital is not taken off the average cost; the CPA adjusts it. The same security in accounts of two currencies is counted in two pools. A merger, a split and a transfer in kind are entered in the register of investments; the value of units that left without money is then a difference that the page names until an entry is made. On one day purchases and sales count in the order in which the statement prints them.
18. A purchase that comes in late changes the average cost of the sales after it, also in a year that is marked as reviewed; the mark then ends by itself. In a closed year nothing changes, and the difference is named.
19. The check of a CRA code knows the ranges of the groups and the totals of the list, not every single code.
20. Lists of the page "Reconcile" show at most 200 entries or lines for each account; the count above them is whole.
21. The change to own books (block 7.5): the reports that list what is open do not say how much GST/HST an invoice holds. An open invoice whose original is in the system brings its tax; for another one a write-off takes no tax back, and the CPA enters it. An opening entry holds at most 200 lines, so a longer trial balance puts small accounts together.
22. Without a ledger of the year before in this system there is nothing to compare the opening balances with; the page says so. When that ledger ends before the last day, the page names the day up to which it reaches.
23. What a person chose for the accounts stays when a change is taken back: accounts that came over under their own name, the matches, and the accounts of the earlier chart that were archived. They are used again at the next take-over.
24. Reports (block 7.6): the settings hold one payroll account, so there is one report of wages. A company with two accounts at the CRA is not served yet.
25. The comparison of the sales tax with the draft of the return uses the last invoice check of that year. When the books changed after it, the check at the top of the report names the difference until the invoice check has run again.
26. By payment, an invoice in another currency counts with the Canadian amount of its own day; the difference to the day of the payment stands in "Exchange differences". A write-off is no payment: what was written off never was income by payment.
27. The PDF and the CSV of a report hold at most 20,000 lines. A longer one is refused with the advice to choose fewer days or accounts.
28. The files are in English; the page is in the language of the person.
29. Internal reports (block 7.7): the program checks the numbers of a sentence, not what the sentence says about them, nor a plus or a minus. A person reads and releases each comment.
30. The outlook of 90 days knows what is in the system: open invoices and bills, card balances, pay runs, GST/HST, income tax, loans, recurring costs and invoices, declared dividends. Sales and costs that nobody has entered are not in it, and vacation pay owed is not either, because it has no day.
31. In the outlook an invoice that is late counts as paid 14 days from today and a bill that is late 7 days from today; the page shows both as overdue. These days are a choice of the program, no forecast of a customer.
32. Income tax that is not in the books yet is an estimate by the rate of the company: the small business rate or the general rate, weighted by days. It knows no losses of earlier years, no credits and no adjustments of the CPA. When the draft of the return of that year is calculated, its amount counts instead.
33. The dividend plan (block 7.7): a capital dividend, the effect on the personal tax of the owner and a dividend in kind are not covered; the page says so. At most 99 persons can receive one dividend.
34. The limits are figures of the books. Whether the assets could really be sold for that value, and whether the company can pay its debts as they fall due, is confirmed by a person. Debts that the books do not know are not in the limits.
35. The wording of the two statutes behind the limits is open. Section 38(3) of the Business Corporations Act of Ontario was read as an Ontario law firm quotes it (section 17); section 42 of the Canada Business Corporations Act was not read at all, and neither official text could be opened from the place where the program was built. The Owner or the CPA reads both in the official version before the dividend plan is used for a real company. The same holds for the notice that shareholders get for an eligible dividend.
36. Block 7.8: the pages "Bookkeeping" (the bank lines), "Review" and "Invoices" are older than the new standard. Their buttons and links are tested, but a wrong value is named at the head of the page with its field, not beside the field. The list of the standard names these 36 fields; they are corrected in the full pass.
37. The details of the check against bank and books on the page "Invoices" have no page in the browser test.
38. Four figures have no way to an original: the two figures "Year before in this system" of the change to own books, and the tax to set aside of the year before with its change in the internal report.
39. The list of accounts in "Match invoices" shows the code and the name of an account that came over from Wave under its own name, so such a name can stand there twice. The report "Sales tax" names what was paid after what was owed at the beginning, and the report "Tax lines" shows a code without a name of its own as "Code 1002".
40. In own books the reconciliation finds the entries of the CRA by the purpose of their account or by the words of its name.
41. The forms and slips of steps 4 and 5 that the same script prints do not state the size of their table text. A program that makes the PDF may print those tables larger than the text around them. The papers and reports of step 7 and the CPA papers state it since this block.
42. Lines of the T2 draft were compared with copies of the forms that a publisher offers, and in part with the guide of the CRA; section 18.4 names the revisions. Form T183, Schedules 3 and 524 and the newest revision of the other forms were not compared.

## 8. Customers, suppliers, products, sales tax, look and texts (block 7.1)

**One record with its versions.** Customers, suppliers, products, own sales taxes and the look of the papers are records of one table with one table of versions (`trade_base.sql`). A change is a new version with its person and its day; nothing is overwritten. The private design named a table for each kind. One pair of tables needs one check, one history, one list and one page for all of them.

**One check.** `tfai_trade_fields()` names every field with its rule and the headings that a file may use for it. `tfai_trade_check` applies them. A form, a line of a CSV file and an AI assistant pass the same check, and every fault stands beside its field with the reason. The page checks the same rules while a person types (`form_script.js`); a test compares its texts with those of the database.

**Names.** A name that exists already is a question, not a fault: open that record, or add a second one. The answer "Add a second one" counts for the name that was asked about. Names on accepted invoices that have no record yet are offered as a list; a person takes them. A record under whose name an accepted invoice stands is archived, never deleted.

**Sales tax.** The rates of the GST/HST come from the table that the review of invoices uses, by day and province, with the page of the CRA and the day it was read. An own tax has its rates with their first days, and can count on top of the first tax. GST and HST may be charged from the day of the registration in the settings. While nobody has said whether the company is registered, they may not be charged, and the page says why.

**Lists as CSV.** A file with up to 1,000 lines is read in the database. The page shows which column was understood as which field; a person can change that. Nothing is recorded before a person takes the good lines. The doubtful ones stay with their reasons and come back as a file, in which no cell begins like a formula. The text of the file is erased when its lines are taken or another file replaces it. A file with a social insurance number is refused with the line.

**Logo.** PNG or JPG, told by its bytes. The page makes the picture smaller before it is sent, so a picture of up to 5 MB can be chosen; at most 0.5 MB are stored, because the logo stands on every paper and in every backup. Only the present logo keeps its picture. A paper that was issued holds its own (block 7.2).

**Who may do what.** The user of a CPA keeps customers and products and chooses the look. Suppliers and own taxes belong to the owner or the CPA. An AI assistant may record customers, suppliers and products for them. Taxes, look, logo, files, names from invoices, archiving and deleting are for a person in the web app.

**Differences from the private design,** each inside its rules: one pair of tables instead of one for each kind; the GST/HST number of a supplier is checked for its form only, like the number of the company in the settings; the answer about a T4A slip stays in the register of payees, where the slips look for it, and moves along when the name changes; a text of a mail that equals the text of the program is not stored, so a better text of a later version arrives.

## 9. Quotes, invoices, recurring invoices, credit notes (block 7.2)

**One kind of record, one form.** A quote, an invoice, a credit note and a recurring invoice are papers of one table with their versions and events (`trade_base.sql`). One form writes the first three kinds a person starts, with the finished paper beside it. The same writer draws the paper on the page and for the PDF (`dkSale_` in `agent/k4/desk.js`, ported to the Worker), so a person sees what the customer gets.

**One calculation.** `tfai_sale_check` takes the values of a form and gives back the content, the figures and every fault with its field; `sale_count` asks the same while a person types. The page counts nothing. The discount is spread over the lines with a running rounding, so that the parts add up to it. A tax is counted once on the sum of its lines. An own tax on top counts on the amount with the first tax.

**From the draft to the number.** A draft has no number and no entry. "Issue" checks everything again and does five things in one step: number, entry, fixed paper, order for the PDF, and the place among the income invoices with the mark "accepted". The button sends the version and a seal over what the person saw. If a rate or a price changed since, nothing is issued and the new total is named. A second press answers who did it and when. An AI connection prepares drafts and is refused at every step after that.

**What must be there.** An address of the customer and of the company, at least one line, a total above zero, a rate for the day when the currency is not CAD, and the GST/HST number when GST/HST is charged. A company that is registered on that day also says for each line which GST/HST applies; zero-rated and exempt are answers too. The day lies in an open fiscal year whose books are kept here and at most 31 days ahead.

**The entry.** Debit "Customers owe us" with the total. Credit the income account of each line, or "Sales and services", and each tax on its own account; a discount goes to "Discounts given". In another currency each line holds its amount and the rate. Accounts that are needed for the first time are added to the chart with their CRA code.

**Corrections.** An issued invoice never changes. "Credit a part or all" makes a credit note up to what is left; "Correct" credits the rest and makes a new draft with the same lines. What is credited beyond the open amount goes to "Customer deposits and credits".

**Quotes.** They need no books here, so a company with its books in Wave writes quotes too. An open quote can be changed: it keeps its number, gets a new version and a new PDF with `-v2`, and the earlier paper stays readable. The answer of the customer counts for the version that was open. One press makes the invoice draft, and a second press shows the same draft.

**Recurring invoices.** A plan prepares drafts and issues nothing. The daily run makes each day that is due exactly once, also after a standstill; the 31st becomes the last day of a shorter month. The days of a pause are left out. A change counts for the drafts to come.

**Mail and reminders.** The page writes the text in the language of the customer and opens the mailbox of the person. The server contacts no mail service. A reminder that is due stands on Home until a person notes that it was written.

**Who may do what.** The user of a CPA makes quotes and invoices, credit notes and plans, and takes the PDF; the prepared mail is grey. Everything else follows the state of the paper.

**Differences from the private design,** each inside its rules: a recurring invoice is a paper of the same table, not a table of its own; the PDF of a paper is not held back for the release by the CPA, because the user made it; it is not part of the files for the CPA's year and is never marked as out of date, because its content is fixed; the mail for a credit note has the fixed text of the program; a changed customer leaves currency, language and terms of the paper as they are; an own copy of an issued invoice that comes back through the Inbox is found as a second copy; a link of the invoice review to an invoice made here opens the invoice itself.

| Part | SQL | Worker, agent |
|---|---|---|
| Accounts for the entries, one function that writes an entry | `sale_book.sql` | – |
| Check, figures, paper, reading | `sale_run.sql` | `sale_view.js`, `sale_script.js` |
| Steps, entry, PDF, plans, list | `sale_act.sql` | `sale_view.js`, `web.js`, `home_view.js`, `store_write.js`; `agent/k4/desk.js` |

## 10. Payments, credits, refunds, receipts, statements of account, write-off (block 7.3)

**One record, four kinds.** A payment, the use of a credit, a refund and a write-off are versions in one table, `tfai_payment`. Each has one entry in the ledger, and a change makes a new version of both. One form writes the four kinds. While a person types, the server counts and the form shows the figures, the question that is open and the message beside its field; the page counts nothing.

**A payment.** The program proposes the shares: the invoice that the person named, else the one of exactly this amount, else the oldest first. One payment covers several invoices, one invoice takes several payments. A difference is never silent: the page asks whether it is a bank fee or whether the rest stays open, and a fee has an upper limit. What is above the shares is a credit of the customer in "Customer deposits and credits" and no income. In another currency each share leaves the books at the rate of its invoice, and the difference goes to "Exchange differences".

**The bank line and the hand.** The confirmation of the bank lines proposes the payment that was recorded by hand, or the open invoice of the same amount; the person can take each proposal off. A line and a payment by hand of the same account, direction and amount within ten days become one entry with two proofs. When more than one fits, the page asks, and until then the line stands in "To be clarified". Every other confirmed line of a company with own books gets an entry in "To be clarified", so that the bank account in the ledger agrees with the bank from the first day; block 7.4 asks for the purpose there.

**What the bank proves stays.** Such a payment cannot be taken out. It can go to another invoice with a reason, or its line can go back to "To be clarified". A payment by hand can be changed and taken out until a line proves it. A corrected bank line leaves the books until it is confirmed again, and keeps the number of its entry.

**Deposits and GST/HST.** Money before the invoice is a credit without tax; the tax arises with the invoice. This is the rule of the CRA for deposits: tax is charged when the deposit is applied to the price ([Special cases](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/charge-collect-special-cases.html), read on 2026-12-31).

**Write-off.** The page asks the conditions of the CRA as three questions: the tax was reported and remitted, the customer is at arm's length, the debt is a bad debt written off in the books. Only three times "Yes" takes the GST/HST part off, on line 107 of the return that is open on that day; the net amount is the cost "Bad debts". Without them the whole amount is a cost. When the customer pays after all, cost and tax come back in proportion, the tax on line 104. Sources, read on 2026-12-31: [Instructions for the return, lines 104 and 107](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/calculate-prepare-report/instructions-preparing-return.html); [RC4058](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/rc4058/quick-method-accounting-gst-hst.html): no adjustment for bad debts under the Quick Method. That a recovery is added under both methods, for a write-off that had taken tax off, is the builder's reading. The page of the returns names every bad debt behind lines 104 and 107.

**Papers.** The receipt of a payment and the statement of account use the writer of the invoice, in the language of the customer. The statement shows either what is open, by age, or every movement between two days with the opening and the closing balance. The page, the PDF and the prepared mail show the same figures, and the closing balance is the balance of the customer in the ledger.

**Order and rights.** An act that would contradict a later one is refused and names it: a credit that was used, a write-off after the payment, a return that was handed in. A payment, a use of credit and a statement are open to the user of a CPA; a refund and a write-off are not, and the prepared mail is grey for them. An AI reads and is refused at every other step.

**Other pages.** The invoice shows its payments, what is open and "Record a payment"; the list of invoices shows the average days until paid over twelve months; the customer shows the account. The invoice check takes the state of an invoice made here from these records and not from a guess.

| Part | SQL | Worker, agent |
|---|---|---|
| Table, links of the entries | `trade_base.sql`, `sale_book.sql` | – |
| Check, entry, bank lines and their proposals | `settle_run.sql` | `settle_view.js`, `settle_script.js`, `bookkeeping_view.js` |
| Steps, proposal, receipt, statement, invoice check, GST/HST | `settle_act.sql` | `settle_view.js`, `paper_view.js`, `trade_view.js`, `sale_view.js`, `gst_view.js`, `web.js`; `agent/k4/desk.js` |

## 11. Bills, what is to be paid, payments to suppliers (block 7.4, first part)

**The acceptance is the entry.** In a company that keeps its books here an accepted invoice gets its entry in the same step: both are stored, or neither. This holds for one invoice, for a list, for the press "Match invoices" and for an answer that changes the invoice. Every entry is made once, however often a call is sent. An AI connection can cause none. A bill is a version in one table, `tfai_bill`; it points to its paper, its supplier and its entry. Invoices of customers that come as a file use the same table with the other side.

**Lines.** A paper has one line with the account of the review until a person gives it more. Up to 200 lines hold the amount without GST/HST, each with its account, tag and note; one line may take the rest. If the lines do not add up, nothing is stored and the difference is named. The GST/HST follows the check of the paper: without the number of the supplier, for example, no tax is claimed and the whole amount is a cost, and the page says why.

**Who paid.** A bill that is open is owed to the supplier. A cost that the owner, a shareholder or an employee paid is owed to that person, only with the part that belongs to the company; a purely private cost gets no entry. Cash is paid at once.

**What waits.** A paper without a rate for its day, in a closed year, with something that is used for years and no first day of use, or with a bill by hand that may be the same, is accepted and has its number, but waits for its entry. The page "Waiting" and Home name the reason. When the reason is gone, the daily run or a press enters it.

**Paper will follow.** A bill by hand holds supplier, day, amount and account. It is owed from its day and stands on the list of missing papers. Its GST/HST waits on the tax account and is not in a return before the paper is there. When the paper comes with the same supplier and amount and nothing else fits, the two join by themselves; in every other case a person decides whether they are the same.

**Things for years, costs for months.** A line on an account for computers, equipment, furniture, vehicles or leasehold improvements asks for the first day of use and the class; the class is a proposal, the CPA decides it. The register of assets gets its entry in the same step, with the bill as its source. A cost or an income can be spread over months; the register of costs paid in advance keeps the plan, and the year-end entries of block 7.5 move the share of the next year.

**Credit notes of suppliers.** They lower the bill that the person names, or the only open one. What is left is a credit of the supplier in "Supplier credits and money paid ahead". It can be used for the next bill or be paid back.

**To pay.** All open bills by their due day, with a sum for each week and the balances of the bank, cash and card accounts beside them. The page only shows. "Paid" records a payment that was made elsewhere; its bank line proves it later. Payments to suppliers use the table, the form and the rules of block 7.3 with the sides exchanged. Money above the bills is paid ahead, or a bank fee when the person says so.

**A purchase without an invoice.** The bank line leaves "To be clarified" and goes to its cost account in the same entry, without GST/HST. When the paper arrives later, the line becomes the payment of the bill, and the cost counts once, with its tax.

**Taking back.** An invoice that is no longer accepted, or is found as a second copy, takes its entry back with the reason; the entry stays readable. A bill that a payment closes is not taken back; the refusal names the payment. A bill in a closed year is refused.

**Who may do what.** Bills, their payments and everything on the page "Waiting" are for the owner and the CPA. The user of a CPA reads them; the controls are grey and the server refuses. A company with its books in Wave sees the pages with the note where its books are kept.

**Differences from the private design,** each inside its rules: products are not chosen on the line of a bill, the account and the note say what was bought; the bills have one table for papers and for bills by hand, so that joining keeps the number and the history; the balances beside the bills are those of the ledger, because the entries of the bank lines keep them equal to the bank.

| Part | SQL | Worker |
|---|---|---|
| Table | `trade_base.sql` | – |
| Bills, papers, entries, registers, the press, purchases without an invoice, tools | `bill_run.sql` | `bill_view.js`, `bill_codes.js`, `invoice_review_view.js`, `match_view.js`, `home_view.js`, `web.js` |
| Payments to suppliers, credits, refunds | `settle_run.sql`, `settle_act.sql` | `settle_view.js`, `settle_script.js`, `trade_view.js` |

## 12. All transactions on one page (block 7.4, second part)

**One list.** The page "Transactions" holds everything that the books hold: invoices, bills, payments, bank lines and entries by hand, from block 7.5 also payroll and the year-end entries, the newest first, with who, what for, money in or out, state and paper. It filters by account, kind, state, paper, party, tag, days and the day of the last change, and it finds words and amounts. The filter stands in the address, so a second window shows the same lines. The sums above the list count all lines of the filter and not only the page. A line leads to its record: accounts, papers, bank lines, what it closes, and every version with person, time and reason.

**By hand.** Six forms: money in, money out, moved between own accounts, paid by a person for the company, something that is used for years, and a journal of 2 to 200 lines. An entry by hand is a version in one table, `tfai_booking`; it points to its entry in the ledger. The form shows the figures and the difference while a person types; the database counts them. A second press of the same form stores nothing new and shows the number of the first.

**What the tax needs.** The amount is typed with its tax; the page shows net and tax. The GST/HST of a cost waits on the tax account until a complete invoice is there: a file that a person attaches is kept as a paper, but only an accepted invoice brings the tax into the return. Without a paper, and in a company that is not registered or uses the Quick Method, the tax is part of the cost. Money received is a sale for the return only when a person chooses a rate, zero included.

**What a bank line was for.** A confirmed line without a purpose stands in "To be clarified". On its page a person gives it one purpose, or up to 50 parts with their own account, tax, tag and note; the last part takes the rest. The entry keeps the number of the line. For a line like an earlier one, or one that names a known supplier, the form is filled with the earlier purpose. An AI connection may propose a purpose and nothing else.

**What belongs together.** The program names pairs and a person decides. An entry by hand and its bank line become one entry with a proof. Two lines of own accounts, one out and one in, become one transfer with two proofs. A line that stands on two statements counts once. "Undo" takes each of these steps back; both sides then stand there again, with their history. An invoice that arrives later takes the place of the entry by hand, with its bank line and its parts.

**Many at once.** Up to 200 transactions take one purpose, one tax, one party or one tag, with one reason. Every line has its own answer: what cannot be changed, for example in a closed year, stays as it is and is named with the reason.

**Taking out.** Only an entry by hand without a bank line can be taken out, with a reason; it stays readable. What a bank statement shows stays; its purpose can be changed.

**Registers.** A computer, equipment, furniture, a vehicle or a leasehold improvement asks for the first day of use and the class, and the register of assets gets its entry in the same step. A cost or an income over several months goes into the register of costs paid in advance.

**Who may do what.** Entering, dividing, joining and taking out are for the owner and the CPA. The user of a CPA reads the page; the controls are grey and the server refuses. In a company with its books in Wave the list is empty, with the note where its books are kept.

**Differences from the private design,** each inside its rules: there is no table for groups of lines, because a transfer is one transaction with two proofs and a repeated line points to the line that counts. The kinds "Cost" and "Income" of an entry are what the forms "Money out" and "Money in" write. The label of a document is "Invoice or receipt", because "paper" alone is the name of the working papers of the CPA.

**A correction of the ledger of step 3.** In the released function `tfai_entry_post_do` a check could be worked out by the planner before its condition, and then refuse a correct entry without a reason. No company keeps its books here yet, and no page or tool calls the function. The function that writes entries since block 7.2, `tfai_entry_write`, does the check in a step of its own.

| Part | SQL | Worker |
|---|---|---|
| Tables | `trade_base.sql` | – |
| List, record, forms, entries by hand, lines that belong together, one change for many, proposals, tools | `post_run.sql` | `entry_view.js`, `entry_form.js`, `form_script.js`, `web.js`, `page_reads.js` |
| Offers for bank lines, proofs | `settle_run.sql`, `settle_act.sql` | `settle_view.js`, `bookkeeping_view.js` |
| The invoice that arrives later | `bill_run.sql`, `press_run.sql` | `bill_view.js`, `match_view.js` |

## 13. Accounts, reconciliation, files of the bank, investment accounts (block 7.4, third part)

**Accounts.** The page "Accounts" shows the five groups with balance, CRA code and number of entries for one year, and the accounts below another one under it. An account that a person adds below another one takes over its group and its code; a code that belongs to another group is refused, and a change of the code or the group asks for a reason. Each version stays readable. An account that the program itself needs, that has accounts below it or that has a balance cannot be archived; the page says which of the three it is. When the code of an account changes, the accounts below it that carried the same code follow, and the answer names them.

**Reconcile.** One card for each bank, card and investment account: the balance of the books on the last day of the statement, the entries that no statement shows yet, the confirmed or open lines that the books do not hold yet, and the balance of the statement. What remains is the difference. Nothing balances it: the page names the entries whose amount is not the one of their bank line and the entries by hand on the account of the money, and the year cannot be marked as reviewed until every difference is 0.00. An entry that no statement shows after 60 days is named. An account whose first statement begins with a balance asks for its opening entry. The comparison with an outside ledger stays where it was, on the page "Ledger".

**Files of the bank.** OFX, QBO and QFX are read by the database itself, without an AI: the version with tags that are not closed and the version in XML. A file is taken over only when its account, its currency, its days and its balance fit; otherwise it waits with its figures, and a person chooses the account, says on which side the balance of a card stands, has it read again or sets it aside. The number that the bank gives each line is stored with the line, so a line that comes in a second file is recognised; a bank that gives no numbers, or other ones each time, is recognised by day, amount, text and count. The number of the account is used for the comparison and not stored. The lines of such a file wait for the same confirmation as those of every statement.

**Investment accounts.** A statement of an investment account is read twice like every other statement, with its cash movements and its holdings, and its lines are confirmed like bank lines. A purchase or a sale of a security is not a cost and not an income: it moves money between the account and the investments. The cost of a sale is the average cost of all units of that security in the company; gain or loss is the difference. The register of investments is counted from the confirmed lines each time it is read and never typed. More sold than held, other units than the statement prints, and a value that stays without units are named and keep the year open. What a person has already booked or registered for the same purchase is not counted a second time.

**The average cost.** The CRA has the average cost of each unit of identical properties counted at the time of each purchase, and counts the expenses of the purchase to the cost (guide T4037, "Capital Gains 2025", Rev. 25, chapter on line 4 and the definition of the adjusted cost base; read on 2026-12-31: https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4037/capital-gains.html). That a sale leaves the average of the remaining units as it was follows from the same rule; the part of the guide on identical properties could not be opened in full and is to be read again in the final pass.

**Who may do what.** The owner and the CPA add, change and archive accounts and settle a file of the bank; the user of a CPA and a reviewer read. An AI connection reads both pages and changes nothing. In a company with its books in Wave the accounts can be read, and the controls are grey.

**Differences from the private design,** each inside its rules. In the example of criterion 15.28 the books hold 50.00 less than the statement, so the entry that is not on a statement yet is a payment and not a deposit; both directions have their test. The balance of a file follows from the statement before it or from the opening balance of the settings; without both, the first file is taken as the start.

| Part | SQL | Worker |
|---|---|---|
| Tables | `trade_base.sql` | – |
| Accounts and reconciliation | `books_run.sql` | `accounts_view.js`, `compare_view.js`, `cpa_papers_view.js` |
| Files of the bank | `bankfile_run.sql`; the agent passes the file on (`agent/k4/intake.js`) | `bankfile_view.js`, `bookkeeping_view.js`, `upload_view.js`, `home_view.js` |
| Securities | `invest_run.sql` | `compare_view.js`, `register_view.js`, `entry_view.js` |
| Offers, proofs, the year review | `settle_run.sql`, `post_run.sql` | `settle_view.js`, `review_view.js` |

## 14. Entries of payroll, GST/HST, the year-end and the CPA (block 7.5, first two parts)

**An act and its entry are one step.** In own books everything that a person approves, files or confirms writes its entry in the same step, or nothing is stored:

| Event | Act of a person | Debit | Credit |
|---|---|---|---|
| Pay run | "Approve" | Wages (gross), Benefits (share of the employer) | Payroll deductions owed, Wages owed (net); vacation pay on its own account |
| Return of GST/HST, Quick Method | The return is recorded as filed | HST, the part that the company keeps | Other income |
| Return of GST/HST, regular method | The return is recorded as filed | no entry: the invoices and bills hold the tax already | |
| Entry of the CPA | Recorded by the CPA or the owner | as entered | as entered |
| Year-end | "Book the year-end entries" | see below | see below |

A table (`tfai_book_act`) holds which act wrote which entry; an act has one entry at most, however often it arrives. A pay run that is opened again keeps its entry until it is approved again; then the same entry gets its next version. Such an entry is changed only where the act stands, never by hand in the list of transactions, and the same holds for the entry of an invoice. No AI connection causes an entry; an act that an AI prepares for a person is tried and rolled back whole, and it counts when the person confirms it in the web app.

**What was owed is paid by a bank line.** The confirmation of the bank lines and the page of a waiting line also offer the net wages of a pay run, the payroll deductions of a month and a GST/HST return, by amount, day and direction. Two pay slips with the same net amount are offered to two lines and a third line of that amount stays a question; the sum of a whole run is offered too. When a person takes the offer, the line books against the account where the amount stands, and the page of the payroll or of the GST/HST knows the payment. In the other direction a payment that is matched on those pages gives its bank line its purpose. Taking one back takes back the other.

**Year-end entries.** The page "Reconcile" shows the whole set of a year before it is booked: what each amount is for, how it was worked out, both accounts and the state. One press books it. The set holds

- costs paid in advance, income received in advance, costs not billed yet and income not invoiced yet, from the register: the share that belongs to other years, by the same share for every month or by days, as the register says; on the first day of the next year each is taken back;
- bank accounts in another currency at the rate of the last day, with the difference on "Exchange differences"; this stays;
- open invoices and bills in another currency, the same way; on the first day of the next year this is taken back, so that the payment meets the amount of the invoice.

The press stands for the set that the page shows; when anything changed since, it is refused and the new set is shown. A press after a change replaces the earlier set and takes out what is no longer needed; each entry keeps its number and its history. The press waits while a rate is missing, while an amount of the register has no account, or while an account in another currency has no opening entry; the page names each with the way to it. A year that is still running has no set, a closed year shows what was booked, a reviewed or filed year asks for the reason. A year that is over and whose set is not booked, or no longer right, cannot be marked as reviewed. When the next year opens, the daily run writes the entries that take the set back.

**What was confirmed and has no entry.** Bank lines that were confirmed and pay runs that were approved before their books were open, or whose rate came later, are named on the same page with their number; one press books them.

**Entries of the CPA.** In a year with own books an entry of the CPA is an entry of the books at once: it takes the accounts of the own chart, creates an account when the CPA writes a new name with its group and its CRA code, and stands on the list of transactions with its reference. There is no request for an outside ledger and no comparison afterwards. Taking it back takes the entry out. The papers and the draft of the return read it with the origin "CPA", as before. In a year with the books in Wave nothing changes.

**Who may do what.** The owner and the CPA press; the user of a CPA and a reviewer read, and the controls are grey.

**Differences from the private design,** each inside its rules. The set is booked and replaced only by a person; the daily run writes nothing but the entries of the next year that take a booked set back. When a figure changes after the press, the page and the review of the year name it, and the set waits for the next press. The value of customer deposits and of credits at suppliers is left as it is (section 7, number 15).

| Part | SQL | Worker |
|---|---|---|
| Table of acts | `trade_base.sql` | – |
| Pay run, GST/HST, what a bank line pays | `owed_run.sql`, `settle_run.sql`, `post_run.sql` | `settle_view.js`, `bookkeeping_view.js`, `entry_view.js`, `payroll_view.js`, `gst_view.js` |
| Year-end entries, entries of the CPA | `year_run.sql`, `books_run.sql` | `yearend_view.js`, `compare_view.js`, `cpa_papers_view.js`, `register_view.js` |

## 15. Change to own books (block 7.5, third part)

The page "Change to own books" is the fifth page of the bookkeeping. It leads through five steps, can be left at each of them and goes on where it stood, also on another device. What is kept between the steps are only the answers of a person; every figure, proposal and check is worked out again from the reports, the statements and the invoices when the page opens.

| Step | What stands there | Where it comes from |
|---|---|---|
| 1. Fiscal year | The first day of the books here. A year that is closed, filed, reviewed, kept here already, or that reports of the earlier program reach into, stands below with its reason | The fiscal years of the settings |
| 2. Trial balance | The trial balance of the last day before: both sums and the file | The import of the year, CSV or PDF |
| 3. Accounts | Each account of the earlier books beside its account here; open ones are asked for. An account can come over under its own name | In this order: what a person chose; what was matched before; the accounts of customers, suppliers, GST/HST, payroll and open questions; the bank account or card; the imported chart; the name; the words; the CRA code, when only one account has it |
| 4. Open invoices and bills | Each with name, number, day, due date, currency and open amount; a minus is a credit | The reviewed invoices that were not paid by that day, and the two reports of the earlier program. An invoice whose original is here is recognised and keeps its file and its tax |
| 5. Checks | Each check with its state and both figures, and the entries of the CPA that the trial balance does not have | see below |

A company without earlier books has no trial balance: the page asks for its bank accounts, the price of the shares and the beginning of its invoice numbers.

**The checks.**

| Check | Stops |
|---|---|
| The fiscal year can still be taken | Yes |
| Both sides of the trial balance are equal | Yes |
| Every account with a balance has its place here | Yes |
| The open invoices equal "Customers owe us", the open bills equal "We owe suppliers" | Yes |
| Each bank and card balance equals the opening balance of its first statement | Yes; without a statement, or with one that begins later, it stays as a question |
| The balances equal the closing balances of the year before in this system, with the entries of the CPA | Yes; each account that differs is named |
| Nothing stands on "To be clarified" | No; the amount is taken over and is a point of the review of the year until an entry brings it to 0.00 |
| Every account has a CRA code | No; the papers of the CPA wait for it |

**Take over** is one press of the owner or the CPA. It stands for the figures that the page shows; when anything changed since, it is refused and the new figures are shown. In one step it writes

- one opening entry with the whole trial balance: each account with its balance, income and costs of the earlier years in the retained earnings, and the entries of the CPA that were taken over;
- one entry for each open invoice, bill and credit. It stands on both sides of the same account, or moves a credit to its own account, so no balance changes and a later payment finds its paper. A paper in another currency holds its amount and its rate;
- the books of that year and of every later year, which are kept here from then on; the years before stay with the earlier program and can be read as before.

A paper of the opening is paid, written off and refunded like any other. It is not changed or taken out by itself; that happens when the change is taken back. Accounts of the earlier chart whose balance went to another account are archived; an account of that chart that is a bank account or card becomes the account of it.

**An entry of the CPA counts once.** An entry for the year before that the trial balance does not have is offered and goes into the opening balances when a person takes it. Where it is not clear, because the trial balance was imported after the entry, the change stops until a person answers. The answer holds for the trial balance it was given for; a newer one asks again.

**Taking it back.** With a reason, and while nothing else is booked from the first day on. The entries stay readable as taken out, and the books are kept in the earlier program as before. On the day of the take-over the daily run books nothing for the company, so that the day is there to look at the result.

**Who may do what.** The owner and the CPA. An AI may prepare each step; taking over and taking back belong to a person in the web app. The user of a CPA and a reviewer read, and the controls are grey.

**Differences from the private design,** each inside its rules. A statement that begins after the first day does not stop the change, because its opening balance is that of another day. Reviewed invoices that were open on that day are proposed even without the reports of the earlier program.

| Part | SQL | Worker |
|---|---|---|
| Table of the change | `trade_base.sql` | – |
| Steps, checks, take over, take back | `change_run.sql` | `change_view.js` |
| Opening papers in payments, bills and the list of transactions | `bill_run.sql`, `settle_run.sql`, `sale_book.sql`, `post_run.sql` | `bill_view.js`, `entry_view.js` |
| "To be clarified" from the opening in the review of the year | `books_run.sql` | `cpa_papers_view.js` |

## 16. The 15 reports (block 7.6)

"Company reports" opens with the 15 reports in four groups: statements, taxes, customers and suppliers, details. Each asks the same questions at the top, as far as it can answer them: the part of the fiscal year or any days, by invoice or by payment, a comparison with the earlier period or the year before, a tag, all lines or the totals only. The same address opens the same report again.

| Report | Days | Its checks |
|---|---|---|
| Profit and loss | from, to | The profit equals the change of assets less debts and equity |
| Balance sheet | one day | Both sides are equal |
| Cash flow | from, to | The closing balance equals the bank and cash accounts |
| Sales tax | from, to | Sales, tax on sales, tax on purchases and bad debts equal the draft of the GST/HST return |
| Wages and taxes | paydays | The employees add up to the summary; gross less deductions is the net pay; the payment notices; for a calendar year each line of the T4 Summary |
| Benefits and deductions | paydays | The deductions equal the gross pay in money less the net pay |
| Tax lines | from, to | The sums equal the Schedules 100 and 125 |
| Income by customer | from, to | The total equals the income in profit and loss |
| Aged receivables, Aged payables | one day | The total equals the balance of the account |
| Customer credits | from, to | The total equals the account for deposits and credits |
| Purchases by supplier | from, to | The total equals the bills of the period |
| Account balances | from, to | Debits equal credits |
| Trial balance | one day | Both sides are equal |
| Account transactions | from, to | The closing balances equal the trial balance |

A check that fails stands above the figures with both amounts, on the page and in the PDF. The checks that agree stand behind one line.

**One way to make them.** Every report is a table over the same lines (`tfai_rpt_lines`): each line of an entry with its account, amount, day, party and tag. A report says which line goes into which row and column; the sums are made in one place, and the entries behind a figure are the same lines without the sum. So a figure and its entries cannot differ by their way of counting. The press on a figure shows the entries with their sum; an entry opens its record with its paper; an opening balance, a row of Wave, an entry of the CPA and a pay run open their own place.

**By payment** (OD-196). An invoice or a bill counts with the share that was paid, on the day of the payment, and each of its accounts gets its part. The largest part takes the cent of a payment, and the payment that settles the rest takes what is left of every part, so nothing remains. A credit that is used counts as a payment of the invoice. All other entries keep their day. What customers and suppliers still owe is then not in the balance sheet, and the report says so. The cash flow counts money when it moves and is the same both ways.

**The reports of wages** go by the payday and show an employee with the last three digits of the social insurance number only. They are made from the pay runs, also for a company whose books are in Wave. Wages that were entered as opening figures stand as such.

**A year on Wave.** The other 13 reports show the figures of Wave as its report was read, with its file, its days and its basis. When no report of exactly these days is there, the nearest of the year is shown and the page says so. The system makes no PDF or CSV of it, because the original is on file.

**PDF and CSV.** "Save as PDF and CSV" writes both into the folder 50-Corp-Reports of the year, with the days and the basis in the name. They hold the figures of the page that was open. The same order again writes nothing; when figures changed since, the page says that the file is out of date. The PDF has the checks and the rule of calculation after the figures. A text that begins like a formula stays a text in the CSV.

**Left out of the return.** An account without a CRA code is either open or left out on purpose. The mark is a choice in the form of the account, needs a reason and stands in its history. The account keeps its balance in the books, in the trial balance and in its own list in "Tax lines"; it is no open point of the year any more. Any difference that it leaves in the schedules stays visible to the CPA.

**Words of the papers.** A paper of a year that is kept here does not speak of another ledger any more; one place (`tfai_rpt_words`) puts the words right when a paper is ordered.

**Who may do what.** The owner, the administrator of an own company, the CPA and a user who registered alone open every report and order its files; a reviewer reads. The user of a CPA sees which reports there are and opens what the CPA released.

**Differences from the private design,** each inside its rules. The reports show tax amounts with one sign, so that a column adds up. A tag can be chosen where lines carry one: profit and loss, income by customer, purchases by supplier, account transactions. A part of a fiscal year ends on the day before the next part begins, also when the year begins on the 29th to 31st of a month.

**Still to be looked at by a person:** the PDF as it is printed. Its text, lines and figures are tested; how it looks belongs to block 7.8.

| Part | SQL | Worker |
|---|---|---|
| Lines, sums, entries behind a figure | `report_run.sql` | – |
| The reports of the books | `report_book.sql` | `report_view.js` |
| The two reports of wages | `report_pay.sql` | `report_view.js` |
| Question, year on Wave, order of the files, words of the papers | `report_act.sql` | `report_view.js`, `page_reads.js`, `years.js` |
| Files | – | `agent/k4/desk.js` (layout REPORT), the same writers in `k4_port.js` and `store_write.js` |
| Mark "left out" | `trade_base.sql`, `books_run.sql` | `accounts_view.js` |

## 17. Internal reports and dividends (block 7.7)

### 17.1 Internal reports

"Internal reports" is the second part of "Company reports". It has nine parts for a fiscal year, one of its quarters or one of its months: the year on one page, months, costs, customers, cash, open amounts, tax and HST to set aside, the owner's account, unusual entries. Each part begins with its most important figure, then comes the comment, the charts, the tables and the checks.

**Every figure comes from the ledger.** A part is made of the same sums as the 15 reports (section 16), so the two cannot differ. Each figure leads to the report it comes from, to the entry, or to the place where its rule stands. A figure that is put together from several reports has no way of its own; its parts have.

**A part that is running** ends today. It is compared with the same days of the year before. An ended year is compared with the year before as a whole.

| Part | Content |
|---|---|
| The year on one page | Income, costs, profit, money and the tax to set aside, each with the earlier period |
| Months | Income, costs and profit of each month |
| Costs | Each cost account, its share, the earlier period, the change |
| Customers | Income by customer and its share |
| Cash | Money by month; for the running part also the next 90 days, week by week and payment by payment |
| Open amounts | Receivables and payables by age |
| Tax and HST to set aside | What is owed, when it is due, and what the books do not hold yet |
| The owner's account | Movements and balances of each owner, and the day by which an advance has to be repaid |
| Unusual entries | The same payment twice within ten days, a journal of a Saturday or Sunday, full thousands entered by hand without a bank line and without a paper, a balance on the unusual side |

"Unusual entries" names the rule that found an entry and says that this is no fault.

**The comment.** An AI, or a person, writes at most five sentences for a part. The program reads every number in them, in English and in Chinese, and looks it up in the figures of that part: amounts to the cent or, from 100.00 on, in whole dollars, percentages, days and months, and counts. A number that is written as a word is refused, because it cannot be looked up. A sentence with a number that is not there is left out and the page says how many were. What an AI wrote is a draft marked "Written by AI" until a person releases it; a person can change it, and a sentence that a person types is checked in the same way. When figures change after the release, the page says that the comment was written for earlier figures, and a number that is no longer right is marked.

**Charts.** Six parts have charts. They are drawn by the server as plain vector graphics, without a script and without a library. Each stands above the table that holds the same figures. Costs are hatched and the profit is a line with points, so the series can be told apart without colour. The three colours of each of the three looks were checked for contrast and for the common kinds of colour blindness.

**One file.** "Save the nine parts as PDF" writes all nine parts with the released comments into 50-Corp-Reports of the year. Drafts are not in it.

**Who may do what.** The owner, the administrator of an own company, the CPA and a user who registered alone see all parts and release comments; an AI only writes drafts; a reviewer reads. The user of a CPA sees the files that the CPA released.

### 17.2 Dividends

"Dividends" is the last entry of the menu. The page begins with the amount that is possible today. It is the lowest of three:

| Limit | How it is counted |
|---|---|
| Earnings | Retained earnings and the profit of the year to date, less dividends declared, less income tax that is not in the books yet |
| Assets | All assets, or the lower value that a person enters, less debts, less that income tax, less share capital |
| Cash | Bank and cash, less everything that has to be paid in the next months (three, or 1 to 12 as chosen): bills, cards, wages, payroll deductions, GST/HST, taxes, loans, recurring costs, declared dividends. Money that is still to come in is not counted |

Each part of a limit opens its figure or its list. When a limit is nil or less there is no plan, and the page names the limit and its amount. What the figures do not know stands beside them: an opening balance that is missing, a confirmed statement older than 35 days, bills that are not in the books, transactions to be clarified.

**Where the limits come from.** The first limit is the rule of this product for a dividend out of earnings. The second and the third follow the two conditions of section 38(3) of the Business Corporations Act of Ontario, read in an article of the law firm Fogler, Rubinoff LLP of 10 June 2019 (https://www.foglers.com/insights/declaring-a-cash-dividend-remember-the-solvency-tests, read on 2027-01-01): the company must be able to pay its liabilities as they become due, and the realizable value of its assets may not fall below its liabilities and its stated capital. They hold on the day of the declaration and on the day of the payment, so the program counts on both. What was not read is in section 7, number 35.

**From the plan to the payment.** A dividend passes five states and can skip none.

| State | What makes it |
|---|---|
| Proposed | The holder of the company accepts a plan. The draft of the resolution is written |
| Declared | The signed resolution is chosen from the documents, with its day. The register of dividends gets one line for each person, and the books the debt |
| Payable | The day of payment has come. The limits are counted again |
| Paid | A bank line is confirmed as the payment of each share |
| Verified | Name and day of every payment agree, or a person has looked at it |

A plan alone changes neither register nor books. A bank line that is called dividend stays an open question until a declared dividend stands behind it. The system never pays; it says whom the holder has to pay.

**The parts** follow the number of shares in the register. They are rounded so that they add up to the cent; the order of the register decides who gets the last one. A person without shares gets nothing and stands in the plan with nil.

**An eligible dividend** is possible only up to the balance of the general rate income pool that stands in the registers as confirmed by the CPA or as taken from a filed return. Accepted plans do not reserve it, so the pool is counted again when the signed resolution is entered. When another eligible dividend has used it since, the page names what is left and a person decides, as with the three limits.

**Who may do what.** The holder of the company accepts: the owner, the administrator for an own company, a user who registered alone, or the CPA for the companies they hold. A CPA who was added to an own company and an AI can propose. The user of a CPA sees that the CPA plans the dividends.

### 17.3 Differences from the private design

Each is inside its rules.

- A limit that is passed on the day of the resolution or of the payment is a warning that a person answers, no refusal: a resolution that was signed is a fact.
- Own books are needed for both. A company whose books are in Wave sees the page with the way to the change; its declared dividends stay readable.
- The holder alone accepts a plan. In a company of a CPA that is the CPA.
- The list of AI steps has a new step, the comments, which comes when a fiscal year has ended. It has none for a dividend: whether there shall be one is the decision of the holder, and an AI proposes a plan when it is asked.
- "All costs" is no figure of its own in the year on one page, because no single report holds it; cost of sales and costs each open their report.
- The PDF holds the tables and not the charts.

### 17.4 Files

| Part | SQL | Worker |
|---|---|---|
| Due days, outlook, income tax ahead, the three limits | `dividend_run.sql` | – |
| Plan, resolution, states, page | `dividend_act.sql` | `dividend_view.js` |
| Nine parts, comments, file | `pack_run.sql` | `pack_view.js`, `chart.js` |
| Tables | `trade_base.sql`: `tfai_dividend_plan`, `tfai_pack_text` | – |
| Payment of a share, matter of the overview | `owed_run.sql`, `settle_run.sql`, `dividend_act.sql` | `settle_view.js`, `home_view.js` |
| The step "comments" of the AI | `pack_run.sql` | `task_view.js`, `system_ai.js`, `ai_view.js` |
| Files | – | the layouts LETTER and REPORT of `agent/k4/desk.js`, unchanged |

## 18. The new standard, the look, one invented year (block 7.8)

From step 7 on a page counts as finished when every button has a test with its expected result, every field says what is wrong and where, and every figure leads to its original (OD-175). This block proves it for the step and corrects what the proof found.

### 18.1 The list of the standard

[`TFAI_NEXT7_Standard_List.csv`](TFAI_NEXT7_Standard_List.csv) has one line for each page, step, button, link, field and report figure of the step, with what it does, the rule of a field, the expected result and the test. One more line stands for each page of the whole program, with what it does not meet yet. On GitHub a browser opens the 106 pages of the step in nine combinations of width, language and style, reads what really stands on them and compares it with the list in both directions. It presses each button and link with the keyboard.

What does not meet the standard yet is named there with "NOT YET" (section 7, numbers 36 to 38). The full pass works through these lines.

### 18.2 Every field rule

Each of the 60 rules F-468 to F-527 gets one right and one wrong value, on the page and as a call of an AI. The wrong value comes back with its sentence beside the field, in English, Simplified and Traditional Chinese, and nothing is stored. The test found one fault: a note of the dividend plan left one English word in the Chinese text.

### 18.3 One invented year

[The test plan](TFAI_NEXT7_Invented_Year.md) was worked out by hand before the test ran. The test does every step with the tools of the pages. The year found seven faults of the program. All are corrected:

| Fault | Correction |
|---|---|
| An entry by hand with its paper, or with the name of a supplier, stood in the invoice check as an entry without an invoice | `press_run.sql`: the check reads the link of the entry to its paper |
| A bill that was booked as a computer was asked again whether it is an asset | `bill_run.sql`: the answer of the booking counts |
| A number in US dollars made a gap in the series of the invoices | The suffix of the currency belongs to the series |
| The payroll deductions owed did not ask for the payroll paper | `books_run.sql`: the paper is asked for by the purpose of the account |
| The year-end value of an account in US dollars asked for a bank line | `books_run.sql`: an entry of value only has no line |
| The reconciliation missed the employer's share of each pay run | It finds the wages by the kind of the entry |
| When payroll began in October, the calendar opened the slips of the year before, with a day that had passed | `owed_run.sql`: slips whose day has passed are asked for only when pay or a dividend of that year is recorded |

### 18.4 The lines of the T2 draft

[`TFAI_T2_Line_Table.csv`](TFAI_T2_Line_Table.csv) names every line that a draft prints, with its form, the revision that was read and the source. The test compares it with every draft in both directions.

Two lines were wrong and are corrected: Schedule 1 put the amortization of intangible assets on line 104 together with that of tangible assets (it is line 106), and the return named "312 to 355" although line 312 is not on the form (now "313 to 355"). Schedule 141 has new numbers since the revision of 2023; the draft follows them. Read on 2026-12-28 to 2027-01-01: T2 E (22), Schedules 1 E (19), 4 E (21), 5 E (21), 7 E (21), 8 E (20), 24 (04), 50 E (19), 141 E (20) and 500 E (20) as copies of a publisher of tax software, the guide T4012 and the page of RC4088 (Rev. 23) of the CRA, and the release notes of two programs for the new Schedule 141. Section 7, number 42 names what was not compared.

### 18.5 Speed

With 20,000 entry lines each of the 15 reports, the internal report and the dividend plan open within one second, and a page of 50 transactions within 300 milliseconds. Two pages were slower at first: PostgreSQL compiled the large statements of the cash flow and of the dividend plan on every call, which took longer than running them. `tfai_api_call` now switches this compilation off for the time of a call.

### 18.6 The look

The pages and the papers were drawn on GitHub and looked at one by one: every page on a wide screen in English and on a phone in Chinese, the pages with charts at 1,100 pixels as well, eight pages in the other two styles in Traditional Chinese, every paper for a customer in its three layouts and three languages, the 15 reports, the payroll reports, the internal report and the resolution. [The look list](TFAI_NEXT7_Look_List.md) names each with its result, what was corrected, and what a picture from GitHub cannot show.

### 18.7 What the first full test run found

The first run of the whole suite on the finished step (commit `57c5734`) had 9 failures, and one test file could not start. One of the nine was a fault of the program: eight functions looked at their input before they checked that the call was a verified one, so a call from outside got the answer "wrong input" instead of "not a verified call". It was refused either way and saw no data. The check of the call now stands first in `trade_run.sql`, `sale_act.sql` and `report_act.sql`. The release manifest did not name the package MAIL_INTAKE_V1 yet, and that package held an invented mail address; both are corrected. The other failures came from tests that looked for the markup or the wording of before this step, and the file that could not start shared the name of its database with another one.

### 18.8 What the first review found

ChatGPT reviewed commit `59ec066` on 2027-01-02 ([record](../reviews/independent/TFAI-NEXT7-REV-CHATGPT-001.md)) and named two wrong results. Both were true and are corrected.

| Finding | Correction |
|---|---|
| Two eligible dividends could be accepted one after the other, each within the general rate income pool. The second signed resolution was entered without a word, although the first one had used the pool | `dividend_act.sql`: the pool is counted again at the signed resolution; the page names what is left, and a person confirms or talks to the CPA (F-526) |
| Money received with "0 %" as its tax counted as a sale in line 101 of the GST/HST draft, but was missing in the report "Sales tax" | `report_book.sql`: the report takes the same parts as the draft. With it a second fault is corrected: a part that is marked as no sale counted as "Sales without tax" when a taxed part with the same account stood beside it |

The second round read only these corrections, at commit `6debc05` ([record](../reviews/independent/TFAI-NEXT7-REV-API-002.md)): both are corrected, nothing new that blocks. It named two points that it could not see and took as given. The builder looked them up, and both are so: `tfai_dividend_grip` takes off the eligible dividends that were declared since the day of the confirmed pool, and `tfai_booking_sales` joins the parts of a booking with its figures by their order, with the amount before tax, as the report does.

The review of step 7 ends with this round. What it does not show: the first round named no list of the parts that it had read, so a part of step 7 without a finding is not shown to be free of faults.

### 18.9 Files

| Part | File |
|---|---|
| List of the standard and its test | `docs/design/TFAI_NEXT7_Standard_List.csv`, `tests/test_standard.py`, `worker/test/standard_run.mjs`, `worker/test/step7_all.mjs` |
| Field rules | `tests/test_field_rules.py`, `worker/test/field_rules.mjs` |
| Invented year | `docs/design/TFAI_NEXT7_Invented_Year.md`, `tests/test_invented_year.py` |
| Lines of the T2 draft | `docs/design/TFAI_T2_Line_Table.csv`, `t2_run.sql`, `tests/test_t2_draft.py` |
| Pictures | `tests/test_step7_pictures.py`, `tests/pictures.py`, `worker/test/pictures.mjs`, `worker/test/chrome.mjs` |
| Look of pages and papers | `worker/src/look.js`, `agent/k4/desk.js` |
