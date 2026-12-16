# TaxFinanceAI — Builder response to delta verification TFAI-RR-RB-001-DV-001

| Field | Value |
|---|---|
| Document ID | TFAI-RR-RB-001-DV-001-RESP |
| Date | 2026-12-16 |
| Review answered | TFAI-RR-RB-001-DV-001, delta verification of PR #19 at `1be7dfcd2d64fbeb4b6ac2029d2dc43996d8aceb` (verdict CHANGES_REQUIRED: 9 VERIFIED, 3 PARTIALLY_VERIFIED; new findings RB-DV-001 BLOCKING, RB-DV-002…004 MAJOR, RB-DV-005 MINOR) |
| Scope | Functional design and acceptance criteria only (OD-071). Requirement texts, release assignments and the architecture are unchanged |
| Prepared by | Claude (builder). This is builder evidence, not independent verification. Every finding below is CORRECTED by the builder and OPEN for a blocking-focused delta verification |
| Commit | The commit that adds this file on branch `docs/rebaseline-v1` (PR #19) |

## 1. Disposition of the new findings

| Finding | Severity | Check of the claim | Correction | Where |
|---|---|---|---|---|
| RB-DV-001 | BLOCKING | Confirmed. TFAI-BDR-S3-001 §4 step 5 encrypts TFAI-BACKUP-3 parts with `pgp_pub_encrypt_bytea` under the registered key and writes `.pgp` files; §8 holds the OpenPGP key pair; §7 names TFAI-BACKUP-2 (age) as the attended fallback. FSD FU-33 (b) step 2 said "age-encrypted parts": a builder error | FU-33 (b) step 2 names the OpenPGP TFAI-BACKUP-3 parts and manifest; step 3 names the offline OpenPGP private key (BDR §8), the TFAI-BACKUP-3 reader and the wrong-key abort; an R0 ZIP or a TFAI-BACKUP-2 set as reset basis is refused with new code `E-BK-FORMAT`; FU-7 and FU-8 name the format, the key and the fallback's limit; a WP-09a implementation order keeps the clearing step unwritten until backup, decryption, isolated restore, per-company comparison and the fail-closed negatives pass on synthetic data | FSD FU-7, FU-8, FU-33 (b), FU-21; criteria OPS-015, OPS-016, OPS-003 (key wording only) |
| RB-DV-002 | MAJOR | Confirmed. The AI-021 and AI-022 criteria tested a lease; FD-S3 §7 (OD-050) has none. The requirement texts use lease words for the outcome | AI-021 and AI-022 criteria now test the FD-S3 §7 task write control: version check under the task row lock, lazy timeout committed as a result, `E-TASK-CONTEXT-REQUIRED`, detach bump on switch, both race orders, `TASK_STALE_REJECTED` audit. FU-6 states how the lease-worded outcome is met in R1 and that leases belong only to the conditional R6 runtime | FSD FU-6; criteria AI-021, AI-022 |
| RB-DV-003 | MAJOR | Confirmed. OPS-014 (R1a) required the FU-12 instruction Doc round trip, which is R1b WP-07 | The OPS-014 criterion has an R1a part (MIME type of the rendition, settings rendition from the R1a web view, governance files in Markdown, YAML import gone; negatives: no rendition of a pending version, a hand edit of the rendition changes nothing) and a separately labelled R1b part (FU-12 instruction Doc import and its negatives), stated as not an R1a exit test. The release of OPS-014 is unchanged | Criterion OPS-014 |
| RB-DV-004 | MAJOR | Confirmed. N2 and N5 relied on `appProperties` and a hash stored in them, which anyone with Drive write access can rewrite consistently | New K3 export receipt (`agent_native_export_record`, append-only, RLS) recorded at N3 from the bytes the export call returned. N2 reuses only receipted artifacts; `appProperties` only locate files. N5 compares with the receipt. N6 accepts an artifact only if it equals its receipt, else `E-EXPORT-UNANCHORED`. Tests add the self-consistent substitute (replaced after the receipt, planted before the first export) and the interruption between Drive write and receipt. Re-export-and-compare is not used because export byte stability is not shown [INFERENCE; D.4]. Residual risk stated: a compromised agent credential could record a false receipt | FSD FU-25 item 3, FU-21, D.4; criterion INT-018 |
| RB-DV-005 | MINOR | Confirmed. The OPS-001 scan covered the whole guide, which must contain the recovery CLI | The guide marks each section ROUTINE or EXCEPTIONAL. The no-shell scan applies to ROUTINE sections; EXCEPTIONAL sections (recovery runbook, `tfai-recover verify-company`) must state their separate authorization; an unmarked CLI step fails. FU-33 (b) step 3 is labelled EXCEPTIONAL | Criterion OPS-001; FSD FU-33 (b) |

## 2. Partially verified findings of TFAI-RR-RB-001

| Finding | Remaining gap named by the reviewer | Now |
|---|---|---|
| RB-REV-003 | Native-export reuse without provenance | Corrected by RB-DV-004 |
| RB-REV-004 | Backup format contradiction | Corrected by RB-DV-001 |
| RB-REV-008 | AI-021/AI-022 and OPS-014 oracles; OPS-001 overbroad | Corrected by RB-DV-002, RB-DV-003 and RB-DV-005 |

## 3. Points for the Owner

1. The two interpretations of review §D stay open for the Owner: INT-002 "where the format allows" (builder reading: deterministic K3 parser only for CSV, text and XLSX-derived CSV) and BNK-003 "clears" (builder reading: cleared from the open items, not resolved).
2. RB-DV-004 residual risk: the export receipt does not protect against a compromised K4 agent credential. This is stated, not accepted by the builder.
3. A new D.4 item: whether repeated Drive exports of one version are byte-identical. The design does not depend on it.

## 4. Builder checks at this commit

- `python3 tools/rebaseline/rebaseline_v1.py`, then `--check`: all outputs up to date.
- Register compared with `1be7dfc`: 421 rows; only the `Acceptance_Criteria` column changed, on 8 rows (AI-021, AI-022, INT-018, OPS-001, OPS-003, OPS-014, OPS-015, OPS-016).
- Criteria CSV: 145 rows, each with `Pass` and `Negative:`; no R1 criterion tests a lease.
- History scan of the added lines: see the PR body.

## 5. Suggested blocking-focused delta

Recheck RB-DV-001 to RB-DV-005 against FSD FU-6, FU-7, FU-8, FU-21, FU-25 item 3, FU-33 (b), D.4 and the 8 criteria above, plus `--check` at the new head. Nothing else changed.
