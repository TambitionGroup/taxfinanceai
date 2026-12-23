# TaxFinanceAI: Production Update 2, Design

| Field | Value |
|---|---|
| Document ID | TFAI-DSN-U2-001 |
| Revision | 0.10 (2026-12-23): sections 2, 3, 6 and 7 follow what is built on branch `feat/inbox-folders`: one searched layout, no assignment of unknown folders, one button for all folders. Rev 0.9: section 5 follows OD-082 (blue palette, density, icons, pictures); parts C and D are built on branch `fix/r1-walkthrough`, together with the corrections UL-027 to UL-044. Rev 0.8: GST/HST fiscal year (UL-026), point 4 of section 5a. Rev 0.7: connector tool inputs (UL-023 to UL-025, first real files), section 5a. Rev 0.6: the company folder lies above Inbox and Processed (the Owner's layout). Rev 0.5: look binding for the whole PWA (OD-081). Rev 0.4: folder layouts found in use (UL-021, UL-022). Rev 0.3: reference look chosen by the Owner. Rev 0.2: folder names with a number prefix (`20-Inbox`, `30-Processed`) |
| Status | PROPOSED. By the builder's reading of the Owner's words of 2026-12-23 22:10 UTC ("use it, look for errors from my point of view, then correct and QA") the development on a branch with synthetic data is authorized; merge and production are not. Not independently reviewed |
| Basis | OD-078 to OD-082; usage issues UL-013 to UL-025 (`docs/golive/TFAI_Phase1_Usage_Issue_Log.md`, PR #65); production release `cf7cb65`, schema head 44 |
| Changes nothing in | Calculations, reconciliation, ledger import, backup format, the rule that nothing is posted, paid or filed |

## 1. Purpose

The first day of real use showed four obstacles. They are solved together, in one update:

| Part | Result for the Owner | Source |
|---|---|---|
| A. One-step company set-up | One button replaces binding the agent, creating two folders, copying two addresses and asking the assistant to register them | OD-080, UL-020 |
| B. Inbox folders | `<company>/20-Inbox/<YYYY>/<kind>` is read, with every folder below the Inbox | OD-079, UL-016 |
| C. Field checks | Each field answers while it is typed; a server refusal is shown at its field and no entry is lost | OD-078, UL-013 to UL-015, UL-017, UL-018 |
| D. Appearance | One dark, classical European style on every web page | OD-078, UL-019 |

## 2. Part A: one-step company set-up

### 2.1 Today

A new company needs: *Bind the automation agent* on the Inbox page; two Drive folders made by hand; both addresses given to the assistant; two `drive_root_request` calls; an intake run that registers them. *Process Inbox* before that is refused with `E-INTAKE-NO-AGENT`.

### 2.2 New flow

The Inbox page of a company that is not ready shows one button, **Set up this company**. The assistant can start the same step with the tool `company_setup_request`, after the Owner's yes. The press is the Owner's consent to connect the agent and to register the folders found by the rules below.

1. The database (K3) binds the installation's only active agent, records a set-up request and wakes the agent (K4). With no active agent, or more than one, it refuses and says which.
2. The agent looks only below the folder `TaxFinanceAI` in My Drive and reports the folders directly in it, each with its Inbox and Processed folders: `<name>/Inbox` with `<name>/Processed`, the layout in use. A common Inbox with one folder per company is not searched; its folders are named with `drive_root_request` as today. A number prefix on the folder of a role is part of the normal naming and is ignored in the search: `20-Inbox` is an Inbox and `30-Processed` is a Processed folder. It decides nothing.
3. The database compares `<name>` with the company's legal name and short code. The comparison ignores case, spaces and punctuation; it is otherwise exact, never "similar".
4. The database orders one of these actions:

| Found | Action |
|---|---|
| One Inbox and one Processed | Register both |
| One Inbox, no Processed for this company | The agent creates it in the same layout. A second Processed folder beside an existing one, such as `30-Processed`, is never created. Register both |
| No Inbox | The agent creates `<name>/20-Inbox` and `<name>/30-Processed`, with the folders of section 3 for the years of the recorded fiscal periods; register both |
| More than one Inbox or Processed folder in the company's folder | Register nothing. The page lists the paths; the Owner renames the ones not in use |
| Several folders carry the company's name, or none does and others hold an Inbox or Processed folder | Create and register nothing. The page offers these folders, and new ones |
| An Inbox or Processed folder that lies directly in `TaxFinanceAI`, and no folder of the company's name | Create and register nothing. The page asks before new folders are made |
| A folder already registered for another company | Refuse and name the reason |

5. Registration uses the existing checks without change (`tfai_drive_root_request`, parent chains, no root inside another root). The page shows both paths, found or made. No Drive id is shown or typed.

Set-up registers no document. The Owner starts processing in a separate step (section 3.3). Pressing the button again finishes an incomplete set-up and changes nothing in a complete one. The agent never renames, moves or deletes a folder. Creating folders is a new action of the agent and is limited to this request.

## 3. Part B: Inbox folders

### 3.1 Layout

`<company Inbox>/<YYYY>/<kind>/<file>`. Kinds: `banking`, `investment`, `invoice-income`, `invoice-expense`, `Ledger-Report`, `Timesheet-payroll`, `Corporation`, `CPA-report`, `CRA-report`. Capital letters, a number prefix and plural forms do not matter: `27-Invoices-Income` is `invoice-income`.

- The year level may be missing (`<company Inbox>/<kind>/<file>`); the year hint is then empty.
- A folder whose name matches no kind is read like any other; its files have no kind hint, and the Inbox page shows the folder. No file waits for an assignment.

`YYYY` and `kind` are kept with the source as hints. The document's own content decides its period and type; a difference is reported, not corrected. Assumption: `YYYY` is the year in which the fiscal year ends.

### 3.2 What is read

| Place of a file | Result |
|---|---|
| In a kind folder | Registered, with the hints |
| Directly in the company's Inbox | Registered as today, without a hint |
| In any other folder below the Inbox | Registered, with a year hint when one of the folder names is a year |
| Deeper than 6 levels, or beyond 200 folders in one request | Not read; the folder is reported as a failed item with its code |
| A copy of a file already registered | Reported as a duplicate, not registered twice |

A shortcut to a folder is not followed. Files of `investment` and `Timesheet-payroll` are registered and kept, but not read further in this update.

### 3.3 One button

The Inbox page lists the number of files per folder. *Process Inbox* reads them all; a file already registered at its present revision costs nothing, so processing of a single folder (rev 0.9) is not built. The existing limit of 4.5 minutes per run and the automatic continuation stay.

## 4. Part C: field checks

1. **Defect UL-018.** The page scripts call a helper that exists only in the build, so they stop in the browser. They become plain script files that are served as written and need no build helper. A test opens the pages **from the built Worker** in Chromium, so that this fault cannot pass again.
2. **While typing:** impossible characters are blocked; the message says what is missing ("8 of 9 digits"); the state is given in words as well as in colour.
3. **Rules across fields** (repeated alias, province and postal code, year end and periods) are checked on the page and again in the database.
4. **Server refusal:** the same page returns with every entry kept, the message at its field and the first wrong field in focus. This also covers `E-SETTINGS-STALE`: the newer saved value is shown beside the entry.
5. **Tax accounts (UL-013):** a pasted whole number is accepted when its nine digits are those of the business number; only the program part is kept.
6. **Ledger section (UL-015):** it may stay "later" at first set-up; the identifier has an example and capitals are lowered.
7. **Alias (UL-017):** separate messages for a wrong format, a missing alias and a repeated alias.

The database stays the authority: no server rule is removed or relaxed, except the two input forms accepted in points 5 and 6.

## 5. Part D: appearance

One style sheet for all pages. The binding look is that of the blue samples the Owner accepted on 2026-12-23 at 23:27 UTC (OD-082, which amends the colours and the two-column layout of OD-081):

- **Colours:** those of the visual style guide of The Church of Jesus Christ of Latter-day Saints, section 2.5 (https://www.churchofjesuschrist.org/bc/content/ldsorg/style/GVSG_Complete.pdf, read 2026-12-23): deep blue grounds, white text, Blue 25 (`#007DA5`) for buttons, Blue 10 for links, gold for the rule under the title and the marked menu item, green and red for states.
- **Layout:** a menu at the side with an icon beside each word (a house for Home), the title over a picture, then dense panels and tables. Settings shows as many fields in a row as the width allows. On a telephone the menu stands above the page.
- **Home** shows what to do next, the months received and missing, the accounts and the latest documents of one company.
- **Pictures:** temples and religious paintings whose licence allows a public repository, toned blue, each with source, author and licence statement in `worker/licences/PICTURES.md`. Pictures owned by the Church are not used without its permission for a product or project (https://permissions.churchofjesuschrist.org/).

The fonts (EB Garamond and Source Sans 3, SIL Open Font License) are served by the Worker itself; the content security policy keeps `default-src 'self'` and no outside host is contacted. Text contrast is at least 4.5:1, every control works by keyboard, and the pages work on a tablet and a telephone. The Chinese/English switch and the installable app stay with the PWA (WP-08); the PWA uses the same style sheet.

## 5a. Connector tool inputs

1. **Defect UL-023 (blocking).** The tools publish no parameter types, so an AI host may send a list or an object as JSON text, which the database refuses. The Worker publishes the type of every such parameter, and turns the JSON text of exactly these parameters back into the list or object before the call. Text that is not valid JSON, or is of the other type, goes on unchanged and is refused by the database as today. A test sends both forms for every tool concerned. The Owner decides whether this point is delivered before update 2 as a separate small correction; it needs no schema change.
2. **Refusals of a reading (UL-024)** name the key and the rule that failed, never the content.
3. **Official documents and settings (UL-025):** a difference between a confirmed reading of an official document, such as a registration date, and the confirmed settings is reported; nothing is changed by itself.
4. **GST/HST fiscal year (UL-026):** the settings hold the reporting period (F-039) but not the end of the GST/HST fiscal year, which can differ from the corporate one, nor a first reporting period named in an official notice. Both become optional fields of the tax registration, by default the corporate fiscal year; GST/HST deadlines follow them. Which rule applies is taken from the official CRA source, cited with its retrieval date, before the packet starts (TO_VERIFY).

## 6. Technical changes

| Tier | Change |
|---|---|
| Database | Head 45: field checks and pages (branch `fix/r1-walkthrough`). Head 46: folder of an intake item, year and kind hints. Head 47: request scope `SETUP` with its result, `company_setup_request`, one agent method `agent_setup` |
| Worker | Style sheet, fonts and script files as own-origin assets; page frame with menu; same-page refusals; Inbox page |
| Agent script | Candidate search, folder creation, listing of all folder levels. The Owner pastes the new script once, as in update 1 |
| Documents | FSD FU-1, FU-2 and FU-11, field rule table, RTM, runbook, Operations reference |

Existing companies, folders, sources and settings stay valid. A company that is already set up needs no action. No table is new; the new columns are part of the backup and the reset.

## 7. Acceptance checks

| No. | Input | Expected |
|---|---|---|
| U2-01 | New company, Inbox present, Processed missing, one press | Agent bound, Processed created, both registered, no id typed, no document registered |
| U2-02 | New company, no folder | Both folders and the kind folders created and registered |
| U2-03 | Two folders match the company, or none does and another holds an Inbox | Nothing made or registered; the folders are offered; the pick is registered |
| U2-01a | `<name>/20-Inbox` and `<name>/30-Processed` present | Both found and registered; nothing created |
| U2-04 | Folder name similar, not equal | Not taken |
| U2-05 | Folder of another company | Refused |
| U2-06 | Set-up pressed twice, or interrupted | One binding, one folder of each role |
| U2-07 | Files in kind folders, one directly in Inbox, one in an unknown folder, one below the sixth level | All registered but the last; its folder reported |
| U2-07a | Prefixed and plural folder names, no year level, one unknown name | All read; the known kinds give a hint, the unknown name gives none |
| U2-07b | An Inbox directly in `TaxFinanceAI` | Nothing made or registered until the Owner chooses |
| U2-08 | *Process Inbox* twice | No file registered twice |
| U2-09 | Built Worker in Chromium, wrong entry in each checked page | Message at the field while typing; nothing sent |
| U2-10 | Settings refused by the database | Same page, entries kept, message at the field |
| U2-11 | Settings changed meanwhile | Both values shown; nothing overwritten |
| U2-12 | Every page | Style applied, contrast and keyboard check passed, no request to another host |
| U2-14 | Each tool with a list or object parameter, called with the real form and with its JSON text | Same result; invalid text refused as before |
| U2-15 | A reading with one wrong key | Refusal names the key and the rule, no content |
| U2-16 | Read registration date differs from the settings | Difference reported; settings unchanged |
| U2-17 | GST/HST fiscal year end differs from the corporate year end | GST/HST deadlines follow the GST/HST year; without an entry they follow the corporate year |
| U2-13 | Backup, restore and reset with the new data | Complete, as in the existing scenarios |

## 8. Order and gates

1. The first small batch of real files is processed with the present version; its problems are added to the next revision of this design.
2. The Owner approves the design and authorizes the development (synthetic data only).
3. Development on one branch with a draft pull request; the Owner sees the pages before the merge.
4. Independent check, QA run, rollback rehearsal, merge and production each need the Owner's separate approval.

## 9. Not included

Payroll, investment and GST/HST processing, T2 computation, scheduled intake, reading a mailbox, the PWA and the language switch.
