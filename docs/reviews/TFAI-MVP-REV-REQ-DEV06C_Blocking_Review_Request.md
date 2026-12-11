# TFAI-MVP-REV-REQ-DEV06C — Request for independent blocking-only review of DEV-06C

| Field | Value |
|---|---|
| Packet | DEV-06C: B-05, B-06, B-07, B-09, B-10, B-11, B-11A (TFAI-DEC-MVP-DEV-06C) on Architecture H-1 (TFAI-DEC-MVP-ARCH-H1) |
| Branch / base | `dev/sprint-03` → `main` |
| Code head under review | `d3d03c1` |
| Builder evidence | `evidence/runs/20261126T231851Z-c02fbc/` on `d3d03c1`: FULL scope, 402 collected / 402 passed, fresh-install smoke OK, 0 outbound network attempts, PostgreSQL 17.12 measured on the tested database. BUILDER evidence only |
| Status | Implemented and builder-tested. Not independently accepted |
| Review rule | Blocking findings only: tenant isolation, financial data integrity, authorization. Everything else is recorded as non-blocking (TFAI-DEC-MVP-DEV-06C §2) |

## 1. What changed

- **H-1 call contract** (`api/sql/h1_api_call.sql`, `api/sql/b11a_maintenance.sql`). There is one SQL entry point, `tfai_api_call(tool, cred, input)`, and it is a reviewed boundary.
  - It verifies the connection per call, sets transaction-local context, requires an ACTIVE membership and dispatches only through the `tfai_tool` catalogue.
  - Writing tools first take the shared backup lock, then read the instance mode (MAINTENANCE → `E-MAINTENANCE`, no write), then take the context company row `FOR KEY SHARE`.
- **B-05 banking** (`banking/sql/b05_banking.sql`): accounts, CSV mappings, statements and lines in minor units, balance check, events with dedupe, transfers, manual records and matches, FX guard, Owner difference resolution.
- **B-06 proposals** (`proposals/sql/b06_proposals.sql`):
  - profile versions and ledger designation;
  - proposal lifecycle; Owner decision bound to version and content hash;
  - validity cascade, deferred I-13, attestation consuming the approval.
- **B-07 ledger** (`ledger/sql/b07_ledger.sql`):
  - snapshot import with D2-R entry identity;
  - deterministic readback (STALE, UNSUPPORTED, NO_MATCH, DUPLICATE, MISMATCH, MATCH) → VERIFIED_POSTED;
  - reconcile → RECONCILED.
  - Guards:
    - the readback insert trigger recomputes the result;
    - a MATCH is unique per ledger entry and per attestation;
    - VERIFIED_POSTED needs a MATCH, and RECONCILED needs settled bank lines.
- **B-09 views as tools** (`workspace/sql/b09_workspace.sql`). Under H-1 the AI host renders the views. The tools are:
  - companies, members and invitations (production roles OWNER and CPA only);
  - worklist, proposal history, statement coverage, exception filters.
  - `tfai_tool.action` names the authority check of each tool.
- **B-10 Skill v1** (`skills/sql/b10_skills.sql`, `skills/adapters.py`, `skills/runner.py`):
  - templates, versions and Owner activation bound to the permission-delta hash;
  - provider policy (paid use cannot be enabled), tasks;
  - runs with atomic budget reservation, a strict 5-minute lease and full result-write rechecks;
  - drafts only (PROPOSED, origin SKILL). MOCK_A and MOCK_B only.
- **B-11**: the tool catalogue, routes and commands equal reviewed allowlists. An outbound-network guard is active in every test session.
- **B-11A**: instance MAINTENANCE and the Operator CLI `tfai_maintenance` (drains in-flight writers). Operator CLI writers refuse in maintenance.

## 2. Defects found and corrected in this packet (please verify)

1. **Approve vs confirmer revocation did not serialize; attestation vs revocation could deadlock.**
   - Cause: a writer reached the company row only at COMMIT, through Django's `DEFERRABLE INITIALLY DEFERRED` FK `KEY SHARE`, while a membership change held it `FOR UPDATE` and waited for the proposal.
   - Effect: an approval could commit unseen by the revocation's cascade. The use-time recheck kept it fail-closed, but I-13's intent was broken.
   - Fix: the company `FOR KEY SHARE` in the call contract. `tests/test_b06_concurrency.py` forces 12 interleavings; removing the lock fails 3 of them.
   - Lock protocol: `docs/design/TFAI_C01_Lock_Protocol.md`.
2. **Memo reference tokens could be destroyed by digit masking.** Tokens are now extracted before the memo is masked.

## 3. Design decisions recorded in FSD 0.3 candidate rows (non-blocking unless you disagree)

- `ledger_designation.snapshot_mapping_id` is added; it was in the FSD and missing in B-06.
- `readback` gains three columns: `ledger_identity`, `entry_key` (`G:<group>` / `K:<key>`) and `evaluated_by`.
- An INVOICE_LIST snapshot reads back UNSUPPORTED (never MATCH) until the invoice module.
- B-10 relay rule: only the initiating session writes a live run's result. Any member's relay of a run whose initiator lost access ends it `REJECTED_STALE`.
- `task_get` is a writing tool, because access resolves expired runs.
- Lease clock: the Operator-only `tfai_clock_override`, used for leases only.
- B-09 under H-1: views are tools. 390 px rendering belongs to the AI host, so T10-01 is declared PARTIAL.

## 4. Known non-blocking items

- **PARTIAL test IDs:** T01-02.4, T02-06, T03-07 (ledger row as event member not yet accepted by `event_confirm`), T03-12, T05-10, T10-01, T12-07.
- **NOT_EXECUTED:** T12-01.2 (B-01).
- **Carried from REV-010:** Compose recreate test, official PG17 reproduction, `tfai_is_active_member` stays internal.
- **History scan:** the full reachable history has matches in two blobs only. Both are an `sk-`-prefixed synthetic string: the T09-10 secret canary in `tests/test_b10_skills.py` at commit `12650d0`, and a first version of this document at commit `3223aef` that quoted it. It is not a credential. The canary was renamed in `d3d03c1` and the quote removed afterwards; pushed history was not rewritten.
- **Not built:** the Cloudflare Worker (MCP, OAuth, R2 byte verification). It is not part of DEV-06C and needs a separate Owner authorization. The REV-010 go-live predicates (§8 of the H-1 delta) remain open until then.

## 5. Prompt for ChatGPT (independent reviewer)

```text
You are the independent reviewer for TaxFinanceAI (repository walter-luo/taxfinanceai). Review pull request
dev/sprint-03 -> main at code head d3d03c1 (work packet DEV-06C: B-05, B-06, B-07, B-09, B-10, B-11, B-11A on
Architecture H-1). Read docs/reviews/TFAI-MVP-REV-REQ-DEV06C_Blocking_Review_Request.md first.

Rule (Owner decision TFAI-DEC-MVP-DEV-06C §2): report BLOCKING findings only, in three classes:
(1) tenant isolation, (2) financial data integrity, (3) authorization. Record anything else as a short
non-blocking note; do not block on it. Do not restate design preferences as findings.

Check at least:
- api/sql/h1_api_call.sql and api/sql/b11a_maintenance.sql: tfai_api_call can only reach catalogue tools;
  context comes only from the verified connection and an ACTIVE membership; refusals write nothing but the
  DENY audit; maintenance refuses every writing tool before any work; the writer lock order.
- RLS and grants on every new tenant table (banking, proposals, ledger, skills): company-scoped SELECT/INSERT,
  column-limited UPDATE, no DELETE; Owner-only inserts where the FSD says R-T-OWNER.
- Financial integrity: Owner approval binds the exact version and content hash; the validity cascade and
  deferred I-13; attestation consumes the approval once; readback cannot produce VERIFIED_POSTED without an
  exact, fresh, unique MATCH (the insert guard recomputes it); one ledger entry verifies at most one proposal;
  RECONCILED only with settled bank lines; Skill runs write drafts only and never after a stale, expired or
  invalid result; budget reservation and the single-RUNNING index.
- Concurrency: tests/test_b06_concurrency.py (12 forced interleavings) and the corrected lock order.
- Authorization: tfai_tool.action equals each function's authority check (tests/test_b11_inventory.py);
  production roles OWNER and CPA only in the membership tools.
Evidence: evidence/runs/20261126T231851Z-c02fbc/ (BUILDER, on d3d03c1). You may re-run
ops/run_tests.sh against a disposable PostgreSQL 17 cluster.

Output: a review record TFAI-MVP-REV-CHATGPT-011 with a verdict (APPROVE / APPROVE_WITH_CONDITIONS /
REQUEST_CHANGES), a table of blocking findings (ID, class, file:line, failure scenario, required correction),
and a separate list of non-blocking notes. Do not mark anything accepted that you did not verify.
```
