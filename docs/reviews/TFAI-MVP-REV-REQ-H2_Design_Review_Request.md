# TFAI-MVP-REV-REQ-H2: independent design review of H-2 (Drive custody, hardening, dual-channel approval)

| Field | Value |
|---|---|
| Branch | `dev/sprint-04` (PR #10; PR #11 was merged into it on 2026-12-01 by the Owner), commit named in the PR #10 comment |
| Documents | `governance/decisions/TFAI-DEC-MVP-DEV-06F.md`, `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` |
| Reference | Balnexa `docs/s4/Data_Folder_Convention.md` (OD-DATA-1 to OD-DATA-6) |
| Record to produce | TFAI-MVP-REV-CHATGPT-017 |
| Code | None changed for H-2. This is a design review before implementation. The branch also carries the merge of `dev/sprint-04` (`90ed846`, evidence `20261201T004358Z-8f16bb`, 528 passed) |
| Access | The Product Owner authorizes the reviewer to **read** (reference only; no write, no issue, no comment) the private repositories `walter-luo/balnexa`, `TambitionGroup/zos-agent-MPBSDP`, `walter-luo/open-personal-health` and `walter-luo/personal-ai-assistant`, in addition to `walter-luo/taxfinanceai` (decisions of 2026-11-30 19:39 and 19:52 America/Toronto) |

## Prompt for ChatGPT

```text
You are the independent architecture and design reviewer for TaxFinanceAI (walter-luo/taxfinanceai). Produce record
TFAI-MVP-REV-CHATGPT-017: a design review, before any implementation, of
docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md on branch dev/sprint-04 (PR #10), against the Owner decisions in
governance/decisions/TFAI-DEC-MVP-DEV-06F.md (D-01 to D-09; these are fixed and not open for re-decision).
Check in particular:
1. Financial data integrity with originals in the Owner's Google Drive: is the VERIFIED/DEFERRED/CHANGED/MISSING model,
   the text-hash rule replacing S03R-05 (§3.2), and the use-time check (§3.3) sufficient so that no import or evidence
   citation can rest on a changed, missing or AI-reconstructed original?
2. Tenant isolation and authorization: the new source fields, the removal of the blob paths (including the REV-012
   corrections that depended on them), the web approval application (§7.1: sessions, CSRF, authority unchanged), and
   approval in the conversation (§7.2).
3. Deployment hardening H-01 to H-07: schema-range binding, upgrade and rollback on Neon, DCR limit (20/day), e-mail
   validation, identity binding by Google subject.
4. Backup/restore (B-19) and export (B-20) without blobs.
5. Anything in the design that would require a payment method or could incur cost (D-01).
Report blocking findings (with the section, failure scenario and required change) separately from non-blocking advice.
Do not modify the repository or mark anything accepted.
