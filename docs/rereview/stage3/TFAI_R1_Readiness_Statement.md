# TaxFinanceAI — R1 Readiness Statement

| Field | Value |
|---|---|
| Document ID | TFAI-R1-RDY-001 |
| Revision | 0.1 (2026-12-12) |
| Prepared by | Claude (builder). This is the builder's statement, not an independent acceptance |
| Basis | FD-S3-001 rev 0.6; TFAI-BDR-S3-001; response to TFAI-RR-S3-CODEX-001; R1 work-packet plan; register rev 0.9; directive register rev 0.9 |

## 1. Statement

The R1 functional design is complete enough to start coding at WP-00, under the Owner's coding authorization, which the Owner gives after moving the repository to its new organization (OD-057). Every R1 requirement (127) has a design reference and a work packet. The four blocking findings of the independent review are answered in design; two of them (backup privileges, restore identity) are also exercised by the builder on synthetic data. Nothing here is independently verified, deployed or accepted.

## 2. Conditions for starting coding

| # | Condition | State |
|---|---|---|
| 1 | Repository moved to the new organization and added to the project | Waiting for the Owner |
| 2 | Owner's R1 coding authorization naming the first packets (recommended: WP-00, WP-01, WP-09a) | Waiting for the Owner |
| 3 | Project instructions and repository `CLAUDE.md` updated from the DEV-06A/Django text to the R1 baseline (they still name Django and DEV-06A) | To do in WP-00, with the Owner's authorization |
| 4 | Owner's look at the PWA prototype before WP-08 | Prototype delivered; comments open |
| 5 | Owner's Google account step for the QA K4 script before WP-02 / WP-09a K4 parts | Planned |

## 3. Findings

| Group | Count | State |
|---|---|---|
| Cancelled by the Owner | 2 (CX-01, CX-02) | Recorded OD-052, OD-053 |
| Blocking | 4 (CX-03…CX-06) | Closed in design; CX-05, CX-06 with builder evidence V-19 |
| Major | 11 (CX-07…CX-17) | Closed in design |
| Minor | 1 (CX-18) | Closed |
| Earlier open reviewer items | S2R1-03, S3R1-01 | OPEN until the independent drill (WP-09b) |

## 4. Evidence available now (builder, synthetic)

V-01…V-10 and V-14 as in feasibility results rev 0.5; V-19 run 7 PASS (backup roles, rotation with one Neon set, interruption, lost notice, revoke, restore with reinitialization), runs 1–6 FAIL kept; prototype rendered at phone and desktop widths with no script errors.

## 5. Open verification items (not blockers for starting WP-00)

| Item | Packet |
|---|---|
| V-19 mechanism on Neon with real K4 and Drive; K2 secret isolation; real storage, time and egress figures | WP-09a |
| Wake-up limits, one-off trigger delay, simultaneous executions (V-18) | WP-02 |
| Two-host handoff and instructions delivery (V-17) | WP-07 |
| PWA installation, contrast, storage after logout (V-16) | WP-08 |
| Full 18-step drill, RPO and RTO, independent execution (OD-040) | WP-09b |
| `log_parameter_max_length_on_error` setting on Neon for the application roles | WP-01 |
| R0 baseline record (4 failures at the tag) repaired by a clean run | WP-00 |

## 6. Uncertainties

- Neon Free limits are taken from the vendor page and project metadata on 2026-12-12; they can change and are re-read before deployment. The 1 GB storage and 5 GB egress figures bound the installation size that the nightly backup supports without the attended fallback.
- Apps Script consumer quotas (6 min per run, 90 min per day of triggers) bound intake throughput (about 1 GB of verified files per day by V-01).
- The dependency walk cost and the reconciliation passes are designed for one operator's volumes; WP-03 and WP-10 measure them.

## 7. Recommendation

Start R1 coding with WP-00, WP-01 and WP-09a as soon as the repository move and the coding authorization are done. Keep the backup and recovery work early, as planned, so every later packet is covered by restore tests. Do not start WP-08 before the Owner has looked at the prototype.
