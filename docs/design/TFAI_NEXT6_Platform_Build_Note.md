# Next version, step 6: the platform edition — build note

| Field | Value |
|---|---|
| Document | TFAI-FD-NEXT-006 |
| Requirement | TFAI-NVR-002 revision 0.14 (OD-168 to OD-183); the requirements R-… and the criteria (numbers such as 7.5) are those of the private design, revision 10 of 2026-12-28. This note gives their content in its own words |
| Authority | [TFAI-DEC-NEXT-006](../../governance/decisions/TFAI-DEC-NEXT-006.md) (Owner orders of 2026-12-28). Invented data only; merge, go-live, registration by others and the platform's own AI each need a separate Owner authorization |
| Branch | `feat/next-step6-platform`, on `main` with correction 2 of go-live 1 |
| Schema | banking 0067, schema head 81 (0066 is correction 2, head 80); 28 new tables, 34 new tools (320 in all) |
| Status | Implemented. Which tests ran, on which commit and with which result stands in the pull request. The result of the independent review stands there too. Not deployed |

## 1. What this step builds

| Part | SQL files (all in banking 0067) | Worker | Page |
|---|---|---|---|
| Files of the platform, encrypted copies, limits | `store_base.sql`, `store_run.sql`, `store_out.sql` | `store.js`, `upload_view.js`, `seal.js` | Inbox, Processed, Administration |
| People, registration, messages, leaving, change of CPA | `people_base.sql`, `people_run.sql` | `people_view.js`, `signup_view.js`, `message_view.js`, `leave_view.js`, `archive.js` | People, Messages, Leave, Administration |
| AI of the platform and its cost | `ai_base.sql`, `ai_run.sql` | `system_ai.js`, `ai_view.js`, `office_text.js`, `document_part.js` | AI use, Administration |
| Areas, overview, search | `area_run.sql` | `area_view.js`, `overview_view.js`, `search_view.js`, `outline_view.js` | Banking, CRA, Tax slips received, Company reports, Overview |
| One company restored alone | `company_restore.sql` | – (Operator command `tfai_recover`) | – |

`store_reverse.sql` takes everything back, as long as no person has stored anything of its kind (section 11).

Three rules stand behind all of it. The Drive of the platform is reached by the server alone, and no answer names anything of it. A person without a right can read what a page is for, but gets no figure and no function of it, also not in the answer of the server. What costs money is reserved before it is spent.

## 2. Files of the platform

**Where they lie.** The files of every company of a CPA, and of the own companies of everyone but the administrator, lie in one Google Drive of the platform, in one folder per company. The own companies of the administrator go on in their owner's Drive and mailbox. The server uses the permission `drive.file`: it sees only files that this program made. It gives nobody a permission in the account.

**No second set of rules.** The store takes the place of the automation agent in the register of agents, without a secret. So the checks, receipts and papers of an own company hold for these companies too. Filing and renaming are records in the database; no file is moved in the Drive.

**Upload.** The browser announces name, type, size and fingerprint. The database checks the kind, the size (20 MB), the storage left and whether the same bytes are there already. Then the browser sends the bytes straight to Google, to an address that holds for this file only and is never stored or logged. The server asks Google what arrived. Only the announced size and fingerprint, in the folder of this company, counts as received. If browsers cannot use this way, the administrator switches to sending through the server; the checks are the same.

**Opening.** A file has a number of its own (`pf_…`) and is opened at `/app/c/<company>/file/<number>`. The server checks the right at each opening. An unknown number, a file of another company and an ended access get the same answer.

**Copies and checks.** Every ten minutes and at night new files are encrypted (AES-GCM, key only in the server) and written into another Google account. Each month every original is compared with its size and Google's fingerprint. One that is gone or changed is put back from its copy. If there is no copy, the page says "Original not available" with name, date and sender, the records stay, and the same bytes uploaded again take the place back.

**Limits.** The administrator sets a storage limit for all accounts and for single ones. A file that does not fit is refused before anything is sent, with the numbers.

## 3. People

| Person | How they come | What they can do |
|---|---|---|
| CPA | The administrator admits the Google address on one screen, with an AI allowance that is 0 at first | Opens companies, adds one user to each, works as in the CPA area |
| User of a CPA | Added by the CPA with address and hours per month | Uploads, answers, timesheets, office costs, messages; reads every page; downloads what the CPA released; no AI |
| User who registered alone | Signs in with Google and accepts the terms, while registration is open | Everything an owner can do for the own companies, without mailbox and own Drive |

**Registration** is off. An unknown account then gets one page that says so, and nothing about the person is stored. It can be switched on only after terms are published, with a limit per day.

**Ending an access** marks it as ended with its time. Nothing is deleted, and entries keep the name.

**Handing over and changing the CPA** take two people. The new holder accepts, after reading which originals are missing; in the same moment the access of the former one ends. A user can ask for another CPA. The present CPA is told and cannot prevent it.

**Permission for the platform.** The right to administer opens no company. The CPA can let the administrator read one company for an hour, a day or seven days, with a reason. Every write is refused, and each page that was opened is listed for the CPA with its name and time.

**Leaving.** The user of a CPA prepares a download of everything: originals, filed copies, reports, records as tables, and a list of fingerprints. The access ends only after every part was downloaded and a second confirmation. The CPA keeps the records.

**Messages.** A question of a user, an answer of the CPA and a request for a missing paper stand on the page Messages and at Home. An answer drafted by the AI is invisible to the user until the CPA approves it. Missing statements and the papers of confirmed cost lines are asked for by themselves, as often as the CPA sets; a request ends when the paper is there. No e-mail is sent.

## 4. Release of results

Trial balance, letters, papers and tax form drafts of the CPA are named on the page of the user, but figures and files are left out of the answer until the CPA releases them. A release holds for one version. A later version waits for its own release, and the earlier one stays downloadable. Every tax form says "Draft, not filed".

The figures of the GST/HST page and the reconciliation report follow the same rule since the Owner's decision of 2026-12-30: a user of a CPA gets the state of the year and the way to the released reports, no figure, also not through the checks that compare with the CRA and the ledger, and no adjusting entry of the CPA in the day view of the ledger. The dates of the calendar, the own invoices and pays with their checks, and the imported reports of the ledger stay readable. In an own company nothing changes.

## 5. AI of the platform

**Off by default.** Nothing is sent before the administrator has set a model with its price, a monthly amount for the platform, the switch, and an amount for the account. Models and prices are entered by the administrator; the program holds none.

**One step, its own tools.** The database picks the next step of a company (documents, statements, invoices, timesheets, ledger reports, papers, differences) and gives the AI only the tools of this step. It works with the rights of the connected CPA or owner and can confirm, release and delete nothing. Documents are data to it, not orders.

**Money.** Before each call the highest possible cost is reserved in the amount of the account and in the total of the platform, both or none. After the call the real cost replaces it. A call without an answer counts in full and is repeated at most twice; the administrator settles it with the bill. A call counts in the month (UTC) and at the price of its start. At 80% the CPA and the administrator are told. What does not fit waits and goes on in the order of arrival.

**Own key.** A CPA, or a user who registered alone, can enter an own key with a monthly amount. It is encrypted, never shown again, and does not count in the total of the platform. When the service refuses it, the page says so. An own AI assistant can be connected as before, without cost for the platform.

## 6. Pages

The nine findings of the Owner of 2026-12-28 (OD-180):

| No. | Finding | What was made |
|---|---|---|
| 1 | The decision page uses only a narrow part of a wide screen | Question and buttons beside the evidence from 1,100 pixels, one column on a phone |
| 2 | A page in between after the sign-in | Google leads straight to the page that was asked for |
| 3 | A CPA could reach the whole Drive through the link of the Inbox | The link into a Drive is shown only to its owner; everybody else opens files through the website |
| 4 | Where the papers and the return of an earlier CPA go | "Papers of an earlier year" in the CPA area, with the way to the comparison |
| 5 | Where the documents of the company are kept | "Company documents" in the settings, with kind, date, validity and original |
| 6 | Separate areas for the bank and the CRA | Pages Banking and CRA |
| 7 | Income and expense in one list | Sales and payments; Purchases |
| 8 | One place for the reports | Page Company reports, by year, the newest version first |
| 9 | One place for slips received | Page Tax slips received, with boxes, use and original |

Also: "Import the year" has an entry in the menu; the search leads to an area by its name in all three languages, by keyboard with "/" or Ctrl+K; the page "Ledger and reports" is now called "Ledger and comparison"; Traditional Chinese is the third language.

**New address (OD-181).** The address is a value of the configuration. A page of the former address leads to the same page at the new one, while assistants and the agent go on at the former address until they are moved. The steps stand in the runbook, section 3.1.

## 7. Restore

After a full restore every file of the platform is compared before the company is released, and a missing one is brought back from its copy. `tfai_recover restore-company` brings one company back to the state of a backup set. It runs first as a rehearsal, reports what no set holds, and leaves the rows of all other companies unchanged. Only a line feed ends a row of a set, so a stored text with other line ends (U+2028, U+2029, U+0085) is restored as it is.

## 8. Changes of the design

1. In a company of a CPA the files stay in the Drive of the platform when the CPA changes (criterion 4.10 speaks of the Drive of the new CPA; criterion 4.20 and the message of 2026-12-28 are the later rule).
2. The way of the files for a CPA edition (7.21) and its amount for the whole installation (20.17) belong to the later editions (OD-177).
3. OD-183: invoices without any question are accepted together from one list. It was built in correction 2.

## 9. Acceptance criteria

Builder tests, written from the criteria. Google Drive and the AI service are imitated in the tests (`fake_google.mjs`). "People", "store", "AI", "parts" are the files `worker/test/platform_people`, `platform`, `platform_ai`, `platform_parts` (`.test.mjs`); names beginning with `test_` are in `tests/`.

### Rights and people

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 4.4 | Controls of a user are grey with a reason; a direct call is refused | A grey function works | `test_rights`; people: the pages of the CPA are readable and closed |
| 4.5 to 4.7 | An access begins and ends with its times; the person stays in the list | Entries deleted | `test_rights`; people: a user takes all files along |
| 4.8 | Reading with a permission, each page listed, no change, an end | Access without an entry | People: the administrator opens no company; parts: leaving says what goes along |
| 4.9, 4.45, 21.4 | Before the download the confirmation is refused; the archive holds every file and record with fingerprints; nothing is deleted | A file is missing without a word; access after leaving | People: a user takes all files and records along; parts: the archive holds every byte |
| 4.10, 4.20, 4.21 | The missing files are named first; the first CPA loses the access at the acceptance; the same bytes open for the second | A file moved, or an old link that works | People: a user changes to another CPA |
| 4.11 | A suspended account reads and changes nothing | – | `test_rights` |
| 4.16, 4.44 | Only the administrator gets the page; it shows numbers of records and no content | A name or number in another answer | Store: only the administrator finds the page |
| 4.39, 4.40 | Closed: nothing stored. Open: terms, limit per day, allowance 0 | An account without terms | People: an unknown Google account is turned away; a person registers alone |
| 4.41 | The person has a company with the functions of an owner, without Drive and mailbox, and sees no other | A row of somebody else | People: a person registers alone; the functions themselves: tests of steps 3 to 5 |
| 4.42, 4.43 | An unreleased draft has no figure in the answer, GST/HST and the reconciliation included; a release holds for its version | The changed paper before its release | People: a report is written into the storage; `test_platform_areas`: a user gets a result only in the version that was released, an adjusting entry of the CPA does not stand in the day of the ledger; parts: the user of a CPA finds no figure |
| 20.1 | The form of a CPA asks for the AI amount with 0 in it, the form of a user for hours | A user without hours, an AI amount for a user | People: a user changes to another CPA; parts: the cost of the AI |

### Files

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 4.19, 21.19 | "Not found", the same as for a number that does not exist; nothing of the Drive in any answer | A difference that shows the file exists | Store: nobody reaches a file of another company |
| 7.1 to 7.4 | Entries with year, kind and sender in the right company; no file and no address at the server | A mixture of companies | Store: a user uploads a file; the same content sent twice |
| 7.5 to 7.7 | The same bytes are refused with the earlier file; a race stores them once; another company is no matter | A hint about the other company | Store: a wrong type …; the same content sent twice |
| 7.10, 7.11, 21.18 | "Not complete" until sent again; other bytes, more bytes or another folder do not count and are logged | It counts as received | Store: a file that did not arrive completely; more bytes than announced |
| 7.12, 7.13 | A clear message to the user, a notice to the administrator; a lasting permission | A file disappears | Store: a permission that ended |
| 20.20 | Refused before anything is sent, with the numbers; reading goes on; a higher limit lets it in | An upload cut off in the middle | Store: a full account goes on reading |
| 21.3, 21.20 | Encrypted copies in the other account; a deleted file comes back with its fingerprint | A readable copy | Store: an accepted file is copied; an original that is gone |
| 21.7, 21.9 | After a restore each file is asked for; a lost one is named and takes its place back only from the same bytes | Another file in its place | `platform_restore.test.mjs`; store: an original without a copy |
| 21.17 | Every file in the folder of its company; no request to Google touches a permission | A shared folder | Store: every file lies below the folder of its company |

### Pages, messages, overview

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 5.7, 21.5 | Every text has its entry in each language; one language on a page | Simplified characters in a Traditional page | `lang.test.mjs`; people: every page stands in each of the three languages; every page test ends with an error for a text without entry |
| 5.24 | Question beside the evidence from 1,100 pixels, the buttons stay in view, one column at 390 and 360, the name of the product whole, no long line | Scrolling sideways | `test_page_widths`, in a real browser on GitHub, in three languages |
| 5.25 | The page that was asked for, without a press, and no foreign address | A page in between | Store: the sign-in leads straight to the page |
| 5.26 to 5.29, 5.31, 5.32 | Each paper in its area with state and original | A paper that is only found in Processed | `test_platform_areas`; parts: Banking, CRA, Tax slips received, Company reports, the papers of an earlier year; people: the CPA describes a company document |
| 5.30 | Sales and purchases apart, each with own sums | One mixed list | `invoices.test.mjs` |
| 19.1, 19.3 | A draft of the AI waits for the CPA; messages both ways | The draft is visible | AI: the tools of its step alone; people: a user asks |
| 19.2 | The mailbox opens with the letter | The system sends it | Parts: a letter opens the own mailbox; in a real mailbox: a person |
| 19.4 | The request ends when the paper is there | The reminder goes on | `test_platform_areas`: the request for a statement ends by itself |
| 19.9 | The order of the next year-end | Another order | `test_platform_areas`: the companies stand in the order; parts: the overview |
| 21.15 | Said before the download: entries, reviews and numbers are not taken over | – | Parts: leaving says what goes along |
| R-239 | The former address leads to the same page; what is connected goes on | A sign-in code passed on | People: the former address |
| R-240 | One hit by name or word in each language; no area without a right is offered as open | A letter typed in a field opens the search | Parts: the four tests of the search |

### AI and its cost

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 19.8, 20.11, 20.16 | An own key is encrypted, never shown, has its own amount and says what is counted | The key can be read | AI: a key of the own; parts: the cost of the AI |
| 19.10 | A CPA connects an own assistant without cost; a user is refused | A tool for the assistant of a user | `test_rights` |
| 20.2, 20.4, 20.5 | No call above the amount; a notice at 80%; the work goes on in the order of arrival | More is spent than allowed | AI: a call that the amount does not cover; `test_platform_limits` |
| 20.3, 20.15, 20.19 | Of two calls at the same moment one is made; the total of the platform stops every account; nothing stays reserved | A sum above the total | `test_platform_limits`: of two calls; the amount of the platform |
| 20.6, 20.10 | Hours are counted in quarter hours of real use | Time counts while nobody works | `test_r1c_clients` |
| 20.7, 20.9 | Own figure, bill and difference; the share of each company | The difference stays unknown | `test_platform_limits`: the bill of a month; parts: the cost of the AI |
| 20.12 | An unclear call counts in full, at most two repeats, settled by the administrator | The amount is given free | AI: a call without an answer; `test_platform_limits` |
| 20.13, 20.14 | Month and price of the start | Earlier amounts change | `test_platform_limits`: a call counts in the month of its start |
| 20.18 | No call without switch, amount or price | – | `test_platform_limits`: without the switch; AI: nothing is sent |

### Restore

| No. | Expected | Must not happen | Evidence |
|---|---|---|---|
| 21.2 | Rows and separation agree; closed until checked | A sign-in before the checks; a text with unusual line ends that stops the restore | `test_wp09a_*`, `test_platform_restore` |
| 21.8 | One company has the state of the set, the others are unchanged row by row | Another company changes | `test_platform_company_restore` |

**Not executed, a person is needed:** 19.2 with a real mailbox; 20.8 (limits at the providers); 21.6 (upload tests with the own set-up, also on phones); the look of a PDF made through Google Docs. **Not in this step:** 7.21 and 20.17 for a CPA edition.

## 10. What the go-live needs (only with the Owner's separate consent)

1. Migration banking 0067, then the Worker. The compliance record must permit `AGENT_INTAKE`.
2. Secret `STORE_KEY`, with a copy beside the offline backup key. Without it the copies of the files cannot be read.
3. On the page Administration the Owner connects the account of the files and another one for the copies. In Google Cloud the redirect address `/app/drive/callback` is added.
4. The upload tests with the own set-up (21.6), on Windows, iPhone and Android.
5. The new address by section 3.1 of the runbook, with `FORMER_ORIGIN`.
6. The second timer comes with `wrangler.toml`.
7. For the AI, only after the Owner's yes to the cost: `AI_KEY`, model, price, monthly amounts. Calls, copies of large files and long PDFs need more than the 10 ms of computing time of the free plan of Cloudflare; the paid plan is a new cost.
8. Terms and a privacy text before registration is switched on (OD-178).
9. The CPA looks over the wording in Traditional Chinese.

## 11. Rollback

0067 goes back while no Drive is connected and no file, limit, person, message or AI cost is stored; after that it refuses (`E-STORE-HISTORY`) and the retained database branch is used. The Worker before this step works only with schema head 80.

## 12. Known limits

**Files**

1. A company that lies in the platform's Drive uploads single files; there is no conversion of old Excel and Word files, and an archive file is not unpacked.
2. The own companies of the administrator have no upload on the website; their files go into their own Drive (21.10 is outside this step).
3. While a file is sent, no percentage is shown. An upload that runs in another tab stands as "Not complete" until it has arrived.
4. The monthly check and the check after a restore compare size and Google's fingerprint; they do not read each byte. The encrypted copies in the other account are not checked by themselves; that one is lost shows only when it is needed.
5. Files uploaded after the backup set lie in the Drive without a record after a restore and must be uploaded again.
6. The administrator, reading with a permission, sees pages but opens no file.
7. PDFs are made through Google Docs; whether paper size and page breaks stay as set must be tried.

**People**

8. The archive is given in parts when it is large, not as one file. It holds the whole company, not one year.
9. A person who registered alone cannot be admitted as a CPA with the same address later.
10. A request for a missing paper is made for at most 40 of the oldest lines at a time, and only for confirmed lines of a cost.
11. A long letter does not fit into the link that opens the mailbox; it is copied instead.

**AI**

12. Letters and comments on reports are not drafted by the platform's AI. Old `.xls` and `.doc` files are left to a person.
13. The effort of the model is fixed in the program and is not a setting. When the service declines a document, no other model is tried; the document waits for a person.
14. When an own key ends, the work goes on with the allowance of the platform, if there is one.
15. Whether every AI assistant shows a PDF that is handed over by the connector was not verified.

**Restore**

16. One company can be restored only from a set of the same release. A company with a ledger outside is released by its CPA through an AI connection; there is no page for it.

**Pages**

17. Traditional Chinese is made by a tool with a list of terms and was not read line by line.
18. On a phone the buttons of a decision stand above its values.

## 13. Changed expectations of earlier tests

| Test | Before | Now | Why |
|---|---|---|---|
| `test_rights`: number of tools | 286 | 320 | The 34 new tools |
| Schema head | 80 | 81 | Banking 0067 |
| Pages of the CPA for a user | "Not found" or hidden | Status 403 with a description of the page | OD-172: readable, closed |
| New client | Hours per month could stay empty (no limit) | They must be entered; 0 means none | Criterion 20.1 |
| Page "Ledger and reports" | – | "Ledger and comparison" | The reports have a page of their own |

## 14. Hand-over

- **Step 7** gets the pages Sales and payments and Purchases as the frame for quotes, invoices and bills, and works for both kinds of company.
- **Full pass:** the points that were found and not corrected are listed in section 12 here and in the notes of the steps before.
- **Independent editions (OD-177):** the edition is a value of the installation. A CPA edition uses the same store with the Drive of its CPA and the own key for the whole installation; 7.21 and 20.17 are tested there.

## 15. Sources

Google Drive API: resumable uploads, `drive.file`, `sha256Checksum` of a file. Cloudflare Workers: limits and custom domains. Claude API: messages with tools, token counting, streaming, prices by model. All read in the official documentation of the makers in December 2026. Prices and limits change and are checked again at the go-live.
