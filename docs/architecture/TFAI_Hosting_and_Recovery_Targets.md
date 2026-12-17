# TaxFinanceAI — Hosting locations and recovery targets (NFR-015)

| Field | Value |
|---|---|
| Document | TFAI-ARCH-HOST-001, revision 0.1 (2026-12-16) |
| Prepared by | Claude (builder), WP-01. Builder document, PROPOSED; not independently verified |
| Relation | Companion to Architecture S2 rev 0.3 §7 and the backup and DR design TFAI-BDR-S3-001 §12. Those approved documents keep their bytes (README_DOCS); this page states, in plain terms, where the R1a installation runs and what recovery it promises. The runbook (`docs/runbook/TFAI_Runbook.md` §0) carries the same values for the operator |
| Requirement | NFR-015 (FSD 1.0 acceptance criteria): the architecture and the recovery runbook state the database region, the Worker deployment, the Google Drive location and the RPO and RTO targets; a release record without these values fails its PRE_DEPLOYMENT check (`tools/release_evidence.py`, `hosting`) |

## 1. Where each part runs

| Part | Where it runs | How this was established (2026-12-16) |
|---|---|---|
| Database (K3) | One Neon project per installation, PostgreSQL 17, in one cloud region chosen when the project is created. The production project and the QA project of this installation are both in **AWS US East 2 (Ohio), United States** (`aws-us-east-2`). The region list Neon offers this account has no Canadian region | Neon API, project list and region list, read by the builder (metadata only, no data read) |
| Worker (K2) | Cloudflare Workers Free plan on Cloudflare's global network. No placement is configured (`worker/wrangler.toml` has no `[placement]`), so each request runs "in a data center closest to where the request was received" (Cloudflare, *Placement*, <https://developers.cloudflare.com/workers/configuration/placement/>, updated 2026-12-14). The Worker keeps no business records; its KV namespace holds OAuth grant state only | Cloudflare documentation; repository configuration |
| Google Drive (custody, backups, instance documents) | The Owner's own Google account. Google chooses the storage location. Google Workspace Data Regions let some paid Workspace editions keep Drive file content in "the United States or Europe" (Google, *Google Workspace Data Regions*, <https://knowledge.workspace.google.com/admin/compliance/data-covered-by-data-regions>, updated 2026-12-10); Canada is not offered and the page does not cover personal accounts | Google documentation |

Consequence for the records-location fields (NFR-017, F-024…F-028): with the database in the United States, F-027 (hosting regions) is `OUTSIDE_CANADA` for this installation, and the status view shows "CRA records arrangement required" until F-028 records the arrangement or permission. Whether a given arrangement satisfies CRA is the Owner's and the CPA's decision; the product only records it. For Drive, recording `OUTSIDE_CANADA` is the builder's recommendation, because no Canadian location can be shown.

## 2. Recovery targets

| Target | Value | Basis |
|---|---|---|
| RPO (most data that may be lost) | **24 hours** | Architecture S2 §7; TFAI-BDR-S3-001 §12 (OPS-003): nightly encrypted backup set in Drive. Neon's own history (6 hours on this plan's projects) is a supplement, not a substitute |
| RTO (longest time to working again) | **2 working days** | Architecture S2 §7; TFAI-BDR-S3-001 §12 and its 18-step disaster recovery runbook (§11): a fresh Neon database restored from the Drive set |

Status: these are targets. Until the WP-09a nightly backup runs in production, the real recovery point is the age of the last Owner-run backup (R0 `tfai_backup`). Measured RPO and RTO come from the WP-09b recovery drill (R1b) and are recorded against these targets.

## 3. Release record

Every release record carries the installation's values in `hosting` (`database_region`, `worker_deployment`, `drive_location`, `rpo_target`, `rto_target`). `tools/release_evidence.py check-release` lists each missing or placeholder value as a PRE_DEPLOYMENT gap, so the deployment stays blocked until they are filled in. Values for this installation, as of this revision:

```json
"hosting": {
  "database_region": "Neon aws-us-east-2, AWS US East 2 (Ohio), United States",
  "worker_deployment": "Cloudflare Workers Free, global network, no placement: runs in the data center closest to each request",
  "drive_location": "Owner's Google account; location chosen by Google; not shown to be in Canada",
  "rpo_target": "24 hours",
  "rto_target": "2 working days"
}
```
