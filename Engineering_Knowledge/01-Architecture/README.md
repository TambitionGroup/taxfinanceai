# Architecture knowledge

| Local ID | Decision, alternative and tradeoff | Authority |
|---|---|---|
| TFAI-ARCH-001 | Historical MVP 0.2 modular monolith (Django/PostgreSQL/Compose), bounded scope instead of prior enterprise architecture; earlier requirements retained. Local harness remains relevant. | [Approved baseline](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/MVP_BASELINE_RECORD.md) |
| TFAI-ARCH-002 | H-1 thin Worker/MCP/OAuth, Neon PG17 rules/RLS, initially R2; Django web runtime removed from production. Centralized logic reduces duplicate implementation, concentrates SQL security and test burden. | [Owner decision](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-ARCH-H1.md); [design](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md) |
| TFAI-ARCH-003 | H-2 replaces R2 custody, adds Drive verification/recovery/export, deployment hardening, approval UI and real-data admission; I-1..I-5 authorized synthetic only. | [DEV-06G](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06G.md); [design](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md); [REV-025](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-025.md) |
| TFAI-ARCH-004 | Dual-AI checkpoints: Claude builder, ChatGPT/Codex independent reviewer/tester, Owner acceptance. Manual checkpoint over unattended AUTO. | [DEVOPS](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/DEVOPS.md); [D-16](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md) |
| TFAI-ARCH-005 | Fail-closed version-bound review admission; explicit dispositions and canonical parsing over informal or ambiguous records. Manual legacy adjudication proposed. | [REV-025](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/reviews/independent/TFAI-MVP-REV-CHATGPT-025.md); AEKB ARCH-011 / EV-012 |

Experience provenance includes BOTH platforms for dual-AI design/review records; historical individual model UNKNOWN where not established. No new approval or deployment claim. Detailed alternatives and qualification for remaining decisions require further review.

## Pinned architecture, design and decision source inventory

- [docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md)
- [docs/architecture/TFAI_Architecture_MVP_0.2_Candidate.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/architecture/TFAI_Architecture_MVP_0.2_Candidate.md)
- [docs/design/TFAI_B23_Manual_Provider_Spec.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_B23_Manual_Provider_Spec.md)
- [docs/design/TFAI_C01_Lock_Protocol.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_C01_Lock_Protocol.md)
- [docs/design/TFAI_DEV06B_B04_B08_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_DEV06B_B04_B08_Build_Note.md)
- [docs/design/TFAI_DEV06D_B12_B20_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_DEV06D_B12_B20_Build_Note.md)
- [docs/design/TFAI_DEV06D_REV012_Corrections_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_DEV06D_REV012_Corrections_Note.md)
- [docs/design/TFAI_FD_0.3_Design_Change_Record.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_FD_0.3_Design_Change_Record.md)
- [docs/design/TFAI_FD_0.3_Manifest.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_FD_0.3_Manifest.md)
- [docs/design/TFAI_H2_Compliance_Decision_Input.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_Compliance_Decision_Input.md)
- [docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md)
- [docs/design/TFAI_H2_I1_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_I1_Build_Note.md)
- [docs/design/TFAI_H2_I2_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_I2_Build_Note.md)
- [docs/design/TFAI_H2_I3_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_I3_Build_Note.md)
- [docs/design/TFAI_H2_I4_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_I4_Build_Note.md)
- [docs/design/TFAI_H2_I5_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_I5_Build_Note.md)
- [docs/design/TFAI_H2_R22_Corrections_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_R22_Corrections_Build_Note.md)
- [docs/design/TFAI_H2_R23_Corrections_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_R23_Corrections_Build_Note.md)
- [docs/design/TFAI_H2_R24_Corrections_Build_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_H2_R24_Corrections_Build_Note.md)
- [docs/design/TFAI_Lock_Order.json](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_Lock_Order.json)
- [docs/design/TFAI_S03R_Corrections_Note.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_S03R_Corrections_Note.md)
- [docs/design/TFAI_Worker_Design.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/docs/design/TFAI_Worker_Design.md)
- [governance/decisions/TFAI-DEC-DEVOPS-001.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-DEVOPS-001.md)
- [governance/decisions/TFAI-DEC-DEVOPS-002.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-DEVOPS-002.md)
- [governance/decisions/TFAI-DEC-MVP-ARCH-H1.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-ARCH-H1.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06B.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06B.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06C.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06C.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06D.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06D.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06E.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06E.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06F.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06F.md)
- [governance/decisions/TFAI-DEC-MVP-DEV-06G.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-DEV-06G.md)
- [governance/decisions/TFAI-DEC-MVP-FSD-G0-001.md](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/governance/decisions/TFAI-DEC-MVP-FSD-G0-001.md)
