# TFAI-DEC-R1C-001 — Version for two kinds of users: the Owner (CPA) and one client per company

Version: 1.2
Status: APPROVED for building — Product Owner order. Merge and deployment are not approved
Date: 2026-12-24 (America/Toronto)
Authority: the Product Owner's order in the TaxFinanceAI project, 2026-12-25 02:25 UTC, and the additions of 02:40, 03:01, 03:14, 03:17, 03:20, 03:28, 03:41, 04:17, 05:10, 05:16, 05:17, 10:32, 10:51 and 10:53 UTC. The messages are in Chinese and stay in the project thread; this record gives their content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner.
Related: TFAI-DEC-R1B-002, TFAI-DEC-R1B-003, `docs/design/TFAI_R1C_Two_Roles_Design.md`. Requirement number: OD-116.

## Order

1. **Build now.** The earlier hold is lifted. "First build the large framework as one version; details change later." Merge and go-live stay with the Owner.
2. **Precedence.** Where an earlier requirement differs, this order wins. It replaces "one user, one role; no staff accounts, roles or invitations" (OD-070, SET-012, product rule 1) by two kinds of users with the same screens:
   - one Owner, who is the CPA: every company, the company selector, the AI connection;
   - one client per company: signs in with the one Gmail address the Owner entered, sees the own company only, has no AI connection, and finds grey what is for the CPA.
3. **What the client may change**: files in the client's own Google Drive Inbox (outside the product), the answer to a to-do, and the two areas of the home office. Asking for a new review of a replaced file belongs to the first.
4. **Client table**: company code, name, Gmail address and the use of the month against its limit. The Owner sets the limit for each company; the system counts; at the limit the client cannot come in until the Owner raises it or the next month begins. The measure is **time** (05:10 UTC). The company code is the short name of the company settings (05:16 UTC); it is entered with a new company and later changed in its settings.
5. **Pages**: company settings, Inbox (accept or reject with a reason), 30-Processed, to-dos, invoices (accept, reject, replace), office and vehicle, GST/HST, calendar, payroll, working papers, reset and archive, status, home, daily log, and the new page Ledger Reports (accept or correct).
6. **Checks of a whole fiscal year**, each on the page of its category: invoices, ledger reports, payroll, notices of the CRA. They list only what does not agree. Generation is on the page Working papers with two separate buttons: company reports, and tax forms with their papers.
7. **Reminders**: a new to-do is sent by e-mail from the Google account with which the Owner signs in, and as a notification to the devices on which the user turned it on. The web app can be installed from the browser on phones, tablets and computers and has its own icon with the name TaxFinanceAI.
8. **Wording**: Chinese and English at the standard of a product in use; no test wording and no temporary wording. The language button reads "中文".
9. **One choice for every document** (05:10 UTC): each file of the Inbox, each invoice and each timesheet opens and has three choices with a note: accept, request a correction, reject. Only an accepted one is renamed, copied to 30-Processed and shown under Confirmation. The client may exchange files in the Inbox, so new files are looked for at every visit. All folders of the Inbox are shown, also the empty ones.
10. **30-Processed is the reviewed material** (05:16 UTC): only what the CPA or the Owner accepted is used for the tax return and the financial records.
11. **Office areas** (05:10 UTC): the client enters them; the CPA confirms, corrects or rejects them with a note; the confirmed areas are written to 30-Processed as well.
12. **To-dos** (05:10 UTC): the client answers done, rejected or postponed, with a note. Decisions stay with the CPA.
13. **Payroll** (05:10 UTC): the CPA enters the employees; the pay slip is made from an accepted timesheet and written to 30-Processed.
14. **AI** (05:10 UTC): the CPA signs in with the main Google account and connects the AI; the Home page shows which AI is chosen. A client has none.
15. **Lock of a year** (05:16 and 05:17 UTC): a fiscal year is locked only after the return is filed and the notice of the CRA is back and reviewed. Built in this version.
16. **Backup**: no repeated tests of the backup for this version before the formal go-live.

17. **Invoices from the mailbox** (10:32 UTC): the Owner chose to have the invoices that arrive by e-mail read directly in this version (P14). The test of this version runs once for a finished batch of functions, not after each change.

18. **Use of a client and sign-out** (10:51 and 10:53 UTC): the counting stays as built, the simplest way (a quarter hour with at least one action counts). A sign-out after a time without activity is not added for now; a session ends after eight hours.

## Not decided by the Owner yet

These points are proposals in the order or readings of the builder. The design lists them with the state of the code; the Owner decides each one.

| No. | Point | In this version |
|---|---|---|
| P1 | The rights are enforced in the database as well | Built |
| P2 | An accepted file that changes waits for acceptance again | Built |
| P3 | A year is locked after its return is filed | Decided, see order 15. Built |
| P4 | Registers and the CPA page are read-only for the client; AI tasks are for the CPA only | Built |
| P5 | Tax forms are drafts and are never filed by the product | Built (unchanged rule) |
| P6 | One switch closes the sign-in of a client who leaves; the records stay | Built |
| P7 | The publishing status of the Google sign-in | Go-live step |
| P8 | One daily log for each company | Built |
| P9 | A difference found by a check becomes a to-do by itself | Not built; the CPA makes the to-do beside the difference |
| P10 | A notice of the CRA that differs names year and form; both versions of the forms stay | Built in part, see the design |
| P11 | The result of each check is kept with its date | Built |
| P12 | Notices of the CRA are on the page Working papers | Built so; reading of the order |
| P13 | How the use of a client is measured | Decided: time. Built, in quarter hours |
| P14 | Invoices are read from a mailbox directly | Decided, see order 17. Built: the Owner's Gmail account, read-only, only the messages with the label `@Corp/Invoice/<company code>`; the label is a proposal of the builder after OD-024 |

## Terms

Those of D-13: synthetic data only; no production change, production data access, deployment or new cost. One feature branch and one draft pull request. Merge and go-live need the Owner's separate consent.
