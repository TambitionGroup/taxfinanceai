# TFAI-DEC-MVP-DEV-06F: original custody in the Owner's Google Drive, deployment hardening and governance changes

Version: 1.0
Status: APPROVED (Product Owner decision)
Date: 2026-11-30 (America/Toronto)
Classification: PRIVATE

**Authority.** The Product Owner decided these points in the TaxFinanceAI project conversation on 2026-11-30 between 19:02 and 20:43 America/Toronto. This record transcribes the decisions; it is not a new approval and not a cryptographic signature. The Owner's words are quoted in the original Chinese with an English rendering.

**Related records.** TFAI-DEC-MVP-ARCH-H1 (amended here, §3), TFAI-DEC-MVP-DEV-06E, the Balnexa data folder convention (`walter-luo/balnexa` `docs/s4/Data_Folder_Convention.md`, read-only reference at `eea42d5`).

## 1. Trigger

Deployment stopped at runbook §3: Cloudflare R2 cannot be enabled without a payment method, and R2 has no hard spending cap. The Owner refused that exposure:

> "绑卡就变成上不封顶，Cloudflare变了条款我都不记得，不接受。" (19:02)
> *A card on file means unlimited liability, and I would not notice if Cloudflare changed its terms. Not accepted.*

## 2. Decisions

| ID | Decision | Owner's words |
|---|---|---|
| D-01 | No component may require a payment method. Every cloud service runs on a free tier whose overrun is refused, never billed. R2 is removed from the architecture. | "不接受" (19:02) |
| D-02 | **Option B:** originals stay in the Owner's Google Drive, following Balnexa. TaxFinanceAI keeps references, metadata and the data read from them, not the bytes. | "我选B方案" (19:14) |
| D-03 | Folder roles: the Owner writes `20-Inbox` only and never touches the AI-managed folders. The AI copies originals into the AI-managed folders and keeps the processing state; it does not clean, move, rename or delete anything in `20-Inbox`. | "原件要处理完移到AI管理的目录，我只会动Inbox，不会动AI管理的目录" (19:17); revised to "AI 复制和管理已读、不清理 Inbox" (19:24) |
| D-04 | Research and design Drive protection (content restriction, viewer-only sharing, version retention) together with use-time integrity checks. | "你研究有没有保护Drive的方法" (19:14) |
| D-05 | Compare the architecture with Balnexa and close the differences early (design note §5). | "再研究你的架构和Balnexa还有什么不同，早预防" (19:17) |
| D-06 | Owner approval is available **both** in a web application served by the Worker **and** in the Claude conversation (MCP). | "10，12也按Balnexa的方案做" (19:24), then "Claude 在对话里也能批准" (19:28) |
| D-07 | The instance carries a data class (`synthetic` or `real`) as Balnexa does; real data needs a separate gate. | "10，12也按Balnexa的方案做" (19:24) |
| D-08 | Dynamic client registration (DCR) is limited to **20 per day** per instance. | "是，就提升到20" (19:28) |
| D-09 | All of the above is final; the design changes accordingly. | "全部决定了，只好改了" (19:29) |
| D-10 | After the Owner merged PR #11 into `dev/sprint-04` (2026-12-01 00:48 UTC), work continues on `dev/sprint-04` through PR #10; `dev/sprint-05` is retired. Review prompts point to PR #10. | "这2 点按你的建议" (19:52) |
| D-11 | The Google Drive connector's capabilities are taken from the earlier projects' recorded tests and are not re-tested. The builder and the reviewer may **read** `walter-luo/balnexa`, `TambitionGroup/zos-agent-MPBSDP`, `walter-luo/open-personal-health` and `walter-luo/personal-ai-assistant` as references. | "Drive 的连接器的能力根据其他项目的测试结果，不重测，授权只读仓库Balnexa，zOS Agent MPBSDP，OPH，Peronal AI" (19:52) |
| D-12 | **H2-B06, Owner risk acceptance.** Approval in the Claude conversation stands without a separate human-confirmation proof: the Owner's authenticated Claude conversation is accepted as evidence that the Owner approved. The reviewer's blocking finding H2-B06 is overridden by this decision, not resolved; the residual risk (an approval call induced by untrusted document content) is accepted by the Owner. The builder keeps the exact version/hash binding, the summary-before-call rule and the `APP`/`MCP` audit channel. | "B06：能用Claude对话就能证明是我，对话批就可以" (20:13) |
| D-13 | **H2-B09: option A.** The missing independent backup of Drive evidence is accepted only while no real data exists; an Owner-controlled independent backup with a tested restore is required before real data. | "B09：A" (20:13) |
| D-14 | **No synthetic trial phase.** The design targets real data directly; there is no trial with a stop date. H2-B11 is therefore resolved by a compliant design (Google's published agent-access rules, data retention), not by a time limit. | "B11：直接用真实数据，不要搞测试方案" (20:13) |
| D-15 | Sequencing: the design targets real data, but the first real data enters only after (1) H-2 is implemented, (2) the blocking findings of REV-014, REV-015, REV-016 and REV-017 (except H2-B06, D-12) are closed by independent review, and (3) the Owner-controlled independent Drive backup with a tested restore exists (D-13). | "同意这个顺序" (20:15) |
| D-16 | From TFAI-MVP-REV-CHATGPT-019 on, review requests and review records are exchanged **through the pull request**: the builder posts the request as a PR comment; the reviewer's record is posted on the same PR; the builder stores it verbatim with the comment link. Procedure: `docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md`. | "后面审核要通过PR交换信息" (20:43) |

## 3. Amendment to ARCH-H1

ARCH-H1 §1–§2 (R2 presigned upload and download; the Worker verifies the stored object's bytes before `source_register`) is superseded by the design note `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` once that note passes independent design review. Until then nothing in the code changes and the deployment remains stopped after runbook §2 (Neon installed, accounts provisioned).

## 4. Controls unchanged

Synthetic data only; CAD 0; no paid AI calls; no merge to `main`, no CI, no production go-live without separate authorization; independent review before acceptance; the builder never marks its own work accepted.
