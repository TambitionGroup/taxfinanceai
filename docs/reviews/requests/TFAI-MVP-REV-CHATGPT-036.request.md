<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7421584554 ; author: walter-luo ; created: 2026-12-04T19:14:28Z ; body sha256: 02ca69a4a72ceda1ef6a7ae93480e223aef80871c764749527a2c0c25dcf5f56. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-REQUEST TFAI-MVP-REV-CHATGPT-036

**Commit to review:** `cac1a8e2874acc75fa016775b2287995d859fab9` on `dev/sprint-04` (this PR).

Range: `67319a2..cac1a8e`. After your REV-035 APPROVE: `90be1ea` stored REV-035 with its request; `7199004` appended REV-035 as the final implementation review. No release run or deployment was made for REV-035: the Owner then found deployment finding **D2-03** (builder finding) on the deployed release: *Sign out* on `/app/` answered "Cross-site request refused". D2-02 and D2-03 are to be deployed together. `51a995b` is the correction; `cac1a8e` is the evidence commit. Request file: `docs/reviews/TFAI-MVP-REV-REQ-R36_Implementation_Review_Request.md`. Build note: `docs/design/TFAI_D2-03_Web_Origin_Build_Note.md`. Protocol: `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md` (D-16). Intended as the new final implementation review in `governance/admission/REQUIRED_REVIEWS.json` (appended after an APPROVE, with no further code or test change).

**Access granted by the Owner:** read-only reference access to the repository (D-11); the only write is posting the record as ONE comment on this PR, starting with the line `REVIEW-RECORD TFAI-MVP-REV-CHATGPT-036`. If you cannot write to GitHub, the Owner posts it unchanged.

**Builder evidence (not independent):** failing-first `evidence/d2/D2-03_failing_first_7199004.log`; FULL run `evidence/runs/20261204T190753Z-3b6f7b` at `51a995b`: 758 passed, 0 skipped, smoke OK. Not deployed; no real data.

**Expected output format:** as in the prompt. Header rows are exactly two cells with no extra pipe; the Verdict is exactly one of the three values; finding rows have an ID and a state; each ID once per table. The admission check refuses anything else.

```text
You are the independent architecture, design and code reviewer for TaxFinanceAI. Produce record
TFAI-MVP-REV-CHATGPT-036: a BLOCKING-ONLY implementation review of the commits after your record
TFAI-MVP-REV-CHATGPT-035 (APPROVE at 67319a2; advice R35-N01).

Repository: walter-luo/taxfinanceai, branch dev/sprint-04, PR #10
(https://github.com/walter-luo/taxfinanceai/pull/10). Review commit cac1a8e2874acc75fa016775b2287995d859fab9;
the changes are the range 67319a2..cac1a8e. Read-only reference access as in D-11.

Context: on the deployed synthetic instance, Sign out on the web approval application (/app/) answered "Cross-site
request refused". The builder found (deployment finding D2-03, docs/design/TFAI_D2-03_Web_Origin_Build_Note.md):
/app/ pages were served with Referrer-Policy: no-referrer; under the Fetch standard a non-CORS request whose referrer
policy is no-referrer serializes its Origin as "null", so the application's own form POSTs (sign-out, approve,
reject) failed the exact-Origin check. The correction sets Referrer-Policy: same-origin; the POST checks are
unchanged.

Read first:
1. docs/design/TFAI_D2-03_Web_Origin_Build_Note.md.
2. worker/src/web.js (HEADERS; the POST same-origin, Sec-Fetch-Site and CSRF checks).
3. worker/test/worker.test.mjs (H-2 §13, "D2-03 ..."), tests/test_worker.py; evidence/d2/D2-03_failing_first_7199004.log.

Check that the correction is complete and does not weaken security: the cause is correctly identified; with
same-origin no referrer reaches another site; the Origin check still requires the exact public origin and still
refuses "null"; Sec-Fetch-Site and the CSRF token checks are unchanged; nothing else changed. Confirm or reopen
R31-B01, H2I-B04, R14-B01, R14-B02, R16-B01 and D06D-R01. Report any new blocking defect (tenant isolation,
evidence integrity, authorization, admission or deployment gates).

State whether you executed any test. If you did not, say NOT EXECUTED; do not infer test results.

Output: ONE comment on PR #10, starting with the line
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-036
then a header table with exactly these rows, each once (one row per line, "| Field | Value |" format, exactly two
cells per row, no extra pipe):
| Record ID | TFAI-MVP-REV-CHATGPT-036 |
| Commit reviewed | <full 40-hex commit> |
| Review date | <date, America/Toronto> |
| Stage | Independent implementation review of deployment finding D2-03 (web approval POST origin), blocking-only |
| Verdict | APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES |
| Tests executed by reviewer | EXECUTED (what) / NOT EXECUTED |
Then:
1. A table of R31-B01, H2I-B04, R14-B01, R14-B02, R16-B01 and D06D-R01, ID in the first column and, in the second
   column, a state that is exactly CLOSED, PARTIALLY_CLOSED, OPEN or NOT REOPENED, optionally followed by " — <reason>".
   State your assessment of the D2-03 correction in prose (D2-03 is a builder ID and does not go in this table).
2. New blocking findings only if any, IDs R36-B01, ..., state OPEN, each with location, failure scenario and
   required change.
3. Non-blocking advice only where it prevents a likely defect, IDs R36-N01, ...
Use each finding ID at most once per table. Do not modify any repository except posting this one comment on
PR #10; do not merge; do not mark anything accepted. Only the Owner accepts work.
```


---
_Generated by [Claude Code](https://claude.ai/code)_