# Version for two kinds of users: design and build note

| Field | Value |
|---|---|
| Document | TFAI-FD-R1C-001 |
| Requirement | OD-116 |
| Authority | [TFAI-DEC-R1C-001](../../governance/decisions/TFAI-DEC-R1C-001.md) (Owner order, 2026-12-25 UTC). Terms of D-13: synthetic data only; merge and deployment need a separate Owner authorization |
| Branch | `feat/two-role-clients`, from main `d27d071` (schema head 61) |
| Schema | tenancy 0015 and banking 0048, schema head 62; 17 new tables, 23 new tools |
| Status | Implemented, Builder-tested. Not independently verified. Not deployed |

## 1. The two users

| | Owner (CPA) | Client |
|---|---|---|
| Number | One | One for each company |
| Sign-in | The Google account linked to the installation | The one Gmail address the Owner entered for the company |
| Companies | All, chosen at the top left | The own one |
| AI connection | Yes | Refused |
| Screens | All | The same; what is for the CPA is grey, with the reason |
| Can change | Everything as before | Files in the own Drive Inbox (outside the product), the answer to a to-do, the two areas of the home office (the CPA confirms them) |

**Two locks.** The web page greys a control for the client, and the server refuses the request (`worker/src/role_view.js`). Independently, the database gives each tool one of three rights for clients (`tfai_tool.client_use`: NO, READ, WRITE); a tool that nobody opened by name is closed (`E-AUTH-ROLE`). The four tools with WRITE are `inbox_recheck`, `todo_answer`, `office_area_set` and `device_set`. The gate itself is one small file, `banking/sql/two_role_call.sql`, with its reverse beside it: it is the only SQL of this version that writes a call setting, its fingerprint is in `REVIEWED_SQL_BOUNDARY` (`tests/test_static_inventory.py`), and the independent review should read it first. The MCP entry and the sign-in of an AI host refuse every client (`E-CLIENT-NO-AI`). Row security keeps a client inside the one company, as for every user.

**The client table** (page Companies and clients, `client_set`): code, name of the company, Gmail address, language of the reminders, hours used this month and limit, open or closed. The code is the short name in the settings of the company (F-012). It is entered here only for a company without settings; the first settings take it over, and later changes are made there (`E-CLIENT-CODE-SETTINGS`). It names the company in the selector at the top left, in the standard file names and in the name of the log document. The selector lists every company and leads to "Add a company". An address belongs to one company and cannot be the Owner's. Closing a client ends the sessions, takes back the shared folder and keeps every record. While a client is closed, and after the address was changed to another person, nothing is placed in an Inbox that lies in the client's own Drive: no report and no invoice from an e-mail. It goes on when the client is opened again, or when the CPA enters the link of the Inbox of the present client, also if it is the same folder. A code that is still the accepted code of one company is refused for another one.

## 2. The use of a client and its limit

The measure is **time**: a quarter of an hour counts when the client did at least one thing in it. The limit is a number of hours from 0 to 744, or none. At the limit the quarter that has begun can be finished; after it every page and every sign-in is refused (`E-CLIENT-LIMIT`) until the Owner raises the limit or the month ends in Toronto. Sign-ins and requests are counted as well and shown beside the hours.

## 3. Files: Inbox, Processed, Ledger Reports

```
client's Inbox (shared with the CPA)      Owner's Drive
2026/21-Banking/file.pdf  --accept-->  one button "Process the accepted files"
                          --correct-->  note + to-do      |
                          --reject-->   note + to-do      |
                                                          v
                                       standard name, read into the database,
                                       copy in 30-Processed/2026 (client: read-only)
```

1. **Inbox**: every folder of the shared Inbox by year, also an empty one, and every file with its state: waiting, accepted, correction requested, rejected. The file opens in Google Drive. Each file has the three choices accept, request a correction and reject, with a note; the last two need the note and make a to-do. All waiting files of the view can be accepted at once; this means the files that the page showed, as they were then. Opening the page asks the agent to look for new files, at most once in 15 minutes. The page holds no check of the content of a category. New invoices and timesheets have the same choices on the pages Invoices and Payroll.
2. **Nothing is processed before it is accepted.** The agent lists new files and stops there. The one button processes what was accepted.
3. **The system never changes a file of the client.** The client replaces a file and asks for a new review; the CPA looks at it again. A file that changes after it was accepted waits again.
4. **30-Processed** mirrors the Inbox by year and folder, is the reviewed material and the base of every report. The page Confirmation lists what was accepted, by year. Pay slips (`Payroll`) and the record of the confirmed office areas (`Office`) are written there too. The agent shares the Processed folder of a company with its client, read-only.
5. **Ledger Reports** (new page): the exports of the ledger as imported, read-only, with "Accept" and "To be corrected". A report to be corrected is made again in the ledger and comes through the Inbox; until then the reports of its year are not made. The product never writes to the ledger.
6. Reports for the client go to `99-From-CPA` in the client's Inbox. The intake does not read this folder.
7. **Invoices that arrive by e-mail** (Owner, 10:32 UTC; brings the invoice part of FU-10 forward, OD-024, AD-04). Before the agent reads the Inbox of a company it reads the Gmail account of the Owner, and there only the messages with the label `@Corp/Invoice/<company code>`, for example `@Corp/Invoice/F012`. The Owner puts the label on by hand or with a filter of Gmail. Rules:
   - The permission is read-only (`gmail.readonly`); nothing in the mailbox is changed, and no message without the label is opened. Gmail has no narrower permission that gives attachments ([Google](https://developers.google.com/workspace/gmail/api/auth/scopes)), so the limit to the label is a rule of the agent, checked when it lists and again when it opens a message.
   - Each attachment of an accepted type up to 20 MB is saved unchanged as a file in the folder for expense invoices of the Inbox, in the year in which the message was received, with the day and the sender in front of its name. A message without an attachment is saved as a PDF, also when a large picture stands in its text; that picture is saved beside it. Small pictures inside the text, invitations and signatures are left out.
   - The files wait for the CPA like every other file; nothing is accepted by itself. The Inbox shows the message each file is from.
   - A message is saved once, also when its file is removed later. A message that cannot be read is tried three times and then listed on the page, like an attachment whose type or size is not accepted.
   - A fault of the mailbox is shown on the page and in the daily log. It does not keep the Inbox from being read.

## 4. To-dos and reminders

A to-do comes from a rejected file, a rejected or replaced invoice, or the CPA. The client answers done, rejected (with a note) or postponed to a day, with a note; the CPA closes it or sends it back, on the page Decisions. A postponed to-do stays open, and the reminder comes again on its day.

- **E-mail**: the agent sends one message for all new to-dos of a company, about ten minutes after the first one, through Google Apps Script from the account it runs in, which is the Owner's sign-in account. It checks that account before each message and stops at the daily quota of Google. The message holds the name of the company, the number of to-dos and the address of the web app; no document, amount or reason.
- **Notification**: the Worker sends a push message without content; the device shows one fixed sentence. Each user turns it on for each device. The key pair is the Worker secret `PUSH_KEY`; without it the page says that notifications are not set up.
- **Installation**: from the browser, on the page "App and notifications", with the steps for iPhone and iPad, Android, and computer. iPhone and iPad need iOS or iPadOS 16.4 and the icon on the Home Screen for notifications. The icon is an original drawing in the style of the web app with the name TaxFinanceAI (`tools/build_app_icons.mjs`).

## 5. Checks of a whole fiscal year

Each check stands on the page of its category, runs for one fiscal year, lists only what does not agree and is kept with its date and time (`tfai_year_check`). It changes nothing.

| Button | Page | Compares | Existed | New |
|---|---|---|---|---|
| Check the invoices | Invoices | Every invoice against bank lines, card lines and the ledger | Invoice reconciliation (WP-13) | One run for both sides, only differences, history |
| Check the ledger reports | Ledger Reports | The ledger export against every statement, month by month, and against the invoices | Bank reconciliation (WP-05), ledger comparison (WP-06) | One run for all accounts and months of the year |
| Check the payroll | Payroll | Every pay, worked out again from the accepted timesheets | Payroll calculation (WP-14) | The comparison itself |
| Check the CRA notices | Working papers | Notices and filed returns against the figures here, for corporation tax by line and for GST/HST by return; names year, form and line; a line that is not calculated here, or not recorded from the return, is named under "Not compared" and not counted | Register of filed and assessed lines, tax comparison (WP-15, WP-16) | Order to the AI of the CPA to read new letters; the comparison in one button |

The web app connects no AI model (OD-110). Letters and pictures are read by the AI of the CPA through the task that the button makes; the comparison is made by the database.

**Generation**, page Working papers, two buttons: company reports (not for the tax return), and tax forms with their papers (T2 draft). Each is for one fiscal year; T4, T4A and T5 follow the calendar year. An unchanged report is not written again; an earlier version stays in 90-Archive.

## 6. Other pages

| Page | Change |
|---|---|
| Company settings | New layout, short titles with a line of explanation, an error at the field as it is typed; saving makes a new version |
| Invoices | All or one fiscal year; accept, request a correction, reject (does not count), with a note; an invoice whose file was accepted counts as accepted; the new invoice files of the Inbox stand on the same page |
| Office and vehicle | The client enters two areas for a fiscal year, the share is worked out; they count only after the CPA confirmed or corrected them; a rejection with a note gives a to-do; the vehicle summary by calendar-year part comes from the trip log; 407 ETR and parking from invoices and e-mail files |
| GST/HST | Made from the records; read-only for the client |
| Payroll | The CPA enters the employees; the timesheets of the Inbox are accepted, sent back or rejected here; the pay slip is made from an accepted one |
| Calendar | Each entry done or not done, with a note |
| Reset, archive, delete | As before; the Owner only; deletion needs the company code |
| Status | No separate test company; it is a company in the selector |
| Home | Greeting and pictures as before; the CPA chooses the AI host, Claude or ChatGPT, kept in this browser, and every text for the AI leads to it; the foot names Tambition Technologies, Markham, Ontario, Canada and the contact address |
| Daily log | One log for each company; every decision with its user and time is written by the system |
| Language | The Chinese button reads "中文" |

### The lock of a year

Page Working papers, under the check of the letters of the CRA (`year_lock_set`, `year_lock_list`; an AI host can only propose it).

1. **When.** The T2 return of the year is recorded as filed, its notice of assessment is recorded, and the check of the CRA letters ran after that. If the check shows differences, or lines that could not be compared, a note says why the year can be locked.
2. **What it does.** The database refuses a new or changed record whose day lies in the locked year (`E-YEAR-LOCKED`): invoices, statements, ledger reports and snapshots, manual records, trip logs, GST/HST returns, CPA adjustments, cost settings, office areas, pay periods, pay and timesheets, register entries, classifications of bank lines, invoice marks, answers about an invoice, and final pay lines. A new reading cannot take the place of one whose record lies in the year. The stored check of the invoices, which the reports read, keeps its figures. A ledger report, a trip log or a statement counts with every day it covers: one that reaches into the locked year is refused, and a report that starts after it is accepted. A loan or an investment goes on: a new balance, value, rate or sale of the open year is recorded, and the reports of the locked year keep the version of the day of the lock (`tfai_register_at`). Files can still be accepted in the Inbox; reading them into a locked year is refused.
3. **What stays open.** What comes back from the CRA: an assessment or reassessment, and payments, refunds and balances of GST/HST, also their correction. An instalment is not among them: it is a line of the return. A filed return of the year cannot be taken back.
4. **Unlock.** Only the Owner, with a reason. Lock, unlock and reason are kept in the history and in the daily log.
5. **Limit.** A record that is being saved in the same moment as the lock can still get in. It is visible in the records of the year with its time.

## 7. Acceptance criteria

| No. | Criterion | Expected | Negative | Evidence |
|---|---|---|---|---|
| AC-01 | A client signs in with the address in the table | Only the own company | An unknown or closed address does not come in; records stay | `tests/test_r1c_clients.py` |
| AC-02 | Every tool called by a client | Only tools opened by name answer | `E-AUTH-ROLE` for the rest, also when the first lock is open | same |
| AC-03 | An AI host connected by a client | Refused | No token is made | same |
| AC-04 | Limit of hours reached | Pages and sign-in refused; open again after a raise or at the new month | The count of one company does not touch another | same |
| AC-05 | A new file in the Inbox | Listed, not copied; copied after acceptance | A file changed after acceptance waits again | same; `worker/test/intake.test.mjs`, `k4_desk.test.mjs` |
| AC-06 | A rejection or a request for a correction without a note | Refused at the field | No to-do is made | same |
| AC-07 | A to-do answered by the client | Stays open until the CPA closes it | The client cannot close it | same |
| AC-08 | Several to-dos in ten minutes | One e-mail | A wrong sender account sends nothing | same; `k4_desk.test.mjs` |
| AC-09 | Each check of a year | Only differences, kept with its date | A client cannot run it; no record changes | same |
| AC-10 | Two generation buttons | Each writes its own part | Neither starts the other | same |
| AC-11 | Every page for both users in both languages | Opens; no English sentence on a Chinese page | Controls of the CPA are disabled for the client | `tests/test_r1c_web.py`, `worker/test/clients.test.mjs` |
| AC-12 | A device with notifications on | One message for each piece of news | An address outside the list of push services is refused | `tests/test_r1c_clients.py`, `worker/test/push.test.mjs` |
| AC-13 | A year without a filed return, a notice or its review | The lock is refused and says what is missing | A record of a locked year is refused; an unlock without a reason is refused | `tests/test_r1c_clients.py` |
| AC-14 | Areas entered by the client | Wait for the CPA; after confirmation the share and the record in 30-Processed | Rejected areas do not count and give a to-do | same; `clients.test.mjs` |
| AC-15 | A to-do is postponed | Stays open with its day; reminded on it | A day in the past is refused | same |
| AC-16 | A folder of the Inbox without a file | Shown with 0 files | — | `k4_desk.test.mjs`, `clients.test.mjs` |
| AC-17 | The CPA chooses the AI on Home | Shown there; the links lead to it only | A client sees no AI | `clients.test.mjs` |
| AC-18 | A text with a complete UUID or SHA-256 | Accepted, whatever digits stand in it | A social insurance number beside it is still refused | `tests/test_wp12_log.py` |
| AC-19 | An e-mail with the label of a company | Each attachment is one waiting file of that company's Inbox; without an attachment a PDF; once, also after a lost answer | A message without the label, or with the label of another company, is not opened; another Google account reads nothing | `k4_desk.test.mjs`, `tests/test_r1c_clients.py` |
| AC-20 | An e-mail that cannot be read, or an attachment that is not accepted | Listed on the page Inbox with what is missing | The rest of the mailbox and the Inbox are read all the same | same; `clients.test.mjs` |
| AC-21 | An invoice is rejected after the check of its year | The stored check is made again at once; the next report does not hold it | Accepted again, it comes back | `tests/test_wp13_invoices.py` |
| AC-22 | A locked year | Marks, answers, a new reading that moves an invoice, and the withdrawal of a filed GST/HST return are refused | A payment recorded twice can be corrected | same; `tests/test_wp18_gst.py`, `test_wp14_payroll.py` |
| AC-23 | A bank or card account without any statement | Named under "Not compared" in the check of the ledger | The result does not say that all agrees | `tests/test_wp13_invoices.py` |
| AC-24 | A client is closed or gets another address while the answer of Drive was lost | The share of 30-Processed is found by the address and taken back, tried again until done | The share of another person stays | `tests/test_r1c_clients.py`, `k4_desk.test.mjs` |
| AC-25 | A client is closed, or the address becomes that of another person | No report and no e-mail invoice is placed in the Inbox that the earlier person shares; the card of the client says so | After the link of the Inbox is entered again, or the client is opened again, both go on | `tests/test_r1c_clients.py`, `clients.test.mjs` |
| AC-26 | A client asks for the state of the Inbox | The names of other folders that the set-up offers to the CPA are not in the answer | The CPA sees them | `tests/test_r1c_clients.py` |
| AC-27 | A code that another company still uses | Refused (`E-CLIENT-CODE-TAKEN`) | Two companies with one code have no mail label: no mailbox is read for them | same |
| AC-28 | A ledger export or a trip log that covers days of a locked year | Refused; the figures of the locked year stay | A report that starts after the locked year is accepted | `tests/test_wp13_invoices.py` |
| AC-29 | A loan of a locked year gets a new balance of the open year | Recorded; the locked year keeps its balance | A balance or a start day inside the locked year is refused | same |
| AC-30 | A filed line that is not calculated here | Named under "Not compared", not counted as compared | The year is locked only with a note | `tests/test_wp16_cpa.py`, `test_r1c_clients.py` |
| AC-31 | "Accept every file waiting here" while a new file arrives | Only the files that the page showed are accepted, in the state shown | The new one waits | `tests/test_r1c_clients.py`, `clients.test.mjs` |
| AC-32 | A receipt in the text of an e-mail with a large picture in the text | The text is saved as a PDF, the picture beside it | Small pictures are left out | `k4_desk.test.mjs` |

## 8. Go-live steps (only with the Owner's separate consent)

1. Production runs `d27d071`, schema head 61 (deployed 2026-12-25 UTC). The upgrade is tenancy 0015 and banking 0048, then the Worker.
2. Make the key pair for notifications and store it as the Worker secret `PUSH_KEY`.
3. Paste the changed agent files `agent/k4/intake.js`, `agent/k4/desk.js` and `agent/k4/appsscript.json` in Apps Script, set the new release digest, and authorize the two added permissions: to send e-mail (`script.send_mail`) and to read the mailbox (`gmail.readonly`, with the Gmail service of the manifest). Google shows a warning that the app is not verified, because the script is the Owner's own.
4. Publishing status of the Google sign-in (P7). In the status Testing only listed test users can sign in, at most 100 ([Google](https://support.google.com/cloud/answer/15549945)). Either list each client as a test user or change the status to In production.
5. In Gmail, make the label `@Corp/Invoice/<company code>` for each company whose invoices arrive by e-mail, and if wanted a filter that puts it on.
6. Open the contact mailbox named in the foot of the page before the web app is shown to clients.
7. Try installation and notification on one real iPhone and one real Samsung phone.
8. Each client shares the Inbox folder with the Owner's account with the right to edit, so that reports can be placed in `99-From-CPA`.
9. No test of the backup before the formal go-live (Owner, 2026-12-25).

Rollback: migration 0048 reverses while no client, to-do, decision or saved e-mail exists. Afterwards the way back is the retained database branch, as for every update.

## 9. Known limits

1. Only the mailbox of the Owner is read, not the mailbox of a client. The reading was tested against a stand-in of the Gmail service, not against Google. A link to an invoice inside an e-mail is not followed.
2. A difference of a check does not become a to-do by itself (P9); the page offers the form beside it.
3. The two versions of a tax form stay as files; no page shows them side by side (P10).
4. A processed file that is changed in place is not read again; the client puts a new file. A native Google file can get a new version without a change of content and then waits again.
5. When a company is deleted while its client is open, the read-only share of 30-Processed remains; close the client first.
6. A company whose code changes starts a new log document.
7. There is no page without a connection: the installed web app needs the network.
8. Notifications leave at once when something happens in the product, otherwise with the daily run at 10:00 UTC.
9. The CPA package (ZIP) is not copied to the client.
10. An e-mail that carries the labels of two companies is saved in both Inboxes, and the reply of the Owner in a labelled conversation is read as a message too. Put the label of one company only.
11. The answer behind the client's list of open work also carries the texts of the AI tasks of the client's own company; the page does not show them.
12. The register of assets, prepaid amounts and shareholders keeps one version: a change that touches a figure of an item from a locked year (cost, class, months of use) needs the year to be unlocked. Notes, places, serial numbers and shares can be changed.
13. A ledger export that runs over a locked and an open year is refused as a whole; export the open days only.
