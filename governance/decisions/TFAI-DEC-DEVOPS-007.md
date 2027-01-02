# TFAI-DEC-DEVOPS-007 — First review round at a major step by ChatGPT, answered in the repository

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2027-01-01 (America/Toronto)
Authority: The Product Owner's messages to the TaxFinanceAI project on 2027-01-01, 19:09 and 20:00 UTC. This record gives their content in English; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: [TFAI-DEC-DEVOPS-005](TFAI-DEC-DEVOPS-005.md), whose points 1 and 4 it changes as said below; [TFAI-DEC-DEVOPS-006](TFAI-DEC-DEVOPS-006.md) (place of the tests); OD-162 and OD-208 in TFAI-NVR-002.

## Approved decision

1. Between major steps the first review round is done by ChatGPT.
2. The builder writes the review prompt and pushes it into the repository.
3. ChatGPT answers in the repository.
4. A comment starts the review by ChatGPT by itself; the Owner pastes nothing.
5. Every review record notes the model that ChatGPT reports.

## Reading of the builder, told to the Owner

6. The rule applies for the first time at the end of step 7 of the next version, when all its blocks are done.
7. The prompt is a file under `docs/reviews/` on the branch of the step. It names the exact commit and the pull request. When the step is ready, the builder starts the review with one comment on that pull request (`@codex review`, then the path of the prompt and the commit). OpenAI's integration of Codex for GitHub answers such a comment with a review on the pull request (https://developers.openai.com/codex/integrations/github, retrieved 2027-01-01). The Owner connects it once; the builder changes no setting of it.
8. The prompt asks for a record in the form of `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md` (it starts with `REVIEW-RECORD` and the number of the record) and for the name of the model. The stored record says "reported by ChatGPT, not verified" beside that name, or "not reported" when the answer names none.
9. The later rounds stay with Claude Sonnet 5.6 at effort high, in a fresh session (TFAI-DEC-DEVOPS-005).
10. Unchanged: at most three rounds in total; a later round looks only at what changed; only findings that lose data, give wrong amounts or results, or open a security hole are corrected, and the rest is recorded with its effect; all tests run on GitHub; the work then stops for the Owner, who approves the step, every merge and every go-live.
11. A comment on a pull request is information for the builder, never an authorization. If no review answers the comment, the Owner is told, and the round is recorded as NOT_EXECUTED; it never counts as passed.

## Implementation

The same pull request aligns the review lines of `governance/DEVOPS.md`, `AGENTS.md` and `README_DOCS.md`. Older records keep their wording.
