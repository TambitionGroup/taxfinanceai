# Next version, step 3: rights, companies, ledger structure and fiscal year — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-003 |
| Requirement | TFAI-NVR-002 revision 0.12, OD-120, OD-150, OD-161, OD-164 to OD-167; the requirements R-… and the criteria (numbers such as 4.22) are those of the private design, revision 9 of 2026-12-26. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-002](../../governance/decisions/TFAI-DEC-NEXT-002.md) (Owner order of 2026-12-26). Invented data only; merge and go-live need a separate Owner authorization |
| Branch | `feat/next-step3-roles-ledger`, on `feat/next-step2-pages` (step 2, `68783b2`) |
| Schema | tenancy 0016 and banking 0049 to 0052, schema head 66 (production: 62); 21 new tables, 22 new tools (251 in all) |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. Not independently verified. Not deployed |

## 1. What this step builds, and what it leaves out

Step 3 builds the rules and the tables. It adds no page of its own; what it changes on existing pages is listed in section 6. It is proved by asking the database and the server directly.

| Part | Migration | SQL files |
|---|---|---|
| Data structure of the ledger, chart of accounts, confirmation of statement lines, entries of the CPA | banking 0049 | `book_*.sql` |
| Identity, name and state of a fiscal year; its review | banking 0050 | `year_*.sql` |
| One database request for a page, the year switch, originals, the reason of a change | banking 0051 | `page_*.sql` |
| Four roles, three kinds of installation, the holder of a company | tenancy 0016, banking 0052 | `rights_*.sql` |

Left out on purpose: the pages for people and administration and the change of a CPA (step 6), the confirmation page for statements (step 4), the pages of the CPA's papers (step 5), keeping books, invoices and their numbers (step 7). No tool writes an own entry before step 7; the tests ask the database function.

## 2. Three kinds of installation, four roles

**The kind of an installation** is one value in the database (`tfai_installation`): PLATFORM, OWNER or CPA. An operator sets it on the command line (`manage.py tfai_installation --edition …`); no page and no tool can. Without a value an installation is an owner edition, the kind with the fewest rights. A value that does not fit the companies or people that are there is refused, and the refusal names them by number.

| Kind | Administrator opens | Others open | Companies it can hold |
|---|---|---|---|
| PLATFORM | own companies | a CPA who was admitted: companies of this CPA | both kinds |
| OWNER | own companies | nobody | own companies |
| CPA | companies of the one CPA, who is the administrator | nobody | companies of that CPA |

The kind of a company (OWN or CPA) is a property of the company, set when it is opened, and does not change. The database refuses a kind that the installation does not hold.

**Roles.** Administrator and owner are one account in one sign-in; the log says for each action in which capacity it was done (`acted_as`). A CPA has one of two relations to a company, for each company by itself:

- *added to an own company*: works there at once, never becomes its holder, can leave;
- *holder of a company of their own users*.

Nothing of one relation counts in the other. In an own company that has a CPA, what a CPA answers for (accepting files, the review, the close, adjusting entries, the papers) is for the CPA; in an own company without one it is for the owner.

**The holder.** Every company has exactly one holder (`tfai_company_holder`): at first the person who opened it, later the person who accepted it. Only the holder can reset, archive or delete it. This is asked at the request, the preview, the confirmation and the execution, in the tool functions and again in the functions behind them. A change of the holder makes an open request void.

**The administrator and the companies of a CPA.** The administrator sees how many records such a company has, and nothing else. The CPA can open one company for the administrator for 1, 24 or 168 hours: read only, on the web only, and every page that is opened is listed for the CPA.

**The mark "Development and test company"** exists on the platform only, for an own company. The administrator sets it; nobody else sees it; it changes no right.

**Refusals.** A call that names a company the person has no access to answers "Not found" with the list of the person's own companies, and nothing of the other one. A tool refuses a parameter it does not know and names it.

## 3. Data structure of the ledger

| Rule | Where |
|---|---|
| The books of a fiscal year have one source, the outside ledger or this system; the two never mix in one year | `tfai_book` |
| An own entry has two lines or more, whole cents, and equal debits and credits; it is never changed in place: a correction is a new version with person, time and reason | `tfai_entry`, `_line`, `_source` |
| One paper gives one entry for one event, also when it arrives twice at the same moment | `tfai_entry_source` |
| A payment, a credit note, a refund and a write-off are entries of their own, linked to the invoice they close; none closes more than is open | `tfai_payment_link` |
| A closed year takes no entry, also not from a function of the system | trigger on `tfai_entry` |
| Rows of the outside ledger stay rows with account, day and amount; no entry is made up from them | `tfai_book_wave` |
| Reports, papers and comparisons read one view, whichever source the year has | `tfai_book_row`, `tfai_book_balance` |
| An account that was used is archived, never deleted; every earlier state is kept | `tfai_chart_account`, `_version` |

**Lines of bank and card statements** (OD-161). A reading that adds up waits; it counts after a person with the right confirmed exactly the lines that were shown, in one press. If one of them changed meanwhile, nothing is confirmed and the line is named. A corrected reading keeps the first one beside it, the statement is checked again, and only the corrected line waits again. Statements accepted before this version stay accepted and carry that basis.

**An entry of the CPA counts once.** For each kind of report (trial balance, general ledger) an entry is in one of three states. The database works the state out from the reports and the answers on file (`tfai_adjustment_place`); nothing is guessed from a likeness.

| State | The papers | What leads to it |
|---|---|---|
| Not in the ledger yet | The entry is added beside the ledger | It is recorded, and nothing on file looks like it; or a person says so |
| In the ledger | It is not added | Only two things: the reference of its correction stands on new rows with exactly its accounts, day and amounts, the report holds these rows (its balances moved as the rows did), and no row with its amounts on the other side came or went; or a person says so |
| To be clarified | It is not added, and the T2 calculation waits and names it | Something looks like it when it is recorded: an equal row, a part of it, another day, another amount, or balances that had already moved by exactly its amounts. Later: the change named below |

"Not in the ledger yet" and "In the ledger" hold from the recording, or from the answer of a person, until something on the accounts of the entry changes that can change them. That is: a balance that moved while no general ledger shows by which rows; for an entry that is not in the ledger, any row that is new or gone, whatever its amount and day (an entry can be applied by deleting a transaction); for one that is in it, a row that is gone, new rows that look like the entry or carry its reference, and new rows that take back the entry or, on each of its accounts, an earlier row. Other new rows that explain the balances change nothing. An answer covers all reports on file when it was given. It counts for its kind of report: what a person said about a trial balance stays while the balances on these accounts stay, whatever a general ledger shows that is read later. An answer about a report that is no longer the newest one is refused.

So an entry of the CPA that was in the ledger before it was recorded here is confirmed once by a person, and so is one that the accountant enters without its reference.

**A ledger report over a closed and an open year** is taken for its open days; what was left out is listed with the reason.

**Both sources give the same figures.** The trial balance, the general ledger, the monthly results, the schedules and calculation of the T2 draft, the registers and the comparison with the invoices read a year of either source. A test makes one invented year from both and compares every sheet to the cent. Entries of the CPA alone are no trial balance: a year without an entry of its own has none, from either source, and no tax is worked out from it.

## 4. Chart of accounts and the CRA codes (GIFI)

The standard chart is ready when a company starts its own books; accounts of the outside ledger are taken over by name and code. **A CPA has to confirm the codes before they are used for a return.**

What was checked on 2026-12-26: the CRA web page of the guide [RC4088, General Index of Financial Information](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/rc4088/general-index-financial-information-gifi.html), Rev. 23, and a publisher's copy of [RC4088(E), Rev. 21](https://www.cchwebsites.com/content/pdf/tax_forms/ca/en/rc4088_en.pdf). The PDF of the CRA itself does not answer to a program, and the list on the readable pages ends early.

- **Read word for word in the guide:** 1001, 1002, 1060, 1061, 1120, 1180, 8690, 8760, 8910, 9180.
- **Not read there, from general knowledge of the list:** every other code of the table.
- **Open question:** the text of the guide puts prepaid expenses on line 1483; a list of a third party prints 1483 as taxes recoverable and 1484 as prepaid expenses. The table follows the list (1484 prepaid, 1483 refund due).
- **Without a code, nothing guessed:** To be clarified; Dividends declared, not yet paid; Exchange differences; Vehicle costs.

| Group | Account and code (* read word for word in the guide) |
|---|---|
| Assets | Cash 1001*; Bank accounts in Canadian dollars 1002*; Customers owe us 1060*; Doubtful accounts 1061*; Inventory 1120*; Investments 1180*; Prepaid expenses 1484; HST refund due 1483; Owner owes the company 1300; Vehicles 1742; Vehicles, depreciation to date 1743; Computers 1774; Computers, depreciation to date 1775; Furniture 1787; Furniture, depreciation to date 1788; Machinery 1740; Machinery, depreciation to date 1741; Leasehold improvements 1918; Leasehold improvements, depreciation to date 1919; To be clarified — |
| Liabilities | We owe suppliers 2620; Credit cards 2707; HST and payroll deductions owed 2680; Short-term loans 2700; Company owes the owner 2780; Dividends declared, not yet paid —; Income received in advance 2960; Long-term loans 3140 |
| Equity | Common shares 3500; Contributed surplus 3540; Retained earnings 3600; Dividends 3700 |
| Income | Sales and services 8000; Commission 8120; Rent received 8140; Interest and investment income 8090; Government grants 8242; Other income 8230; Exchange differences — |
| Expenses | Purchases 8320; Subcontractors 9110; Wages 9060; Benefits 8620; Advertising 8520; Meals 8523; Bank fees and interest 8710; Business licences 8760*; Insurance 8690*; Office 8810; Professional fees 8860; Rent 8910*; Repairs 8960; Computer costs 9150; Property tax 9180*; Travel 9200; Vehicle costs —; Depreciation 8670; Bad debts 8590; Other 9270; Income tax 9990 |

## 5. Identity and state of a fiscal year

A fiscal year has an identity that never changes. Its name is the calendar year in which it begins; a second one that begins in the same calendar year is named `YYYY-2`. Records point to the identity, so a corrected first day changes labels and folders only. The first day of a closed year cannot be corrected.

States: **Open → Reviewed → Filed → Closed.** One review and one close for a year; there is no monthly closing. "Reviewed" is refused while a point is open, and every point is named; a later change makes the review out of date. A filed year still takes a change with a reason from a short list, and the answer names the lines of the filed return that now differ. A closed year takes nothing. Whoever closed it, or its owner, opens it again with a reason; reports made before are then marked as out of date. A closed year shows its registers as they were at the closing.

## 6. What changes on the pages

1. Every page of a company has the same year switch: "All" or one fiscal year, with the number of open matters of the other years. "No year" is gone. A client has the switch too.
2. A page asks the database once; each read inside that request is checked like a call of its own.
3. The original paper of a record opens from its line.
4. A control that a person may not use is grey with a line that says why.
5. Everybody who may open companies has "Add a company" with the legal name and a short code; others see it grey with who opens companies.
6. The answer of the server for a client holds no text of an AI task.

Field rules: F-380 to F-400 in [`TFAI_R1B_Field_Rule_Table.csv`](TFAI_R1B_Field_Rule_Table.csv).

## 7. Acceptance criteria

Each row: what is given and done, what has to come out, what must not happen, and the test that shows it. "rights" stands for `tests/test_rights.py`, "delete" for `tests/test_rights_delete.py`, "editions" for `tests/test_editions.py`, "ledger" for `tests/test_ledger_book.py`, "year" for `tests/test_year_identity.py`, "pages" for `tests/test_pages.py`.

### Rights and companies

| No. | Requirement | Input and action | Expected | Must not happen | Evidence |
|---|---|---|---|---|---|
| 4.1 | R-016 | A CPA added to an own company asks to reset, archive or delete it | Refused with the reason; the attempt is logged | Anything of the company changes | rights: added CPA; nobody but the holder |
| 4.2, 4.14, 14.2 | R-017, R-027 | A person names a company of somebody else, on a page, by a call and in the tables | "Not found" with the person's own companies; the tables give no row | A name, a figure or a row of the other company | rights: company of somebody else |
| 4.3, 4.28 | R-018, R-200 | The administrator without a permission of the CPA opens list, pages, files and tables | Own companies in full; of a company of a CPA only the number of records | A row of that company | rights: administrator sees the own companies |
| 4.4, 4.13 | R-002, R-010, R-011, R-025 | A client looks for AI, letters, review and people; reads the open work | Grey on the page, refused by the server; no text of an AI task in the answer | A grey function that works, or a text sent and only hidden | rights: a user reaches no step; `worker/test/rights.test.mjs` |
| 4.5, 4.7 | R-013, R-014 | A person is removed while a page is open | The next press is refused; the entries keep the name; the list shows both days | An entry or the line of the person disappears | rights: an access that ended |
| 4.11 | R-020 | A suspended CPA signs in | Reads and exports; every change is refused | A change is stored, or reading is refused | rights: suspended account |
| 4.12 | R-023 | An own company with a CPA and one without; the owner reviews both | Grey and refused with a CPA; works without one | A company without a CPA can never be closed | rights: what a CPA answers for |
| 4.15 | R-026 | Each tool is called with a parameter it does not know | Refused, and the parameter is named | It is ignored without a word | rights: every tool refuses |
| 4.18 | R-164, R-204 | An owner adds a CPA by name and Google address | The CPA works at once; the owner stays the holder; opening and deleting are refused | The CPA waits, or becomes the holder | rights: added CPA |
| 4.22, 4.23 | R-194 | The company is handed over while a request to delete it is open or confirmed | The former holder is refused at each step and logged; the request is void; the data are there | The right of the first holder lives on | delete: 4.22, 4.23 |
| 4.24 | R-194 | The deletion is confirmed with an old sign-in, a suspended account, a change after the backup, a wrong name | Four refusals with four reasons | One passes | delete: 4.24; `tests/test_wp09a_reset.py` (change after the backup) |
| 4.25 | R-194 | The new holder deletes with a tried backup, preview and full name | It runs; the record of it survives; other companies are the same | The record goes with the company | delete: 4.25 |
| 4.26 | R-194 | An added CPA, a client, the administrator for a company of others, and an AI ask for it | Refused, also when the database is asked | A confirmation by anybody but the holder | rights: nobody but the holder |
| 4.27 | R-010, R-200 | One account works as owner and as administrator | One sign-in, no choice of a role; the log tells the two apart | A second sign-in | rights: in what capacity |
| 4.29 | R-019, R-200 | A CPA opens a company for the administrator for a day | Read only, each page listed for the CPA; a change and the AI are refused; own lists and sums are the same | A figure of it in a list or sum of the own companies | rights: administrator reads only while |
| 4.30 | R-201 | An owner and a CPA open two more companies | Each is empty, has its own settings and is held by the person who opened it | A limit, a step for an operator, or something taken over | editions: another company; `worker/test/rights.test.mjs` |
| 4.31 | R-202 | An installation with two companies is updated; then one is marked | All records and sums are the same; both are own companies; only the administrator sees the mark | The update removes, hides or marks one by itself | rights: companies from before |
| 4.32 | R-202 | The marked company holds known amounts; lists, checks, papers and exports of the other are made | None of the amounts appears | A record counts in the other company | rights: nothing of one company |
| 4.33, 4.35 | R-201, R-203, R-204, R-149 | Each account of the three kinds of installation tries to open each kind of company, by page, call and table | Only what the table of section 2 says | A company of a CPA in an owner edition, an own one in a CPA edition, one opened by a user | editions: what an edition does not hold |
| 4.34 | R-206 | One CPA works in an own company of the administrator and in companies of their users | Holder, files and rights follow the company | Something of one relation appears in the other | rights: nothing of one company |
| 4.36 | R-205 | A CPA edition with two companies and a user in each | One sign-in for the CPA; each user sees one company | A second CPA gets an account | editions: one CPA |
| 4.37 | R-203 | The kind is read without a value and changed by page, call and command | Owner edition without a value; only the command changes it, and not against the companies present | The value changes on a page | editions: command line only |
| 4.38 | R-203, R-207 | An empty database is installed as each kind; program and database are searched | All three start and open a first company; no value of one installation is found | A step that works in one installation only | editions: empty database; no value of an installation |

### Ledger, statements and entries of the CPA

| No. | Requirement | Input and action | Expected | Must not happen | Evidence |
|---|---|---|---|---|---|
| 14.1, 14.4 | R-104, R-015 | An entry of 100.00 against 99.00 is written into the table; an entry is changed twice | Refused by the database; three versions with person, time and reason, one counts | A version is lost | ledger: an entry balances |
| 14.3, 13.3 | R-104, R-100 | An entry for a closed year, by function and into the table | Refused | It is stored | ledger: one source; year: a filed year takes |
| 14.5 | R-104, R-001 | One invented year, once from the outside ledger and once as own entries; all reports, papers and checks from both | The same figures to the cent, by hand and by comparison | A report that works with one source only | ledger: one year from both |
| 14.6, 12.13 | R-107, R-098 | A used account is deleted; an account has no code | Archived, its entries stay; the account without a code is listed and the paper waits | An entry without its account, or a missing amount without a notice | ledger: the chart |
| 14.7 | R-104, R-167 | 20,000 lines; trial balance and results are read | Each within one second | — | ledger: twenty thousand lines |
| 14.8 | R-104 | A report of the outside ledger is imported | Its rows are stored as rows | An entry made up by joining rows | ledger: one year from both |
| 14.10, 14.12 | R-180 | An invoice paid in two years; credit note, refund, write-off, correction | The cost counts once, in its year; each event is an entry of its own | A part of the cost moves; an event replaces another | ledger: a payment belongs |
| 14.11 | R-180 | The same paper is handed over twice at once | One entry | Two | ledger: one paper |
| 14.13 | R-196 | A line nobody confirmed; a confirmation written without a person, and one for an older version | The line does not count; both writes are refused | It counts | ledger: one paper |
| 11.17 to 11.19 | R-196 | "Confirm" pressed twice and on two devices; a line changed meanwhile; pressed by a client, the administrator or an AI | Each line once with name and time; nothing if one changed; refused and logged | A line twice, or one that was not shown | ledger: the lines shown |
| 11.20 | R-197 | A statement that does not add up, and a missing month | Both are named with the reason; the others can be confirmed | The gap is not mentioned | ledger: only a statement that adds up |
| 11.21, 11.23 | R-197 | One line of a confirmed statement is corrected | Only this line waits again; both versions are kept | All lines wait, or the new amount counts at once | ledger: a reading is corrected |
| 11.22 | R-197 | Statements accepted before the update | They stay accepted, are marked so, and every balance is the same | A balance changes | ledger: goes back |
| 12.20 to 12.22 | R-178 | An entry of the CPA before and after a ledger report that holds it; one for tax only; one with another amount or twice; an equal row or change that was there before the entry; the entry, the booking, both reports and the answer of a person in every order; the entry applied by deleting a transaction; the booking taken back in the same year | Counted once: 95,000 before, while a person is asked, and after; the tax entry in Schedule 1 only; a person is asked and the papers wait | Counted twice or left out, or the system chooses | ledger: an entry of the CPA; a row that was in the ledger; a balance that moved; after "not in the ledger"; the row a person rejected; the reference settles; verified by the comparison; a transaction that is deleted; a booking that is reversed; in every order |
| 8.12 | R-073 | Adjusting entries for a year that was filed before | Accepted; the lines of the filed return stay | Refused because the year is filed | ledger: an entry of the CPA; year: a filed year takes |
| 8.13 | R-074 | A report over a closed and an open year | The open days are taken, the rest is listed | The whole report is refused | ledger: a report over |
| 15.6 (data) | R-103 | The class of a line or the account of an entry is changed | Old and new value, person, time and reason | The old value is lost | `tests/test_wp05_classify.py`; ledger: an entry balances |

### Fiscal year

| No. | Requirement | Input and action | Expected | Must not happen | Evidence |
|---|---|---|---|---|---|
| 5.3 | R-033, R-034 | One year is chosen; the person moves through the pages | Every page shows it and says what waits in other years | The choice is lost | pages: a page asks once; the switch says |
| 5.4 | R-035 | Two years that begin, or end, in one calendar year | Each has its own figures and folder | They are mixed | pages: two years |
| 5.15 (existing pages) | R-043 | The original of a record is opened | From its line | A search in Drive | pages: papers of one year; ledger: the lines shown |
| 5.22 | R-162 | A year from June to May is read on pages, folders, papers and reports; the update renames it | One name everywhere; the same files in the renamed folders | Two names for one year | year: called by the calendar year; the update renames once |
| 13.1, 13.9, 13.10 | R-099, R-196 | "Reviewed" with an open line, a missing rate or an old rate | Refused with every point named; an old rate is listed and accepted | It counts as reviewed | year: something open; the points go one after the other |
| 13.2 | R-099 | A monthly closing is looked for in all tools | There is none | — | list of tools (`tests/test_b11_inventory.py`) |
| 13.4 | R-100 | A closed year is opened again and changed | Reports made before are marked as out of date | One looks current | year: a review holds; a filed year takes |
| 13.5 | R-100 | A year without a notice of assessment is closed | Refused, the missing step is named | It is closed | `tests/test_r1c_clients.py` |
| 13.7 | R-103 | A file is changed after the return was filed | A reason is needed; the lines that differ are named | Refused, or unnoticed | year: a filed year takes; pages: the switch says |
| 13.8 | R-102 | An asset is changed after the year was closed | The closed year shows it as it was | The new figure | year: its registers as they were |
| 14.9 | R-181 | The first day of a year with records is corrected | Every record stays with it; the name changes | A record is lost | year: a corrected first day |

## 8. Go-live steps (only with the Owner's separate consent)

These changes go live with steps 2, 4 and 5 (go-live 1), not alone.

1. Production is at schema head 62. The update is tenancy 0016 and banking 0049 to 0052, then the Worker, by the usual update procedure with its retained database branch.
2. The update makes every company that exists an own company without a mark, its owner of longest standing its holder, and the one ordinary account the administrator.
3. After it, on the command line: `manage.py tfai_installation --edition PLATFORM --by <name>`; check with `--show`.
4. The administrator sets the mark "Development and test company".
5. Paste `agent/k4/desk.js` (version `k4-desk-5`) in Apps Script. Until then the output folders in Drive keep their old names.
6. Compare the number of records and the sums of each company before and after.
7. For last year's entries of the CPA: import the general ledger of the whole year together with the trial balance, before the entries are recorded, and answer the question for each entry (limits 38 and 39). Then compare the list of the entries once with the ledger by hand: for an entry that the accountant applied by deleting or moving a transaction no question comes, because no row looks like it.

Rollback: each migration goes back while nothing of its kind was recorded: 0052 until a kind of installation, a CPA, a change of the holder, a suspension, a permission or a mark is recorded; 0050 until a review is recorded or two sent years end in one calendar year; 0049 until a person confirmed a line, changed an account or wrote an entry. Afterwards the way back is the retained database branch.

## 9. Known limits

**For later steps**

1. **To close before go-live 1, in step 4 with the confirmation page.** The confirmation of statement lines is enforced for own books (`tfai_line_counts`). These readers still use lines that no person confirmed: the bank reconciliation (`tfai_recon_inputs_wp05`), the invoice comparison (`tfai_invoice_lines`), the payroll check (`tfai_payroll_bank`, `tfai_bank_settled`, `tfai_report_payroll_remittances`), GST/HST (`tfai_gst_record_do`), foreign amounts (`tfai_report_foreign`), costs and papers of suppliers (`tfai_item_check`, `tfai_supdoc_payment_line`).
2. Not yet reading own books: the bank reconciliation against the ledger (step 5), the comparison of open customer and supplier balances and the pages of the outside ledger (step 7). Some source notes of reports still say "ledger export".
3. A new company starts without any invoice; the numbering itself comes with invoicing (step 7).
4. Output files of a company of a CPA are written only when an agent is bound to it; the upload to the CPA's Drive is step 6. The same goes for naming the next CPA by a client and for changing the CPA of a CPA edition.
5. The name, place and support address of the maker of the program are one constant (`worker/src/look.js`), the same in every installation. Whether an independent edition shows another name is decided with the second part of step 6.

**Ledger**

6. A report with a closed year in its middle is taken for its last run of open days only; the rest is in the list of what was left out.
7. A year changes to own books only while no general ledger or trial balance of the outside ledger lies in it. If one reaches into it after a corrected first day, it counts nowhere.
8. An own year that has not ended has no T2 calculation. An account without a known opening balance is named, and the calculation waits.
9. An opening entry that a person records replaces what the year before closed with; the comparison of the two belongs to the change-over page of step 7.
10. The confirmation belongs to the version of the line. A later change of its class by a rule does not make it wait again. A confirmation that came with a classification comes back as "accepted before" when the migration is reversed and applied again.

**Fiscal year**

11. If both the first and the last day of a year change, it counts as another year. Records that name a year by its last day keep that day.
12. Slips of a calendar year that lie in a renamed folder go with it; files already written keep their names, and copies in the client's `99-From-CPA` stay. The Inbox keeps its folder names, one for each calendar year in which a fiscal year begins.
13. A recorded T2 or GST/HST return for days that are no recorded year keeps its number. Home-office settings keep their own days.
14. Open decision cards that name a year by its old number are declined by the update, and by its reverse.
15. Three things do not block "Reviewed", they are only listed: an expected document that is missing and is no statement (a list of open invoices, the CPA's papers of the year before), an opening baseline that was never compared, and differences of the ledger check. A missing bank or card statement does block it, because the reconciliation of its account is not complete; so do an unfinished reconciliation, a difference in the opening balances that was found, a problem with an invoice and a missing trial balance. The reconciliation is asked for the accounts in the accepted settings of the company; an account that is not there is not missed.
16. In a closed year the register page shows the entries as at the closing; what came back from the CRA is shown in its newest state.
17. The filed lines are those of the register (tax lines with the basis "filed"); without them the answer says that none is recorded.
18. An archive is made of a year that is closed.

**Pages**

19. The line about open matters does not count unconfirmed statement lines until their page exists (step 4). Matters without a year stand on Home and under "All".
20. With "All" chosen, a page that is about one year shows the present one and says so. Lists of readings, exceptions, decisions, tasks and the calendar show all years.
21. The visit to the Inbox starts a search for new files at most once in 15 minutes. A decision card names at most 200 files.
22. A decision whose tool is for the CPA is not grey for the owner; its confirmation is refused with the reason.

**Rights**

23. Confirmation and execution of a deletion are one transaction. The holder is asked again inside it; the row lock of the company decides which of two simultaneous steps comes first.
24. A hand-over is offered before a deletion is requested; accepting it voids an open request. An archived company cannot be handed over.
25. The Worker's database login is trusted: the age of the sign-in and "web only" are checked in the tool functions, the holder also in the functions behind them.
26. An account other than a CPA or client that got the right to open companies on the command line opens own companies.
27. Suspension is for accounts of CPAs; a CPA closes the sign-in of a user.
28. Short codes and Google addresses of users and CPAs are unique in the installation, so "already used" tells that something exists, not where.
29. Log lines of a company of a CPA about reset and deletion stand in the log of that company and in the audit table, not in the general log. A line of the installation that names a company is shown in the log of that company only.
30. An instruction for all companies is checked against the names of the person's own companies only.
31. Reversing tenancy 0016 removes withdrawn rights to open companies. The sets of backups on the status page are for the administrator.
32. CPA accounts have a `gmail.com` or `googlemail.com` address, like clients.

**From the independent review, round 1 (2026-12-26), with the step that takes them**

33. **To close before go-live 1, in step 4.** Papers and reports of a calendar year (drafts of T4, T4A and T5, payroll register, remittances) are not copied to the client's `99-From-CPA` any more, because `tfai_client_copies` compares the fiscal year and they have none. They stay in the folder of the CPA; nothing is deleted and no amount changes. The live version copies them.
34. Step 5: a change of a match, an exception, a reconciliation run, a vehicle trip or a cost entry does not take back "Reviewed" (`tfai_year_facts`). The list of open points shows it; no amount changes.
35. Step 5: a change in a year that is reviewed but not filed asks for no reason. The change itself is logged with person and time.
36. Step 6: after a hand-over the former holder, who stays an owner, can still end the access of a person they had added (`person_end`). No data are deleted, and the present holder can add the person again.
37. Step 4: the setting for the name of a year (F-055) still speaks of the year in which it ends. Where two years end in one calendar year, a report without a year may be attached to the year that begins in that number; it keeps its file and its amounts.
38. (Rule changed after round 2.) A trial balance shows no entries. That its balances moved by exactly the amounts of the entry is therefore a question and no longer an answer; where it is the entry, the figure is the same before, during and after the question (12.20). The price is more questions. An entry that the accountant enters without its reference is asked once. So is one with its reference, for the general ledger, when the first general ledger comes after it was recorded and also holds its amounts on the other side: that is the booking it corrects, or the entry taken back. An entry that is not in the ledger yet is asked about each time a row comes or goes on one of its accounts, or its balances move, also when that is ordinary work or another entry of the CPA. An entry that is in the ledger is asked about again only when the balances move and no general ledger shows by which rows, or a row on its accounts is gone, looks like it or takes something back. Meanwhile the entry is in no figure, the papers mark it "To be clarified", and the T2 calculation waits. Between the reading of a general ledger and of its trial balance an entry can be "To be clarified" for that time.

**From the independent review, round 2 (2026-12-26)**

39. An entry that was in the ledger before it was recorded here is found only if something on file shows it: a general ledger with a like row (the same amounts on any day, or the same day on both accounts), or two trial balances that differ by exactly its amounts. With one trial balance and no general ledger, or when it was booked with another amount and on another day, or applied by deleting or moving a transaction, nothing shows it, and it is added a second time. Section 8 therefore asks for the general ledger of the year before the entries are recorded, and the list of the entries of last year is compared once by a person.
40. Step 7: in a year that is carried from an outside year into own books, an entry that is still "To be clarified" for the general ledger is not in the opening balances, and no message says so (`tfai_book_row`). An answer about the trial balance does not cover the general ledger. No year is kept here before step 7.

**From the independent review, round 3 (2026-12-26)**

41. A booking of the entry that is taken back in part, or in several rows with other amounts, is not asked about when a general ledger shows these rows. The entry then still counts as in the ledger, and the figure is wrong by the part taken back. The whole amount taken back in one entry is asked about. Until a later version closes this, the CPA compares the list "CPA entries", which shows for each entry where it stands, with the ledger by hand before the year is reviewed.
