# TFAI-MVP-REV-REQ-D15: the outstanding D-15 reviews REV-014, REV-015 and REV-016

| Field | Value |
|---|---|
| Owner decision | TFAI-DEC-MVP-DEV-06F D-15: real data only after the blocking findings of REV-014, REV-015, REV-016 and REV-017 are closed by independent review (H2-B06 excepted by D-12). Owner instruction 2026-12-03 23:09 ("现在开始") to start the remaining steps |
| Branch / PR | `dev/sprint-04`, PR #10. Each review is requested by its own `REVIEW-REQUEST` PR comment (D-16), which names the commit to review |
| Records to produce | TFAI-MVP-REV-CHATGPT-014, TFAI-MVP-REV-CHATGPT-015, TFAI-MVP-REV-CHATGPT-016 (one PR comment each) |
| Status | The three reviews were requested on 2026-11-27 at the heads named in their original request files and never performed. Since then the code has moved on: the S03R / REV-013 corrections (PR #9) and the REV-012 corrections were merged into `dev/sprint-04`, and H-2 (reviewed REV-021 to REV-029, APPROVE at `6b43cba`) replaced or removed parts of the reviewed code (R2 upload and download, blob storage, the channel entry steps). Builder evidence only; nothing deployed; synthetic data only |

## 1. Scope

Each review keeps its original scope and checks it **at the commit to review** (the current head), not at the original head:

| Record | Original request | Original scope |
|---|---|---|
| REV-014 | `docs/reviews/TFAI-MVP-REV-REQ-DEV06E_Worker_Review_Request.md` | DEV-06E: the MCP Worker (`worker/`, `api/sql/w01_worker.sql`), the B-23 manual provider (`skills/sql/b23_manual_provider.sql`), the B-22 runbook and release record (`ops/release_record.py`); the seven areas of its section 2 |
| REV-015 | `docs/reviews/TFAI-MVP-REV-REQ-S03R2_Delta_Review_Request.md` | The REV-013 remaining items S03R-01 with D01, S03R-02 with D02, S03R-06, S03R-07 (`proposals/sql/s03r_corrections.sql`, `api/sql/s03r_api_call.sql`, `tests/test_s03r_corrections.py`) |
| REV-016 | `docs/reviews/TFAI-MVP-REV-REQ-DEV06D2_Delta_Review_Request.md` | The REV-012 findings D06D-R01 to D06D-R05 (`operations/sql/rev012_corrections.sql`, `operations/backup.py`, `operations/integrity.py`, `tests/test_rev012_corrections.py`) and the REV-013 ports into this branch |

Where H-2 removed or replaced code in that scope, the reviewer says so (`SUPERSEDED — <where>`) instead of reviewing removed code. Where a concern is already disposed by an H-2 record (REV-021 to REV-029), the reviewer cites that record and does not raise it again.

## 2. Builder evidence

The latest builder FULL run is `evidence/runs/20261204T033428Z-691ccb` at `3cd1acc` (731 passed, 2 skipped: docker daemon unavailable; smoke OK). The commit to review changes only `docs/reviews/` and `governance/admission/REQUIRED_REVIEWS.proposed.json` after `3cd1acc`. Builder evidence only.

## 3. Output format (each record)

ONE PR comment per record on PR #10, starting with the line `REVIEW-RECORD TFAI-MVP-REV-CHATGPT-0NN`, then a header table with exactly these rows, each once, exactly two cells each: `Record ID`, `Commit reviewed` (full 40-hex commit), `Review date`, `Stage`, `Verdict` (exactly APPROVE, APPROVE_WITH_CONDITIONS or REQUEST_CHANGES), `Tests executed by reviewer` (EXECUTED (what) / NOT EXECUTED). Then:

1. A table of the original scope items (REV-014: the seven areas A1 to A7 of its section 2; REV-015: S03R-01, S03R-02, S03R-06, S03R-07; REV-016: D06D-R01 to D06D-R05), item in the first column and a state in the second (CLOSED, OPEN, SUPERSEDED, optionally followed by " — <reason>").
2. Blocking findings only (tenant isolation, financial data integrity, authorization), with IDs `R14-B01`… / `R15-B01`… / `R16-B01`…, state exactly OPEN, each with location, failure scenario and required change; "None" if none.
3. Non-blocking advice only where it prevents a likely defect, IDs `R14-N01`… / `R15-N01`… / `R16-N01`….

The builder stores each record verbatim under `docs/reviews/independent/` with the D-16 header, acknowledges it on PR #10 and runs the D-16 correction cycle for REQUEST_CHANGES. Builder note for the Owner: these three record numbers precede REV-019, the first D-16 record, while their reviews are performed later; how they are listed in the required-review list (kind and order) is settled after they exist, together with any admission-check change, in a final implementation review.
