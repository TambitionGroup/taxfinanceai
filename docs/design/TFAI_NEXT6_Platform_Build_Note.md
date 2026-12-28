# Next version, step 6: the platform edition. Build note

Document TFAI-FD-NEXT-006. Status: IN PROGRESS, builder's draft of 2026-12-28. Authorization: TFAI-DEC-NEXT-006. Requirements: TFAI-NVR-002 (OD-168 to OD-182).

The work of this step is on the branch `feat/next-step6-platform`. This note is completed when the parts are built and tested; until then a part that is not described here counts as not built.

## 1. Files of the platform (migration banking 0067, schema head 81; on top of correction 2, banking 0066)

The files of every company of a CPA, and of the own companies of everyone but the administrator, lie in the one Google Drive of the platform. Only the server reaches it (scope `drive.file`: it sees only files that this program made). The store takes the place of the automation agent in the register of agents, without a secret, so the checks, receipts and papers of an own company hold for these companies without a second set of rules. No page and no tool returns a number of Google Drive: a file has a number of its own (`pf_...`).
