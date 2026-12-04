<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7398279661 ; author: walter-luo ; created: 2026-12-04T01:49:59Z ; body sha256: cc860e4b3925cf813fa698df38288ded00e644c6cb6610ecd5186fbbf0ca8ca2. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-026

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-026 |
| Commit reviewed | 34c75ae0a9f76057e5eb01759e78fa702b777641 |
| Review date | 2026-12-03, America/Toronto |
| Stage | Independent delta review of the REV-025 corrections, blocking-only |
| Verdict | REQUEST_CHANGES |
| Tests executed by reviewer | NOT EXECUTED |

## 1. Disposition of REV-025 findings

Static review of d0c58b1..34c75ae (two commits ahead, zero behind), against the stored REV-025, builder response 7398038814, R25 build note, H-2 revision 6 + A-1 and DEV-06F D-12/D-15. Test references below are source inspection, not independent execution.

| Finding ID | State | Evidence and disposition |
|---|---|---|
| H2I-B01 | CLOSED | The live-chain verification, registry-serialized commit and recovery paths are not substantively changed. sources/custody.py:62–100, 224–259 retains operation binding and the external-request fence. |
| H2I-B02 | CLOSED | R24 registry, export and identity lock SQL is unchanged. tests/test_h2_r24_corrections.py:263–289 now starts PROCESSED replacement immediately after the final source check inside the upload transaction, checks the specific blocked backend and asserts a successful upload against the prior version. tests/pidtrack.py:15–64 records the operation's own PIDs; the completion/transfer tests likewise use targeted wait assertions. This addresses H2L-N01 by inspection. |
| H2I-B03 | CLOSED | sources/oauth_client.py:18–55 rejects duplicate keys at decoding, competing top-level objects, missing/malformed required fields and unknown installed-client fields, and emits one normalized configuration. sources/management/_custody_cli.py:16–30, 38–69 computes the project and digest from that configuration and constructs both clients only from the configuration retained after operation_open. sources/drive.py:131–138 reuses the parser; sources/custody.py:189–205 and operations/management/commands/tfai_real_data_admit.py:16–26 also use it. tfai_drive_login.py:25–29, 48–60 gates before the consent URL and fences the token exchange. tests/test_h2_r25_corrections.py:53–146 covers the real source-verify command for five malformed forms, reader/writer login refusal before the consent address, admission's actual project reader and the canonical positive control (including the operation's stored project/digest and constructed OAuth identity). The transport is synthetic; this establishes agreement of the effective local configuration, not Google-side attestation of ownership of an arbitrary client file. The direct custody-function fallback at custody.py:208–223 accepts a caller-supplied client as before; this is not the supported CLI construction path and is not independent evidence of configuration provenance. No new parser divergence in the reviewed production readers. |
| H2I-B04 | PARTIALLY_CLOSED — omitted finding state and non-exact verdict corrected; exact header cell count still has a residual | operations/admission.py:125–165 now checks the known header values and detects a recognized finding ID before discarding a missing state; check_reviews:296–307 rejects malformed records. tests/test_h2_r25_corrections.py:150–235 exercises the actual checker for missing pipe/tab state, an extra conflicting commit cell and extra/non-exact verdicts. tests/test_h2_i5_admission.py:525–574 loads the actual request fixtures for REV-019 through REV-025; all seven fixture bodies were compared to their actual PR comments and matched. The real-record test at tests/test_h2_r25_corrections.py:237–258 asserts the expected refusal for D-15, outstanding findings and REQUEST_CHANGES rather than a successful admission. Residual: operations/admission.py:115–129 calls line.strip().strip("|") before splitting. This removes ALL consecutive outer pipe characters, not exactly one framing delimiter. A canonical row with an appended empty third cell, e.g. the ordinary two-cell Verdict APPROVE row with one additional adjacent trailing pipe, is reduced to the same two cells as the valid row. The same applies to Commit reviewed. A malformed final header can therefore pass the strict canonical admission format check if the remaining checks pass. This is not the tested extra nonempty conflicting cell, and the bad double-pipe test at 230–235 has a nonempty cell after its empty cell. The corresponding legacy-tab edge also loses trailing empty tab cells through strip(). Required: preserve interior and boundary empty cells (remove at most the single optional pipe framing delimiter at each end; for tab rows preserve trailing tabs), enforce exactly two cells and add check_reviews regressions for extra empty cells in final Verdict and Commit reviewed, preserving actual historical formats. |
| H2I-B05 | CLOSED | Deployment-specific recovery drill, non-reuse and attestation checks unchanged; operations/admission.py:396–405 still checks the current deployment and attestation. |
| H2I-B06 | CLOSED | APP approval entry/allowlist and post-lock/post-tool binding and session checks are unchanged (api/sql/r24_api_dispatch.sql:103–114; api/sql/r23_api_dispatch.sql:189–203). |
| H2I-B07 | PARTIALLY_CLOSED — reopen single-use/freshness portion | Channel authentication, key privileges and proof MAC remain, but the new potentially blocking fence between freshness verification and nonce consumption introduces the stale-proof/replay boundary described in H2M-B01. |
| H2I-B08 | CLOSED | The new MCP fence at api/sql/r25_mcp_entry.sql:47–55 precedes nonce consumption and rechecks the deployment binding and mode. The dispatcher retains post-lock and post-tool binding/session validation. No stale-epoch business write established; the distinct channel-proof freshness defect is H2M-B01. |
| H2J-B01 | CLOSED | APP and MCP entry separation and APP approval allowlist unchanged; no regression to trusted entry/channel binding established apart from H2M-B01's proof freshness. |

## 2. Earlier H-2 findings

| Finding ID | State | Basis |
|---|---|---|
| H2-B01 | CLOSED | H2I-B01. |
| H2-B02 | CLOSED | H2I-B01. |
| H2-B03 | NOT REOPENED | No change to strict UTF-8 handling. |
| H2-B04 | CLOSED | Registry/chain serialization retained. |
| H2-B05 | CLOSED | H2I-B06 and H2J-B01. |
| H2-B06 | NOT REOPENED | D-12 Owner risk acceptance, not technical closure. |
| H2-B07 | CLOSED | Deployment-bound business-write checks retained. |
| H2-B08 | NOT REOPENED | DCR counter implementation unchanged. |
| H2-B09 | CLOSED | H2I-B05; independent real recovery evidence still required. |
| H2-B10 | CLOSED | H2I-B02. |
| H2-B11 | CLOSED | H2I-B03 local effective configuration correction; not a legal or compliance determination. |
| H2R3-B01 | CLOSED | H2I-B01. |
| H2R3-B02 | NOT REOPENED | Scoped writer retained. |
| H2R3-B03 | CLOSED | H2I-B01. |
| H2R3-B04 | NOT REOPENED | No new recovery-binding defect established. |
| H2R3-B05 | OPEN | H2I-B04 residual canonical-header validation. |
| H2R4-B01 | CLOSED | H2I-B05. |
| H2R4-B02 | NOT REOPENED | Historical integrity controls unchanged. |
| H2R4-B03 | CLOSED | H2I-B02. |
| H2R4-B04 | CLOSED | H2I-B03. |
| H2R5-B01 | NOT REOPENED | Writer-created root bootstrap unchanged. |

## 3. New blocking findings

| Finding ID | State | Location, failure scenario and required change |
|---|---|---|
| H2M-B01 | OPEN | Authorization and replay integrity: api/sql/r25_mcp_entry.sql:32–56 validates the proof timestamp (120-second window) and MAC BEFORE acquiring the potentially blocking shared backup fence, but after waiting checks only binding, tool and mode, then deletes nonces older than ten minutes and consumes the proof at 56–58. Unlike the R24 entry sequence, R25 explicitly interposes this potentially long wait before the nonce reservation. If a call with a still-fresh already-consumed proof queues behind an exclusive backup fence, the binding stays unchanged, and the wait extends beyond nonce retention, the stale call can pass its post-fence checks, delete the original nonce during cleanup and reserve the same nonce again. Even a shorter wait can admit a never-used proof that is outside its freshness window by consumption. The retained dispatch checks do not revalidate the proof timestamp. This violates the single-use and freshness guarantees of H2I-B07; it is a static concurrency counterexample, not a reproduced incident. Required: validate freshness against the time at proof consumption, after the fence, and ensure any further blocking nonce operations cannot reopen the replay window; coordinate current-key validation with rotation if key validity is intended to change at rotation commit. Preserve fence-first binding/tool/mode refusal and no nonce consumption on those refusals. Add deterministic backend-specific regression cases for a proof expiring while waiting with unchanged binding, and an already-used proof whose retained nonce becomes eligible for cleanup while the call waits; assert E-CHANNEL and no new entry/business effect. The current tests at tests/test_h2_r25_corrections.py:263–294 exercise maintenance and changed deployment binding but not same-binding proof expiry/replay. |

## 4. Non-blocking advice

| Advice ID | Advice |
|---|---|
| H2M-N01 | H2L-N02 is otherwise addressed: api/sql/r25_mcp_entry.sql:47–55 and docs/design/TFAI_Lock_Order.json list the backup fence first; no reversed lock order established in the inspected paths. The maintenance read-only nonce bookkeeping exception is explicit. operations/management/commands/tfai_channel_key.py:29–44 verifies the fingerprint without mutation, and the runbook §3 and §8.2 step 9 accurately identify tfai_svc and table owner tfai_migrator as key readers, not tfai_app. The ACL and verify regression at tests/test_h2_r25_corrections.py:297–314 is appropriate; update the remaining misleading CLI module docstring (lines 4–5: “only the function owner reads”) to match. The verification compares the locally supplied key fingerprint, not a remote readback of the deployed Worker's secret. |

## 5. Gate and limitations

REQUEST_CHANGES. Seven of the nine current findings CLOSED; H2I-B04 and H2I-B07 PARTIALLY_CLOSED. One new blocking finding, H2M-B01. Builder FULL evidence run_validation.json at 20261204T013115Z-934d2e identifies implementation commit 34bcbe54f04962ef3e680dadf086e53c214916be, 698 collected, 696 passed, two environment-optional Docker skips. The build note reports smoke OK; R25_failing_first_d0c58b1.log reports 18 failures and 18 passes. These are builder evidence, not independently executed or independently validated test results. The review was static, targeted to the specified delta and named files; no exhaustive repository-wide reader inventory, full admission-checker execution, evidence-digest reproduction, live Drive call, or deployment test was performed. The proposed required-review list is not approved, REV-014/015/016 remain missing under D-15, and real-data admission remains refused. No acceptance, merge, deployment, real-data entry or cost is authorized. Only the Owner accepts work.