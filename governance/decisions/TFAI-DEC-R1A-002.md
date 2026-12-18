# TFAI-DEC-R1A-002 — Coding authorization for WP-02 and WP-03 of R1a

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-18 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-18 13:14 UTC: "Authorize WP-02 and WP-03", the recommended option, answering "Authorize WP-02 and WP-03 to finish the R1a build?". This record transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-REBASELINE-001 (D-12 release order, D-13 first coding authorization), TFAI-DEC-BASELINE-V1-001 (baseline v1.0 at `fa60bab`), R1 work-packet plan TFAI-R1-WPP-001 rev 0.2 (§2 sequence, §3 WP-02 and WP-03), TFAI-DEC-DEVOPS-003 (automatic CI), `governance/DEVOPS.md` ("Independent review by phase").

## Background

D-13 authorized WP-00, WP-01 and WP-09a of R1a. All three, with their review corrections and the corrections of the R1a phase-end review TFAI-RR-R1A-PHASE-001, are on main since PR #58 (merge `392d68b`, 2026-12-18 12:37 UTC). The work-packet plan ends R1a with WP-02 (on-demand intake) and WP-03 (extraction, dependencies and exceptions). WP-03 also closes the Owner-recorded deviation WP01-REV-001 (verbatim CSV, NFR-020) before R1a acceptance.

## Approved decision

1. WP-02 and WP-03 of R1a are authorized for functional and detailed design, implementation, unit testing and defect correction, in the plan's order: WP-02, then WP-03.
2. The terms of D-13 apply unchanged: synthetic data only; no production change, production data access, deployment or new cost. QA runs on the synthetic QA Neon project and the QA Worker remain Owner-run steps.
3. Each packet is delivered as its own feature branch and draft pull request, with builder evidence; the Owner merges each with a merge commit after Claude's explicit merge instruction.
4. Independent review follows the Owner's rule of 2026-12-18 ("Independent review by phase", `governance/DEVOPS.md`): Claude decides when ChatGPT reviews and writes the prompt; at the latest, one phase review covers WP-02 and WP-03 before the R1a release.
5. The R1a release record, deployment and acceptance are not part of this authorization and need a separate Owner decision.
6. Steps in the Owner's Google account (for example the QA K4 script update and a synthetic Drive tree for WP-02) are the Owner's own steps, asked for when the packet needs them.

## Definition of ready

Before each packet starts, every requirement it carries has a specific acceptance criterion (input, action, expected result, negative case) in FSD 1.0 Part D (`docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv`). A gap is closed in the FSD first and reported in the packet's build note.
