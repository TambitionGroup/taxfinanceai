# TFAI-DEC-MVP-DEV-06D — Work packet DEV-06D (B-12…B-20)

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Product Owner answer in the TaxFinanceAI project conversation, 2026-11-26 18:26 America/Toronto, to the question whether the next packet is the Cloudflare Worker or B-12 onward: "先做 B-12 及以后" (do B-12 and onward first). This record transcribes that decision; it is not a new approval or a cryptographic signature.
Related: TFAI-DEC-MVP-DEV-06C / 1.0 (controls and conditions carried unchanged); TFAI-DEC-MVP-ARCH-H1; `docs/TFAI_Backlog_MVP_0.3.md` §4.

## 1. Work packet

| Backlog | Scope (FSD 0.3) |
|---|---|
| B-12 | CPA multi-company views; statement coverage check (GAP/OVERLAP); cross-company export isolation |
| B-13 | Workpapers: template catalogue, `GENERIC_DRAFT_V1`, source-or-assumption lines, CPA conclusion, draft export |
| B-14 | Ontario CCPC/HST checklist (computed; shipped items with official URL and retrieval date) |
| B-15 | Invoice delivery evidence (F-07 delivery part) |
| B-16 | Skill v2 permission delta, activation guard, isolation and template hash checks |
| B-17 | Task checkpoints, Owner provider switch, epoch, revalidation, budget preservation, outage handling |
| B-18 | Profile versions and stale flags; settings change proposals |
| B-19 | Backup drain lock, backup/verify (age), restore with quarantine, per-company release (F-06) |
| B-20 | Full export, offboarding, custody status, post-removal denial |

Built on `dev/sprint-03` (PR #9) as `dev/sprint-04` without waiting for its review; PR #9 findings are corrected on both branches as needed. Builder interpretation, stated for the Owner: "B-12 onward" is the development items B-12…B-20, ending at the B-21 consolidated independent review gate. B-22 (P2 runbook), B-23 (stretch) and the Cloudflare Worker are not in this packet.

## 2. Controls and conditions

Unchanged from TFAI-DEC-MVP-DEV-06C §2–§3: proportionate controls; ChatGPT reports blocking findings only; synthetic data only; CAD 0; no paid AI calls; no merge to `main`, deployment, publication or CI dispatch without separate explicit authorization.

## 3. Status

| Item | Status |
|---|---|
| DEV-06D (B-12…B-20) | AUTHORIZED |
| Cloudflare Worker, B-22, B-23 | NOT_AUTHORIZED (next decision) |
| Production deployment, real client data, paid services | NOT_AUTHORIZED (separate decision) |
