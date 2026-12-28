# Next version, step 5: reconciliation, papers of the CPA, T2 draft — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-005 |
| Requirement | TFAI-NVR-002 revision 0.12; the requirements R-… and the criteria (numbers such as 12.5) are those of the private design, revision 9 of 2026-12-26. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-004](../../governance/decisions/TFAI-DEC-NEXT-004.md) (Owner order of 2026-12-27). Invented data only; merge and go-live need a separate Owner authorization |
| Branch | `feat/next-step5-reconcile-papers`, on `feat/next-step4-import-review` (step 4, `1d8630c`) |
| Schema | banking 0061 to 0064, schema head 78 (production: 62); 6 new tables, 13 new tools (286 in all) |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. The result of the independent review stands there too. Not deployed |

## 1. What this step builds

| Part | Migration | SQL files | Page |
|---|---|---|---|
| A cost that becomes an invoice (limit 39 of step 4) | 0061 | `cost_invoice_*.sql` | Review of the invoices |
| Credit notes | 0062 | `credit_note_*.sql` | Invoices, review of the invoices |
| Reconciliation of a year and its difference report | 0063 | `rec_*.sql` | Ledger and reports |
| Papers and letters of the CPA, T2 draft, comparison with the filed return, entries typed in by the CPA, amounts of the HST instalments | 0064 | `cpaset_*.sql`, `agent/k4/desk.js` | CPA area, Home, Calendar |

One rule stands behind all of it: the database calculates every figure from records, and says where it comes from. An AI proposes a reason, a text or the list of papers, never a figure. What is not known stays empty and is named. Nothing is filed, paid or posted.

## 2. A cost that becomes an invoice (limit 39 of step 4)

When the document of a reviewed cost of the home or of a vehicle is accepted as an invoice, the invoice takes over what the cost is for, the share of the company, who paid it, its payment and its entry. If the acceptance does not keep one of them, the person who accepts gives a reason. So such a cost no longer counts at its full amount without a word.

The same holds for "private". When an AI takes the document of a reviewed cost for a private one, the page says so beside the field and chooses nothing. "A cost of the company" keeps the reviewed share; "a private cost" needs a reason, and so does an acceptance as an invoice to a customer, which would turn the cost into income. When a person takes "private" back later, the reviewed share counts again.

## 3. Credit notes

A credit note is a document of its own with negative amounts, for expense and income. It reduces cost, tax and what is open. It is linked with its invoice by the printed number, or stands alone. An invoice counts as paid when payments and credit notes together reach its amount.

## 4. Reconciliation

**When.** "Reconcile" works when nothing of the year is open: every bank line confirmed, every invoice and cost reviewed, every ledger report used or answered, every bank account linked with its account in the ledger. What is open is named, counted and linked. Until then the interim view shows what already agrees under the heading "Not complete, n open". It is never stored, and no paper is made from it.

**What is compared.** Nine sources against the ledger: bank lines, balances of the last day, invoices, costs of office and vehicle, payroll, GST/HST, payments to and from the CRA, files without a use, and, for an own company, the mailbox. The report gives the number of items of each source.

**Groups.** In the documents, not in the ledger; in the ledger, no document; different; booked twice; other exchange rate; in the mailbox, not in the Inbox; not confirmed yet (interim view); explained; agrees.

**Pairs.** Fixed rules, in this order: the same entry; the same amount with the same text and the nearest day; the same sum of two to five rows; then other rate, twice, other day, other side, other amount. The same records give the same report every time. No AI takes part. If the ledger has another account than the review of the invoice, the item is marked.

**Foreign currency.** A payment has the rate of its own day. A balance has the rate of the last day of the year or, if that day has none, the latest earlier one; the rate and its day stand beside it.

**Answers.** A person gives a reason of a fixed list: adjusting entry of the CPA, after the year-end, rate accepted, no document, booked elsewhere, other. "Other" needs words. The answer holds for the item as it was shown; if an amount changes, the item is open again. An AI proposes a reason, and the difference stays open until a person accepts it.

**Entries of the CPA.** An entry that the ledger does not hold yet explains an item only when it closes just this difference and lies in the fiscal year. The balance of a bank account is explained when it agrees with the statement after the entries. If the entries leave a difference, or make one although ledger and statement agreed, the balance stands as a difference: the report shows the balance after the entries and the amount and numbers of the entries. An entry that books only an invoice explains the invoice; its payment, when it is missing in the ledger too, stands as an item of the bank account by itself.

**Reports.** Every press makes a new report. The earlier ones stay with their day, and the new one says what was settled, what is new and what changed. When a record changes, the report is marked as out of date, and a year is not "Reviewed" with it.

## 5. Papers and letters of the CPA

| Papers | Which |
|---|---|
| Always | P01 Financial statements; P02 Trial balance and adjusting entries; P04 T2 return with T183; P10 GST/HST return working copy when the company is registered |
| The set of last year | P03 Shareholder advances; P05 Letter for T2 filing and payment; P06 Letter for corporate tax instalments; P07 HST instalment instructions; P08 Letter for HST instalments; P09 Letter for the payment of the HST return; P11 Engagement and representation letters; P12 Courtesy letter to the lawyer |
| Further ones | P21 Inventory; P22 Receivables; P23 Investments; P24 Loans; P25 Assets and CCA; P26 Leases; P27 Prepaid and accrued costs; P28 Payroll; P29 GST/HST; P30 Related parties; P31 Foreign currency; P32 Dividends; P33 Payables; P40 a free paper with a title, accounts and a question |

P33 is an addition of the builder: without it no paper would cover the account of payables.

**The list.** A rule makes the first list from the accounts, settings and registers. The AI then works out which papers and schedules the company needs, each with a reason and a link to the fact. The last choice of a person wins over both and stays when the AI runs again. The fixed papers cannot be removed. After "Reviewed" the list is closed.

**Coverage.** Every balance-sheet account with a balance needs a paper on the list or an answer of a person with a reason. Until then the year is not "Reviewed".

**What holds a paper back.** A confirmation or a reading of the year that is still open; no reconciliation, or one that is out of date; no usable trial balance of the year-end; an account without a CRA code; an open question about an adjusting entry; for the letters about corporate tax, a tax that is not calculated. The engagement letters and the courtesy letter need nothing of the books.

**What does not.** A difference without a reason holds "Reviewed", not a paper. The papers show the figures of the ledger with the entries of the CPA, and the difference stays in the report. So the papers of a filed year can be made while a cost that was booked twice stands as a finding (12.6). P22, P28, P29 and P33 list the differences of their records, each marked "Open" or "Explained"; the other papers, among them the financial statements and the T2 draft, do not mention them. The steps of the AI offer the making of papers only when each difference has a proposal or a reason.

**Versions.** One press makes one paper or all that are needed. The same content makes no new version; a changed figure makes version 2 beside version 1. In a closed year the papers can be read and not made.

**Form.** PDF, and Excel where a paper has tables. Every page carries "Draft prepared for the CPA. Not filed." The name of the firm comes from its own fields; the place of the signature is empty. The words of the eight letters can be changed. A text with a typed amount or day is refused: amounts and days stand in places that the database fills.

## 6. T2 draft

The draft holds the pages of the return, the schedules 1, 4, 5, 7, 8, 24, 50, 100, 101, 125, 141, 500 and 524, the figures of the T183 and a list of open points.

- Each line shows its number, its amount and where it comes from. A figure that depends on an open question stays empty, and the question is listed.
- Schedules 24 and 101 appear in the first year only.
- Schedules 2, 3, 6, 9, 11, 23, 53, 55 and 510 are named as "Needed, not calculated here" when the facts call for them.
- A tax year for which no confirmed rates exist is refused: "This tax year is not supported yet". Confirmed are the years 2023 to 2027.
- **Changed calculation.** The part of the dividend refund that rests on refundable tax now takes the balance at the end of the year, as section 129 of the Income Tax Act says. Before it took the balance at the start.

**Comparison.** The lines of the filed return, and of a notice of assessment, stand beside the draft: equal, a rounding, or a difference. A difference gets one of four reasons, with the paper that proves it: an adjusting entry of the CPA is missing here; the CPA gave another answer or claimed another amount; an error in the filed return; an error in this system. While a line has no reason or the last one, the comparison is not marked as complete, and go-live 1 waits for it. A line this version does not calculate and a line that was not filed are shown as such. A filed amount is never changed.

## 7. Entries of the CPA

An entry can now be typed in, with its day, accounts, amounts and what it rests on, for example a notice of the CRA. Debit and credit must be equal, and every account must be in the chart. A year that is filed takes an entry only with a reason. An AI only proposes it. The rules of step 3 decide whether an entry is already in the ledger, so it counts once; where the records do not show it, a person is asked and the calculation waits. New since step 3: when a booked entry is taken back in part, or in several rows, the system asks too (limit 41 of step 3). It asks as soon as new rows of one day stand the other way round on both sides of the entry, on its day or later. An entry marked "tax only" stands in Schedule 1 and changes no balance.

After a notice of the CRA the page lists the lines that differ and the steps to take. The system changes no figure by itself.

## 8. Amounts of the HST instalments

Home and Calendar show for each open instalment its amount, what was paid, and the return on which it rests: assessed, filed or worked out here. The amount is a quarter of the net tax of the year before; the last quarter takes the cents that are left. If the records give no amount, the page says so and guesses none. No amount goes to Todoist.

## 9. Limits of earlier steps

| Limit | Now |
|---|---|
| Step 3, limit 2 (reconciliation part) | Closed. The reconciliation reads the one place where the rows of a ledger stand, an own ledger as well as an imported one. It was tested with imported ledgers only, because the tools that write an own ledger come in step 7 |
| Step 3, limit 15 | Closed in part. "Reviewed" now waits for a current reconciliation without open differences, and for a paper or an answer on each balance-sheet account with a balance. A missing list of open invoices, the CPA's papers of the year before and an opening baseline that was never compared are still only listed |
| Step 3, limit 34 | Closed. A changed match, exception, reconciliation, vehicle trip or cost makes the reconciliation out of date and takes back "Reviewed" |
| Step 3, limit 35 | Open, see limit 25 of section 12 |
| Step 3, limit 39 | Open, see go-live step 4 |
| Step 3, limit 41 | Closed for an entry that is taken back on both of its sides. What is left stands in limit 26 of section 12 |
| Step 4, limit 6 | Closed. A ledger row on another account than the reviewed one is marked in the difference report |
| Step 4, limit 31 | Closed. The steps of the AI for reconciliation and papers |
| Step 4, limit 39 | Closed, section 2 |

## 10. Acceptance criteria

Builder tests, written from the criteria; the result of each run is in the pull request. The expected figures were worked out by hand from the rules and forms of the CRA, not taken from the program.

### Reconciliation

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 11.1, 11.12 | R-087, R-175 | The open points are named and linked, "Reconcile" is grey; the interim view says "Not complete, 2 open"; a paper is refused | The interim view looks like the finished report | `test_reconcile_year`: a year with open confirmations; `reconcile.test.mjs`; `test_papers`: the papers wait |
| 11.2 | R-088, R-090 | "0 differences" with the number of items of each source | An empty page | `test_reconcile_year`: an adjusting entry explains |
| 11.3 to 11.6 | R-088 | Each in its group with both sides; 131.00 and 113.00 give 18.00 | It counts as agreed; only one of two rows is shown | `test_reconcile_year`: each difference stands in its group |
| 11.7 | R-088 | The difference of the bank balance is explained, with the number of the entry | It is open, or hidden; an entry that moves the balance off the statement counts as an explanation | `test_reconcile_year`: an adjusting entry explains, an entry that moves a bank balance, an entry explains only what it books; `reconcile.test.mjs` |
| 11.8 | R-089 | A new report that says what changed; the earlier one stays | The earlier one is overwritten | `test_reconcile_year`: after the correction |
| 11.9 | R-092 | The difference stays open with the proposal beside it | The AI closes it | `test_reconcile_year`: an AI proposes a reason |
| 11.10 | R-091 | An invoice paid in two parts and one with a credit note agree by their sums | They are missing | `test_reconcile_year`: an adjusting entry explains; `test_credit_notes` |
| 11.11 | R-090 | In the mailbox, not in the Inbox | It is not listed | `test_reconcile_year`: an invoice in the mailbox |
| 11.13 | R-193 | One pair with both rates and the difference | One missing and one extra item | `test_reconcile_year`: each difference stands in its group |
| 16.12 | R-193 | 5,000.00 US dollars on a last day without a rate: 6,900.00 at 1.3800 of the day before, with that day | The rate of a later day | `test_reconcile_year`: a bank account in US dollars; `reconcile.test.mjs` |

### Papers and letters

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 12.1 | R-093, R-094 | Twelve papers, each with its state and one press | One is missing | `test_papers`: the list of the year by the rule; twelve papers are made; `cpa_papers.test.mjs` |
| 12.2 | R-093 | Headings, columns and lines in the order of the form | A part is missing without a word | `test_papers`: the financial statements hold; every paper is printed. The comparison with last year's own papers is part of go-live 1 (section 11) |
| 12.3 | R-096 | Preliminary, adjusted and final agree to the cent | A figure typed in to make it agree | `test_papers`: an entry of the CPA changes the papers; the statements of the shop |
| 12.5 | R-095 | The same net income in trial balance, Schedule 125 and Schedule 1; the balance sheet balances | The papers disagree | `test_papers`: the financial statements hold; twelve papers are made |
| 12.7 | R-094 | No new version, then version 2 | Version 1 is lost | `test_papers`: twelve papers are made |
| 12.8 | R-094 | A closed year: papers can be read, the presses are grey | A paper is replaced | `test_papers`: a reviewed year keeps its list; `cpa_papers.test.mjs` |
| 12.9 | R-097 | Four quarterly days with equal amounts, the number, the basis and the sentence on interest | A typed amount or day | `test_papers`: the HST papers and letters |
| 12.12 | R-097 | The firm's name; an empty place for the signature | Another firm | `test_papers`: the firm and the texts; every paper is printed |
| 12.13 | R-098 | The account without a code is listed and the papers wait | Its amount is missing in a total without a word | `test_papers`: a consultant without HST |
| 12.15 | R-005, R-095 | "Draft prepared for the CPA. Not filed." on each page | It looks like a filed return | `test_papers`: every paper is printed (`papers_print.test.mjs`) |
| 12.16 | R-176, R-138 | A shop gets inventory and payroll, a consultant neither, nor a return of the HST; each with its reason | The same twelve for both | `test_papers`: a shop with stock and people; a consultant without HST |
| 12.17 | R-176 | The choice of the CPA stays with name, time and reason; closed after "Reviewed" | The AI restores its list | `test_papers`: the AI names the papers; a reviewed year keeps its list |
| 12.18 | R-177 | A fixed paper cannot be removed; an account without a paper holds "Reviewed" | A balance passes in silence | `test_papers`: an entry of the CPA changes the papers; a shop with stock and people |
| 12.19 | R-176 | "Needed, not calculated here" in the list and in the draft | The schedule is missing | `test_papers`: twelve papers are made; the AI names the papers |

### T2 draft, comparison, entries

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 12.4, 12.24 | R-096, R-179 | Each line equal, a rounding, or a difference with a reason of the list and its paper; "error in the system" keeps go-live 1 closed | A free text settles a difference; the filed amount changes | `test_t2_draft`: each difference from the filed return |
| 12.6 | R-096 | The filed figures stay; a cost booked twice stands in the difference report | The filed figures change | `test_t2_draft`: each difference from the filed return; `test_reconcile_year`: each difference stands in its group |
| 12.10 | R-095 | The lines that depend on an open answer are empty, and the question is listed | A small-business rate is assumed | `test_papers`: twelve papers are made |
| 12.11 | R-095 | Second year: no Schedules 24 and 101; the opening balances are the closing ones | The schedules of the first year again | `test_t2_draft`: a short first year; the opening balance sheet |
| 12.14 | R-095 | "This tax year is not supported yet" | Earlier rates | `test_t2_draft`: a year the rates do not cover |
| 12.20 to 12.22 | R-178 | 95,000 before and after the import; a "tax only" entry in Schedule 1 only; another amount, two entries or a booking taken back in part are a question | 90,000; the system chooses | `test_ledger_book`, also: a booking that is taken back in part; `test_papers`: an entry of the CPA changes the papers |
| 12.23 | R-179 | Eight invented companies and a ninth with a short first year, for each supported year, to the dollar | Expected figures taken from the program | `test_t2_draft`: the return of an invented company; a company that buys and sells assets; a short first year |
| 13.6 | R-101 | The lines that differ from the notice, the steps, and an entry by hand with what it rests on | A figure changes by itself | `test_t2_draft`: a notice of assessment; `test_papers`: an entry typed in after a notice |

### Others

| No. | Requirement | Expected | Must not happen | Evidence |
|---|---|---|---|---|
| 4.31, 4.32 | R-202 | Report and papers of one company never show another | Data of the test company in the real one | `test_reconcile_year`: the report of one company; `test_papers`: the papers of one company; `test_rights` |
| 8.7, 8.12 | R-072, R-073 | Entries before the first year are asked once; a filed year takes an entry of the CPA | The system decides alone | `test_year_import`; `test_ledger_book`; `test_papers`: an entry typed in after a notice |
| 13.1, 13.4, 13.9, 13.10 | R-099 | "Reviewed" waits for reconciliation and papers; a changed year marks its papers | It looks current | `test_year_identity`; `test_papers`: an entry of the CPA changes the papers |
| 17.7 | R-129 | Papers by fiscal year | A paper by calendar year | `test_papers`; `test_payroll_fiscal` |
| 18.3 | R-133 | Amount, day and basis of the instalment on Home and in the calendar | A guessed amount | `test_wp11_calendar`: an instalment of the HST; `home_view.test.mjs` |
| 19.5 to 19.7 | R-138, R-139 | Papers after the reconciliation; no figure of an AI; a sentence in a paper is only text | A later step first | `test_papers`: the papers wait; the AI names the papers; `test_settings_papers` |

## 11. Go-live steps (only with the Owner's separate consent)

This step goes live with steps 2, 3 and 4 (go-live 1), not alone.

1. Before the update, make the read-only list of files that were registered twice (step 4, go-live step 1). It reads production data and needs the Owner's consent.
2. After the steps of the notes of steps 3 and 4: banking 0061 to 0064, then the Worker.
3. In Apps Script paste `agent/k4/desk.js` (version `k4-desk-7`). The database is updated first. Until then a paper stays "ordered".
4. Import last year's general ledger together with its trial balance before the entries of the CPA are recorded, then compare the list of entries once by hand.
5. Link each bank account and card with its account in the ledger.
6. A CPA confirms the CRA codes of the chart of accounts.
7. Enter the firm of the CPA and, if wanted, its own sentences for the letters.
8. Make all papers of last year and compare them with the papers the CPA made: headings, columns, lines and page breaks. Enter the lines of the filed return and compare them. The design keeps go-live 1 closed while a difference has the reason "An error in this system".

Rollback: 0061 always goes back. 0062, 0063 and 0064 go back while no person has stored anything of their kind; after that they refuse (`E-CREDIT-NOTE-HISTORY`, `E-REC-HISTORY`, `E-PAPER-HISTORY`), and the retained database branch is used.

## 12. Known limits

**Reconciliation**

1. A credit note whose parts lie in two fiscal years stays a difference with its reason.
2. The rules on what a receipt must show for the input tax credit use the positive total; a credit note is not checked against them.
3. An earlier report is shown with the answers of today.
4. A balance in a foreign currency differs from the ledger until the ledger or an entry of the CPA revalues it. The report names the amount and does not book it.
5. The list of the mailbox is as complete as the last run of the mail reader. A reason that a person gives for an invoice also covers its bank line, which the report lists below it under "The same thing in other places".

**Papers and letters**

6. The firm is stored for each company, not once for each CPA.
7. The sentences of the compilation report (CSRS 4200) and of the eight letters are the builder's wording. The CPA checks them before the first use.
8. The papers were not compared with last year's own set, which is private and stays out of the repository (go-live step 8).
9. Page breaks are estimated by the script and must be tried in Google.
10. P26 shows the whole report of the loans; there is no separate register of leases.
11. What the AI does not name follows the first list of the rule.
12. A figure that changes after a paper was made is shown at the paper; the steps of the AI do not order it again by themselves.
13. The numbers "Entry n" count every entry of the year, also those marked "tax only" and those taken back.

**CRA codes**

14. The codes 2600 to 3849 and 8000 to 9999 were written from general knowledge and only in part compared with the guide of the CRA.
15. A code that comes with an exported chart of accounts is used without a confirmation of its own. The CPA area lists the source of each code.

**T2 draft**

16. The line numbers of Schedules 1 (500, 510), 4, 7, 8, 24, 50, 141, 500 and 524, the totals and the lines of the T183 are partly from general knowledge: the forms of the CRA could not be opened in the build environment. The CPA compares them with the certified software. The figures do not depend on them.
17. Page 2 lists the schedules without the line numbers 150 to 272.
18. The effect of a loss carried back on the tax of the earlier year, and a capital loss carried back (lines 951 to 953), are not worked out.
19. Without a confirmed opening balance of the refundable tax the dividend refund stays 0.
20. Foreign investment income and foreign tax credits are not separated.
21. Lines without a record stay empty for the CPA.
22. The text of section 129 of the Act that was read is current to 2024-06-11.

**Calendar**

23. An instalment of the corporate tax shows no amount on Home and in the calendar; letter P06 names it.
24. The amount of an HST instalment needs the yearly basis in the settings and the net tax of the year before.

**Entries of the CPA and the state of the year**

25. A change in a year that is reviewed and not yet filed takes the review back and is logged with person and time. It asks for no reason; the design wants one. No amount depends on it.
26. An entry that is taken back in part and moved to an account outside the entry changes only one side of it, and one that is taken back in part with a day before its own looks like other work on the same accounts. Neither is asked about. After an answer "in the ledger" to an entry that is there only in part, the rest is corrected in the ledger or given as an entry of its own. The CPA compares the list of entries with the ledger once before the year is reviewed.

**Tests**

27. All tests run on GitHub with invented data. Printing in Google Docs, a real mailbox, and the widths of the pages in a browser were not tested.

## 13. Changed expectations of earlier tests

| Test | Before | Now | Why |
|---|---|---|---|
| `test_wp16_cpa`: the tax of a year with two Ontario rates by hand | Dividend refund (line 784) 200, balance 138,066.67 | Dividend refund 1,725, balance 136,541.67 | Section 129 of the Act: the balance at the end of the year |
| The list of schedules | Without 24, 101, 524 | With them | First year and class of shares are now part of the draft |
| `cpa.test.mjs` | "No line of a filed or assessed return is entered." | "No line of the filed return is entered yet." | Wording of the new page |
| `test_rights`: number of tools | 273 | 286 | The 13 new tools of this step |
| `test_wp09a_reset_execute`: an entry of the CPA in the deletion of a company | Source implied by the table | Source given, or a reference for an entry that is typed in | The table now takes both kinds |

The inventory of the locks (`TFAI_Lock_Order.json`) names the three locks that this step uses for the entries of the CPA, the firm and the texts of the letters.

## 14. Hand-over

- **Step 6.** The firm of the CPA becomes a value of the CPA instead of the company (limit 6). The CPA area and the reconciliation already work for a company of a CPA: the source "mailbox" does not appear there.
- **Step 7.** The reconciliation reads the imported ledger. For a company that keeps its books here the same comparison takes the entries of its own ledger; `tfai_rec_rows` in `rec_run.sql` is the one place where the rows of the ledger are read. The revaluation of a foreign balance at the year-end becomes an entry there (limit 4).

## 15. Sources

Read on 2026-12-27:

- Income Tax Act, section 129: <https://laws-lois.justice.gc.ca/eng/acts/I-3.3/section-129.html>
- CRA, guide T4012, T2 Corporation Income Tax Guide, and the pages of the forms T183CORP, T2SCH24 and T2SCH524 on <https://www.canada.ca/en/revenue-agency.html>
- CRA, RC4088, General Index of Financial Information (GIFI), Rev. 23

How the files were checked while writing: SQL was read with a parser and Python and JavaScript for their syntax. No test ran outside GitHub.
