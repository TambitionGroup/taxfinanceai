# REVIEW-RECORD TFAI-NEXT7-REV-CHATGPT-001

Header by the builder under section 3 of [REVIEW_EXCHANGE_PROTOCOL.md](../REVIEW_EXCHANGE_PROTOCOL.md). The bodies below it are the words of the reviewer, byte for byte, each between two marks.

| Field | Value |
|---|---|
| Request | [TFAI-NEXT7-REV-CHATGPT-001.request.md](../requests/TFAI-NEXT7-REV-CHATGPT-001.request.md), started on 2027-01-02T12:06:54Z by the comment https://github.com/TambitionGroup/taxfinanceai/pull/110#issuecomment-8306445364 |
| Reviewer | `chatgpt-codex-connector[bot]` (Codex, the GitHub integration of ChatGPT) |
| Commit reviewed | `59ec06693eec10e931974b2e10dc1a6d913a9857` (pull request #110) |
| Received | 2027-01-02T12:12:51Z, about six minutes after the request |
| Model | Wanted: GPT-6.2 Sol, level high. Reported by ChatGPT: **not reported** |
| Form | **Not the form that was requested.** The answer has no line `REVIEW-RECORD`, no table of the areas that were finished, read in part or not reached, and no verdict |
| Coverage | **Unknown.** An area without a finding here is not shown to be free of faults |
| Findings | 2: P1 and P2 in the reviewer's own marks |

| Part | Address | SHA-256 of the body |
|---|---|---|
| Review | https://github.com/TambitionGroup/taxfinanceai/pull/110#pullrequestreview-6589945906 | `42a872664844f03c20891fc185f52a296272fa53ead05b568da1cda29d765c55` |
| Comment 1, `banking/sql/dividend_act.sql` line 281 | https://github.com/TambitionGroup/taxfinanceai/pull/110#discussion_r5122309303 | `84a8bb4fe5f8a5dd95db73ecb8b98bbb44d1784ee784e6179c6d28b95d3030a3` |
| Comment 2, `banking/sql/report_book.sql` line 57 | https://github.com/TambitionGroup/taxfinanceai/pull/110#discussion_r5122309310 | `c28451ec9eea6c8ee284dd76c391fbf275267ade46e3113f9bc9b9a01273720e` |
| Status comment of the reviewer | https://github.com/TambitionGroup/taxfinanceai/pull/110#issuecomment-8306450782 | `517a6cfca2ac4fa2a17ecb35598876219f141cdf9f7f9e9c92e4aa68eef6999d` |

## Review

<!-- BEGIN BODY review -->
<!-- codex-review-receipt:v1 -->


### 💡 Codex Review

Here are some automated review suggestions for this pull request.

**Reviewed commit:** `59ec06693e`
    

<details> <summary>ℹ️ About Codex in GitHub</summary>
<br/>

[Your team has set up Codex to review pull requests in this repo](https://chatgpt.com/codex/cloud/settings/general). Reviews are triggered when you
- Open a pull request for review
- Mark a draft as ready
- Comment "@codex review".

If Codex has suggestions, it will comment; otherwise it will react with 👍.


</details>

<!-- codex-review-turn:d29b6c90a306b92b1e670352b83e5dcfa8efcfb89899f1ac5bed0c0ef014ec0c:findings -->
<!-- END BODY review -->

## Comment 1, `banking/sql/dividend_act.sql` line 281

<!-- BEGIN BODY c1 -->
**<sub><sub>![P1 Badge](https://img.shields.io/badge/P1-orange?style=flat)</sub></sub>  Recheck the available GRIP before declaring an eligible dividend**

If two eligible dividend plans are accepted before either is declared, each can pass the GRIP check in `tfai_dividend_read` against the same available balance. For example, with $8,000 of confirmed GRIP and sufficient earnings and cash, accept two $8,000 plans, then declare both. The DECLARE path recalculates the three solvency limits but never rechecks GRIP, and `tfai_dividend_declare` records both as ELIGIBLE without a warning. This produces $16,000 of eligible dividends against the $8,000 pool, even though accepting a new plan after the first declaration would reject it. Revalidate the designation against the remaining GRIP under the existing lock before recording the declaration, with explicit handling if an already-signed resolution exceeds it.

Useful? React with 👍 / 👎.

<!-- codex-code-review-finding:v1 -->
<!-- END BODY c1 -->

## Comment 2, `banking/sql/report_book.sql` line 57

<!-- BEGIN BODY c2 -->
**<sub><sub>![P2 Badge](https://img.shields.io/badge/P2-yellow?style=flat)</sub></sub>  Include zero-tax manual sales in the sales-tax report**

When a person records money received with the explicit option “A sale without GST/HST” (`tax: "0"`), the booking has no nonzero `hst`, so this predicate excludes it from `tfai_rpt_taxed`. The sales-tax report obtains its sales bases through an inner join to that function and consequently omits the sale entirely. For example, a $100 zero-tax manual sale contributes $100 to the GST/HST draft through `tfai_booking_sales`, but contributes nothing to the report's sales-without-tax row or sales total. Include explicitly marked zero-tax sales and preserve the distinction from receipts marked “Not a sale,” so the report and draft agree.

Useful? React with 👍 / 👎.

<!-- codex-code-review-finding:v1 -->
<!-- END BODY c2 -->

## Status comment of the reviewer

<!-- BEGIN BODY summary -->
<!-- codex-pull-request-review-summary -->
<!-- codex-review-state:v1 {"code_review":{"commit_sha":"59ec06693eec10e931974b2e10dc1a6d913a9857","has_any_findings":true,"has_unresolved_findings":true,"status":"completed"},"security_review":{"commit_sha":null,"has_any_findings":null,"has_unresolved_findings":null,"status":null}} -->

<details>
<summary><strong>Codex Review Summary</strong>: ✅ Completed</summary>

This comment shows the latest Codex review activity on this pull request.

| Review | Status | Commit | Review trigger |
| --- | --- | --- | --- |
| 📝 **Code Review** | ✅ **Completed** <relative-time datetime="2027-01-02T12:12:54.079352Z">2027-01-02T12:12:54.079352Z</relative-time> | `59ec066` | Manual request |



<details> <summary>ℹ️ About Codex in GitHub</summary>
<br/>

[Your team has set up Codex to review pull requests in this repo](https://chatgpt.com/codex/cloud/settings/general). Reviews are triggered when you
- Open a pull request for review
- Mark a draft as ready
- Comment "@codex review" or "@codex security review".

Codex reacts with 👀 while any review is running, comments if it has suggestions, and reacts with 👍 once all reviews finish with no findings.

</details>

</details>
<!-- END BODY summary -->
