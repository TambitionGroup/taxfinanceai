# TFAI-MVP-REV-REQ-H2I-R24: blocking-only delta review of the REV-024 corrections

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10); the commit to review is named in the `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-025` PR comment |
| Range | `e3e7561` (REV-024 stored) to the commit to review; the full H-2 implementation is `aa5aecf..` that commit |
| Prior record | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-024.md` (REQUEST_CHANGES: H2I-B01, B05, B06, B08 and H2J-B01 CLOSED; H2I-B02, B03, B04 and B07 PARTIALLY_CLOSED; advice H2K-N01) |
| Builder response | the `REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-024` PR comment; build note `docs/design/TFAI_H2_R24_Corrections_Build_Note.md` |
| Evidence | Builder FULL run named in the REVIEW-REQUEST comment; failing-first `evidence/h2/R24_failing_first_e3e7561.log` (15 of 16 new cases failed at `e3e7561`). Builder evidence only |
| Record | TFAI-MVP-REV-CHATGPT-025, posted on PR #10 (D-16) |
| Access | Read-only reference access to the repository (D-11); the only write is the one record comment on PR #10 |
| Scope | Blocking-only: whether H2I-B02, H2I-B03, H2I-B04 and H2I-B07 are closed, that the REV-024 closures still hold, and anything the corrections make worse |

## Reviewer prompt

The full prompt is in the PR comment `REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-025` and is repeated here.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-025: a BLOCKING-ONLY delta review of the corrections to your record
TFAI-MVP-REV-CHATGPT-024 (REQUEST_CHANGES: H2I-B01, H2I-B05, H2I-B06, H2I-B08 and H2J-B01 CLOSED;
H2I-B02, H2I-B03, H2I-B04 and H2I-B07 PARTIALLY_CLOSED; advice H2K-N01).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review the commit named in the REVIEW-REQUEST comment;
the corrections are the range e3e7561..<that commit>. Read-only reference access as in D-11.

Read first:
1. Your record docs/reviews/independent/TFAI-MVP-REV-CHATGPT-024.md and the builder's
   REVIEW-RESPONSE TFAI-MVP-REV-CHATGPT-024 comment on PR #10.
2. docs/design/TFAI_H2_R24_Corrections_Build_Note.md (section 1: cause, correction and regression cases per finding;
   section 2: builder interpretations; section 3: remaining limitations).
3. The code: api/sql/r24_api_dispatch.sql (tfai_call_entry_app, tfai_call_entry_mcp with the Worker's grant proof,
   tfai_api_call_bound with five arguments, tfai_web_call), operations/sql/h2_r24_corrections.sql (channel key, HMAC,
   operation client files, export lock/prepare functions, source check, finalize and custody transfer under the
   registry lock), sources/custody.py (Guarded, guarded, OperatorDB.fenced, the export write and root init),
   sources/management/_custody_cli.py (gate, client_config, checked_drive/checked_writer) and
   sources/management/commands/tfai_drive_login.py, operations/admission.py (STATE_RE, designated_commit,
   single_reviewed_commit, dispositions), operations/management/commands/tfai_channel_key.py, worker/src/db.js
   (grantProof), docs/design/TFAI_Lock_Order.json; tests/test_h2_r24_corrections.py (cases traced with @finding;
   every concurrency case asserts the waiting operation is blocked by the holder's backend through
   pg_blocking_pids), and the changed tests/test_h2_r23_corrections.py, tests/conftest.py and the other changed tests.
4. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-12, D-15) and the H-2 design revision 6 with amendment A-1
   where a correction depends on them.

For each of H2I-B02, H2I-B03, H2I-B04 and H2I-B07 decide CLOSED, PARTIALLY_CLOSED or OPEN against your required
correction, and whether the cited regression cases exercise the stated failure scenario with the actual operations.
Confirm or reopen H2I-B01, H2I-B05, H2I-B06, H2I-B08 and H2J-B01. Report any new blocking defect the corrections
introduce (tenant isolation, evidence integrity, authorization, admission or deployment gates). Check in particular:
that no runtime-executable function selects a channel and that a runtime login without the channel key cannot
attribute a call to an MCP client; the proof format, freshness and single use; that every Google request of an
Operator operation is bound to the operation and that the clients are built from exactly the approved configuration;
the source check, destination and root creation inside the locked upload transaction; completion and transfer
under the registry lock; the lock order (docs/design/TFAI_Lock_Order.json) and the locks held across Google
requests; the strict record format and that the real stored records REV-019 to REV-024 still parse.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-025
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format):
| Record ID | TFAI-MVP-REV-CHATGPT-025 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent delta review of the REV-024 corrections, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of H2I-B01 to H2I-B08 and H2J-B01, ID in the first column and, in the second column, a state that
   is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
2. A table of the earlier H-2 findings (H2-B01 to H2-B11, H2R3-B01 to H2R3-B05, H2R4-B01 to H2R4-B04,
   H2R5-B01), ID in the first column and a state that is exactly CLOSED, OPEN or NOT REOPENED, optionally
   followed by " — <reason>", in the second.
3. New blocking findings only if any, IDs H2L-B01, ..., state OPEN, each with location, failure scenario and
   required change.
4. Non-blocking advice only where it prevents a likely defect, IDs H2L-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```

## Expected output format

As in the prompt. The first line, the `Commit reviewed` and `Verdict` rows (each exactly once) and the finding tables (ID in the first column, a state that is exactly a known disposition, optionally followed by a reason after a separator, in the second) are machine-read by the admission check (`operations/admission.py`), which refuses a repeated row, an unknown or empty state for a blocking finding and a designation naming more than one commit. After the record is posted, the builder stores it verbatim under `docs/reviews/independent/` with the D-16 header and replies with the storing commit.
