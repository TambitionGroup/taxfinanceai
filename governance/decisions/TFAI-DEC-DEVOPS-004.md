# TFAI-DEC-DEVOPS-004 — Quick tests while building, the full suite before a merge

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-25 (America/Toronto)
Authority: The Product Owner's written rule on testing, sent to the TaxFinanceAI project with the Owner's consent on 2026-12-25 14:08Z, with the instruction to change the decision and the settings of `ci.yml` accordingly. This record transcribes that rule and states how it is carried out; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Replaces: points 1 and 5 (triggers only) of [TFAI-DEC-DEVOPS-003](TFAI-DEC-DEVOPS-003.md), which recorded the automatic CI decided on 2026-12-16. Its points 2, 3 and 4, the runner type and the cost rule of point 5 stay in force. The text of that record is not changed.

## Reason

Testing too often slows the work down and uses GitHub Actions minutes. From 2026-12-16 to the morning of 2026-12-25 `ci.yml` ran 633 times (13,341 minutes by the Owner's count). The builder's check of the run list: 633 runs, of which 200 were cancelled; 287 of 345 tested commits ran twice, once for the push and once for the pull request.

## The Owner's rule

1. The full suite does not run after every single change. Corrections are collected, for example about ten, then the full suite runs once; what it finds is corrected together and tested again.
2. In daily work each change runs only the quick part: the tests related to the change, finished in a few minutes.
3. The full suite runs once before a merge, or once each night. That the full suite must pass before a merge does not change.
4. A pull request in the draft stage does not run the full suite.

## How it is carried out (builder's detail)

| Event | What runs |
|---|---|
| Push to a branch without a pull request | Nothing |
| Draft pull request: opened, or a push to it | `quick`: the tests related to that push, chosen by `tools/select_tests.py` |
| Pull request marked ready for review, or a push while it is ready | `full`: the whole suite; a newer push replaces the running one |
| Pull request set back to draft | Nothing new; a running `full` is stopped |
| Merge to main | Nothing |
| Each night, 02:17 in Toronto (03:17 in summer) | `full` on main, unless that commit already passed a full run at night or by hand |
| By hand (`workflow_dispatch`) | `full` on the chosen branch |

1. GitHub does not merge a draft. Every merge therefore goes through "ready for review", which starts the full run of the last commit. The builder asks for a merge only when `full` is green on the exact head commit; a green `quick` is never given as a reason to merge.
2. The builder keeps a pull request in draft while collecting corrections, marks it ready when the batch is complete, and sets it back to draft before correcting what the full run found.
3. `quick` takes four guard files and the test files that belong to the change, up to a time budget. Its log lists what it chose, why, and every related file that it left for the full run. It can miss a side effect; the full run is there for that.
4. Several pull requests merged on one day are tested together by the night run. A commit to be released needs a passed `full` run on that exact commit, at night or by hand.
5. Results stay builder evidence only (TFAI-DEC-DEVOPS-003 point 2).

## Limits

- This is a rule of work, not a lock: main has no branch protection on GitHub (checked 2026-12-25).
- A pull request that conflicts with main starts no run on GitHub until the conflict is solved.
- A branch that still holds the former `ci.yml` keeps its full run on every push until main is merged into it.
