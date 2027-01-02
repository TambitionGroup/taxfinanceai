# TFAI-DEC-DEVOPS-009 — Review of a block by the Claude API in the full pass

Version: 1.0
Status: APPROVED — Product Owner decision on the way of the review. The extension of the workflow is not in use before the Owner merges it.
Date: 2027-01-02 (America/Toronto)
Authority: The Product Owner's messages to the TaxFinanceAI project on 2027-01-02, 15:16 and 15:17 UTC, and on 2026-12-28, 14:27 UTC (rules of the full pass). This record gives their content in English; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: [TFAI-DEC-DEVOPS-008](TFAI-DEC-DEVOPS-008.md) (review of a pull request by the Claude API), which stays as it is; TFAI-DEC-NEXT-008 (the full pass, on the branch of that work when this record was written).

## Approved decision

1. The reviews of the full pass go through the Claude API and no longer through a Claude session.
2. Unchanged from 2026-12-28: the full pass goes block by block; the reviewer is Claude Sonnet 5.6 at effort extra high and took no part in the work; small things are corrected too; the limit of three rounds does not hold here. It holds everywhere else.

## How it is carried out (builder's design)

3. The same workflow takes two more fields: `block`, a short name, and `files`, a list file in the reviewed commit with one path, pattern or `path#L10-L200` on each line. The brief is required and holds the standard.
4. Round 1 sends the named files whole, old code and tests included; nothing that is named is left out except a binary file, which the comment counts. An entry without a file is refused. A later round sends the change of these files since the last reviewed commit, and whole what the list names now and did not name then.
5. The commit may be any commit of the pull request, so that work can go on during a review. Rounds are counted for each block alone.
6. Every finding is reported, as BLOCKING, NORMAL or SMALL. SMALL is wording and look only. A block ends after a complete round without BLOCKING and NORMAL and with every earlier finding corrected; an earlier finding whose line starts with SMALL does not hold it open.
7. The reviewer names the files it read in each part. This is its own statement, not a proof. A part that does not name all its files is asked once more; if one is still missing, the round is INCOMPLETE and does not count as passed.
8. The result stands in one to four comments; a longer one is cut there and whole in the result file of the run. Runs of different blocks can go at the same time.
9. `count` stays free and comes before the first paid round of a block. Security and sign-in stay as in TFAI-DEC-DEVOPS-008. When the credit is used up, the review stops and the Owner is told; no Claude session takes its place without the Owner's word.

State when this record was written: NOT_EXECUTED for blocks. The review of a pull request ran for the first time on 2027-01-02 (run 53310459856).
