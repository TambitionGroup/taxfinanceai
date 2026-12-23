# TaxFinanceAI: Production Correction UL-023, Deployment Plan

| Field | Value |
|---|---|
| Document ID | TFAI-DEPLOY-R1-003 |
| Revision | 0.1 (2026-12-23) |
| Status | PROPOSED. Production needs the Owner's authorization of this plan; the choice of 2026-12-23 21:08 UTC covers the correction and its tests only |
| Change | Pull request #77: `worker/src/tools.js`. Lists and objects that an AI host sends as text are read back; their types are published (UL-023) |
| From, to | Worker of `cf7cb65` to the merge commit of #77. Database, schema head 44, configuration, secrets and the agent script stay as they are |
| Script | `release/R1/fix1.py`; it asks for no password |

## 1. Gates

1. CI passes at the head of #77 and at the merge commit.
2. The Owner merges #77 (merge commit). The builder enters the merge commit in the script.
3. The Owner decides on the usual checks between merge and production. Recommendation: no QA run, no database rollback rehearsal and no separate review for this change, because no migration, no database code and no configuration changes, and the step back is one command. This departs from the rule of 2026-12-22 for corrections, so it needs the Owner's word.
4. The Owner authorizes the step in writing.

## 2. Steps (Owner's workstation, WSL)

| Step | What happens | Expected |
|---|---|---|
| 1 | `python3 fix1.py`: checks out the merge commit beside the running version, proves that only `tools.js` differs, copies the serving configuration, builds, checks the configuration, notes the serving Worker version | Six lines `OK`; production not changed |
| 2 | The Owner types `UPDATE`; the Worker is deployed | `F1_OK` with the time |
| 3 | The builder's operations thread calls `extraction_submit` with one item without a confidence, a call that can record nothing | `E-INPUT-CONFIDENCE` (before: `E-INPUT-VALUES`) |

Not between 01:30 and 04:00 Toronto time (nightly backup). The connector need not be connected again.

## 3. Step back

`python3 fix1.py rollback` and the word `ROLLBACK` put back the Worker version noted in step 1. No data is touched. Roll back when `healthz` is not as expected or when a call that worked before is refused.

## 4. Evidence

The script was run locally with stand-ins for npm, wrangler and curl, with real checkouts and the real configuration check: stop without the word, update, refused second start, rollback. NOT_EXECUTED: a run against Cloudflare. The commands `deployments status --json` and `rollback --yes` were read in the source of wrangler.
