# Next version, step 7: one invented year — test plan

| Field | Value |
|---|---|
| Document | TFAI-TP-NEXT-007 |
| Requirement | R-280, criterion 22.16 of the private design (revision 11 of 2026-12-30) |
| Authority | [TFAI-DEC-NEXT-007](../../governance/decisions/TFAI-DEC-NEXT-007.md) |
| Test | [`tests/test_invented_year.py`](../../tests/test_invented_year.py), run on GitHub only |
| Data | Every name, number and amount is made up |

Every figure below was worked out by hand before the test ran for the first time. A figure is changed here only when the working was wrong, never because the program shows another one; section 11 lists each such change with its reason. Amounts are Canadian dollars unless a line says otherwise. The test does each step with the tools that the pages use and sets nothing in the database; the clock of the test goes forward from day to day.

## 1. The company

Birch Test Inc. (the test calls it `CO-BIRCH Synthetic`, as all companies of the tests are called) is a Canadian-controlled private corporation in Ontario. Its fiscal year is the calendar year. It is registered for the GST/HST with quarterly returns and the regular method, and claims the small business deduction. Its taxable income of 2025 was 12,944.19, so it pays no instalments. Payroll begins in October.

| Account | Currency | Balance on 2025-12-31 |
|---|---|---|
| Chequing | CAD | 20,000.00 |
| US account | USD | 1,000.00 (1,370.00 at 1.37) |
| Corporate card | CAD | 300.00 owed |

## 2. 5 January: change to own books

The trial balance of the earlier program on 2025-12-31, both sides 42,265.00:

| Code | Account | Debit | Credit | Goes to |
|---|---|---|---|---|
| 1010 | Chequing | 20,000.00 | | Chequing |
| 1020 | US account | 1,370.00 | | US account |
| 1200 | Accounts receivable | 2,260.00 | | Customers owe us |
| 2000 | Accounts payable | | 565.00 | We owe suppliers |
| 2100 | Corporate card | | 300.00 | Corporate card |
| 2210 | GST/HST | | 1,300.00 | HST |
| 3500 | Common shares | | 100.00 | Common shares |
| 3800 | Retained earnings | | 10,000.00 | Retained earnings |
| 4000 | Consulting revenue | | 30,000.00 | Sales and services |
| 5200 | Office supplies | 17,055.81 | | Office |
| 5950 | Income tax | 1,579.19 | | Income tax |

The income tax of 2025 is 9 % federal and 3.2 % Ontario of 12,944.19: 1,164.98 + 414.21 = 1,579.19; it was paid in December 2025. Open papers: invoice S-90 to Cedar Design Ltd 2,260.00 and bill B-88 of Granite Paper 565.00.

The profit of 2025 is 30,000.00 − 17,055.81 − 1,579.19 = 11,365.00, so retained earnings open with 21,365.00. The opening entry has 23,630.00 on each side: Chequing 20,000.00, US account 1,370.00, Customers owe us 2,260.00; We owe suppliers 565.00, Corporate card 300.00, HST 1,300.00, Common shares 100.00, Retained earnings 21,365.00.

## 3. First quarter

| Day | Event | Amount |
|---|---|---|
| 01-08 | Quote to Cedar Design Ltd (Ontario), accepted on 01-15 | 4,000.00 + 520.00 HST |
| 01-20 | Invoice 1, made from the quote | 4,520.00 |
| 01-28 | HST return of the fourth quarter of 2025, filed outside | 1,300.00 |
| 02-02 | Insurance for twelve months from 1 February, entered by hand with the policy | 1,200.00 |
| 02-10 | Invoice 2 to Prairie Foods Ltd (Alberta) | 2,000.00 + 100.00 GST |
| 02-16 | Cedar Design pays a part of invoice 1 | 2,520.00 |
| 02-20 | Card: stationery without an invoice (Office) | 113.00 |
| 03-05 | Prairie Foods pays invoice 2 and 100.00 too much | 2,200.00 |
| 03-10 | Cedar Design pays the rest of invoice 1 | 2,000.00 |
| 03-12 | Bill of Summit Computers: a laptop, class 50, in use from 03-14; paid by card | 2,000.00 + 260.00 HST |
| 03-20 | Bill of Delta Software, paid by card | 200.00 + 26.00 HST |
| 03-31 | Bank fee; the same at the end of every quarter | 30.00 |

Chequing goes from 20,000.00 to 25,585.00: + 2,260.00 (S-90) − 565.00 (B-88) − 300.00 (card) − 1,300.00 (HST) − 1,200.00 + 2,520.00 + 2,200.00 + 2,000.00 − 30.00. The card goes from 300.00 to 2,599.00: − 300.00 + 113.00 + 2,260.00 + 226.00.

HST return: line 101 is 6,000; tax on sales 520.00 + 100.00 = 620.00; credits 260.00 + 26.00 = 286.00; to pay 334.00. It is filed on 04-28. The return and the income tax of 2025 are marked as done.

## 4. Second quarter

| Day | Event | Amount |
|---|---|---|
| 04-14 | Invoice 3 to Lakeside Media Inc. (United States), 3,000.00 USD at 1.38, no tax | 4,140.00 |
| 05-05 | Invoice 4 to Cedar Design | 1,000.00 + 130.00 HST |
| 05-10 | Bill of Maple Works without its paper (Subcontractors) | 1,500.00 |
| 05-14 | Lakeside Media pays 3,000.00 USD at 1.36 | 4,080.00 |
| 05-20 | Credit note on invoice 4 | 200.00 + 26.00 HST |
| 06-08 | Maple Works is paid | 1,500.00 |
| 06-10 | Cedar Design pays the rest of invoice 4 | 904.00 |
| 06-12 | Invoice 5 to Prairie Foods; the 100.00 of March are used | 400.00 + 20.00 GST |
| 06-15 | Bill of Reno Hosting Inc., 500.00 USD at 1.37, paid on the same day (Computer costs) | 685.00 |
| 06-25 | Prairie Foods pays the rest of invoice 5 | 320.00 |
| 07-03 | The paper of Maple Works arrives and joins the bill that is already paid | |

The payment of Lakeside Media brings a loss of 60.00 on the exchange (4,140.00 − 4,080.00). The US account has 1,000.00 + 3,000.00 − 500.00 = 3,500.00 USD and stands in the books with 1,370.00 + 4,080.00 − 685.00 = 4,765.00. Chequing goes from 25,585.00 to 22,346.00: − 2,599.00 (card) − 334.00 (HST) − 1,500.00 + 904.00 + 320.00 − 30.00. The card ends at 0.00.

HST return: line 101 is 4,140 + 1,000 − 200 + 400 = 5,340; tax 130.00 − 26.00 + 20.00 = 124.00; no credits; to pay 124.00. It is filed on 07-28.

## 5. Third quarter

Invoice 6 to Cedar Design on 07-08: 600.00 + 78.00 HST; it is never paid. Rent of a studio, bill of Quay Rentals of 08-10: 1,000.00 + 130.00 HST, paid on the same day. Chequing goes from 22,346.00 to 21,062.00: − 124.00 (HST) − 1,130.00 − 30.00. The card has no lines.

HST return: line 101 is 600; tax 78.00; credits 130.00; refund 52.00. It is filed on 10-28.

## 6. Fourth quarter

Two employees begin on 1 October with 1,200.00 and 1,500.00 a month and 4 % vacation pay with every pay. The same each month:

| | One | Two | Together |
|---|---|---|---|
| Gross | 1,248.00 | 1,560.00 | 2,808.00 |
| CPP, 5.95 % of the pay above 291.66 | 56.90 | 75.47 | 132.37 |
| EI, 1.63 % | 20.34 | 25.43 | 45.77 |
| Income tax | 0.00 | 0.00 | 0.00 |
| Net | 1,170.76 | 1,459.10 | 2,629.86 |
| Employer: CPP, and EI 1.4 times | 56.90 + 28.48 | 75.47 + 35.60 | 196.45 |

Owed to the CRA for a month: 132.37 + 45.77 + 196.45 = 374.59. The pays of October and November are remitted on 11-16 and 12-15, the one of December is due on 2027-01-15.

| Day | Event | Amount |
|---|---|---|
| 11-10 | Invoice 7 to Cedar Design, paid on 12-04 | 10,000.00 + 1,300.00 HST |
| 11-20 | Refund of the HST | 52.00 |
| 12-10 | Dividend to Robin Birch, not eligible, paid on 12-18 | 5,000.00 |
| 12-15 | Invoice 6 is written off: 600.00 bad debt and 78.00 HST | 678.00 |
| 12-20 | Card: parking without an invoice (Travel) | 45.20 |

Chequing: 21,062.00 − 1,170.76 − 1,459.10 − 374.59 + 52.00 − 2,629.86 = 15,479.69 on 11-30; + 11,300.00 − 374.59 − 5,000.00 − 2,629.86 − 30.00 = 18,745.24 on 12-31. The card ends with 45.20 owed.

HST return, prepared and not yet filed: line 101 is 10,000; tax 1,300.00; line 107 takes back the 78.00 of the write-off; to pay 1,222.00.

## 7. Year-end and income tax

- Prepaid insurance: one of twelve months belongs to 2027, 100.00. It goes back to the costs on 2027-01-01.
- The US account at 1.40 is 4,900.00: a gain of 135.00 on the exchange.
- Depreciation of the computer, entry of the CPA: 500.00.
- The US account gets the CRA code 1003.

Income: 4,000.00 + 2,000.00 + 4,140.00 + 800.00 + 400.00 + 600.00 + 10,000.00 = 21,940.00 and the exchange 135.00 − 60.00 = 75.00. Costs: 14,876.55 (section 8). Profit before income tax: 22,015.00 − 14,876.55 = 7,138.45.

Taxable income: 7,138.45 + 500.00 depreciation − 2,000.00 capital cost allowance = 5,638.45. The computer is in class 50, was bought after 15 April 2024 and is in use before 2027: its whole cost is deducted in the first year.

| Line | Working | Amount |
|---|---|---|
| 550 | 38 % of 5,638.45 | 2,142.61 |
| 608 | 10 % of 5,638.45 | −563.85 |
| 430 | 19 % of 5,638.45 | 1,071.31 |
| 700 | 2,142.61 − 563.85 − 1,071.31 | 507.45 |
| Schedule 5, 270 | 11.5 % of 5,638.45 | 648.42 |
| Schedule 5, 402 | 11.5 % less the small business rate: 3.2 % for 181 days and 2.2 % for 184 days, 2.69589 % for the year | −496.42 |
| 760 | 648.42 − 496.42 | 152.00 |
| 770 | 507.45 + 152.00 | 659.45 |

The rates are those of the CRA's page "Corporation tax rates" and the guide T4012, as the program holds them with their source and the day on which they were read. The CPA books the tax of 659.45; the tax does not change through its own entry.

## 8. The reports

| Costs | Working | Amount |
|---|---|---|
| Bad debts | invoice 6 | 600.00 |
| Benefits | 3 × 196.45 | 589.35 |
| Depreciation | | 500.00 |
| Insurance | 1,200.00 − 100.00 | 1,100.00 |
| Bank fees and interest | 4 × 30.00 | 120.00 |
| Office | | 113.00 |
| Rent | | 1,000.00 |
| Wages | 3 × 2,808.00 | 8,424.00 |
| Subcontractors | | 1,500.00 |
| Computer costs | 200.00 + 685.00 | 885.00 |
| Travel | | 45.20 |
| Together | | 14,876.55 |

- **Profit and loss:** income 22,015.00, costs 14,876.55, before income tax 7,138.45, income tax 659.45, profit 6,479.00.
- **Balance sheet:** cash and bank 18,745.24 + 4,900.00 = 23,645.24, prepaid 100.00, computer 2,000.00 − 500.00; assets 25,245.24. HST 1,222.00, income tax 659.45, payroll 374.59, card 45.20; debts 2,301.24. Shares 100.00, retained earnings 21,365.00, dividends −5,000.00, profit 6,479.00; equity 22,944.00.
- **Trial balance:** 46,281.24 on each side.
- **Cash flow:** beginning 21,370.00; operating 7,140.24; dividend −5,000.00; change of the US dollar 135.00; end 23,645.24. The card is no cash: what was paid to it is 300.00 + 2,599.00 = 2,899.00. Of the HST, 520.00 + 100.00 + 104.00 + 15.24 + 1,300.00 = 2,039.24 came in with the customers' payments (of the last 320.00 of invoice 5, and of the 304.76 before tax, in proportion) and 1,300.00 + 334.00 + 124.00 − 52.00 + 130.00 went out: 203.24.
- **Sales tax:** sales without tax 4,140.00; 13 % on 15,400.00 is 2,002.00; 5 % on 2,400.00 is 120.00; credits 416.00 on 3,200.00; bad debt 78.00; net tax of the year 1,628.00. Owed 1,300.00 at the beginning, paid 1,706.00 on balance, 1,222.00 at the end.
- **Income by customer:** Cedar Design 15,400.00 of which 600.00 was never received, Lakeside Media 4,140.00 less the loss of 60.00 when the US dollars came in, 4,080.00, Prairie Foods 2,400.00, without a customer 135.00 (the US dollar at the end of the year); together 22,015.00, the income of the profit and loss.
- **Purchases by supplier:** bills 5,385.00 (Delta 200.00, Maple 1,500.00, Quay 1,000.00, Reno 685.00, Summit 2,000.00), without a bill 1,478.20 (Harbour Insurance 1,200.00, stationery 113.00, parking 45.20, fees 120.00).
- **Payroll:** gross 8,424.00 (regular pay 3 × 2,700.00 = 8,100.00, vacation pay 4 % 324.00), CPP 397.11, EI 137.31, net 7,889.58; the employer's part 397.11 + 192.24; owed to the CRA 1,123.77, of which 749.18 was remitted.
- Aged receivables, aged payables and credits of customers are 0.00 at the end; of credits, the 100.00 that Prairie Foods paid too much came and was used.

## 9. The draft of the T2 return

Page lines 300 and 360: 5,638.45; the tax lines of section 7. Schedule 1: 101 (income tax) 659.45, 104 (depreciation) 500.00, 403 (capital cost allowance) 2,000.00, 300 result 5,638.45; it begins with the profit of 6,479.00. Schedule 8: class 50, allowance 2,000.00, nothing left. Schedule 100: assets 25,245.24, debts 2,301.24, retained earnings 21,365.00 + 6,479.00 − 5,000.00 = 22,844.00. Schedule 125: the accounts of section 8.

## 10. What stays open

The year is marked as reviewed with the page's own button, which refuses while anything is open. After it only this is left, each with its day:

| Open | Due |
|---|---|
| Payroll remittance of December, 374.59 | 2027-01-15 |
| HST return of the fourth quarter, 1,222.00 | 2027-01-31 |
| T4 and T5 slips of 2026 | 2027-02-28 |
| Income tax of 2026, 659.45 | 2027-03-31 |
| T2 return of 2026 | 2027-06-30 |
| Card, 45.20 | with its next statement |

The reconciliation of the year has no open difference: 36 bank lines, 2 payments to the CRA for payroll, 4 payments of HST, 6 amounts of pay runs and 3 balances agree; of 15 invoices 12 agree and 3 are explained. Before the review the program asks for papers on three groups of accounts: prepaid expenses, the computer, payroll. The CPA chooses the three papers. The invoice check asks once whether the rented room is a home; the answer is that it is none.

## 11. Corrections of this plan

A figure of the plan is changed only when its working was wrong. Found when the year ran on GitHub (2027-01-02, commits 4c7a1b8 to 6442971, builder evidence):

| Where | Before | Now | Why |
|---|---|---|---|
| 8, income by customer | Lakeside 4,140.00, together 21,940.00 | Lakeside 4,080.00, without a customer 135.00, together 22,015.00 | The design says that the report's total equals the income of the profit and loss; the exchange differences belong to that income |
| 8, payroll | gross pay in one figure | regular pay and vacation pay apart | The report has a line for each kind of pay; the sum is the same |
| 10, invoice check | nothing open | one question about the rented room | The program asks it once when a bill is for rent and nothing is said about a home (WP-17) |

What the year found in the program, and what was corrected there, not here: an entry by hand with its paper attached or with the name of a supplier stood in the invoice check as an entry without an invoice; a bill that was booked as a computer was asked again whether it is an asset; a number in US dollars made a gap in the series of the invoices; the payroll deductions owed did not ask for the payroll paper; the reconciliation missed the employer's share of each pay run, because it stands on the account for benefits, and asked for a bank line behind the year-end value of the US dollar account; when payroll began in October, the calendar opened the slips of 2025 again, with a day that had passed in February and for a year without any pay.
