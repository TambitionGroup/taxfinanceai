# Re-review Stage 3: functional design and feasibility (PROPOSED, in progress)

Documents and verification spikes only. Synthetic data only. No product code, migration, deployment or production change.

| Path | Content |
|---|---|
| `TFAI_Functional_Design_S3.md` | Functional design of R1 (FU-1…FU-23), rev 0.6 after the independent review TFAI-RR-S3-CODEX-001 and OD-052…OD-057 |
| `TFAI_Stage3_Feasibility_Results.md` | V-01…V-19 results, findings, open items, free-tier facts, rev 0.6 |
| `db_probe/` | Database spike (V-03, V-07, V-08, V-09), backup/restore spike v1 (superseded), v2 owner-role restore (`restore_probe_v2.py`) and v3 with transactional sequences, full target-state comparison and backup-role grants (`restore_probe_v3.py`, V-10) |
| `apps_script_probe/` | Google-side spike for the Owner to run (V-01, V-02, V-04, V-05, V-06) |
| `results/` | Raw evidence (Drive identifiers redacted) |
| `TFAI_ReReview_S3_Review_Request.md` | REVIEW-REQUEST TFAI-RR-S3-REV-001 |
| `TFAI_ReReview_S3_REV001_Response.md` | REVIEW-RESPONSE to TFAI-RR-S3-REV-001 |
| `TFAI_ReReview_S3_REV002_Response.md` | REVIEW-RESPONSE to TFAI-RR-S3-REV-002 |
| `TFAI_ReReview_S3_Review_Request_R3.md` | REVIEW-REQUEST TFAI-RR-S3-REV-003 |
| `TFAI_ReReview_S3_REV003_Response.md` | REVIEW-RESPONSE to TFAI-RR-S3-REV-003 and Stage 3 design completion record |
| `TFAI_ReReview_S3_CODEX001_Response.md` | Disposition of every finding of the independent review TFAI-RR-S3-CODEX-001 (CX-01…CX-18) |
| `TFAI_Backup_Disaster_Recovery_Design.md` | TFAI-BDR-S3-001: nightly backup, single Neon set, Drive retention, 18-step recovery from Drive |
| `TFAI_R1_Work_Packet_Plan.md` | TFAI-R1-WPP-001: R1 work packets WP-00…WP-10 |
| `TFAI_R1_Work_Packet_Map.csv` | Every R1 requirement (127) mapped to its FD section and work packet |
| `TFAI_R1_Readiness_Statement.md` | TFAI-R1-RDY-001: coding readiness and the conditions before R1 coding |
| `prototype/` | Static PWA prototype with synthetic data (no backend) |
| `db_probe/backup_probe_v4.py`, `results/V-19_*` | V-19 backup roles, single-set rotation and release (runs 1…7; run 7 PASS) |
