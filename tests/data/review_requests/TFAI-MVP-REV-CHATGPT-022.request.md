<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7311560628 ; author: walter-luo ; created: 2026-12-01T12:43:45Z ; body sha256: bb78ddb848a2cf0f1ce74033a4c0a824704109be59994885848e07affb0d8f94. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-022

**Commit to review:** `8affbef0eed7a8179601856a707a8f6a93a3a5fe` (`8affbef`) on `dev/sprint-04` (this PR). Implementation range: `aa5aecf..8affbef` (H-2 parts I-1 to I-5; design approved by REV-021). Request file: `docs/reviews/TFAI-MVP-REV-REQ-H2I_Implementation_Review_Request.md`. Protocol: `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md` (D-16).

**Access granted by the Owner:** read-only reference access to the repository (D-11); the only write is posting the record as ONE comment on this PR, starting with the line `REVIEW-RECORD TFAI-MVP-REV-CHATGPT-022`. If you cannot write to GitHub, the Owner posts it unchanged.

**Builder evidence (not independent):** FULL run `evidence/runs/20261201T123009Z-184810` at `545b016`: 611 passed, 2 skipped (docker daemon unavailable); failing-first logs `evidence/h2/I1..I5_failing_first_*.log`; build notes `docs/design/TFAI_H2_I1_Build_Note.md` to `TFAI_H2_I5_Build_Note.md`. Nothing deployed; no real data.

**Expected output format:** as in the prompt; the first line, the `Commit reviewed` row and the finding tables (ID in the first column, state in the second) are machine-read by the admission check.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-022: a BLOCKING-ONLY independent implementation review of H-2 parts I-1 to I-5.

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review commit 8affbef0eed7a8179601856a707a8f6a93a3a5fe;
the implementation is the range aa5aecf..8affbef. Read-only reference access as in D-11.

Read first:
1. docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md (revision 6, Owner amendment A-1) and your records
   docs/reviews/independent/TFAI-MVP-REV-CHATGPT-018.md to -021.md.
2. governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-01..D-16; D-12: H2-B06 is an Owner risk acceptance) and
   governance/decisions/TFAI-DEC-MVP-DEV-06G.md v1.1 (D-G1: a CPA member may run the verifier for a client).
3. docs/design/TFAI_H2_I1_Build_Note.md to TFAI_H2_I5_Build_Note.md, especially §2 (builder interpretations).
4. The code: sources/sql/h2_i1_custody.sql, sources/custody.py, sources/drive.py, sources/management/commands/,
   operations/sql/h2_i3_export.sql, api/sql/h2_i4_hardening.sql, operations/sql/h2_i5_admission.sql,
   operations/admission.py, operations/rollback.py, operations/management/commands/, worker/src/ (app.js, db.js,
   google.js, web.js, mcp.js), and the tests tests/test_h2_*.py, tests/test_worker.py, worker/test/.
5. docs/runbook/TFAI_Runbook.md §4, §5, §8.1 to §8.3 and governance/admission/REQUIRED_REVIEWS.proposed.json.

Check, at minimum:
- Company isolation (forced RLS, role grants, SECURITY DEFINER functions and their search_path, Operator
  functions callable only by tfai_migrator) is not weakened.
- The custody invariants: a source is VERIFIED only from bytes the Owner-run verifier read; consumers require
  verified and recoverable evidence; sweep, recovery, restore sweep and release gates; export readback currency
  (H2R6-N02); backup attestation coverage by exact hash.
- Deployment hardening H-01 to H-07: every Worker database action is bound (instance, contract digest, schema
  head, epoch, data class); epoch and rollback; DCR limit; identity binding never by e-mail.
- §11 and §13: data-class gate; RECOVERY_DRILL isolation; compliance decide/reopen enforced before any Google
  access and in the commit transaction; real-data admission (H2R6-N03): records fetched not typed, PR and
  request linkage, latest dispositions, unreviewed-change refusal, stale-bundle re-check, Owner-typed phrase,
  the required-review list as Owner configuration; the web approval application (sign-in, sessions, cookie,
  CSRF and origin checks, escaping, approval of the exact version and content hash) and the channel record.
- Whether the tests actually exercise the claimed behaviour (including the negative cases), and whether any
  builder interpretation in the build notes' §2 contradicts the design or a decision.
- No real data, credentials or personal identifiers in the repository; no paid service, payment method or
  deployment introduced.

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-022
then a header table with exactly these rows (one row per line, "| Field | Value |" format):
| Record ID | TFAI-MVP-REV-CHATGPT-022 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent implementation review, blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. New blocking findings, IDs H2I-B01, H2I-B02, ... each with location (file and function or line),
   failure scenario, and required change. In a finding table, put the ID in the first column and its state
   (OPEN) in the second.
2. A table of the earlier H-2 findings, one row each, ID in the first column and NOT REOPENED or
   REOPENED — <reason> in the second: H2-B01 to H2-B11 (H2-B06: D-12 risk acceptance, state NOT REOPENED
   unless the implementation changes its basis), H2R3-B01 to H2R3-B05, H2R4-B01 to H2R4-B04, H2R5-B01.
3. Non-blocking advice only where it prevents a likely defect, IDs H2I-N01, ...
Do not modify any repository except posting this one comment on PR #10; do not merge; do not mark anything
accepted. Only the Owner accepts work.
```


---
_Generated by [Claude Code](https://claude.ai/code)_