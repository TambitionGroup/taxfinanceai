# TFAI-NVR-002 — Requirements and decisions recorded for the next version, with bookkeeping

| Field | Value |
|---|---|
| Document ID | TFAI-NVR-002 |
| Revision | 0.2 (2026-12-25) |
| Maintained by | Claude (builder) |
| Status | RECORD of the Owner's messages of 2026-12-25. It authorizes no building: the Owner allowed the preparation, and building starts only on the Owner's word |
| Code read | `main` at `d27d071` and pull request #98 at `c467cc0` |
| Related | TFAI-NVR-001 (OD-111 to OD-115), pull request #98 (OD-116), pull request #64 (Owner Directive Register) |

## 1. Origin and rules of this record

The Owner gave the requirements in eight messages on 2026-12-25 (12:34, 12:43, 13:35, 13:42, 14:44, 14:45, 15:16 and 15:59 UTC). They are in Chinese and stay in the project thread; this record gives their content in English. Where the messages differ, the later one counts, and the ten decisions of 15:16 UTC win over everything before them; the answers of 15:59 UTC change OD-125 and OD-127. This record holds the result.

- **Numbers.** OD-117 to OD-131 are reserved here. They are entered in the Owner Directive Register (TFAI-ODR-001) after pull request #64 is merged. The next free number is OD-132.
- **Earlier decisions keep their wording.** Section 3 gives their new state. It takes effect with the version that carries it. Until then every earlier decision stays in force for the product as it is.
- **Pull request #98 is not affected.**
- **Kept outside the repository:** the points on price, customers and sales, some administrative points, and the full functional design.

## 2. Requirements and decisions

"Decided" is the Owner's word. "Proposed" is the builder's or coordinator's suggestion that the Owner has not answered.

| No. | Subject | Decided |
|---|---|---|
| OD-117 | Who keeps the books | Each company chooses one of two ways. **TaxFinanceAI**: entries are made on the bookkeeping page. **Wave**: the bookkeeping page is read-only and shows what was read from the Wave reports. Every report Wave can export is taken in, as PDF or CSV, including Account Transactions, so that each entry can be seen |
| OD-118 | Bookkeeping page in plain words | The page is designed anew. It uses everyday words and never "debit" or "credit" |
| OD-119 | Bank accounts | A bank account is created only by uploading its statement, and the statement is required. The bookkeeping page uses the same account and cannot create another. What is not on a statement, such as a cash payment, is entered by hand |
| OD-120 | Accounts | The list is ready at the start: assets, liabilities, equity, income, expenses. Kinds of income and expense are accounts too. Each account has its CRA GIFI code. The five groups are fixed; a user adds accounts below them. Cash and the shareholder account may be created and filled by hand. A company cost paid privately is recorded as owed by the company to the shareholder |
| OD-121 | Scope | All functions of Wave, free and paid, except those that move money: no bank connection, no collection of payments, no payment of wages into accounts, no automatic remittance to the CRA. The system calculates the payroll and drafts the T4; the business owner pays. Wave's bookkeeping service is replaced by bookkeeping with AI and the review of the CPA. Corporations only, no personal tax returns. A CSV file alone serves only to bring in lists of customers and products. Receipts lie in Google Drive, and photos taken with a phone are read too; the product has no photo button. Several currencies stay. Estimates (quotes) come later (15:59 UTC) |
| OD-122 | Amounts read by AI | They are booked without a confirmation, and only what does not agree stops and waits for a person (confirmed at 15:59 UTC). Every line can be changed. After a change the line must still agree with the invoice and the statement; otherwise the change is not accepted. The bank statement decides: the system checks that the opening balance plus every line equals the closing balance, and then nobody checks again. An invoice is booked as printed; a fee or exchange difference gets a line of its own. Told to the Owner without objection: what is not yet matched to the bank is marked "not yet checked", and a change keeps the earlier figure, who and when |
| OD-123 | Who calls the AI | On the platform the system itself calls an AI model to read receipts and to propose accounts. An own installation keeps using the owner's Claude. AI functions are for the business owner and the CPA, not for a CPA's client. A CPA may enter an own API key |
| OD-124 | Change from Wave | On the first day of a new fiscal year, never during a year. Wave's Trial Balance of that day gives the opening balances |
| OD-125 | Customer invoices and the basis of the books | The books are kept on the accrual basis: an issued invoice is income and a receivable. The payment is a separate record: when the money arrives, the user presses "payment received" on the invoice and chooses account and date; the system matches it with the statement. Without that, it stays a receivable. Reading of the 15:59 UTC message: accrual is the standard for all reports, and the report by payment of 15:16 UTC stays as a second one |
| OD-126 | Roles and rights | Four roles: platform operator, business owner, CPA, client. No staff, no approval levels, no layer for firms; an outside accountant is a CPA whom the business owner added. Two sets of screens: one small page for the operator, who sees no books, and one shared set filtered by role. Adding a person is one screen: name, Google account, CPA or client, no invitation. All CPAs have the same functions, and every change records who made it. Whoever added a person can remove them, and an added CPA may leave; only access ends and no data is deleted. An added CPA cannot reset, archive or delete a company. A CPA's client may issue invoices and take the PDF; the system does not mail it |
| OD-127 | Two ways of running | One program. Own installation: one database per owner. Platform: one shared database, separated by company. The platform is built first. The platform's database backup goes to Google Drive (15:59 UTC; it replaces "the platform's own cloud storage" of 14:44 UTC). Reading: encrypted, in a Drive of the platform operator that holds only backups; together with the database provider's own backup these are two copies in two places |
| OD-128 | Files | The platform operator handles no client files; its Drive holds only the backups of OD-127. A client shares the Inbox in the client's own Drive with the CPA. Processed files lie in the CPA's Drive by company. A button gives all processed files to the client, in a separate subfolder of the client's Inbox that the intake skips. The Inbox has eleven kinds; contracts and "other" are new. An added CPA sees the data and the files in the owner's Drive. Invoices are read from e-mail only for companies the owner runs; a CPA's client puts them into the Inbox as PDF |
| OD-129 | Mail | The CPA and the business owner have the same mail functions, each from the Google account they sign in with. Reminder mails are on the Decisions page. For a question a client mails to the CPA, the system finds the answer and the CPA confirms the reply |
| OD-130 | Languages | Three buttons: English, Simplified Chinese (中文), Traditional Chinese (繁體) |
| OD-131 | Review, tax and follow-up | The CPA reviews first, then the books are closed. Drafts of government returns, never filed by the system. A year-end tax pack. Automatic requests for missing documents. One overview page of all companies for the CPA. Tax planning (salary or dividend) comes last |

In the Wave reports of the product, a click on an amount opens its invoice or statement (13:35 UTC, part of OD-121).

## 3. Effect on earlier decisions

| Earlier decision | New state with the next version |
|---|---|
| OD-005, OD-014, OD-027, OD-058; product rule 2 | Apply only to companies that use Wave (OD-117). "Never pays, never files" stays for all |
| TFAI-DEC-R1B-002 and `CLAUDE.md`, "never posts" | Applies to an outside ledger. The product posts to its own ledger (OD-117) |
| AR-007, AR-013 | Apply only to companies that use Wave. Otherwise the product creates and numbers invoices (OD-125) |
| OD-003, OD-013, OD-070, OD-116, SET-012; product rule 1 | Replaced by the four roles (OD-126). No staff accounts and no approval levels: stays |
| TFAI-DEC-R1C-001, what a client may change | Bookkeeping and invoices are added (OD-117, OD-126) |
| OD-024, OD-036 | Same mail functions for CPA and business owner (OD-129) |
| OD-030, OD-055, OD-056 | Stay for own installations. The platform backs up to the operator's Google Drive (OD-127) |
| OD-037 | Extended by the two ways of running (OD-127) |
| H-2, Drive custody | Extended by the separate Drives of client and CPA (OD-128) |
| OD-042 | Stays for own installations. For the platform the effect is kept outside the repository; every new cost still needs the Owner's explicit authorization |
| OD-043, OD-059; product rules 3 and 8, confirmation of amounts read by AI | Replaced by OD-122, confirmed by the Owner at 15:59 UTC. The balance check of every statement stays, and amounts are still calculated by the database |
| OD-053 | AI for business owners and CPAs only; an own API key is possible (OD-123) |
| OD-064 | Stays; comes last (OD-131) |
| OD-068 | Confirmed: an added CPA has no right to reset, archive or delete (OD-126) |
| OD-072, OD-077; product rule 7 | Three buttons instead of two (OD-130). One language at a time: stays |
| OD-073 to OD-075, currency part | Stay (OD-121, OD-122) |
| OD-079 | Eleven kinds instead of nine (OD-128) |
| OD-109 | Stays and is confirmed by OD-122 |
| OD-110, no AI model in the web app | Replaced by OD-123 for the platform only |
| OD-111 | Still open, belongs to the next version. The part built with OD-116 stays |
| OD-112 | Proposed: replaced by the shared Inbox (OD-128) |
| OD-115, one reconciliation with e-mail | Still open, belongs to the next version |

## 4. Facts from official sources

Read on 2026-12-25.

1. **GST/HST goes by invoice.** Line 103 includes the tax "on both paid and unpaid invoices", and a payment is usually considered due on the date of the invoice ([CRA, instructions for the return](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/calculate-prepare-report/instructions-preparing-return.html)). This agrees with the accrual basis of OD-125, and the product shows the tax owed on unpaid invoices.
2. **Input tax credits need certain information** on the receipt, more from $100 and from $500 ([CRA](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/calculate-prepare-report/input-tax-credit.html)).
3. **Changes to electronic records** are kept with person, date, earlier details, current details and reason ([CRA, Memorandum 15-2](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/15-2/electronic-records.html)). OD-122 names all but the reason; the builder proposes to add it.
4. **Google, permissions for Drive and mail.** An app without Google's review may be used by at most 100 users over the life of its project, and in test status these permissions end after 7 days ([Google](https://support.google.com/cloud/answer/15549945)). Proposed: everyone signs in with the basic permissions, and Drive and mail are read by a copy of the agent script in the CPA's or owner's own Google account. That this avoids both limits is an inference and must be tried with a second account before it is built.

## 5. Open for the Owner

Point 1 is answered; the others keep their numbers.

| No. | Point | Proposed |
|---|---|---|
| 1 | Estimates (quotes) in this version or later | Answered at 15:59 UTC: later (OD-121) |
| 2 | Access to Drive and mail as in section 4, point 4 | Yes, after the trial |
| 3 | A client changes CPA, or a CPA leaves | Give all processed files to the client first; remind the client to end the sharing |
| 4 | Closing after the review (OD-131) beside the year lock of pull request #98 | Keep both: the first can be reopened with a reason |
| 5 | OD-111 and the reconciliation of OD-115 in this version; OD-112 replaced | Yes |
| 6 | Start of building and its first part | Rights and the ledger first |
| 7 | New running costs of the platform | Decide with measured figures before the platform part |
| 8 | Two Wave functions that move no money left out for now: a web link to an invoice, connections to other programs | Yes |

## 6. Change log

| Revision | Date | Change |
|---|---|---|
| 0.1 | 2026-12-25 | First issue: OD-117 to OD-131, effect on earlier decisions, open points |
| 0.2 | 2026-12-25 | Answers of 15:59 UTC: platform backup to Google Drive (OD-127), accrual as the basis (OD-125), automatic booking confirmed (OD-122), estimates later (OD-121) |
