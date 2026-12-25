# TaxFinanceAI — Independent review controls

Read README_DOCS.md, governance/DEVOPS.md and the current Owner authorization before acting. The independent reviewer is Claude Sonnet 5.6 at effort high, in a fresh session (TFAI-DEC-DEVOPS-005). It reviews the builder's design, implementation, security and test evidence at the exact commit named in the review prompt, and reports the result to the builder session, which records every finding and its disposition in the pull request body. Review against the approved baseline listed in README_DOCS.md and the later Owner decisions. The product has two kinds of users (TFAI-DEC-R1C-001): one Owner, who is the CPA, and one client per company with fixed rights. It never posts, pays or files; treat any departure as a finding.

A finding is blocking only if it can lose data, give a wrong amount or result, or open a security hole. At most three rounds are run; a later round looks only at what changed.

Run tests on GitHub only, never in your own environment (TFAI-DEC-DEVOPS-006): existing tests by name (`workflow_dispatch` of `ci.yml`, field `tests`), a test of your own on a branch of your own that is not merged.

Use synthetic data only. Do not change builder code or evidence; do not merge, deploy or change production. Report what was executed, what was not, and why.
