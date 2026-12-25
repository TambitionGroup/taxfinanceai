# TFAI-DEC-R1C-001 — Version for two kinds of users: the Owner (CPA) and one client per company

Version: 1.0
Status: APPROVED for building — Product Owner order. Merge and deployment are not approved
Date: 2026-12-24 (America/Toronto)
Authority: the Product Owner's order in the TaxFinanceAI project, 2026-12-25 02:25 UTC, and the additions of 02:40, 03:01, 03:14, 03:17, 03:20, 03:28, 03:41 and 04:17 UTC. The messages are in Chinese and stay in the project thread; this record gives their content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner.
Related: TFAI-DEC-R1B-002, TFAI-DEC-R1B-003, `docs/design/TFAI_R1C_Two_Roles_Design.md`. Requirement number: OD-116.

## Order

1. **Build now.** The earlier hold is lifted. "First build the large framework as one version; details change later." Merge and go-live stay with the Owner.
2. **Precedence.** Where an earlier requirement differs, this order wins. It replaces "one user, one role; no staff accounts, roles or invitations" (OD-070, SET-012, product rule 1) by two kinds of users with the same screens:
   - one Owner, who is the CPA: every company, the company selector, the AI connection;
   - one client per company: signs in with the one Gmail address the Owner entered, sees the own company only, has no AI connection, and finds grey what is for the CPA.
3. **What the client may change**: files in the client's own Google Drive Inbox (outside the product), the answer to a to-do, and the two areas of the home office. Asking for a new review of a replaced file belongs to the first.
4. **Client table**: company code, name, Gmail address and the use of the month against its limit. The Owner sets the limit for each company; the system counts; at the limit the client cannot sign in until the Owner raises it or the next month begins. Sign-ins are counted first; the design names other measures for the Owner's choice.
5. **Pages**: company settings, Inbox (accept or reject with a reason), 30-Processed, to-dos, invoices (accept, reject, replace), office and vehicle, GST/HST, calendar, payroll, working papers, reset and archive, status, home, daily log, and the new page Ledger Reports (accept or correct).
6. **Checks of a whole fiscal year**, each on the page of its category: invoices, ledger reports, payroll, notices of the CRA. They list only what does not agree. Generation is on the page Working papers with two separate buttons: company reports, and tax forms with their papers.
7. **Reminders**: a new to-do is sent by e-mail from the Google account with which the Owner signs in, and as a notification to the devices on which the user turned it on. The web app can be installed from the browser on phones, tablets and computers and has its own icon with the name TaxFinanceAI.
8. **Wording**: Chinese and English at the standard of a product in use; no test wording and no temporary wording. The language button reads "中文".
9. **Backup**: no repeated tests of the backup for this version before the formal go-live.

## Not decided by the Owner yet

These points are proposals in the order or readings of the builder. The design lists them with the state of the code; the Owner decides each one.

| No. | Point | In this version |
|---|---|---|
| P1 | The rights are enforced in the database as well | Built |
| P2 | An accepted file that changes waits for acceptance again | Built |
| P3 | A year is locked after its return is filed | Not built |
| P4 | Registers and the CPA page are read-only for the client; AI tasks are for the CPA only | Built |
| P5 | Tax forms are drafts and are never filed by the product | Built (unchanged rule) |
| P6 | One switch closes the sign-in of a client who leaves; the records stay | Built |
| P7 | The publishing status of the Google sign-in | Go-live step |
| P8 | One daily log for each company | Built |
| P9 | A difference found by a check becomes a to-do by itself | Not built; the CPA makes the to-do beside the difference |
| P10 | A notice of the CRA that differs names year and form; both versions of the forms stay | Built in part, see the design |
| P11 | The result of each check is kept with its date | Built |
| P12 | Notices of the CRA are on the page Working papers | Built so; reading of the order |
| P13 | How the use of a client is measured | Sign-ins; two other measures described |

## Terms

Those of D-13: synthetic data only; no production change, production data access, deployment or new cost. One feature branch and one draft pull request. Merge and go-live need the Owner's separate consent.
