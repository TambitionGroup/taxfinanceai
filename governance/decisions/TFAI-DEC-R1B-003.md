# TFAI-DEC-R1B-003 — A small update before the next major version: Inbox by subfolder, 30-Processed by year, six areas on Home

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-24 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-24 18:08 UTC: "Make a small update first", answering "Do the three small items first, or wait for the next major version together?". Its stated consequence: "The Inbox by subfolder, 30-Processed by year and six cards on Home, done after the updates that are waiting; merge and go-live still need your separate consent." The card and the choice were in Chinese; this record gives them in English. It transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-R1B-002 (R1b functions), TFAI-NVR-001 (requirements of the next major version, pull request #95), `docs/design/TFAI_SU1_Build_Note.md`.

## Approved decision

1. **Authorized** for design, implementation, unit testing and defect correction, as one small update:

   | No. | Content |
   |---|---|
   | OD-113 | The Inbox page shows the documents by the subfolders of the Inbox |
   | OD-114 | The copies in 30-Processed lie in a folder of the year, 30-Processed/YYYY |
   | OD-115, small part | Home shows six areas: office rental expense, vehicle expense, reconciliation, payroll, CPA worksheets, corporate reports, each with its state, its button and the way to its page |

2. **Fiscal year.** The Owner added on 2026-12-24 18:09 UTC (English rendering): "Note: every one-click generation must be by fiscal year, otherwise it has no meaning." It applies to every button of OD-115 and to the rest of the product. Builder's reading, told to the Owner: only the slips T4, T4A and T5 stay by calendar year, because the CRA requires it.
3. **Not in this update.** OD-111 (All or YYYY on every page), OD-112 (shortcuts to a customer's shared Drive) and the one-click reconciliation with e-mail of OD-115 wait for the next major version.
4. **Terms.** Those of D-13: synthetic data only; no production change, production data access, deployment or new cost. One feature branch and one draft pull request. The merge and the production update need the Owner's separate consent and come after the updates that are waiting.

The Owner's statements enter the Owner Directive Register (TFAI-ODR-001) with these numbers after pull request #64 is merged.
