<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7399587322 ; author: walter-luo ; created: 2026-12-04T03:00:40Z ; body sha256: 9e7b8ff8323f4096ec2092cb48d4b866a294448da026b4f8de92022d70a41636. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-028

**Commit to review:** `8f8c96d4a2790fc903e4e3d16c3566c20805b17b` on `dev/sprint-04` (this PR).

Corrections range: `f34517d..8f8c96d` (REV-027: H2I-B04 and H2M-B01 / H2I-B07 residuals; advice H2N-N01, H2N-N02). Implementation commit `7d45707`; evidence commit `8f8c96d`. Request file: `docs/reviews/TFAI-MVP-REV-REQ-H2I-R27_Delta_Review_Request.md`. Builder response: comment 7399586899. Protocol: `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md` (D-16).

**Access granted by the Owner:** read-only reference access to the repository (D-11); the only write is posting the record as ONE comment on this PR, starting with the line `REVIEW-RECORD TFAI-MVP-REV-CHATGPT-028`. If you cannot write to GitHub, the Owner posts it unchanged.

**Builder evidence (not independent):** FULL run `evidence/runs/20261204T025441Z-13f99a` at `7d45707`: 716 passed, 2 skipped (docker daemon unavailable), smoke OK; failing-first `evidence/h2/R27_failing_first_f34517d.log` (6 defect cases failed at `f34517d`); build note `docs/design/TFAI_H2_R27_Corrections_Build_Note.md`. Nothing deployed; no real data.

**Expected output format:** as in the prompt. Header rows are exactly two cells with no extra pipe; the Verdict is exactly one of the three values; finding rows have an ID and a state; each ID once per table. The admission check refuses anything else.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-028: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-027 (REQUEST_CHANGES: H2I-B01, H2I-B02, H2I-B03, H2I-B05, H2I-B06, H2I-B08 and H2J-B01 CLOSED;
H2I-B04, H2I-B07 and H2M-B01 PARTIALLY_CLOSED; advice H2N-N01, H2N-N02).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review commit 8f8c96d4a2790fc903e4e3d16c3566c20805b17b;
the corrections are the range f34517d..8f8c96d. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-027.md and the builder's
   REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-027 comment on PR #10.
2. docs/design/TFAI_H2_R27_Corrections_Build_Note.md (section 1: cause, correction and regression cases per finding;
   section 2: builder interpretations; section 3: remaining limitations).
3. The code: operations/admission.py (_row_cells, _is_table_row, _header_value, verdict, single_reviewed_commit,
   dispositions), api/sql/r27_mcp_entry.sql (tfai_call_entry_mcp; with api/sql/r26_mcp_entry.sql for tfai_channel_fresh
   and tfai_op_channel_key_set), docs/design/TFAI_Lock_Order.json, docs/runbook/TFAI_Runbook.md (section 3);
   tests/test_h2_r27_corrections.py (cases traced with @finding), tests/test_h2_r26_corrections.py,
   tests/test_h2_i5_admission.py and tests/data/review_requests/ (the real REVIEW-REQUEST comments of REV-019 to
   REV-027, stored with a D-16 header).
4. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) and the H-2 design revision 6 with amendment A-1 where a
   correction depends on them.

For each of H2I-B04, H2I-B07 and H2M-B01 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required correction,
and whether the cited regression cases exercise the stated failure scenario with the actual entry step and the actual
admission checker. Confirm or reopen H2I-B01, H2I-B02, H2I-B03, H2I-B05, H2I-B06, H2I-B08 and H2J-B01. Report any new
blocking defect the corrections introduce (tenant isolation, evidence integrity, authorization, admission or
deployment gates). Check in particular: that a header row with any extra cell, leading, interior or trailing, empty
or not, in either supported format, is refused, also beside a valid row, while prose naming a label is not a header and
the real records REV-012 to REV-027 still parse; that the MCP entry step refuses every isolation level but READ
COMMITTED before any read or write, and that no proof made with a key is admitted after the rotation that replaced it
commits; the freshness check after the nonce insert; the lock order; and the clock assumptions in the runbook.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-028
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row, no extra pipe):
| Record ID | TFAI-MVP-REV-CHATGPT-028 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent delta review of the REV-027 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B01 to H2I-B08, H2J-B01 and H2M-B01, ID in the first column and, in the second column, a state
   that is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. A table of the earlier H-2 findings (H2-B01 to H2-B11, H2R3-B01 to H2R3-B05, H2R4-B01 to H2R4-B04,
   H2R5-B01), ID in the first column and a state that is exactly CLOSED, OPEN or NOT REOPENED, optionally
   followed by " — <reason>", in the second.
3. New blocking findings only if any, IDs H2O-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs H2O-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```


---
_Generated by [Claude Code](https://claude.ai/code)_