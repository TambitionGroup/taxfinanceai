# TFAI-DEC-MVP-DEV-06C — Work packet DEV-06C (B-05…B-11A) and proportionate controls

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Explicit Product Owner decisions in the TaxFinanceAI project conversation, 2026-11-26 13:54 America/Toronto and the follow-up answers the same afternoon: target is formal production within two weeks; agreed control reductions (below); "减轻审核强度，减安全控制和项目多重审核设计，但功能范围开发不减"; "同意把 ChatGPT 的审核改成只看阻断级，并一次授权更大的工作包"; selection "B-05 到 B-11A"; "直接开工" on top of PR #8. This record transcribes those decisions; it is not a new approval or a cryptographic signature.
Related: TFAI-DEC-MVP-DEV-06B / 1.0; `docs/TFAI_Backlog_MVP_0.3.md`; FSD MVP 0.3 Candidate.

## 1. Work packet

| Backlog | Scope (FSD 0.3) |
|---|---|
| B-05 | `banking`: accounts (masking), CSV mapping, statements in minor units, balance check, events/dedupe, transfers, manual match, FX guard, difference resolution |
| B-06 | `companyconf` core and `proposals` (create, versions, validate, submit, Owner approve/reject, validity, attestation) |
| B-07 | `ledger`: snapshot import, entry identity, readback evaluation, reconcile |
| B-09 | Worklist UI (AI disabled), responsive |
| B-10 | `skills` v1 with MockA/MockB only |
| B-11 | Route/service/command inventory; outbound-network failure mock |
| B-11A | Minimum maintenance mode |

Functional scope is **not** reduced. Built on `dev/sprint-02` (PR #8) without waiting for its merge; PR #8 review findings are corrected on both branches as needed.

## 2. Proportionate controls (Owner direction)

| Area | Rule for DEV-06C onward |
|---|---|
| Database defence in depth | Triggers/column grants/CAS only on financially critical tables (proposals and confirmations, statements and lines, ledger snapshots, attestations). Other tables: RLS + service checks |
| Builder evidence | One run-bound evidence run per pull request. Mutation testing and detailed coverage declarations are done once, at the final consolidated review (B-21) |
| Independent review | ChatGPT reports **blocking** findings only: tenant isolation, financial data integrity, authorization. Everything else is recorded as non-blocking and does not stop progress |
| Kept regardless | Company isolation (RLS), authentication and the three roles, Owner confirmation of consequential financial decisions, append-only audit, backup/recovery, no automatic external financial actions |

## 3. Conditions

- Synthetic data only during development; CAD 0 cost; no paid AI API calls (MockA/MockB).
- No merge to `main`, deployment, publication or CI dispatch without separate explicit authorization of the exact revision.
- **Formal production** is the stated target; the production environment, real-data use and the go-live itself require a separate Owner decision (environment to be chosen in week 2).

## 4. Status

| Item | Status |
|---|---|
| DEV-06C (B-05…B-11A) | AUTHORIZED |
| B-12 onward | NOT_AUTHORIZED (next packet) |
| Production deployment, real client data, paid services | NOT_AUTHORIZED (separate decision) |
