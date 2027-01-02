# TFAI-DEC-NEXT-007 — Next version, step 6 approved; step 7: bookkeeping and invoicing

Version: 1.1 (2026-12-30: point 7, the registration at Microsoft)
Status: APPROVED for building (step 7 only). Merge, go-live, production data, a sign-in at Microsoft and every new cost are not approved
Date: 2026-12-30 (America/Toronto)
Authority: the Product Owner's messages in the TaxFinanceAI project of 2026-12-30, 17:22 UTC, 17:37 UTC, 17:39 UTC, 18:07 UTC, 18:10 UTC and 20:53 UTC. The messages stay in the project; this record gives the content of those in Chinese in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner's word.
Related: TFAI-NVR-002 revision 0.16 (OD-184 to OD-207), TFAI-DEC-NEXT-001 to TFAI-DEC-NEXT-006, TFAI-DEC-R1C-001, TFAI-DEC-DEVOPS-004 to TFAI-DEC-DEVOPS-006.

## What the Owner decided

1. **Step 6 is approved (17:22 UTC)** at commit `8839a2d588ae21a2ac579332fb6d0cad9615a429` (pull request #108), with option A: the page Decisions, which showed the user of a CPA an amount before the CPA had confirmed it, is corrected as the first change of step 7. The approval is for the step. It is not a merge and not a go-live.
2. **Step 7 begins (17:22 UTC).** Its content is that of OD-174 and OD-175.
3. **A new requirement goes into step 7 if it belongs to it, otherwise it is recorded for the full pass (17:22 UTC).** All requirements of this day belong to step 7.
4. **One press matches the invoices (OD-200 to OD-203; 17:22 UTC).** It reads the invoices of the Inbox and matches them with the bank statements. What finds no payment becomes a record of the books. The owner confirms, and it is booked. The file is named with the number, an underscore, the sign of the currency and the amount ($ for CAD, Y for CNY, U for USD) and copied to Processed. Each press takes only what is not processed yet.
5. **A purchase without an invoice (OD-204; 17:37 and 17:39 UTC).** Not every purchase has an invoice. It can be recorded as having none; what stands on the bank statement is paid. The invoice can be added later.
6. **Invoices from e-mail on the platform (OD-205, OD-206; 17:37, 17:39, 18:07 and 18:10 UTC).** Invoices and receipts come from the text of a message or from an attached PDF, only from the Owner's own mailboxes, Outlook and Gmail. Outlook is read in two ways: by the application itself after one free registration of the program at Microsoft, which the Owner does, and in a conversation with Claude that the Owner starts.
7. **The registration at Microsoft is done and shared for now (OD-207; 20:53 UTC).** Two other programs of the Owner use the same registration and the same secret. This program asks only for the permission to read mail; it changes, moves, deletes and sends nothing; its permissions and documents stay apart from the other programs. The limit of the shared registration is written down and a way to a registration of its own is prepared. The change to it needs the Owner's approval. The connection counts as working only after a real sign-in and a real reading have passed. Decided at 21:01 UTC: the web address of OD-181 stays, also for the way back from Microsoft; the Owner enters the secret at the go-live; the permissions really given are checked and only approved reading calls are made; the trial of the real connection is part of the go-live of step 7; implementation, automated tests, trial of the real connection and readiness for production are reported apart.

## Authorized

Step 7 of the next version, by the private design at revision 11 of 2026-12-30, in the order: corrections first; matching of invoices; customers, products and sales tax; quotes and invoices; payments; bank lines and posting; year-end and change to own books; reports; internal reports and dividend plan; the list of the new standard.

## Terms

1. Invented data only. No production change, production data access, deployment or new cost. No real mailbox is read for building. The trial of the real connection (runbook, section 3.3) uses invented invoices, and the Owner signs in.
2. A mailbox is only read. The program never sends, moves, changes or deletes a message.
3. Not built, as decided before: bank connection, collecting money, paying wages, paying the CRA, a web link to an invoice, connections to other programs.
4. The product posts to its own ledger only. It never writes to an outside ledger, never pays and never files.
5. The builder decides details without asking and records each with one line of reason. What stays unclear is noted and skipped, and the work goes on.
6. Tests run on GitHub only.
7. At the end one separate session reviews the exact commit, at most three rounds; then the work stops until the Owner approves the step.
8. The full pass and the independent editions are not authorized by this record.
