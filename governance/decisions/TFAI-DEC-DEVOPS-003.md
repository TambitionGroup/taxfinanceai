# TFAI-DEC-DEVOPS-003 — Automatic CI on every push and pull request

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-18 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-18 04:46Z: "Keep automatic CI, change the documents", the recommended option, answering finding R1A-REV-004 of the R1a phase-end review TFAI-RR-R1A-PHASE-001. This record transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-DEVOPS-001, TFAI-DEC-DEVOPS-002; PR #50 (merged 2026-12-16, `dbd9b53`), which made `.github/workflows/ci.yml` run on every push and pull request; review finding R1A-REV-004.

## Background

Since PR #50, `.github/workflows/ci.yml` runs the full test suite on every push and pull request (and on manual dispatch); its header records the Owner's decision of 2026-12-16. The written controls still said the opposite: `governance/DEVOPS.md` ("GitHub-hosted CI is optional and never automatic"; "No auto merge, auto deploy or auto PR testing"), `CLAUDE.md` (no "trigger CI" without authorization), the note on DEVOPS in `README_DOCS.md` ("CI never automatic") and the pull request template ("No ... automatic CI"). The phase-end review recorded the conflict as R1A-REV-004 and left the choice to the Owner.

## Approved decision

1. `ci.yml` runs the full test suite automatically on every push and every pull request, on standard GitHub-hosted runners only, which are free for this public repository. It uses synthetic data, a disposable PostgreSQL 17 service and no secrets, cloud resources or deployment.
2. Automatic CI results are builder evidence only. They are never independent review or testing (CP-02 to CP-05) or acceptance (CP-06), and they are not recorded as an evidence environment of `tools/release_evidence.py`; a build note may cite a CI log excerpt as builder evidence.
3. The Owner's checkpoint workflow (`manual-ci.yml`, `workflow_dispatch` only) is unchanged: only the Owner dispatches it, for CP-03 or CP-05.
4. There is still no automatic merge, deployment, release or publication.
5. A change of the triggers or of the runner type, or any cost (for example if the repository becomes private again and Actions minutes count against an allowance), needs a new Owner decision before it takes effect.

## Implementation

The same pull request aligns `governance/DEVOPS.md` (Testing and cost), `CLAUDE.md`, the DEVOPS note of `README_DOCS.md` and `.github/pull_request_template.md` with this decision. No workflow file changes.
