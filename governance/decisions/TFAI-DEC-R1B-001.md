# TFAI-DEC-R1B-001 — R1b split; coding authorization for WP-04, WP-05 and WP-06; first release together with R1a

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-19 (America/Toronto)
Authority: The Product Owner's choice on a decision card in the TaxFinanceAI project thread, 2026-12-20 01:14 UTC: option 1 of 3, "Reconciliation first, authorize WP-04/05/06" (recommended), answering "Build the bank and Wave reconciliation first (WP-04/05/06), then go live together with R1a?". Its stated consequence: "Record the decision to split R1b and authorize these three work packets (synthetic data, no production change, no cost); I start with the WP-04 plan." The other options were "Full R1b as in the roadmap" (authorize WP-04 to WP-11, release everything together with R1a) and "Pause". The card was written in Chinese; this record gives it in English. It transcribes that choice; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it.
Related: TFAI-DEC-REBASELINE-001 (D-12 release order), TFAI-DEC-BASELINE-V1-001 (baseline v1.0 at `fa60bab`; D-13), TFAI-DEC-R1A-002 (WP-02 and WP-03), TFAI-DEC-R1A-003 (FU-15 correction draft deferred to R1b with FU-18), Release Roadmap TFAI-ROADMAP-001 rev 0.7 (§1 item 7, §2 R1), R1 work-packet plan TFAI-R1-WPP-001 rev 0.2 (§2 sequence, §3 WP-04, WP-05, WP-06), `governance/DEVOPS.md` ("Independent review by phase").

## Background

All R1a work packets (WP-00, WP-01, WP-09a, WP-02, WP-03) are on main since PR #60 (merge `11e2f02`, 2026-12-20 01:04 UTC). The R1a release record, deployment and acceptance were still open.

On 2026-12-20 01:10 UTC the Owner stated that R1a alone gives him nothing he can use: his first use of the product is reconciling the company's bank and card statements with the Wave ledger. In the work-packet plan (§2) that capability is:

- bank and card reconciliation: WP-05 (FU-17, FU-19), which depends on WP-03 (done) and WP-04 (Yearly-Intake, fiscal periods, opening baselines);
- the Wave side: WP-06 (FU-18, ledger snapshots including the `GL_DETAIL` export of LED-010, comparison, correction and re-import), which depends on WP-03 only.

WP-07 (AI handoff), WP-11 (compliance calendar), WP-08 (PWA), WP-09b (final recovery drill) and WP-10 (end-to-end regression) are not on that path. The shortest path to "bank and Wave agree" is therefore WP-04, then WP-05 and WP-06: 36 requirement rows (WP-04 13, WP-05 15, WP-06 8) out of the 82 rows of R1b.

Asked whether to wait for the whole of R1b instead, the Owner was advised that the staged path is safer: real statement and export formats surface earlier and at a smaller scope (the R1a real-Drive check found, for example, that Google's CSV export uses CRLF line ends, which no local stand-in showed), each production change is smaller, and the PWA is designed after real use. He then chose option 1.

## Approved decision

1. **R1b is split into two parts.**
   - **R1b part 1** = WP-04 (Yearly-Intake, coverage, opening balances and tax history), WP-05 (banking, reconciliation and supplier documents) and WP-06 (external ledger). Order: WP-04 first; WP-05 after WP-04; WP-06 after WP-03, in parallel with WP-05 where useful.
   - **R1b part 2** = WP-07, WP-11, WP-08, WP-09b and WP-10, in the order of the work-packet plan. Part 2 is not authorized by this decision.
2. **WP-04, WP-05 and WP-06 are authorized** for functional and detailed design, implementation, unit testing and defect correction. The terms of D-13 apply unchanged: synthetic data only; no production change, production data access, deployment or new cost. QA runs on the synthetic QA Neon project, the QA Worker and the QA Drive remain Owner-run steps, asked for when a packet needs them.
3. **One feature branch and one draft pull request per packet**, with builder evidence; the Owner merges each with a merge commit after Claude's explicit merge instruction.
4. **Independent review** follows the Owner's rule of 2026-12-18 ("Independent review by phase", `governance/DEVOPS.md`): Claude decides when ChatGPT reviews and writes the prompt; at the latest, one phase review covers WP-04, WP-05 and WP-06 before the release in point 5.
5. **R1a and R1b part 1 go to production as one release** (one release record, one deployment, one acceptance; production changes once). The release still needs its own Owner decision: this record authorizes no deployment. Its gates are those of the roadmap and DEVOPS policy: release record (OPS-007) with the pre-deployment evidence of both parts, a restore drill with the WP-09a backup and recovery steps, a rollback plan, the phase review of point 4, and the R0 data upgrade rehearsed on the QA Neon project. The acceptance covers the R1a scenarios and those of R1b part 1, each listed separately.
6. **Use after that release** is through the AI hosts (Claude and ChatGPT over MCP) and the existing web views, as with R0 today. The PWA (WP-08) comes with part 2. The Owner provides the Wave exports (general ledger detail, trial balance) through the Drive intake; reading Wave through its API stays CONDITIONAL (FSD 1.0 FU-18).
7. **The correction draft deferred by TFAI-DEC-R1A-003** is delivered with FU-18, which is WP-06, so it falls in part 1.

## Deviation from the release roadmap

The Release Roadmap rev 0.7 (§1 item 7 and §2 "R1") and decision D-12 make R1a and R1b separate releases, each with its own authorization, release record, deployment and acceptance. This decision changes that, by the Owner's choice, as follows:

- R1a is not released on its own; it is released with R1b part 1 (point 5).
- R1b becomes two releases (part 1 with R1a; part 2 later), each with its own release record, deployment and acceptance.

The roadmap and the work-packet plan are approved v1.0 documents and keep their wording and bytes; README_DOCS states this deviation and points here. Requirement content, the functional design and the acceptance criteria are unchanged; only the grouping of packets into releases changes.

**Consequences accepted with the decision:**

- The first production change carries more than R1a alone: R1a plus 36 requirement rows.
- The full 18-step recovery drill (WP-09b) and the end-to-end regression scenario (WP-10) come only with part 2; the first release relies on the WP-09a backup and recovery steps already tested on the QA Neon project and on the release gates of point 5.
- Two release cycles instead of one for R1b (gates, QA run, production upgrade), mostly builder work.

## Definition of ready

Before each packet starts, every requirement it carries has a specific acceptance criterion (input, action, expected result, negative case) in FSD 1.0 Part D (`docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv`). Checked on 2026-12-20 for all 36 rows of WP-04, WP-05 and WP-06: each has a pass and a negative criterion. A gap found later is closed in the FSD first and reported in the packet's build note.
