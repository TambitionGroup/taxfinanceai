# Technology knowledge

| ID | Technology | Historical selection and qualification |
|---|---|---|
| TFAI-TECH-001 | Python 3.12 (3.12.3 reported) | Local engineering/test tier. |
| TFAI-TECH-002 | Django 5.2.19 LTS | Historical MVP stack; H-1 supersedes production web tier. |
| TFAI-TECH-003 | PostgreSQL 17 (17.12 reported), psycopg 3.3.9 | RLS/functions/locking/integrity; repackaged server binaries not official PGDG. Local builder reports do not prove managed or official environment parity. |
| TFAI-TECH-004 | pypdf 7.2.0 | Historical searchable-PDF extraction; H-1 removes server-side production parser. |
| TFAI-TECH-005 | pytest 9.2.0 | Historical local regression runner. |
| TFAI-TECH-006 | Docker/Compose, version UNKNOWN | Pull blocked by network allowlist; Compose NOT_TESTED, optional cases skipped. |
| TFAI-TECH-007 | Cloudflare Worker/MCP/OAuth | H-1 thin adapter; actual deployed version/qualification UNKNOWN. |
| TFAI-TECH-008 | Neon PostgreSQL 17 | Selected managed target; independent managed qualification not established. |
| TFAI-TECH-009 | Cloudflare R2 | Historical H-1 selection removed under H-2. |
| TFAI-TECH-010 | Google Drive/OAuth | H-2 selected custody; fake API tests not live qualification. |
| TFAI-TECH-011 | Git/GitHub | Durable review exchange; current docs readback is not proof of protection or CI. |
| TFAI-TECH-012 | Claude, ChatGPT/Codex | Assigned engineering roles; specific historical model versions UNKNOWN. |

Sources: [main README](https://github.com/walter-luo/taxfinanceai/blob/de501b60ce56d5e2763d441248cd9a26b89ecf10/README.md), [environment](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/ENVIRONMENT.md), [H-1 decision](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-ARCH-H1.md), [DEV-06G](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06G.md). Historical versions are not current production measurements.
