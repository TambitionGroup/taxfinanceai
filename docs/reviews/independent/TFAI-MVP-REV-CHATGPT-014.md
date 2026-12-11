<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7401065207 ; author: walter-luo ; created: 2026-12-04T04:18:28Z ; body sha256: 1058cb7c670a40357bc8a62b3c88dc352e20c35feabe26e2f1a11651a32291a8. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-014

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-014 |
| Commit reviewed | b9f845e5628ca5568f2ac81b9b3b63fbb3e5fcd4 |
| Review date | 2026-12-03, America/Toronto |
| Stage | Independent blocking-only review of DEV-06E (Worker, B-23, B-22) at the current head |
| Verdict | REQUEST_CHANGES |
| Tests executed by reviewer | NOT EXECUTED |

### Scope disposition

| Item | State |
|---|---|
| A1 | CLOSED — surviving Worker identity and dispatch controls: worker/src/app.js:74–81, worker/src/tools.js:20–25, worker/src/db.js:37–44, api/sql/r23_api_dispatch.sql:136–183 and api/sql/r27_mcp_entry.sql:10–75. The earlier entry implementation has been replaced; REV-029's disposition of H2I-B06/B07, H2J-B01 and H2M-B01 is not reopened. |
| A2 | CLOSED — worker/src/google.js:22–41 checks the directly exchanged Google identity token; api/sql/h2_i4_hardening.sql:194–217,272–300 replaces automatic email-based binding with Owner prebinding and refuses revoked/inactive identities. Static review of tests/test_w01_worker_db.py:37–84. |
| A3 | SUPERSEDED — R2 upload, tickets and object registration removed by H-2. worker/src/tools.js:1–8,20–25 and sources/sql/h2_i1_custody.sql:19–38,586–635,929ff establish the replacement direction; do not reopen disposed H-2 custody findings from REV-021–029. |
| A4 | SUPERSEDED — R2 signed-download and storage paths removed; H-2 custody/verification is the replacement, reviewed through REV-029. |
| A5 | CLOSED — fixed Google token exchange destination in worker/src/google.js:5–6,24–26, intended Neon transport in worker/src/db.js:8–11, CIMD disabled in worker/src/app.js:143–157, no committed runtime credentials in inspected Worker configuration; deployment verification remains separate. |
| A6 | OPEN — R14-B01: manual response evidence is attached before initiating-user/connection authorization on a terminal-result path. |
| A7 | OPEN — R14-B02: release record validation can incorporate unbound or incomplete evidence, including purported independent test status from builder-derived input. |

### Blocking findings

| ID | State | Class | Location | Finding and required correction |
|---|---|---|---|---|
| R14-B01 | OPEN | Authorization / financial evidence integrity | skills/sql/b23_manual_provider.sql:243–261,324–340; tests/test_b23_manual_provider.py:92–130 | The manual-result wrapper checks the evidence uploader against the run initiator, not the caller. The core attaches response_source_id and records RUN_MANUAL_RESPONSE before checking lease expiry and initiating user/connection. A different authorized company member invoking the result for an expired run can therefore persist a response-source association and audit event before the function returns ABANDONED normally. This is not merely recovery of an expired run: it consumes the unique evidence association without the required relay authority. Move attachment and audit behind the initiator/connection check; any permitted expiry recovery by another member must leave the response evidence unbound. Add negative runtime/API tests for a non-initiating member or connection submitting an otherwise eligible source after expiry, and for inactive initiator handling; assert no evidence association, no response audit and no draft. Existing tests of stale/expired results and other-uploaders do not establish this combined invariant. |
| R14-B02 | OPEN | Release evidence integrity / authorization | ops/release_record.py:64–80,91–114,117,131; tests/test_b22_release.py:49–62,89–125 | The generator verifies only the input hashes actually supplied in run_validation.json, rather than requiring a complete evidence inventory. It also reads the derived CSV and copies its builder and independent statuses into the release record without binding that CSV to validated run inputs or deriving those statuses from authoritative evidence. The current FULL run's input hashes exclude the derived CSV. An evidence-only change can thus alter reported status without invalidating the checked hashes; the positive unit fixture also omits several production evidence inputs. The candidate designation is not itself Owner acceptance, but the artifact does not reliably enforce A7's requirement to refuse missing/tampered evidence. Require the prescribed evidence set, reconcile collection/results/counts and smoke evidence, bind and validate derived statuses, and populate independent status only from verified independent records (otherwise NOT_EXECUTED). Add missing-input, altered-derived-status, inconsistent-count and failed/missing-smoke regressions. Do not interpret this finding as a bypass of the separately reviewed H-2 D-15 admission gate. |

### Non-blocking advice

None.

### Evidence and limitations

Independent static source review at the pinned commit; no tests executed by reviewer. Builder evidence: evidence/runs/20261204T033428Z-691ccb/run_validation.json identifies 3cd1accc6157dc3517509ee89fa5c1b5a6968995, FULL, 733 collected, 731 passed, two environment-optional Docker skips; environment.json reports successful pytest and smoke exits. The commit comparison to the reviewed SHA is three commits ahead, with evidence, review/design documentation and proposed admission configuration changes, not production code changes. The current skipped run is not a complete release-candidate test run; the observed validation code refuses its unequal counts. Neither the builder result nor its digests were independently reproduced. No live deployment, Google/Neon integration execution, migration execution or actual financial-data use was verified. REV-029 remains authoritative for already-disposed H-2 issues; D-12 Owner risk acceptance is not technical closure.

REQUEST_CHANGES is confined to the two findings above. No deployment, merge, financial action, or Owner acceptance is authorized by this record.