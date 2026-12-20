# Builder evidence: corrections for phase review TFAI-RR-R1A-PHASE-002 (red/green and full suite)

Status: **builder evidence only**, not independent verification. Synthetic data only.

| Item | Value |
|---|---|
| Reviewed commit (red) | `6fbe79b` (the commit ChatGPT reviewed, PR #60 issue comment 7870050983) |
| Tested commit (green and full suite) | `76f81c0` on `r1a/wp-03-extraction` (WP-02 corrections `cfb7af7` and `2dc3165` merged in) |
| Date | 2026-12-19 |
| Environment | Local disposable PostgreSQL 17.12 cluster, Python 3.12.3, Node v22.23.5; `ops/run_tests.sh` |

## Red: the reviewed code with the corrected tests

Method: a detached worktree at `6fbe79b`; the test files of `76f81c0` copied in (`tests/test_wp03_extraction.py`,
`tests/test_wp03_k4.py`, `tests/test_wp03_trace.py`, `tests/test_wp03_dependency.py`,
`worker/test/k4_untrusted.test.mjs`, `worker/test/k4_stubs.mjs`, `tests/b19_world.py`, `tests/mcp.py`); product code
unchanged. Result: **5 failed, 1 passed**.

| Test | Finding | Red at `6fbe79b` | Green at `76f81c0` |
|---|---|---|---|
| `test_wp03_extraction.py::test_the_wp03_definer_helpers_refuse_a_runtime_call_outside_its_verified_call` | R1A2-REV-001 | FAILED (unguarded definer helpers listed) | PASSED |
| `test_wp03_extraction.py::test_an_ai_host_cannot_confirm_a_value_only_the_users_act_in_the_web_view_does` | R1A2-REV-002 | FAILED (the MCP confirmation succeeded) | PASSED |
| `test_wp03_extraction.py::test_a_value_on_a_later_page_is_confirmed_only_after_the_user_went_to_that_page` | R1A2-REV-010 | FAILED (a confirmation without a page succeeded) | PASSED |
| `test_wp03_k4.py::test_k4_untrusted_file_readers_refuse_every_adversarial_structure` | R1A2-REV-003 to 006, 013 | FAILED (`k4_untrusted.test.mjs` 0 of 12 node tests pass) | PASSED (12 of 12) |
| `test_wp03_trace.py::test_every_workpaper_line_figure_is_traced_as_copied_or_entered` | R1A2-REV-007 | FAILED (a line not equal to its record was recorded as `ENTERED@1`) | PASSED |
| `test_wp03_dependency.py::test_an_approved_proposal_needs_reconfirmation_and_a_posted_one_is_flagged_approved_stale` | R1A2-REV-009 | PASSED (TFAI-DEC-R1A-003 changes the requirement, not the behaviour) | PASSED |

WP-02 findings R1A2-REV-008 and R1A2-REV-012 are tested in `tests/test_wp02_intake.py` (WP-02 build note §7).
R1A2-REV-011 (QA intake checks) is checked by the QA script itself and needs one Owner QA run at the corrected commit;
it is not covered by this record.

## Full suite at `76f81c0`

`ops/run_tests.sh tests`: **1108 passed, 2 skipped** in 15 min 57 s (the 2 skips: `tests/test_c03_runtime_config.py`,
docker daemon unavailable in the builder container). The Worker, K4 and review node tests run inside the pytest
modules that start them.

The first full run after the corrections (at `d5c1b8c`) had 5 failures, all from R1A2-REV-007; fixed in `76f81c0`:

1. `tests/test_b11_inventory.py`: the reviewed tool allowlist lacked the new `figure_attest`.
2. `tests/test_b13_workpapers.py` (3 tests): R0 lines show a bank outflow of -900.00 as a rent expense of 900.00. D-46
   now accepts the sign-reversed copy (`NEGATED@1`, recomputed from the record); the edit test's 950.00 line, which
   no record carries, now cites the record's amount.
3. `tests/test_b13_workpapers.py` export test: its source-cited and assumption lines are `ENTERED@1`; the test now
   checks `E-TRACE-MISSING` before, attests both through the web channel (`tests/mcp.py` `web_call`,
   `attest_figure`), then exports.

## Other checks at `76f81c0`

- `tools/id_consistency.py`: ID_CONSISTENCY PASS (RTM regenerated, no change).
- `tools/scope_guard.py`: SCOPE_GUARD PASS.
- Reachable-history scan: recorded in the PR #60 body for the pushed head.
