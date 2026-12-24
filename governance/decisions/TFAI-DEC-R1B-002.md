# TFAI-DEC-R1B-002 — All remaining R1b functions, with payroll, invoices, office and vehicle costs, GST/HST, corporate reports and CPA package: coding authorization for twelve work packets

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-23 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-24 03:43 UTC: "Approve the whole plan", answering "Approve the revised plan for all R1b functions?". Its stated consequence: "All twelve work packets are authorized for development and go live in updates 3, 4 and 5; every merge and every production update still needs your separate consent." The card and the choice were in Chinese; this record gives them in English. It transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-R1B-001 (R1b split; WP-04, WP-05, WP-06), TFAI-DEC-BASELINE-V1-001 (baseline v1.0 at `fa60bab`; D-13 terms), TFAI-DEC-REBASELINE-001 (D-12 release order), Release Roadmap TFAI-ROADMAP-001 rev 0.7, R1 work-packet plan TFAI-R1-WPP-001 rev 0.2, `docs/design/TFAI_R1B_Full_Functional_Design.md` (TFAI-FD-R1B2-001), `docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv`.

## Background

The first release (R1a with R1b part 1) is in production. On 2026-12-24 02:33 UTC the Owner asked for all functions of R1b to be completed and named, beyond the packets of R1b part 2, functions that the roadmap places in later releases: timesheets, pay slips and payroll costs; reconciliation of income and expense invoices with the ledger; a folder of CPA worksheets and tax drafts per year; a folder of corporate reports per year for what the ledger does not have; an archive; a governance folder for temporary requirements that take effect at once; and a folder with a log of events, reminders, faults and upgrade requests, written as they happen. The builder wrote a functional plan, the Owner corrected it in several messages, and approved it as a whole.

## Approved decision

1. **Twelve work packets are authorized** for functional and detailed design, implementation, unit testing and defect correction:

   | Packet | Content | Update |
   |---|---|---|
   | WP-12 | Output into Google Drive, the new folders, temporary requirements, event log | 3 |
   | WP-14 | Employees, timesheets, payroll, pay slips, remittances, T4, T4A and T5 drafts | 3 |
   | WP-13 | Income and expense invoices: register, reconciliation with bank and ledger, compliance check | 3 |
   | WP-17 (new) | Office rent and utilities by area share, vehicle allowance, parking, highway tolls | 3 |
   | WP-18 (new) | GST/HST return and refund, regular and Quick Method | 3 |
   | WP-11 | Compliance calendar and reminders | 3 |
   | WP-15 | Corporate reports, fixed asset, investment and shareholder loan registers | 4 |
   | WP-16 | CPA worksheets, T2 draft, CPA package, closed-year archive | 4 |
   | WP-07, WP-08, WP-09b, WP-10 | AI handoff, PWA, final recovery drill, end-to-end regression, as in the work-packet plan | 5 |

2. **Terms.** Those of D-13: synthetic data only; no production change, production data access, deployment or new cost. One feature branch and one draft pull request per packet, stacked where one depends on another. Every merge and every production update needs the Owner's separate consent.
3. **Review.** At most three review rounds per update. Only blocking problems are corrected in a round (data loss, wrong money or results, security); everything else is logged for the next version. What is open after the last round goes to the Owner with its real effect.
4. **Fixed limits.** The product never posts to the ledger, never pays and never files. Every tax output is marked "DRAFT - prepared for CPA review - not filed". The system writes only into the folders 10, 40, 50, 60, 70 and 90 and its copies in 30-Processed; it never writes into the Inbox (a set-up of a new company makes the folders of an empty Inbox), never changes, moves or deletes a file of the Owner, and deletes nothing.

## Owner statements this record carries

They are entered in the Owner Directive Register (TFAI-ODR-001) with these numbers after pull request #64, which holds OD-072 to OD-083, is merged. English rendering of the Owner's messages of 2026-12-24.

| No. | Statement |
|---|---|
| OD-084 | Complete all functions of R1b, with payroll from timesheets, both kinds of invoices against the ledger reports, and the folders 40-CPA-Worksheets, 50-Corp-Reports, 90-Archive (company) and 10-Governance, 60-Daily-Logs (main folder TaxFinanceAI) |
| OD-085 | 40-CPA-Worksheets and 50-Corp-Reports have a second level YYYY; the Inbox has a folder 25-Tax-Form per year for slips the company receives |
| OD-086 | The social insurance number is kept in Google Drive and in the database; the employee list with it stands in its own folder. This replaces the first instruction not to hold it |
| OD-087 | 60-Daily-Logs is written at the moment something happens; it is not a monthly record |
| OD-088 | The Owner says a temporary requirement and the AI writes it; the AI corrects errors it finds in the log itself. Builder's reading, stated in the approved plan: this covers the log and the AI's own records; ledger entries, confirmed figures and rates still need the Owner's confirmation |
| OD-089 | Highway 407 bills come from the expense invoice folder of the Inbox and are booked at 100 % |
| OD-090 | The rate per kilometre is looked up per year at the official publication. Case to build: a vehicle that does not belong to the company, for which the company pays the allowance, tolls and parking only |
| OD-091 | The Owner gives the areas and the business share of a home office; the system calculates. Case to build: a rented home. The values are company data and stand only in the product |
| OD-092 | The GST/HST refund is prepared and calculated, including the Quick Method at 8.8 %. The regular method applies until the Owner confirms an election with its start date |

## Deviation from the release roadmap

The roadmap places payroll in R5, invoices and mail intake in R3, the T2 work in R4, the CPA package in R2 and corporate records in R6. By this decision the parts named above are built now, as updates 3, 4 and 5 of the first release line. The roadmap, the work-packet plan, the register and the approved acceptance criteria keep their wording and bytes. `docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv` maps every requirement to its packet and holds its criterion; where it names a requirement, it states how much of it the packet delivers. The rest of a requirement stays in its roadmap release.

## Consequences

- WP-12 comes first because every later packet writes through it. WP-14 comes next because payroll of 2027 starts in January and the T4 slips of 2026 are due at the end of February 2027.
- The closed-year archive package is built in WP-16 with the final yearly folders; WP-12 delivers the part of 90-Archive that holds replaced versions.
- Update 3 needs one new paste of the agent script by the Owner. No new Google permission is needed.

## Definition of ready

Before a packet starts, every requirement it carries has a specific criterion (fixture, pass, negative) in `docs/design/TFAI_R1B_Full_Acceptance_Criteria.csv`. The criteria are added packet by packet.
