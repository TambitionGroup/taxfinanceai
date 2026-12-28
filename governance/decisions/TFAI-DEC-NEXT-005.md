# TFAI-DEC-NEXT-005 — Go-live 1 of the next version (steps 2 to 5); no backup made for a release

Version: 1.0
Status: APPROVED (the Owner agrees to put this version live). The merges and the change of production wait for one confirmation that names the pull requests and their commits; it is recorded in the release record
Date: 2026-12-27 (America/Toronto)
Authority: the Product Owner's message in the TaxFinanceAI project of 2026-12-28, 02:01 UTC. The message is in Chinese and stays in the project; this record gives its content in English. It transcribes the order; it is not a new approval or a cryptographic signature. It takes effect on main when the pull request that carries it is merged by the Owner's word.
Related: TFAI-DEC-NEXT-001 to TFAI-DEC-NEXT-004, TFAI-NVR-002 (OD-137, OD-162), TFAI-DEC-DEVOPS-004 to TFAI-DEC-DEVOPS-006; pull requests #100, #102, #103, #104, #105.

## The Owner's words

1. The automatic nightly backup goes on as it is. No backup is made specially for a release.
2. The tax work of 2027 is done with the product only when everything is finished. Until then the Owner's real data of last year are used for testing, to make the product as good as possible.
3. Where the records are kept is decided later.
4. The Owner agrees to put this version live.

## How it is carried out (builder's reading)

1. "This version" is go-live 1: steps 2 to 5 of the next version, in the Owner's own installation. With it step 5 is approved as built. Step 6 is not started by this record.
2. The message was written before the Owner was told the last review result, the exact commits and the known limits of step 5. They are put to the Owner in one confirmation before the first merge. Without it nothing is merged and production is not changed.
3. Point 1 replaces, for releases, the rule of `release/upgrade.md` that every upgrade makes an archive first. `release/upgrade.sh` gets the value `TFAI_UPGRADE_BACKUP=NIGHTLY` (P-9): it makes no archive, and it stops before any change when the nightly backup was not confirmed in the last 48 hours. The other checks of the upgrade stay: the fence, the migration in one transaction, the comparison of the records before and after.
4. Real data stay out of the repository, the pull requests and their records, also when they are used for testing.

## Not authorized

Steps 6 and 7, a paid service, any new cost, filing, paying, or writing to an outside ledger.
