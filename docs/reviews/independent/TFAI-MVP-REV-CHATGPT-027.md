<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7398856147 ; author: walter-luo ; created: 2026-12-04T02:21:39Z ; body sha256: 6ab0a257fa910b297db4d06b22d477c3da7dc8b155a88b80547ee6ecc58e48f0. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-027

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-027 |
| Commit reviewed | 74b73a02c399bc97c0282d8b552bbfff8e3ffba3 |
| Review date | 2026-12-03, America/Toronto |
| Stage | Independent delta review of the REV-026 corrections, blocking-only |
| Verdict | REQUEST_CHANGES |
| Tests executed by reviewer | NOT EXECUTED |

## 1. Current findings

Static review of ea7590686181c2879fa69030e6d401be5b9c215e..74b73a02c399bc97c0282d8b552bbfff8e3ffba3 (two commits ahead, zero behind), including REV-026, builder response 7398729922, R26 build note, D-16 protocol, DEV-06F D-12/D-15 and H-2 revision 6 + A-1. The following test references describe inspected test source, not independent execution.

| Finding ID | State | Evidence and disposition |
|---|---|---|
| H2I-B01 | CLOSED | No change to custody, registry serialization, recovery or external-request fencing in the reviewed range. |
| H2I-B02 | CLOSED | No change to the R24 export, registry or source-identity lock paths or their regression tests. |
| H2I-B03 | CLOSED | No change to the normalized OAuth configuration, operation identity binding or custody client construction. |
| H2I-B04 | PARTIALLY_CLOSED | operations/admission.py:120–160 corrects the previous trailing-empty-cell loss: one framing delimiter removed at each end, trailing tabs preserved, exactly two cells required for recognized Verdict and Commit reviewed rows. tests/test_h2_r26_corrections.py:50–99 exercises the actual check_reviews path with the five malformed final records, not a parser surrogate. tests/test_h2_r26_corrections.py:102–122 and tests/test_h2_i5_admission.py:526–572 cover historical formats and actual request/record linkage using offline fixtures. I compared all eight request fixture bodies REV-019 through REV-026 with their corresponding live PR comments; they match (allowing the file's terminal newline), and inspected the stored historical header rows, including the REV-018 tab format. Residual: the row selection at admission.py:26–27,136 precedes cell validation. An additional leading empty pipe cell puts a header outside both anchored label regexes. If a final record contains a valid APPROVE row and a second conflicting Verdict row with an extra leading empty cell (two opening pipe characters before the Verdict label), the second row is silently ignored; the same applies to an additional Commit reviewed row with that malformed framing. A sole malformed final header would fail as missing, but this duplicate/conflicting case need not fail if all other admission predicates pass. This violates the requested refusal of extra cells and the single-header rule, rather than the original trailing-cell regression. Required: recognize malformed leading-cell versions of the designated header within the header table and refuse them, including when a valid row also exists; preserve historical formats. Add actual check_reviews regressions for a valid final header plus an extra leading-empty-cell conflicting header of each kind. Do not treat arbitrary prose mentioning the label as a header. |
| H2I-B05 | CLOSED | No change to deployment-specific recovery drill, backup attestation, non-reuse or database admission version rechecks. |
| H2I-B06 | CLOSED | APP entry separation, approval allowlist and post-lock/post-tool session validation unchanged in api/sql/r24_api_dispatch.sql:103–114 and r23_api_dispatch.sql:189–203. |
| H2I-B07 | PARTIALLY_CLOSED | The ordinary READ COMMITTED path now checks proof authority after the fence and rechecks freshness after nonce reservation; the key rotation guarantee is not established for all permitted runtime transactions (H2M-B01 residual below). |
| H2I-B08 | CLOSED | The R26 MCP entry takes the shared backup fence before binding, proof and mode checks (api/sql/r26_mcp_entry.sql:36–58); the dispatcher's existing binding rechecks are unchanged. No new stale-epoch write established in the delta under the supported normal transaction path. The fixed-snapshot concern below is specifically the claimed new rotation boundary; broader transaction-isolation hardening was not exhaustively reviewed. |
| H2J-B01 | CLOSED | APP/MCP entry authority separation remains intact; no new alternate channel declaration path. The current-key issue is recorded under H2M-B01 and H2I-B07. |
| H2M-B01 | PARTIALLY_CLOSED | The original same-binding fence-wait expiry/replay defect is corrected for ordinary READ COMMITTED transactions. api/sql/r26_mcp_entry.sql:36–58 takes the fence before binding, authentication, key read, format, freshness, MAC, tool and mode; all pre-nonce refusals leave the nonce untouched. Lines 62–69 clean and reserve on the same clock and recheck freshness after any uniqueness wait. On a normally advancing clock, if both accepted proof timestamps satisfy the +/-120-second window, an earlier successful consumption is at most 240 seconds old, below the 600-second retention threshold; a conflicting insert is refused, and a delayed successful insert that is no longer fresh cannot create the channel entry. The later entry/dispatch work occurs after proof consumption, not a second proof admission. The expired post-insert refusal may retain the nonce, which is fail-closed and is not a pre-nonce refusal. proposals/sql/s03r_corrections.sql:1256–1261 defines the effective VOLATILE tfai_clock using clock_timestamp unless overridden; skills/sql/b10_skills.sql:11–16 grants app/svc SELECT only on the override. This assumes the trusted Operator does not set an override in a deployed instance and the clock does not jump backwards across the retention interval. tests/test_h2_r26_corrections.py:152–189 uses backend-specific waits and the real bound entry (tests/test_h2_r24_corrections.py:132–134); it checks E-CHANNEL and absence of new business/channel effects for both original scenarios. Lines 193–213 genuinely exercise exclusive rotation waiting on an in-flight shared-fence transaction, but use the same key and do not test rejection of an old key after rotation. Residual authorization boundary: r26_mcp_entry.sql:36–42 uses an advisory fence followed by an ordinary SELECT of the key, not a current-version locking read or an isolation-level guard. A runtime transaction using REPEATABLE READ can establish its MVCC snapshot before rotation without taking the backup fence; the Operator can rotate and commit (91–98); the runtime can then acquire the shared fence and still see the old key in its fixed snapshot. A fresh unused proof made under the old key can consequently be accepted after the claimed rotation boundary, assuming unchanged binding and credentials. A unique nonce insert need not conflict with the rotation, which updates a different table. This is a static PostgreSQL snapshot counterexample, not a reproduced test result. The runtime role is a login (ops/db/00_roles.sql:18–21,58–60) with EXECUTE on the entry and bound wrapper (api/sql/r24_api_dispatch.sql:90–99,116–119); the inspected entry/wrapper do not constrain the caller to READ COMMITTED. VOLATILE does not override REPEATABLE READ's transaction snapshot. Required: enforce a fail-closed transaction-isolation contract at the trusted entry, or otherwise make the current key read fail closed when the transaction snapshot predates rotation; ensure no successful old-key proof admission after rotation commit. Add a deterministic test with a genuinely different key, a runtime-role transaction whose fixed snapshot predates rotation, and an otherwise fresh unused old-key proof. Verify refusal or safe serialization failure and no new nonce/channel/business effect, plus a new-key positive control. |

## 2. Earlier H-2 findings

| Finding ID | State | Basis |
|---|---|---|
| H2-B01 | CLOSED | H2I-B01. |
| H2-B02 | CLOSED | H2I-B01. |
| H2-B03 | NOT REOPENED | Strict UTF-8 handling unchanged. |
| H2-B04 | CLOSED | Registry/chain serialization retained. |
| H2-B05 | CLOSED | H2I-B06 and H2J-B01. |
| H2-B06 | NOT REOPENED | D-12 Owner risk acceptance, not technical closure. |
| H2-B07 | CLOSED | Existing deployment-bound business-write controls unchanged apart from the MCP entry strengthening; see the rotation residual above. |
| H2-B08 | NOT REOPENED | DCR counter unchanged. |
| H2-B09 | CLOSED | H2I-B05; real recovery evidence still required. |
| H2-B10 | CLOSED | H2I-B02. |
| H2-B11 | CLOSED | H2I-B03 local effective-configuration correction, not a compliance determination. |
| H2R3-B01 | CLOSED | H2I-B01. |
| H2R3-B02 | NOT REOPENED | Scoped writer unchanged. |
| H2R3-B03 | CLOSED | H2I-B01. |
| H2R3-B04 | NOT REOPENED | No new recovery-binding defect established. |
| H2R3-B05 | OPEN | H2I-B04 residual header/admission validation. |
| H2R4-B01 | CLOSED | H2I-B05. |
| H2R4-B02 | NOT REOPENED | Historical integrity controls unchanged. |
| H2R4-B03 | CLOSED | H2I-B02. |
| H2R4-B04 | CLOSED | H2I-B03. |
| H2R5-B01 | NOT REOPENED | Writer-created root bootstrap unchanged. |

## 3. New blocking findings

None separately established. The two residual defects are recorded against existing H2I-B04 and H2M-B01 (also H2I-B07), rather than creating duplicate finding IDs.

## 4. Non-blocking advice

| Advice ID | Advice |
|---|---|
| H2N-N01 | H2M-N01 is addressed in operations/management/commands/tfai_channel_key.py:1–11 and runbook §3, line 64: the Operator and function owner are the key readers, and --verify compares the locally supplied key, not a remote Worker readback. The CLI uses op_result (tenancy/operator.py:71–93), not a shared writer_guard followed by an exclusive upgrade. Lock order is backup first; docs/design/TFAI_Lock_Order.json:162–167 lists both entry and rotation. Update the backup lock's summary at lines 23–24 to also name exclusive channel-key rotation. |
| H2N-N02 | Add a deterministic same-nonce insert-wait/rollback test to exercise the second freshness check at r26_mcp_entry.sql:67–69 directly; the present tests exercise fence waits, not this subsequent uniqueness wait. The code is fail-closed by inspection on the ordinary clock. Document the clock-override prohibition in deployment and the retention assumption about backward clock corrections. In the replay test, advancing the effective clock alone ages the nonce; also subtracting 11 minutes from seen_at exaggerates its age on R26, though it still exercises the original R25 failure where cleanup used wall clock. |

## 5. Gate and limitations

REQUEST_CHANGES. Seven current findings remain CLOSED; H2I-B04, H2I-B07 and H2M-B01 are PARTIALLY_CLOSED. No new independent finding IDs are needed. The two residual scenarios are static counterexamples and require executable regression evidence. Builder FULL run evidence/runs/20261204T020854Z-f41a03/run_validation.json identifies e333c20e122a69dd719e2cdec56338c595984d53, 708 collected, 706 passed and two Docker-environment skips; the build note reports fresh-install smoke OK and the failing-first log reports seven failures and three passes. These are builder-reported results only. No independent tests, PostgreSQL execution, full evidence digest reproduction, live Drive operation or deployment verification were performed. Historical fixture linkage and header forms were inspected; full check_reviews execution was not performed. D-15 still requires REV-014/015/016 and the proposed required-review list is unapproved; the independent recovery, compliance and real-data admission gates remain separate. D-12 remains an Owner risk acceptance, not technical closure. Nothing in this record authorizes acceptance, merge, deployment, real-data entry or cost. Only the Owner accepts work.