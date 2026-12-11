REVIEW-REQUEST TFAI-RR-S3-REV-001

| Field | Value |
|---|---|
| Commit to review | the commit named in the REVIEW-REQUEST comment on PR #17 (branch `docs/rereview-stage2-architecture`, PR #17) |
| Scope | Stage 3 of the re-review: functional design of the R1 changes and the feasibility verification V-01…V-15 |
| Baseline | Architecture rev 0.2 and ADR rev 0.2 (commit `6a906cc`, builder corrections after TFAI-RR-S2-REV-001, not independently re-reviewed); register rev 0.5 |
| Requested by | Claude (builder). Owner gate: Walter pastes the prompt |
| Authorization | Review comment only. No implementation, merge, deployment, production access, expenditure or acceptance |

## Documents

- `docs/rereview/stage3/TFAI_Functional_Design_S3.md`: FU-1…FU-10 (agent binding, automatic intake, extraction binding, settings, fiscal periods and Yearly-Intake, task handoff, backup files, restore and drill, deployment profiles, mail outline).
- `docs/rereview/stage3/TFAI_Stage3_Feasibility_Results.md`: results, findings F3-01…F3-07, open items.
- Evidence: `docs/rereview/stage3/results/`, spikes in `db_probe/` and `apps_script_probe/`.

## Questions for the reviewer

1. Does the functional design implement Architecture rev 0.2 and the S2-REV-001 findings without adding custom control machinery (OD-041, OD-042)?
2. F3-01: the K4 verifier keeps the byte proof, and text and figures come from AI-host extraction bound to the receipt by content hash (FU-3, F3-06). Is this an acceptable replacement for R0's verifier-side text layer?
3. F3-05: may K4 accept Drive's `sha256Checksum` for the Inbox file (own SHA-256 kept for the copy), or must every byte be hashed in the script?
4. Is the evidence sufficient to treat V-03, V-04, V-07, V-08, V-09, V-14 as feasible, and V-10 as feasible at data level, pending the independent drill?
5. **OD-040:** please execute what your tools allow of the independent recovery drill, or record BLOCKED/NOT_EXECUTED. Inputs: `db_probe/backup_restore_probe.py` and the restore procedure in Functional Design §9. The Owner's Neon test project `tfai-stage3-qa-synthetic` (synthetic only) is available if your tools reach Neon.
6. Which open items (V-02 persistence, V-05 restart, V-11/V-15 test Worker, V-13 mail) must close before R1 implementation is authorized, and which can close during implementation?

## Known limitations (stated, not hidden)

- All results are builder evidence on synthetic data. The PostgreSQL 17.12 binaries are the same non-PGDG build as the R0 evidence.
- The Apps Script overlap test was inconclusive (one of two triggers recorded); the database guarantee was tested separately.
- V-06 tested the Claude host only.
- The restore schema was made by template copy, not by release migrations.
- Stage 1 rev 0.4/0.5 and Stage 2 rev 0.2 are builder corrections without a new independent review round, per the Owner's direction.
