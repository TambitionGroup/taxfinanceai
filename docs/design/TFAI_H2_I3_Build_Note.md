# H-2 implementation part I-3: export to the Owner's Drive (§8) with H2R6-N02

| Field | Value |
|---|---|
| Work packet | DEV-06G, part I-3 (`governance/decisions/TFAI-DEC-MVP-DEV-06G.md` v1.1) |
| Design baseline | `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` revision 6 with Owner amendment A-1; REV-021 non-blocking advice H2R6-N02 |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04` against a synthetic Drive. Not run against Google Drive. Not independently reviewed; not accepted |
| Data | Synthetic only. The tests never reach Google (`tests/fake_drive.py`: `FakeDrive` and the writer's `drive.file` view `FakeWriter`) |

## 1. Scope

| Design section | Implemented in I-3 |
|---|---|
| §8.1 writer and EXPORTS root | `sources/drive.py` `DriveWriter`: its own installed-app OAuth client (`TFAI_DRIVE_WRITER_CLIENT_FILE`) and credential (`keyring` account `writer`, or `~/.tfai/drive_writer_token.json`), scope `drive.file` only; folder creation, multipart upload, access check. `tfai_drive_login --writer`. `tfai_export_root_init --company`: the writer creates `TFAI-Exports-<company>` at the top of My Drive, the read-only verifier registers it as `EXPORTS` (§2.2 checks; new trigger: an `EXPORTS` root's only parent is the My Drive root). Before every export the writer reads the `EXPORTS` root and the bound destination with its own credential; 404/403/revoked grant → `E-EXPORT-WRITER-ACCESS`, nothing written. A folder the writer did not create is therefore never written |
| §8.2 snapshot | Tool `export_open` (Owner, `FULL_EXPORT`): under the company row lock, in one transaction, the database package (`tfai_full_export_body`, secret scan) and the complete source inventory (integrity, custody state, active binding, expected SHA-256 and size, `referenced`) are frozen in `tfai_export` / `tfai_export_item`; the package is one more item (`PACKAGE`). Retries never change it. Tool `export_status` (any member) |
| §8.2 destination | `tfai_op_export_destination`: once per export, a folder directly under the company's current `EXPORTS` root (observed chain), immutable; a second folder → `E-EXPORT-DESTINATION-BOUND`; a folder of another export → `E-EXPORT-DESTINATION-DUPLICATE`; another company's root or a registered root → `E-EXPORT-DESTINATION` |
| §8.2 entries and readback | `tfai_op_export_entry`: each upload is a new generation (append-only; a file is one entry). `tfai_op_export_readback`: only the latest generation (`E-EXPORT-READBACK-STALE` otherwise); M1/media/M2 of exactly that file; its parent the bound destination, whose parent the current `EXPORTS` root (chain rule); bytes equal to the frozen expectation. Reasons `E-EXPORT-READBACK-FILE`, `-CHAIN`, `-BYTES` and the §4.2 file reasons. `tfai_export_write --export` (resumable) |
| §8.3 completion | `tfai_export_finalize --export --as <Owner>`: a fresh readback of every latest upload in this run, then `tfai_op_export_finalize`: Owner re-checked (`E-AUTH-EXPORT`); per item `READ_BACK` (current readback of this run), `NOT_EXPORTABLE` (with its state), else `MISSING`; result `INCOMPLETE`, `INVENTORY_REPORT_COMPLETE` (no `MISSING`) or `EVIDENCE_PACKAGE_COMPLETE` (also every referenced source and the package read back); completion manifest with SHA-256, append-only |
| §8.3 custody transfer | `custody_record` `COMPLETE` now needs `export_id` whose latest completion is `EVIDENCE_PACKAGE_COMPLETE` and still current (`E-EXPORT-INCOMPLETE`), checked by the tool and by a database trigger on `tfai_custody_event`; the §5 evidence gate still applies |

Code: `operations/sql/h2_i3_export.sql` (migration `operations/0004_h2_i3_export`), `sources/drive.py`, `sources/custody.py` (`export_root_init`, `export_write`, `export_finalize`), `sources/management/_custody_cli.py`, commands `tfai_export_root_init`, `tfai_export_write`, `tfai_export_finalize`, `tfai_drive_login --writer`. Runbook §4 and §8.1; README.

## 2. H2R6-N02 disposition

| Advice | Implementation |
|---|---|
| Current readback bound to the exact entry, destination id, upload generation, destination binding and current root version | `tfai_export_readback_current`: the item's latest readback, ok, of its latest generation, of that generation's file, in the bound destination, recorded under the company's current `EXPORTS` root version, later than the upload |
| Invalidated by a replacement upload or an observed destination/root change | A new generation, a later failed readback, or a new `EXPORTS` root version each ends it; finalization accepts only readbacks of its own run |
| Authorization re-validated at finalization and custody transfer | `tfai_export_actor` (active Owner) in finalize; custody transfer through the Owner-only tool path, and the package re-checked item by item at that moment |
| Test a move or replacement between readback and finalization | `test_a_copy_moved_between_readback_and_finalization_is_missing_until_written_again`, `test_a_replacement_upload_or_a_root_change_ends_the_current_readback` |

## 3. Builder interpretations (stated for the reviewer)

1. **`export_open` is an MCP tool of the Owner**, so authorization, quarantine labelling and the secret scan are the runtime's own. "One database snapshot" is implemented as one transaction under the company row lock (`FOR UPDATE`, which waits for and holds off every company tool writer) at READ COMMITTED; the inventory is one statement. The Operator verifier and sweep do not take the company row lock, so a custody observation committed between the package and the inventory statements is possible; the inventory, not the package, carries custody.
2. **The frozen package is stored** in `tfai_export.package`. The runtime cannot select that column, which also keeps `tfai_export` out of later full exports (the export includes only tables whose every column the runtime may select).
3. **"Referenced by a retained financial record"** = the source columns of every §5 consumer plus the lineage of every proposal (`tfai_referenced_sources`). The database package is always treated as referenced.
4. **Export steps are the Owner's.** Owner amendment A-1 extends only the verifier to a CPA; finalization requires an active Owner.
5. **Custody transfer** (`custody_record COMPLETE`) keeps the B-20 evidence source and adds the export; B-20 test T12-06 was adjusted (COMPLETE without a package is refused). Earlier `COMPLETE` events without an export (synthetic history only) are not rewritten.
6. **Interrupted upload.** A file uploaded but not recorded (failure between upload and entry) stays unbound in the destination; it is never counted and the product deletes nothing. The next run uploads a new generation.
7. **Limits.** Readback reads at most 20 MiB, so a database package larger than 20 MiB cannot be read back and the export stays `INCOMPLETE`. The completion manifest is kept in the database with its SHA-256; it is not uploaded.

## 4. Tests

Tests were written before the implementation and run first against `1ccac03`, where every case errors (no export functions): `evidence/h2/I3_failing_first_1ccac03.log`.

| File | What it shows |
|---|---|
| `tests/test_h2_i3_export.py` (new, 12 cases) | EXPORTS root created by the writer at the top of My Drive, second init refused, nested or overlapping root refused; a pre-existing root not created by the writer is never written; revoked writer grant writes nothing; `export_open` Owner only, frozen package and inventory, runtime cannot read the package or call Operator functions; happy path to `EVIDENCE_PACKAGE_COMPLETE`, Owner-only finalization, custody transfer with the export, database trigger, §5 gate still applied; report-complete vs package-complete; move between readback and finalization, then resumed; replacement upload, stale readback, earlier run's readbacks, new EXPORTS root version; same-hash file outside the bound destination; two simultaneous exports with an interrupted one resumed on its own binding; destination bound once, unique, own company's root; commands end to end and the writer's Google account check |
| Updated | `tests/fake_drive.py` (`FakeWriter`), `test_b20_export` (T12-06), `test_h2_i2_custody`, `test_b03_membership` (six tenant tables), `test_b11_inventory` (two tools, three commands) |

## 5. Not covered

- No run against Google Drive or OAuth; the multipart upload request format is not exercised by a test (the writer's HTTP layer shares `_classify` and the token handling with the reader).
- I-4 and I-5 remain open.
