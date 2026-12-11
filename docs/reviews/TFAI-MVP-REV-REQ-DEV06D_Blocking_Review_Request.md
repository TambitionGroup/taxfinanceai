# TFAI-MVP-REV-REQ-DEV06D — Request for the B-21 consolidated blocking-only review of DEV-06D

| Field | Value |
|---|---|
| Packet | DEV-06D: B-12 to B-20 (TFAI-DEC-MVP-DEV-06D) on Architecture H-1 |
| Branch / base | `dev/sprint-04` → `dev/sprint-03` (stacked on PR #9, which is still open; retarget to `main` after PR #9 merges) |
| Code head under review | `53ed9c6` (DEV-06D `ef4cc57` plus the S03R corrections merged from `dev/sprint-03`; see `docs/design/TFAI_S03R_Corrections_Note.md`, section "Carry") |
| Builder evidence | `evidence/runs/20261127T021602Z-869d44/` on `53ed9c6`: FULL scope, 491 collected / 491 passed, clean tree before and after, fresh-install smoke OK, 0 outbound network attempts, PostgreSQL 17.12 measured on the tested database. BUILDER evidence only. Earlier run on `ef4cc57`: `evidence/runs/20261127T011632Z-b39c5a/` (456/456) |
| Status | Implemented and builder-tested. Not independently accepted |
| Review rule | Blocking findings only: tenant isolation, financial data integrity, authorization. Everything else is recorded as non-blocking (TFAI-DEC-MVP-DEV-06C §2, carried into DEV-06D) |
| Design detail | `docs/design/TFAI_DEV06D_B12_B20_Build_Note.md` (what was built, decisions D6D-01…21, deviations from the FSD text, defects, limitations) |

## 1. What changed

| Item | Main files | Tests |
|---|---|---|
| B-12 statement coverage; evidence-reference key registry | `banking/sql/b12_coverage.sql` | T03-11 |
| B-13 workpapers | `workpapers/sql/b13_workpapers.sql` | T06-01…06, T10-03 |
| B-14 Ontario CCPC/HST checklist | `workpapers/sql/b14_checklist.sql` | T07-01…06 |
| B-15 invoice delivery evidence | `delivery/sql/b15_delivery.sql` | T04-08…13, T04-21, T04-22, T04-26, T04-27 |
| B-16 Skill v2 delta, activation, isolation, template manifest | `skills/sql/b16_skill_v2.sql`, `ops/release_manifest.json` | T08-03…06 |
| B-17 checkpoints, Owner provider switch | `skills/sql/b17_handoff.sql` | T09-01, 02, 04.2, 05, 06, 08, 11, 19 |
| B-18 profile stale flags, settings change requests | `proposals/sql/b18_settings.sql` | T01-28, T10-04 |
| B-19 backup/verify/restore (age), startup integrity, quarantine and release | `operations/backup.py`, `operations/integrity.py`, `operations/sql/b19_quarantine.sql`, `api/sql/b19_quarantine_call.sql`, `tenancy/runtime_guard.py` | T05-28, T11-01…17 |
| B-20 full export, offboarding, custody | `operations/sql/b20_export.sql` | T12-02, 03, 04, 06, T05-11, T01-02.5 |

The reviewed SQL boundary has one new member: `api/sql/b19_quarantine_call.sql`, the B-11A call contract plus the restore-quarantine allowlist. Its hash is pinned in `tests/test_static_inventory.py`.

## 2. Where blocking findings would most likely be (please check first)

1. **Call contract** (`api/sql/b19_quarantine_call.sql`): in `RESTORED_QUARANTINE`, a quarantined company and every company-less writer can reach only `quarantine_allowed` tools; refusals are audited and write nothing else. The writer lock order is unchanged from B-11A.
2. **Release** (`tfai_tool_company_release`): usable-evidence predicate; D4-R order (readback, token search, dispositions, invalidation, release); fail closed on any unevaluable check without a disposition; nothing kept on refusal; consumed confirmations, attestations and verification never inferred or changed; per-company freeze triggers on proposals, confirmations and attestations.
3. **Backup consistency** (`operations/backup.py`): the exclusive lock is taken in its own session before the REPEATABLE READ snapshot starts; the snapshot and the blob list come from the same transaction; the Operator role (`TFAI_BACKUP_DB_URL`) and the `tfai_op_*` functions have no product grant; the runtime guard refuses to start with that variable present.
4. **Restore** (`operations/backup.py`): verify first; empty target and same schema only; one transaction with the blobs; quarantine set before any start; any failure leaves the target unchanged.
5. **Invoice delivery** (`delivery/sql/b15_delivery.sql`): one invoice of record per (company, ledger identity, normalized number); comparisons append-only and recomputed by the guard; a delivery only with its MATCH in the same transaction; Owner-only state changes, each with its attestation in the same transaction; no send path.
6. **Provider switch** (`skills/sql/b17_handoff.sql`): the running run is terminalized before the epoch moves; the epoch moves only with a checkpoint; old-epoch writes are `E-EPOCH-STALE`; budgets never decrease.
7. **Settings change requests** (`proposals/sql/b18_settings.sql`): only the Owner decides; APPLY goes through the real setting function in the same transaction; the invitation token is never stored.
8. **Full export** (`operations/sql/b20_export.sql`): current company only (row security plus `company_id = ctx`); sentinel and secret scan before return; approvals non-executable; offboarding deletes nothing.

## 3. Defects found and corrected in this packet

See build note §4: two order-dependent test assertions, a harness test that used a now-declared Test ID, an audit-time comparison against `now()` (Django `Now()` is statement time), a PL/pgSQL record-field evaluation in the freeze guard, and f-string SQL in the first backup version (refused by the static rule; replaced by Operator functions).

## 4. Known non-blocking items

- **PARTIAL test IDs (P0):** T01-02.2 (new declaration over T01-02.3/.4/.5; UI routes are tools under H-1), T01-02.4, T02-06, T03-07, T03-12, T05-10, T10-01, T12-07. **P1 PARTIAL:** T01-25, T01-27, T12-10 (carried).
- **NOT_EXECUTED:** T12-01.2 (P0, carried from B-01), T12-05 (P2).
- **Deviations from the FSD 0.3 text** (build note §3): extra columns and tables, switch authority `ACTIVATE_SKILL`, JSON Lines backup format instead of `pg_dump`, export in the tool result instead of a streamed ZIP. Proposed for an FSD correction at review.
- **History scan** (complete reachable history, 582 blobs, 78 commits): only the two blobs already disclosed for PR #9 (the synthetic `sk-`-prefixed canary in `tests/test_b10_skills.py` at `12650d0` and its quote in the DEV-06C review request at `3223aef`). Not a credential. No new findings.
- **Not built:** the MCP Worker (R2 store, OAuth, ZIP assembly), B-22 and B-23.

## 5. Prompt for ChatGPT (independent reviewer)

```text
You are the independent reviewer for TaxFinanceAI (repository walter-luo/taxfinanceai). This is the B-21
consolidated review of work packet DEV-06D (B-12 to B-20) on Architecture H-1. Review branch dev/sprint-04
against its base dev/sprint-03 (PR #9, not yet merged) at code head 53ed9c6 (which includes the S03R corrections from dev/sprint-03). Read first:
docs/reviews/TFAI-MVP-REV-REQ-DEV06D_Blocking_Review_Request.md and
docs/design/TFAI_DEV06D_B12_B20_Build_Note.md.

Rule (Owner decision, carried from TFAI-DEC-MVP-DEV-06C §2): report BLOCKING findings only, in three classes:
(1) tenant isolation, (2) financial data integrity, (3) authorization. Record anything else as a short
non-blocking note; do not block on it. Do not restate design preferences as findings.

Check at least the eight areas in §2 of the request, in particular:
- api/sql/b19_quarantine_call.sql: the quarantine allowlist cannot be bypassed by any catalogue tool, and a
  released company is not frozen while another company stays quarantined.
- operations/sql/b19_quarantine.sql tfai_tool_company_release: the usable-evidence predicate and the D4-R
  order; a refused release keeps nothing; no attestation or verification is ever inferred; freeze triggers.
- operations/backup.py: lock-before-snapshot, verify-before-restore, empty-target and schema checks, one
  transaction with the blobs, quarantine before start; TFAI_BACKUP_DB_URL and tfai_op_* never reachable by
  the runtime role.
- delivery/sql/b15_delivery.sql: uniqueness of the invoice of record, append-only comparisons, delivery only
  with its MATCH, Owner-only attested transitions, no send path.
- skills/sql/b17_handoff.sql: run terminalized before epoch + 1; epoch only with a checkpoint; E-EPOCH-STALE.
- proposals/sql/b18_settings.sql: Owner-only decisions applied through the real setting function.
- operations/sql/b20_export.sql: current company only; secret scan before return; no deletion.
- RLS and grants on every new tenant table; tfai_tool.action equals each function's authority check.
Evidence: evidence/runs/20261127T021602Z-869d44/ (BUILDER, on 53ed9c6). You may re-run ops/run_tests.sh
against a disposable PostgreSQL 17 cluster (the B-19 tests install isolated tfai_test_* instances on it).

Output: a review record TFAI-MVP-REV-CHATGPT-012 with a verdict (APPROVE / APPROVE_WITH_CONDITIONS /
REQUEST_CHANGES), a table of blocking findings (ID, class, file:line, failure scenario, required correction),
and a separate list of non-blocking notes, including whether the FSD deviations in build note §3 may be
written into the FSD. Do not mark anything accepted that you did not verify.
```
