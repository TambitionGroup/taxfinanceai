# Next version, step 7: the look list

| Field | Value |
|---|---|
| Document | TFAI-LL-NEXT-007 |
| Requirement | R-279, criteria 5.36 and 5.37 of the private design (revision 11 of 2026-12-30) |
| Authority | [TFAI-DEC-NEXT-007](../../governance/decisions/TFAI-DEC-NEXT-007.md) |
| Pictures | [`tests/test_step7_pictures.py`](../../tests/test_step7_pictures.py) and the last test of [`tests/test_invented_year.py`](../../tests/test_invented_year.py), drawn by Chromium on GitHub; last run 53269846887; the papers of the invented year in run 53268619312 |
| Data | Every name, number and amount is made up |

The test draws the pages and papers and measures them: nothing stands outside its sheet or screen, no table is cut by the edge of a sheet, and a paper prints as many sheets as it has pages. Whether they look right, a person or an AI has to see. The builder looked at the pictures in three rounds, in the last one at every single picture, and then at the corrected pages again. This list is builder evidence; the Owner and the reviewer look for themselves.

## 1. What was looked at

| What | Pictures |
|---|---|
| The 106 pages of the step, each at 1,440 pixels in English and at 390 pixels (a phone) in Simplified Chinese | 212 |
| The pages with a chart and the dividend plan, also at 1,100 pixels in English | 10 |
| Eight pages in the two other styles, in Traditional Chinese | 16 |
| Papers for customers: invoice, quote, credit note, receipt and statement of account, each in three layouts and three languages; one invoice in US dollars and one of three pages | 47 |
| The reports of the books, the payroll reports, the internal reports and the draft of a resolution, from the invented year | 20 |

Papers of more than six pages show their first two and last two pages.

## 2. Faults that were found, all corrected

### 2.1 First look

| No. | Fault |
|---|---|
| A1 | The switch of the language stood apart from the head on narrow screens |
| A2 | Tables of the reports touched their edges |
| A3 | Days and numbers broke at their hyphen |
| A4 | The parts of the internal reports stood without space between them |
| A5 | Headings of the dividend plan, and the gap between a badge and its text |
| A6 | Sums stood far away from their labels |
| A7 | The word in the empty search field was cut |
| A8 | The engraving of the page showed through lists |
| A9 | Amounts stood on the left in lists that were divided in two |
| A10 | The form "Change many at once" had no space between its fields |
| A11 | The button "Search" broke into two lines |
| A12 | The buttons "It fits" had different widths |
| A13 | Fields of choice cut their text |
| A14 | Badges were stretched over the whole height |
| A15 | Badges stuck to their heading |
| A16 | Buttons stood directly below a field or a hint |
| A17 | Two links stood side by side without space |
| A18 | Two texts ran together |
| A19 | Numerals of the headings were of the old style and uneven |
| A20 | The label "CRA code" stood alone when there was none |
| A21 | Text of the Decisions page was larger than elsewhere |
| A22 | Counts stuck to the word before them |
| A23 | Some Chinese words were wrong or not the agreed ones |
| A24 | The chosen tab stood outside the screen on a phone |
| A25 | An open transaction was too wide on a phone |
| A26 | Small differences of space on several pages |
| A27 | The picture tool itself drew the sticky bars in the wrong place |
| A28 | The facts of a match ran together |
| A29 | The panel "Selected lines" covered lines |
| A30 | The chart of costs showed the name of the account below "CRA code" |

### 2.2 Second look

| No. | Fault |
|---|---|
| B1 | The tabs of the states were cut in the list on the left |
| B2 | Gaps on the page of one statement |
| B3 | The bank lines that wait had no space between line and buttons |
| B4 | Badges stood one on the other |
| B5 | Texts of "Change many at once" ran together |
| B6 | An empty place where the CRA code is missing |
| B7 | One field of choice still cut its text |
| B8 | One rule in "Unusual entries" was not translated |
| B9 | Two buttons of the history of a line stood in different places |
| B10 | No gap above "Save the correction" |
| B11 | The sums of a week broke into three lines on a phone |
| B12 | The second line of a share was indented |
| B13 | The report of wages went sideways on a phone |

### 2.3 Third look

| No. | Fault | Correction |
|---|---|---|
| C1 | Tables of the internal reports were wider than their place beside the list of parts | The headings of the columns wrap; the list of parts is narrower and stands beside the report from 1,400 pixels on, below that the field "Report" chooses the part |
| C2 | The days of a week broke at a hyphen in the sums of "To pay" on a phone | The list "By week" names only the two days |
| C3 | "To be clarified" had two Chinese words | One word everywhere: 待澄清 |
| C4 | In the checks before the change of books the badge of a bank account stood beside the badge of the whole check | The badge of a check stands beside its name, the lines below take the whole width |
| C5 | The account in "Brought forward" was not translated | The name of a standard account is translated there too |
| C6 | The number of an entry of the CPA broke into two lines on a phone | It stays whole |
| C7 | The list of accounts of a report ended in the middle on a phone, in a box of its own | The list has its full height on a phone |
| C8 | Labels of the Outlook mailbox stood at the end of a line and their value on the next | Label and value stand beside each other, one pair per line |
| C9 | The rows of "Match invoices" were arranged differently from one another on a phone | Name above, day and amount below, in every row |
| C10 | A row of buttons touched the panel below it | There is a gap |
| C11 | The new file names were cut on a phone | The table wraps |
| C12 | In the reports on a phone the column "CRA code" took so much room that the amounts stood outside the screen | The column is as wide as its four digits |
| C13 | A period in the heading of a column broke inside a date on a phone | It takes two lines, one for each day |
| C14 | A list that opens touched the buttons above it | There is a gap |
| C15 | A decision said that it was proposed "through Mcp" | It says "through your AI assistant" |

### 2.4 Papers

| No. | Fault |
|---|---|
| P1 | The period and the number after "For invoice" broke inside a date |
| P2 | In a paper of two languages the heading "Quantity" broke |
| P3 | Sums wrapped into a second line |
| P4 | The title in two languages stood unevenly |
| P5 | Tables of the papers were printed in a larger size than the text around them |
| P6 | The tables of the reports were larger than planned, so a report took more sheets than it has pages |
| P7 | Days broke in narrow columns of the reports |
| P8 | "Total" stood alone on a last page |
| P9 | The line at the foot stood too near to the table |
| P10 | Reports across the sheet filled only half of it |

## 3. Result for each page

"In order" is the result of the last look. The faults of the first and the second look are not assigned to single pages here: most of them stood in the common style and showed on many pages at once.

| No. | Page | Also drawn at | Result |
|---|---|---|---|
| 1 | customers list |  | In order |
| 2 | customer open |  | In order |
| 3 | customer new |  | In order |
| 4 | supplier open |  | In order |
| 5 | product open | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 6 | taxes list |  | In order |
| 7 | tax open |  | In order |
| 8 | look |  | In order |
| 9 | csv file |  | In order |
| 10 | invoices list |  | In order |
| 11 | invoice new |  | In order |
| 12 | invoice draft |  | In order |
| 13 | invoice issued |  | In order |
| 14 | quote open |  | In order |
| 15 | plan draft |  | In order |
| 16 | plan active |  | In order |
| 17 | customer account |  | In order |
| 18 | payments list | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 19 | payment new |  | In order |
| 20 | payment asked |  | In order |
| 21 | payment open |  | In order |
| 22 | refund new |  | In order |
| 23 | write-off new |  | In order |
| 24 | bank lines |  | In order |
| 25 | statement open |  | In order |
| 26 | statement period |  | In order |
| 27 | bills list |  | In order |
| 28 | to pay |  | In order after C2 |
| 29 | papers waiting |  | In order |
| 30 | bill empty |  | In order |
| 31 | bill by hand | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 32 | bill with lines |  | In order |
| 33 | bill of a computer |  | In order |
| 34 | bill twice |  | In order |
| 35 | bill open |  | In order |
| 36 | payments made |  | In order |
| 37 | payment made new |  | In order |
| 38 | transactions list |  | In order after C3 |
| 39 | transactions many |  | In order |
| 40 | transaction open |  | In order |
| 41 | bank line open |  | In order |
| 42 | transaction empty |  | In order |
| 43 | transaction in parts |  | In order |
| 44 | transfer new | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 45 | asset bought |  | In order |
| 46 | journal new |  | In order |
| 47 | transaction changed |  | In order |
| 48 | accounts list |  | In order after C3 |
| 49 | account open |  | In order |
| 50 | account new |  | In order |
| 51 | account below |  | In order |
| 52 | account changed |  | In order |
| 53 | reconcile |  | In order |
| 54 | year-end entries |  | In order |
| 55 | year-end missing |  | In order |
| 56 | change start |  | In order |
| 57 | change stopped | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 58 | change ready |  | In order |
| 59 | change accounts |  | In order |
| 60 | change invoices |  | In order |
| 61 | change new |  | In order after C3 and C4 |
| 62 | change taken |  | In order |
| 63 | pay run booked |  | In order |
| 64 | entries of the CPA |  | In order after C6 |
| 65 | reports list |  | In order |
| 66 | report of a period |  | In order after C12 and C13 |
| 67 | report that fails |  | In order after C12 |
| 68 | report of many columns |  | In order after C13 |
| 69 | account transactions |  | In order |
| 70 | report of wages | style 2, Traditional Chinese; style 3, Traditional Chinese | In order |
| 71 | report not possible |  | In order after C7 |
| 72 | figure of a report |  | In order after C5 |
| 73 | report of Wave |  | In order |
| 74 | reports made |  | In order |
| 75 | inside YEAR | 1,100 pixels | In order after C13 |
| 76 | inside MONTHS | 1,100 pixels | In order |
| 77 | inside COSTS | 1,100 pixels | In order after C1 and C12 and C13 |
| 78 | inside CUSTOMERS | 1,100 pixels | In order after C14 |
| 79 | inside CASH | 1,100 pixels | In order after C1 |
| 80 | inside OPEN | 1,100 pixels | In order after C1 |
| 81 | inside TAX | 1,100 pixels | In order after C1 and C14 |
| 82 | inside OWNER | 1,100 pixels | In order after C1 and C12 and C14 |
| 83 | inside ODD | 1,100 pixels; style 2, Traditional Chinese; style 3, Traditional Chinese | In order after C1 and C14 |
| 84 | dividends | 1,100 pixels | In order |
| 85 | dividends refused |  | In order |
| 86 | dividends stopped |  | In order |
| 87 | dividends declared |  | In order |
| 88 | dividend offered |  | In order |
| 89 | dividend proposed |  | In order |
| 90 | dividend paid |  | In order |
| 91 | match panel |  | In order |
| 92 | match list |  | In order after C9 and C10 |
| 93 | match without invoice |  | In order |
| 94 | match a paper |  | In order |
| 95 | match a line |  | In order |
| 96 | files to rename | style 2, Traditional Chinese; style 3, Traditional Chinese | In order after C11 |
| 97 | mailbox |  | In order after C8 |
| 98 | same question |  | In order |
| 99 | decisions |  | In order after C10 and C15 |
| 100 | statements to confirm |  | In order |
| 101 | statement beside its original |  | In order |
| 102 | history of a bank line |  | In order |
| 103 | invoice in review |  | In order |
| 104 | invoices in order |  | In order |
| 105 | invoices from files |  | In order |
| 106 | bank files |  | In order |

## 4. Result for each paper

| No. | Report of the invented year | Direction | Pages | Result |
|---|---|---|---|---|
| 1 | Dividend resolution draft plan 1 v1 | portrait | 1 | In order |
| 2 | Account balances 2026-01-01 to 2026-12-31 by invoice v1 | landscape | 2 | In order |
| 3 | Account transactions 2026-01-01 to 2026-12-31 by invoice v1 | landscape | 12 | In order |
| 4 | Aged payables 2026-05-31 by invoice v1 | landscape | 1 | In order |
| 5 | Aged payables 2026-12-31 by invoice v1 | landscape | 1 | In order |
| 6 | Aged receivables 2026-05-31 by invoice v1 | landscape | 1 | In order |
| 7 | Aged receivables 2026-12-31 by invoice v1 | landscape | 1 | In order |
| 8 | Balance sheet 2026-12-31 by invoice v1 | portrait | 1 | In order |
| 9 | Benefits and deductions 2026-01-01 to 2026-12-31 v1 | portrait | 1 | In order |
| 10 | Cash flow 2026-01-01 to 2026-12-31 by invoice v1 | portrait | 2 | In order |
| 11 | Customer credits 2026-01-01 to 2026-12-31 by invoice v1 | landscape | 1 | In order |
| 12 | Income by customer 2026-01-01 to 2026-12-31 by invoice v1 | portrait | 1 | In order |
| 13 | Internal reports 2026-01-01 to 2026-12-31 v1 | landscape | 6 | In order |
| 14 | Profit and loss 2026-01-01 to 2026-12-31 by invoice v1 | portrait | 1 | In order |
| 15 | Profit and loss 2026-04-01 to 2026-06-30 v1 | landscape | 2 | In order |
| 16 | Purchases by supplier 2026-01-01 to 2026-12-31 by invoice v1 | landscape | 1 | In order |
| 17 | Sales tax 2026-01-01 to 2026-12-31 by invoice v1 | portrait | 1 | In order |
| 18 | Tax lines 2026-01-01 to 2026-12-31 by invoice v1 | portrait | 3 | In order |
| 19 | Trial balance of the books 2026-12-31 by invoice v1 | portrait | 1 | In order |
| 20 | Wages and taxes 2026-01-01 to 2026-12-31 v1 | portrait | 3 | In order |

| Papers for customers | Pictures | Result |
|---|---|---|
| Invoice: Clear, Framed and Two languages, each in English, Simplified and Traditional Chinese, with one in US dollars and one of three pages | 11 | In order |
| Quote: Clear, Framed and Two languages, each in English, Simplified and Traditional Chinese | 9 | In order |
| Credit note: Clear, Framed and Two languages, each in English, Simplified and Traditional Chinese | 9 | In order |
| Receipt: Clear, Framed and Two languages, each in English, Simplified and Traditional Chinese | 9 | In order |
| Statement of account: Clear, Framed and Two languages, each in English, Simplified and Traditional Chinese | 9 | In order |

## 5. Small things that stay, for the full pass

- "Match invoices" shows an account that came over from Wave with its code and its own name, so the name can stand there twice.
- The report "Sales tax" names what was paid after what was owed at the beginning.
- The report "Tax lines" shows a code without a name of its own as "Code 1002".
- An invoice of several pages has no page number on its later pages.
- Receipts and statements of account write days as 2026-07-05 in the table and as a word in the head.
- Texts that were stored with an entry, for example "Prepaid cost: ...", stay in English on the Chinese pages. They are data.
- On a phone wide tables are moved sideways inside their frame.

## 6. What a picture from GitHub cannot show

The Owner looks at these after the go-live:

| What | Why |
|---|---|
| The PDF that Google makes from a paper | On GitHub Chromium draws the same page. Google's converter decides itself on page breaks, margins and the size of the text in tables |
| The typeface of a Chinese paper | Google uses its own Chinese typeface. On GitHub a few characters, such as 贵 and 貴, are missing in the typeface of the test machine and show as a small box |
| The real pages on the Owner's phone and computer | The pictures use invented data, the title "Synthetic page" and a grey box in place of an original document |
| The logo of a company on a paper | The test uses an invented pattern |
