# TaxFinanceAI — QA test script for the independent tester (R1a, WP-00 and WP-01)

| Field | Value |
|---|---|
| Document | TFAI-QA-SCRIPT-001, revision 0.1 (2026-12-16) |
| Prepared by | Claude (builder), WP-01. PROPOSED. The builder writes the script; only the independent tester (ChatGPT or Codex) runs it and records the results |
| Requirement | OPS-006 (QA environment and documented test script); evidence per OPS-002 and OPS-008 |
| Environment | MAINTAINER profile only (`docs/runbook/TFAI_Installation_Guide.md` §4): the QA Worker `taxfinanceai-qa` connected to a database of the QA Neon project, deployed from the commit under test by `release/qa/qa_run.sh`. Synthetic data only |

## 1. Rules for the run

1. Record the commit SHA from the QA Worker's `/healthz` (or the `qa_run.sh` summary) before the first step. A result recorded against another commit is stale and does not count.
2. Use only the synthetic values below. Never enter a real name, number, document or e-mail.
3. Record each step as PASS, FAIL, BLOCKED or NOT_EXECUTED with the tool's actual answer. If the QA tools are unavailable (no QA connection, the QA OAuth client is missing, the Worker is down), record the affected steps BLOCKED with the reason; never PASS.
4. The QA connection must reach only the QA Worker. If any answer shows a production company, host or data, stop and record FAIL.

## 2. Synthetic values

| Item | Value |
|---|---|
| Company | Legal name `QA Synthetic Holdings Inc.`, short code `QA-HOLD`, BN9 `100000001`, postal code `K1A 0B1`, province `ON` |
| Second company | `QA Synthetic Services Ltd.`, short code `QA-SERV` |
| Accounts | Two accounts ending `0042`: alias `Operating` at `Synthetic Bank A`, alias `Reserve` at `Synthetic Bank B` |
| Program accounts | `RT0001`, `RP0001`, `RC0001` |

## 3. Steps

| # | Action (MCP tool) | Expected result |
|---|---|---|
| 1 | `company_list` | Only companies created in this QA database; each answer shows one user; no member, invitation or role choice |
| 2 | `member_invite` with any input | Unknown tool (`E-TOOL-UNKNOWN`) |
| 3 | `company_create` for both companies | Both created; `company_list` shows both |
| 4 | `settings_get` for the first company | No accepted version yet (`accepted` is empty) |
| 5 | `settings_submit` with the profile values, BN9 `10000000` (eight digits) | Refused `E-FIELD-RULE` with rule `F-013`; nothing stored (`settings_get` unchanged) |
| 6 | `settings_submit` with postal code `K1A0B1` (no space) | Refused `E-FIELD-RULE` with rule `F-020` |
| 7 | `settings_submit` with the full synthetic values, both accounts (last four digits `0042` only) | A pending version with its number, content hash and impact list |
| 8 | `settings_submit` with an extra parameter `capacity` | Refused; no role or capacity parameter exists |
| 9 | `settings_confirm` with the version number and content hash of step 7 | The version is ACCEPTED |
| 10 | `settings_confirm` again with an older hash | Refused (`E-SETTINGS-STALE` or a hash mismatch); nothing changed |
| 11 | `settings_submit` with an account alias `Ops 12345678` | Refused `E-FIELD-RULE` with rule `F-060` (an alias holding an account-number run) |
| 12 | `statement_import` with `account_last4` `0042` and no institution | Held: `E-ACCOUNT-AMBIGUOUS`; nothing imported |
| 13 | `statement_import` with `account_last4` `0042` and institution `Synthetic Bank A`, a two-line CSV whose description holds `4111 1111 1111 1111` | Imported to `Operating`; `transaction_list` shows the description with `****1111`, never the full number |
| 14 | `exception_raise` with a note holding `5555-5555-5555-4444` | The stored note shows `****4444` |
| 15 | `settings_get` for the second company while the first is selected | Only the second company's data; no value of the first company appears |

## 4. Record

One evidence record per step or per group of steps (`tools/release_evidence.py record --env QA_WORKER --executor-role INDEPENDENT --executor-name <tester>`), with the commit SHA recorded under rule 1, the tool answers as output, and BLOCKED or NOT_EXECUTED with a reason where a step could not run.
