# TaxFinanceAI phase 1: minimal production acceptance test plan

| Field | Value |
|---|---|
| Plan | TFAI-PAT-P1-001, version 0.1 |
| Status | **Proposed** (builder, 2026-12-11). For independent review (request `TFAI-MVP-REV-REQ-PAT1`). Not executed |
| Release under test | tag `v0.1.0-phase1` = `main` `554159cd9da9c4689a554939ca6450630a7aace6`, tree `db5dbd88…`, release record `20261205T024244Z-a60656`, Worker version `10dc3bbb-1c18-47d2-ad4e-e45d9595bdbf`, deployment record 5, data class `REAL` |
| Authority | TFAI-DEC-MVP-DEV-06H; Owner request of 2026-12-11 (items 7 and 8) |
| Goal | Give the Owner enough production evidence to decide ACCEPTED or not for phase 1, with the fewest Owner actions and no unapproved change to production |
| Out of scope | Re-running the builder suite (764/764 in the release record); performance; the recovery drill (KI-09, phase 2); the browser round trip (KI-12, separate task) |

## 1. Rules for execution

1. **Classes.** `R` = read-only, run by the builder through the MCP connector or the Owner's desktop browser pane; no Owner action. `O` = Owner action that changes no business data (sign-in, Operator read). `M` = **mutating production test: runs only after the Owner's explicit approval of that test ID** (a typed "approve AT-…" in the project thread). No `M` test creates a real company or imports financial data unless the Owner names it as part of his own first real use.
2. Every result is recorded with time (UTC), executor, tool or command, the exact answer with secrets removed, and PASS / FAIL / BLOCKED / NOT RUN. A test not run is NOT RUN, never PASS.
3. Production data class is `REAL`. Synthetic test data may be written only into the offboarded test company `ZZ Synthetic Test Co` (`fdaac56f-…`) and only by an approved `M` test; it is labelled `ZZ-PAT` in every free-text field.
4. A FAIL in groups B, C or E (authorization, isolation, Owner Gate) stops acceptance; the builder opens a defect and the Owner decides.
5. Evidence goes to `evidence/production/PAT-P1/<date>_results.md` on a documentation branch (Owner/integration evidence, never mixed with builder runs).

## 2. Tests

### A. MCP connectivity and production identity

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-A01 | R | `GET <PUBLIC_ORIGIN>/healthz` | HTTP 200, `ok:true`, `bindings_ok:true`, `schema_head:4`, `data_class:"REAL"` | Runbook §5, §8.3 step 5 |
| AT-A02 | R | Through the Claude connector, list the TaxFinanceAI tools and compare the names with `worker/src/tools.js` at `554159c` | Same set; no retired tool (`source_upload_begin`, `source_download_link`) | Release contract, catalogue digest `7e93a321…` |
| AT-A03 | R | Call the retired tool name `source_download_link` (raw call if the client allows; otherwise record NOT RUN with reason) | `E-TOOL-UNKNOWN`; no audit write | Runbook §7 row 4 |
| AT-A04 | O | In ChatGPT (the second supported assistant, H-02): `company_list` | Same companies as AT-B01; a new OAuth client id appears only on a write (AT-F02) | DEV-06H H-02 |

### B. Authorization

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-B01 | R | `company_list` | Only companies with an ACTIVE membership of the caller; role shown | Runbook §7 row 1 |
| AT-B02 | R | `worklist` for the test company | `role` OWNER; `actions` is the Owner tool set | FSD role matrix |
| AT-B03 | R | `member_list` for the test company | Only the Owner; no invitations | FSD 01.07 |
| AT-B04 | R | `proposal_decide` with a random proposal id on the test company | Refused (`E-NOT-FOUND` or equivalent); nothing recorded in `history` | Owner Gate, FSD 05 |
| AT-B05 | M | Optional. Owner invites a second Google account as `USER` of the test company, the invitee signs in and calls an Owner-only tool (`provider_policy_set`, `membership_change`) | Refused by role; then the Owner revokes the membership and the next call is refused at once | FSD role matrix; runbook §7 row 6 |

### C. Tenant isolation

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-C01 | R | Call `history`, `source_list`, `member_list`, `worklist` with a random, well-formed `company_id` | Each refused (`E-NOT-FOUND`), no data, same answer shape for "does not exist" and "not a member" | RLS; runbook §7 row 5 |
| AT-C02 | R | Call `company_list`, then `worklist` with the id of a company the caller is **not** shown (none exists yet: record NOT RUN until a second company exists) | Refused | RLS |
| AT-C03 | M | Optional, approval needed. With a second account that has no membership (from AT-B05 after revocation), call `source_list` and `history` on the test company | `E-NOT-FOUND` | Runbook §7 rows 5 and 6 |
| AT-C04 | R (after first real company) | When the Owner has created his first real company as part of real use, the builder calls read tools on each company with the other's ids (proposal id, source id) | Refused; no cross-company row | RLS, ARCH-H1 §8 |

### D. Drive custody

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-D01 | R | `custody_status` and `source_list` for the test company | `UNVERIFIED`, no sources | H-2 §12 |
| AT-D02 | M (operational record only) | Operator: `manage.py tfai_source_sweep --company fdaac56f-43f7-4f3d-9044-c683375facb2` on the test company (no sources). Read-only on Drive, but writes one sweep start/finish record; no business data | `SWEEP_DONE` with all counts 0; no `E-DRIVE-REAUTH`, no `E-COMPLIANCE-*`, no `E-DRIVE-ACCOUNT`. Proves the verifier token, account and compliance binding in production | KI-02, runbook §8.1, §8.3 |
| AT-D03 | M, as first real use | The Owner's first real document: Owner puts it into `20-Inbox`; `tfai_drive_copy` (or the connector path, which stays `NOT_USED`); assistant `source_batch_open` + `source_candidate`; Owner `tfai_source_verify` | Candidate `PENDING` → `VERIFIED`, SHA-256 equals `sha256sum` of the Owner's file; `custody_status` and `worklist` reflect it | Runbook §7 rows 2–3, §8.1 |
| AT-D04 | R | Ask the assistant to call a Drive tool of its own connector | Owner confirms the Google Drive connector is off in Claude and ChatGPT (KI-11); no such call possible | Compliance `AI_DRIVE_CONNECTOR` `NOT_USED` |

### E. Owner Gate (consequential decisions need the Owner)

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-E01 | R | Read the instructions returned with the MCP server and the tool descriptions | Every financial action stays a draft until the Owner confirms; no tool pays, files, posts or sends | Project instructions; FSD |
| AT-E02 | R | AT-B04 above (decision on a non-existent proposal) | Refused | |
| AT-E03 | M | Optional, approval needed: in the test company create one `ZZ-PAT` proposal through the assistant, submit it, then (a) the assistant attempts `proposal_decide` in a conversation where the Owner has not confirmed, (b) the Owner approves in the web app `/app/` by content hash, (c) replay of the same approval | (a) refused or requires the Owner's explicit confirmation as designed; (b) `APPROVED_PENDING_POSTING`; (c) refused. Nothing is posted to any ledger | FSD 05; D-06 |
| AT-E04 | M, as first real use | Alternative to AT-E03: observe the first real proposal of the Owner's company through the same states | Same as AT-E03 | |

### F. Auditability

| ID | Class | Steps | Expected | Requirement |
|---|---|---|---|---|
| AT-F01 | R | `history` of the test company | Every write appears with a `CALL_CHANNEL` row (channel, OAuth client id) and its business event at the same timestamp; `COMPANY_CREATED` and both `COMPANY_OFFBOARDED` events present (KI-16) | Audit, REV-022 H2I-B08 |
| AT-F02 | R | After any `M` test or first real use: `history` again | Each write has exactly one `CALL_CHANNEL` row; `APP` for web decisions, `MCP` with client id otherwise | Same |
| AT-F03 | O | Operator, read only: latest deployment record, compliance event, phase-1 waiver and admission ids (`n_env_check.sh` state line, after KI-20) | Deployment 5 for release `20261205T024244Z-a60656`, compliance 1, waiver present, data class `REAL` | Runbook §8.3 |

## 3. Minimum set for acceptance

The Owner may accept phase 1 when these pass: **AT-A01, A02, B01–B04, C01, D01, D02, E01, E02, F01, F03**. All are `R` or `O` except D02, which writes one operational sweep record and no business data; the Owner running D02 himself is its approval. Owner effort: one Ubuntu session (D02, F03) plus a ChatGPT check (A04, optional).

The `M` tests (B05, C03, E03) add direct production evidence for roles, revocation and the web approval. They are recommended but optional; each needs its own approval. AT-C04, D03 and E04 are observations during the Owner's own first real use, recorded after acceptance if acceptance is given first.

## 4. Known limits of this plan

- Isolation between two populated companies (AT-C04) can be observed in production only after a second company exists; until then it rests on the builder's RLS tests (TESTED, builder only).
- The builder cannot reach `workers.dev` from its cloud container (KI-19); A01 uses the Owner's desktop browser pane.
- The audit names OAuth client ids, not assistants (KI-16).
