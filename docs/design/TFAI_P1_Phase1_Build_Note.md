# Build note: package P1 (TFAI-DEC-MVP-DEV-06H)

| Field | Value |
|---|---|
| Authority | `governance/decisions/TFAI-DEC-MVP-DEV-06H.md` (H-02, H-03, H-04) |
| Branch | `dev/sprint-04` (PR #10) |
| Status | Implemented, builder-tested; builder self-review under H-04 (not an independent review; not Accepted) |
| Data | Synthetic only in tests |

## 1. What changed

| Decision | Change | Files |
|---|---|---|
| H-02 platform neutrality | Compliance path `CLAUDE_DRIVE_CONNECTOR` renamed `AI_DRIVE_CONNECTOR` (Claude or ChatGPT); new path `OPERATOR_COPY`. `tfai_compliance_paths()` returns 7 paths; admission requires the decision's key set to equal it | `operations/sql/p1_phase1.sql`, `operations/management/commands/tfai_compliance_reopen.py` |
| H-02 | Data-class gate: in a `REAL` instance a new candidate needs `AI_DRIVE_CONNECTOR` `PERMITTED` unless `OPERATOR_COPY` is `PERMITTED` (shared compliance lock taken first) | `operations/sql/p1_phase1.sql` (`tfai_gate_data_class`) |
| H-02 | Operator copy: `tfai_processed_root_init` (writer `drive.file` creates `TFAI-Processed-<company>` at the top of My Drive, verifier registers it as `PROCESSED`, in one transaction under the registry lock; `tfai_op_processed_root_prepare` refuses `E-PROCESSED-ROOT-EXISTS` and requires the bound `OPERATOR_COPY` operation) and `tfai_drive_copy` (verifier reads M1, bytes, M2; checks INBOX chain, not under PROCESSED, untrashed, one parent, My Drive, supported type, complete read, M1 = M2; writer uploads the same bytes; verifier reads the copy back and compares SHA-256 and chain). The candidate and verifier are unchanged | `sources/custody.py`, `sources/management/commands/tfai_processed_root_init.py`, `sources/management/commands/tfai_drive_copy.py` |
| H-02 | Neutral wording: Worker consent error, runbook §6 (Claude and ChatGPT connection), §8.1, §8.3, compliance input | `worker/src/app.js`, `docs/runbook/TFAI_Runbook.md`, `docs/design/TFAI_H2_Compliance_Decision_Input.md` |
| H-03 phase-1 waiver | Table `tfai_phase1_waiver` (one row per database, immutable, Operator only, no RLS: instance-level); `tfai_op_phase1_waive` (Owner, `SYNTHETIC` only, once, decision ref DEV-06H, reason, typed phrase `WAIVE RECOVERY DRILL <instance uid>`, audit `PHASE1_WAIVER_RECORDED`); `tfai_admission` drill and attestation columns nullable with CHECK `drill_or_waiver`; `tfai_op_admit` skips the drill and attestation checks only when the recorded waiver of this instance is named in the payload, and is stale when a recorded waiver is not named | `operations/sql/p1_phase1.sql`, `operations/migrations/0010_p1_phase1.py`, `operations/admission.py`, `operations/management/commands/tfai_phase1_waiver.py`, `operations/management/commands/tfai_real_data_admit.py` |

Unchanged: the deployment, compliance and review checks of the admission, the typed admission phrase and review-list SHA-256, the drill path when no waiver exists, RLS, audit.

## 2. Tests (builder-executed)

| Case | Test |
|---|---|
| Waiver: phrase, Owner only, input, once, immutable, audited; admission without drill only when the waiver is named; stale otherwise; UNRESOLVED compliance still refused; CHECK constraint; no waiver after admission | `tests/test_h2_i5_admission.py::test_the_phase1_waiver_replaces_the_drill_only_when_typed_once_by_the_owner_and_named` |
| Connector reopen with `OPERATOR_COPY` `NOT_USED` refuses candidates; with `OPERATOR_COPY` `PERMITTED` and the connector `NOT_USED` candidates are accepted | `tests/test_h2_i5_admission.py::test_a_reopened_path_refuses_at_the_start_and_in_the_commit` |
| PROCESSED root created by the writer at the top of My Drive, registered; second init refused before Google access | `tests/test_p1_operator_copy.py::test_the_writer_creates_and_the_verifier_registers_the_processed_root` |
| Operator copy → `source_candidate` → `verify_batch` VERIFIED | `tests/test_p1_operator_copy.py::test_an_operator_copy_becomes_a_verified_source_through_the_unchanged_candidate_and_verifier` |
| Refusals: outside INBOX, under PROCESSED, unsupported type, trashed, changed while read (nothing written), no PROCESSED root, writer grant revoked | `tests/test_p1_operator_copy.py::test_the_operator_copy_refuses_what_is_not_a_stable_inbox_file` |
| `OPERATOR_COPY` not `PERMITTED`: CLI and database refuse before Google access | `tests/test_p1_operator_copy.py::test_the_operator_copy_path_must_be_permitted` |
| Commands, account check | `tests/test_p1_operator_copy.py::test_the_operator_copy_commands` |
| Inventory and security catalog | `tests/test_b11_inventory.py`, `tests/test_b03_membership.py::test_clean_install_security_catalog` |

Failing-first: `evidence/p1/P1_failing_first.log` (tests run at `9c2f2fe` without the P1 implementation; and SR-01 below).

## 3. Self-review findings (H-04)

| ID | Severity | Finding | Disposition |
|---|---|---|---|
| SR-01 | Blocking | `tfai_op_admit`: with a recorded waiver and a payload without `phase1_waiver_id`, `v_waived` was NULL (three-valued logic), which skipped both the stale-waiver check and the drill check; only the CHECK constraint stopped the insert | Fixed: `coalesce(..., false)`; covered by the waiver test |
| SR-02 | Note | A database restored into a new instance (new `instance_uid`) that already holds a waiver of the old instance cannot be admitted (the waiver is unique and not this instance's). Phase 1 has no such restore | Known issue for the next version |
| SR-03 | Note | The gate cannot see whether an assistant uses its own Drive connector while `AI_DRIVE_CONNECTOR` is `NOT_USED`; this is the Owner's configuration duty (runbook §6, §8.3) | Accepted (documented) |
| SR-04 | Note | ChatGPT plan limits on write tools of custom MCP servers are OpenAI's; to be confirmed in the Owner's connection test | Open (Owner step 3) |
