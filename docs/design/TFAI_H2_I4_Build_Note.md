# H-2 implementation part I-4: deployment hardening (§9) and independent backup coverage (§10)

| Field | Value |
|---|---|
| Work packet | DEV-06G, part I-4 (`governance/decisions/TFAI-DEC-MVP-DEV-06G.md` v1.1) |
| Design baseline | `docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` revision 6 with Owner amendment A-1 |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04` (PostgreSQL 17 and the Worker in Node against it). Nothing deployed; the post-deployment measurements of H-06 are not taken. Not independently reviewed; not accepted |
| Data | Synthetic only |

## 1. Scope

| ID | Implemented in I-4 |
|---|---|
| H-01 binding | `tfai_instance` gains `instance_uid`, `deploy_epoch`, `schema_head`, `data_class`. `tfai_contract_digest()` = SHA-256 of the tool catalogue (name, function, kind, action, quarantine and lock flags, description). `tfai_binding_ok` / `tfai_binding_check`. The Worker's database entry points are bound: `tfai_api_call_bound`, `tfai_api_tools_bound`, `tfai_api_signin_bound`, `tfai_dcr_reserve`, `tfai_health`; a mismatch answers `E-BINDING-MISMATCH` before anything runs. The Worker carries its binding as wrangler vars (`INSTANCE_UID`, `CONTRACT_DIGEST`, `SCHEMA_HEAD_MIN`, `SCHEMA_HEAD_MAX`, `DEPLOY_EPOCH`), printed by `manage.py tfai_contract` |
| H-02 upgrade | `tfai_epoch_bump [--floor N]`: only in maintenance; epoch = max(current, floor) + 1; every build for the old epoch is refused on its next action. Procedure in the runbook |
| H-02 rollback | `tfai_rollback_inventory --since-audit-id <branch point> --label abandoned-<ts>` (abandoned branch's connection string in an environment variable, never stored): reads the abandoned branch's audit after the branch point and its revoked connections and inactive accounts; re-applies those revocations here at once; records every item (`tfai_rollback`, `tfai_rollback_item`); quarantines each company with an open company item (B-19 quarantine, the rollback id as backup id); keeps the instance in maintenance while any instance-level item is open; sets today's registrations to 20. `tfai_rollback_reconcile --item --disposition REAPPLIED|DISPOSITIONED --note --as <Owner>`. Gates: `E-ROLLBACK-OPEN` on leaving maintenance (or the restored quarantine) while an instance item is open or a company is held, and on releasing a company with an open item |
| H-03 | `/healthz` → `{ok, schema_head, schema_range, bindings_ok, data_class}` or `503 {"ok": false}`; cached 60 s for readiness only |
| H-04 | `tfai_dcr_day`: `INSERT … ON CONFLICT (day) DO UPDATE SET used = used + 1 WHERE used < 20 RETURNING used` on the UTC day (`tfai_clock()`); the Worker reserves before the OAuth provider registers a client: limit → `429`, error or binding mismatch → `503` |
| H-05 | Sign-in never binds by e-mail any more (`E-SIGNIN-UNBOUND`); the refusal page shows the signer their own Google subject; `tfai_identity_bind --email --sub` (Owner, Operator CLI) stores its SHA-256. One subject per account and one account per subject (`E-SIGNIN-CONFLICT`, `E-IDENTITY-TAKEN`). E-mail syntax validated (`E-INPUT-EMAIL`) in every Operator CLI that takes an address |
| H-06 | The Worker still hashes and downloads no document. Fault tests: KV failure after the reservation, database unavailable, 21st registration under concurrency, UTC rollover. The post-deployment measurements are a runbook procedure |
| H-07 | Retired tools keep `E-TOOL-UNKNOWN`. The release record now names the tool-catalogue digest and schema head (measured by the evidence run) and the Worker release (package version, source digest), with the note that a catalogue change needs a new Claude conversation |
| §10 | `tfai_backup_manifest --company --dir --out` hashes the Owner's local backup folder and lists the verified sources whose proven SHA-256 it found (no file names). `tfai_backup_attest --company --manifest --as <Owner>` records the run (append-only `tfai_backup_attestation`, `tfai_backup_coverage`); `backup_covered_at` = the latest attestation holding the source's exact hash; `worklist` shows covered / not covered and the last attestation |

Code: `api/sql/h2_i4_hardening.sql` (migration `api/0005_h2_i4_hardening`), `worker/src/{app,db,google}.js`, `worker/wrangler.toml`, `tenancy/operator.py` (`normalized_email`, `op_result`), `operations/rollback.py`, commands `tfai_identity_bind`, `tfai_contract`, `tfai_epoch_bump`, `tfai_rollback_inventory`, `tfai_rollback_reconcile`, `tfai_backup_manifest`, `tfai_backup_attest`, e-mail validation in `tfai_provision_user`, `tfai_bootstrap`, `tfai_entitlement`, `tfai_account`; `ops/evidence_run.sh`, `ops/release_record.py`. Runbook and README.

## 2. Builder interpretations (stated for the reviewer)

1. **Bound path is the Worker's.** The unbound `tfai_api_call` stays granted to `tfai_app` for the Django runtime (local web UI and tests). The web approval app of I-5 will use the bound path. No Worker without a binding was ever deployed (the H-1 Worker was not deployed).
2. **Two epochs.** The B-19 `instance_epoch` (a UUID renewed by restore) is kept; the H-02 deployment epoch is the new integer `deploy_epoch`.
3. **Schema head** starts at 1 with this migration; later migrations that change what the Worker calls raise it. The contract digest is computed live, so any catalogue change (including a description) refuses older builds.
4. **A KV failure after the reservation** answers `503` and the reservation stays counted (the daily cap is never exceeded; at worst one registration of the day is lost).
5. **Rollback scope.** Branch point = an audit id of the target (the abandoned branch shares ids up to it). Company items: audit events with a company, except refusals. Instance items: audit events without a company (including maintenance and entitlement changes), and companies that exist only on the abandoned branch (`COMPANY_ABSENT`). Revocations found in the abandoned branch's tables are re-applied automatically (also unaudited SQL revocations); a re-application the database refuses (e.g. the last Owner account) stays an open item. Instance items are disposed by an active Owner of any company; company items by that company's Owner. Neon branch operations, the new OAuth KV namespace, the deployment and the check that old grants are refused stay Owner procedure (runbook).
6. **Rollback release.** A company held by a rollback is released by the B-19 path, so it also needs a complete restore sweep for the rollback id and a fresh snapshot.

## 3. Tests

Tests were written first and run against `0808725`: 17 failed, 3 errors, 1 passed (the unchanged runtime-cannot-write-connections case) — `evidence/h2/I4_failing_first_0808725.log`.

| File | What it shows |
|---|---|
| `tests/test_h2_i4_hardening.py` (new, 16 cases) | Each binding field mismatched on every bound entry point, nothing written; catalogue change changes the digest; runtime cannot alter binding or counts; 25 concurrent reservations → exactly 20, UTC rollover, rollback exhaustion; e-mail validation in four CLIs × eight malformed addresses; Owner binds a subject, sign-in never binds by e-mail, the raw subject is never stored; backup manifest and attestation (exact hashes only, Owner only, append-only, worklist); epoch bump only in maintenance ends the old build; rollback on a restored pair of instances: revocations re-applied, company and instance items, maintenance held, wrong actor refused, disposition once, release refused until company items are reconciled |
| `worker/test/worker.test.mjs` (+5 cases, 13 in all) | Old epoch / contract / instance / schema range refused on `/healthz`, `/register`, `tools/call`, `tools/list` with nothing written; `/healthz` fields and 60 s cache; registration limit under concurrency and UTC rollover; KV failure and database unavailable → 503; unbound account sees its subject and signs in after the Owner binds it |
| Updated | `test_w01_worker_db` (H-05), `test_worker` (fixture binds identities, passes the binding), `test_b22_release` (H-07 fields), `test_b03_membership`, `test_b11_inventory`, `worker/test/static.test.mjs`, `worker/test/fakes.mjs`, `tests/coverage_declarations.csv` (T01-01 case renamed) |

## 4. Not covered

- Deployment, Neon branching, KV namespaces and the H-06 measurements (CPU, subrequests, KV writes, Neon compute) need the Owner's deployment.
- I-5 remains open (web approval app, admission, compliance, drill, data-class gate, H2R6-N03).
