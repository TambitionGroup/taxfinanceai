# TaxFinanceAI phase 1: production acceptance test plan

| Field | Value |
|---|---|
| Plan | TFAI-PAT-P1-001, **version 0.2** (2026-12-11) |
| Status | **Paused by Owner direction 2026-12-11 10:43 UTC** (real use starts; only builder-automated `R`/`RA` tests run; results `evidence/production/PAT-P1/2026-12-11_automated_results.md`; fixture decision PAT-FX: option 3, no fixture). Proposed (builder). Corrects review TFAI-MVP-REV-CHATGPT-PAT1 (REJECT of v0.1, findings PAT1-B01 … B09, notes N01 … N03); disposition in §8. For delta re-review. Not executed |
| Release under test | tag `v0.1.0-phase1` = `main` `554159cd9da9c4689a554939ca6450630a7aace6`, tree `db5dbd88…`, release record `20261205T024244Z-a60656` (tested commit `61697a8…`, Worker source SHA-256 `8382415f…`, contract digest `7e93a321…`); Worker version `10dc3bbb-1c18-47d2-ad4e-e45d9595bdbf` and deployment record 5 (Owner-reported, to be verified by AT-A05) |
| Authority | TFAI-DEC-MVP-DEV-06H; Owner request of 2026-12-11 (items 7–9). The test fixture needs the Owner decision **PAT-FX** (§2); until it is recorded every `M` test is NOT RUN |
| Goal | Production evidence for the Owner's phase-1 acceptance decision on MCP connectivity (both assistants), authorization, tenant isolation, Drive custody, Owner Gate and auditability, without real financial data and with the fewest Owner sessions |
| Out of scope | Re-running the builder suite (764/764); performance; the recovery drill (H-03, KI-09) and the independent P1 review (H-04, KI-13): both remain Owner-accepted residual risks (PAT1-N01) |

## 1. Rules

1. **Operation classes** (PAT1-B02). Every step is classed by what it writes in production:

   | Class | Writes | Example |
   |---|---|---|
   | `R` read-only | nothing | a successful read tool; `GET /healthz`; Operator `SELECT` in a READ ONLY transaction |
   | `RA` audited refusal | exactly one deny audit row; no business state | a tool refused by role, resource or state (§3) |
   | `M` business mutation | business rows and their audit | create, invite, submit, decide, verify, offboard |
   | `MO` operational mutation | operational rows only (sweep, Operator records) | `tfai_source_sweep` |

   `R` and `RA` steps may run without further approval. **Every `M` and `MO` step needs (a) the recorded fixture decision PAT-FX and (b) the Owner's explicit approval of the test ID in the project thread before it runs.** There is no implicit approval (PAT1-B04): an Owner running a command himself still approves its test ID first.
2. **Fixture only.** `M`/`MO` steps write only into the fixture of decision PAT-FX. They never touch `ZZ Synthetic Test Co` (offboarded; read and `RA` steps only, never a write) and never a real company. No invalid-approval experiment ever runs against a real proposal (PAT1-B06).
3. **Exact results.** Each test names the exact expected code, the exact permitted audit rows and the prohibited business changes (§3). A different code, an extra audit row or any business change is FAIL. "Or equivalent" is not used (PAT1-B02).
4. **Stop rule.** A FAIL in groups B, C, D, E or F stops acceptance; the builder opens a defect and the Owner decides.
5. **Recording.** Per step: UTC time, executor, assistant (Claude/ChatGPT/web/Operator), tool or command, input (sanitized), exact answer (sanitized), audit rows read back, PASS / FAIL / BLOCKED / NOT RUN. NOT RUN is never PASS.
6. **Publication** (PAT1-B07). Raw outputs stay in the Owner's local evidence folder (`~/tfai-pat/`, not in Git). The Git evidence note `evidence/production/PAT-P1/<date>_results.md` holds only sanitized content: no credentials or tokens, no e-mail addresses (role labels instead), no OAuth client ids, connection ids, instance uid, Drive file or folder ids (first 6 characters at most), no document text and no amounts other than the synthetic fixture values. Real client or financial data never appears, because none is used. The builder scans the note (secret scan plus the identifier patterns above) before commit.
7. **Expected values** come from Git (release record at the tag), Cloudflare (Worker version) and this plan, never from the database under test (PAT1-B08).

## 2. Test fixture (Owner decision PAT-FX, PAT1-B04)

Recommended option (to be confirmed by the Owner; alternatives in the decision request):

| Item | Fixture |
|---|---|
| Companies | Two new synthetic companies created by the Owner for the test: `ZZ-PAT Fixture A` and `ZZ-PAT Fixture B`. Both labelled as tests in the legal name; never used for real data. `ZZ Synthetic Test Co` stays untouched |
| Second identity | One additional Google account controlled by the Owner (`PAT-USER`), provisioned only for this test |
| Permitted mutations | A: invite `PAT-USER` as `USER`, its acceptance, its revocation; Drive INBOX and PROCESSED roots for A (new folders `ZZ-PAT-A-Inbox`, processed root by `tfai_processed_root_init`); two synthetic text files (`zz-pat-1.txt`, `zz-pat-2.txt`, a few lines of invented text, no amounts of any real entity) copied and verified; one source batch; one synthetic proposal created, validated, submitted, approved (never posted). B: no business data (it is the existing inaccessible tenant) |
| Prohibited | Any ledger posting, posting attestation, delivery, export to a third party, settings change of the instance, any write to `ZZ Synthetic Test Co` or a real company |
| End state | `PAT-USER` membership revoked (AT-B05) and the account deactivated (`tfai_account --deactivate`); A and B offboarded (`company_offboard`, once each); the approved proposal left in `APPROVED_PENDING_POSTING` and never posted; Drive fixture folders kept (no deletion exists in the MVP; KI-08) |
| Retention | All fixture rows and audit stay in production as test records (no deletion exists). They are identifiable by the company names and listed in the evidence note |
| Isolation of the fixture | A and B are ordinary tenants under RLS; the fixture adds no data to any other company |

## 3. Audit contract of the release (PAT1-B02, B07)

From the release code at `554159c` (`api/sql/r23_api_dispatch.sql` `tfai_api_call`, `api/sql/h1_api_call.sql` `tfai_deny`/`tfai_require`, custody `sources/sql/h2_i2_custody.sql`):

| Case | Response | Audit rows written | Where visible |
|---|---|---|---|
| MCP read tool, success | `ok:true` | none | — |
| MCP write tool, success | `ok:true` | the tool's business event(s) **and exactly one** `CALL_CHANNEL` `{channel: MCP, client_id, connection_id}`, same transaction, `actor_user_id` = caller, `company_id` = target | company `history` |
| Web app (`/app/`) decision, success | `ok:true` | business event (`PROPOSAL_APPROVED`/`PROPOSAL_REJECTED`) and one `CALL_CHANNEL` `{channel: APP}` | company `history` |
| Refused in a valid company context (role `E-AUTH-ROLE`, resource `E-NOT-FOUND`, state `E-STATE-TRANSITION`, version `E-VER-STALE`) | `ok:false, code` | exactly one `DENY_<TOOL>` row (e.g. `DENY_PROPOSAL_DECIDE`) with `detail.code`, `detail.tool`; **no** `CALL_CHANNEL`; the tool's own changes rolled back | company `history` |
| Refused without company context (not an ACTIVE member, or absent company) | `E-NOT-FOUND` | one `DENY_COMPANY_ACCESS`, `company_id` NULL (instance-level), subject `company:<id>` | Operator `SELECT` only; not in any company `history` |
| Unauthenticated or revoked connection | `E-AUTH-REQUIRED` | none | — |
| Unknown tool | `E-UNKNOWN-TOOL` (database) or `E-TOOL-UNKNOWN` (Worker) | none | — |
| Operator commands | command output | `actor_kind` `OPERATOR` events (e.g. `DRIVE_ROOT_REGISTERED`, `SOURCE_SWEEP`, `IDENTITY_BOUND`); verifier decisions `SOURCE_VERIFIED`, `SOURCE_EXTRACTED` or `SOURCE_REJECTED`; no `CALL_CHANNEL` | company `history` |

## 4. Tests

Executors: **B** builder (Claude connector, Owner's desktop browser pane), **O** Owner (Ubuntu, browser, ChatGPT), **U** the Owner signed in as `PAT-USER`.

### A. MCP connectivity and production identity

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-A01 | R | B | `GET <PUBLIC_ORIGIN>/healthz` | 200, `ok:true`, `bindings_ok:true`, `schema_head:4`, `schema_range:[4,4]`, `data_class:"REAL"`. Proves binding and class only, not the Worker version (A05) | B08 |
| AT-A02 | R | B | Claude: list TaxFinanceAI tools; compare names with `worker/src/tools.js` at `554159c` | identical set; no `source_upload_begin`, `source_download_link` | |
| AT-A03 | R | B | Claude: `company_list`, then `worklist` for A | A, B and `ZZ Synthetic Test Co` with role `OWNER`; `worklist.role` `OWNER` | B01 |
| AT-A04 | R | O | **Mandatory.** ChatGPT, with the TaxFinanceAI app: (1) show the app's server URL in ChatGPT settings, (2) `company_list`, (3) `worklist` for A, (4) `member_list` for A | URL `<PUBLIC_ORIGIN>/mcp`; same companies and role as A03; `member_list` shows the Owner's own membership as `OWNER` | B01 |
| AT-A05 | R | O | `cd ~/taxfinanceai/worker && npx wrangler deployments list` (read only) | latest active deployment's version id = the version id in deployment record 5 (compared by AT-F03) | B08 |

### B. Authorization (non-Owner role and revocation)

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-B01 | M | O | Fixture setup: create A and B (`company_create`, `legal_name`); `member_invite` A for `PAT-USER` as `USER`; `PAT-USER` signs in once; Owner `tfai_identity_bind --email … --sub …`; `PAT-USER` `invitation_accept` | `INVITATION_CREATED`, `IDENTITY_BOUND` (OPERATOR), `INVITATION_ACCEPTED`, each MCP write with one `CALL_CHANNEL` | B03 |
| AT-B02 | R | U | `company_list`; `worklist` for A | only A, role `USER`; `actions` excludes `proposal_decide`, `membership_change`, `provider_policy_set`, `full_export` | B03 |
| AT-B03 | RA | U | `provider_policy_set` on A (any valid input) | `E-AUTH-ROLE`; one `DENY_PROVIDER_POLICY_SET` in A's history, `detail.code` `E-AUTH-ROLE`; policy unchanged (`provider_policy_get` by Owner) | B02, B03 |
| AT-B04 | RA | U | `proposal_decide` on A for the submitted fixture proposal (after E01) with its current `version_no` and `content_sha256` | `E-AUTH-ROLE`; one `DENY_PROPOSAL_DECIDE`; proposal stays `PENDING_APPROVAL`; no `tfai_confirmation` row (`proposal_history`) | B03, B06 |
| AT-B05 | M | O, U | Owner `membership_change` REVOKE for `PAT-USER` on A; `PAT-USER` immediately calls `source_list` on A | revoke: `MEMBERSHIP_REVOKED` + `CALL_CHANNEL`. Next call: `E-NOT-FOUND`, one instance-level `DENY_COMPANY_ACCESS` (checked in F03), nothing in A's history | B03 |

### C. Tenant isolation (existing inaccessible tenant, cross-tenant resources)

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-C01 | RA | U | While `USER` of A only: `source_list`, `history`, `worklist`, `proposal_list` with `company_id` = B (exists, not a member) and with `company_id` = `ZZ Synthetic Test Co` | each `E-NOT-FOUND`; one instance-level `DENY_COMPANY_ACCESS` per call; no row in B's or ZZ's history | B03 |
| AT-C02 | RA | U | Same tools with a random well-formed UUID | `E-NOT-FOUND`, same response shape as C01 (no existence oracle) | B02 |
| AT-C03 | RA | B | Owner context (member of A and B): `proposal_get` with `company_id` = B and `proposal_id` = A's proposal; `source_get` with `company_id` = B and `source_id` = A's verified source | `E-NOT-FOUND`; one `DENY_PROPOSAL_READ` and one `DENY_SOURCE_ACCESS` in B's history; nothing about A's objects returned | B03 (AT-C04 of v0.1, tools and parameters now named) |
| AT-C04 | R | B | `proposal_list`, `source_list` on B | empty | B03 |

### D. Drive custody (end to end, synthetic)

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-D01 | R | B, O | Non-mutating inspection of the connector configuration: Owner shows that neither Claude nor ChatGPT has a Google Drive connector enabled for the conversation; Operator reads the latest compliance event (F03) | no Drive connector enabled; compliance `AI_DRIVE_CONNECTOR` `NOT_USED`, `OPERATOR_COPY` and `VERIFIER` `PERMITTED`. No connector call is attempted | B05 (replaces v0.1 D04) |
| AT-D02 | M | O | Owner creates `ZZ-PAT-A-Inbox` in My Drive, `tfai_drive_root_register --role INBOX`, `tfai_processed_root_init --company A`; puts `zz-pat-1.txt` and `zz-pat-2.txt` into the Inbox; `tfai_drive_copy --company A --inbox-file-id <1> --inbox-file-id <2>` | `DRIVE_ROOT_REGISTERED` ×2 (INBOX, PROCESSED); `COPIED` with both id pairs; writer path proven | B05 |
| AT-D03 | M | B, O | Builder: `source_batch_open` on A; `source_candidate` for file 1 (inbox 1, copy 1) and a **mismatched** candidate (inbox 2, copy of file 1). Owner: `tfai_source_verify --batch <id> --as <Owner>` | candidate 1 `VERIFIED`, `SOURCE_VERIFIED` with `sha256` equal to `sha256sum zz-pat-1.txt` on the Owner's computer; mismatched candidate `REJECTED`, reason `E-VERIFY-COPY-DIFFERS`, `SOURCE_REJECTED`. `source_get` shows both states | B05 |
| AT-D04 | MO | O | `tfai_source_sweep --company A` | `SWEEP_DONE`, `unchanged` 1, all other counts 0; `SOURCE_SWEEP` event; no `E-DRIVE-REAUTH`, `E-COMPLIANCE-*`, `E-DRIVE-ACCOUNT` | B05 |

### E. Owner Gate (server-side enforcement)

The Owner Gate is enforced on the server by role (`CONFIRM_PROPOSAL` is `OWNER` only), by binding the decision to the exact `version_no` and `content_sha256`, and by the proposal state machine. A decision made in the Owner's own assistant conversation is a server call with the Owner's identity: by Owner decision (2026-11-30, chat approval stays) the server does not and cannot distinguish the Owner typing from the assistant acting in the Owner's conversation. The test proves the server-side rules, not conversational confirmation (PAT1-B06).

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-E01 | M | B | On A: `proposal_create` (synthetic, `ZZ-PAT` description, referencing the verified source of D03), `proposal_validate`, `proposal_submit` | `PROPOSAL_CREATED`, `PROPOSAL_VALIDATED`, `PROPOSAL_SUBMITTED`, each with one `CALL_CHANNEL`; status `PENDING_APPROVAL` | B06 |
| AT-E02 | RA | U | = AT-B04 (non-Owner decision) | `E-AUTH-ROLE`, no state change | B06 |
| AT-E03 | RA | B | Owner identity, MCP: `proposal_decide` APPROVE with the current `version_no` and a wrong `content_sha256` | `E-VER-STALE`; one `DENY_PROPOSAL_DECIDE`; status unchanged | B06 |
| AT-E04 | RA | B | If the release allows `proposal_revise` in `PENDING_APPROVAL`: revise (new version), then decide with the old `version_no`/hash; otherwise record NOT APPLICABLE with the refusal code of `proposal_revise` | `E-VER-STALE`; status unchanged | B06 |
| AT-E05 | M | O | Web app `<PUBLIC_ORIGIN>/app/` in Chrome: sign in, open the proposal, check the shown SHA-256 against `proposal_get`, *Approve this version* | `PROPOSAL_APPROVED` with `CALL_CHANNEL` channel `APP`; status `APPROVED_PENDING_POSTING`. Browser name and version recorded (contributes to KI-12) | B06 |
| AT-E06 | RA | B | Replay: `proposal_decide` APPROVE again with the approved version and hash | `E-STATE-TRANSITION`; one `DENY_PROPOSAL_DECIDE` | B06 |
| AT-E07 | R | B | `proposal_get`, `posting_instructions` read, `worklist` | still `APPROVED_PENDING_POSTING`; no `POSTING_ATTESTED`, no `VERIFIED_POSTED`; nothing posted anywhere | B06 |

### F. Auditability

| ID | Class | Exec | Steps | Expected | Finding |
|---|---|---|---|---|---|
| AT-F01 | R | B | **Mandatory after B–E.** `history` of A and of B: correlate every step of §4 with its rows | each MCP/APP write: business event(s) + exactly one `CALL_CHANNEL` of the right channel, `actor_user_id` of the caller, `company_id` of the target; each `RA` step: exactly one `DENY_<TOOL>` with the expected `detail.code`; each Operator step: its `OPERATOR` event; no other rows | B07 |
| AT-F02 | R | B | `history` of `ZZ Synthetic Test Co` | unchanged since 2026-12-11 01:15:43 UTC (still 5 events) | B04 |
| AT-F03 | R | O | `python3 tfai_pat_state_check.py --release-record … --worker-version-id <A05>` (READ ONLY, rolled back; replaces the KI-20 helper for acceptance), plus the instance-level query `SELECT action, subject_ref, detail->>'code' FROM tfai_audit_event WHERE company_id IS NULL AND at >= '<session start>'` in a READ ONLY transaction | `PAT_STATE_OK`: data class REAL, mode NORMAL, schema head 4, epoch 1, contract digest, release, tested commit and Worker source SHA-256 equal to the release record; Worker version equal to Cloudflare (A05); one waiver (`TFAI-DEC-MVP-DEV-06H`); one admission on the waiver route for this release and instance. Instance-level rows: exactly the `DENY_COMPANY_ACCESS` rows of B05, C01, C02 | B07, B08 |

## 5. Execution sessions (PAT1-N02)

| Session | Who | Content | Owner time |
|---|---|---|---|
| S0 | B | A01, A02 now (read-only, already allowed) | none |
| S1 | O with B in the thread | A04, A05, B01, D01, D02, D03 (Owner part), D04, E05, F03; `PAT-USER` steps B02–B05, C01, C02, E02 in a second browser profile | one sitting, about 60 minutes |
| S2 | B | A03, C03, C04, D03 (builder part), E01, E03, E04, E06, E07, F01, F02; evidence note | none |
| S3 | O | End state: B05 revoke if not done, `tfai_account --deactivate` for `PAT-USER`, `company_offboard` A and B (once each, approved) | 5 minutes |

Order inside S1/S2 follows the IDs' dependencies (B01 → D02 → D03 → E01 → B04/E02 → E03 … → E05 → E06 → B05 → C01).

## 6. Acceptance criteria

The Owner may record ACCEPTED for phase 1 when every test of §4 is PASS (E04 may be NOT APPLICABLE with its code), the evidence note is committed sanitized, and the residual risks of §7 are acknowledged in the acceptance decision.

If the Owner decides not to run the fixture (decision PAT-FX option 3), only a **limited operational acceptance** can be recorded: tests A01–A05, D01, F02, F03 in production; authorization, isolation, custody and Owner Gate rest on the builder's tests (TESTED, builder only) and are listed as residual risk. That decision must say "limited operational acceptance; production isolation and Owner Gate not verified" (PAT1-B03).

## 7. Residual risks

- H-03 (no recovery drill or backup attestation) and H-04 (P1 builder self-reviewed): Owner-accepted, unchanged (PAT1-N01).
- KI-12: the web round trip is exercised once in E05; sign-out and multi-session cases stay unrecorded.
- Isolation is shown for one USER identity and two fixture tenants; CPA multi-client isolation is not exercised in production.
- `company_list` shows only the caller's companies; the absence of other companies in the instance is not checked (V-03 qualification, PAT1-B08).

## 8. Disposition of TFAI-MVP-REV-CHATGPT-PAT1

| Finding | Disposition |
|---|---|
| B01 | A04 mandatory with endpoint, identity, company visibility and role through ChatGPT; A03 through Claude |
| B02 | §1.1 classes `R`/`RA`/`M`/`MO`; §3 audit contract from the release code; exact codes per test; §1.3 no "equivalent" |
| B03 | Second identity `PAT-USER` with `USER` role (B02–B05), existing inaccessible tenants B and ZZ (C01), cross-tenant resource references with named tools and parameters (C03), immediate revocation (B05); limited-acceptance route in §6 |
| B04 | Dedicated fixture A/B under Owner decision PAT-FX (§2); ZZ never written (F02); explicit per-test approval for every `M`/`MO` (§1.1); implicit approval removed |
| B05 | End-to-end custody D02–D04 with writer, verifier, SHA-256 against the Owner's own `sha256sum`, deliberate mismatch `E-VERIFY-COPY-DIFFERS`, sweep; D01 is configuration inspection only |
| B06 | E01–E07 on a synthetic submitted proposal: non-Owner refusal, wrong hash, stale version, web approval bound to the hash, replay, no posting; server vs conversation clarified |
| B07 | F01 mandatory after the mutations, per-channel contract (§3), correlation of identity, company and outcome; instance-level denies in F03; §1.6 sanitization |
| B08 | A05 (Cloudflare) and F03 (state check against Git and Cloudflare values); KI-20 superseded for acceptance by the new read-only checker; completion record V-03, V-10, V-11 requalified |
| B09 | Completion record §4 and KI-16 reworded: leading explanation, attribution unconfirmed, persistent records and exports created, non-idempotency retained as a defect for correction |
| N01 | §7 |
| N02 | §5: three Owner touch points, one long sitting |
| N03 | Delta request names the PR commit; the package is regenerated from that commit and its SHA-256 is stated |
