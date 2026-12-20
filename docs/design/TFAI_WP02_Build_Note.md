# WP-02 build note: on-demand intake from the Owner's Google Drive

| Field | Value |
|---|---|
| Packet | WP-02 (release R1a): INT-016, INT-018, SRC-007, SRC-009, YIN-006, OPS-001. FSD 1.0 FU-1, FU-2, FU-25 (3); Annex B §§2-3; OD-046 (intake on request only) |
| Authority | TFAI-DEC-R1A-002 (Owner, 2026-12-18 13:14 UTC; same terms as D-13: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1a/WP-02_Plan.md` (project files): increments A (K3), B (K2 Worker), C (K4 Apps Script), D (Owner-run QA on a synthetic Drive tree) |
| Branch | `r1a/wp-02-intake` from `main` `392d68b`; draft PR #59 |
| Status | Implemented and builder-tested for increments A to C. Not independently verified. Increment D (QA on real Drive) not executed |

## 1. What was built

### 1A. Increment A: K3 (`850e12b`)

Migration sources 0008 (schema head 10, reversible), `sources/sql/wp02_intake.sql`:

- Agent bindings to companies on the R0 Drive roots (`tfai_drive_root`, its disjoint-root and version rules); root requests that the user makes (`drive_root_request`) and the agent checks live and registers through the R0 root registration.
- Intake requests (coalesced per company and scope; INBOX, INSTALLATION_UNASSIGNED, YEARLY:YYYY) and per-file items with a state machine; receipts, reports, native export receipts, native sources, derived exports.
- Seven signed agent tools on the WP-09a channel (`tfai_bk.agent_intake`): `agent_roots`, `agent_run_requests`, `agent_intake_progress`, `agent_source_register` (the R0 H-2 predicates, `verifier_kind = APPS_SCRIPT`, refuses a native MIME type with `E-NATIVE-PATH`), `agent_native_export_record`, `agent_native_source_register`, `agent_report_exception`; the signed wake-up body (`tfai_bk.intake_wake`, `TFAI-WAKE-1`).
- User tools `intake_request`, `intake_status`, `intake_cancel`, `agent_bind`, `agent_unbind`, `drive_root_request`.
- A new compliance path `AGENT_INTAKE` for the agent's custody writes (§2 D-1).
- Evidence class `NATIVE_EXPORT` (FU-25 (3)); the reset executor clears the new company tables; lock-order inventory and scope guard updated.

### 1B. Increment B: K2 Worker (`b427cd9`)

- The agent route `/agent/v1/` serves the seven intake tools on the backup login, the body passed unparsed as for the backup tools.
- FU-2 step 1: after `intake_request`, or an `intake_status` that finds the open request due, the Worker asks K3 for the wake-up body and POSTs it to the agent's registered Apps Script web app after the response (`ctx.waitUntil`); SENT or FAILED goes back to K3. Only `https://script.google.com/macros/s/<id>/exec` is fetched, no redirect is followed, the body has no file data.
- Inbox view `/app/c/<id>/inbox` with the buttons *Process Inbox*, *Cancel* and *Bind* (buttons and hidden fields only). The web channel's tool list gains `intake_status`, `intake_request`, `intake_cancel`, `agent_bind`.
- Egress allowlist and scope guard: host `script.google.com`, routes, reviewed surfaces.

### 1C. Increment C: K4 Apps Script intake module (this commit)

- `agent/k4/intake.js`, a second file of the K4 backup project (shares its helpers and Script Properties). Entry points: `doPost` (wake-up), `tfaiIntakeRun` (the one-off trigger), `tfaiIntakeProcessNow` and `tfaiIntakeLastRun` (editor), `tfaiIntakeSetup` (registers the web-app URL). The design is in the file header; in short:
  - wake-up: exact keys, agent id, time within 300 s, HMAC compared in constant time, a single-use nonce kept 900 s (at most 150) in a Script Property under the user lock; one one-off trigger 60 s later unless one is pending;
  - run: script lock or BUSY plus a follow-up (at most 20 in a row); up to three rounds of `agent_run_requests` (end-of-run recheck); root requests one at a time, with `agent_roots` read again after each (K3 refuses a report against a stale inventory, `E-ROOT-INVENTORY-STALE`);
  - per request: the Inbox root's direct children (Advanced Drive `Files.list`, oldest first), reported in batches of 100; per file an estimate from its size against the 270 s budget, PARTIAL and a follow-up when it does not fit;
  - H-2 steps 1 to 5: M1 with the parent chain; the copy found by `appProperties` `tfai_src`/`tfai_rev` (oldest; `COPY_DUPLICATES` reported) or a server-side copy; both streams read and hashed (SHA-256 and MD5); M2; `agent_source_register`;
  - native N1 to N6 for Docs and Sheets (Doc: PDF and DOCX; Sheet: XLSX): N2 asks K3 for the receipts of (file, version); a matching artifact without a receipt is reported `EXPORT_UNANCHORED` and not used; N3 exports through the Drive v3 export endpoint with the script's OAuth token, writes into the Processed root and records the receipt; N4 metadata again; N5 artifacts re-read and hashed; N6 `agent_native_source_register`;
  - INSTALLATION_UNASSIGNED: files directly in a common parent of the company's Inbox root, outside the root inventory, reported `UNASSIGNED` (SRC-009); none is registered;
  - a lost K2 response (fetch throws) ends the run with `E-K4-K2-RESPONSE`; K3 ending the request (`E-ROOT-NOT-CURRENT`, `E-INTAKE-CLOSED`, `E-INTAKE-REQUEST`) closes its handling quietly;
  - the run record in `TFAI_IN_LAST` and the log: counts and codes only, no file names.
- K3: `agent_native_export_record` without `artifact` is the N2 lookup. It returns `{outcome: RECEIPTS, receipts: [{kind, artifact_file_id, size, sha256, md5}]}` ordered by kind, optionally filtered by kind, after the same native checks (`E-VERIFY-CHAIN` outside the Inbox root, `E-VERIFY-TYPE` for a type other than Doc or Sheet).
- `agent/k4/appsscript.json`: the `webapp` section (execute as the deploying user, anonymous access); scopes unchanged.
- Scope guard registry: the scheduled job `agent-trigger:k4/intake.js:tfaiIntakeRun` (effect RECORD), the agent surface of `intake.js`, the host note of `www.googleapis.com` extended to the K4 export.
- Runbook `docs/runbook/TFAI_K4_Intake_Setup.md` (setup and the increment D test).
- Tests: `worker/test/k4_intake.test.mjs` (11 Node tests against a Drive fake and the real K3 tools of an isolated synthetic instance) through `tests/test_wp02_k4.py`, which also checks K3 after the run and the script statically. The Drive fake (`worker/test/k4_stubs.mjs`) gained listing, copy, create, export, `appProperties`, native files, edits and fault hooks.

## 2. Readings and builder decisions (stated for the reviewer)

| # | Decision | Why |
|---|---|---|
| D-1 | New compliance path `AGENT_INTAKE`; K3 refuses an agent custody write until the Owner decides it (`E-COMPLIANCE-UNDECIDED`), except for a recovery-drill company in a SYNTHETIC instance (the existing §11.1 exception) | The agent reads originals and writes copies with the Owner's Google account through Apps Script: a Google access path of its own under H-2 §11.2. The Owner decides it before real data, with the other paths; for QA a synthetic compliance record names it |
| D-2 | An edited Inbox file whose earlier revision is registered is rejected (`E-INBOX-FILE-CHANGED`), with an `INBOX_FILE_CHANGED` exception and a REJECTED receipt; no new source | Annex B treats the Inbox original as immutable evidence; a silent new version would hide a change to a registered source |
| D-3 | The web-app URL is self-reported by K4 (`tfaiIntakeSetup`) and must match `https://script.google.com/macros/s/<id>/exec`; there is no PWA field for it or for root folders (roots are named with `drive_root_request` in the AI chat) | No free-text field in the PWA for identifiers; K3 checks the form |
| D-4 | Binding takes the company row `FOR SHARE`; the wake-up runs after the response (`waitUntil`); an HTTP 302 from Apps Script counts as SENT | Apps Script answers a web-app POST with a redirect to the content; following it is not needed |
| D-5 | N2 is a lookup mode of `agent_native_export_record` (no `artifact`) rather than a new tool | Keeps the agent tool list of the plan (seven tools) and the same checks |
| D-6 | Export of DOCX and XLSX through `GET https://www.googleapis.com/drive/v3/files/<id>/export` with `ScriptApp.getOAuthToken()`; a new agent host `www.googleapis.com` in the scope guard. The export limit of 10 MB is taken from the Drive documentation [TO VERIFY in V-18]; a larger export is refused by Drive and reported | The Advanced Drive service returns no export bytes; the REST endpoint is the documented export |
| D-7 | Web app access is anonymous; the HMAC under the agent key, the time window and the single-use nonce are the check; the body carries no instruction | Apps Script web apps called by a server cannot use the Owner's Google session; a forged or replayed wake-up can at most cause a run that finds no request |
| D-8 | The release digest of `intake.js` is a Script Property (`TFAI_IN_RELEASE_DIGEST`), required before any call | The receipts bind to the released code; Apps Script cannot hash its own source |
| D-9 | *Process now* is the editor function `tfaiIntakeProcessNow`, not a spreadsheet menu (plan deviation) | A standalone script project has no container UI for a menu; OPS-001 labels it EXCEPTIONAL |
| D-10 | YEARLY:YYYY requests are processed like INBOX in R1a | The yearly folders are R1b (WP-04); the request scope already exists |
| D-11 | No periodic scan | FSD: periodic scanning is OFF by default and not in R1a; OD-046 |
| D-12 | K4 pre-rejects files over 20 MiB and types outside the K3 list (`tfai_intake_media_ok`, mirrored and checked equal by a test) without copying them; K3 records the rejection | Avoids copying a file K3 will refuse; K3 still decides |
| D-13 | A rejected revision is sent again once in each new request and rejected again (`ALREADY_REJECTED`); a registered one is skipped | K3 keeps the decision; K4 keeps no state of its own about files |
| D-14 | For an edited file, the copy is made before K3 rejects the change; it is never deleted | K4 never deletes; the copy is evidence of what was read |
| D-15 | The agent path meets the data-class gate of H-2 §11 like the runtime path: in a `SYNTHETIC` instance an ordinary company's source is refused at its verification (`E-DATA-CLASS`), after every other check (test `test_before_real_data_admission_the_agent_registers_nothing_in_an_ordinary_company`). Increment D on the SYNTHETIC QA instance therefore proves the real-Drive steps up to that last refusal; registration is proven by the local tests against a real K3 | The admission rule stands; a QA-only exception would weaken it |
| D-16 | Defect found in the Owner-run QA (run `20261218T214016Z`, commit `9db2c74`): run from the editor, `ScriptApp.getService().getUrl()` answers the editor's test URL (`.../dev`), not the deployment's `.../exec`, so `tfaiIntakeSetup` registered no web app (`"web_app":"NOT_DEPLOYED"` after deploying; confirmed in the QA project with a one-line probe). Fix (this commit): `tfaiIntakeSetup` registers the Script Property `TFAI_IN_WEBAPP_URL` (the URL copied from the deployment dialog; anything but an `/exec` URL is refused `E-K4-SETUP`), and uses the service URL only when it is itself an `/exec` URL; without either it reports `NEEDS_TFAI_IN_WEBAPP_URL`. Runbook §3 step 2 and the `qa_run.sh` prompt name the property | K3 accepts only an `/exec` URL; an Owner-supplied property is the documented way to give it, nothing is guessed from the `/dev` URL |
| D-17 | Defect found in the same QA run, in the QA check, not the product: a K3 rejection records a `REJECTED` source with its reason (FU-2 steps 1 and 3, `tfai_intake_reject`), so the rejected ZIP is one source row; check `no_source_registered` counted it and failed. Fix (this commit): `qa_seed.py intake-state` reports sources by integrity state and evidence class plus `rejected_sources` by reason; checks `no_live_source` (no source in any state but `REJECTED`, none for company B) and `zip_source_rejected_type` (exactly one rejected source, `E-VERIFY-TYPE`) replace it (17 checks) | The rejection record is designed evidence; the check must not treat it as a registration |

## 3. Requirement to test map

| Requirement | Tests |
|---|---|
| SRC-007 | `tests/test_wp02_intake.py`: `test_the_user_binds_the_agent_and_names_roots_that_the_agent_registers_with_the_r0_rules`, `test_another_company_and_an_unbound_company_are_refused_with_e_agent_company`, `test_agent_registration_needs_the_owners_agent_intake_compliance_decision`, `test_the_intake_tables_are_isolated_and_the_agent_login_reaches_only_the_signed_entries`; `tests/test_wp02_k4.py` (both tests: roots registered or refused live, Process Inbox; the agent surface) |
| SRC-009 | `tests/test_wp02_intake.py::test_a_common_parent_is_listed_never_registered_and_its_files_are_reported_unassigned`; `k4_intake.test.mjs` "the common parent: its loose files are reported UNASSIGNED, never registered" |
| INT-016 | `tests/test_wp02_intake.py`: `test_a_request_is_coalesced_run_and_registers_inbox_files_with_receipts_and_nothing_further`, `test_duplicates_changed_files_and_receipt_conflicts_are_targeted_items_never_silent`, `test_a_root_changed_during_a_run_fails_the_item_and_the_request`, `test_the_wake_up_is_signed_sent_at_most_every_five_minutes_and_three_times_then_process_now`, `test_revoking_the_agent_revokes_every_binding_and_fails_open_requests`; `tests/test_wp02_worker.py::test_worker_intake_tools_wake_up_and_inbox_view`; `k4_intake.test.mjs` (wake-up, Process Inbox, second request, interruption and lost answers, PARTIAL and follow-up, end-of-run recheck and BUSY) |
| INT-018 | `tests/test_wp02_intake.py`: `test_file_checks_are_k3s_the_caller_names_no_evidence_class_and_google_files_take_the_native_path`, `test_a_google_doc_version_is_registered_from_its_receipted_exports_as_native_export` (with the N2 lookup); `k4_intake.test.mjs` (native export, interrupted export, planted artifact, change between N1 and N4) |
| YIN-006 | `tests/test_wp02_intake.py::test_a_request_is_coalesced_run_and_registers_inbox_files_with_receipts_and_nothing_further` (INCREMENTAL, steps not delivered marked `INCOMPLETE_CAPABILITY_NOT_DELIVERED`); `tests/test_wp02_worker.py::test_worker_intake_tools_wake_up_and_inbox_view` |
| OPS-001 | `tests/test_wp02_worker.py`: both tests (Inbox view, the web channel's tools); runbook `TFAI_K4_Intake_Setup.md` (*Process now* as EXCEPTIONAL) |

`docs/design/TFAI_RTM_R1_Trace.csv` is regenerated by `tools/id_consistency.py --write` (PASS).

## 4. Builder test results

Local PostgreSQL 17 and Node, synthetic data only. Builder evidence, not independent.

| Run | Commit | Result |
|---|---|---|
| Full local suite, increment A | `850e12b` | 1032 passed, 2 skipped (docker unavailable) |
| Full local suite, increment B | `b427cd9` | 1034 passed, 2 skipped (docker unavailable) |
| Full local suite, increment C | this commit | see §4.1 |

### 4.1 Increment C

- `tests/test_wp02_intake.py`: 13 passed (with D-15). `tests/test_wp02_k4.py`: 2 passed (11 Node tests in the first). `tests/test_wp00_scope_guard.py`: 56 passed (its job list now names the intake trigger). `tools/id_consistency.py`: PASS.
- Full local suite: recorded in the PR body with the commit it ran on.

### 4.2 D-16 and D-17 fixes

- `tests/test_wp02_k4.py` (the Node setup test now covers the editor's `/dev` URL, a refused `TFAI_IN_WEBAPP_URL`, the copied `/exec` URL and an `/exec` service URL), `tests/test_wp00_scope_guard.py`, `tests/test_wp01_qa_script.py`, `tests/test_wp02_intake.py`, `tests/test_wp01_profiles.py`, `tests/test_wp01_no_self_delete.py`: 90 passed. The two new checks were evaluated on synthetic state files (the run's outcome true; a live source or a missing rejection false). `tools/id_consistency.py`: PASS.

## 5. Not executed, and open items

- **Increment D** (Owner-run QA on the QA Worker and a synthetic Drive tree). The Owner chose on 2026-12-18 to test up to K3's last step with no extra product code (expected result D-15: every good file ends `E-DATA-CLASS`). Tooling: `bash release/qa/qa_run.sh <commit> --intake` (phase 9 INTAKE; `docs/runbook/TFAI_K4_Intake_Setup.md` §4): synthetic QA compliance record naming `AGENT_INTAKE` (D-1), one intake agent bound to two synthetic companies, roots and three requests made as the Owner through `tfai_api_call`, each wake-up sent as the Worker does (`tfai_bk.intake_wake` on the `tfai_backup` login), checks from counts and codes only, agent revoked at the end. Builder dry run on the local QA simulation cluster: phases 1 to 8 PASS, phase 9 plumbing up to the wake-up (the container cannot reach Google).
  - **Owner-run QA, run `20261218T214016Z` at `9db2c74`** (builder evidence relayed from the Owner's terminal; not independent verification): UPGRADE_MIGRATION, INTERRUPTION_RECOVERY, BACKUP_MATERIALIZATION, RESTORE_VERIFICATION, QA_DEPLOYMENT PASS; INTAKE_REAL_DRIVE **FAIL** on one check, `no_source_registered` (D-17, a check defect); the other 15 checks true. On real Drive: each of the three wake-ups `SENT` (HTTP 302) and answered by the deployed web app; request 1 (Inbox, company A) `DONE` with 5 files seen: PDF and CSV ended `E-DATA-CLASS` at READ, the Google Doc and Sheet exported (PDF, DOCX, XLSX receipts) then ended `E-DATA-CLASS`, the ZIP rejected `E-VERIFY-TYPE` with its `REJECTED` source; request 2 the same end with the exports reused and the rejection recorded once; request 3 (`INSTALLATION_UNASSIGNED`) `DONE`, 1 `UNASSIGNED` report, no item; refusals only `E-DATA-CLASS` (8); company B untouched; agent revoked.
  - **Deviation in that run**: because of D-16, the web-app URL was registered by a QA-only editor function added to the QA Apps Script project (not release code; it called the release's own `inContext_`/`inCall_` with the `/exec` URL, i.e. what the D-16 fix does). `intake.js` and `backup.js` in the project were the release files at `9db2c74` (digest of `intake.js` matched). The fixes for D-16 and D-17 are builder-tested only; the intake phase has not been re-run at the fix commit (NOT_EXECUTED).
  - **Re-run (added on the WP-03 branch)**: the intake phase was re-run by the Owner on 2026-12-19, run `20261219T143748Z` at WP-03 commit `3eaea95` (whose tree contains this packet): the D-16 fix held (`tfaiIntakeSetup` with `TFAI_IN_WEBAPP_URL` reported `webapp_url_registered` true; no editor helper), the D-17 checks were true. Recorded in `docs/design/TFAI_WP03_Build_Note.md` §1G and D-45 and in `evidence/r1a/wp03/qa_run_owner_20261219T143748Z.log`. Builder evidence relayed from the Owner's terminal.
- **V-18** platform facts, read 2026-12-18: the Drive guide *Download and export files* (developers.google.com/workspace/drive/api/guides/manage-downloads) states "Exported content is limited to 10 MB" [FACT]; the Files resource states that `md5Checksum` and `headRevisionId` apply only to files with binary content and that `version` is monotonically increasing [FACT, read through a summarizing fetch; exact wording to be re-read]. Still open: the error Drive returns over the limit, `appProperties` search wording, byte stability of exports (the code does not rely on it).
- WP-03 (EML, extraction) is a separate branch and PR.

## 6. History scan and handoff

Before each handoff the complete reachable history of the branch is scanned for credentials, Drive and Neon identifiers, URLs of deployed services and private workspace metadata; the result is recorded in the PR body with the commit scanned.

## 7. Corrections for phase review TFAI-RR-R1A-PHASE-002 (WP-02 findings)

ChatGPT's phase review of WP-02 and WP-03 (posted on PR #60 on 2026-12-19, reviewed commit `6fbe79b`) found WP-02 CHANGES_REQUIRED. This section records the WP-02 corrections; the WP-03 build note §4 records the rest, including the Owner QA intake checks that follow D-19 (they live in the WP-03 version of `release/qa/qa_run.sh`). One review round: the Owner decides the disposition, there is no second review.

| Finding | Correction |
|---|---|
| R1A2-REV-001 (BLOCKING): `tfai_app` could execute the SECURITY DEFINER `*_do` helpers directly with any `p_company` and `p_user`, outside the verified call | D-18 below. Every privileged WP-02 helper that takes a company or a user starts with `tfai_call_guard(p_company, p_user)`: `tfai_intake_request_do`, `tfai_intake_cancel_do`, `tfai_agent_bind_do`, `tfai_agent_unbind_do`, `tfai_drive_root_request_do`, `tfai_intake_status_json` |
| R1A2-REV-008 (MAJOR): in a `SYNTHETIC` instance an ordinary company's native-export receipts and `REJECTED` source rows were kept before the data-class refusal | D-19 below: the data-class gate now runs before anything of the file is written |
| R1A2-REV-012 (MINOR, WP-02 part): no negative test for a request whose every item failed | `test_a_request_whose_every_item_failed_closes_failed_and_one_done_item_closes_it_done`; the K3 behaviour was already right (the QA defect was the check, WP-03 D-45); the test guards it |

| # | Decision | Reason |
|---|---|---|
| D-18 | **The verified call.** A new instance table `tfai_call_verified` (one row per transaction: user, connection, channel `APP` or `MCP` or none, transaction start; readable and writable by `tfai_svc` only; class `EPHEMERAL_CALL`, kept one hour) is written by the two definer steps of `tfai_api_call`: `tfai_api_authn` (now VOLATILE) on a verified credential, and `tfai_call_entry_take` with the channel of the entry it consumed. `tfai_call_guard(company, user)` (STABLE, definer) passes any caller that is not `tfai_app`; for `tfai_app` it requires the row of the current transaction, with the same start, and that the context user is its user, that the user named (if any) is that user, and that the company named (if any) is the context company (`tfai_ctx_company_id()`, which already requires an ACTIVE membership and excludes drill companies). Anything else is `E-CALL-CONTEXT`. `tfai_call_kind()` gives the channel to WP-03 (R1A2-REV-002) | A runtime `set_config` cannot forge the row (no privilege on the table); a row from another transaction never matches; Operator, migration and agent paths, which never run as `tfai_app`, are unchanged |
| D-19 | **Data-class matrix (builder decision).** For an ordinary company (not a recovery drill) in an instance whose data class is not `REAL`, `tfai_intake_gated(company)` is true and the agent path keeps only: the request (state, counts, last error), its items (opaque file id, revision, kind, step, state, error code; name empty), its reports (code and file id; name empty, detail `{}`) and the `AGENT_REFUSED` audit event (code and method only). It keeps no source (live or `REJECTED`), no intake receipt, no native-export receipt, no native source, no derived artifact and no file name: `tfai_agent_source_register`, `tfai_agent_native_export_record` and `tfai_agent_native_source_register` refuse `E-DATA-CLASS` right after the binding check, before any other check writes | The review asked for the policy to hold before any persistence, or an Owner-accepted exception; holding it is simpler and keeps no private identifier. The file id and revision stay on the item because the request's progress names what it could not read; they are opaque and the QA instance's Drive tree is synthetic |

Tests (all in `tests/test_wp02_intake.py`; red/green: run against the SQL of `5836881`, the first and third fail, the second passes on both):

- `test_the_privileged_intake_helpers_refuse_a_runtime_call_outside_its_verified_call` (REV-001): direct calls as `tfai_app` without a call, with a `set_config` context, and inside company A's verified call naming company B or another user, are each `E-CALL-CONTEXT` and change no row; the verified call still works; `tfai_app` has no privilege on `tfai_call_verified`. Old SQL: `DID NOT RAISE`.
- `test_before_real_data_admission_nothing_of_a_file_is_kept_for_an_ordinary_company` (REV-008): a valid PDF, an unsupported type, a native export and a native source in a `SYNTHETIC` instance are each `E-DATA-CLASS`; no source, intake receipt, native-export receipt or native source row; items and the report carry no name; the audit detail holds only code and method. Old SQL: a `REJECTED` source and a receipt remained.
- `test_a_request_whose_every_item_failed_closes_failed_and_one_done_item_closes_it_done` (REV-012).

Builder results at this commit: full local suite on the corrected SQL 1037 passed, 3 failed, 2 skipped; the three failures were registries that name every table and every deleting function (`test_b03_membership` globals, `test_wp01_no_self_delete` TECHNICAL, the trace file), updated here; the three files re-run: 36 passed.
