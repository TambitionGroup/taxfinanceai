<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7398043114 ; author: walter-luo ; created: 2026-12-04T01:37:29Z ; body sha256: a0247775d9dfd2dc7b2923b3a7335fe3ac56fffe446e9e6fa56d080ddea36876. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-026

**Commit to review:** `34c75ae0a9f76057e5eb01759e78fa702b777641` on `dev/sprint-04` (this PR).

Corrections range: `d0c58b1..34c75ae` (REV-025: H2I-B03, H2I-B04; advice H2L-N01, H2L-N02). Implementation commit `34bcbe5`; evidence commit `34c75ae`. Request file: `docs/reviews/TFAI-MVP-REV-REQ-H2I-R25_Delta_Review_Request.md`. Builder response: comment 7398038814. Protocol: `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md` (D-16).

**Access granted by the Owner:** read-only reference access to the repository (D-11); the only write is posting the record as ONE comment on this PR, starting with the line `REVIEW-RECORD TFAI-MVP-REV-CHATGPT-026`. If you cannot write to GitHub, the Owner posts it unchanged.

**Builder evidence (not independent):** FULL run `evidence/runs/20261204T013115Z-934d2e` at `34bcbe5`: 696 passed, 2 skipped (docker daemon unavailable), smoke OK; failing-first `evidence/h2/R25_failing_first_d0c58b1.log` (18 defect cases failed at `d0c58b1`); build note `docs/design/TFAI_H2_R25_Corrections_Build_Note.md`. Nothing deployed; no real data.

**Expected output format:** as in the prompt. Header rows are exactly two cells; the Verdict is exactly one of the three values; finding rows have an ID and a state; each ID once per table. The admission check refuses anything else.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-026: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-025 (REQUEST_CHANGES: H2I-B01, H2I-B02, H2I-B05, H2I-B06, H2I-B07, H2I-B08 and H2J-B01
CLOSED; H2I-B03 and H2I-B04 PARTIALLY_CLOSED; advice H2L-N01, H2L-N02).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review commit 34c75ae0a9f76057e5eb01759e78fa702b777641;
the corrections are the range d0c58b1..34c75ae. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-025.md and the builder's
   REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-025 comment on PR #10.
2. docs/design/TFAI_H2_R25_Corrections_Build_Note.md (section 1: cause, correction and regression cases per finding;
   section 2: builder interpretations; section 3: remaining limitations).
3. The code: sources/oauth_client.py (client_identity, client_digest), sources/drive.py (OAuth), sources/custody.py
   (client_project), sources/management/_custody_cli.py (client_config, gate, drive_client, writer_client),
   sources/management/commands/tfai_drive_login.py, operations/management/commands/tfai_real_data_admit.py
   (project_ids), operations/admission.py (_row_cells, _header_value, verdict, single_reviewed_commit, dispositions,
   check_reviews), api/sql/r25_mcp_entry.sql (tfai_call_entry_mcp, tfai_op_channel_key_status),
   operations/management/commands/tfai_channel_key.py (--verify), docs/design/TFAI_Lock_Order.json,
   docs/runbook/TFAI_Runbook.md (section 3, section 8.2 step 9); tests/test_h2_r25_corrections.py (cases traced with
   @finding), tests/pidtrack.py, the changed tests/test_h2_r24_corrections.py and tests/test_h2_i5_admission.py, and
   tests/data/review_requests/ (the real REVIEW-REQUEST comments of REV-019 to REV-025, stored with a D-16 header).
4. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) and the H-2 design revision 6 with amendment A-1
   (sections 4.2, 8.1, 11.2) where a correction depends on them.

For each of H2I-B03 and H2I-B04 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required correction, and
whether the cited regression cases exercise the stated failure scenario with the actual commands and the actual
admission checker. Confirm or reopen H2I-B01, H2I-B02, H2I-B05, H2I-B06, H2I-B07, H2I-B08 and H2J-B01. Report any new
blocking defect the corrections introduce (tenant isolation, evidence integrity, authorization, admission or
deployment gates). Check in particular: that every reader of an OAuth client file goes through the one strict
parser, that the gate's project and the built client's project are the same by construction, and that a refused
file causes no client construction and no Google request; that a finding row without a state, an extra header cell
and a non-exact verdict are refused while the real records REV-019 to REV-025 and their real requests still parse;
that the MCP entry step takes the fence and re-checks the binding before it consumes the proof, and the lock order;
and the corrected statement of the channel key privileges.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-026
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row):
| Record ID | TFAI-MVP-REV-CHATGPT-026 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent delta review of the REV-025 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B01 to H2I-B08 and H2J-B01, ID in the first column and, in the second column, a state that
   is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. A table of the earlier H-2 findings (H2-B01 to H2-B11, H2R3-B01 to H2R3-B05, H2R4-B01 to H2R4-B04,
   H2R5-B01), ID in the first column and a state that is exactly CLOSED, OPEN or NOT REOPENED, optionally
   followed by " — <reason>", in the second.
3. New blocking findings only if any, IDs H2M-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs H2M-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```


---
_Generated by [Claude Code](https://claude.ai/code)_