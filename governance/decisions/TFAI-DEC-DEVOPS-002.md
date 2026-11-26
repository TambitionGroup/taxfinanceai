# TFAI-DEC-DEVOPS-002 — Integration and Acceptance Separation

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Explicit Product Owner confirmation (`#`) of Alternative B and the PR #1 integration disposition in the TaxFinanceAI project conversation. This record transcribes that authorization; it is not a new approval or a cryptographic signature.
Change proposal: TFAI-CR-DEVOPS-001 / 1.0 (Alternative B)
Related: TFAI-DEC-DEVOPS-001 V1.0–V1.2; TFAI-MVP-REV-CLAUDE-003, O-1.

## Approved decision

1. Define main as a controlled integration branch for governance, approved design baselines and explicitly Owner-authorized product integration commits. Integration before CP-06 is permitted only in the private synthetic-data development environment.
2. Distinguish implementation, builder testing, integration, independent review, independent testing, acceptance and release. Integration does not imply acceptance.
3. Every future product merge requires separate explicit Owner authorization for the exact revision. This is a governance rule, not automatic permission to merge.
4. Independent review and testing, and required corrections and retesting, remain mandatory before CP-06. Owner acceptance binds the exact commit and evidence.
5. Release or deployment requires separate explicit authorization of an accepted revision. No production data, public release, deployment, new costs, paid AI calls or unauthorized development follow from this decision.

## PR #1 historical integration disposition

The Owner now explicitly approves the treatment of PR #1 as an integration without acceptance, and ratifies retaining that exact historical integration in main under the approved policy. This is a subsequent decision, not evidence of contemporaneous merge authorization.

| Field | Value |
|---|---|
| Repository | walter-luo/taxfinanceai |
| PR | [#1](https://github.com/walter-luo/taxfinanceai/pull/1) |
| Scope | DEV-06A Sprint 01, B-01 through B-03 |
| Merged source commit | `73f9f489c17d0e8a7d3b33d28863edb61483aefe` |
| Integration commit | `cf8e1a8c1586fa98bfc1a22739fb8766e8083a4c` |
| Actual merge time | 2026-11-26T12:03:43Z |
| CP-01 | IMPLEMENTED; TESTED_BY_BUILDER |
| Integration | INTEGRATED — Owner-approved disposition; NOT_ACCEPTED |
| CP-02 | INTERIM_STATIC_REVIEW_CORRECTIONS_REQUIRED; not complete |
| CP-03 | NOT_EXECUTED |
| CP-06 | NOT_ACCEPTED |

At the time of the merge, TFAI-DEC-DEVOPS-001 V1.0 prohibited product merge and the then-current DEVOPS policy prohibited unaccepted product code in main. Those historical records remain unchanged. The actual merge and the subsequent Owner disposition are recorded separately; no retrospective claim of prior approval is made.

The QA checkpoint at `qa/sprint-01:governance/checkpoints/sprint-01.json` (blob `48228ab680f00c9374d2193d14f4af16ff870164`) records OWNER_CHECKPOINT_BLOCKED_BASELINE, ten open QA findings (QA-S01-001 through QA-S01-010), interim static review and NOT_EXECUTED independent product tests. This decision resolves only the historical merge disposition (O-1). Baseline intake, independent review/testing, defects, checkpoint progression and acceptance are not closed by this decision.

## Implementation and boundaries

Implement the approved policy in governance/DEVOPS.md through a separate governance-only PR. Preserve TFAI-DEC-DEVOPS-001 and existing checkpoint evidence. No application, tests, configuration, workflow, BRS, Architecture or PR #3 changes are authorized by this decision. No merge, publication or CI execution is authorized here; governance PR integration requires explicit Owner authorization. The policy text becomes the repository main-branch policy upon that authorized governance integration.

The approved MVP scope, DEV-06A limit, synthetic-only restrictions, manual checkpoints, disabled AUTO mode and CAD 0 additional budget remain unchanged.
