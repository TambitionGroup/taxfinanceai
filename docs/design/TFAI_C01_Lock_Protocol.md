# TFAI C-01/C-08 lock protocol (detailed design; builder)

Status: Implemented on `dev/sprint-01` (migrations `0009_c01_lock_protocol`, `0010_c01_membership_identity`); answers REV-CHATGPT-006 S01R-01/S01R-02 and REV-CHATGPT-007 S01R-02-R. Detailed design under FSD 0.3 §3.4, I-02, FC-01.03…FC-01.07, FC-01.13; it adds no business behaviour.

## Invariant

I-02 (active-account form): every `ACTIVE` company has at least one `ACTIVE` Owner membership whose `auth_user.is_active` is true, at every commit, for every writer.

## Lock classes and the one global order

| Order | Lock | Taken by |
|---|---|---|
| L0 | transaction-level advisory lock `pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' \|\| company_id, 0))` (B-04) | `sources.services.upload` only, before reading the identity candidates; it then takes only FK `KEY SHARE` on the company and account rows (weaker than L1/L2, same order). No function takes L0 after another lock, and nothing that takes L1–L3 takes L0 |
| L1 | `tfai_company` row `FOR UPDATE`; several rows always in ascending `id` | `tfai_change_membership`, `tfai_invite_member`, `tfai_accept_invitation` (one company); `tfai_op_set_account_active` (every company where the account is an `ACTIVE` Owner, ascending); both deferred backstops at COMMIT |
| L2 | `auth_user` row: `FOR SHARE` (actor or inviter re-check, `tfai_lock_active_actor`) or `FOR UPDATE` (operator toggle); FK `KEY SHARE` from membership/invitation writes | after L1 in every function that takes L1; first (no L1) only in `tfai_create_company` / `tfai_create_client_company`, which never wait on an existing company row |
| L3 | `tfai_membership` / `tfai_invitation` rows `FOR UPDATE`, UPDATE/INSERT | after L1 and L2 |

Each product function acquires its locks in L1 → L2 → L3 order, taking several L1 locks in ascending order, and never requests an L1 lock after an L2 or L3 lock on another object. Scope of the deadlock-freedom claim: it holds between **single product function calls**, each in its own transaction, which is how the runtime (one function call per request transaction) and the Operator CLI (one `tfai_op_set_account_active` call per transaction) use them. For these, no wait-for cycle exists, including:

- the case S01R-02 identified: the operator deactivates the account of an Owner who is revoking another member at the same time. The operator now takes the company lock (L1) before the account lock (L2). The revoke's foreign-key key-share on the revoker's account row (L2) is taken after that same company lock, so the two cannot form a cycle;
- an acceptance or promotion racing a deactivation.

**Not covered by the claim:**

- transactions that combine several product functions;
- direct SQL writers that already hold L2/L3 locks;
- superuser maintenance.

These may deadlock. PostgreSQL then aborts one transaction, which rolls back completely; the invariant is never violated, because the deferred backstops still run at COMMIT.

**Membership identity is immutable** (migration 0010, S01R-02-R). `tfai_membership.company_id` and `user_id` cannot be updated by any writer (`E-MEMBERSHIP-IMMUTABLE`). The membership backstop therefore never has to consider an "old" company. Changes are status or role updates, or new rows.

## Company-scoped writers through the H-1 call contract (T05-17)

Every writing tool called through `tfai_api_call` with a company context first takes the backup lock (shared advisory, B-11A) and then the context company row `FOR KEY SHARE` (`tfai_lock_company_for_write`), before any tool work; tools that take L1 themselves (`tfai_tool.locks_company`: `member_invite`, `membership_change`) are exempt, otherwise two of them would deadlock upgrading the lock. `FOR KEY SHARE` conflicts only with `FOR UPDATE`, so writers never wait for each other, while a membership change or an account toggle (company `FOR UPDATE`) waits for in-flight writers and is waited for by later ones.

Why: a writer locks its proposal and only reaches the company row at COMMIT, through the `KEY SHARE` of Django's `DEFERRABLE INITIALLY DEFERRED` foreign keys (e.g. `tfai_audit_event.company_id`); a membership change takes the company first and then, in its validity cascade, the proposals. Without the early `KEY SHARE` these two formed wait-for cycles (observed: approve vs confirmer revocation in both orders, attestation vs revocation), and an approval could commit unseen by the revocation's cascade. `tests/test_b06_concurrency.py` forces every pair in both orders; removing the lock fails three of them (mutation check, 2026-11-26). A writer that waited for a revocation of its own membership is then refused `E-NOT-FOUND`, like any revoked session.

## Re-checks after serialization (S01R-01)

- Membership changes, invitations and acceptance first take the company lock (L1). Only then do they call `tfai_lock_active_actor(actor)`, which takes `FOR SHARE` on the actor's account row and refuses `E-AUTH-REQUIRED` if the account is inactive. A request that waited for a deactivation therefore sees that deactivation.
- Acceptance re-reads the invitation `FOR UPDATE` after the company lock. It also re-checks that the inviter is still eligible: an `ACTIVE` membership with an active account (`FOR SHARE`). A `MEMBER` invitation additionally requires the inviter to still be an Owner.
- `tfai_op_set_account_active` works in this order:
  1. it reads the set S of companies where the account is an `ACTIVE` Owner;
  2. it locks S (L1, ascending), then the account (L2);
  3. it reads the set again. If a company appeared that is not in S (a concurrent promotion committed in between), it raises `E-CONFLICT` and the whole transaction rolls back. There is no silent retry. This is tested deterministically: the promotion commits while the operator is observed waiting on an enumerated company;
  4. only then does it evaluate the active-account last-Owner predicate.

## Backstops (every writer, including a superuser)

The deferred backstops run at COMMIT. They lock (L1) every affected company, ascending, before evaluating the predicate, so concurrent direct writers serialize on the company and the later one sees the earlier commit. This prevents write skew between two direct deactivations under READ COMMITTED (the default and the isolation level of every product path).

Under REPEATABLE READ the predicate would read a stale snapshot. The backstops therefore refuse any owner-affecting change made under REPEATABLE READ with `E-ISOLATION` (fail-closed). SERIALIZABLE is permitted: SSI detects the read/write dependency.

Two direct superuser transactions that change Owners of several companies in different row orders can still deadlock at COMMIT. PostgreSQL then aborts one of them: a rollback on contention, never an invariant violation.

## L0 (B-04 source identity)

Two concurrent uploads to one company must not both classify themselves `UNIQUE` (or link to a record the other is creating). The upload serialises the identity decision per company with L0, held to the end of its transaction, so the second upload reads the first one's committed record. Uploads to different companies use different keys; a 64-bit hash collision between two company keys can only serialize those uploads, never link data across companies (identity queries are company-scoped by RLS). An L0 holder waits only on row locks taken by L1/L2 writers (FK key-share against an operator's `FOR UPDATE`); those writers never wait on L0, so no cycle exists. Covered by `tests/test_b04_sources.py::test_concurrent_identical_uploads_serialise_on_the_company_identity_lock`: a held L0 makes two identical uploads wait on it (observed in `pg_stat_activity`), and on release they classify `UNIQUE` + `EXACT_DUPLICATE`. Removing the lock fails the test (mutation check, 2026-11-26). Further tests (REV-CHATGPT-009): concurrent changed uploads under one filename (UNIQUE then CHANGED), same bytes under another filename (EXACT_DUPLICATE), A→B→A (exact bytes take precedence), and authority lost while waiting on L0 (controlled `E-AUTH-ROLE`, no record, DENY audit).

Scope of the claim: L0 is ordered for today's single-operation upload transaction. It is not a proof for implicit FK checks in future multi-function transactions. When the backup drain lock (I-14, B-19) is added, that global shared lock must be taken **before** L0.

## S03R advisory locks (REV-CHATGPT-011)

All three are transaction-level advisory locks taken after the H-1 backup lock and the company `KEY SHARE`, held to COMMIT. None of them is ever taken shared and then exclusive in one transaction (no upgrade).

| Lock | Exclusive | Shared | Purpose |
|---|---|---|---|
| `tfai-validity:<company>` (S03R-02) | `profile_set` (material change), `ledger_designate`, HIGH/CRITICAL exception cascade | `proposal_decide`, `posting_attest`, after the authority check | an approval or attestation and a change that invalidates it are seen in one order |
| `tfai-account-lines:<account>` (S03R-04) | `statement_import`, after the source row lock | none | two imports into one account assign line identity one at a time; each duplicate search sees the other's committed lines |
| `tfai-skill-policy:<company>` (S03R-07) | `provider_policy_set`, `skill_activate`, first after the authority check | `task_run_start`, `task_run_result`, first after the authority check (before the task row) | a run start or result and a policy or activation change are seen in one order |

The S03R-07 lease check reads the actual clock (`clock_timestamp()` unless a test override is set) after the task lock and again immediately before draft writes, so a result that waited past the lease is abandoned.

## WP-07 work tasks (TFAI-FD-R1B2-001 section 9)

- `work_task` (`tfai-work-task:<company>`): taken by `task_create`, for the number of a task.
- The write control `tfai_work_gate` runs before the called tool, in the same transaction. It locks the row of every task concerned (the task of the call and the tasks that own the records the call names) with `FOR UPDATE`, in the order of their ids, and only then reads their state, version and deadline. The task tools lock their one row the same way. Both come after the company `KEY SHARE` and before every lock of the called tool, so two hosts at one task are seen in one order and the second reads the version that the first left.
- The registry is `TFAI_Lock_Order.json`; `tests/test_lock_order.py` compares it with the code.

## Tests

`tests/test_c01_concurrency.py` uses independent connections. A competing backend is observed blocked on a lock (`pg_stat_activity`) before the first transaction commits, or `SET CONSTRAINTS ALL IMMEDIATE` makes a backstop run inside its transaction. The tests cover:

- an actor deactivated while waiting, for each of change, invite and accept;
- acceptance first, then deactivation;
- an inviter who became inactive;
- an owner change first, then deactivation of that owner (previously a deadlock);
- competing operator deactivations;
- direct superuser write skew;
- REPEATABLE READ;
- a promotion racing a deactivation;
- multi-company ordering;
- a barrier-synchronised stress test of revoke against deactivation of the revoker.
