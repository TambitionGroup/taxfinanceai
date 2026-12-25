# TFAI-NVR-002 — Requirements and decisions recorded for the next version, with bookkeeping

| Field | Value |
|---|---|
| Document ID | TFAI-NVR-002 |
| Revision | 0.4 (2026-12-25) |
| Maintained by | Claude (builder) |
| Status | RECORD of the Owner's messages of 2026-12-25. It authorizes no building: the Owner allowed the preparation, and building starts only on the Owner's word |
| Code read | `main` at `d27d071` and pull request #98 at `c467cc0`. Pull request #98 was merged on 2026-12-25 (`main` at `e3562a6`); it is not deployed |
| Related | TFAI-NVR-001 (OD-111 to OD-115), pull request #98 (OD-116), pull request #64 (Owner Directive Register) |

## 1. Origin and rules of this record

The Owner gave the requirements in twelve messages on 2026-12-25 (12:34, 12:43, 13:35, 13:42, 14:44, 14:45, 15:16, 15:59, 16:23, 19:37, 19:41 and 22:23 UTC). They are in Chinese and stay in the project thread; this record gives their content in English. Where the messages differ, the later one counts, and the ten decisions of 15:16 UTC win over everything before them; the answers of 15:59 UTC change OD-125 and OD-127, the messages of 19:37 and 19:41 UTC change how files and mail reach the platform (OD-132 to OD-134), and the message of 22:23 UTC agrees to the proposals of section 5, points 9 to 14 (OD-136). This record holds the result.

- **Numbers.** OD-117 to OD-136 are reserved here. They are entered in the Owner Directive Register (TFAI-ODR-001) after pull request #64 is merged. The next free number is OD-137.
- **Earlier decisions keep their wording.** Section 3 gives their new state. It takes effect with the version that carries it. Until then every earlier decision stays in force for the product as it is.
- **Pull request #98 is not affected.** It is merged as it was approved.
- **Order of work.** OD-135 says what comes before this version.
- **Kept outside the repository:** the points on price, customers and sales, some administrative points, and the full functional design.

## 2. Requirements and decisions

"Decided" is the Owner's word. "Proposed" is the builder's or coordinator's suggestion that the Owner has not answered.

| No. | Subject | Decided |
|---|---|---|
| OD-117 | Who keeps the books | Each company chooses one of two ways. **TaxFinanceAI**: entries are made on the bookkeeping page. **Wave**: the bookkeeping page is read-only and shows what was read from the Wave reports. Every report Wave can export is taken in, as PDF or CSV, including Account Transactions, so that each entry can be seen |
| OD-118 | Bookkeeping page in plain words | The page is designed anew. It uses everyday words and never "debit" or "credit" |
| OD-119 | Bank accounts | A bank account is created only by uploading its statement, and the statement is required. The bookkeeping page uses the same account and cannot create another. What is not on a statement, such as a cash payment, is entered by hand |
| OD-120 | Accounts | The list is ready at the start: assets, liabilities, equity, income, expenses. Kinds of income and expense are accounts too. Each account has its CRA GIFI code. The five groups are fixed; a user adds accounts below them. Cash and the shareholder account may be created and filled by hand. A company cost paid privately is recorded as owed by the company to the shareholder |
| OD-121 | Scope | All functions of Wave, free and paid, except those that move money: no bank connection, no collection of payments, no payment of wages into accounts, no automatic remittance to the CRA. The system calculates the payroll and drafts the T4; the business owner pays. Wave's bookkeeping service is replaced by bookkeeping with AI and the review of the CPA. Corporations only, no personal tax returns. A CSV file alone serves only to bring in lists of customers and products. Photos of receipts taken with a phone are read too. In an own installation they come in through Google Drive, without a photo button; on the platform they are uploaded on the website (OD-132, 19:37 UTC). Several currencies stay. Estimates (quotes) come later (15:59 UTC). Two functions that move no money are left out: a web link to an invoice, and connections to other programs (19:37 UTC) |
| OD-122 | Amounts read by AI | They are booked without a confirmation, and only what does not agree stops and waits for a person (confirmed at 15:59 UTC). Every line can be changed. After a change the line must still agree with the invoice and the statement; otherwise the change is not accepted. The bank statement decides: the system checks that the opening balance plus every line equals the closing balance, and then nobody checks again. An invoice is booked as printed; a fee or exchange difference gets a line of its own. Told to the Owner without objection: what is not yet matched to the bank is marked "not yet checked", and a change keeps the earlier figure, who and when |
| OD-123 | Who calls the AI | On the platform the system itself calls an AI model to read receipts and to propose accounts. An own installation keeps using the owner's Claude. AI functions are for the business owner and the CPA, not for a CPA's client. A CPA may enter an own API key |
| OD-124 | Change from Wave | On the first day of a new fiscal year, never during a year. Wave's Trial Balance of that day gives the opening balances |
| OD-125 | Customer invoices and the basis of the books | The books are kept on the accrual basis: an issued invoice is income and a receivable. The payment is a separate record: when the money arrives, the user presses "payment received" on the invoice and chooses account and date; the system matches it with the statement. Without that, it stays a receivable. Reading of the 15:59 UTC message: accrual is the standard for all reports, and the report by payment of 15:16 UTC stays as a second one |
| OD-126 | Roles and rights | Four roles: platform operator, business owner, CPA, client. No staff, no approval levels, no layer for firms; an outside accountant is a CPA whom the business owner added. Two sets of screens: one small page for the operator, who sees no books, and one shared set filtered by role. Adding a person is one screen: name, Google account, CPA or client, no invitation. All CPAs have the same functions, and every change records who made it. Whoever added a person can remove them, and an added CPA may leave; only access ends and no data is deleted. An added CPA cannot reset, archive or delete a company. A CPA's client may issue invoices and take the PDF; the system does not mail it |
| OD-127 | Two ways of running | One program. Own installation: one database per owner. Platform: one shared database, separated by company. The platform is built first. The platform's database backup goes to Google Drive (15:59 UTC; it replaces "the platform's own cloud storage" of 14:44 UTC). Reading: encrypted, in a Drive of the platform operator that holds only backups; together with the database provider's own backup these are two copies in two places |
| OD-128 | Files | **For the platform, the way files come in is replaced by OD-132 and OD-133 (19:37 UTC): a client needs no Drive and shares nothing. The rest of this row was given before that message.** The platform operator handles no client files; its Drive holds only the backups of OD-127. A client shares the Inbox in the client's own Drive with the CPA. Processed files lie in the CPA's Drive by company. A button gives all processed files to the client, in a separate subfolder of the client's Inbox that the intake skips. The Inbox has eleven kinds; contracts and "other" are new. An added CPA sees the data and the files in the owner's Drive. Invoices are read from e-mail only for companies the owner runs; a CPA's client puts them into the Inbox as PDF |
| OD-129 | Mail | **Own installation only since 19:37 UTC; for the platform OD-134 counts.** The CPA and the business owner have the same mail functions, each from the Google account they sign in with. Reminder mails are on the Decisions page. For a question a client mails to the CPA, the system finds the answer and the CPA confirms the reply |
| OD-130 | Languages | Three buttons: English, Simplified Chinese (中文), Traditional Chinese (繁體) |
| OD-131 | Review, tax and follow-up | The CPA reviews first, then the books are closed. Drafts of government returns, never filed by the system. A year-end tax pack. Automatic requests for missing documents. One overview page of all companies for the CPA. Tax planning (salary or dividend) comes last |
| OD-132 | Inbox on the website (platform) | A client never touches Google Drive and uploads on the website, from a phone also as a photo. The CPA may upload for a client. First the year is chosen, then one of eleven buttons, one for each kind; several files can be uploaded at once. The Inbox shows the files by kind. Year and kind chosen at upload are only a start: before a file moves to Processed, the AI opens it and checks it, and what does not agree stays in the Inbox, marked, until a person decides (19:41 UTC). Reading: the year is the company's fiscal year, as today |
| OD-133 | Way of a file into the CPA's Drive, index and duplicates (platform) | The browser sends the file straight to the CPA's Drive, not through Cloudflare. The server only asks Google for a one-time address (resumable upload) and uses only the permission `drive.file`. Files put into the Drive by hand are not visible with that permission, so the CPA uploads on the website too. An index holds one entry per file: year, kind, original name, time of upload, state, and a fingerprint calculated from the content. The same file is recognized as a duplicate even under a new name, and the user is told. The duplicate check and the intake record that exist are used again where they fit. Reading: a business owner without a CPA uploads into their own Drive in the same way |
| OD-134 | Mail (platform) | No Gmail is read; invoices are saved as PDF and uploaded. A client asks a question on the website, the AI drafts the answer, and the client sees it only after the CPA has approved it. A letter to a client is prepared by the program; one click opens the CPA's own Gmail with recipient, subject and text filled in, and the CPA adds attachments and sends it |
| OD-135 | Order of work | 1. Pull request #98 is finished; merge and go-live stay with the Owner. 2. That version is checked with the company data of last year, whose return is already filed. All of it is read in and compared with the filed return; nothing is filed again. 3. The Owner goes through the whole system and lists the problems. They are added to the requirements recorded here, and only then does this version start. 4. The tax filing of 2027 uses the system only after the complete version is finished (16:23 UTC) |
| OD-136 | Six points of the platform (22:23 UTC: the Owner agrees to points 9 to 14 of section 5) | a. A client gets the processed files as a download on the website, after the CPA has pressed the button. b. Files may pass through the platform's server when the AI reads them or a client downloads them, but they are never stored there. c. Year and kind of a file may be changed as long as it is in the Inbox; the change is recorded. d. The platform sends no automatic e-mail: there is a to-do on the page and a notice on the phone, and a letter is prepared that the CPA or business owner sends. e. The upload test may use a Google account and a free Google project that serve only for it, with invented files. f. The CPA no longer accepts every single file; only what the AI check does not pass waits for a person. The CPA still reviews each month before the books are closed (OD-131) |

An own installation, by a business owner or a CPA, keeps reading the whole Drive and the mailbox as today (19:37 UTC).

**Where the fingerprint is checked (OD-133, builder's design).** The file does not pass the server on its way in. So the browser calculates the fingerprint (SHA-256) before sending, which gives an early notice and is only a hint. Right after the upload, the server reads Google's own value and compares it with the announced one. When the AI opens the file, the server calculates it again from the content; this value decides, and the database allows it once per company. A new photo of the same paper has another fingerprint and is found by the existing comparison of supplier, number, date and amount. Files of other companies are never compared or mentioned.

In the Wave reports of the product, a click on an amount opens its invoice or statement (13:35 UTC, part of OD-121).

## 3. Effect on earlier decisions

| Earlier decision | New state with the next version |
|---|---|
| OD-005, OD-014, OD-027, OD-058; product rule 2 | Apply only to companies that use Wave (OD-117). "Never pays, never files" stays for all |
| TFAI-DEC-R1B-002 and `CLAUDE.md`, "never posts" | Applies to an outside ledger. The product posts to its own ledger (OD-117) |
| AR-007, AR-013 | Apply only to companies that use Wave. Otherwise the product creates and numbers invoices (OD-125) |
| OD-003, OD-013, OD-070, OD-116, SET-012; product rule 1 | Replaced by the four roles (OD-126). No staff accounts and no approval levels: stays |
| TFAI-DEC-R1C-001, what a client may change | Bookkeeping and invoices are added (OD-117, OD-126); on the platform also upload and questions (OD-132, OD-134) |
| OD-116 and TFAI-DEC-R1C-001, the CPA accepts each file before it is processed | Replaced for the platform: the AI checks each file, and only what does not agree waits for a person (OD-132, OD-136 f) |
| OD-024, OD-036 | Own installation: same mail functions for CPA and business owner (OD-129). Platform: no mailbox is read (OD-134) |
| OD-030, OD-055, OD-056 | Stay for own installations. The platform backs up to the operator's Google Drive (OD-127) |
| OD-037 | Extended by the two ways of running (OD-127) |
| H-2, Drive custody | Stays for own installations. Platform: the files still lie in the Drive of the CPA or business owner, but they come in by upload on the website with `drive.file` (OD-132, OD-133) |
| OD-042 | Stays for own installations. For the platform the effect is kept outside the repository; every new cost still needs the Owner's explicit authorization |
| OD-043, OD-059; product rules 3 and 8, confirmation of amounts read by AI | Replaced by OD-122, confirmed by the Owner at 15:59 UTC. The balance check of every statement stays, and amounts are still calculated by the database |
| OD-053 | AI for business owners and CPAs only; an own API key is possible (OD-123) |
| OD-064 | Stays; comes last (OD-131) |
| OD-068 | Confirmed: an added CPA has no right to reset, archive or delete (OD-126) |
| OD-072, OD-077; product rule 7 | Three buttons instead of two (OD-130). One language at a time: stays |
| OD-073 to OD-075, currency part | Stay (OD-121, OD-122) |
| OD-079 | Eleven kinds instead of nine (OD-128); on the platform one button for each (OD-132) |
| OD-109 | Stays and is confirmed by OD-122 |
| OD-110, no AI model in the web app | Replaced by OD-123 for the platform only |
| OD-111 | Still open, belongs to the next version. The part built with OD-116 stays |
| OD-112 | Proposed: replaced by the Inbox on the website (OD-132) |
| OD-115, one reconciliation with e-mail | Still open, belongs to the next version. On the platform there is no mailbox to compare (OD-134) |
| Within this record: OD-121, OD-126, OD-128, OD-129, OD-131 | OD-121: phone photos and two functions left out. OD-126: the platform mails no invoice for anyone; owner and CPA send a prepared letter. OD-128 and OD-129: replaced for the platform; the button of OD-128 releases the processed files as a download (OD-136 a). OD-131: on the platform a request for a missing document is a to-do on the page and a notice on the phone, not an e-mail (OD-136 d) |
| Scope guard and the list of outside addresses the Worker may call | To be extended by Google's address for Drive when this version is built, not before |

## 4. Facts from official sources

Read on 2026-12-25.

1. **GST/HST goes by invoice.** Line 103 includes the tax "on both paid and unpaid invoices", and a payment is usually considered due on the date of the invoice ([CRA, instructions for the return](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/calculate-prepare-report/instructions-preparing-return.html)). This agrees with the accrual basis of OD-125, and the product shows the tax owed on unpaid invoices.
2. **Input tax credits need certain information** on the receipt, more from $100 and from $500 ([CRA](https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/calculate-prepare-report/input-tax-credit.html)).
3. **Changes to electronic records** are kept with person, date, earlier details, current details and reason ([CRA, Memorandum 15-2](https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/15-2/electronic-records.html)). OD-122 names all but the reason; the builder proposes to add it.
4. **Google, permission `drive.file`.** It is non-sensitive and covers files the app created and files the user picks for it; the full Drive permission is restricted and needs a security assessment when the data is stored on or passes through a server ([scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth), 2026-09-03). An app with only non-sensitive permissions need not go through the review; name and logo need a brand check ([help](https://support.google.com/cloud/answer/9110914)).
5. **Google, limits.** The limit of 100 users counts people who grant sensitive or restricted permissions that Google has not approved ([audience](https://support.google.com/cloud/answer/15549945)). In test status every permission except name, e-mail and profile ends after 7 days ([sign-in](https://developers.google.com/identity/protocols/oauth2), 2026-11-19).
6. **Google, upload.** The server starts a resumable upload and gets an address for one file, which ends after one week ([uploads](https://developers.google.com/workspace/drive/api/guides/manage-uploads), 2026-09-03). Drive gives the SHA-256 of a stored file, "if available" ([file fields](https://developers.google.com/workspace/drive/api/reference/rest/v3/files)).

**Conclusions, not Google's words.** With `drive.file` alone, the 100-user limit and the security assessment do not apply to the platform, if it has a Google project of its own that is set to "In production". The way by a helper script per CPA, proposed in revision 0.2, and its trial with a second account are no longer needed for the platform; the script stays for own installations. In exchange, the platform's server holds one encrypted, long-lived permission per CPA for the files that came in through the website.

**Not proven.** Google's pages for Drive do not say whether a browser on another website may send the file itself (CORS). It has not been tried with a real upload. One developer reports that Google allows the website only if its address was named when the upload was started ([report](https://github.com/High-Performance-Structures/compass/pull/929)); this is not Google's word. A small test comes before anything is built on it. It uses a second Google account that the Owner has named, a separate free Google project, one test page and invented files (OD-136 e). If the browser may not send the file, the remaining way leads through the platform's server without storing the file, which changes OD-133 and needs the Owner's decision.

## 5. Open for the Owner

Points 1, 2, 8 and 9 to 14 are answered; the others keep their numbers. Open are points 3, 4, 5 and 7, and in point 6 the first part.

| No. | Point | Proposed |
|---|---|---|
| 1 | Estimates (quotes) in this version or later | Answered at 15:59 UTC: later (OD-121) |
| 2 | How files and mail reach the platform | Answered at 19:37 UTC: upload on the website, no mailbox (OD-132 to OD-134), after the upload test |
| 3 | A client changes CPA, or a CPA leaves | The client can first download all processed files, then access ends |
| 4 | Closing after the review (OD-131) beside the year lock of pull request #98 | Keep both: the first can be reopened with a reason |
| 5 | OD-111 and the reconciliation of OD-115 in this version; OD-112 replaced | Yes |
| 6 | Start of building and its first part | The time is answered at 16:23 UTC (OD-135). First part: rights and the ledger |
| 7 | New running costs of the platform | Decide with measured figures before the platform part |
| 8 | Two Wave functions that move no money left out for now: a web link to an invoice, connections to other programs | Answered at 19:37 UTC: yes (OD-121) |
| 9 | How a client gets the processed files without a Drive of their own | Answered at 22:23 UTC: as a download on the website, after the CPA has pressed the button (OD-136 a) |
| 10 | Files pass through the platform's server when the AI reads them or a client downloads them | Answered at 22:23 UTC: yes, but they are never stored there (OD-136 b) |
| 11 | A file in the wrong kind may be moved to another kind | Answered at 22:23 UTC: yes, year and kind, as long as it is in the Inbox; the change is recorded (OD-136 c) |
| 12 | What replaces automatic e-mails on the platform, for reminders and invoices | Answered at 22:23 UTC: a notice on the page and phone; a letter is prepared, and the CPA or owner sends it (OD-136 d) |
| 13 | A Google account and a free Google project for the upload test | Answered at 22:23 UTC: yes, only for the test (OD-136 e) |
| 14 | Whether the CPA still accepts every single file, as in pull request #98 | Answered at 22:23 UTC: no; only what the AI check does not pass waits for a person. The CPA still reviews before the books are closed (OD-136 f) |

## 6. Change log

| Revision | Date | Change |
|---|---|---|
| 0.1 | 2026-12-25 | First issue: OD-117 to OD-131, effect on earlier decisions, open points |
| 0.2 | 2026-12-25 | Answers of 15:59 UTC: platform backup to Google Drive (OD-127), accrual as the basis (OD-125), automatic booking confirmed (OD-122), estimates later (OD-121) |
| 0.3 | 2026-12-25 | Messages of 16:23, 19:37 and 19:41 UTC: Inbox on the website, way of a file, mail of the platform and order of work (OD-132 to OD-135); two functions left out (OD-121); points 2 and 8 answered, points 9 to 14 new; facts about Google's permission and upload |
| 0.4 | 2026-12-25 | Message of 22:23 UTC: points 9 to 14 agreed (OD-136); pull request #98 merged; the upload test uses a second account of the Owner |
