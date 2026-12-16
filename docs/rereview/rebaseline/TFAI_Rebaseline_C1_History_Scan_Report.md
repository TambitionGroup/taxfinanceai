# TaxFinanceAI — Re-baseline C-1: History Scan Report

| Field | Value |
|---|---|
| Document ID | TFAI-RB-C1-001 |
| Revision | 1.0 (2026-12-16) |
| Executor | Claude (builder). Builder evidence, not independent verification |
| Plan step | C-1 of TFAI-RB-03 (approved by the Owner 2026-12-16, decision D-01) |
| Result | No credential and no real client or financial record found. Two classes of production identifiers found in history; the Owner decided on 2026-12-16 to keep them in private history and merge (§4) |

This report names commits and files but never repeats an identifier it found.

## 1. Scope

Every non-merge commit reachable from these heads, as they stood at 2026-12-16 10:05 UTC before any merge:

| Head | Branch | Commit |
|---|---|---|
| `main` | `main` | `554159c` (tag `v0.1.0-phase1`) |
| PR #17 | `docs/rereview-stage2-architecture` | `b7e5caa` |
| PR #16 | `docs/brs-rereview-stage1-baseline` | `88db64e` |
| PR #15 | `qa/brs-rereview-stage1` | `4decd5f` |
| PR #13 | `docs/phase1-golive-completion` | `04a66b9` |
| PR #12 | `docs/engineering-knowledge-20261203` | `272d1ca` |

Totals: 233 non-merge commits, 633,447 added lines. A second pass covered the commits of the branches to be archived that are not on `main` (`qa/sprint-01` 2 commits, `docs/real-use-issue-log` 1, `qa/brs-rereview-stage1` 1): 4 commits, 425 added lines, no finding other than the Owner's GitHub handle in links.

No binary file was added in the scanned range (`git log --numstat` shows none).

## 2. Method

`git log -p --no-color --no-merges --unified=0` over the heads; every added line was matched against the patterns below; every distinct match was reviewed by hand and classified.

| Pattern class | What it looks for |
|---|---|
| Credentials | private key blocks; AWS, GitHub, Google API, Google OAuth secret and client, `sk-` style, Slack and Telegram tokens; JWTs; PostgreSQL URLs with a password; assignments to password, secret, token, API key, client secret with a literal value |
| Workspace identifiers | Neon endpoint hosts and project IDs (`word-word-8 digits`); Google Drive URLs and bare Drive-style IDs; Apps Script deployment IDs |
| Personal and financial data | e-mail addresses; SIN-like numbers; CRA business numbers; card-like numbers (Luhn-checked); account-like numbers near account words; the Owner's names and organization name |

The scanner is `scan.py` in the builder's scratch area (not committed); its pattern list is the table above.

## 3. Results

| Class | Matches | Classification |
|---|---|---|
| PostgreSQL URL with password | 47 | All placeholders (`user:pass@host`, `USER:PASSWORD`, `<pw>`), shell or Python variables, local test clusters, the documented CI example password, or third-party library documentation under `worker/node_modules/` (committed in `f6797b5`). No real credential |
| Secret assignments | 78 | Code that reads a secret from configuration or a variable, synthetic test values (`synthetic`, `irrelevant-password`), and library code. No literal credential |
| `sk-` keys | 2 | `sk-SYNTHETIC-CANARY-SECRET-0001`, a synthetic canary in a test and a review request |
| Card-like numbers | 543 | UUID fragments in evidence files and the standard test card `4111111111111111`. No real card |
| Account-like numbers | 43 | Run labels in evidence CSVs and the synthetic account `000123456789` in tests |
| E-mail addresses | 666 | Synthetic domains (`synthetic.invalid`, `example.test`, `example.com`) and third-party maintainers in `node_modules` licenses. No client or Owner address |
| Drive-style IDs | 269 | UUIDs, Git SHAs and package-lock integrity hashes. No Drive ID; no Drive URL in any added line |
| Neon project IDs | 5 | 2 real project IDs in `de64c98` (finding F-1); 3 false positives (branch names) |
| Names | 2,714 | The Owner's GitHub handle in links to the former repository `walter-luo/taxfinanceai` and in review metadata; the organization name `TambitionGroup`; the Owner's first name as a role label; the Owner's company legal name once, in independent review record `TFAI-RR-S3-REV-003` (a branding directive) |
| Other production identifiers found by reading the PR #13 files | — | Finding F-2 |

## 4. Findings and dispositions

| ID | Finding | Where | Disposition |
|---|---|---|---|
| F-1 | The Neon project ID of the **production** database and the project ID of the synthetic Stage 3 QA project | Commit `de64c98`, files `docs/rereview/stage3/TFAI_Stage3_Feasibility_Results.md` and `docs/rereview/stage3/results/V-14_neon_free_tier.md`. Removed from the files in `28ff80b`; present only in history | Owner decision 2026-12-16 10:08 UTC: accept and merge; keep in private history; no history rewrite (a rewrite would change the commits cited by the review records, and GitHub keeps pull request refs regardless) |
| F-2 | Two OAuth client IDs of the production Worker (dynamic client registrations of AI hosts) | Commit `e009085`, files `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md` and `docs/golive/TFAI_Phase1_Known_Issues.md` (KI-16) | Same Owner decision. Redacted from the current files in `e0abbd4` before PR #13 was merged; present only in history. The IDs remain in the Operator audit log |
| F-3 | The production Worker host name | On `main` before this re-baseline (first in `cc646ec`): runbook steps, operations setup guide, two build or evidence notes | Kept: it is the public, OAuth-protected endpoint the Owner enters in the AI hosts; it grants nothing by itself. Recorded here so that the Owner can decide otherwise |
| F-4 | The Google Cloud project name of the Drive OAuth client, the synthetic test company's UUID, two offboarding IDs | PR #13 files (KI-02, KI-04, KI-08, KI-16, completion record) | Kept: identifiers of synthetic objects or configuration names needed by the known-issue workarounds; no access follows from them |

None of these is a credential. Access to the Neon projects, the Worker and the Drive OAuth client requires the Owner's accounts.

## 5. Erratum to TFAI-RB-03

TFAI-RB-03 (C-1 and D-01) said that commit `de64c98` names the synthetic QA Neon project. It also names the production Neon project ID (F-1). The Owner was told on 2026-12-16 before any merge of PR #17 or PR #13 and decided as recorded in §4.

## 6. Merges that followed

| Step | PR | Result |
|---|---|---|
| C-4 | #12 | Merged, merge commit `b4f2a26` |
| C-1 | #13 | Redaction commit `e0abbd4` |
| C-2 | #17 | Retargeted to `main`, merged, merge commit `c1da919`; PR #16 was marked merged by GitHub because its head `88db64e` became reachable |
| C-3 | #15 | Closed without merge; its review record `TFAI-RR-S1-REV-001` is on `main` as the stored copy `docs/reviews/independent/TFAI-RR-S1-REV-001.md` (byte-identical body) |
| C-4 | #13 | Merged, merge commit `09e0fac` |

After the merges no file on `main` contains an identifier of F-1 or F-2 (`git grep` on `09e0fac`).

## 7. Limits

Pattern scanning finds what its patterns describe. A real name or number written in an unusual form would not be found. The scan covered added lines, which include every byte that ever entered the scanned history as text.
