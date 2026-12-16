# Review request TFAI-MVP-REV-REQ-PAT1: phase-1 production acceptance test plan

| Field | Value |
|---|---|
| Requested by | Builder (Claude) for the Product Owner, 2026-12-11 |
| Reviewer | ChatGPT (independent) |
| Pull request | walter-luo/taxfinanceai #13 (`docs/phase1-golive-completion` → `main`, draft) |
| Expected record | `TFAI-MVP-REV-CHATGPT-PAT1`, posted as one comment on PR #13 |

Commit to review: e0090850029b30c33ac862aeda5df95a7632767d

## 1. Scope

Review these files at the commit above:

1. `docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md` (primary).
2. `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md` (context: production state and evidence classes).
3. `docs/golive/TFAI_Phase1_Known_Issues.md` (context: KI-16 to KI-20 are new).

Background (read only if needed): `governance/decisions/TFAI-DEC-MVP-DEV-06H.md`, `docs/runbook/TFAI_Runbook.md` §7 and §8.

The release under test is tag `v0.1.0-phase1` (`554159c`), already deployed with data class `REAL`. This review is about the **plan**, not about the release code.

## 2. Questions

1. **Coverage.** Does the minimum set (plan §3) give enough production evidence for an Owner acceptance of phase 1 on MCP connectivity, authorization, tenant isolation, Drive custody, Owner Gate and auditability? Name any missing test that is necessary, not merely useful.
2. **Safety.** Is any test classed `R` or `O` actually mutating? Is any `M` test unsafe in a `REAL` instance even with Owner approval?
3. **Expected results.** Is any expected result wrong or unverifiable against the design (error codes, states)?
4. **Evidence classes.** Does the completion record keep VERIFIED, Owner-reported, IMPLEMENTED, TESTED, DEPLOYED and ACCEPTED apart correctly? Is any claim stronger than its evidence?
5. **KI-16.** Do you agree that the two offboarding records come from two separate client requests and not from a server double execution?

## 3. Review rules (Owner decision of 2026-11-26)

Report **blocking findings only**: isolation, financial integrity, authorization, unsafe production action, or a status claim unsupported by evidence. Non-blocking remarks at most three, marked as such. Use finding ids `PAT1-B01…` (blocking) and `PAT1-N01…` (note).

## 4. Record format

```
Record: TFAI-MVP-REV-CHATGPT-PAT1
Commit reviewed: <sha>
Verdict: APPROVE | APPROVE WITH CONDITIONS | REJECT
Blocking findings:
- PAT1-B01: <test id or section> — <finding> — <required correction>
Notes:
- PAT1-N01: …
```

## 5. Paste-ready prompt for ChatGPT

```
You are the independent reviewer (ChatGPT) for TaxFinanceAI. Review the phase-1 production acceptance test plan in the private GitHub repository walter-luo/taxfinanceai, pull request #13, at commit e0090850029b30c33ac862aeda5df95a7632767d.

Read docs/acceptance/TFAI-MVP-REV-REQ-PAT1_Acceptance_Plan_Review_Request.md on that pull request first and follow it: review docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md, with docs/golive/TFAI_Phase1_GoLive_Completion_Record.md and docs/golive/TFAI_Phase1_Known_Issues.md as context. Answer the five questions of §2. Report blocking findings only (isolation, financial integrity, authorization, unsafe production action, unsupported status claim), plus at most three notes.

Do not run any production tool, do not call the TaxFinanceAI connector, and do not change the repository except for one comment. Post your record as one comment on pull request #13 in the exact format of §4 of the request, starting with "Record: TFAI-MVP-REV-CHATGPT-PAT1". If you cannot post to GitHub, give me the record as one text block to paste.
```

If ChatGPT cannot read the repository, the Owner can attach the self-contained package from the project files instead (`acceptance/TFAI-PAT1_ChatGPT_Review_Package.md`), which holds the same prompt and the three documents.
