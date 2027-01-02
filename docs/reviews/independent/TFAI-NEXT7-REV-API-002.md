# REVIEW-RECORD TFAI-NEXT7-REV-API-002

Header by the builder under section 3 of [REVIEW_EXCHANGE_PROTOCOL.md](../REVIEW_EXCHANGE_PROTOCOL.md). The body below it is the word of the reviewer, byte for byte, between two marks.

| Field | Value |
|---|---|
| Request | Round 2 of step 7, only the corrections after round 1 ([TFAI-NEXT7-REV-CHATGPT-001](TFAI-NEXT7-REV-CHATGPT-001.md)), by the workflow `api-review.yml` on main (TFAI-DEC-DEVOPS-008). The Owner chose this round on a decision card at 2027-01-02T14:25:54Z |
| Reviewer | Claude API, started on GitHub: run [53310459856](https://github.com/TambitionGroup/taxfinanceai/actions/runs/53310459856). The free count before it: run [53310339586](https://github.com/TambitionGroup/taxfinanceai/actions/runs/53310339586) |
| Commit reviewed | `6debc05eaae48fbcb8a6681ec738ec4da9e2f5c3`, compared with `59ec06693eec10e931974b2e10dc1a6d913a9857` (pull request #110) |
| Received | 2027-01-02T14:27:55Z |
| Model | Reported by the API: `claude-sonnet-5-6`, effort high |
| Coverage | The three program files that the corrections changed. Documents, tests and translations are left out by rule. Nothing else of step 7 was read in this round |
| Findings | None that blocks. Both findings of round 1: corrected |

| Part | Address | SHA-256 of the body |
|---|---|---|
| Comment | https://github.com/TambitionGroup/taxfinanceai/pull/110#issuecomment-8309039364 | `8e81c87f95d5cfcb9da111772a9dcd96c66bf1cbca8fd42d942b9a6057cf777f` |

## Comment

<!-- BEGIN BODY comment -->
<!-- api-review round=2 commit=6debc05eaae48fbcb8a6681ec738ec4da9e2f5c3 complete=yes blocking=0 -->
## Independent review by the Claude API, round 2 of at most 3

**No blocking finding. The review ends here; there is no further round.**

- Commit 6debc05eaae48fbcb8a6681ec738ec4da9e2f5c3, compared with 59ec06693eec10e931974b2e10dc1a6d913a9857
- Model reported by the API: claude-sonnet-5-6, effort high; 1 parts
- Tokens: 20,855 in (0 from the cache), 5,200 out
- [Run on GitHub](https://github.com/TambitionGroup/taxfinanceai/actions/runs/53310459856), started by walter-luo. No test was run by this review.

### Earlier findings

1. corrected: Recheck the available GRIP before declaring an eligible dividend (banking/sql/dividend\_act.sql, action DECLARE): two eligible plans that were accepted before either is declared each pass the GRIP check against the same balance; with 8,000 of confirmed GRIP both plans of 8,000 are recorded as ELIGIBLE without a warning. Revalidate against the remaining GRIP before recording the declaration, with e (DECLARE now rechecks GRIP for an ELIGIBLE plan on the resolution day. If the amount exceeds the remaining GRIP, it is recorded only when \`anyway\` is YES, which covers an already signed resolution. The view also no longer shows a negative GRIP. \`tfai\_dividend\_grip\` is not in this part, so I assumed it deducts eligible dividends already declared.)
2. corrected: Include zero-tax manual sales in the sales tax report (banking/sql/report\_book.sql, tfai\_rpt\_taxed and tfai\_rpt\_tax): money received that a person marked as a sale without GST/HST (the part has the key tax with the value "0") counts in the GST/HST draft through tfai\_booking\_sales, but is missing in the row of sales without tax and in the sales total of the report. Include it and keep the di (Receipts marked as a sale now enter \`tfai\_rpt\_taxed\` even with zero tax, so their amount appears in the NONE/SALES row. Parts without the \`tax\` key are excluded, either by account or through the NOT\_SALE share. \`tfai\_booking\_sales\` and the booking figures code are not in this part, so I assumed the parts and figure lines match in order and \`cad\` is the amount before tax.)

### Not reviewed

- Left out by rule, documents and records: 3 files
- Left out by rule, tests and test data: 3 files
- Left out by rule, translations: 2 files

This is a review by an AI, not a test and not an acceptance. The Owner approves every step and every merge.
<!-- END BODY comment -->
