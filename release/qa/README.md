# QA run on the QA Neon project and the QA Worker

| Field | Value |
|---|---|
| Design | FSD 1.0 FU-14 §17 (QA entry: QA Neon project and QA Worker); OPS-002 (upgrade evidence), OPS-006 (QA environment), OPS-007 (release stages) |
| Authority | D-13 (WP-00, WP-01, WP-09a); Owner instruction 2026-12-16 15:41 UTC ("QA环境也做": also run the QA environment steps); WP-09a plan decision 2026-12-16 20:54 UTC (K4 on real Drive at the end of increment C, an Owner-run step). Synthetic data only, free plans, no production change |
| Script | `release/qa/qa_run.sh` (Owner-run in WSL), helper `release/qa/qa_seed.py` |
| Why Owner-run | The builder's cloud container cannot reach the Neon database hosts or the Cloudflare API |

## 1. What it does

| Phase | Action | Pass condition |
|---|---|---|
| GUARD | Reads the QA project's owner URL (pasted, not stored). Database `neondb` must carry the Stage 3 marker tables `test_key` and `backup_chunk` and no product table | Otherwise it stops; nothing changed |
| UPGRADE | New database `tfai_qa_<commit>_u<time>`: R0 (tag `v0.1.0-phase1`) installed with `ops/install_local.sh`, bootstrapped with a synthetic Owner (`qa-owner-u@synthetic.invalid`), one Google-style identity bound with a synthetic subject, one company with profile, bank account (last four digits only) and statement mapping, all written through `tfai_api_call` as `tfai_app`. Then `release/upgrade.sh` of the commit | `UPGRADE_OK`; counts unchanged; schema head of the release; mode `NORMAL`; membership `OWNER` only; removed tools gone; one `UPGRADE_MIGRATED` audit event; a write through the contract works |
| INTERRUPT | Second such database. A session holds `LOCK TABLE tfai_instance IN ACCESS SHARE MODE`, so the migration transaction waits half-way (after `tenancy.0013` has already changed memberships, authorities and the tool catalogue inside it); the upgrade's process group is killed there | Database unchanged, fence on; `release/rollback.sh` answers `ROLLBACK_NOT_NEEDED` and turns the fence off; a new upgrade succeeds with the data intact |
| WORKER | The commit's Worker deployed as `taxfinanceai-qa` (own KV namespace `OAUTH_KV_QA`, own secrets; from WP-09a also `BACKUP_DATABASE_URL`, the `tfai_backup` login of the backup module) against the UPGRADE database | `/healthz` ok with the release's schema head, bindings ok, `SYNTHETIC`; `/register` 201; unauthenticated `/mcp` 401; unauthenticated `/app/status` is the sign-in page only (200 with the sign-in link, no status text, no cookie, as the Worker test of H-2 §13); an unsigned `POST /agent/v1/agent_backup_manifest` is refused by K3 (400 `E-AGENT-MALFORMED`, which proves the backup login works; 503 would mean it does not); OAuth metadata 200; `wrangler tail` sees the calls and no `exceededCpu` (the tail counts as ready at its first event, after up to 90 s of `/healthz` calls; its messages are kept in `tail.err` of the run directory) |
| K4 (`--k4` only) | WP-09a increment C, before the Owner's real-Drive step: a synthetic test OpenPGP key pair (RSA 3072, kept as `~/.tfai-qa/k4/<run>/public.asc` and `secret.asc`) registered as the UPGRADE database's backup key; one backup agent with backup authority; its one-time registration code written to `~/.tfai-qa/k4/registration_code` (mode 600, never printed); `~/.tfai-qa/k4/current.env` names the database and the agent | Key, agent and code file present; then `docs/runbook/TFAI_K4_Backup_Setup.md` |
| SUMMARY | One JSON line between `-----8<-----` markers, no secrets and no host names | Paste it into the project thread |

Once the QA project holds the backup roles, R0's own role script refuses them; the R0 worlds are therefore installed with this release's `ops/db/00_roles.sql`, after `tools/r0_roles.py` has checked that it differs from R0's only by the WP-09a allowance (the same check as `tests/test_wp00_upgrade.py`). The upgrades pass the pasted owner URL to `release/upgrade.sh` as `TFAI_PG_ADMIN_URL`, so its ROLES step creates the WP-09a backup roles `tfai_bk_owner` and `tfai_backup` on the QA project the first time (the Neon owner role has CREATEROLE and BYPASSRLS, and `neon_superuser` holds `pg_read_all_data` with the admin option: `evidence/r1a/wp09a/neon_qa_probe_20261216.log`). The `tfai_backup` password is generated once into `secrets.env`; `ops/db/10_backup_roles.sql` never changes an existing role's password, so keep that file.

Two further modes use the database and agent named in `~/.tfai-qa/k4/current.env` and skip the UPGRADE, INTERRUPT, WORKER and K4 phases:

| Mode | Action |
|---|---|
| `--k4-check` | Reads, as the owner and read-only, what the K4 agent did: its status, its runs (`tfai_bk.backup_run`), its sets and the audited refusals. Prints a `TFAI-QA-K4-SUMMARY v1` block (outcomes, times, counts and codes; no hash, key, host or Drive identifier). PASS needs a set written and completed, re-verified in Drive and released, a later `SKIPPED_UNCHANGED`, no refused call and no refused signed request; after `--k4-revoke` also at least one `E-AGENT-REVOKED` refusal and no run after the revocation |
| `--k4-revoke` | Revokes the agent (`tfai_bk agent-revoke`) and removes the registration code file |

The production Worker `taxfinanceai` and the production Neon project are never used. Authenticated MCP calls and the `/app` sign-in need a Google OAuth client for the QA origin and a QA account the tester can sign in with; they are not part of this run.

## 2. Not run on Neon yet (release/upgrade.md P-5)

| Step | Reason | Where it is covered |
|---|---|---|
| Pre-upgrade archive backup (`tfai_backup`) | On Neon the owner role is not a superuser and cannot execute the Operator backup functions (`tfai_backup_lock_key`, `tfai_op_table_rows`); confirmed on the QA project 2026-12-16 (SQLSTATE 42501). The QA upgrades use `TFAI_UPGRADE_BACKUP=QA_NO_BACKUP`, which `upgrade.sh` accepts only for a `tfai_qa_*`/`tfai_test_*` database of data class `SYNTHETIC` | Local cluster (`tests/test_wp00_upgrade.py`); on Neon with the WP-09a backup role |
| Rollback by restore after the migration committed | The R0 restore needs `session_replication_role`, which Neon does not grant | Local cluster; on Neon with the WP-09a restore |

## 3. How to run (WSL)

Use the **Ubuntu-24.04 (WSL) terminal**, not MSYS2 UCRT64 or Git Bash (Known issue KI-05); the script stops at once on those. Prerequisites, as for the production install: git, psql 16 or 17, the repository's Python 3.12 venv, curl, jq, Node 22 with npx, and `npx wrangler whoami` showing your login. The go-live tool list did not include jq: `sudo apt-get install -y jq`. The script sets `npm_config_yes=true`, so `npx` fetches wrangler 4 without asking if it is not in your npx cache yet.

```bash
cd ~/taxfinanceai                                   # your checkout (its .venv is used)
git fetch origin <branch>                          # the branch named in the project thread, e.g. r1a/wp-09a-backup
git worktree add --detach ~/tfai-qa-src <commit>    # the commit named in the project thread
bash ~/tfai-qa-src/release/qa/qa_run.sh <commit>
```

When asked, paste the QA project's owner connection URL: Neon Console, project `tfai-stage3-qa-synthetic`, **Connect**, database `neondb`, connection pooling **off**. It is read silently and not stored, so paste it **once**. The script accepts the Console's `psql '…'` line, surrounding quotes or a `NAME=` prefix, and stops without connecting when the text holds the URL twice or a parameter it does not know. The run takes about 5 to 15 minutes. Copy the block between the `-----8<-----` lines into the project thread. Afterwards `git worktree remove ~/tfai-qa-src`.

`--database-only` runs the GUARD, UPGRADE and INTERRUPT phases without Cloudflare. `--k4` runs every phase and then K4; it needs `gpg` (`sudo apt-get install -y gnupg` if `gpg --version` fails). The real-Drive step that follows is `docs/runbook/TFAI_K4_Backup_Setup.md`.

## 4. State and clean-up

`~/.tfai-qa` (mode 700) keeps `secrets.env` (role passwords, secret key, channel key; generated once and reused because the roles are shared by the QA databases), `kv_id`, `runs/<run>/` (logs, JSON results, the generated `wrangler.qa.toml`; no secrets) and `k4/` (`current.env`; `registration_code` until `--k4-revoke`; one folder per `--k4` run with the synthetic test key pair, `secret.asc` kept for the restore drill of increment E). Each run leaves its two databases in the QA project; the Worker uses the newest UPGRADE database. Old QA databases are dropped only on the Owner's word. To remove the QA Worker: `npx wrangler delete taxfinanceai-qa`.

## 5. Builder dry run

A local PostgreSQL 17.12 cluster set up like the QA project (owner role without superuser, with BYPASSRLS, CREATEDB, CREATEROLE and the `pg_read_all_data`, `pg_write_all_data`, `pg_signal_backend`, `pg_monitor` memberships that Neon's `neon_superuser` carries; marker tables in `neondb`) and a stand-in for `npx wrangler` that records the calls without network. Logs: `evidence/r1a/wp00/qa_dry_run_*.log`. The HTTP checks of the WORKER phase cannot run in the builder container; the real run is the Owner's.
