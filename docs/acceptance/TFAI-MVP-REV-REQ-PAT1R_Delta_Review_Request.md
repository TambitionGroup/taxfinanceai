# Review request TFAI-MVP-REV-REQ-PAT1R: delta re-review of the acceptance test plan v0.2

| Field | Value |
|---|---|
| Requested by | Builder (Claude) for the Product Owner, 2026-12-11 |
| Reviewer | ChatGPT (independent) |
| Previous record | TFAI-MVP-REV-CHATGPT-PAT1 (REJECT of v0.1 at `e009085`; B01–B09, N01–N03) |
| Pull request | walter-luo/taxfinanceai #13 (draft) |
| Expected record | `TFAI-MVP-REV-CHATGPT-PAT1R` |

Commit to review: 40d9800a0cc2829253ed2885a64107939eb7cbf7

## 1. Scope (delta only)

Changed since `e009085`:

1. `docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md` v0.2 (rewritten; disposition table in §8).
2. `docs/acceptance/tools/tfai_pat_state_check.py` (new; read-only Operator check for AT-F03; builder-run only against a stub schema on PostgreSQL 16).
3. `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md` (V-01, V-03, V-10, V-11, §4).
4. `docs/golive/TFAI_Phase1_Known_Issues.md` (KI-16, KI-20).

The code facts the plan relies on (audit contract §3, error codes) cite release files at `554159c`: `api/sql/r23_api_dispatch.sql` (`tfai_api_call`), `api/sql/h1_api_call.sql` (`tfai_deny`, `tfai_require`, authority table), `proposals/sql/s03r_corrections.sql` (`tfai_tool_proposal_decide`), `sources/sql/h2_i2_custody.sql` (verifier decision, `E-VERIFY-COPY-DIFFERS`), `operations/sql/p1_phase1.sql` (`tfai_op_admission_state`).

## 2. Questions

1. Is each of PAT1-B01 … B09 closed by v0.2? Answer per finding: CLOSED, PARTIALLY CLOSED (what remains) or OPEN.
2. Does v0.2 introduce a new blocking issue (isolation, financial integrity, authorization, unsafe production action, unsupported status claim)?
3. Is the fixture of plan §2 an acceptable test-fixture strategy, subject to the Owner's decision PAT-FX?
4. Is `tfai_pat_state_check.py` read-only and are its expected values independent of the database under test?

## 3. Rules

Blocking findings only (`PAT1R-B01…`), at most three notes (`PAT1R-N01…`). Do not run production tools or the TaxFinanceAI connector. Do not change the repository.

## 4. Record format

```
Record: TFAI-MVP-REV-CHATGPT-PAT1R
Commit reviewed: <sha>
Verdict: APPROVE | APPROVE WITH CONDITIONS | REJECT
Prior findings: PAT1-B01 CLOSED | … (one line each, B01–B09)
Blocking findings:
- PAT1R-B01: <test id or section> — <finding> — <required correction>
Notes:
- PAT1R-N01: …
```

## 5. Paste-ready prompt for ChatGPT

```
You are the independent reviewer (ChatGPT) for TaxFinanceAI. This is a delta re-review. Your previous record TFAI-MVP-REV-CHATGPT-PAT1 rejected the phase-1 production acceptance test plan v0.1 (commit e009085) with blocking findings PAT1-B01 to B09.

Review plan v0.2 at commit 40d9800a0cc2829253ed2885a64107939eb7cbf7 of walter-luo/taxfinanceai (pull request #13). Follow the request docs/acceptance/TFAI-MVP-REV-REQ-PAT1R_Delta_Review_Request.md. If you cannot read the repository, use the attached self-contained package TFAI-PAT1R_ChatGPT_Delta_Review_Package.md and check its stated SHA-256 values.

For each of PAT1-B01 to B09 say CLOSED, PARTIALLY CLOSED (with what remains) or OPEN. Report new blocking findings only (isolation, financial integrity, authorization, unsafe production action, unsupported status claim), plus at most three notes. Do not run any production tool, do not call the TaxFinanceAI connector, and do not change the repository. Return the record as one text block in the exact format of §4 of the request, starting with "Record: TFAI-MVP-REV-CHATGPT-PAT1R".
```
