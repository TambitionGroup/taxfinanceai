# TFAI-DEC-NEXT-003 — Next version, step 4: import, statements, invoice review, timesheets

Version: 1.0
Status: APPROVED for building (step 4 only). Merge and go-live are not approved
Date: 2026-12-26 (America/Toronto)
Authority: the Product Owner's messages in the TaxFinanceAI project of 2026-12-27, 02:25 UTC (continue) and 02:37 UTC (agreed, in answer to the summary of step 3 with its known limits). The messages are in Chinese and stay in the project; this record gives their content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner.
Related: draft pull request #100 (TFAI-NVR-002 revision 0.12), draft pull request #103 (step 3, head `bc8d6c6`), TFAI-DEC-NEXT-001, TFAI-DEC-NEXT-002, TFAI-DEC-DEVOPS-004, TFAI-DEC-DEVOPS-005, TFAI-DEC-DEVOPS-006.

## Step 3 approved

Step 3 (rights, companies, structure of the ledger, fiscal year) is approved as built at `bc8d6c6`. With it the Owner accepts these known limits of its build note (section 9):

- Limits 10 and 41: a class of a statement line that a rule changes after the confirmation asks for no new confirmation, and an entry of the CPA that was reversed in part raises no question.
- Limit 15: the mark "Reviewed" lists a missing ageing list, missing papers of last year's CPA and an unchecked opening balance, but does not stop for them.
- Limit 39: an entry of the CPA that was applied by deleting or moving a transaction before it was recorded raises no question. The CPA compares the list of entries once by hand, before the yearly review and at go-live.

## Authorized

Step 4 of the next version, by the private design at revision 9 of 2026-12-26:

1. Exchange rates: the daily rates of the Bank of Canada, own rates, and the order in which a rate counts (OD-160).
2. Import of a whole year, with the reader of the reports of the outside ledger and its checks.
3. Bank and card statements as a batch, with one confirmation of all lines (OD-161).
4. Review of every invoice, first by the AI and then by a person, and the numbers of the invoices.
5. Timesheets and pay slips.
6. Office and vehicles: entry and review.
7. The points that step 3 left for this step: known limits 1, 33 and 37, and the page that confirms statement lines. Limits 1 and 33 are closed before go-live 1.

## Terms

1. Invented data only. No production change, production data access, deployment or new cost.
2. Tests run on GitHub only.
3. At the end one separate session reviews the exact commit (TFAI-DEC-DEVOPS-005); then the work stops until the Owner approves the step.
4. The service of the Bank of Canada is public and free. It receives currencies and dates, nothing else.
5. Later steps (reconciliation, papers of the CPA and T2 draft, joining of CPAs, independent installations, bookkeeping) are not authorized by this record.
