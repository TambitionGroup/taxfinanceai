# TFAI-DEC-MVP-DEV-06G: work packet DEV-06G (implementation of H-2 revision 6, I-1 to I-5)

Version: 1.1 (2026-11-30: §4 added)
Status: APPROVED (Product Owner decision)
Date: 2026-11-30 (America/Toronto)
Classification: PRIVATE

**Authority.** The Product Owner wrote in the TaxFinanceAI project conversation on 2026-11-30 at 21:21 America/Toronto: "授权 H-2 实现（I-1 到 I-5，只用合成数据、不花钱、不合并、不部署），批准本会话对 walter-luo/taxfinanceai 的 GitHub 写权限。" In English: H-2 implementation is authorized (I-1 to I-5; synthetic data only, no spending, no merge, no deployment), and GitHub write access to walter-luo/taxfinanceai is approved for this session. This record transcribes that decision. It is not a new approval and not a cryptographic signature.

An earlier reply at 21:17 only quoted the builder's own suggested wording. The builder does not count it as the authorization; the 21:21 message is the authority.

**Related records.**
- TFAI-DEC-MVP-DEV-06F, D-01 to D-16 (fixed; carried unchanged).
- `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md`, revision 6 at `25f6473`, the reviewed design baseline.
- TFAI-MVP-REV-CHATGPT-021 (APPROVE at design level; stored at `aa5aecf`). Its non-blocking advice H2R6-N01 to N03 is applied during implementation.

## 1. Work packet

| Part | Scope (design sections) |
|---|---|
| I-1 | Removal of R2 (§12); source custody data model and states (§3) |
| I-2 | Owner-run verifier, sweep and recovery in the Operator CLI with a fake Drive API in tests (§4, §6, §7); consumer predicates (§5); root registry (§2.2) |
| I-3 | Export writer (§8) |
| I-4 | Deployment hardening H-01 to H-07 (§9), including the e-mail validation defect; backup and restore changes (§10) |
| I-5 | Web approval application (§13); real-data admission, compliance decision and recovery drill (§11); runbook |

Builder interpretation, stated for the Owner: tests are written failing first (§15) and run against a disposable PostgreSQL 17 cluster. The work is committed on `dev/sprint-04` (PR #10, D-10). After the parts are implemented and builder-tested, the builder posts a `REVIEW-REQUEST` for an independent implementation review under D-16.

## 2. Controls and conditions

- Synthetic data only. Repository, tests and fixtures never contain real records or credentials.
- CAD 0; no payment method on any service (D-01); no paid AI calls.
- No merge to `main` or between sprint branches, no CI dispatch, no deployment, no publication.
- Creating Google Cloud projects, OAuth clients and any other cloud resource remains an Owner action.
- Real data stays excluded until D-15 is satisfied and a separate admission decision is recorded (§11.3).
- The builder never marks its own work independently reviewed or accepted.

## 3. Status

| Item | Status |
|---|---|
| DEV-06G (H-2 I-1 to I-5) | AUTHORIZED |
| GitHub write access for the builder session | APPROVED (pushes and PR comments on PR #10) |
| Merge, deployment, real data, paid services | NOT_AUTHORIZED (separate decisions) |

## 4. Owner decisions during the work packet

| ID | Decision | Owner's words (2026-11-30, America/Toronto) |
|---|---|---|
| D-G1 | The verifier commit (H-2 §4.2) and the recovery commit (§7) accept as actor an active account with an active membership of the company whose role is **OWNER or CPA**. A CPA therefore runs the verifier for a client company, including one still `OWNER_PENDING`. This amends H-2 §4.2 "check actor (Owner)"; it is recorded in the design as Owner amendment A-1 and is part of the implementation review. | "允许 CPA 成员也能为客户公司运行核验程序，下一步是 I-2" (22:23): allow the CPA member to run the verifier for a client company as well; the next step is I-2 |
