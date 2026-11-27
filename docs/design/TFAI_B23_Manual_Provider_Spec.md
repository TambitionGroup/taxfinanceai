# B-23: manual AI provider (FSD 0.3 FC-08.12): specification and build note

| Field | Value |
|---|---|
| Status | Specified by the builder (FSD 08.12 said "P2, not specified"), implemented and builder-tested. Not independently accepted |
| Authority | TFAI-DEC-MVP-DEV-06E (B-23), as specify-then-implement |
| Code | `skills/sql/b23_manual_provider.sql` (migration `skills/0004_manual_provider`) and `tests/test_b23_manual_provider.py` |

## 1. Purpose

`MANUAL` is the manual fallback of the Architecture, for when no automated provider may or can be used. It runs in four steps:

1. A member starts a run with provider `MANUAL`. The tool result carries the masked run payload, exactly as a mock provider would receive it.
2. The member gives that payload to an AI of their choice, outside the product.
3. The member uploads the AI's JSON response as a source.
4. The member calls `task_run_result_manual` with that source.

No network call is made by the product. `MANUAL` is not a paid provider, so the D-05 paid-provider disablement is unchanged.

## 2. Rules (F-05 guards apply unchanged)

| ID | Rule |
|---|---|
| M-01 | `MANUAL` is a provider value of the provider policy and of a run. It is allowed only when the current policy lists it; the Owner sets the policy. It does not have to be in the skill specification's `providers`: the policy is the Owner's consent for manual relay, and the specification's provider list names automated adapters. |
| M-02 | The payload is the same masked payload as for any provider (FC-08.07: current company only, permitted categories only, opaque refs). |
| M-03 | Lease is 30 min for `MANUAL`, against 5 min for an adapter, because a person relays the payload. All other start rules are unchanged: budget reservation, single RUNNING run, epoch, checkpoint pinning, quarantine. |
| M-04 | A `MANUAL` run's result is accepted only through `task_run_result_manual {run_id, epoch, source_id}`. `task_run_result` refuses a `MANUAL` run, and `task_run_result_manual` refuses any other run (`E-RUN-MANUAL`). |
| M-05 | The response source must meet all of the following, else `E-RUN-MANUAL-SOURCE` and the run is unchanged: (a) it is in the same company (RLS); (b) it was uploaded by the run's initiating user; (c) it was uploaded at or after the run's start; (d) it is `EXTRACTED`; (e) its text is verbatim, meaning the text hash equals the blob hash, so it is never AI-reconstructed text; (f) it has not been used by another run. |
| M-06 | The source text must parse as a JSON object. If it does not, the run ends `FAILED (SKILL_OUTPUT_INVALID)`, as for invalid adapter output. |
| M-07 | The parsed object is then processed by the same 08.08 function as any result: epoch, lease, initiator, instance epoch, quarantine, skill version and policy rechecks, output schema, then drafts (`PROPOSED`, origin `SKILL`). The run records `response_source_id`, and the audit event names the source. |
| M-08 | Switching a task to `MANUAL` (FC-08.09) follows M-01. |

## 3. Error codes

| Code | When |
|---|---|
| `E-RUN-MANUAL` | M-04: the wrong result tool for the run's provider |
| `E-RUN-MANUAL-SOURCE` | M-05: the response source fails one of the checks |

All other codes are those of 08.08.

## 4. Build notes

- **Test-first.** The tests were written first. All six failed (RED) before the implementation existed, on `E-INPUT-POLICY` for `MANUAL`.
- **Mutation checks (2026-11-27).** Each change below was made alone, and in each case at least one test failed:
  - removing the initiator check;
  - removing the M-04 check in the result core;
  - removing both verbatim-text checks together.

  Each of the two verbatim checks catches the masked-PDF case on its own, so either one can be removed without a test failing.
- **Function copies.** The patched functions are copies of their latest definitions: `tfai_tool_provider_policy_set` (S03R), `tfai_tool_task_run_start` and `tfai_tool_task_run_result` (B-19), and `tfai_tool_task_switch_provider` (B-17). `tfai_tool_task_run_result` is now a wrapper around `tfai_run_result_core(p, source)`, which holds the B-19 body unchanged except for M-04 and M-07.
