# TFAI-FD-MANIFEST-003 — Document integrity manifest, functional design 0.3

| Field | Value |
|---|---|
| Date | 2026-11-26 (America/Toronto) |
| Author | Claude. Integrity record only; not an approval. |
| Branch | `design/fsd-mvp-0.3`, created from main `e7a486a496b2aaf999681bf8e2f2c52094517005` |
| Revision | 0.3 revision 3 (corrections per TFAI-MVP-REV-CHATGPT-002, -003 and -004). Previous reviewed heads: `205d528721e99f5e56560bb384ded4f491466432` (REV-002), `529d0696276da703421206fc31a0752ee428da46` (REV-003), `b250b57579f842de57e9a2bfbcfba0fa2226c40f` (REV-004) |
| Output commit | Recorded in the pull request description and the PR comment for this revision (a file cannot contain the hash of the commit that adds it). |

## 1. Source commits

| Role | Ref | SHA |
|---|---|---|
| Design branch base (current main) | `main` | `e7a486a496b2aaf999681bf8e2f2c52094517005` |
| Approved BRS / Architecture registration (reviewed head) | PR #3 `docs/mvp-baseline` | `f32ba1460d62648126b8d1f30b62e5973e8d7ef8` |
| Previous PR #3 reviewed head | — | `493febea7337cae22898a879c8e6173c052645ce` |
| Independent QA checkpoint and CP-02 findings | `qa/sprint-01` | `e1bc2458c0597becf39e94c781774e17c6912433` (checkpoint blob `48228ab680f00c9374d2193d14f4af16ff870164`; findings CSV blob `bdf2af06f9a0a40b316925f9c686e7a18b104087`) |
| Implementation (PR #1 source) | `dev/sprint-01` | `73f9f489c17d0e8a7d3b33d28863edb61483aefe` |
| Builder-tested product tree | replay of sanitized `14cce8253890…` | `e36c5bdf65aa4a2df210d8f3afc121b5aeb8e848` (product paths identical to main) |

## 2. Governing source hashes (unchanged; not modified by this PR)

| Document | SHA-256 |
|---|---|
| BRS MVP 0.2 (`docs/requirements/…` at `f32ba14`) | `18c84e4cec94cbaea229efca73bad0df867508f6875bde28ebd0648db6d241ce` |
| Architecture MVP 0.2 (`docs/architecture/…` at `f32ba14`) | `b68bc8fd6e26fe22bd7412ec4fcfdc1d0e87bf1c1a94d8e458f1c552bc2a1876` |
| Baseline record v1.1 (`docs/MVP_BASELINE_RECORD.md` at `f32ba14`) | `687c31acf221fa9f1eb9daea0a51d67f8db03bc3c4e4cfa033aa3526ec983830` |
| MVP scope ZIP (private) | `54e3021e59ee88eda42d380424c20a34ae632a005f1f809cb897b46668da55d2` |
| CR-MVP-001 0.2 (private) | `f60e2a287962b52499e204ae366eea35a27548e90b988c1ebe8c501ee7f4f95b` |
| Requirement disposition 0.2 (private; byte-verified by Claude) | `7beea9e4714a0ff8fb3a73107ab08a3cb8015d5c39a31f7cd17014a988f0c285` |
| Original AT disposition 0.2 (private; byte-verified by Claude) | `d6c38c257e0248c38d8a36168884d328d30838470b0f00afe781817065132c31` |
| MVP acceptance test definitions 0.2 (private) | `17c2f793f4f7caa2fc51eaf36b6a908496f96fd8157e931b5c3132dace923bc9` |
| BRS Review-08 (private, historical) | `82bf7bb4f0c98ece870c20dcf57aba5ded7cd92e2bb41628630fdf75420114a9` |

## 3. Predecessors (unchanged, retained in place)

| File | SHA-256 |
|---|---|
| `docs/TFAI_FSD_MVP_0.2_Candidate.md` | `fa78deedc119b0632304e427067bce05d9363e52f8234d257678fe4553a98de3` |
| `docs/TFAI_RTM_MVP_0.2_Candidate.csv` | `3bf010e1d8d313a10a29d54c443aa35cd6ae26cd0f417553b2370282544a952b` |
| `docs/TFAI_TEST_MVP_0.2_Candidate.csv` | `cfca4254530cb94cf607c840ddd0e29ad06132cf6bdbb445c76b61cd0ea8cc9d` |
| `docs/TFAI_F01_F02_Correction_Contract.md` | `40de12dbe0cb469868bd4fd64a96976e06f8ff2f5371e88c532a924ae461e06e` |

## 4. Outputs (this PR)

| File | Bytes | SHA-256 |
|---|---|---|
| `docs/TFAI_FSD_MVP_0.3_Candidate.md` | 122374 | `fd25eb322bf839966abbefe3885db84c119ae5dbf2d33a9f7c2cb754672258ee` |
| `docs/TFAI_RTM_MVP_0.3_Candidate.csv` | 75741 | `55756852c772f910476c0901eeeef002a8ecc2fc9acf86d746a86b3fc060a84b` |
| `docs/TFAI_TEST_MVP_0.3_Candidate.csv` | 69582 | `c1331c8b56937813672d76eea041f34f9427b224985ce41074fcb67f228bb4f7` |
| `docs/TFAI_Backlog_MVP_0.3.md` | 12674 | `13bd5fe81a57d662f61aad3c2a17fcb81797e6079229bb2d192e795350f21042` |
| `docs/design/TFAI_FD_0.3_Design_Change_Record.md` | 20973 | `e3fd29b332be30f883c872509f520880880dea0588e7d505974c7a637906c10e` |
| `docs/design/derivation/build_rtm_test_0_3.py` | 64898 | `870c159f2cd8be334efb5dff844371ca637302092a7adef32bb71f667061e591` |
| `docs/reviews/TFAI-MVP-REV-CLAUDE-004_PR3_Delta_Review.md` | 7028 | `9a87ec178623e03237021d11445a8d698fd22f7b9ccbb2dae2a88ccbe03c3b91` |

This manifest (`docs/design/TFAI_FD_0.3_Manifest.md`) is the eighth file; its own hash is in the PR description.

Machine-checkable form (run from the repository root: `sha256sum -c`):

```
fd25eb322bf839966abbefe3885db84c119ae5dbf2d33a9f7c2cb754672258ee  docs/TFAI_FSD_MVP_0.3_Candidate.md
55756852c772f910476c0901eeeef002a8ecc2fc9acf86d746a86b3fc060a84b  docs/TFAI_RTM_MVP_0.3_Candidate.csv
c1331c8b56937813672d76eea041f34f9427b224985ce41074fcb67f228bb4f7  docs/TFAI_TEST_MVP_0.3_Candidate.csv
13bd5fe81a57d662f61aad3c2a17fcb81797e6079229bb2d192e795350f21042  docs/TFAI_Backlog_MVP_0.3.md
e3fd29b332be30f883c872509f520880880dea0588e7d505974c7a637906c10e  docs/design/TFAI_FD_0.3_Design_Change_Record.md
870c159f2cd8be334efb5dff844371ca637302092a7adef32bb71f667061e591  docs/design/derivation/build_rtm_test_0_3.py
9a87ec178623e03237021d11445a8d698fd22f7b9ccbb2dae2a88ccbe03c3b91  docs/reviews/TFAI-MVP-REV-CLAUDE-004_PR3_Delta_Review.md
fa78deedc119b0632304e427067bce05d9363e52f8234d257678fe4553a98de3  docs/TFAI_FSD_MVP_0.2_Candidate.md
3bf010e1d8d313a10a29d54c443aa35cd6ae26cd0f417553b2370282544a952b  docs/TFAI_RTM_MVP_0.2_Candidate.csv
cfca4254530cb94cf607c840ddd0e29ad06132cf6bdbb445c76b61cd0ea8cc9d  docs/TFAI_TEST_MVP_0.2_Candidate.csv
```

## 5. Review evidence referenced

| Evidence | Location |
|---|---|
| TFAI-MVP-REV-CLAUDE-003 (PR #3 review at `493febe`) | https://github.com/walter-luo/taxfinanceai/pull/3#pullrequestreview-6074301213 |
| TFAI-MVP-REV-CLAUDE-004 (PR #3 delta review at `f32ba14`; body identical to `docs/reviews/…`) | https://github.com/walter-luo/taxfinanceai/pull/3#pullrequestreview-6074708813 |
| CP-02 interim review and findings QA-S01-001…010 | `qa/sprint-01` at `e1bc245`: `governance/evidence/sprint-01-cp02-interim-review.md`, `governance/evidence/sprint-01-cp02-findings.csv` |
| TFAI-MVP-REV-CHATGPT-001 (F-01…F-08) | private project record (hash `39d617ef…` per TFAI-DEC-MVP-DEV-06A §2) |
| TFAI-MVP-REV-CHATGPT-002 (functional design review at `205d528`; CORRECTIONS_REQUIRED) | https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6075316877 |
| TFAI-MVP-REV-CHATGPT-003 (focused delta review at `529d069`; D1–D5) | https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076358894 |
| TFAI-MVP-REV-CHATGPT-004 (focused delta review at `b250b57`; D2-R, D4-R) | https://github.com/walter-luo/taxfinanceai/pull/5#pullrequestreview-6076497270 |
| TFAI-DEC-DEVOPS-002 (O-1 disposition) | `governance/decisions/TFAI-DEC-DEVOPS-002.md` on main |
