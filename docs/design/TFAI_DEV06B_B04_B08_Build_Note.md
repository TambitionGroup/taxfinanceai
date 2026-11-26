# TFAI DEV-06B build note — B-04 sources/core and B-08 exceptions (builder)

| Field | Value |
|---|---|
| Author | Claude (designer and builder). Not independently reviewed. |
| Date | 2026-11-26 (America/Toronto) |
| Authority | TFAI-DEC-MVP-DEV-06B (`governance/decisions/TFAI-DEC-MVP-DEV-06B.md`): B-04 and B-08 only. B-05 onward not authorized. |
| Base | `main` = `bc3e022` (PR #7 merge); branch `dev/sprint-02` |
| Design baseline | FSD MVP 0.3 Candidate §3.1, §3.2 (source_blob, source_record, exception), §4.4, §4.8, §9.1, FC-02.01–02.03, 02.05, FC-09.01–09.04 |
| Status vocabulary | Implemented and builder-tested on this branch. Not Accepted; the FSD `St` column is left as approved (PROPOSED) until independent review. |

## 1. What was built

| Area | Module | FSD | Database enforcement |
|---|---|---|---|
| Money in integer minor units, currency reference table, canonical JSON/SHA-256 | `core` | §3.1, DD-01 | `tfai_currency` R-GLOBAL, runtime `SELECT` only |
| Upload, identity UNIQUE / EXACT_DUPLICATE / CHANGED per company, blob store outside web roots | `sources` | FC-02.01 | composite PK `(company_id, sha256)`; composite FKs `(company_id, blob_sha256)` and `(company_id, related_source_id)`; RLS R-T; blob `SELECT, INSERT` only; blob UPDATE/DELETE and record DELETE refused by trigger even for the table owner |
| Extraction: CSV/plain text (UTF-8, printable ratio ≥ 0.95); searchable PDF via pypdf; ZIP/binary/encrypted/oversized/no-text → `EXTRACTION_FAILED` + `UNSUPPORTED_FORMAT` | `sources.extract` | FC-02.01 | derived text stored as its own blob; `extracted_text_sha256` on the record |
| Untrusted-content scan (`UNTRUSTED_REQUEST` MEDIUM) and bank-detail scan (`BANK_DETAIL_CHANGE` HIGH) | `sources.scan` | FC-02.02 | scans only raise exceptions; no configuration write path exists |
| State transitions (§4.4 table), `state_version` CAS | `sources.services` | FC-02.05 | column grants `UPDATE(processing_state, evidence_state, state_version)`; transition trigger (content immutable, legal edges only, version + 1) |
| Authorized download | `sources.views` | FC-02.03 | membership re-checked per request by the tenant middleware; stored SHA-256 and size re-verified before streaming (`E-BLOB-INTEGRITY`, 500) |
| Exception register, member raise, resolution, history view | `exceptions` | FC-09.01, 09.02, 09.04 | RLS R-T; insert policy (OPEN, no resolution metadata; SYSTEM with no raiser or USER = context user); update policy (HIGH/CRITICAL only for an `OWNER` membership; resolver = context user); column grants; transition trigger (core columns and id immutable, `RESOLVED` final, reason required, evidence for HIGH/CRITICAL). **Role** enforcement is service + RLS WITH CHECK; the trigger enforces reason, evidence and finality, not the role |
| Request error classes | `tenancy.errors` | §9.1 | 409 VER-STALE/CONFLICT; 422 E-INPUT-*, FMT-SIZE, STATE-TRANSITION, IMMUTABLE, CURRENCY*, AMT*; 500 BLOB-INTEGRITY |

## 2. Design choices within the approved scope (for ChatGPT review)

| ID | Choice | Alternatives | Why |
|---|---|---|---|
| B04-01 | pypdf 7.2.0 (BSD-3-Clause, hash-locked) for searchable-PDF text | pdfminer.six; no PDF extraction (PDF → `EXTRACTION_FAILED`) | **Owner decision 2026-11-26** ("加 pypdf (推荐)"). Pure Python, no system packages. Encrypted PDFs, > 500 pages, parse errors and PDFs without a text layer fail closed |
| B04-02 | Identity decision serialized per company by a transaction-level advisory lock (L0) | `SERIALIZABLE` upload; unique index on `(company_id, blob_sha256)` among UNIQUE rows | Keeps READ COMMITTED (as every product path); covers both EXACT_DUPLICATE and CHANGED rules; documented in the lock protocol and covered by a two-connection test with a mutation check |
| B04-03 | CHANGED links to the **latest** record with the same filename; EXACT_DUPLICATE links to the **first** record with the same bytes | link to first in both cases | A changed file is a successor of the version it replaces; duplicates point to the original |
| B04-04 | Blob file written atomically (temp + rename) before the row; an existing file is re-hashed before reuse | write after commit | Matches FC-10.01 (blob files written before the transaction commits); a corrupted existing file is never silently reused |
| B04-05 | System-only transitions (`EXTRACTED → UNRESOLVED`, `EXTRACTED → PROCESSED`) are not reachable from the member form; the member path offers only `UNRESOLVED → PROCESSED` and evidence moves with a reason | expose all edges to members | FC-02.05 "system for processing"; the processing importers that use the system edges arrive with B-05 |
| B08-01 | Exceptions module built before the source code that raises them; `raise_system` audits with the user whose action triggered detection | actor `SYSTEM` with no user | The audit log keeps an accountable person for every event; `raised_by_kind = SYSTEM` still marks the origin |
| B08-02 | Authority actions `RESOLVE_EXCEPTION` (all roles; allowed in `OWNER_PENDING` per FSD §5), `RESOLVE_EXCEPTION_HIGH` (Owner; Denied in `OWNER_PENDING`; renamed to the FSD §5 name) and `RAISE_EXCEPTION` (all roles) | reuse an existing action | Corrected per S02R-02. The matrix stays the single place for role decisions; the database policy repeats the Owner rule |
| B08-04 | Member raise (FC-09.01) limited to catalogue codes on a SOURCE subject (`UNTRUSTED_REQUEST` MEDIUM, `BANK_DETAIL_CHANGE` HIGH) with a required note; risk from the catalogue; allowed in `OWNER_PENDING` like the upload it accompanies | free code/risk; defer | Implements the approved path without inventing codes; the matrix has no explicit raise row, so the pending-workspace choice is flagged for review |
| B08-03 | History view filters by exact `subject_ref` and shows at most 500 rows, newest first | free-text search, paging | Read-only, simple; paging can be added without schema change |

## 3. Defects found and fixed during this build

| Defect | Found by | Fix |
|---|---|---|
| `canonical_json` accepted float amounts: `json.dumps` serialises float natively and never consults `default=` | new unit test (failed first) | value walked before serialising; float refused with `TypeError` |
| Docker image would not start: the Dockerfile and `.dockerignore` allowlists named only `tenancy` and `tfai_site`, so `core`, `sources`, `exceptions` were missing from the image; the tests pinned the old set | review of README vs build | allowlist extended; both tests now derive the expected set from the product packages, so a future app cannot be forgotten |

## 4. Test coverage declared

FULL: T01-02.3, T01-03.2, T01-06, T02-01, T02-02, T02-03, T02-05, T02-07, T02-09, T02-10, T02-11.

PARTIAL (deferred sub-predicates are recorded in `tests/coverage_declarations.csv`):

| Test | Executed | Deferred, and when it can run |
|---|---|---|
| T02-04 | PDF and text extracted as evidence only | "0 transactions created": no transaction table before B-05 |
| T02-06 | `UNTRUSTED_REQUEST`; company, membership, invitation, entitlement and account tables unchanged | policy, recipient and Skill tables do not exist before B-06/B-10 |
| T05-10 | every source and exception transition and download audited with the acting user; runtime UPDATE/DELETE on `audit_event` denied | P1 proposal lifecycle replay: B-06 |
| T05-13 | resolving every open exception changes no other table; source state unchanged | unconfirmed proposal status unchanged: B-06 |

Untagged supporting tests: upload size limit (`E-FMT-SIZE`); L0 upload race; exception resolution rules (MEDIUM by member, HIGH Owner-only with evidence at service and database, reason required, finality, immutability, forged inserts); exception list scoping; history scoping and read-only; `core` money and hashing units. Mutation checks run on 2026-11-26: removing the update policy's Owner clause, the trigger's evidence check, the trigger's finality check, or the L0 lock each fails exactly one test.

T01-14 (security catalog) and T01-30 (route sweep) were extended to the new tables and routes; the non-RLS tables are exactly `tfai_instance` and `tfai_currency`.

## 5. REV-CHATGPT-009 corrections (CHANGES_REQUIRED → corrected)

| Finding | Correction | Tests |
|---|---|---|
| S02R-01 | Composite FK `(company_id, extracted_text_sha256)`; SOURCE subjects must exist in the same company and other subject types fail closed; `evidence_refs` object with known keys only, `text_sha256` must be a same-company blob; assignee must be an ACTIVE member with an active account | `tests/test_s02r_integrity.py` |
| S02R-02 | `RESOLVE_EXCEPTION` allowed in `OWNER_PENDING`, HIGH stays Owner; member raise service, route and form with audit (`origin` USER/SYSTEM) | `tests/test_s02r_b08.py` |
| S02R-03 | No truncation: over-budget text or PDF is `EXTRACTION_FAILED` + `UNSUPPORTED_FORMAT`; PDFs parsed in an isolated worker (`sources/pdf_worker.py`: no application environment, address-space and CPU limits, lowered pypdf decompression limits, page-by-page budget, wall-clock timeout); upload cap validated at settings load (1 … 20 MiB) and enforced at ingress by `sources.uploads.LimitedUploadHandler` | `tests/test_s02r_b04.py` |
| S02R-04 | Image creates `/app/var/blobs` owned by `tfai`; Compose named volume `tfai_blobs` for app and operator; runtime guard `tfai.E005` (overlap either direction, symlinks resolved) and `tfai.E006` (missing/unwritable) at WSGI and runserver; directory containment and `O_NOFOLLOW`; missing/linked/unreadable blob → `E-BLOB-INTEGRITY`; registered size and storage key checked on reuse; file and directory fsync; smoke uploads, restarts the server and downloads again | `tests/test_s02r_b04.py`, smoke |
| S02R-05 | `tenancy.audit.deny`: DENY event for every refused upload, state change, download, raise and resolve, after the savepoint rolls back (instance-level when the company context is no longer valid); absent and foreign subjects share the 404 page; RLS WITH CHECK violation mapped to `E-AUTH-ROLE` | `tests/test_s02r_b08.py`, `tests/test_s02r_b04.py`, T02-10 |
| S02R-06 | T01-03.2 negatives isolated per constraint and asserted by name; T01-02.3 maps the direct-path case; T02-10 uses `system_transition`; T05-10 text qualified as sampled | declarations |
| S02R-07 | Insert requires empty resolution metadata; exception id immutable; one state dimension per transition; identity classification must match the linked record | `tests/test_s02r_integrity.py` |

## 6. Not in this build (by scope)

| Item | FSD | Owner of the work |
|---|---|---|
| `manual_record` (FC-02.04) | T03-07 | B-05 |
| Upload refused in maintenance mode (FC-02.01 pre) | FC-10.10 | B-11A |
| Compose recreate test of the blob volume (needs registry access) | S02R-04 | when Compose is executable |
| HIGH/CRITICAL exception superseding an approved proposal (FC-09.01 → FC-05.06) | T05-15 | B-06 |
| Startup blob integrity scan (FC-10.04) | T11-03, T11-07 | B-19; per-download verification exists now |
| Outbound-network failure mock around upload/extraction (T02-08) | FC-05.09 | B-11 |

No paid service, AI call, network call, CI run, deployment or merge was made.
