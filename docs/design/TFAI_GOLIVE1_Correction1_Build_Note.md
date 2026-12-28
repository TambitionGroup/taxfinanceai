# Go-live 1, correction 1: the reports as Wave prints them, currencies, types of arguments — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-GL1-001 |
| Requirement | TFAI-NVR-002: OD-160 (exchange rates), R-069 to R-072, R-075 (reports of Wave), NFR-019 (one contract for each tool). No new requirement |
| Authority | [TFAI-DEC-NEXT-005](../../governance/decisions/TFAI-DEC-NEXT-005.md), point 2: the version is tested with real data of last year, to make the product as good as possible. Invented data only in the repository; the merge and the update of production need a separate Owner authorization |
| Branch | `fix/golive1-real-reports`, from main `ecb9e21` |
| Schema | banking 0065, schema head 79 (production: 78); no new table, no new tool |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. Not deployed |

## 1. What the test with a real year found, and what is corrected

| No. | Found | Effect in production | Correction |
|---|---|---|---|
| 1 | The PDF "Account Transactions" of Wave has a layout that the design did not know | Every such report stops; the ledger of the year cannot be taken in from the PDF | `tfai_wave_read` reads the layout of section 2 |
| 2 | A report that was stopped keeps what the earlier program read of it | The correction alone would not help the files that are there | "Import the year" reads the text that is held again, with the program of today. No file has to be put in a second time |
| 3 | 12 tools publish a number as text (`fiscal_year` in 11, `after_line` in `ledger_papers`), and `inbox_decide` publishes its list `files` as text | An AI host sends text, and the database refuses it (`E-OUTPUT-YEAR` and others). The web app is not concerned | The contract says number or list |
| 4 | Only CAD, EUR, GBP, JPY and USD are known currencies | An invoice in another currency is refused (`E-CURRENCY`) | The 24 currencies whose rate the Bank of Canada publishes on every business day are known, and their rates come in by themselves |
| 5 | The masking of account numbers also masks the number in the name of a numbered company (8 to 10 digits, "1000123456 Ontario Inc.") | The stored invoice no longer says who the party is | 8 to 10 digits, a province or Canada, and a legal form after it are kept as a name in the values that are read from a document or corrected by a person (`tfai_mask_name`). Any other run of 8 or more digits is masked as before. The texts of bank lines, of ledger reports and of stored documents do not change: their masking is part of the registered parser |

## 2. The layout of the PDF

1. Below the name of each account stands its group, "Under: Asset > Cash and Bank", in the first or in the second column. The group belongs to the one line right above it.
2. "Balance Change" stands without an amount; the amount stands alone on the next line. A line "Difference between starting and ending balances" follows, without an amount.
3. Each page ends with two lines: title, company and day of printing; period and "Page 1 / 85". The number of pages is checked as before.
4. The head of the table stands on the first page only. Where a page begins within an account, its name and its group are printed again; the group can run into the first row below it and is taken off its text.
5. Amounts have a dollar sign; a negative one is "-$1.00".

**What stays.** The six checks are the same: a missing row, a changed digit, a missing page or an account without its end stops the report as before. What is not certain is not guessed: a name or a group on two lines stops the reading at that line.

## 3. Currencies

1. The list is that of the Bank of Canada, group FX_RATES_DAILY, read on 2026-12-28 through its [Valet API](https://www.bankofcanada.ca/valet/docs). The decimal places are those of ISO 4217; the won and the yen have none.
2. The rates begin on 2017-01-03. The Bank did not publish the Malaysian ringgit and the Thai baht from 2020 to April 2026 and publishes the zloty only since 2026-05-01: for an earlier day the rate is reported as missing, and an own rate of the owner or the CPA is needed. The Russian rouble and the Saudi riyal (ended on 2026-04-30) and the Vietnamese dong (ended in 2019) are left out.
3. The books of a company and its bank accounts keep the five currencies they had (F-023, F-063).

## 4. Tests

| Case | Test |
|---|---|
| The layout, with a page break before every line below the group, a liability below zero and an account without transactions | `test_year_import.py`, `test_the_report_as_wave_prints_it_is_read_and_used` |
| A missing row, a digit, a missing page, an account without its end, a name or group on two lines; a name that sounds like a label | `test_what_is_wrong_in_the_report_as_wave_prints_it_is_still_found` |
| A report stopped by the earlier program is used after one press; the way back and forward | `test_a_report_that_the_earlier_program_stopped_is_used_after_one_press` |
| Types of the arguments in every contract | `test_wp07_contracts.py`, `test_the_contracts_hold_what_the_input_needs` |
| Invoices in renminbi and won; the way back is refused while a record uses a new currency | `test_exchange_rates.py`, `test_every_currency_with_a_rate_of_the_bank_is_known_and_its_invoices_are_converted` |
| A numbered company keeps its name; numbers without place and legal form stay masked | `test_wp01_masking.py`, list `NAMES`; `test_wp03_extraction.py`, `test_declared_identifier_fields_are_kept_in_full_and_checked` |

## 5. After the update

1. A person opens the year and presses "Import the year" once: the stopped report is read again.
2. The connection of the AI host is renewed, so that it takes over the new contracts.
3. The scripts in Google do not change.
4. The name of a numbered company that was masked before stays masked in its record. It is corrected in the review of the invoice, or the file is read again.

## 6. Known limits

1. A report whose account or group names need two lines stops; none of the accounts of the tested report has one. The CSV export of the same report can be used.
2. A payroll report without the name of the company stops (`COMPANY_MISSING`).
3. The step "Ledger" of the AI work is shown as done while a ledger report is stopped. The report itself is shown as stopped, and none of its figures counts.
4. The text of a bank line that names one of the new currencies with an amount ("CNY 100.00") now shows that amount as the foreign amount of the line. The value of the line stays the amount of the statement.
5. A document dated before the first fiscal year (costs before the incorporation) has the finding NO_YEAR and cannot be accepted. It stays visible as waiting and counts nowhere. In which year such a cost counts is a decision of the CPA; a way to accept it into the first year is listed for the next version.
6. The way back to schema head 78 is closed as soon as a rate or a record in one of the new currencies is there.
7. An invoice whose own printed figures do not add up (`BAD_ARITHMETIC`) or that has no total or no seller (`INCOMPLETE`) cannot be accepted by a person, also not with a reason. It stays visible as waiting and counts nowhere. Listed for the next version with point 5.
