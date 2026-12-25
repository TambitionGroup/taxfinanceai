# TFAI-DEC-DEVOPS-006 — All tests run on GitHub, none in the AI environment

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-25 (America/Toronto)
Authority: The Product Owner's spoken decision of 2026-12-25 11:10 (Toronto), sent to the TaxFinanceAI project with the Owner's Allow at 16:13Z. This record transcribes it and states how it is carried out; it is not a new approval or a cryptographic signature. It takes effect on main when the Owner merges the pull request that carries it; the builder follows it from the time of the decision. On a decision card of the same day (16:21Z) the Owner chose to run the 5 skipped tests on GitHub, to make it possible to start tests by name, and to let the evidence tool take results from GitHub; browser tests are left for later.
Related: [TFAI-DEC-DEVOPS-004](TFAI-DEC-DEVOPS-004.md) (what runs when) stays in force in full. This record replaces the sentence of `governance/DEVOPS.md` that preferred AI or local test environments. The independent reviewer ([TFAI-DEC-DEVOPS-005](TFAI-DEC-DEVOPS-005.md)) reads code in its own copy but runs its tests on GitHub too; this replaces "in an isolated copy" for tests in the implementation note of that record.

## Reason

Tests that an AI runs in its own environment use the Owner's Claude allowance. The standard GitHub-hosted runners are free for this public repository.

## The Owner's rule

1. All tests run on GitHub, not in the environment of an AI: the full suite, the small related tests after a change, and the tests of an independent review.
2. The rule of the same morning stays: corrections are collected (about ten) and then tested, not each one alone; the full suite runs once before a merge.
3. A full run that is already going is neither stopped nor started again.
4. What a draft pull request cannot run on GitHub, and what cannot run there at all, is reported with the change it would need. The Owner decides. No AI goes back to running it in its own environment.

## How it is carried out (builder's detail)

1. `ci.yml` has three kinds of run: `quick` and `full` as in TFAI-DEC-DEVOPS-004, and `named`: a run by hand with test files or single tests in the field `tests`. A `named` run never counts as a full run. Command: `gh api -X POST repos/TambitionGroup/taxfinanceai/actions/workflows/ci.yml/dispatches -f ref=<branch> -f 'inputs[tests]=tests/test_x.py tests/test_y.py::test_z'`.
2. A batch is tested by one push to a draft pull request, which starts `quick`. Corrections are committed one by one and pushed together, because each push starts a run.
3. The result is read from the run on GitHub: the job log names the tests that ran, those that were left for the full run, and every failure.
4. A reviewer starts existing tests with a `named` run. A test of its own goes on a branch of its own, which is not merged. The branch of the builder is not changed.
5. The database image is taken from one of three registries, because each limits anonymous downloads at times (seen 2026-12-16 and 2026-12-25).
6. The evidence record of a run on GitHub is written with `tools/release_evidence.py record-run`: commit, status and counts come from GitHub, the log of the job is the raw output. It takes only a night run or a run by hand, because a pull request run tests the merge with the target branch. `ops/evidence_run.sh` belongs to the releases of phase 1 and is not used any more.
7. `quick` has a fifth guard file, `tests/test_wp00_id_consistency.py` (6 seconds): a new test with a requirement marker makes the trace file out of date, and only the full run found it.
8. Builder's reading, not a word of the Owner: writing code, generating files (contracts, scope guard surfaces, fonts) and the search of the Git history for private data before a push are not tests and stay with the builder. The search must come before the push, because the repository is public.

## What `quick` does not cover (read from `ci.yml` and `tools/select_tests.py`, 2026-12-25)

It starts for every kind of changed file. These cases need something else:

| Case | What to do |
|---|---|
| Three test files take longer than the time budget of 240 seconds: `test_rel_r1_lbl.py`, `test_rel_r1_tck.py`, `test_rel_r1_nck.py` (271 to 433 seconds) | They wait for the full run, or start them by name |
| A change that many tests belong to | The closest tests run up to the budget; the log lists the rest, which waits for the full run |
| A pull request that conflicts with main | No run starts until main is merged in |
| A branch without a pull request | No run starts; tests can be started by name |

## Tests that GitHub cannot run

| Test | Reason | Who runs it |
|---|---|---|
| Worker on Cloudflare | The suite tests the Worker code in Node with stand-ins; the real QA Worker needs credentials, and the workflow holds no secrets | The Owner (`release/qa/qa_run.sh`) |
| QA Neon project | Needs the credentials of the Owner | The Owner (`release/qa/qa_run.sh`) |
| Apps Script agent with real Google Drive, Gmail and Docs | The suite tests the code with stand-ins; the real one runs only in the Owner's Google account | The Owner |
| Claude and ChatGPT as real hosts; real phones; recovery on real Neon and Drive | Need real accounts or devices | The Owner |
| Pages in a real browser, and their pictures | No test of the suite opens a browser yet; it would take a browser step in the workflow | Nobody until the Owner decides: NOT_EXECUTED |
