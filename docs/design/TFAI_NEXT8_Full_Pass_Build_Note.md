# Next version: full pass over the whole version — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-008 |
| Requirement | The new standard (OD-175, criteria 5.37, 5.38 and 22.14 of the private design, revision 11 of 2026-12-30) for every part of the program that does not meet it yet; R-289 below |
| Authority | [TFAI-DEC-NEXT-008](../../governance/decisions/TFAI-DEC-NEXT-008.md). Invented data only; merge, go-live, production data and every new cost each need a separate Owner authorization |
| Branch | stacked on step 7 at `1cff28d` (pull request #110) |
| Status | In work; section 1 gives the state of each block. Which tests ran, on which commit and with which result stands in the pull request |

## 1. Blocks

The state of every single page, button, field, link and figure stands in [`TFAI_NEXT7_Standard_List.csv`](TFAI_NEXT7_Standard_List.csv): `MEETS`, or `NOT YET` with what is missing.

| Block | Content | State |
|---|---|---|
| 1 | Inbox and Processed, the box for uploads, the set-up of the folders; messages beside the field for every form of the program (R-289) | In the code |
| 2 | Bank statements, the lines and their confirmation, statement beside its original, reading beside its picture, accounts of the ledger, import of a year, to-dos | In the code |
| 3 | Invoices: review, list, costs, office and vehicles, exchange rates | Open |
| 4 | Home, overview, tasks, messages, decisions, calendar, status | Open |
| 5 | Payroll, one pay period, tax slips, sales tax, notices of the CRA | Open |
| 6 | Reconciliation, review of the year, papers and letters of the CPA, work papers, figures and their source, registers | Open |
| 7 | Settings, people, clients, administration, devices, AI use, reset and deletion | Open |
| 8 | The calculations of step 7, read again; lines of the T2 and GIFI codes; the limits noted in steps 3 to 7; speed with many lines | Open |

## 2. What is wrong stands beside the field (R-289, F-528)

Before, most forms of the steps 1 to 6 relied on the words of the browser, in the language of the browser, and a form that the server refused came back empty with one sentence above the page.

**In the browser.** `worker/src/field_script.js` is part of the script of every page. When a person leaves a field or presses a button, what is wrong stands beside the field, in the language of the page. The rule stands on the field itself (needed, form, length); each form of entry has a sentence of its own. A field can be needed only for one entry of another field (own words for "Another reason"), and a button can do without a field that only the other buttons need. Without a connection the page stays with everything that was typed. The forms of step 7 and the forms with a script of their own already did this and keep their own way.

**When the server refuses.** `worker/src/form_state.js` works on the finished page: it finds the form that was sent, by its address and its record, puts back what was typed, marks the field that the refusal speaks of, opens the part it stands in and puts the cursor there. A password, a file or a field marked as secret never comes back. The sentence above the page stays as it was.

**The reason of a change** is one pair of fields on every page: the list, and the own words, which are needed for "Another reason".

## 3. Inbox and Processed (block 1)

- The fields "Note", "Fiscal year", "Kind" and "What was corrected" have names that can be seen; the cursor and the message go to the field that is missing.
- In a year whose return is filed, "Accept" asks for the reason from the list; "Reject" and "Ask for a correction" ask for the note, which is their reason.
- "Accept" needs no note and does not ask for one.
- The link of a folder in Google Drive is checked while it is entered.
- The box for uploads names what is missing beside the year, the kind or the files. Each file that is refused says why in its own line.
- The address `/app/intake/bind` is gone. No page had a button for it; the set-up of the company does its work.
- What the automation agent reports about a file is said in a sentence and with what follows from it, not as a code.
- The lines of a filed return that a change moves lead to the comparison of that year.

## 4. Bank statements, confirmation, ledger and import (block 2)

- A list with boxes says "Mark at least one entry of the list first." above the list when nothing is marked; before, the press was sent and came back with a sentence above the page.
- A correction of a bank line needs at least one of date, amount, text or payee; the message stands at the first of them. When the server refuses one row, the message stands at the field of that row.
- A page of a document is confirmed after its box is ticked; the message at the box names the page to go to. The old script of this page is gone; the shared one does its work.
- The labels of every value that a reading can give are complete in Chinese. What an AI writes about a reading is shown as its own words and is not translated.
- The page of the import, the ledger, the reconciliation, the exceptions and the to-dos use the same fields and messages.

What the review of this block found in the code, and what was done:

- A refused correction puts only the fields back that the person changed. A line that somebody else corrected meanwhile is marked, and the page says what it reads now. Before, pressing again could undo the correction of the other person.
- The sums of a statement cover all its lines, also those of another year; the page and the area Banking say how many lie outside the days shown and how many of them wait.
- A statement that does not add up shows its two balances. A wrong amount or text is refused with its line and its field. The currency decides how many decimals an amount has.
- Where two readings differ, a value on page two or later is chosen only with the statement that the person compared it there, as with every other confirmation. A value that only the second reading has is stored with the page that the person names.
- A report that an AI read is confirmed under its last lines, not before them. Rows before the first year without an answer stand first.
- The import of a year and the confirmation of a report that an AI read are for the CPA where the company has one (`year_import`, `ledger_reading_confirm`). The answer about rows before the first year stays open to the owner too.
- More marked lines than one step takes are refused with the limit, never cut in silence.

All changes of this pass to functions of earlier migrations stand in `banking/sql/pass_run.sql`, each as one exact text in place of another; `pass_reverse.sql` takes each of them back. They belong to migration 0068, which is not merged yet.

## 5. Calculations of step 7

- A transfer between two accounts in different foreign currencies has the same value from either bank line: the rate of the currency that left decides, and the rate of the other side comes out of it. Before, an entry made from the line that arrived carried the rate of the wrong currency on the side that left. The amounts in Canadian dollars were balanced (found by ChatGPT, part A of its review).

## 6. Tests

- `worker/test/all_pages.mjs` gives every page of the program with invented answers of the database, in groups. `tests/test_standard.py` opens each in a real browser, presses every link and button, reaches every field with the keyboard, measures the page in three languages, three styles and three widths, and compares what it finds with the list of the standard.
- New in it: every field is left empty and filled with something wrong. What is then said must stand beside the field, in the language of the page, and not in the words of the browser.
- `worker/test/fields.test.mjs` sends every form of every page, lets it be refused for each of its fields, and looks for the message beside that field and for what was typed. It also looks for a sentence without its Chinese on every page.
