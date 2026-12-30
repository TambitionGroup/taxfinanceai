# Next version, step 7: bookkeeping and invoicing — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-007 |
| Requirement | TFAI-NVR-002 revision 0.15 (OD-174, OD-175, OD-184 to OD-206); the requirements R-… and the criteria (numbers such as 9.36) are those of the private design, revision 11 of 2026-12-30. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-007](../../governance/decisions/TFAI-DEC-NEXT-007.md) (Owner orders of 2026-12-30). Invented data only; merge, go-live, production data and every new cost each need a separate Owner authorization |
| Branch | stacked on `feat/next-step6-platform` at `8839a2d` (pull request #108) |
| Schema | banking 0068, schema head 82 |
| Status | In work. This note grows with the blocks; section 1 says which of them are in the code. Which tests ran, on which commit and with which result stands in the pull request |

## 1. Blocks

| Block | Content | State |
|---|---|---|
| 7.0 | Corrections before anything new | In the code |
| 7.0a | One press that matches the invoices of the Inbox; purchases without an invoice; Outlook | Not begun |
| 7.1 | Customers, suppliers, products, sales tax | Not begun |
| 7.2 | Quotes, invoices, recurring invoices, credit notes | Not begun |
| 7.3 | Payments, deposits, statements to customers, write-off | Not begun |
| 7.4 | Bills, bank lines, posting | Not begun |
| 7.5 | Year-end, change to own books | Not begun |
| 7.6 | The 15 reports | Not begun |
| 7.7 | Internal reports, dividend plan | Not begun |
| 7.8 | List of the new standard, look, one invented year | Not begun |

All blocks share one migration. `trade_out.sql` closes it, and `trade_reverse.sql` takes everything back.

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

## 3. Acceptance criteria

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
| 15.17 | The new codes from the open year on | A code chosen by a person, or a closed year, is changed | `test_ledger_book`: a new code of the ready chart |

## 4. Rollback

0068 goes back while nothing of its own kind is stored. After that the retained database branch is used. The Worker of the step before works only with schema head 81.

## 5. Known limits

1. A statement of an investment account whose balance moves with the market fails the check of its totals and waits for a person. Block 7.4 reads such statements by their own rule.
2. An entry of the CPA in a year with own books still needs an imported chart. Block 7.5 uses the accounts of the own books.
3. A vehicle of class 10.1 that was sold is a question that the CPA answers outside the program.
