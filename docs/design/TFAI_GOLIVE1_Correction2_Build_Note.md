# Go-live 1, correction 2: what the work with a real year held up — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-GL1-002 |
| Requirement | TFAI-NVR-002: R-069 to R-072 (import of a year), R-076 to R-081 (review of the invoices, changed by section 2), R-086 to R-101 (reconciliation, papers, T2 draft), R-103 (reason of a change) |
| Authority | [TFAI-DEC-NEXT-005](../../governance/decisions/TFAI-DEC-NEXT-005.md), point 2: the version is tested with real data of last year. Owner, 2026-12-28 15:28 UTC: invoices without a question may be accepted from one list, and each one can be taken off it (section 2). Owner, 2026-12-28 15:36 UTC: the box for all rows ticks them visibly, on every such list. Invented data only in the repository; the merge and the update of production need a separate Owner authorization |
| Branch | `fix/golive1-correction2`, from main `65f3b3c` |
| Schema | banking 0066, schema head 80 (production: 79); no new table, no new tool |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. Not deployed |

## 1. What was found, and what is corrected

| No. | Found | Correction |
|---|---|---|
| 1 | Readings of kind OTHER, which carry no figure, and stopped reports whose figures the reconciliation does not use held the reconciliation of the year | They no longer hold it (`tfai_rec_open`). A stopped general ledger or trial balance of the year still does |
| 2 | Rows of the ledger before the first fiscal year were named as an open point without a way to them | The point leads to the rows; the page "Import the year" of every year names them with a link (`early_open`) |
| 3 | "Another reason" was refused without own words, and the page had no field for them | Every list of reasons has a field for own words, and the refusal says what is missing |
| 4 | The box "All rows without an answer" worked, but the rows looked as if they were not chosen | The box ticks every row; taking one tick away takes it from the box too. Every list with such a box does the same |
| 5 | Every invoice needed its own press, also the many without any question | One list of those without a question (section 2) |
| 6 | Wave exports no chart of accounts with CRA codes; without a chart no code could be entered, and no T2 line could be compared | Without a chart the accounts come from the trial balances and from the entries of the CPA. `coa_gifi_set` takes up to 200 codes in one decision (`codes`): all of them or none |
| 7 | With accounts of unknown kind the draft showed 0 for lines such as the total revenue | Until every account with a balance has a known code or a type (`tfai_tax_tb_known`), no total, no net income and no tax is shown anywhere: comparison, `tax_worksheets`, both drafts of the return with Schedules 1, 100 and 125, instalments. The state is CPA_CONFIRMATION_REQUIRED with the point KIND_UNKNOWN. A total made of codes (`tfai_form_totals`, for example 1599 or 9367) is also empty while an account with a type and without a code can belong to it |
| 8 | Without a chart, accounts such as parking, internet or fuel were not seen as costs, and a bank account was not known by its link | The words are known, the link and the group of the own chart count (`tfai_invoice_roles`) |
| 9 | T4A and T4A-NR said "no" while the invoices of the year still waited for their review | They are uncertain, with the reason, until the invoices are reviewed and checked |
| 10 | The number of an insurance policy or a contract comes back every year, and the second invoice was a duplicate | The same number more than 300 days later with another amount is no duplicate. The same amount, or a day nearby, stays a question |
| 11 | A seller whose name has no Latin letter had no key: the invoice was incomplete | Its key is made of the letters themselves |
| 12 | The list of the work of the AI asked for timesheets in a company without employees | Timesheets are asked for only when there is an employee |
| 13 | A difference between the ledger and a later trial balance named only the first account; the comparison with the filed return did not say which trial balance it used | All accounts are named; day and name of the trial balance are shown |

## 2. The list of the invoices without a question (changes R-076 and criteria 9.1 to 9.3)

**Until now** a person pressed once for each invoice. **Now** they may also accept from one list. The review of one invoice stays as it was, and nothing is accepted without a press of a person.

1. **What stands in the list** (`tfai_invoice_not_clear`): the invoice waits; nobody decided on it before; the AI read exactly this reading and had no question and noted no doubt about any field; no check has anything to say; it was not entered as a cost; the AI did not take it for a private cost; its fiscal year is open. An invoice that the AI has not looked at never stands there. An invoice that the AI called in order with a doubt about a field now counts as one with a question in the review too (filter QUESTION).
2. **The list** shows date, party, number, total, account and the original, at most 50 at a time. Every box is ticked; a person takes away what they want to look at first.
3. **The press** (`invoice_mark` with `invoices`: source and reading of each) is for the CPA or the owner in the web app only. The server looks at each invoice again. One that was decided meanwhile, was read again or has a question is left as it was and named; the others are accepted, each with its own number and its own entry in the history. The audit record says that it was accepted from a list.
4. **Not possible from the list:** correcting a value, choosing an account, rejecting, giving a reason. These need the review of the one invoice.

## 3. Tests

| Case | Test |
|---|---|
| The list, wrong inputs, an AI, invoices that changed meanwhile, numbers and history | `test_invoice_review.py`, `test_the_invoices_without_a_question_are_accepted_from_one_list`; `invoice_review.test.mjs` |
| The same number after a year; names in Chinese letters | `test_the_number_of_a_policy_comes_back_after_a_year_and_a_name_in_chinese_is_a_seller` |
| T4A while invoices wait | `test_the_t4a_is_open_while_invoices_wait_for_the_review` |
| Kinds of accounts from their names | `test_the_accounts_of_a_ledger_without_a_chart_get_their_kind_from_the_name` |
| What holds a reconciliation | `test_reconcile_year.py`, `test_a_stopped_report_holds_the_year_only_when_the_reconciliation_uses_its_figures` |
| All accounts of a difference | `test_year_import.py`, `test_a_ledger_in_use_that_differs_from_a_later_trial_balance_names_every_account` |
| CRA codes without a chart, in one decision | `test_wp06_coa.py`, `test_without_a_chart_the_accounts_of_the_trial_balance_take_their_codes_in_one_decision` |
| No total, net income or tax with an account of unknown kind; totals of the codes | `test_t2_draft.py`, `test_an_account_of_unknown_kind_holds_the_totals_back`, `test_a_total_of_the_codes_is_empty_while_an_account_it_can_hold_has_no_code` |
| Timesheets without employees | `test_settings_papers.py`, `test_the_work_of_the_ai_stands_in_its_order_and_a_step_waits_for_the_ones_before` |
| Box for all rows, own words | `marks.test.mjs`, `year_import.test.mjs`, `bookkeeping.test.mjs`, `inbox_change.test.mjs` |

## 4. After the update

1. The connection of the AI host is renewed, so that it takes over the new contracts.
2. The scripts in Google do not change.
3. An invoice that has a finding which no longer applies is checked again when it is opened or listed; nothing has to be read a second time.

## 5. Listed for the next version

1. A trial balance of the last day that is made from the ledger itself, when none was exported.
2. A way to accept an invoice with the finding BAD_ARITHMETIC, NO_YEAR or INCOMPLETE, by a person and with a reason.
3. One series of the Bank of Canada that ends stops the download of all currencies.
4. Pairs of rows that cancel each other in the ledger stand in the reconciliation as two differences.
5. The step "Ledger" of the AI work is shown as done while a report is stopped.
6. The link to the other invoice in a finding is relative and leads to a wrong address after a refused press.
7. An account with a type and without a code can be a cost with a rule of its own (meals, amortization, donations, income tax). The open point "The account has no GIFI code" names it, but Schedule 1 does not add it back until it has its code.
8. A code for an account of the trial balance is kept under the text of the account. A chart that is read later, or another spelling, asks for it again.
9. A document that was read as OTHER by mistake no longer holds the reconciliation. It stays visible in the Inbox.
10. A document number written as a word without a Latin letter or a digit counts as a number and can raise the question of a duplicate.
11. After a way back to schema head 79 the keys of names in Chinese letters and the codes given to names stay in the data without effect; an unconfirmed decision with `codes` would be refused and has to be declined.
12. The points of section 6 of the first correction that are not named here stay open.
