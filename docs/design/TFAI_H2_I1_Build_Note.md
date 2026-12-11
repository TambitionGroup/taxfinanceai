# H-2 implementation part I-1: custody data model and removal of the content store

| Field | Value |
|---|---|
| Work packet | DEV-06G, part I-1 (`governance/decisions/TFAI-DEC-MVP-DEV-06G.md`) |
| Design baseline | `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` revision 6 at `25f6473`, TFAI-MVP-REV-CHATGPT-021 APPROVE (design only) |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; not accepted |
| Data | Synthetic only. The Drive in the tests is synthetic (`tests/h2.py`) |

## 1. Scope

| Design section | Implemented in I-1 | Later part |
|---|---|---|
| §2.2 root registry | Table `tfai_drive_root` (versioned, Operator-only, no runtime grant); `tfai_op_root_register` (one advisory lock, both-direction overlap check against the live chains the CLI passes, stale-inventory refusal, version bump, audited); chain rule `tfai_chain_root_version` | I-2: the CLI that reads Drive live and calls it |
| §3 data model | `tfai_source_record` integrity columns; `tfai_source_batch`; `tfai_verification_receipt`, `tfai_custody_binding`, `tfai_custody_observation` (append-only); view `tfai_custody_state` (derived); freshness window `tfai_instance.custody_freshness_days` (default 7) | — |
| §4.1 steps 1–2 | Tools `source_batch_open` (idempotent), `source_candidate` (a claim: `PENDING`, no bytes, identity or text) | — |
| §4.2 commit | `tfai_op_source_verify_commit` (Operator only): idempotent on the receipt id; Owner actor checked before and again under the identity lock; candidate files, M1 = M2, trashed, single parent, no shared drive, type, byte count, provider checksums, original = copy, 20 MiB, chain rule and current root versions, text = bytes for text originals; otherwise `REJECTED` (terminal) with the reason. On success: receipt, binding 1 `ORIGINAL`, initial `AVAILABLE` observation, identity among verified sources, text, processing state, scan exceptions, S03R-05 check | I-2: the verifier that reads Drive (M1/media/M2) and builds the input; I-5: the data-class gate |
| §5 predicates | `tfai_source_p_bytes`, `tfai_source_p_recoverable` | I-2: wired into every consumer of §5's table |
| §10 backup | Database-only archive (`TFAI-BACKUP-2`) with a source inventory taken in the same snapshot; verify reconciles the table copies of records, receipts and bindings against it (REV-012 R03 under H-2); restore fence and uncertain-commit handling kept | I-4: independent backup attestation; I-2: restore sweep |
| §12 removal of R2 | Worker: `blobs.js`, `ticket.js`, `aws4fetch`, R2 bindings and secrets, the three Worker tools; retired tool names answer `E-TOOL-UNKNOWN` (H-07). Database: `tfai_source_blob` (dropped when empty, otherwise renamed `tfai_source_blob_quarantined` with no product access), `tfai_tool_source_register`, `tfai_tool_source_download`, `tfai_tool_source_upload_authorize`, `tfai_blob_store_check`, `tfai_op_blob_inventory`. Django: web upload and download, blob store, `tfai.E005`–`E007`, `operations/integrity.py`, `tfai_integrity_check`, backup blob members; Dockerfile and Compose blob volume. Runbook: R2 steps and the Workers Paid note | — |

Code: `sources/sql/h2_i1_custody.sql` (migration `sources/0005_h2_custody`), `sources/models.py`, `sources/services.py`, `sources/views.py`, `operations/backup.py`, `tenancy/runtime_guard.py`, `worker/src/tools.js`, `worker/wrangler.toml`, `worker/package.json`.

## 2. Builder interpretations (stated for the reviewer)

1. **Column name.** The design's source `sha256` is the existing column `blob_sha256` (NULL until verified, set once). Renaming it would have touched every module that reads it; the meaning is the design's.
2. **Legacy records.** Records that existed before H-2 (synthetic only, D-14) become `REJECTED` with reason `LEGACY_PRE_H2`: their bytes were never proven by the verifier, so nothing can use them. A non-empty old blob table is kept as quarantined history, never dropped (§12).
3. **Identity is assigned at verification**, among `VERIFIED` sources of the same company only (a candidate is a claim). One live source per Inbox file and per copy; a `REJECTED` candidate frees both, so the AI can propose a new copy (§4.2).
4. **Actor.** The commit requires an active account with an active `OWNER` membership of the company, as §4.2 says ("check actor (Owner)"). Consequence: a CPA-created client company in `OWNER_PENDING` can hold candidates but no verified source until its Owner exists. See §5, question 1.
5. **Commit context.** The commit runs without a request context: it writes audit events and exceptions for the explicit company and Owner and never sets tenant settings (static rule T01-26).
6. **Quarantine.** `source_batch_open` and `source_candidate` are allowed while a company is quarantined, as `source_register` was; the restore sweep (§6) needs sources to stay observable.
7. **Retired check.** FC-10.04's startup blob check (`tfai.E007`, test T11-07) has no object left to check. Its declaration is removed; custody is observed by the sweep (I-2), whose tests will carry the replacement assertions.

## 3. Tests

Tests were written before the implementation and run first against the pre-change commit `58dc729`, where all 29 fail (no root registry, no candidate tools): `evidence/h2/I1_failing_first_58dc729.log`, summary `1 failed, 28 errors`.

| File | What it shows |
|---|---|
| `tests/test_h2_i1_custody.py` (new, 29 cases) | R2 and blob store gone; candidate is a claim; candidate input; commit creates receipt, binding, observation; idempotence; 13 rejection reasons; original ≠ copy; chain rule (5 cases, including a claimed root beneath a foreign root and a foreign root beneath the claimed root); Owner-only commit and no runtime access to the Operator functions or the registry; identity at commit; PDF text masked or extraction failed; append-only history and ordered bindings; derived custody state; freshness window; root version change; superseded binding; registration overlap in both directions and stale inventory |
| `tests/h2.py` (new) | Synthetic Drive and verifier test double, also used by the isolated B-19 instances |
| Updated | `test_b04_sources`, `test_s02r_b04`, `test_b08_exceptions`, `test_s02r_b08`, `test_s02r_integrity`, `test_h1_sources`, `test_s03r_corrections` (S03R-05 now `E-VERIFY-TEXT`), `test_b19_backup`, `test_rev012_corrections`, `test_b20_export`, `test_b02_isolation`, `test_b03_membership`, `test_b11_inventory`, `test_w01_worker_db`, `test_install_cloud`, Worker Node tests, `tests/coverage_declarations.csv` |

Builder evidence: the FULL run recorded under `evidence/runs/` for the I-1 commit (see the PR comment).

## 4. TEST and RTM delta (to be folded into the next TEST/RTM derivation)

| Test ID | Change |
|---|---|
| T02-01, T02-02, T02-09, T02-11, T01-02.2, T01-02.3, T01-01, T02-08, T11-02 | Same assertion IDs, cases renamed to the verifier path; FC-02.03 download is retired, so T02-11 now asserts that no route serves an original |
| T02-05 | ZIP and binary are refused as candidates (`E-INPUT-MEDIA`) and Google-native files by the verifier (`E-VERIFY-TYPE`); the 20 MiB limit is checked on the verified byte count |
| T05-09 | The W-07 upload-authorization case is removed with the tool |
| T11-07 | Retired with FC-10.04's blob check (§12); replacement assertions come with the sweep (I-2) |

## 5. Open points for the Owner and the reviewer

1. **Verifier actor for CPA client companies.** Implemented as the design says: only the company's Owner commits a verification. Should the CPA member of a client company also be allowed to run the verifier (with the Drive that holds that client's originals)? This changes §4.2 and needs an Owner decision before I-2.
2. **H2R6-N01** (OAuth mode wording in §1 vs §4.2) is applied with the verifier in I-2; **H2R6-N02** with the export writer in I-3; **H2R6-N03** with admission in I-5.
