<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7399684101 ; author: walter-luo ; created: 2026-12-04T03:05:39Z ; body sha256: 153643275bef5ff258e79b4c3a4d6cb197f20c1aa222a185008735efb7bb0657. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-028

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-028 |
| Commit reviewed | 8f8c96d4a2790fc903e4e3d16c3566c20805b17b |
| Review date | 2026-12-03, America/Toronto |
| Stage | Independent delta review of the REV-027 corrections, blocking-only |
| Verdict | REQUEST_CHANGES |
| Tests executed by reviewer | NOT EXECUTED |

## 1. Current findings

Static review of f34517db7f21750fb29306820d42edf91d9a175c..8f8c96d4a2790fc903e4e3d16c3566c20805b17b (two commits ahead, zero behind), REV-027, builder response 7399586899, R27 build note, D-16, DEV-06F D-12/D-15 and H-2 revision 6 + A-1. Test references below refer to inspected test source, not reviewer execution.

| Finding ID | State | Evidence and disposition |
|---|---|---|
| H2I-B01 | CLOSED | No change to custody, registry serialization, recovery or external-request fencing in the delta. |
| H2I-B02 | CLOSED | No change to the R24 export, registry or source-identity locking paths. |
| H2I-B03 | CLOSED | No change to normalized OAuth configuration, operation identity binding or custody client construction. |
| H2I-B04 | PARTIALLY_CLOSED | operations/admission.py:120–152 now catches the REV-027 leading-empty-cell cases and other extra cells in recognized framed pipe rows and tab rows, including beside a valid row. tests/test_h2_r27_corrections.py:49–111 exercises the real check_reviews function with four defect cases and an ordinary prose positive control; R26 tests at 50–99 retain interior/trailing empty-cell coverage. Residual: the fallback row recognizer at admission.py:132–144 only recognizes pipe rows starting with a pipe or rows containing a tab, whereas the primary label regexes at 26–27 and _row_cells at 120–129 permit optional pipe framing. In a pipe header table, an unframed row with a nonempty leading cell is consequently ignored before validation. Concrete static counterexample: immediately after a valid Verdict APPROVE row, insert a row whose literal text is described as three pipe-separated cells, Extra, Verdict, REQUEST_CHANGES, without a leading framing pipe (and optionally without a trailing framing pipe). The label is in the second cell, not the first; neither the anchored label regex nor _is_table_row recognizes it, so _header_value returns APPROVE from the valid row. An analogous row with Extra, Commit reviewed, and a different commit is ignored. This is a malformed extra-cell row within the header table, not prose naming a label; unframed pipe rows are already supported when the label is first. The valid final record can therefore pass this predicate despite the conflicting row, assuming all other admission predicates pass. Required: use consistent table-row recognition for optional-framing pipe tables (including malformed rows within the table), or enforce an explicit framing contract and refuse malformed rows within it rather than silently ignoring them. Preserve ordinary prose and legacy tab controls. Add actual check_reviews tests for both labels with nonempty leading extra cells in unframed pipe rows beside valid rows, and representative leading/interior/trailing nonempty cells in framed and tab formats. No new ID for this residual of the same exact-header requirement. |
| H2I-B05 | CLOSED | No change to deployment-specific recovery drill, backup attestation, non-reuse or transactional admission version checks. |
| H2I-B06 | CLOSED | APP entry and approval allowlist unchanged; api/sql/r24_api_dispatch.sql:103–114 continues to separate the web entry from MCP. |
| H2I-B07 | CLOSED | H2M-B01 correction below establishes the current-key and proof freshness boundary for the supported MCP isolation contract. |
| H2I-B08 | CLOSED | api/sql/r27_mcp_entry.sql:26–38 rejects unsupported isolation and retains the shared backup fence before binding/authentication. No new stale-epoch business-write path established in the delta. |
| H2J-B01 | CLOSED | api/sql/r24_api_dispatch.sql:90–119 retains the separate trusted wrappers; R27 changes only the MCP entry function, not channel declaration authority. |
| H2M-B01 | CLOSED | api/sql/r27_mcp_entry.sql:10–40 is VOLATILE SECURITY DEFINER with a fixed search path; its first executable check refuses any isolation other than READ COMMITTED, before database table reads, writes or advisory locks. Initial local variable expressions use input only. The shared transaction fence precedes the binding, authentication and FOR SHARE key read. Rotation retains the exclusive transaction fence and key update in api/sql/r26_mcp_entry.sql:79–104. If the entry holds the shared fence, rotation cannot commit until that entry transaction ends; if rotation commits first, the subsequent READ COMMITTED key read observes the replacement. The stale fixed-snapshot case cannot reach the key read. The bound wrapper at r24_api_dispatch.sql:90–99 returns an entry refusal without dispatch. R27 migration 0011 depends on 0010 and replaces the effective function. tests/test_h2_r27_corrections.py:136–170 uses the actual runtime-role bound call, fixes a REPEATABLE READ snapshot before a genuinely different Operator key commits, checks refusal with no nonce/batch/channel effect, then checks old-key refusal in an ordinary transaction and successful new-key admission. Lines 173–183 check exact isolation refusal and untouched nonce for REPEATABLE READ and SERIALIZABLE. The guard also rejects READ UNCOMMITTED by inspection; see advice below for the missing explicit regression. Lines 41–67 preserve freshness/MAC/mode checks before nonce consumption and a fresh-time check after insertion. R26 tests at 159–213 retain fence-wait, expired replay and exclusive-rotation ordering coverage. R27 tests at 187–209 use actual bound calls, same nonce, backend-specific blocking, clock advancement and rollback of the first holder to cover the subsequent insert wait; the assertion checks refusal and absence of both batch and channel effects. Under the documented no-override and no-large-clock-step operating assumptions, the 600-second retention exceeds the maximum 240-second interval between fresh admissions of the same proof. No residual of the REV-027 stale-snapshot defect established by static review. |

Historical compatibility: inspected the actual stored H-2 admission records used by tests/test_h2_i5_admission.py:526–573, including REV-012's older record format, REV-017's emphasized verdict, REV-018's tab format and REV-019 through REV-027 pipe headers. The available historical header rows remain compatible by inspection. Compared the nine stored request fixtures REV-019 through REV-027 and the nine corresponding stored D-16 record bodies against their live PR comments, allowing terminal whitespace; all matched. The real-record regression at tests/test_h2_r27_corrections.py:114–132 uses actual check_reviews and offline request/record fixtures and asserts exactly the outstanding findings, missing D-15 records and final REQUEST_CHANGES. The real-record helper uses REV-012, REV-017, REV-018 and REV-019 onward; REV-013 is an H-1 PR #9 delta and not in that fixture; REV-014 to REV-016 are missing required records, not successfully parsed reviews. Full parser/linkage execution was not performed independently.

## 2. Earlier H-2 findings

| Finding ID | State | Basis |
|---|---|---|
| H2-B01 | CLOSED | H2I-B01. |
| H2-B02 | CLOSED | H2I-B01. |
| H2-B03 | NOT REOPENED | Strict UTF-8 handling unchanged. |
| H2-B04 | CLOSED | Registry/chain serialization retained. |
| H2-B05 | CLOSED | H2I-B06 and H2J-B01. |
| H2-B06 | NOT REOPENED | D-12 Owner risk acceptance, not technical closure. |
| H2-B07 | CLOSED | Deployment-bound business-write controls retained; H2I-B07 and H2I-B08. |
| H2-B08 | NOT REOPENED | DCR counter unchanged. |
| H2-B09 | CLOSED | H2I-B05; real recovery evidence remains a separate gate. |
| H2-B10 | CLOSED | H2I-B02. |
| H2-B11 | CLOSED | H2I-B03 local configuration correction, not compliance determination. |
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

None separately established. The remaining malformed-header counterexample is a residual of H2I-B04 (and H2R3-B05), not a new finding ID.

## 4. Non-blocking advice

| Advice ID | Advice |
|---|---|
| H2O-N01 | Include PostgreSQL READ UNCOMMITTED in the explicit isolation regression at tests/test_h2_r27_corrections.py:174–183. PostgreSQL treats it like READ COMMITTED for visibility, but the declared contract is READ COMMITTED only and the current_setting guard rejects its distinct setting. This is a coverage improvement, not a demonstrated defect. |

Prior advice H2N-N01 and H2N-N02 addressed: TFAI_Lock_Order.json:21–24,162–167 names the shared MCP entry, exclusive rotation and backup-first ordering; Runbook §3 line 64 documents both clock assumptions and the isolation contract. The new same-nonce insert-wait test covers the requested scenario. The clock assumptions remain operational constraints rather than independently verified deployment facts.

## 5. Gate and limitations

REQUEST_CHANGES. Nine current findings CLOSED; H2I-B04 PARTIALLY_CLOSED; earlier H2R3-B05 OPEN. The remaining counterexample is static, not an executed reproduction. Builder FULL run evidence/runs/20261204T025441Z-13f99a/run_validation.json identifies implementation commit 7d4570732ed1d1b9c9b9e3155916387e1238eda5, 718 collected, 716 passed and two Docker-environment skips; builder reports smoke OK. The failing-first log evidence/h2/R27_failing_first_f34517d.log reports six failures and four passes. These are builder evidence only. No independent tests, PostgreSQL execution, complete evidence-digest reproduction, live Drive operation or deployment verification performed. D-15 still requires REV-014/015/016, the required-review list remains proposed, and the independent recovery, compliance and real-data admission gates remain separate. D-12 remains Owner risk acceptance, not technical closure. Nothing here authorizes acceptance, merge, deployment, real-data entry or cost. Only the Owner accepts work.