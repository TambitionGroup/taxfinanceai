# TFAI-DEC-MVP-DEV-06E: work packet DEV-06E (Cloudflare Worker, B-21 corrections, B-22, B-23)

Version: 1.0
Status: APPROVED (Product Owner decision)
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE

**Authority.** The Product Owner answered in the TaxFinanceAI project conversation on 2026-11-26 at 21:34 America/Toronto. The Owner was asked about the open items, and replied: "2.Cloudflare worker授权 3. B-21 及以后（含 B-22、B-23）授权". In English: the Cloudflare Worker is authorized, and B-21 onward is authorized, including B-22 and B-23. This record transcribes that decision. It is not a new approval and not a cryptographic signature.

**Related records.**
- TFAI-DEC-MVP-ARCH-H1 (its conditions are carried unchanged).
- TFAI-DEC-MVP-DEV-06C §2–§3.
- TFAI-DEC-MVP-DEV-06D.
- `docs/TFAI_Backlog_MVP_0.3.md` §4.

## 1. Work packet

| Item | Scope | Builder interpretation, stated for the Owner |
|---|---|---|
| Worker | The Cloudflare Worker `taxfinanceai` of Architecture H-1 §1–§2 and its go-live predicates §8. It has five parts: the MCP endpoint, OAuth (Google sign-in), the tool catalogue mapped to `tfai_api_call`, R2 presigned upload and download, and verification of the actual R2 object's bytes, SHA-256 and size before `source_register`. | Covers development and local tests against PostgreSQL 17 only. Creating the Neon project, the Worker and the R2 bucket, the Google OAuth client and every deployment remain Owner actions, or need explicit authorization at that time (ARCH-H1 conditions). |
| B-21 | Consolidated ChatGPT independent review (CP-02/CP-03), with corrections (CP-04) and retest (CP-05). | The reviews are ChatGPT's: REV-012 for DEV-06D and REV-013 for the S03R delta. The builder corrects blocking findings and retests, and never marks its own work accepted. |
| B-22 | Runbook, and a release record bound to the commit, the fixture hashes and the per-assertion results (T12-05). | |
| B-23 | Manual AI provider as the Architecture's manual fallback: export the payload, import the response (FC-08.12; the F-05 guards apply). | The backlog says the specification comes before enablement. The builder therefore specifies first, then implements. |

The packet is built as `dev/sprint-05` on top of `dev/sprint-04` (PR #10), without waiting for its review. Review findings are corrected on every branch they affect.

## 2. Controls and conditions

These are unchanged from TFAI-DEC-MVP-DEV-06C §2–§3 and ARCH-H1:

- proportionate controls;
- ChatGPT reports blocking findings only;
- synthetic data only;
- CAD 0, within free tiers;
- no paid AI calls;
- no merge to `main`, deployment, publication or CI dispatch without separate explicit authorization.

## 3. Status

| Item | Status |
|---|---|
| DEV-06E (Worker, B-21 corrections, B-22, B-23) | AUTHORIZED |
| Cloud resources and deployment (Neon, Worker, R2, OAuth client) | Owner action or a separate authorization (ARCH-H1) |
| Production go-live, real client data, paid services | NOT_AUTHORIZED (separate decision) |
