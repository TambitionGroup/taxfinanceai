# TFAI DEV-06D build note — B-12 to B-20 (builder)

| Field | Value |
|---|---|
| Author | Claude (designer and builder). Not independently reviewed. |
| Date | 2026-11-26 (America/Toronto) |
| Authority | TFAI-DEC-MVP-DEV-06D (`governance/decisions/TFAI-DEC-MVP-DEV-06D.md`): B-12 through B-20, ending at the B-21 consolidated review gate. The Worker, B-22 and B-23 are excluded. |
| Base | `dev/sprint-03` (PR #9, open, at its review gate); branch `dev/sprint-04` |
| Design baseline | FSD MVP 0.3 Candidate (with the DEV-06C row corrections), Architecture H-1 (views and actions are database tools behind `tfai_api_call`) |
| Status vocabulary | **Implemented** and **builder-tested** on this branch. Not Accepted. The FSD `St` column stays as approved (PROPOSED) until independent review; deviations from the FSD text are listed in §3 for review rather than written into the FSD. |

## 1. What was built

| Item | Module | FSD | Tests | Database enforcement |
|---|---|---|---|---|
| B-12 statement coverage check; evidence-reference key registry | `banking` 0002 | FC-03.04 | T03-11 | AFTER INSERT trigger on `tfai_statement`: `COVERAGE_GAP` / `COVERAGE_OVERLAP` (MEDIUM, subject STATEMENT), once per interval and account; `tfai_evidence_ref_key` registry replaces the key list inside `tfai_exception_validate` |
| B-13 workpapers | `workpapers` 0001 | FC-07.01–07.05 | T06-01…06, T10-03 | hashed global templates (only `GENERIC_DRAFT_V1` enabled); Owner activation bound to the hash; immutable lines, source or ASSUMPTION (CHECK), status only through a CPA conclusion (trigger); DRAFT Markdown/CSV export in the result |
| B-14 Ontario CCPC/HST evidence checklist | `workpapers` 0002 | FC-07.06 | T07-01…06 | global `tfai_checklist_item` (CK-01…CK-10, official canada.ca/ontario.ca sources, retrieval date 2026-11-26, years {2026}); computed on request; BLOCKED / UNVERIFIED_FOR_YEAR / CPA_CONFIRMATION_REQUIRED, never a filing |
| B-15 invoice delivery evidence | `delivery` 0001 | FC-06.01–06.05, §4.7, FD03-05 | T04-08…13, T04-21, T04-22, T04-26, T04-27 | invoice of record unique per (company, ledger identity, normalized number), immutable, stable across re-designation; append-only comparisons with a guard that recomputes the ledger fields and the result; delivery created only with its MATCH in the same transaction; state moves only with the matching Owner attestation in the same transaction (RLS R-T-OWNER); no send path |
| B-16 Skill v2 | `skills` 0002 | FC-08.02–08.04 | T08-03…06 | data-category narrowing in drafts; exact delta and its hash; activation and isolation as delivered in B-10; `ops/release_manifest.json` compared with the shipped template hashes |
| B-17 checkpoints and Owner provider switch | `skills` 0003 | FC-08.09, 08.10, §4.9 | T09-01, 02, 04.2, 05, 06, 08, 11, 19 | immutable `tfai_task_checkpoint`; epoch and checkpoint version move only together with a checkpoint written in the same transaction (trigger, CHECK `epoch = checkpoint_version + 1`); budgets never decrease |
| B-18 profile stale flags; settings change requests | `proposals` 0002 | FC-01.10, 01.15 | T01-28, T10-04 (T05-05 stays with B-06) | stale = material hash differs; `tfai_settings_change_request` decided once by the Owner, APPLIED only with the real setting created in the same transaction (trigger), RLS keeps other roles from reaching any row |
| B-19 backup, verify, restore, startup integrity, quarantine, release | `operations` 0001, `api` 0003, `tenancy` 0012 | FC-10.01–10.05, 10.10, §4.10, §4.11, D1, D4-R | T05-28, T11-01…17 | exclusive backup lock (I-14); restore sets quarantine before start; call-contract allowlist (E-QUAR-FROZEN, audited) plus freeze triggers on proposals, confirmations and attestations; release checks recorded in `tfai_release_check`; Owner dispositions in `tfai_release_disposition` |
| B-20 full export, offboarding, custody | `operations` 0002 | FC-10.06–10.08, W9 | T12-02, 03, 04, 06, T05-11, T01-02.5 | export through row security, sentinel scan before return; offboarding revokes through the membership function and deletes nothing; append-only custody events (COMPLETE Owner only, by RLS) |

New tools (all through `tfai_api_call`, catalogued in `tfai_tool`, covered by the B-11 allowlist and the T01-14 table inventory): `delivery_prepare`, `delivery_attest`, `delivery_get`, `delivery_list`; `task_switch_provider`; `settings_change_propose`, `settings_change_decide`, `settings_change_list`; `release_disposition_record`, `company_release`, `quarantine_status`; `full_export`, `company_offboard`, `custody_record`, `custody_status` (B-13/B-14 tools are listed in their commits). New Operator commands: `tfai_backup`, `tfai_backup_verify`, `tfai_restore`, `tfai_integrity_check`.

## 2. Design choices within the approved scope (for ChatGPT review)

| ID | Choice | Alternatives | Why |
|---|---|---|---|
| D6D-01 | New authority action `PREPARE_INVOICE_DELIVERY` (Owner, CPA, User; not in a pending workspace) | reuse `EDIT_DRAFT` (pending-allowed) or `RECORD_POSTING_ATTESTATION` | FSD §5 has its own row "Prepare invoice delivery (register + compare)" with pending Denied; no existing action has exactly that set |
| D6D-02 | FC-06.01 register and FC-06.02 compare run in one tool call (`delivery_prepare`) | two tools | Each call is one registration attempt plus one append-only comparison, which is what FD03-05 constrains; one transaction removes a window between registration and comparison |
| D6D-03 | The ledger invoice is read from the rows of the proposal's MATCH readback: number required (normalized: case-folded, all whitespace removed); date = invoice date column, else the entry date; total = invoice total column, else the entry's debits; tax required (`E-INVOICE-LEDGER-INCOMPLETE`); conflicting values `E-INVOICE-LEDGER-CONFLICT` | require all four columns; read from the proposal content | The verified ledger row is the evidence (FC-06.01); defaults are only those the journal entry itself fixes; tax has no safe default |
| D6D-04 | A repeat-delivery refusal is returned as the tool result (`ok: false`, `E-DELIVERY-EXISTS`) instead of raised, so the `POTENTIAL_REPEAT_DELIVERY` exception it creates persists; one OPEN exception per (code, invoice, proposal) | raise (the exception would roll back) | FSD requires both the refusal and the HIGH exception "linked to both"; the exception subject is the invoice of record (first proposal) with the second proposal in its evidence |
| D6D-05 | Exception subject type `INVOICE` (subject = invoice of record) for INVOICE_ARTIFACT_MISMATCH, POTENTIAL_REPEAT_DELIVERY and DUPLICATE_SEND | subject PROPOSAL | One subject links both proposals and every delivery event of the same ledger invoice |
| D6D-06 | `task_switch_provider` uses the `ACTIVATE_SKILL` authority (Owner) | `MANAGE_SETTINGS`; a new action | FSD 08.09 says Owner and §5 has no row; switching a task's provider is Skill-run governance like activation |
| D6D-07 | Checkpoint item `verified` = line still in the company, not a duplicate, and no open HIGH/CRITICAL exception on its source; at the next start unverified items are revalidated and either `REVALIDATED` (sent) or `EXCLUDED` (not sent), recorded on the run and returned with its result | treat every item of a switched run as unverified | Gives FC-08.09 "unverified items revalidated before reuse" a deterministic, testable rule using existing evidence states |
| D6D-08 | After a switch, a new run must use the pinned provider (`E-POL-PROVIDER` otherwise); `task_run_result` checks the epoch before the run state, so a late result of a switched run is `E-EPOCH-STALE` (§4.9 "any write carrying an old epoch or run ID") | keep `E-RUN-STALE` for terminal runs | Matches §4.9 wording; a same-epoch terminal run still answers `E-RUN-STALE` |
| D6D-09 | A READY task may pause for handoff only through a switch (epoch + 1 with its checkpoint) | switch only RUNNING/PAUSED tasks | FSD 08.09 precondition is "task unfinished" |
| D6D-10 | Stale flags (proposals and workpapers) use the material hash, not the version number; a legal-name change flags nothing | version number | FC-01.10 cascades only on material change; T10-04 says "material profile field" |
| D6D-11 | Settings change APPLY calls the real tool function in the same transaction (its authority and validation apply; a refusal leaves the request OPEN); MEMBERSHIP supports INVITE, REVOKE, CHANGE_ROLE; the invitation token is returned to the Owner and never stored | store the payload and apply later | "APPLIED requires the Owner action that creates the real setting in the same transaction" (§3.2) |
| D6D-12 | Backup table copies are JSON Lines produced by Operator-only server functions (`tfai_op_*`, no product grant) through `TFAI_BACKUP_DB_URL` (superuser or BYPASSRLS, Operator environment; the runtime guard refuses to start with it present); restore loads into a freshly installed instance of the same schema (fingerprint) with `session_replication_role = replica` | `pg_dump`/`pg_restore` | This environment has pg_dump 16 against a PostgreSQL 17 server (version refusal); the product rule forbids built SQL in Python; JSON Lines are auditable and version-independent. History identity is tested (T11-03) |
| D6D-13 | The backup lock is taken in a separate session before the snapshot transaction starts, so the REPEATABLE READ snapshot is taken after every in-flight writer committed | take the lock inside the snapshot transaction | A snapshot is fixed at the first statement; taking the lock in the same transaction would snapshot before the wait ended |
| D6D-14 | Instance mode `RESTORED_QUARANTINE` replaces the unused `QUARANTINED`; per-company quarantine decides the freeze, not-actionable reasons and Skill run/result checks, so a released company works while the instance waits for the others | instance-wide freeze until all released | T11-10 requires CO-A to work after its release while CO-B stays frozen |
| D6D-15 | The quarantine allowlist lives in the call contract (`tfai_tool.quarantine_allowed`): uploads and source transitions/downloads, statement and snapshot import, readback evaluation, exception raise/resolve, ledger designation only if none exists, task view, disposition, release, full export; company-less writers are frozen in a restored instance | per-tool checks | §4.11 is an allowlist ("everything else is E-QUAR-FROZEN"); database triggers repeat the financially critical part |
| D6D-16 | Release step (1) covers proposals pending verification plus proposals whose readback on the release snapshot exists (they may have been verified by that import); a readback that is UNSUPPORTED, or any check on a snapshot whose entry identity is incomplete, is unevaluable; step (2) is evaluable only with a memo column and complete entry identity | evaluate only proposals still pending at release | Snapshot import is allowed in quarantine and verifies proposals before the release runs; T11-11 expects the readback of P2 in the release record |
| D6D-17 | The validity cascade no longer invalidates on `POSSIBLE_UNRECORDED_POSTING`, which only the release raises; the release itself invalidates every actionable approval as `RESTORE_RELEASE` after the flags (D4-R order) | invalidate twice (EXCEPTION_RAISED then nothing) | T11-11 requires P1's confirmation to be superseded `RESTORE_RELEASE`; the open HIGH flag still blocks re-approval (`E-EXC-OPEN`) |
| D6D-18 | Startup blob integrity (`tfai.E007`) runs in the runtime guard and `tfai_integrity_check`; `TFAI_STARTUP_BLOB_CHECK=0` skips it only in the test harness, whose main database registers blobs as the MCP Worker's store holds them | always on | Production default is on; B-19 tests run it on isolated instances whose blobs are on the host |
| D6D-19 | Full export is the tool result (H-1): JSON Lines per company table through row security, company, members, README, SHA256SUMS including blob hashes; blob bytes are fetched by storage key through `source_download`; tables with a column the runtime cannot read are left out and listed | streamed ZIP from the web tier | H-1 has no web tier for this; the result carries everything needed to assemble the ZIP outside the product, and nothing is stored |
| D6D-20 | Export secret scan = a random server-side sentinel (`tfai_secret_sentinel`, no product grant) plus password-hash and private-key patterns | patterns only | A sentinel detects any path that would carry server secret material into business rows |
| D6D-21 | Custody `INCOMPLETE` uses the `RAISE_EXCEPTION` authority (any member, pending allowed); `COMPLETE` additionally `MANAGE_SETTINGS` (Owner) and an evidence source | a new action | FC-10.08 roles; RLS repeats the Owner rule |

## 3. Deviations from the FSD 0.3 text (to correct or confirm at review)

| FSD place | FSD text | As built |
|---|---|---|
| §3.2 `delivery_comparison` | no mismatch list | `mismatch_fields` JSON array (CHECK: non-empty exactly for MISMATCH) |
| §3.2 `task_run` | — | `checkpoint_version`, `revalidation` JSON |
| §3.2 `settings_change_request` | status, decided_by, decided_at | also `proposed_at`, `applied_ref` (reference to the real setting) |
| §3.2 `company_quarantine` | — | also `backup_created_at` (for the period bound of FC-10.05) |
| §3.2 (new) | — | `tfai_release_check`, `tfai_offboarding`, `tfai_secret_sentinel`; `tfai_instance.backup_id`, `restored_at` |
| §5 | no row for switch | `task_switch_provider` = Owner (`ACTIVATE_SKILL`), D6D-06 |
| FC-10.01 | `pg_dump` | JSON Lines through Operator functions, D6D-12 |
| FC-10.06 | streamed ZIP | export in the tool result with blob references, D6D-19 |

## 4. Defects found and fixed during this build

| Defect | Fix |
|---|---|
| Two assertions depended on row order and failed intermittently in the full suite (task items are kept in id order; one audit query had no ORDER BY) | both made order-independent (B-17 commit) |
| The harness test used T01-28 as its example of an undeclared Test ID; declaring T01-28 broke it | the test picks any TEST 0.3 row still undeclared (B-18 commit) |
| Membership-action check compared the audit time with `now()`; Django's `Now()` default is the statement time | compared with `at >= now()` |
| PL/pgSQL does not short-circuit record fields: the freeze guard read `NEW.status` on confirmations | guard split into table-specific branches |
| Backup/restore first used f-string COPY statements, refused by the static SQL rule | server-side Operator functions with `%I`, literal SQL in Python |

## 5. Verification performed

- Full suite on the final commit: see the evidence run in `evidence/runs/` referenced by the review request (all tests, FULL scope).
- Mutation checks (temporary, reverted): repeat-delivery rule (T04-21 red); no backup lock (T11-08/13 red); release ignoring unevaluable checks (T11-09/15/16/17 red).
- Three consecutive runs of the B-15/B-16/B-17 modules after the order fixes.
- B-19 runs on isolated synthetic instances installed by `ops/install_local.sh` on the disposable test cluster (`tests/b19_world.py`): source, restored target and a blank target.

## 6. Limitations and open items

- The MCP Worker (R2 blob store, OAuth, ZIP assembly) is excluded from DEV-06D; tests stand in for it (`tests/mcp.py`, `tests/b19_world.py`).
- 390 px rendering (T10-01) belongs to the AI host under H-1 and stays PARTIAL.
- Backup encryption is to an Operator age recipient; key custody, retention and off-site copies are Operator procedures, not product functions.
- Restore requires the same release (schema fingerprint); migrating a backup across releases is not supported.
- Startup blob check hashes every blob at start; acceptable at MVP scale.
- B-21 (consolidated review), B-22 and B-23 are not started.
