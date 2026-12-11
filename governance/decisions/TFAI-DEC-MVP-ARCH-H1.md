# TFAI-DEC-MVP-ARCH-H1 — Production architecture: serverless MCP (Balnexa pattern)

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-11-26 (America/Toronto)
Classification: PRIVATE
Authority: Product Owner answers in the TaxFinanceAI project conversation, 2026-11-26 afternoon America/Toronto: "上线指正式生产"; "参考Balnexa方式，已运行，没有deployment 服务器"; selection "照 Balnexa，逻辑下沉数据库"; users "我或一个CPA服务多个user，不定义员工". This record transcribes those decisions; it is not a new approval or a cryptographic signature.

## Decisions

1. Production target: formal production (real data), go-live by separate Owner decision at the end of the two-week plan.
2. Runtime: Cloudflare Worker (MCP + OAuth + R2 presign) + Neon PostgreSQL 17 + R2; business rules as PostgreSQL functions; the Worker is a thin adapter. Design: `docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md`.
3. Users: a company Owner, or one CPA serving several client companies. No employee accounts in production (the `USER` role remains in the schema, unused by production tools).
4. DEV-06C (B-05…B-11A) continues on this architecture; the Django web tier is no longer a production deliverable.

## Conditions

- Synthetic data until the go-live decision; CAD 0 within free tiers (any paid plan is a separate Owner decision).
- Creating the Neon project, Cloudflare Worker and R2 bucket, and every deployment, are Owner actions or need explicit Owner authorization at that time.
- Independent review: ChatGPT reports blocking findings only (isolation, financial integrity, authorization).
