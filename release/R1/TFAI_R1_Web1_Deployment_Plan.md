# TaxFinanceAI: Web Assistant in Production, Deployment Plan

| Field | Value |
|---|---|
| Document ID | TFAI-DEPLOY-R1-005 |
| Revision | 0.1 (2026-12-24): first text |
| Status | AUTHORIZED, not executed. The Owner chose on 2026-12-24 06:01 UTC, on a decision card: merge pull request #81 (head `2eb0e2e`, merge commit) and then update only the web program in production |
| Change | Pull request #81: the web pages as an assistant, English and Simplified Chinese, the style button (WP-08 part 1, OD-110). Twelve files in `worker/src` |
| From, to | Worker of `506fdf0` to `79f5415`, the merge commit of #81 (same tree as its head `2eb0e2e`). Database, schema head 48, configuration, secrets, MCP tools and the agent script stay as they are |
| Script | `release/R1/web1.py`; it asks for no password |

## 1. Gates

1. CI passed at `2eb0e2e`: 1758 passed, 5 skipped. The merge commit has the same tree.
2. The Owner merged by the choice above; the builder carried it out (06:02 UTC).
3. No QA run, no rollback rehearsal on the QA instance and no independent review. The card named the missing review and that a real phone and Safari were not tried.

## 2. Steps (Owner's workstation, WSL)

| Step | What happens | Expected |
|---|---|---|
| 1 | `python3 web1.py`: checks out the merge commit beside the running version, proves that only the web pages differ, copies the serving configuration, builds, checks the configuration, notes the serving Worker version | Six lines `OK`; production not changed |
| 2 | The Owner types `UPDATE`; the Worker is deployed; the script reads `healthz` and the sign-in page | `W1_OK` with the time |
| 3 | The builder reads the companies and the settings through the connector; the Owner opens Home | Records unchanged; the new Home |

Not between 01:30 and 04:00 Toronto time (nightly backup), and not while files are being registered. The connector need not be connected again.

## 3. Step back

`python3 web1.py rollback` and the word `ROLLBACK` put back the Worker version noted in step 1. No data is touched. Roll back when `healthz` is not as expected or when the pages cannot be used.

## 4. Evidence

The script was run locally at the merge commit with stand-ins for npm, wrangler and curl, with real checkouts, the real configuration check and the real sign-in pages of both versions: stop without the word, update, refused second start, rollback. The real wrangler built the commit in a dry run: 1405 KiB compressed. NOT_EXECUTED: this script against Cloudflare. Its commands are those of `fix1.py` (TFAI-DEPLOY-R1-003), which ran in production on 2026-12-24.
