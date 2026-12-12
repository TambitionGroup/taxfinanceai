# TaxFinanceAI — Engineering Responsibility Matrix (proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ERM-001 |
| Revision | 0.3 PROPOSED (2026-12-12): rows for R1 work packets, nightly backup and Drive disaster recovery (OD-054…OD-056), and the commit-bound evidence record (CX-17). Earlier: 0.2 rows for OD-040, OD-048, OD-049 and OD-051 |
| Basis | Owner directives OD-011, OD-021, OD-022, OD-040, OD-048, OD-049, OD-051 (Owner Directive Register); reviewer guidance TFAI-RR-S1-REV-001 §26 (advisory) |
| Status | PROPOSED; in effect for this re-review as far as the Owner's directives already state it |

## 1. Principle

Claude does all routine engineering. ChatGPT reviews and tests independently. The Owner makes business decisions, gives authorizations and accepts results. The Owner is not asked to:
- run commands;
- move documents between AIs (except the one prompt that starts each review round);
- prepare test data or run tests;
- troubleshoot;
- copy review records;
- maintain the repository.

## 2. Matrix

R = responsible (does it), I = independent review or test, A = accountable decision, – = no role.

| Activity | Claude | ChatGPT | Owner |
|---|---|---|---|
| Requirements elaboration, functional design, technical design | R | I | A for material business choices |
| Architecture changes | R | I | A when cost, risk or scope changes |
| Code, migrations, Skill documents, tool schemas | R | I (code review at exact commit) | – |
| Synthetic fixtures and test data | R | I | – |
| Builder tests (unit, rule, Skill contract, isolation, integrity, regression, end-to-end) | R | – | – |
| Independent tests through tools in the review environment, and review of builder evidence | – | R | – |
| CPA oracle for tax and payroll tests (AT-041…AT-046) | Prepares the fixture structure | Reviews | A: arranges or approves the CPA source when due |
| Defect correction and retest | R | I (delta review) | – |
| Backups, restore drill, recovery evidence | R (builds and builder-tests the recovery path) | R (executes the independent test-environment drill, OD-040; or records BLOCKED/NOT_EXECUTED) | A only for restore into production |
| Release preparation, release notes, RTM update | R | I | – |
| R1 work packets WP-00…WP-10: design detail, code, builder tests, evidence record per packet (TFAI-R1-WPP-001) | R | I (review of each packet at its exact commit) | A: coding authorization; packet acceptance |
| Nightly backup to Drive, retention 14/8/12/7, single staged set in Neon (TFAI-BDR-S3-001) | R (builds, monitors, fixes) | I | I; A only for a change of retention or a paid service |
| Full disaster recovery from Drive (18-step runbook) | R (builds the runbook and `tfai-recover`, runs test-environment drills) | R (independent drill when asked) | A for any recovery into production; performs the account-holder steps |
| Commit-bound evidence record per packet and release (CX-17) | R (produces) | R (checks against the exact commit) | I |
| Merge to main and production deployment | R (after authorization) | Verifies afterwards | A: authorization |
| Production checks after deployment | R | I | – |
| Usage-issue triage and fixes (R0 maintenance) | R | I | A per fix authorization |
| Issue log: detection, analysis, workaround, fix, test, closure (OD-049) | R | I (verifies closures it is asked to) | I; A only for material scope or cost |
| Dynamic AI instruction file maintenance (OD-048) | R (routine edits, no per-edit approval) | R when working as the AI host | A only for material scope, financial rules or authorization |
| Routine testing, maintenance and upgrades, failure evidence kept (OD-051) | R | R for independent verification and release-readiness within its tools | A only for account-holder steps, business decisions, material scope/cost, production/release |
| Financial approvals inside the product (Owner Gate) | No authority | No authority | A (or the CPA on its recorded basis) |
| Posting in the ledger, payments, filings | No authority | No authority | A, performed by the operator |
| Business acceptance of a release | Prepares evidence | Recommends | A |

## 3. Review round protocol (OD-022)

1. Claude commits the work, opens or updates the PR, and posts a `REVIEW-REQUEST <record id>` comment. The comment names the exact commit, the documents, the access granted and the complete prompt.
2. Claude gives the Owner one short prompt to paste into ChatGPT. **This is the single Owner gate of the round.**
3. ChatGPT reads the PR and the files at the exact commit, reviews, runs what it can through tools, and posts `REVIEW-RECORD <record id>` on the PR.
4. Claude stores the record byte-for-byte under `docs/reviews/independent/`, answers each finding with `REVIEW-RESPONSE`, and commits corrections.
5. If a new round is needed, it starts again at step 1.

Inside a round nothing goes through the Owner. Because ChatGPT records appear under the Owner's account, the builder identifies a reviewer record by its `REVIEW-RECORD <id>` header and content, never by the account alone. If ChatGPT cannot write to GitHub, the Owner posts its record unchanged. This fallback is in the existing protocol (`docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md`).

**Stage 1 closure (OD-034).** REV-003 was the final Stage 1 review round. Revision 0.4 was not independently reviewed; it is recorded as such in the Stage 1 Completion Record. Later stages use the same round protocol.

## 4. What each AI can execute (practical limits)

| Capability | Claude (Claude Code in a cloud or local environment) | ChatGPT Chat |
|---|---|---|
| Read and comment on GitHub | Yes | Read access demonstrated (REV-001, REV-002 read the PR at exact commits). Comments appear under the Owner's GitHub account (REV-002 was posted as walter-luo), so the posting identity is not distinguishable from GitHub data; the record ID and content identify the reviewer. Write path to be confirmed in Stage 3 |
| Run shell, git, tests, migrations | Yes | No |
| Call TaxFinanceAI tools | Yes | Yes, through the connector |
| Scheduled or unattended jobs | Yes, where authorized | No |
| Hold credentials | Only through platform secret stores | No |

**Consequence:** any procedure that needs a shell belongs to Claude. ChatGPT's independent testing is limited to review at an exact commit and tool calls against the review environment (OPS-006). Evidence states which of the two produced it.

## 5. Escalation to the Owner

Claude escalates only:
- material business or scope decisions;
- authorizations: release start, merge and deploy, production data change, restore into production;
- cost or paid services;
- conflicts that the directives do not settle;
- significant production risk or incidents;
- identity, consent and sign-in steps that only the Owner can perform.

## 6. Evidence rules

- Every test claim names the exact commit, the environment and the run. Tests not run are NOT_EXECUTED, BLOCKED or NOT_INDEPENDENTLY_VERIFIED.
- Builder evidence (Claude) is never presented as independent verification. Only a ChatGPT record closes a ChatGPT finding. Only the Owner accepts.
- No real client data, credentials or private workspace identifiers in Git, issues or PR comments.
