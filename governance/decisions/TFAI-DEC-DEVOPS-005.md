# TFAI-DEC-DEVOPS-005 — Independent review by Claude Sonnet 5.6 at effort high

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-25 (America/Toronto)
Authority: The Product Owner's spoken decision, sent to the TaxFinanceAI project with the Owner's Allow on 2026-12-25 14:49 UTC. This record transcribes it; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: the Owner's rule of 2026-12-18 on review by phase (`governance/DEVOPS.md`), which it changes in the points below.

## Approved decision

1. Independent reviews are no longer sent to ChatGPT. They are done inside Claude by another model: Sonnet 5.6 at effort high. The Owner copies nothing between hosts.
2. The independent review of PR #98 follows the same way.
3. Unchanged: at most three rounds; only findings that lose data, give wrong amounts or results, or open a security hole are corrected; the rest is recorded for the next version; the Owner approves every merge and every go-live.
4. If Sonnet 5.6 at effort high cannot be started, the Owner is told. No other model takes its place.

## Implementation

The same pull request aligns the review lines of `governance/DEVOPS.md`, `AGENTS.md` and `README_DOCS.md`. Independent tests (CP-03, CP-05) are read the same way: the reviewer runs them in an isolated copy, or the Owner dispatches `manual-ci.yml`. ChatGPT stays a supported AI host of the product; that is not touched. Older records keep their wording.
