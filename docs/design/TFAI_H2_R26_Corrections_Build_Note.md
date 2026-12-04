# REV-026 corrections: H2I-B04 residual, H2M-B01 (H2I-B07); advice H2M-N01

| Field | Value |
|---|---|
| Work packet | DEV-06G (H-2 implementation), corrections to the independent delta review TFAI-MVP-REV-CHATGPT-026 |
| Review | `docs/reviews/independent/TFAI-MVP-REV-CHATGPT-026.md` (REQUEST_CHANGES at `34c75ae`; tests NOT EXECUTED by the reviewer): H2I-B01, B02, B03, B05, B06, B08 and H2J-B01 CLOSED; H2I-B04 and H2I-B07 PARTIALLY_CLOSED; new H2M-B01 OPEN; advice H2M-N01 |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; no finding is closed by the builder; nothing deployed; synthetic data only |
| Code | `operations/admission.py` (`_row_cells`), `api/sql/r26_mcp_entry.sql` (migration `api/0010`; schema head unchanged at 4: `tfai_channel_fresh`, `tfai_call_entry_mcp`, `tfai_op_channel_key_set`), `operations/management/commands/tfai_channel_key.py` (docstring), `docs/design/TFAI_Lock_Order.json`, `docs/runbook/TFAI_Runbook.md` (§3) |
| Tests | `tests/test_h2_r26_corrections.py` (cases traced with `@finding`), `tests/test_h2_i5_admission.py` (REV-026 added to the real records), `tests/data/review_requests/TFAI-MVP-REV-CHATGPT-026.request.md` (the real REV-026 request comment, stored verbatim with a D-16 header) |
| Closed by REV-026 | H2I-B01, B02, B03, B05, B06, B08, H2J-B01: untouched except the MCP entry step and the key-set function (H2M-B01); covered by the full suite |

## 1. Corrections

| Finding | Cause | Correction | Regression cases (`tests/test_h2_r26_corrections.py`) |
|---|---|---|---|
| H2I-B04 | `_row_cells` used `strip().strip("\|")`, which removes every outer pipe (and `strip()` every trailing tab), so a header row with an appended empty cell collapsed to the valid two cells. | One optional framing pipe is removed at each end of a pipe row; only spaces and the line end are stripped, never tabs. An empty cell inside the row or at its boundary, a trailing tab included, stays a cell, so the exact two-cell rule of `Verdict` and `Commit reviewed` refuses it. All stored records REV-012 to REV-026 parse unchanged. | `check_reviews` with a final implementation review whose header has an extra empty cell: `Verdict` trailing and interior, `Commit reviewed` trailing, and both legacy tab rows with a trailing tab. Real records REV-022 to REV-026 with their real requests: every parser and linkage check passes; admission is refused only by D-15, the outstanding findings and the final REQUEST_CHANGES |
| H2M-B01 (H2I-B07) | R25 checked the proof's freshness and MAC before the write fence, then could wait behind the fence indefinitely and consume the nonce afterwards; the nonce cleanup ran on a clock that did not bound the age of the proof being consumed, so a long wait could admit an expired proof or re-admit a used one whose nonce had aged out. | The fence is the first step of `tfai_call_entry_mcp`; the binding, the authentication, the key, the proof format, the freshness (`tfai_channel_fresh`, ±120 s on `tfai_clock()`) and the MAC are all checked after it, as of the moment of consumption; then the tool and the mode; then the nonce (cleanup and record on the same clock); then freshness again, in case the nonce insert waited for a concurrent call with the same nonce. Refusals before the nonce consume nothing. A nonce is kept 10 minutes; a proof that is fresh at consumption has a nonce at most 240 s old, so cleanup never removes the nonce of a proof that could pass. `tfai_op_channel_key_set` takes the fence exclusively, so a rotation waits for every call that validated with the old key and every later call sees the new one. | An expired proof (200 s pass while the call waits behind the fence, same binding): `E-CHANNEL`, nonce not consumed, no batch, no channel record. A used proof replayed while 11 minutes pass (clock and the nonce's age): `E-CHANNEL`, no batch. A rotation waits for an MCP call in flight (its own backend blocked by the call's backend) and completes after it |
| H2M-N01 (advice) | | The `tfai_channel_key` docstring states the readers (`tfai_svc`, the owner `tfai_migrator`; never `tfai_app`), that `--verify` compares the key given to the command (Cloudflare does not return a deployed secret), and the rotation boundary; the runbook §3 says the same. | |

## 2. Builder interpretations (for the reviewer)

1. **Clock.** The entry step uses `tfai_clock()`: `clock_timestamp()`, unless the Operator injects a time in `tfai_clock_override` (written only by `tfai_migrator`; `tfai_app` and `tfai_svc` can only read it). The tests use the override to make the waits deterministic; a deployed instance has no override. An Operator who sets it can affect proof freshness, which is within the Operator's existing authority (the Operator also sets the key).
2. **Simulated elapsed time.** The replay case ages the recorded nonce by the same 11 minutes it moves the clock, which is what 11 real minutes would do; on the R25 code the replay is accepted (`evidence/h2/R26_failing_first_ea75906.log`).
3. **Rotation lock.** The rotation takes the backup fence exclusively, the first lock of the order, so it cannot deadlock with a runtime call; it waits for calls in flight and blocks new writers for the duration of the key update.

## 3. Remaining limitations

External Drive state is not atomic with the database. The grant itself is verified by the Worker, not the database; `--verify` checks the key given to it, not the deployed Worker secret. Real-data admission remains refused by D-15 (REV-014, REV-015 and REV-016 do not exist); `governance/admission/REQUIRED_REVIEWS.proposed.json` is still PROPOSED (REV-026 comment ids added; REV-027 is the implementation-review placeholder). Builder evidence only.

## 4. Tests and evidence

The new cases were run first against `ea75906` (REV-026 stored, before the corrections): `evidence/h2/R26_failing_first_ea75906.log`. 7 failed: the four trailing-empty-cell cases and the three H2M-B01 cases (the expired proof and the replay were accepted; the rotation did not wait). 3 passed: the interior-empty-cell case (already refused by the R25 code), the real-record case and the traceability case. Builder FULL run: see the evidence commit that follows this note.
