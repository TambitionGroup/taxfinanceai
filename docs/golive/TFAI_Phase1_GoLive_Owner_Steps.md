# TaxFinanceAI phase 1: Owner go-live steps (Ubuntu terminal)

Status: **Executed** by the Owner 2026-12-10/11 (§1 to §7; result in `TFAI_Phase1_GoLive_Completion_Record.md`). Kept as the record of the procedure. §1 and §7 remain the current Owner procedures (environment and weekly Drive re-login); §2 to §6 must not be repeated: the waiver and admission are once per instance. Builder record, originally 2026-12-09. Decision TFAI-DEC-MVP-DEV-06H. Release `20261205T024244Z-a60656`, deployment record id 4, compliance decision id 1 (Option A), Drive verifier and writer signed in (2026-12-05).

Every step here is the Owner's. The builder does not type secrets, phrases or passwords. Never paste a password, a token, an OAuth code or a `127.0.0.1` address into a chat. When a step fails, copy the error text without those values.

Order matters: §2 → §3 → §4 → §5 run in one sitting. §4 changes the instance from `SYNTHETIC` to `REAL` and cannot be undone. Known issues: `TFAI_Phase1_Known_Issues.md`.

## 1. Open the environment (every time)

1. Open the **Ubuntu-24.04** terminal (not MSYS2 UCRT64, KI-05).
2. Load the Operator environment and check it (read-only; KI-14):

   **After go-live (KI-20):** the check still expects the pre-admission state and will now print `FAIL` on the state line. The current state is `data_class REAL`, deployment id 5, compliance event id 1, phase-1 waiver recorded. Until the builder updates `n_db_check.py`, a state line with exactly these values is correct; the connection lines must still be `OK`.

   ```bash
   source ~/tfai-neon-env.sh                   # asks: tfai_migrator password, tfai_app password (nothing is shown)
   bash ~/tfai-step2/n_env_check.sh 3          # reuses them; reads only; three database runs
   ```

   Expected: `TFAI_ENV_LOADED …`, then only `OK`/`INFO` lines, for each of the three runs `OK run n default: role tfai_app …` and `OK run n operator: role tfai_migrator …` (read_only on, tls True, via IPv4) and `OK run n state: data_class SYNTHETIC, deployment id 4, compliance event id 1, phase-1 waiver none`, then `DB_RUNS 3 failed 0` and `ENV_CHECK_OK runs=3`. Any `FAIL` line: stop and send the `FAIL` lines with their `IPv4 attempts` and `diagnosis` lines (they hold no secret).

   If a role fails with `password authentication failed` (KI-15), the password typed for it is not the current one. Re-type only that one, in the same terminal, from the password-manager entry made on 2026-12-04 (`a_neon.sh`; a 32+ character lower-case hex string):

   ```bash
   unset TFAI_DB_PASSWORD && source ~/tfai-neon-env.sh && bash ~/tfai-step2/n_env_check.sh 3      # tfai_app
   unset TFAI_OPERATOR_DB_PASSWORD && source ~/tfai-neon-env.sh && bash ~/tfai-step2/n_env_check.sh 3   # tfai_migrator
   ```

   `Network is unreachable` on the IPv6 addresses is expected on this WSL (no IPv6 route) and harmless: the IPv4 addresses are tried first. Do not change IPv6 or the Neon host.

   `~/tfai-neon-env.sh` (mode 0600) holds only non-secret values: the Neon host, database `tfai_h2`, roles `tfai_app` and `tfai_migrator`, the Drive account and the two client files. The passwords stay in this terminal's environment only; close the terminal or run `tfai_env_clear` to forget them. Source it again in every new terminal. It must be sourced, not run with `bash`.

3. If the repository is private and §4 later reports a GitHub 401/404, add a read-only token (environment only, never in a file):

   ```bash
   read -rsp 'GitHub read-only token: ' TFAI_GITHUB_TOKEN; echo; export TFAI_GITHUB_TOKEN
   ```

If a Drive command answers `E-DRIVE-REAUTH`, sign in again first (§7).

## 2. Offboard the test company (recommended, before admission)

In Claude or ChatGPT, with the TaxFinanceAI connection, ask:

> Use the TaxFinanceAI tool `company_offboard` for company `fdaac56f-43f7-4f3d-9044-c683375facb2` (ZZ Synthetic Test Co).

Expected: an `offboarding_id`, the revoked memberships (none if you are the only member) and an export SHA-256. The company is not deleted (KI-08); do not use it afterwards. This step is not checked by admission; it keeps the test data visibly closed.

## 3. Phase-1 waiver (once per instance)

1. Prepare (changes nothing):

   ```bash
   python manage.py tfai_phase1_waiver \
     --reason "Phase 1 go-live per TFAI-DEC-MVP-DEV-06H H-03: no recovery drill or backup attestation; Owner keeps his own backup; instance starts empty" \
     --as "$TFAI_DRIVE_ACCOUNT"
   ```

   Expected: `PHASE1_WAIVER_READY` and `{"decision": "TFAI-DEC-MVP-DEV-06H", "type": "WAIVE RECOVERY DRILL <instance uid>"}`.

2. Record it: run the same command again with the phrase from `type`, typed exactly:

   ```bash
   python manage.py tfai_phase1_waiver \
     --reason "Phase 1 go-live per TFAI-DEC-MVP-DEV-06H H-03: no recovery drill or backup attestation; Owner keeps his own backup; instance starts empty" \
     --as "$TFAI_DRIVE_ACCOUNT" \
     --authorization "WAIVE RECOVERY DRILL <instance uid>"
   ```

   Expected: `PHASE1_WAIVER_RECORDED id=<n>`. The waiver is immutable and one per instance.

## 4. Real-data admission (irreversible)

1. Check (changes nothing):

   ```bash
   python manage.py tfai_real_data_admit \
     --release-record release/20261205T024244Z-a60656/TFAI_Release_Record.json \
     --as "$TFAI_DRIVE_ACCOUNT"
   ```

   Expected: `ADMISSION_READY` and `{"bundle_sha256": "…", "review_list_sha256": "…", "type": "ADMIT REAL DATA <instance uid> <bundle sha256>"}`.

   If it prints `E-ADMIT-REFUSED: …`, stop and send the problem list to the builder.

2. Your own check of the review list you approve:

   ```bash
   sha256sum governance/admission/REQUIRED_REVIEWS.json   # must equal review_list_sha256
   less governance/admission/REQUIRED_REVIEWS.json        # last record: TFAI-MVP-REV-BUILDER-002
   ```

3. Admit (type both values from step 1 exactly):

   ```bash
   python manage.py tfai_real_data_admit \
     --release-record release/20261205T024244Z-a60656/TFAI_Release_Record.json \
     --as "$TFAI_DRIVE_ACCOUNT" \
     --approve-review-list <review_list_sha256> \
     --authorization "ADMIT REAL DATA <instance uid> <bundle_sha256>"
   ```

   Expected: `REAL_DATA_ADMITTED` and a JSON result. `E-ADMIT-STALE` means a deployment, compliance or waiver record changed between step 1 and step 3: run step 1 again and use the new values.

Go straight on to §5.

## 5. Switch the Worker to REAL and deploy

```bash
cd ~/taxfinanceai/worker
sed -i 's/^DATA_CLASS = "SYNTHETIC"/DATA_CLASS = "REAL"/' wrangler.toml
grep -n '^DATA_CLASS' wrangler.toml                 # DATA_CLASS = "REAL"   # ...
npx wrangler deploy 2>&1 | tee ~/wrangler_deploy_real.out
grep -i "version id" ~/wrangler_deploy_real.out     # note the Version ID
curl -s "https://<production web address>/healthz"; echo   # put in the address of your installation; it is not kept in this repository
cd ~/taxfinanceai
git status --porcelain                              # still only:  M worker/wrangler.toml  (never commit it)
```

Expected `/healthz`: `"ok":true` and `"data_class":"REAL"`. A `503` means a `[vars]` value differs from the database; send the output (it holds no secret) to the builder.

Recommended for traceability: record this deployment too.

```bash
python manage.py tfai_deployment_record \
  --release-record release/20261205T024244Z-a60656/TFAI_Release_Record.json \
  --worker-version-id <Version ID>
```

Expected: `DEPLOYMENT_RECORDED id=<n> …`. A refusal here does not undo the admission; send it to the builder.

## 6. Merge to main and tag (Owner)

After §5 is green:

1. On GitHub (`walter-luo/taxfinanceai`), open or reuse the pull request `dev/sprint-04` → `main`. Merge with **Create a merge commit**. Do not squash or rebase: the reviewed, tested and released commits must stay reachable from `main` with their own ids.
2. Tag the merge commit, either on GitHub (Releases → *Draft a new release* → tag `v0.1.0-phase1`, target `main`), or in Ubuntu:

   ```bash
   cd ~/taxfinanceai
   git fetch origin
   git tag -a v0.1.0-phase1 origin/main -m "TaxFinanceAI phase 1 (TFAI-DEC-MVP-DEV-06H), release 20261205T024244Z-a60656"
   git push origin v0.1.0-phase1
   ```

Your local `worker/wrangler.toml` change is not part of the tag.

## 7. Drive sign-in from WSL and weekly re-login (KI-01, KI-02, KI-03)

Needed once a week (refresh tokens of a *Testing* OAuth app expire after 7 days) or whenever a custody command answers `E-DRIVE-REAUTH`. Sign in both clients. If `~/tfai-step2/m_drive_login.sh` is present, `bash ~/tfai-step2/m_drive_login.sh` does both with the same steps; otherwise:

1. Terminal A (environment of §1; `source ~/tfai-neon-env.sh` already sets `PYTHONUNBUFFERED=1`):

   ```bash
   cd ~/taxfinanceai
   PYTHONUNBUFFERED=1 python manage.py tfai_drive_login
   ```

   It prints a Google address and waits.
2. Open that address in Chrome, choose the Owner's Google account (`$TFAI_DRIVE_ACCOUNT`), *Continue*, *Allow*.
3. Chrome then shows either
   - *TaxFinanceAI: you can close this window*: done, terminal A prints `DRIVE_SIGNED_IN`; or
   - *This site can't be reached* (address starts with `http://127.0.0.1:`): click the address bar, Ctrl+A, Ctrl+C. Open terminal B (a second Ubuntu tab) and run, pasting with Ctrl+Shift+V inside the single quotes:

     ```bash
     curl -s 'http://127.0.0.1:…' ; echo
     ```

     Terminal B prints the close-this-window text and terminal A prints `DRIVE_SIGNED_IN`. Then close Chrome's tab; do not keep or share that address.
4. Repeat 1 to 3 for the writer: `PYTHONUNBUFFERED=1 python manage.py tfai_drive_login --writer`.

The tokens go to the OS credential store or `~/.tfai/drive_token.json` (mode 0600). Nothing else is printed.

## 8. After go-live

- New companies only; the test company stays offboarded.
- Keep the Google Drive connector off in Claude and ChatGPT while `AI_DRIVE_CONNECTOR` is `NOT_USED` (KI-11). Copy Inbox files with `tfai_processed_root_init` (once per company) and `tfai_drive_copy` (runbook §8.1).
- Run your own Drive backup as before (KI-09).
