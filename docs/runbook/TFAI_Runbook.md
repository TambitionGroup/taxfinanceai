# TaxFinanceAI runbook (B-22)

| Field | Value |
|---|---|
| Status | Builder draft. The steps marked **Owner** have not been run yet. Every step that touches Neon, Cloudflare or Google is **unverified** until the first deployment (ARCH-H1 plan, day 9) |
| Applies to | Architecture H-1: Cloudflare Worker `worker/`, Neon PostgreSQL 17, R2, Google sign-in. Synthetic data only until the Owner's go-live decision |
| Authority | TFAI-DEC-MVP-DEV-06E (B-22). Cloud resources and deployment are Owner actions (TFAI-DEC-MVP-ARCH-H1) |

Never put a secret in a file in this repository, in a chat, or in a ticket. Every secret below goes into the Cloudflare secret store (`wrangler secret put`) or into an Operator-only environment variable.

## 1. Accounts and tools (Owner)

| Item | Plan | Note |
|---|---|---|
| Cloudflare | Workers Free, R2, KV | CAD 0 within the free tiers. Hashing a 20 MiB upload may need Workers Paid: measure this in §7; the choice is an Owner decision |
| Neon | Free plan, PostgreSQL 17 | One project per instance |
| Google Cloud | OAuth client, type *Web application* | Consent screen in *Testing*, with the Owner's and the CPA's Google accounts as test users |
| Workstation | Node 22, `npx wrangler` (4.x), Python 3.12 with this repository's `.venv`, `psql` 17, `age` | |

## 2. Database on Neon (Owner; unverified)

1. Create the Neon project with PostgreSQL 17. In **Connect**, turn **connection pooling off** and copy the direct URL (host without `-pooler`): the migrations use session-level `SET ROLE` and advisory locks, which a transaction-mode pooler breaks. Keep the owner URL in the Operator environment only; read it with `read -rs TFAI_PG_SUPER_URL` so it does not enter shell history. Set `PGSSLMODE=require` for the Django connections.
   - Windows (Git Bash): also `export TFAI_PYTHON=.venv/Scripts/python.exe`, put the PostgreSQL 17 `bin` directory on `PATH`, and use `$TFAI_PYTHON` wherever this runbook shows `.venv/bin/python`.
2. Install roles and schema with the same script as a local install:

   ```sh
   export TFAI_PG_SUPER_URL='<Neon owner URL>'
   export TFAI_DB_HOST=<neon host> TFAI_DB_PORT=5432 TFAI_DB_NAME=<db>
   export TFAI_OPERATOR_DB_PASSWORD=<new> TFAI_DB_PASSWORD=<new> TFAI_SECRET_KEY=<new>
   ops/install_local.sh
   ```

   `ops/db/00_roles.sql` creates `tfai_migrator`, `tfai_app` and `tfai_svc`. It supports a cluster superuser and a managed-service owner such as `neondb_owner` (CREATEDB and CREATEROLE, no SUPERUSER). For the second, the script takes `SET` on `tfai_migrator` only for the database and schema ownership statements and gives it back; PostgreSQL's automatic ADMIN grant on the created roles remains (manage, not act as). It refuses to finish if the installer can still `SET ROLE` to or inherit a product role (`E-ROLE-CONTRACT`). Tested on a throwaway local cluster with a non-superuser owner (`tests/test_install_cloud.py`); on Neon itself this step is still unverified.
   - If a statement is refused, stop. Record the failure as a defect and do not work around it by hand.
3. Provision accounts with the Operator CLI. These are the only accounts that can sign in, and each e-mail must be the person's **Google** account e-mail:

   ```sh
   .venv/bin/python manage.py tfai_bootstrap --email owner@example.com --password-file <file>
   .venv/bin/python manage.py tfai_provision_user --email cpa@example.com --password-file <file>
   .venv/bin/python manage.py tfai_entitlement --email owner@example.com --grant COMPANY_CREATE
   ```

4. The Worker's `DATABASE_URL` is a connection URL for the role **`tfai_app`**, with the `TFAI_DB_PASSWORD` from step 2. Never use the owner URL here.

## 3. Cloudflare resources (Owner)

```sh
cd worker
npx wrangler login
npx wrangler r2 bucket create taxfinanceai-blobs
npx wrangler kv namespace create OAUTH_KV        # put the printed id into wrangler.toml [[kv_namespaces]]
```

1. **R2 API token.** In the Cloudflare dashboard, create an R2 API token with *Object Read & Write* on the bucket `taxfinanceai-blobs` only. The Worker uses it only to sign presigned URLs.
2. **CORS.** If uploads will come from a browser, add an R2 CORS rule allowing `PUT` from that origin. Uploads by `curl` need no rule.
3. **Variables.** In `wrangler.toml`, set `PUBLIC_ORIGIN` (for example `https://taxfinanceai.<account>.workers.dev`), `R2_ACCOUNT_ID` and `R2_BUCKET`. These are not secrets.
4. **Secrets.**

   ```sh
   npx wrangler secret put DATABASE_URL          # tfai_app URL (§2.4)
   npx wrangler secret put GOOGLE_CLIENT_ID
   npx wrangler secret put GOOGLE_CLIENT_SECRET
   npx wrangler secret put TICKET_SECRET         # 32+ random characters
   npx wrangler secret put R2_ACCESS_KEY_ID
   npx wrangler secret put R2_SECRET_ACCESS_KEY
   ```

## 4. Google OAuth client (Owner)

Create an OAuth client of type *Web application* with these settings:
- authorized redirect URI: exactly `<PUBLIC_ORIGIN>/callback`;
- scopes: `openid` and `email`.

Put the client id and secret into the Worker secrets (§3).

## 5. Deploy (Owner)

```sh
cd worker && npm ci --ignore-scripts && npx wrangler deploy
curl -s <PUBLIC_ORIGIN>/healthz        # expect: ok
```

Deploy only a commit that has a release record (§9).

## 6. Connect Claude (Owner)

Add a custom connector with the URL `<PUBLIC_ORIGIN>/mcp`.
1. Sign in through the consent page and then Google.
2. A Google account that was not provisioned is refused with `E-SIGNIN-UNKNOWN`.

## 7. End-to-end check (Owner with the builder; synthetic data only)

Each row below is an acceptance step for ARCH-H1 §8.

| # | Step | Expect |
|---|---|---|
| 1 | `company_list` | only your companies |
| 2 | `source_upload_begin` for a synthetic CSV statement; then `curl -T stmt.csv '<upload_url>'`; then `source_upload_complete` | the source is registered with the SHA-256 of the file you sent (`sha256sum stmt.csv`) |
| 3 | `statement_import`, `transaction_list` | lines in minor units, balance state |
| 4 | `source_download_link`, then download | the same bytes. The link stops working after 5 min |
| 5 | Sign in as a second, provisioned account with no membership; call `source_list` on your company | `E-NOT-FOUND` |
| 6 | Revoke that account's connection (Operator SQL: `UPDATE tfai_connection SET revoked_at = now() WHERE user_id = …`), then call again | refused at once |
| 7 | Upload a file close to 20 MiB; check the Worker's CPU time in the dashboard | within the plan limit, or an Owner decision on Workers Paid |

Record the results in a dated evidence note under `evidence/` (Owner/integration evidence). Do not mix it with builder runs.

## 8. Operations (Operator)

| Task | Command / action |
|---|---|
| Maintenance on/off | `manage.py tfai_maintenance --on` / `--off`. Writing tools then answer `E-MAINTENANCE` |
| Deactivate an account | `manage.py tfai_account --email … --deactivate`. Its connection stops working on the next call |
| Backup | `manage.py tfai_backup --out <archive> --recipient <age public key>`, instance in maintenance, with `TFAI_BACKUP_DB_URL` set. **Open item:** under H-1 the originals are in R2. Before go-live, the R2 objects under `<company_id>/` must be copied into `TFAI_BLOB_ROOT` (same key layout) before the backup, and copied back to R2 after a restore. This procedure is not yet automated or tested |
| Verify / restore | `manage.py tfai_backup_verify --archive … --identity …`, then `manage.py tfai_restore …` into a fresh, empty instance. Companies come back quarantined (FC-10.03) and are released by their Owner |
| Integrity | `manage.py tfai_integrity_check`. Under H-1 it checks `TFAI_BLOB_ROOT`, not R2: the same open item as for backup |
| OAuth housekeeping | Expired grants expire by KV TTL. No cron is configured |
| Secret rotation | `wrangler secret put …` then `wrangler deploy`. Rotating `TICKET_SECRET` invalidates upload tickets in flight (15 min) |

## 9. Release procedure (builder; T12-05)

1. On a clean tree at the commit to release, run `ops/evidence_run.sh`: a FULL builder run under `evidence/runs/<run_id>/`. Commit that evidence.
2. Run `ops/release_record.py evidence/runs/<run_id>`. It refuses if any of these hold:
   - the tree is dirty;
   - the run is not FULL or not clean;
   - a test failed or was skipped;
   - an outbound attempt was recorded;
   - an evidence file does not match its recorded hash;
   - anything other than `evidence/` and `release/` changed after the tested commit.

   Otherwise it writes `release/<run_id>/TFAI_Release_Record.json` and `.md`. These hold the tested commit, the head, the fixture hashes, the evidence file hashes and the per-assertion builder and independent status.
3. Commit the record. Its status is `BUILDER_RELEASE_CANDIDATE`. Independent acceptance (the ChatGPT records) and the Owner's go-live decision are separate. The record never claims either.

## 10. Go-live prerequisites still open (for the Owner's decision)

- Independent reviews: REV-012 (DEV-06D), REV-013 (S03R delta), REV-014 (Worker); blocking findings corrected and re-reviewed.
- §2 install verified on Neon; §7 end-to-end check passed.
- R2 backup and restore reconciliation (§8 open item; ARCH-H1 §8.2).
- The CPU limit for 20 MiB hashing (§7 step 7).
- Merge to `main`, and the go-live decision itself.
