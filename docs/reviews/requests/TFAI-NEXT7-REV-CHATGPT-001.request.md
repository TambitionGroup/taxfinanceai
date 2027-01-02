# Review request TFAI-NEXT7-REV-CHATGPT-001 — step 7, bookkeeping and invoicing, first round

| Field | Value |
|---|---|
| Record to write | TFAI-NEXT7-REV-CHATGPT-001 |
| Pull request | #110, branch `claude/project-thread-8sl5ic` |
| Commit to review | the full commit that the starting comment on the pull request names |
| Range | `feat/next-step6-platform`..that commit. Step 6 (pull request #108) is not part of this review |
| Authority | [TFAI-DEC-DEVOPS-007](../../../governance/decisions/TFAI-DEC-DEVOPS-007.md): the first round at the end of a major step is done by ChatGPT, which answers on the pull request |
| Model wanted | GPT-6.2 Sol at the level high (Owner, 2027-01-02, TFAI-DEC-DEVOPS-008). If another model answers, say which one |
| Form | [REVIEW_EXCHANGE_PROTOCOL.md](../REVIEW_EXCHANGE_PROTOCOL.md) |
| Access | Read the repository. Write one review or one comment on pull request #110 and nothing else |

## The task

You are the independent reviewer of TaxFinanceAI and took no part in the work. Review the commit named in the starting comment. Look for faults that the builder did not see. The builder's tests passed on GitHub; that is the builder's evidence, not a reason to trust the code.

The product keeps the books of small Canadian (Ontario) corporations. The step adds its own ledger: customers, suppliers, quotes, invoices, credit notes, payments, bills, transactions, bank files, year-end entries, the change from an outside ledger, 15 reports, internal reports and a dividend plan. All amounts are calculated in PostgreSQL functions. A Cloudflare Worker serves the pages and the tools for an AI assistant. The product never pays, never files a return and never writes to an outside ledger. An AI proposes; a person decides.

## Read first

1. `CLAUDE.md`, `AGENTS.md`, `README_DOCS.md` and `governance/decisions/TFAI-DEC-NEXT-007.md`.
2. `docs/design/TFAI_NEXT7_Bookkeeping_Build_Note.md`: what was built, block by block, with the criteria (section 4), the known limits (section 7) and the differences from the design. A known limit is no finding unless its effect is worse than the note says.
3. `docs/design/TFAI_NEXT7_Invented_Year.md`: one year worked out by hand, with every expected figure.

## Where a fault costs most, in this order

The change is large. Work through these areas in this order, and say in the record which of them you finished, which you read in part and which you did not reach.

| No. | Area | Main files | Questions |
|---|---|---|---|
| 1 | Entries and their sums | `banking/sql/post_run.sql`, `books_run.sql`, `trade_base.sql` | Is every entry balanced in Canadian cents? Can a posted entry change without a new version? Can the same source be booked twice, also when two people press at the same moment? Does a closed year stay as it is? |
| 2 | Sales, payments, credits | `sale_run.sql`, `sale_act.sql`, `settle_run.sql`, `settle_act.sql` | Tax, discount, deposit and rounding of an invoice; shares of a payment; exchange gain or loss; refund and write-off with their sales tax; what a correction takes back |
| 3 | Bills and matching | `bill_run.sql`, `press_run.sql` | The HST that is claimed; prepaid costs; one bank line for one payment; a second copy of a paper |
| 4 | Rights and separation of companies | `trade_out.sql`, the `_do` functions, `banking/sql/trade_base.sql` (row level security), `worker/src/web.js`, `worker/src/page_reads.js` | Can a person or an AI read or change another company? Can an AI do what only a person may do? Can the user of a CPA do what is the CPA's? |
| 5 | Year-end, change to own books, owed amounts | `year_run.sql`, `change_run.sql`, `owed_run.sql`, `invest_run.sql`, `bankfile_run.sql` | Opening balances, second press, what is taken back, payroll deductions, GST/HST, average cost of securities |
| 6 | Reports, dividend limits, T2 draft | `report_run.sql`, `report_book.sql`, `report_pay.sql`, `report_act.sql`, `dividend_run.sql`, `dividend_act.sql`, `pack_run.sql`, `t2_run.sql` | Do the figures of the reports agree with the entries, by invoice and by payment? Are the three dividend limits right? Are the lines of the return the lines of the form? |
| 7 | Outlook | `mail_run.sql`, `worker/src/outlook.js` | Sign-in with PKCE and state, the scopes that were really granted, reading only, storage of the tokens, no secret in a log or an answer |
| 8 | Pages and papers | `worker/src/*_view.js`, `worker/src/form_script.js`, `agent/k4/desk.js` | Text of a customer or a supplier that reaches HTML, CSV or a PDF without being escaped; a form that loses what was typed |
| 9 | The way back | `banking/migrations/0068_trade.py`, `trade_reverse.sql` | Does the migration change or lose stored data? Does the way back refuse when data of the step is stored? |

## What counts as blocking

A finding is **blocking** only if it can

- lose or damage data,
- give a wrong amount or a wrong result, or
- open a security hole.

Report everything else as well, as non-blocking, with its effect. Do not leave a finding out because it seems small, and do not raise its level because there are few. For each finding give the file and the line, the input or the sequence of steps that leads to it, what happens, what should happen, and how sure you are. A suspicion that you could not confirm is welcome when it is marked as one.

Not wanted: matters of taste, the names of things, and wishes for functions that the design does not contain.

## Limits of the review

- Change nothing in the repository: no commit, no branch, no merge, no change of a setting.
- All tests run on GitHub only (TFAI-DEC-DEVOPS-006). If you ran none, write NOT EXECUTED. Do not infer the result of a test from the code.
- Use invented data only. Write no address of the live system, no account and no identifier into the record.

## Form of the answer

One review or one comment on pull request #110 that begins with the line

`REVIEW-RECORD TFAI-NEXT7-REV-CHATGPT-001`

and then holds, in this order:

1. A table with exactly these rows:

   | Field | Value |
   |---|---|
   | Record ID | TFAI-NEXT7-REV-CHATGPT-001 |
   | Commit reviewed | the full commit |
   | Review date | the date |
   | Model | the name of the model that wrote this review and its level of reasoning, as you know them; "not known" when you do not |
   | Areas finished, read in part, not reached | the numbers from the table above |
   | Tests executed by the reviewer | EXECUTED (which, with the run) or NOT EXECUTED |
   | Verdict | APPROVE, APPROVE_WITH_CONDITIONS or REQUEST_CHANGES |

2. The blocking findings, numbered N7C1-B01, N7C1-B02 and so on, each with the points named above. Write "none" if there are none.
3. The non-blocking findings, numbered N7C1-N01 and so on.
4. What you checked and found in order, one line for each area.

If the findings also stand as comments on single lines, the record names them all once more. If the whole record does not fit into one comment, continue in a second one that begins with `REVIEW-RECORD TFAI-NEXT7-REV-CHATGPT-001 (2)`.
