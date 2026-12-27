# Next version, step 4: import, review and pay slips — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-004 |
| Requirement | TFAI-NVR-002 revision 0.12, OD-160 and OD-161 among others; the requirements R-… and the criteria (numbers such as 9.22) are those of the private design, revision 9 of 2026-12-26. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-003](../../governance/decisions/TFAI-DEC-NEXT-003.md) (Owner order of 2026-12-27). Invented data only; merge and go-live need a separate Owner authorization |
| Branch | `feat/next-step4-import-review`, on `feat/next-step3-roles-ledger` (step 3, `bc8d6c6`) |
| Schema | banking 0053 to 0060, schema head 74 (production: 62); 21 new tables, 22 new tools (273 in all) |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. The result of the independent review stands there too. Not deployed |

## 1. What this step builds

| Part | Migration | SQL files | Page |
|---|---|---|---|
| Exchange rates of the Bank of Canada, own rates | 0053 | `fx_*.sql` | Exchange rates |
| Review of every invoice, numbers of the invoices | 0054 | `review_*.sql` | Review of the invoices, opened from Invoices |
| Import of a whole year, the fifteen reports of Wave, reader of PDF text | 0055 | `wave_*.sql`, `agent/k4/reader.js` | Import the year, opened from Ledger Reports |
| Statements as a batch with one confirmation | 0056 | `lines_*.sql` | Bookkeeping |
| Timesheets, approved pay runs, pay slips, costs of office and vehicle outside the invoices | 0057 | `pay_*.sql` | Payroll, Office and vehicle |
| Changes in the Inbox until the year is closed | 0058 | `inbox_change_*.sql` | Inbox |
| Settings from papers, numbers of an account by date, notices of the CRA, order of the AI's work | 0059 | `papers_*.sql` | Settings, Home, AI Tasks |
| Limits 33 and 37 of step 3 | 0060 | `client_papers_*.sql` | Settings |

One rule stands behind all of it: an AI reads, checks and proposes; the database calculates; a figure counts after the check that belongs to its kind, and where a person has to decide, only the press of the CPA or the owner on a page counts. The same call by an AI, by a client or by the administrator for a company of others is refused.

## 2. Exchange rates

An amount in a foreign currency is converted at the rate of its transaction day. The order is: an own rate for that currency and day; the Canadian amount on the statement; the daily rate of the Bank of Canada.

- The server asks the Bank's public service by itself. The question holds currencies and days and nothing else. The answer is taken as a whole or refused as a whole. A failure is logged, and the third in a row gives one notice.
- On a day without a rate the latest earlier one counts, with its own day beside it. More than seven days older: "old rate". Before the Bank publishes: "provisional"; it is replaced by itself, and an accepted invoice stays accepted.
- Without any rate the amount stops and is named. A rate proposed by an AI never counts.
- A corrected rate of the Bank is a new version. An open year is calculated again and its changed amounts are listed; a closed year keeps its amounts. The same holds for rates typed in before this version.
- A year is not "Reviewed" while an amount has a provisional rate or none; amounts at an old rate are listed and accepted with the press.

## 3. Review and numbers of the invoices

An invoice counts, and gets its number, when a person accepted it. Before that it stands in no cost, no tax and no report. The review shows the original beside the values, with the result of the fixed checks and of the AI. There is no way to accept several at once. What a fixed check refuses cannot be accepted, whatever the AI says. The decision of a person stays when the AI runs again.

Numbers have the form `T-Y25-0001`, and `T-Y25-0003-USD` for another currency; `Y25` is the year in which the fiscal year begins. Income and expense count by themselves. The beginnings come from the name of the company and can be changed until the first number is given. A number is never given twice: when an invoice moves or is taken out, its number stays in the list as void. A printed number of the own series is taken over when it is free.

An acceptance that a person gave before this version goes on under that person and that time, and the list and the review say where it came from:

- accepted on the page Invoices;
- accepted in the Inbox, by a person, before the file was registered;
- accepted with the closing of the fiscal year, for an invoice that stood in the figures of a year that is closed. Such a year takes no review and keeps its amounts.

The stored data tell a person from the system: a decision of the Inbox has its person, a file that the system had only registered has none. An invoice without such an acceptance waits for its review, and so does an accepted file that was read but not yet taken into the list of the invoices. It is listed there, it is counted as "not reviewed yet", and it stands in no figure before that. An AI does not replace a carried acceptance by a new reading. The next decision of a person takes its place.

One file counts once, however often it was read. Of the readings of a file exactly one is in force: for an accepted invoice the reading that was accepted, or, for an acceptance from before this version, the one that was taken in first; for an invoice that waits, the newest. The list, the figures, the search for doubles and the review use this one only. While an invoice is accepted, no second reading is stored beside it. If one waits with several readings, the review says so, and the press of the person ends the other readings.

The same holds for a cost of office or vehicle. A second entry with the same document is accepted only with a reason, whatever its amount. When the document of a cost is accepted as an invoice, it counts there and no longer among the costs.

## 4. Import of a whole year

One press takes every paper of a year folder. For every kind, found = processed + waiting + refused, and every file is named.

**A report with text** (PDF or CSV of Wave) is read by a fixed program and used when it passes six checks: company, period and basis; every page there; every row belongs to an account; each running balance; the totals of each account; agreement with the trial balance. No AI takes part and nobody confirms it. Without a trial balance of the year-end the remark "checked without a second report" stands at the import, at the comparison and at the paper made from it.

**A picture** is read by an AI, passes the checks that are possible, and waits for one confirmation of the whole beside its original.

Rows after the year are kept for the next one. Rows before the first year are asked once: this year, or opening balance. A closed year is never touched; what was not taken from a report is listed. A newer report of the same period is a new version that shows which rows changed.

## 5. Statements

All statements of a year are read and checked together. Their lines stand in one list, one line for one transaction. No line counts anywhere before a person confirmed it: not in the reconciliation, the comparison with the invoices, the payroll check, a report or a balance. This closes limit 1 of step 3. One press confirms exactly the lines shown; if one changed meanwhile, nothing is confirmed and the line is marked. A statement that does not add up, a missing month and a second reading that differs are named above the list, and the others can be confirmed.

What a line is for, its note and its paper are stored when a person says it on the page. From an AI they are a proposal on the page Decisions; it is bound to the lines as they were and is refused when one of them changed.

## 6. Timesheets, pay slips, costs

- The system makes one Excel form for each employee and period, and an empty one. A completed form is read by a fixed program and counts once. Any other form is read by an AI and waits for a person.
- Days that do not add up to the printed total, a missing approval, and one week on two papers wait or count once.
- An approved pay run gives a PDF for each person, all of them together, and a payment notice with the net pay, the amount for the CRA and the due dates. The pay slips also lie in `26-Timesheet-Payroll/Pay-Slips` of the Inbox. They are recognised as made by the system and never read as a wage. Nothing is paid.
- Before the first pay run of a calendar year the system asks for wages paid outside of it.
- A cost of the home or the vehicle that is not among the invoices is entered with its receipt and who paid it. Entered and reviewed amounts have separate totals; only reviewed ones count. An AI neither reviews a cost nor replaces one that a person accepted. What a person paid is owed to that person; no bank account moves.

## 7. Inbox, settings, notices, work of the AI

**Inbox.** Until the year is closed, the CPA or the owner corrects year and kind of a file or takes it out. The copy follows, the number of an invoice becomes void, and everything that used the file is marked as out of date and made again. The original is never changed or deleted. If the figures of a reviewed year change, the lines are shown first. A file that arrives twice, in the wrong year or in the wrong folder waits with its reason.

**Settings.** "Fill from documents" shows what the papers of the company say about each field, with paper and date. If papers differ, a person chooses. Nothing is stored before "Save". A saved group is locked until "Change", and every earlier version can be read. An account keeps its identity when its card gets another number: each number has its first day.

**Notices of the CRA.** A letter is shown with what was read; a person confirms kind, date, amount and due date; the to-do on the Home page follows and leads to the letter.

**Work of the AI.** The page AI Tasks lists the steps of a year in the order of the work. A step that waits for an earlier one offers no text for the assistant.

## 8. Limits of step 3 that are closed

| Limit | What changed |
|---|---|
| 1 | Every reader of statement lines takes confirmed lines only (section 5) |
| 33 | Drafts of T4, T4A and T5 and earlier payroll reports of a calendar year go to the client's `99-From-CPA` with the fiscal year that holds their 31 December |
| 37 | "First year to process" is named by the year in which the fiscal year begins; a value stored under the earlier rule stays valid. The second half of the limit remains: see limit 34 below |

**A defect that was there before.** On the page Settings the fields of a bank account that already had a name were not shown, so saving that page was refused (`E-ACCOUNT-REMOVED`). It is corrected here (`worker/src/settings_view.js`). The live version has the same line; no data can be lost by it, because the database refuses.

## 9. Acceptance criteria

Builder tests, written from the criteria; the result of each run is in the pull request.

### Home, settings, tasks

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 5.10 | R-037 | Notices of last year first, earlier ones after one press | A notice without its year | `test_settings_papers`: a letter is confirmed; `settings_papers.test.mjs` |
| 5.15, 10.7 | R-043 | The original opens from invoice, line, cost, timesheet and letter | A search in Drive | page tests of each part |
| 6.1, 6.3 | R-051 | Each field with its paper; two addresses are both shown | A value stored without "Save", one taken silently | `test_settings_papers`: the papers say each field |
| 6.2 | R-052 | A wrong business number is refused; the correction is a new version | The earlier version is lost | `test_settings_papers`: a wrong number |
| 6.4 | R-052 | Statements of the old and the new card number belong to one account | A second account | `test_settings_papers`: the statements of the old |
| 18.5 | R-135 | Kind, date, amount and due date wait for confirmation; the to-do leads to the letter | A to-do without its letter | `test_settings_papers`: a letter is confirmed |
| 19.5 to 19.7 | R-136, R-138, R-139 | Steps in order; an amount that failed a check is not used; a sentence in a paper is only text | A later step first; the amount in a report | `test_settings_papers`: a letter is confirmed; the work of the AI |

### Inbox

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 7.5 to 7.7 | R-057, R-059 | The same content is named with the earlier file, also under another name; another company takes it normally | A second entry; a hint about the other company | `test_inbox_change`: the same content; the same change does not reach |
| 7.8, 7.9 | R-060 | A wrong year or kind waits for a person | The AI changes it | `test_inbox_change`: the year and the kind |
| 7.14, 7.16 | R-061, R-062 | The copy follows, the number is void, what used it is made again; a file taken out does not count | An old figure looks current; the original is erased | `test_inbox_change`: a corrected invoice; another kind and a removal; the copy follows |
| 7.15 | R-061 | A closed year refuses everyone | The file changes | `test_inbox_change`: a client changes nothing |
| 7.17, 7.18 | R-063 | Processed offers no change; of 20 files 18 are processed and 2 wait | A file is lost | `test_inbox_change`: twenty files; the copy follows |
| 7.20 | R-066 | A mail with the labels of two companies waits; an own answer is skipped | The invoice at both companies | `test_inbox_change`: a mail with the labels |
| 7.22 | R-067, R-174 | A pay slip of the system is neither read nor copied | Wages count twice | `test_pay_runs`: a pay slip of the system |

### Import of a year

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 8.1, 8.10 | R-069 | The four numbers of each kind add up; a second press goes on with the rest | A file in no count, or processed twice | `test_year_import`: one press takes every paper |
| 8.2, 8.17, 8.18, 8.20 | R-070, R-169 | Used after six checks without a confirmation; the remark without a trial balance; the same content once; the same rows each time | A confirmation of pages; doubled rows | `test_year_import`: a report with text; a report that fails; `k4_reader.test.mjs` |
| 8.3, 8.4, 8.15 | R-070 | A changed digit, a missing row or page, exchanged amounts: page, account and row are named | The rows are used | `test_year_import`: a changed digit; a ledger that differs |
| 8.5 | R-070 | The CSV gives the same balances | Another figure | `test_year_import`: a report with text |
| 8.6, 8.7 | R-071 | Later rows wait for the next year; earlier ones are asked once | The system decides alone | `test_year_import`: rows after; rows before |
| 8.8 | R-072 | A new version with the changed rows | Doubled rows | `test_year_import`: a new version |
| 8.9, 8.19 | R-170 | A picture waits for one confirmation, also when all sums agree | A figure is used before | `test_year_import`: a picture |
| 8.11, 8.16 | R-075 | Fifteen reports known by title and period; another company, year or basis stops | It is imported | `test_year_import`: the fifteen reports; a report that fails |
| 8.12, 8.13 | R-073, R-074 | An entry of the CPA is taken for a filed year; only open days of a report are taken | The whole report is refused | `test_ledger_book`; `test_year_import`: a report over |
| 8.14 | R-136 | Without the AI the papers wait and are named | A guessed amount | `test_year_import`: one press takes every paper |

### Invoices and exchange rates

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 9.1 to 9.3 | R-076, R-077 | Nothing counts before a person pressed; the next one follows within a second | Several accepted at once | `test_invoice_review`: nothing counts; thirty invoices |
| 9.1 | R-076 | After the update an earlier acceptance of a person counts, with its person, time and basis | An invoice that only the system took in counts, or is missing without being listed | `test_invoice_review`: an acceptance of a person before the review |
| 9.1 | R-076, R-078 | A file that was read twice counts once, also after the update and beside the costs | The same document in two amounts | `test_invoice_review`: a file counts once; an acceptance of a person before the review; `test_cost_items`: one document counts once |
| 9.4 to 9.6, 9.14, 9.22 | R-079, R-171, R-181 | Numbers by the fiscal year, each series by itself, a void one never again, a second year with the same beginning goes on | A number twice | `test_invoice_review`: the number carries; a second year |
| 9.7, 9.8, 9.18 | R-078 | A wrong sum is not accepted; a double waits beside the first; none of ten faults is "in order" where a fixed check fails | The AI overrules a check | `test_invoice_review`: what a fixed check refuses; ten prepared faults |
| 9.9, 9.10, 9.15 to 9.17 | R-080, R-172 | The printed number is kept and found; beginnings from the name; used or equal beginnings are refused | A changed number on an issued invoice | `test_invoice_review`: the income series; a company that set nothing |
| 9.11, 9.12 | R-081 | A receipt without the supplier's number claims no tax; a paper that is no invoice uses no number | The tax is claimed | `test_invoice_review`: a receipt without |
| 9.13, 9.23 to 9.35 | R-124, R-187 to R-192 | Section 2 | A guessed rate | `test_exchange_rates`, `rates.test.mjs` |
| 9.19 to 9.21 | R-160 | The decision of a person stays; a later change has its reason; a client is refused | An unnoticed change | `test_invoice_review`: the decision of a person |
| 13.9, 13.10 | R-099, R-196 | "Reviewed" is refused for a provisional or missing rate and an unconfirmed line; old rates are listed | The line is closed with the year | `test_exchange_rates`; `test_year_identity`; `test_statement_batch` |

### Statements, payroll, costs

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 11.14, 11.20 | R-195 | All statements in one list; the repeated and the one that does not add up are named | A line counts before the press | `test_statement_batch`: a year of statements; a statement that does not add up |
| 11.15 | R-195 | One transaction, one line | An amount outside the window | `bookkeeping.test.mjs`: one row (structure; the widths were not measured) |
| 11.16 | R-195 | Two exchanged amounts wait with a question | Used because it adds up | `test_statement_batch`: a reading with two exchanged |
| 11.17 to 11.19 | R-196 | Each line confirmed once; a changed line stops the press; a client says what a line is for and confirms nothing; an AI only proposes it | A line that was not shown; a class in the name of a person who did not give it | `test_statement_batch`; `test_ledger_book` |
| 11.21 to 11.23 | R-197 | Only the corrected line waits; earlier statements stay accepted | All lines wait | `test_statement_batch`: a correction; `test_ledger_book` |
| 10.1 to 10.5 | R-082 | Three forms, one week; both totals shown; days go to their periods | Hours doubled | `test_pay_runs` |
| 10.6, 15.8 | R-084, R-085 | Separate totals; a cost a person paid is owed to that person | An unreviewed amount counts; a bank account moves | `test_cost_items` |
| 10.8 | R-083 | Differences by person and period | A changed pay slip | `test_pay_runs`: hours that differ |
| 10.9 to 10.12 | R-173, R-174 | Forms, pay slips in two places, a second version beside the first | A file is overwritten | `test_pay_runs` |
| 17.7 | R-129 | Reports by fiscal year; slips by calendar year | — | `test_payroll_fiscal`, `test_r1c_clients` |
| 18.1, 18.4 | R-131, R-134 | Payment notice; the question about wages outside | A payment | `test_pay_runs` |

## 10. Go-live steps (only with the Owner's separate consent)

This step goes live with steps 2, 3 and 5 (go-live 1), not alone.

1. Before the update, list the files that were registered more than once (limit 37), with the read-only query below. After the update only one reading of a file counts, for an accepted file the one that was registered first, and the amount of the other one leaves the lists and totals without a notice. For each file decide with its original: one invoice read twice needs nothing if the first reading is right; a file with several invoices is split and each part is uploaded by itself. The query reads production data, so it needs the Owner's consent. It runs as the owner of the database: the rights by row hide the data of a company from another user, and the list would then be empty without an error.
2. After the steps of the note of step 3: banking 0053 to 0060, then the Worker.
3. In Apps Script: add `agent/k4/reader.js`, paste `agent/k4/desk.js` (version `k4-desk-6`), `intake.js` and `backup.js`. The database is updated first.
4. Check that the timer fetches the rates of the Bank of Canada, and read the list of amounts of open years that they changed.
5. Open the review of the invoices for each open year: the invoices that wait were taken in by the system without the acceptance of a person. Review them, look at the accepted ones with the remark that the file was read more than once (only the first reading counts after the update), then check the invoices of each open year once on the page Invoices, income and expense; until then a stored run shows the figures of the older version and is marked as out of date.
6. Compare one report of Wave of each kind with its original: the layouts in the tests are invented (limit 9).
7. Read one real mailbox with the labels of two own companies.
8. Compare the number of records and the sums of each company before and after.

The query of step 1:

```sql
SELECT x.company_id, x.source_id, count(*) AS readings
  FROM (SELECT company_id, source_id, record_id FROM public.tfai_supplier_document
        UNION ALL SELECT company_id, source_id, record_id FROM public.tfai_customer_invoice) x
  JOIN public.tfai_extraction_record r ON r.company_id = x.company_id AND r.id = x.record_id AND r.state = 'ACTIVE'
 GROUP BY 1, 2 HAVING count(*) > 1 ORDER BY 1, 2;
```

Rollback: each migration goes back while no person has decided anything of its kind; after that it refuses with an `E-…-HISTORY` code and the retained database branch is used. 0060 always goes back.

## 11. Known limits

**Exchange rates and invoices**

1. Five currencies: CAD, USD, EUR, GBP, JPY. Another one needs an own rate and is not offered in the lists.
2. The comparison of a payment and an invoice in two different foreign currencies uses the two rates to Canadian dollars.
3. The older matching of supplier documents (WP-05) still sees a registered document that nobody reviewed as evidence of a payment. It decides no cost.
4. Answers given on the page Invoices are not part of the history shown in the review.
5. Each acceptance calculates the stored runs of the year again.
6. A ledger row on another account than the reviewed one is not marked; the difference report of step 5 does it.
7. An invoice accepted before this version has no number until it is accepted again. Where the acceptance came from the Inbox it was given to the file, not to each value read from it; the review shows this basis, and such an invoice can be reviewed again.
8. Criterion 9.22 is tested with the numbers 1 to 3, not 14 and 15; criterion 9.18 with typed readings, so it shows what the fixed checks find, not how well a model reads.

**Import**

9. The layouts of the Wave reports are assumptions of the builder. They are confirmed with real reports at go-live 1; a report with another layout is refused, not misread.
10. A missing row and a changed amount look alike when the page count agrees; both checks are named.
11. Reports of sales tax, payroll, customers and suppliers, tax lines and cash flow are known and kept, but their totals are not compared. Reports of open balances are compared and not stored line by line.
12. A report that prints no basis gets a remark, not a refusal. An account that is only in the trial balance is named and not counted as a difference.
13. The press "Import the year" takes all waiting files of the year, also one that arrived after the page was opened.

**Statements**

14. The question filter of the list offers no confirmation.
15. Confirming lines of a filed year asks for no reason; correcting one does.
16. The parts of this page for a company that keeps its books here come with step 7.

**Payroll and costs**

17. A pay slip that is uploaded again is recognised after the new agent script is pasted.
18. The folders of pay slips in the Inbox keep their name when a fiscal year is renamed.
19. If several persons paid costs, the instruction for the ledger names one shareholder account.
20. A confirmed timesheet is corrected by a newer one, not taken back. The page offers 14 rows for one entry.
21. A draft pay slip ordered before the update is still written to `30-Processed`.

**Inbox**

22. A timesheet whose hours were used, and a statement whose lines a second one repeats, cannot be taken out before the other one is changed.
23. A stored reconciliation keeps its result until it runs again. Entries that a person made by hand and that name a removed file stay.
24. A paper that is out of date and cannot be made again, or is older than three days after the change, stays marked and is made by hand.
25. The copy moves, and the mail rules hold, only with the new agent script. A real mailbox was not tested.
26. The name of the copy carries the year only when the company has a code.

**Settings and notices**

27. A telephone number is not filled from papers, and a company name with a long number is not proposed: both are masked in the readings.
28. Two accounts that were already created for one card cannot be joined.
29. The source of a filled field is shown from the present readings; it is not stored with the version.
30. A confirmed notice is corrected, or its file is taken out in the Inbox; it is not withdrawn. The page always takes today as the day on which it was settled. A client gets no to-do of their own for it.
31. The steps of the AI for reconciliation, papers and close come with steps 5 to 7.

**Others**

32. The logo and the note on own invoices come with step 7.
33. The response within one second (9.2, 11.17) is measured in the database, not in a browser with a real connection.
34. Where two fiscal years end in one calendar year, a report made before step 3 without a year may stand at the year that begins in that number. It keeps its file and its amounts.
35. A reviewed cost of office or vehicle goes on counting when its receipt is taken out of the Inbox. A person corrects the entry on the page Office and vehicle, which takes it out of the figures, and rejects it.
36. A mileage log goes on counting when the kind of its file is changed in the Inbox. Only a new reading or entry of that log replaces it; to end it, its file is taken out in the Inbox.
37. One file holds one invoice. A file with several invoices is split before it is uploaded; otherwise only one of them counts. The review shows the remark that the file was read more than once, but only when that invoice is opened and its newest reading was already reviewed by the AI; no list shows these files. For data from before the update see go-live step 1.
38. A cost that was accepted before its document became an accepted invoice stays in the list of the costs as accepted, and is left out of every total. A stored check of a closed year is not made again for it.
39. A cost of the home or a vehicle that is accepted as an invoice later does not hand on what it is for or who paid it. If the words of the supplier do not show the use, the invoice counts with its full value instead of the business share, and nobody is told. A person corrects it on the page Invoices, income and expense, with what the invoice is for. **To be closed in step 5, before go-live 1** (section 12). There are no such costs before go-live 1.

## 12. Hand-over to step 5

1. Close limit 39: when the document of an accepted cost is accepted as an invoice, the invoice takes over the use and the payer of the cost, or the review shows a finding that needs a reason. Test: a bill that was accepted as a cost of the home and whose supplier does not show the use keeps its share after it is accepted as an invoice.
2. The difference report marks a ledger row on another account than the reviewed one (limit 6).
3. The steps of the AI for reconciliation, papers and close (limit 31).
