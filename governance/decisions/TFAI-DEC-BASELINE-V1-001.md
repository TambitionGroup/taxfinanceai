# TFAI-DEC-BASELINE-V1-001 — Baseline v1.0 approval and the first R1a coding authorization

Version: 1.0
Status: APPROVED — Product Owner decision
Date: 2026-12-16 (UTC)
Classification: PRIVATE
Authority: Explicit Product Owner decisions in the TaxFinanceAI project, 2026-12-16 (UTC), transcribed below. This record transcribes those decisions; it is not a new approval and not a cryptographic signature.
Related: [TFAI-DEC-REBASELINE-001](TFAI-DEC-REBASELINE-001.md) (decisions D-01 to D-13; OD-071 in §4); pull request [#19](https://github.com/TambitionGroup/taxfinanceai/pull/19).

## 1. Owner messages

| Time (UTC) | Message | Recorded at |
|---|---|---|
| 12:36 | On the question "Approve baseline v1.0 at fa60bab with the recommended readings?", the Owner chose "Approve as recommended" (reply "A"), together with the output of the Owner-run generator check at `fa60bab` (`rebaseline_v1 --check: all outputs up to date`, `exit=0`; Windows, MSYS2 UCRT64, Python 3.12.10) | [PR #19 comment](https://github.com/TambitionGroup/taxfinanceai/pull/19#issuecomment-7770859072) |
| 12:37 | The Owner merged PR #19 into `main` (merge commit `03987cf33b949a29d94c413c26db6e2307ff8305`; its tree equals the approved commit) | PR #19 |

## 2. Approved decision

Baseline v1.0 is approved at exactly the commit below (decision D-03 as narrowed by OD-071: one independent review of the functional design; requirements and architecture were not reviewed again).

| Field | Value |
|---|---|
| Repository | TambitionGroup/taxfinanceai |
| Pull request | [#19](https://github.com/TambitionGroup/taxfinanceai/pull/19) |
| Approved commit | `fa60bab89ff923eccde033ef6009fa2d11fec709` |
| Merged to `main` | `03987cf33b949a29d94c413c26db6e2307ff8305` (2026-12-16 12:37 UTC, by the Owner) |
| Content | Product Master BRS rev 0.9 with requirement register rev 1.0 (421 rows), RTM and acceptance scenarios AT-001…AT-078; Product Capability Map rev 0.6 (derived view); consolidated FSD 1.0 with its acceptance criteria file and the PWA field rule table (FD-S3 rev 0.6 as its Annex B); Architecture S2 rev 0.3 with decision register rev 0.6 and backup and DR design rev 0.1 (entered without a further review, OD-071); Release Roadmap rev 0.7; R1 work-packet plan rev 0.2 and map. The Owner Directive Register (OD-001…OD-071) is a RECORD |
| Independent review | TFAI-RR-RB-001 (CHANGES_REQUIRED at `7bd0fc7`), delta verification TFAI-RR-RB-001-DV-001 (CHANGES_REQUIRED at `1be7dfc`), TFAI-RR-RB-001-DV-002 (ACCEPT_WITH_CORRECTIONS at `fa60bab`) |
| Generator check | `python tools/rebaseline/rebaseline_v1.py --check` exit 0 at `fa60bab`, run by the Owner (not an independent execution) |

The headers of the approved documents keep their PROPOSED v1.0 wording and bytes; `README_DOCS.md` and this record state their status. A different commit, or any later change to these documents, is not covered by this approval and needs its own Owner decision.

## 3. Readings accepted with the approval

1. INT-002: DOCX and PDF are read on the host path with the user's confirmation; the deterministic K3 parser handles only CSV, plain text and the CSV derived from XLSX.
2. BNK-003: the disposition `DISPOSITIONED` clears the open item only and does not resolve the exception.
3. The RB-DV-004 residual risk is accepted: a compromised K4 agent credential could record a false export receipt.
4. RB-DV2-001 (MINOR; repair of a lost or damaged receipted native export) is tracked for the WP-02 detailed design.
5. Drive export byte stability stays a §D.4 verification item before WP-02 coding.

## 4. Coding authorization now in force (D-13)

With this approval, decision D-13 of TFAI-DEC-REBASELINE-001 authorizes the work packets **WP-00** (governance files, OR-13 cleanup), **WP-01** and **WP-09a** of release R1a:

- synthetic data only;
- no production change, no deployment and no new cost;
- one feature branch and one draft pull request per packet; every merge into `main` needs a separate explicit Owner authorization for that pull request.

## 5. What this record does not authorize

Any other work packet (WP-02 onward), any production change or deployment, any paid service, real data, the R1a release, and the merge of any R1a pull request.
