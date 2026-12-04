# TFAI-MVP-REV-REQ-H2I-R27: blocking-only delta review of the REV-027 corrections

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-028` PR comment |
| Range | `f34517d` (REV-027 stored) to the commit to review; the full H-2 implementation is `aa5aecf..` that commit |
| Prior record | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-027.md` (REQUEST_CHANGES: H2I-B01, B02, B03, B05, B06, B08 and H2J-B01 CLOSED; H2I-B04, H2I-B07 and H2M-B01 PARTIALLY_CLOSED; advice H2N-N01, H2N-N02) |
| Builder response | the `REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-027` PR comment; build note `docs/design/TFAI_H2_R27_Corrections_Build_Note.md` |
| Evidence | Builder FULL run named in the REVIEW-REQUEST comment; failing-first `evidence/h2/R27_failing_first_f34517d.log`. Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-028, posted on PR #10 (D-16) |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether H2I-B04, H2I-B07 and H2M-B01 are closed, that the REV-027 closures still hold, and anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-028` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-028: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-027 (REQUEST_CHANGES: H2I-B01, H2I-B02, H2I-B03, H2I-B05, H2I-B06, H2I-B08 and H2J-B01 CLOSED;
H2I-B04, H2I-B07 and H2M-B01 PARTIALLY_CLOSED; advice H2N-N01, H2N-N02).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the corrections are the range f34517d..<that commit>. Read-only reference access as in D-11.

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

## Expected output format

As in the prompt. The first line, the `Commit reviewed` and `Verdict` rows (each exactly once, exactly two cells) and the finding tables (ID in the first column, a state that is exactly a known disposition, optionally followed by a reason after a separator, in the second) are machine-read by the admission check (`operations/admission.py`), which refuses a repeated row, a finding row without a state, an unknown or empty state for a blocking finding, a header row with any extra cell (empty included), a Verdict that is not exactly one of the three values and a designation naming more than one commit. After the record is posted, the builder stores it verbatim under `docs/reviews/independent/` with the D-16 header and replies with the storing commit.
