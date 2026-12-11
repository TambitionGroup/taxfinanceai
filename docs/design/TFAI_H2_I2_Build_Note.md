# H-2 implementation part I-2: Owner-run verifier, sweep, recovery, root registration and consumer gates

| Field | Value |
|---|---|
| Work packet | DEV-06G, part I-2 (`governance/decisions/TFAI-DEC-MVP-DEV-06G.md` v1.1, including D-G1) |
| Design baseline | `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` revision 6 with Owner amendment A-1 (`0dd4b7f`) |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04` against a synthetic Drive. Not run against Google Drive. Not independently reviewed; not accepted |
| Data | Synthetic only. The tests never reach Google (`tests/fake_drive.py`, fake HTTP transport) |

## 1. Scope

| Design section | Implemented in I-2 | Later part |
|---|---|---|
| §2.2 root registry | `tfai_drive_root_register` command: reads the folder and the **live** chains of every current root from Drive (`tfai_op_root_list`), then `tfai_op_root_register` (I-1). INBOX and PROCESSED only; `EXPORTS` refused | I-3: `EXPORTS` by the export writer |
| §4.2 verifier | `sources/drive.py` (installed-app OAuth with PKCE, scope `drive.readonly` only, refresh token in `keyring` or an owner-only file; `files.get`, `about`, media download with a 20 MiB limit; HTTP errors classified `REAUTH`, `NOT_FOUND`, `FORBIDDEN`, `TRANSIENT`, `PROTOCOL`). `sources/custody.py` `verify_batch`: per `PENDING` candidate, M1 metadata and complete chain, media read into SHA-256/MD5, M2, for the Inbox original and the copy; strict UTF-8 text (BOM kept, no line-ending change), local PDF extraction in the isolated worker; receipt id generated before the media read; an uncertain commit retried once with the same receipt id. `NOT_FOUND`/`FORBIDDEN` → `E-VERIFY-UNREADABLE`; transient → candidate stays `PENDING`; `REAUTH` stops the run (`E-DRIVE-REAUTH`). `report_batch`: orphans only, no change. Commands `tfai_drive_login`, `tfai_source_verify` | I-5: admission/compliance check against the recorded decision (the account check here is `TFAI_DRIVE_ACCOUNT`) |
| §4.2 actor (A-1) | `tfai_verifier_actor(company, e-mail)`: an active account with an active `OWNER` **or `CPA`** membership of the company, else `E-AUTH-VERIFIER`; re-checked under the identity lock | — |
| §5 consumers | `tfai_require_bytes` / `tfai_require_recoverable`; gate triggers in the action's own transaction on statement, snapshot, manual record, delivery comparison, invoice delivery, delivery attestation, release disposition, task run response, workpaper citation (`P_BYTES`, `E-SOURCE-NOT-VERIFIED`); confirmation (APPROVE), posting attestation, reconciliation of a proposal, custody event (`P_RECOVERABLE` over the proposal's lineage, `E-EVIDENCE-NOT-RECOVERABLE`); `full_export` wrapper; `worklist` gains source verification and recoverability counts (H2R4-N02) | — |
| §6 sweep | `tfai_op_custody_worklist` (oldest confirmation first, `needs_bytes`), `tfai_op_sweep_start`, `tfai_op_custody_observe` (only the active binding; results `AVAILABLE`, `CHANGED`, `RELOCATED`, `DELETED`, `UNAVAILABLE`; one open HIGH `SOURCE_INTEGRITY` exception per source; `UNAVAILABLE` only after the window W since the last `AVAILABLE`), `tfai_op_sweep_finish` (counts, completeness); table `tfai_sweep_run` (append-only after finish). Command `tfai_source_sweep [--restore]` | — |
| §7 recovery | `tfai_op_source_recover_commit`: the local backup file and the placed copy must both have the proven SHA-256 (`E-RECOVER-HASH`; nothing changes); the copy becomes the next `RECOVERED` binding with an `AVAILABLE` observation. Command `tfai_source_recover` | — |
| §10 restore | `tfai_restore_sources`; `company_release` gate `E-RESTORE-SWEEP-REQUIRED` until a complete `RESTORE` sweep of the restored backup exists and every obligation source is byte-verified and recoverable | I-4: backup attestation |

Code: `sources/sql/h2_i2_custody.sql` (migration `sources/0006_h2_i2`), `sources/drive.py`, `sources/custody.py`, `sources/management/_custody_cli.py`, `sources/management/commands/tfai_drive_login.py`, `tfai_drive_root_register.py`, `tfai_source_verify.py`, `tfai_source_sweep.py`, `tfai_source_recover.py`. Runbook §4 and §8.1; README.

## 2. Builder interpretations and control changes (stated for the reviewer)

1. **Network client in a product app (B-11 rule changed).** `test_b11_inventory` forbade `urllib`/`http` imports in product apps. The approved design needs a Drive client; it is Operator-only. The rule now allows exactly `urllib.error`, `urllib.parse`, `urllib.request` in `sources/drive.py` and `http.server`, `urllib.parse` in `tfai_drive_login.py`, and adds a check that no module outside `sources/drive.py`, `sources/custody.py` and `sources/management/` imports `sources.drive` or `sources.custody`. No third-party HTTP library is added. **Reviewer attention requested** on whether this narrow exception is acceptable.
2. **Static inventory (T01-26) unchanged.** `OperatorDB` has one method per Operator function, each with a literal SQL statement, so no SQL text is passed between functions.
3. **Proposal gate fix found by the tests.** The first gate read `NEW.decision` in a function shared by three tables; PL/pgSQL failed on `tfai_proposal`. The gate now reads fields from `to_jsonb(NEW)`.
4. **A pending source in `statement_import`** is refused first by the tool's own state check (`E-STATE-TRANSITION`, no text yet) before the `P_BYTES` trigger; the trigger is defence in depth.
5. **`TFAI_DRIVE_ACCOUNT`** is the configured Google account until I-5 records the compliance decision (H2R6-N01 wording applied in `0dd4b7f`).
6. **Restore sweep in the B-19 world.** The restored target shares the source instance's synthetic Drive (one Owner, one Drive) and runs a `RESTORE` sweep per company before the release tests; one company (`NSW`) is left unswept to test the gate. The history comparison of `test_b19_backup` excludes observations of sweep runs started after the restore (they are new, appended rows) and asserts none predates the restore.

## 3. Tests

Tests were written before the I-2 modules and run first against `0dd4b7f`, where collection fails because `sources/custody.py` does not exist: `evidence/h2/I2_failing_first_0dd4b7f.log` (exit 4).

| File | What it shows |
|---|---|
| `tests/test_h2_i2_custody.py` (new, 20 functions, 27 cases) | Verifier: text/CSV/PDF with BOM and CRLF kept, receipt binds verifier version and release digest; rejections M1 ≠ M2, partial read, unreadable copy, forbidden original, trashed, copy in the Inbox root, under another company's root, outside the roots; Google-native and shortcut never downloaded; invalid UTF-8; missing provider checksum; 20 MiB boundary and limit + 1 (never downloaded); PDF parser failure; transient error leaves `PENDING`, `REAUTH` stops the run; uncertain commit retried with the same receipt; CPA verifies a client company, USER refused (A-1); batch report. Sweep: all five results, counts, one exception per source, transient skipped, `REAUTH` closes the run; new root version → `UNCONFIRMED` → `RELOCATED` → `AVAILABLE` after moving. Recovery: wrong backup file and wrong copy refused, binding 2 observed, later relocation. Registration: overlap both ways, shared drive, `EXPORTS`, non-folder. Consumers: pending source refused by statement import and manual record; approval, custody record and full export refused while unconfirmed; worklist counts. Drive client: error classification, one refresh, revoked grant, broader scope refused, PKCE URL, token never printed, owner-only token file, wrong Google account. Commands end to end on the synthetic Drive. Restore release gate |
| `tests/fake_drive.py` (new) | Synthetic Drive with the `DriveClient` interface and fault injection |
| Updated | `tests/h2.py` (synthetic Drive mirrored by every helper), `tests/b19_world.py`, `test_b19_backup`, `test_b03_membership` (`tfai_sweep_run` is a tenant table), `test_b11_inventory` (commands, §2 item 1), `test_h2_i1_custody`, `test_b04_sources`, `test_s02r_b08` (A-1: `E-AUTH-VERIFIER`; the pending-workspace CPA now verifies) |

Builder evidence: the FULL run recorded under `evidence/runs/` for the I-2 commit (see the PR comment).

## 4. Not covered

- No run against Google Drive or Google OAuth (no paid or live call is authorized; the Owner's integration step is runbook §7 row 3).
- `tfai_drive_login`'s loopback server is not exercised by a test (the URL, PKCE and token exchange are).
- I-3 to I-5 items remain open (export writer and H2R6-N02; H-01…H-07, e-mail validation, backup attestation; web approval app, admission, data-class gate and H2R6-N03).
