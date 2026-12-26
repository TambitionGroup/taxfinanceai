# TFAI-DEC-NEXT-002 — Next version, step 3: rights, companies, ledger structure and fiscal year

Version: 1.0
Status: APPROVED for building (step 3 only). Merge and go-live are not approved
Date: 2026-12-26 (America/Toronto)
Authority: the Product Owner's messages in the TaxFinanceAI project of 2026-12-26: 13:36 UTC (step 2 approved, step 3 begins), 13:37 UTC (hold), 13:51 UTC (continue, with the rule on further companies) and 14:47 UTC (build by the design as it stands; the independent editions come at the end of step 6, the program only makes provision for them). The messages are in Chinese and stay in the project; this record gives their content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner.
Related: draft pull request #100 (TFAI-NVR-002 revision 0.12, changed decisions OD-117 to OD-167 and the baseline map), TFAI-DEC-NEXT-001 (step 2), TFAI-DEC-R1C-001, TFAI-DEC-DEVOPS-004, TFAI-DEC-DEVOPS-005, TFAI-DEC-DEVOPS-006.

## Authorized

Step 3 of the next version, by the private design at revision 9 of 2026-12-26:

1. The rights of the four roles (platform operator, business owner, CPA, client), the edition as a value of each installation, own companies and companies of CPAs, who may open a company and who may reset, archive or delete it (OD-164 to OD-167).
2. The data structure of the ledger with the confirmation of the lines of bank and card statements (OD-161). The bookkeeping functions themselves are step 7.
3. The states and the identity of a fiscal year, and the list of accounts with their CRA codes, which a CPA confirms.
4. The parts of step 2 that need the database: one switch of the fiscal year, links to the originals, one database request per page, and the items that the reviews of step 2 logged for this step.

## Terms

1. Invented data only. No production change, production data access, deployment or new cost.
2. Tests run on GitHub only.
3. At the end one separate session reviews the exact commit (TFAI-DEC-DEVOPS-005); then the work stops until the Owner approves the step.
4. This record replaces "two kinds of users" of TFAI-DEC-R1C-001 where the four roles of the next version differ. The live version keeps its own rules until a go-live replaces it.
5. Later steps (whole-year import, papers, joining of CPAs, independent installations, bookkeeping) are not authorized by this record.
