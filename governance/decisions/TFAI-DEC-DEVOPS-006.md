# TFAI-DEC-DEVOPS-006 — All tests run on GitHub, none in the AI environment

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-25 (America/Toronto)
Authority: The Product Owner's spoken decision of 2026-12-25 11:10 (Toronto), sent to the TaxFinanceAI project with the Owner's Allow at 16:13Z. This record transcribes it and states how it is carried out; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it; the builder follows it from the time of the decision.
Related: [TFAI-DEC-DEVOPS-004](TFAI-DEC-DEVOPS-004.md) (what runs when) stays in force in full. This record replaces the sentence of `governance/DEVOPS.md` that preferred AI or local test environments. The independent reviewer (TFAI-DEC-DEVOPS-005, recorded with PR #98) reads code in its own copy but runs its tests on GitHub too.

## Reason

Tests that an AI runs in its own environment use the Owner's Claude allowance. The standard GitHub-hosted runners are free for this public repository.

## The Owner's rule

1. All tests run on GitHub, not in the environment of an AI: the full suite, the small related tests after a change, and the tests of an independent review.
2. The rule of the same morning stays: corrections are collected (about ten) and then tested, not each one alone; the full suite runs once before a merge.
3. A full run that is already going is neither stopped nor started again.
4. What a draft pull request cannot run on GitHub, and what cannot run there at all, is reported with the change it would need. The Owner decides. No AI goes back to running it in its own environment.

## How it is carried out (builder's detail)

1. A batch is tested by one push to a draft pull request, which starts `quick`. Corrections are committed one by one and pushed together, because each push starts a run.
2. The result is read from the run on GitHub: the job log names the tests that ran, those that were left for the full run, and every failure.
3. A reviewer that needs a test of its own puts it on a branch of its own with a draft pull request, which is closed without a merge. The branch of the builder is not changed.
4. Builder's reading, not a word of the Owner: writing code, generating files (contracts, scope guard surfaces, fonts) and the search of the Git history for private data before a push are not tests and stay with the builder. The search must come before the push, because the repository is public.

## What `quick` covers today (read from `ci.yml` and `tools/select_tests.py`, 2026-12-25)

It starts for every kind of changed file. These cases are not covered:

| Case | What happens today |
|---|---|
| Three test files take longer than the time budget of 240 seconds: `test_rel_r1_lbl.py`, `test_rel_r1_tck.py`, `test_rel_r1_nck.py` (271 to 433 seconds) | Never in `quick`; its log lists them as left for the full run |
| A change that many tests belong to | The closest tests up to the budget; the rest is listed as left for the full run |
| A test chosen by its name, for example by a reviewer | Not possible without a change to that test or to the code it names; by hand only the full suite can be started |
| A pull request that conflicts with main | No run starts until main is merged in |
| A branch without a pull request | No run |

## Tests that do not run on GitHub today

| Test | Reason | What it would take |
|---|---|---|
| 4 tests of `test_install_cloud.py` (installation with the rights of a cloud database owner) | The runner has no PostgreSQL 17 server programs at the expected place | Install them in the job and set `TFAI_PG_BIN` |
| 1 test of `test_wp01_masking.py` (no account number in the server log) | The server log of the database container is not readable by the test | Give the test the log file (`TFAI_PG_LOG`) |
| Pages in a real browser, and their pictures | No test of the suite opens a browser; pictures were made in the builder's environment | A browser step in the workflow |
| Worker on Cloudflare | The suite tests the Worker code in Node with stand-ins; the real QA Worker needs credentials, and the workflow holds no secrets | Stays a step of the Owner (`release/qa/qa_run.sh`) |
| QA Neon project (`release/qa/qa_run.sh`) | Needs the credentials of the Owner | Stays a step of the Owner |
| Apps Script agent with real Google Drive, Gmail and Docs | The suite tests the code with stand-ins; the real one runs only in the Owner's Google account | Stays a step of the Owner |
| Claude and ChatGPT as real hosts; real phones; recovery on real Neon and Drive | Need real accounts or devices | Stay steps of the Owner |

Builder evidence records of a release (`tools/release_evidence.py`, `ops/evidence_run.sh`) are written from a local run and know no GitHub environment. They need a change before the next release record.

These changes are proposals. None is made here.
