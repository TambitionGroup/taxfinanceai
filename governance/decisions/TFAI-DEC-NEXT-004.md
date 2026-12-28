# TFAI-DEC-NEXT-004 — Next version, step 5: reconciliation, papers of the CPA, T2 draft

Version: 1.0
Status: APPROVED for building (step 5 only). Merge and go-live are not approved
Date: 2026-12-27 (America/Toronto)
Authority: the Product Owner's answer on the decision card of the TaxFinanceAI project of 2026-12-27, 14:29 UTC (approved, start step 5), after the independent review of step 4. The message is in Chinese and stays in the project; this record gives its content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner.
Related: draft pull request #100 (TFAI-NVR-002 revision 0.12), draft pull request #104 (step 4, head `1d8630c`), TFAI-DEC-NEXT-001 to TFAI-DEC-NEXT-003, TFAI-DEC-DEVOPS-004, TFAI-DEC-DEVOPS-005, TFAI-DEC-DEVOPS-006.

## Step 4 approved

Step 4 (exchange rates, import of a whole year, statements, review of the invoices, timesheets, office and vehicles) is approved as built. With it the Owner accepts these two known limits of its build note (section 9):

- Limit 37: one file holds one invoice. Before go-live 1 a read-only list shows the files that were registered twice; reading production data for it needs the Owner's separate consent.
- Limit 39: a cost of the home or the vehicle that is accepted later as an invoice can count at its full amount instead of the part of the company. It is corrected in step 5, before go-live 1.

## Authorized

Step 5 of the next version, by the private design at revision 9 of 2026-12-26:

1. The correction of limit 39.
2. Reconciliation of a whole fiscal year with its difference report: every source against the ledger, the interim view while something is open, answers to differences, earlier runs kept.
3. Papers of the CPA: the set of last year, the list of papers that the AI works out for each company and the CPA can change, letters, working copies.
4. T2 draft: the schedules, the working copy of the return, instalments, the comparison with the filed return and with a notice of the CRA.
5. The points that steps 3 and 4 left for this step.

## Terms

1. Invented data only. No production change, production data access, deployment or new cost.
2. Tests run on GitHub only.
3. At the end one separate session reviews the exact commit (TFAI-DEC-DEVOPS-005); then the work stops until the Owner approves the step.
4. The product never files, pays or posts. The T2 draft is a working copy for the CPA, who files with certified software.
5. Later steps (joining of CPAs, independent installations, bookkeeping, dividend plan) are not authorized by this record.
