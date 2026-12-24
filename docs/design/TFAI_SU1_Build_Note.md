# Small update 1 build note: Inbox by subfolder, 30-Processed by year, six areas on Home

| Field | Value |
|---|---|
| Document | TFAI-FD-R1B2-003 |
| Requirements | OD-113, OD-114, OD-115 (small part) |
| Authority | [TFAI-DEC-R1B-003](../../governance/decisions/TFAI-DEC-R1B-003.md) (Owner, 2026-12-24). Terms of D-13: synthetic data only; merge and deployment need a separate Owner authorization |
| Branch | `feat/small-update-inbox-home`, stacked on the payroll by fiscal year (`feat/payroll-fiscal-year`, pull request #97, schema head 61), which is stacked on WP-10 (pull request #94) |
| Schema | No migration of its own, no new database function, no new tool, no new route |
| Status | Implemented, Builder-tested. Not independently verified. Not deployed |

## 1. OD-113: the Inbox page by subfolder

1. The documents of the last request are grouped: a heading for each year, the newest first, and under it one group for each subfolder of the Inbox with its counts. Folders whose name holds no year stand last under "No year in the folder name".
2. A group is open when a document in it failed or was refused, or when it is the only one; the others open with a press. No document is left out, and the counts of the groups add up to the count of the request.
3. A folder that the script left alone (payroll names, limits) keeps its sentence. The page only reads; nothing in Google Drive changes.

| Acceptance criterion | Expected |
|---|---|
| Documents of two years and four folders | Two year headings, one group for each folder, newest year first |
| A failed document in one folder | Its group is open, the others are closed |
| A file directly in the Inbox | Listed under "No year in the folder name" |
| Names with markup | Shown as text |

## 2. OD-114: 30-Processed/YYYY

1. A new copy goes to `30-Processed/YYYY`. YYYY is the year folder of the Inbox in which the original lies. The settings make these folders for the fiscal years of the company, so the year of the copy is the same fiscal year. A file without a year folder is copied to `30-Processed` itself, as before; no year is guessed.
2. The script makes a missing year folder once. If two folders of 30-Processed have the same year name, it uses the oldest one and looks for earlier copies in all of them. Reason: the choice is always the same and does not stop the intake.
3. **Copies that exist stay where they are.** The script never moves or deletes a file. Before it makes a copy it looks in 30-Processed and in every folder of that year, so a repeated request makes no second copy.
4. A converted or derived file (Word, Excel, HEIC, text of a scan) goes to the folder in which the custody copy lies.
5. The database checks the copy as before: the chain of folders must lead to the registered root 30-Processed, and the checksum must be that of the original. A copy one level lower passes this check without a change of the database.

| Acceptance criterion | Expected |
|---|---|
| A new file in `20-Inbox/2026/…` | The copy is in `30-Processed/2026`; the document is registered |
| The same request again, or an answer lost on the way | No second copy and no second folder |
| A copy made before this update, directly in 30-Processed | Found and used; not moved |
| A file without a year folder | The copy is in 30-Processed |
| Two folders of the same year | The oldest is used; no third one is made |

## 3. OD-115, small part: six areas of one fiscal year on Home

1. Below the matter that waits, Home shows six areas: office rental expense, vehicle expense, reconciliation, payroll, CPA worksheets, corporate reports. All of them are of **one fiscal year**, named on top by its last day. It is the year in the title of Home; the other fiscal years are one press away.
2. Each button is the form of the area's own page with that fiscal year in it, and goes to the same step with the same checks. The result is shown on that page. Home adds no way to accept, confirm or decide anything.

   | Area | What it shows | Button |
   |---|---|---|
   | Office rental expense | Company part of rent, utilities, internet and insurance; open questions; documents that wait for an entry | Check the costs of this year |
   | Vehicle expense | Business kilometres, company part of allowance, tolls, parking and vehicle costs; months not calculated | Check the costs of this year |
   | Reconciliation | Open questions about invoices of this fiscal year | Check the invoices from suppliers; check the invoices to customers |
   | Payroll | Steps that wait | Prepare the payroll register |
   | CPA worksheets | State of the T2 draft, open points, the last CPA package | Prepare the CPA package |
   | Corporate reports | Reports written, being written and failed | Prepare all reports |

3. The CPA package and the reports can be ordered again at any time. While a package is being written there is no second order. An unchanged report is not written again.
4. **AI.** The web app connects no AI model (OD-110). Under reconciliation, payroll and corporate reports stand the words to give to Claude or ChatGPT, with the company and the first and last day of the fiscal year in them. Only the user sends them.
5. A figure is the sum of the column "Company part" of the page Office and vehicle for the same fiscal year. An area without data says what is missing and shows no zero.
6. T4, T4A and T5 slips follow the calendar year; the area Payroll says so.

| Acceptance criterion | Expected |
|---|---|
| Two fiscal years, one chosen | Every figure, button and link carries the chosen year; questions of the other year are not counted |
| The costs page and Home for the same year | Equal sums |
| No home, vehicle, employee or report | A sentence that says so; no 0.00 |
| No fiscal year in the settings | One sentence and the way to the settings; no button |
| A package that is being written | Its state, and no button |
| No agent is connected | The reason, once |

## 4. Going live (needs the Owner's separate consent)

1. Take it together with or after pull request #97, which brings banking 0047. Then deploy the Worker. No other migration.
2. Paste `agent/k4/intake.js` again, compute its release digest and set it, as in the [intake setup](../runbook/TFAI_K4_Intake_Setup.md), section 2. Until then new copies go to 30-Processed as before; the other two parts do not depend on it.
3. Rollback: the earlier Worker version and the earlier `intake.js`. Copies in year folders stay valid for the earlier script and the database, but the earlier script does not look for copies inside year folders. A document that is registered already is recognized by the database; for one that was copied but not registered, a second copy can appear.

## 5. Known limits

- Two fiscal years that end in the same calendar year: the pages Office and vehicle, Invoices and Registers take a year number only and refuse it, so their buttons on Home are refused too. The CPA package and the payroll register take the last day and work. Existing limit, listed for the next version.
- The area Payroll orders the payroll register only. The remittances, the T4 drafts and the employee list are ordered on the page Payroll.
- Home makes three more read calls to the database for the six areas.
- The question bar returns to the fiscal year in the title of Home, not to another one that was chosen.

## 6. Tests

| What | Where |
|---|---|
| Inbox by year and folder | `worker/test/intake.test.mjs` |
| 30-Processed/YYYY: new, repeated, lost answer, earlier copy, no year, two folders of a year, converted files | `worker/test/k4_intake.test.mjs`, `worker/test/k4_formats.test.mjs` |
| Six areas: one fiscal year, missing data, running package, words for an AI host, Chinese | `worker/test/home_view.test.mjs` |
| Sums equal to the page Office and vehicle, every button against the database | `worker/test/costs.test.mjs` |
| The payroll register of the fiscal year, from the button on Home to the order | `worker/test/payroll.test.mjs` |
| Worker and agent surfaces | `governance/TFAI_Scope_Guard.json`, `tools/scope_guard.py` |

The results are in the pull request, bound to its head commit. NOT_EXECUTED: a real Google Drive, a real phone, Safari, a screen reader.
