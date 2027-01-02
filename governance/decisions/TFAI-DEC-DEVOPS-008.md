# TFAI-DEC-DEVOPS-008 — Later review rounds by the Claude API, started on GitHub

Version: 1.0
Status: APPROVED — Product Owner decision. The workflow is not in use before the Owner merges it and allows its first run.
Date: 2027-01-02 (America/Toronto)
Authority: The Product Owner's messages to the TaxFinanceAI project on 2027-01-02, 02:27, 03:28, 03:29 and 03:47 UTC (spoken, passed on inside the project), and the Owner's choice on a decision card at 03:46 UTC to build the workflow in a draft pull request. This record gives their content in English; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-DEVOPS-007 (first round at a major step by ChatGPT, on the branch of step 7 when this record was written), whose points 9 and 11 it changes as said below; [TFAI-DEC-DEVOPS-005](TFAI-DEC-DEVOPS-005.md) (independent reviewer); [TFAI-DEC-DEVOPS-006](TFAI-DEC-DEVOPS-006.md) (place of the tests).

## Approved decision

1. Round 1 at a major step stays with ChatGPT. The request names the model the Owner wants (GPT-6.2 Sol, high); ChatGPT may not follow it, so the record notes the model that it reports.
2. If ChatGPT returns no result, because its allowance is used up or for another reason, the Claude API does round 1.
3. Rounds 2 and 3 are done by the Claude API. They look only at the corrections, not at everything again.
4. When nothing blocking is left, the review ends. Three rounds happen only when there are problems.
5. The API only reviews. All tests stay on GitHub as they are.
6. No spending limit is set up for it. When the credit of the API is used up, the API review stops. Then a Claude session with Sonnet does the round, as in TFAI-DEC-DEVOPS-005.
7. The workflow is first put into a draft pull request. Merging it and its first use each need the Owner's own word.

## What changes in the earlier records

8. TFAI-DEC-DEVOPS-007, point 9: the later rounds move from a Claude session to the Claude API; the session stays as the way out of point 6. Point 11: a missing answer of ChatGPT no longer ends in NOT_EXECUTED only; the API does the round.
9. Unchanged: at most three rounds for a pull request; only loss of data, wrong amounts or results and security holes are corrected; the rest is recorded with its effect; after the last round open points go to the Owner; the Owner approves every step, merge and go-live.

## How it is carried out (builder's design, told to the Owner)

10. `.github/workflows/api-review.yml` starts only by hand and only from main. No pull request, comment or schedule can start it. A change of its triggers needs a new decision of the Owner.
11. The run names the pull request, its exact head commit, the round and, from round 2, the last reviewed commit and the findings that were corrected. `tools/review_api.py` refuses a commit that is not the head, a pull request from a fork, a fourth round, a round that is already complete, and a further round after one without a blocking finding.
12. Model and effort: Claude Sonnet 5.6 at high, as in TFAI-DEC-DEVOPS-005. No other model takes its place inside the workflow: a part that is refused, cut off or answered by another model makes the round INCOMPLETE, and that never counts as passed.
13. Left out of the review, and named in the comment: documents and records, tests and test data, translations, generated fonts and binary files.
14. The result is one comment of the workflow on the pull request: commit, model reported by the API, use of tokens, findings, and what was not reviewed. The whole result is a file of the run, kept for 90 days. A quotation that is not in the reviewed file is marked.
15. Security: no API key exists. GitHub gives the run a short-lived identity, and the API accepts it under the rule that the Owner set up (Workload Identity Federation). The four identifiers are secrets of the repository and stand in no file. The job that calls the API cannot write to the repository; the job that writes the comment cannot call the API. The reviewed code is read with git and never run.
16. The repository is public, so the reviewed code is public already. The comment is public too, and so is a security finding in it. That was the same with the reviews of the earlier steps.
17. The mode `count` only counts the tokens of a round. It costs nothing and writes no comment.

## Before the first use (Owner)

18. After the merge, narrow the rule in the Claude Console to this repository on the branch main and to the scope for inference, and see that automatic reload of credit is off.
19. First run in the mode `count`, then a review when the Owner allows it.

State when this record was written: the sign-in and one short request were tried on GitHub on 2027-01-02 (run 53242345121, passed). The workflow itself is NOT_EXECUTED, because it can run only from main.
