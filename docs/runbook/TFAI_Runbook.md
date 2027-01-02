# TaxFinanceAI runbook (B-22)

| Field | Value |
|---|---|
| Status | Phase 1 **DEPLOYED and TAGGED** (`v0.1.0-phase1` = `main` `554159c`, release `20261205T024244Z-a60656`, data class `REAL`; record `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md`). Production acceptance pending; not ACCEPTED. §1 to §5 and §8.3 were executed by the Owner on Neon, Cloudflare and Google (2026-12-04 to 2026-12-11); the rest of this runbook is builder-tested only unless an evidence note says otherwise |
| Applies to | Architecture H-1 as amended by H-2 (`docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md` rev 6): Cloudflare Worker `worker/`, Neon PostgreSQL 17, Google sign-in; originals in the Owner's Google Drive, no R2. Synthetic data only until the real-data admission of H-2 §11 |
| H-2 status | Parts I-1 to I-4 (DEV-06G) implemented, builder-tested against a synthetic Drive and a local database only: R2 and the blob store are removed; sources are candidates proven by the Owner-run verifier; sweep, recovery, root registration and the export to Drive are Operator commands (§8.1); the Worker is bound to its instance, registrations are limited, identities are bound by the Owner, upgrades and rollbacks follow §8.2. Not independently reviewed. Admission and the web approval app (I-5) are open |
| Authority | TFAI-DEC-MVP-DEV-06E (B-22). Cloud resources and deployment are Owner actions (TFAI-DEC-MVP-ARCH-H1) |

Never put a secret in a file in this repository, in a chat, or in a ticket. Every secret below goes into the Cloudflare secret store (`wrangler secret put`) or into an Operator-only environment variable.

## 0. Hosting locations and recovery targets (NFR-015; WP-01)

Plain statement for this installation; the reasons and sources are in `docs/architecture/TFAI_Hosting_and_Recovery_Targets.md`. Every release record repeats these values in `hosting`; `tools/release_evidence.py check-release` reports a missing value as a PRE_DEPLOYMENT gap.

| Item | Value |
|---|---|
| Database region | Neon, AWS US East 2 (Ohio), United States, for both the production and the QA project. Neon offers no Canadian region to this account (checked 2026-12-16) |
| Worker deployment | Cloudflare Workers Free, global network, no placement setting: each request runs in the Cloudflare data center closest to where it was received. The Worker keeps no business records |
| Google Drive location | The Owner's Google account. Google chooses where the files are stored; no Canadian location can be selected or shown |
| RPO target | 24 hours (nightly encrypted backup set in Drive from WP-09a; until then, the age of the last Owner-run `tfai_backup`) |
| RTO target | 2 working days (restore of the Drive set into a fresh Neon database, TFAI-BDR-S3-001 §11) |

Records location (NFR-017): with the database in the United States, set F-027 to `OUTSIDE_CANADA`; the status view then shows "CRA records arrangement required" until F-028 holds the arrangement or permission reference.

## 1. Accounts and tools (Owner)

| Item | Plan | Note |
|---|---|---|
| Cloudflare | Workers Free, KV | CAD 0, no payment method (D-01). No R2: the Worker holds no original and does no hashing (H-2 §1, §12) |
| Neon | Free plan, PostgreSQL 17 | One project per instance |
| Google Cloud | OAuth client, type *Web application* | Consent screen in *Testing*, with the one user's Google account as test user (FSD 1.0 FU-35: one user) |
| Workstation | Node 22, `npx wrangler` (4.x), Python 3.12 with this repository's `.venv`, `psql` 17, `age` | |

## 2. Database on Neon (Owner; unverified)

1. Create the Neon project with PostgreSQL 17. In **Connect**, turn **connection pooling off** and copy the direct URL (host without `-pooler`): the migrations use session-level `SET ROLE` and advisory locks, which a transaction-mode pooler breaks. Keep the owner URL in the Operator environment only; read it with `read -rs TFAI_PG_SUPER_URL` so it does not enter shell history. Set `PGSSLMODE=require` for the Django connections.
   - Windows (Git Bash): also `export TFAI_PYTHON=.venv/Scripts/python.exe`, put the PostgreSQL 17 `bin` directory on `PATH`, and use `$TFAI_PYTHON` wherever this runbook shows `.venv/bin/python`.
2. Install roles and schema with the same script as a local install:

   ```sh
   export TFAI_PG_SUPER_URL='<Neon owner URL>'
   export TFAI_DB_HOST=<neon host> TFAI_DB_PORT=5432 TFAI_DB_NAME=<db>
   export TFAI_OPERATOR_DB_PASSWORD=<new> TFAI_DB_PASSWORD=<new> TFAI_SECRET_KEY=<new> TFAI_BACKUP_DB_PASSWORD=<new>
   ops/install_local.sh
   ```

   The script never gives psql a password as an argument, which any local user can read while psql runs: it passes the URL without its password and the password as `PGPASSWORD` in psql's environment only (`ops/pg_target.py`, review finding R1A-REV-003). `TFAI_PG_SUPER_URL` may also be written without the password, with the password in `PGPASSWORD`.

   `ops/db/00_roles.sql` creates `tfai_migrator`, `tfai_app` and `tfai_svc`. It supports a cluster superuser and a managed-service owner such as `neondb_owner` (CREATEDB and CREATEROLE, no SUPERUSER). For the second, the script takes `SET` on `tfai_migrator` only for the database and schema ownership statements and gives it back; PostgreSQL's automatic ADMIN grant on the created roles remains (manage, not act as). It refuses to finish if the installer can still `SET ROLE` to or inherit a product role (`E-ROLE-CONTRACT`). Tested on a throwaway local cluster with a non-superuser owner (`tests/test_install_cloud.py`); on Neon itself this step is still unverified.
   - If a statement is refused, stop. Record the failure as a defect and do not work around it by hand.
3. Provision the one account with the Operator CLI. It is the only account that can sign in, and its e-mail must be the user's **Google** account e-mail. The user is a company Owner, or one CPA, and is the Owner of every company they manage (FSD 1.0 FU-35). Once any account exists, `tfai_bootstrap` and `tfai_provision_user` refuse with `E-SECOND-USER`:

   ```sh
   .venv/bin/python manage.py tfai_bootstrap --email owner@example.com --password-file <file>
   .venv/bin/python manage.py tfai_entitlement --email owner@example.com --grant COMPANY_CREATE
   ```

4. The Worker's `DATABASE_URL` is a connection URL for the role **`tfai_app`**, with the `TFAI_DB_PASSWORD` from step 2. Never use the owner URL here.

## 3. Cloudflare resources (Owner)

```sh
cd worker
npx wrangler login
npx wrangler kv namespace create OAUTH_KV        # put the printed id into wrangler.toml [[kv_namespaces]]
```

1. **Variables.** In `wrangler.toml`, set `PUBLIC_ORIGIN` (for example `https://taxfinanceai.<account>.workers.dev`). It is not a secret. `FORMER_ORIGIN` stays empty until the address changes (§3.1).
2. **Secrets.**

   ```sh
   npx wrangler secret put DATABASE_URL          # tfai_app URL (§2.4)
   npx wrangler secret put GOOGLE_CLIENT_ID
   npx wrangler secret put GOOGLE_CLIENT_SECRET
   npx wrangler secret put TFAI_CHANNEL_KEY      # REV-024: 64 hex characters, e.g. from `openssl rand -hex 32`
   npx wrangler secret put SIN_KEY               # WP-14, from schema head 51: 64 hex characters, `openssl rand -hex 32`
   ```

   `SIN_KEY` encrypts the social insurance numbers of the employees (TFAI-FD-R1B2-001 FU-40). It is never in the database, a backup, the repository or a message. **Keep one copy with the offline backup key**: Cloudflare does not return a deployed secret, and without the key the stored numbers cannot be read again. After a loss, set a new key and type each number again on the Payroll page. A key other than the one that encrypted a number gives `E-SIN-KEY`, and no file is written. Payroll works without the key except for typing a number, the T4 drafts and the employee list. There is no rotation command: a new key means typing the numbers again.

   The same `TFAI_CHANNEL_KEY` is recorded in the database by the Operator: `TFAI_CHANNEL_KEY=<the key> manage.py tfai_channel_key` (prints `CHANNEL_KEY_SET fingerprint=…`; the key is never printed; `--rotate` replaces it, then update the Worker secret at once). The Worker proves with it, for every MCP call, the verified OAuth grant (client id, user, connection, tool, time, single-use nonce); without a matching key the database refuses every MCP tool call (`E-CHANNEL`). REV-025 H2L-N02: `TFAI_CHANNEL_KEY=<the key> manage.py tfai_channel_key --verify` compares the Worker's key with the recorded one and changes nothing (`CHANNEL_KEY_MATCH fingerprint=…`, or `E-CHANNEL-KEY-MISMATCH` with both fingerprints); run it after every deployment, every rotation, every restore and every rollback. It compares the key given to the command; Cloudflare does not return a deployed secret. A rotation (`--rotate`) waits for every MCP call in flight (REV-026 H2M-B01), so the old key is valid exactly until it commits. The MCP entry step accepts only READ COMMITTED transactions (`E-CHANNEL-ISOLATION` otherwise); the Worker uses the default. REV-027 advice H2N-N02: never set `tfai_clock_override` in a deployed instance (it exists for tests; it would move proof freshness and nonce retention), and keep the database host clock synchronized without large steps: proof freshness (±120 s) and nonce retention (10 minutes) are judged on the same clock, which is safe while it moves monotonically; a step of more than about 6 minutes forward that is later corrected back could let the cleanup remove a nonce whose proof becomes fresh again. The recorded key is readable only by the function owner `tfai_svc` and by the Operator role `tfai_migrator` (the owner of every table), never by the runtime role `tfai_app`. Clear the variable from the shell afterwards.

   Secrets of the H-1 release that are no longer used (`TICKET_SECRET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`) are deleted with `npx wrangler secret delete <name>` if they were ever set.

### 3.1 Changing the web address (TFAI-DEC-NEXT-006, R-239)

The address of an installation is a value of its configuration and stands nowhere in the program. To change it:

1. In Cloudflare, add the new address to the Worker as a *custom domain* (Workers & Pages → the Worker → Settings → Domains & Routes). The former address stays connected.
2. In Google Cloud, add the redirect URIs of §4 for the new address. Keep those of the former address until step 5.
3. In the production `wrangler.toml` set `PUBLIC_ORIGIN` to the new address and `FORMER_ORIGIN` to the one used so far, then deploy (§5) and read `<PUBLIC_ORIGIN>/healthz`.
4. Open a page at the former address: it leads to the same page at the new one, where a person signs in once. Install the app again from the new address and switch its notifications on again there; an installed app belongs to the address it was installed from.
5. The assistants and the Drive agent go on at the former address (`/mcp`, `/agent`). Move each to the new address when it suits: add the connector again with `<PUBLIC_ORIGIN>/mcp`, and enter the new address as `TFAI_K2_URL` in the Script Properties of the agent. After the last one, set `FORMER_ORIGIN` to empty, deploy, and remove the former redirect URIs.

A sign-in that was started at the former address starts again at the new one; no code of Google is passed on between the two.

### 3.2 The platform: its Drive, its keys and its AI (TFAI-DEC-NEXT-006)

Only the installation that is the platform needs these; the other two editions leave them out.

1. **Two more secrets.** `npx wrangler secret put STORE_KEY` (64 hex characters, `openssl rand -hex 32`): it encrypts the permission of the platform's Drive accounts, the own AI keys of CPAs and users, and the nightly copies of the files. **Keep one copy with the offline backup key**: without it the copies cannot be read. `npx wrangler secret put AI_KEY`: the key of the AI service for the platform's AI. Without `AI_KEY` nothing is read by the platform's AI; own keys still work.
2. **Two Google accounts.** On the page Administration connect the account that keeps the files, then another account for the encrypted copies. The program asks for `drive.file` only: it reaches the folders and files it made itself and nothing else in the account. It gives nobody a permission in these accounts.
3. **Timer.** `wrangler.toml` has a second timer, every ten minutes; it copies files, checks them and lets the AI work on. The daily run stays.
4. **Plan of Cloudflare.** Copying large files and calls to the AI take more computing time than the free plan gives to one request (10 ms); they need the paid plan, which is a cost the Owner approves first.
5. **AI.** On the page Administration enter the model, its price per million tokens with the first day and the source, the amount per month for the whole platform, and an allowance for each account (0 at first). The switch stays off until the Owner decides otherwise. Compare the amounts of a closed month with the bill of the service there.
6. **Self-registration** stays off until the Owner opens the platform. It cannot be switched on before terms of use are published on the same page.

### 3.3 The owner's own Outlook mailbox (TFAI-DEC-NEXT-007; OD-206, OD-207)

Only for an installation whose owner wants the invoices of an Outlook mailbox to come in by themselves. Without the three secrets nothing else changes, and the button **Connect Outlook** stays grey.

1. **Registration at Microsoft** (free, [Microsoft Entra admin center](https://entra.microsoft.com) → App registrations). Accounts: any Microsoft Entra tenant and personal Microsoft accounts. Platform *Web* with the redirect URI `<PUBLIC_ORIGIN>/app/outlook/callback`; Microsoft compares it character by character. Delegated permissions of Microsoft Graph: `Mail.Read` and `offline_access`. `User.Read`, which Microsoft adds by itself, does no harm; the program does not ask for it. Never add `Mail.ReadWrite`, `Mail.Send` or an application permission.
2. **Three secrets of the Worker.** Microsoft shows the value of a client secret only once. None of the three is in the repository, a message or the database.

   ```sh
   npx wrangler secret put MS_CLIENT_ID          # Application (client) ID
   npx wrangler secret put MS_CLIENT_SECRET      # the value of the client secret, not its ID
   npx wrangler secret put MS_SECRET_ENDS        # its last day, YYYY-MM-DD
   ```

   `STORE_KEY` (§3.2) must be set: it encrypts the permission that Microsoft gives. The settings page warns 30 days before the last day of the secret.
3. **Agent in Google.** Paste the current `agent/k4/desk.js` and `agent/k4/intake.js` into the Apps Script project.
4. **Folder and sign-in.** In Outlook create the mail folder that the settings page names (`Invoice <company code>`), at the top level or directly in the Inbox. Then press **Connect Outlook** and accept. The page of Microsoft shows the name of the registration.
5. **Trial of the real connection** with invented invoices, before the function counts as working. Until every row has passed, report it as NOT_EXECUTED. The state is always reported in four parts: implementation, automated tests, trial of the real connection, readiness for production.
   The program reads only: it checks the permissions of every access that Microsoft gives, knows six reading calls of Microsoft Graph (`outlook.js`), and the outgoing guard of the Worker refuses every method but GET at that host (`egress.js`).

   | # | Step | Expect |
   |---|---|---|
   | 1 | Connect Outlook | "Connected", the mailbox shown only in part |
   | 2 | One message with a PDF and one whose text is the invoice lie in the folder; read the Inbox | two files in the Inbox folder of the company, each with its message named as the source |
   | 3 | Read the Inbox again; then let Claude look at the same folder | nothing is saved twice |
   | 4 | The day after, read again | the access was renewed without a sign-in ("Permission renewed") |
   | 5 | Look at the two messages in Outlook | unchanged: not moved, not marked as read, not answered |
   | 6 | Disconnect | nothing more is read; the files saved before stay |

6. **New secret.** Create the second secret at Microsoft, enter it (step 2) together with its last day, read the Inbox once, then delete the old one at Microsoft. The connection stays.
7. **New web address** (§3.1). Add the redirect URI of the new address to the registration first. The connection that exists goes on.

**Limit of a registration that other programs use as well.** Each program can have its own redirect URI, database and encryption key, so permissions and documents of this program are not visible to the others. The identity itself is not separate:

- The page of Microsoft shows one name for all of them. Whoever takes the consent back at Microsoft ends the access of all of them.
- All use the same client secret. Whoever knows it can act towards Microsoft as any of them. A change of the secret must reach all of them before the old one is deleted; such a registration holds [at most two secrets](https://learn.microsoft.com/en-us/entra/identity-platform/supported-accounts-validation).
- Microsoft can give a program [every permission that a person has granted to its registration](https://learn.microsoft.com/en-us/entra/msal/javascript/browser/resources-and-scopes#consent-lifetime), whatever it asked for. The program therefore checks each access and refuses one that could change or send mail (`E-MAIL-WIDE`); nothing is read until that permission is gone or the program has a registration of its own.
- Microsoft itself advises [a registration for each program](https://learn.microsoft.com/en-us/security/zero-trust/develop/app-registration#app-registration-best-practices).

**Way to a registration of its own (prepared, not carried out; needs the Owner's approval).** No change of the program or the database is needed.

1. Make a new registration as in step 1, with the name of this program and the same redirect URI, and a client secret of its own.
2. In the settings press **Disconnect**. The permission of the shared registration is erased here.
3. Enter the three secrets with the new values (step 2 above).
4. Press **Connect Outlook** and accept once. Messages taken before are known by sender, time and subject, not by the registration, so none comes in twice.
5. Repeat rows 1 to 5 of the trial.
6. In the shared registration remove the redirect URI of this program. If its secret was known to more people than necessary, create a new one there for the other programs.

To go back before step 6: Disconnect, enter the former three values, connect again.

## 4. Google OAuth client (Owner)

Create an OAuth client of type *Web application* with these settings:
- authorized redirect URIs: exactly `<PUBLIC_ORIGIN>/callback` (the assistant connection, Claude or ChatGPT) and `<PUBLIC_ORIGIN>/app/callback` (the web approval application, §8.3); on the platform also `<PUBLIC_ORIGIN>/app/drive/callback` (the page Administration, to connect the Drive of the platform);
- scopes: `openid` and `email`.

Put the client id and secret into the Worker secrets (§3).

A second OAuth client, of type *Desktop app*, in the same Google Cloud project, is used only by the Owner-run custody commands on the Owner's computer (§8.1; H-2 §4.2). Its scope is `https://www.googleapis.com/auth/drive.readonly` only. Download its client JSON to the Owner's computer and point `TFAI_DRIVE_CLIENT_FILE` at it; never commit it. While the consent screen is in *Testing*, Google expires the refresh token after 7 days and the commands answer `E-DRIVE-REAUTH`: run `tfai_drive_login` again.

A third OAuth client, also of type *Desktop app*, is the export writer (H-2 §8.1). Its scope is `https://www.googleapis.com/auth/drive.file` only: it reaches only the folders and copies it creates itself. Point `TFAI_DRIVE_WRITER_CLIENT_FILE` at its client JSON and sign it in with `tfai_drive_login --writer`; never commit it.

## 5. Deploy (Owner)

1. Print the binding of the target database and put its values into `worker/wrangler.toml` `[vars]` (H-2 §9 H-01; they are not secrets): `manage.py tfai_contract` → `INSTANCE_UID`, `CONTRACT_DIGEST`, `SCHEMA_HEAD_MIN` = `SCHEMA_HEAD_MAX` = `schema_head`, `DEPLOY_EPOCH`, `DATA_CLASS` (`SYNTHETIC` until real-data admission, then `REAL`: the admitted instance refuses a build for the other class).
2. Deploy and check readiness:

```sh
cd worker && npm ci --ignore-scripts && npx wrangler deploy
curl -s <PUBLIC_ORIGIN>/healthz        # expect: {"ok":true,"schema_head":4,"schema_range":[4,4],"bindings_ok":true,"data_class":"SYNTHETIC"}
```

A `503 {"ok":false}` means the database is unreachable or the build's binding does not match (wrong instance, contract, schema head or epoch). Deploy only a commit that has a release record (§9). When the release changes the tool-catalogue digest (the release record names it), start a new Claude conversation afterwards (H-07).

Client registrations (`/register`) are limited to 20 per UTC day (`429` beyond, H-04).

## 6. Connect your AI assistant: Claude or ChatGPT (Owner)

TaxFinanceAI runs with either assistant alone, or both (TFAI-DEC-MVP-DEV-06H H-02). Both use the same MCP endpoint `<PUBLIC_ORIGIN>/mcp` with OAuth (dynamic client registration); each connection is its own OAuth client and is recorded as such in the audit.
- **Claude:** Settings → Connectors → *Add custom connector*, URL `<PUBLIC_ORIGIN>/mcp`.
- **ChatGPT:** on the Plus plan the setting is not under Settings → Apps → Advanced settings (KI-06). Use Plugins → Add → *Add custom MCP server*, URL `<PUBLIC_ORIGIN>/mcp`, authentication *OAuth*. Write tools were confirmed on Plus on 2026-12-05 (`company_create` succeeded on the then synthetic instance). Plan names and menus are OpenAI's and may change; if the path differs, look for *custom MCP server* or *developer mode* (https://developers.openai.com/api/docs/guides/developer-mode).
- Keep the assistant's own **Google Drive connector off** (Claude and ChatGPT) while the compliance decision says `AI_DRIVE_CONNECTOR` `NOT_USED` (KI-11). Files reach `30-Processed` through `tfai_drive_copy` (§8.1).
1. Sign in through the consent page and then Google. Click *Allow* once: the page redirects to Google (D2-01: the consent page's `form-action` names exactly Google's sign-in and the client's validated redirect origin; a second *Allow* of the same page shows *Cannot connect TaxFinanceAI*, start again from your AI assistant).
2. The first time, the page says the Google account is not linked yet and shows an identifier (the Google subject). The person gives it and their e-mail to the Owner, who runs `manage.py tfai_identity_bind --email <account e-mail> --sub <identifier>` (H-05). Then sign in again. Sign-in never links an account by its e-mail address.

## 7. End-to-end check (Owner with the builder; synthetic data only)

Each row below is an acceptance step for ARCH-H1 §8.

| # | Step | Expect |
|---|---|---|
| 1 | `company_list` | only your companies |
| 2 | Put a synthetic CSV statement into `20-Inbox`; Claude copies it to `30-Processed`, then `source_batch_open` and `source_candidate` | while the instance is `SYNTHETIC`: `E-DATA-CLASS` for an ordinary company (§8.3). The custody path is exercised by the drill company (§8.3 steps 1–8); after admission: a `PENDING` candidate |
| 3 | After admission only: `manage.py tfai_source_verify --batch <batch_id> --as <Owner e-mail>` (§8.1), then `statement_import`, `transaction_list` | the source is `VERIFIED` with the SHA-256 of the file (`sha256sum`); lines in minor units, balance state |
| 4 | Retired tools `source_upload_begin`, `source_download_link` | `E-TOOL-UNKNOWN` |
| 5 | Call `source_list` with a company id that is not one of yours (a random UUID) | `E-NOT-FOUND`, the same answer as for a foreign company |
| 6 | Revoke your connection (Operator SQL: `UPDATE tfai_connection SET revoked_at = now() WHERE id = …`), then call again; connect again from the AI host afterwards | refused at once |
| 7 | Measure the Worker's CPU and subrequests per tool call and sign-in (H-2 §9 H-06; part I-4) | within the free plan |

Record the results in a dated evidence note under `evidence/` (Owner/integration evidence). Do not mix it with builder runs.

## 8. Operations (Operator)

| Task | Command / action |
|---|---|
| Maintenance on/off | `manage.py tfai_maintenance --on` / `--off`. Writing tools then answer `E-MAINTENANCE` |
| Deactivate an account | `manage.py tfai_account --email … --deactivate`. Its connection stops working on the next call |
| Backup | `manage.py tfai_backup --out <archive> --recipient <age public key>`, instance in maintenance, with `TFAI_BACKUP_DB_URL` set. The archive holds the database and its source inventory only (H-2 §10). The originals are protected by the Owner's independent Drive backup (D-13; attestation command in part I-4) |
| Verify / restore | `manage.py tfai_backup_verify --archive … --identity …`, then `manage.py tfai_restore …` into a fresh, empty instance. Companies come back quarantined (FC-10.03). For each company run `manage.py tfai_source_sweep --company <id> --restore` (§8.1); `company_release` answers `E-RESTORE-SWEEP-REQUIRED` until a complete restore sweep exists and every source a restore obligation depends on is recoverable (H-2 §6, §10) |
| Custody | The blob integrity check is retired with the blob store (H-2 §12). Custody of the originals is observed by `tfai_source_sweep` (§8.1), at least once per freshness window (`tfai_instance.custody_freshness_days`, default 7); an unconfirmed source blocks approvals, attestations and exports that depend on it (`E-EVIDENCE-NOT-RECOVERABLE`) |
| OAuth housekeeping | Expired grants expire by KV TTL. No cron is configured |
| Independent backup coverage (H-2 §10) | After each run of the Owner's independent backup: `manage.py tfai_backup_manifest --company <id> --dir <local backup folder> --out manifest.json`, then `manage.py tfai_backup_attest --company <id> --manifest manifest.json --as <Owner e-mail>`. `worklist` shows the verified sources not yet covered |
| Secret rotation | `wrangler secret put …` then `wrangler deploy` |

### 8.1 Owner-run custody commands (H-2 §2.2, §4, §6, §7, §8; parts I-2 and I-3)

Run on the Owner's computer with the Operator environment (`TFAI_OPERATOR_DB_USER=tfai_migrator`), plus `TFAI_DRIVE_CLIENT_FILE` (the verifier's Desktop-app client JSON, §4), `TFAI_DRIVE_WRITER_CLIENT_FILE` (the export writer's, for the export commands) and `TFAI_DRIVE_ACCOUNT` (the Owner's Google account e-mail). Every command refuses with `E-DRIVE-ACCOUNT` when the signed-in Google account is another one. Drive is only read, except by the writer (`drive.file`), which writes only into folders it created itself. The one user runs `tfai_source_verify` for each of their companies with the Drive that holds its originals (Owner amendment A-1; FSD 1.0 FU-35).

| Task | Command |
|---|---|
| Sign in to Drive (both clients, **once a week**) | `PYTHONUNBUFFERED=1 manage.py tfai_drive_login` and then `… tfai_drive_login --writer`, without a pipe (KI-03). Refresh tokens of the *Testing* OAuth app expire after 7 days (KI-02): sign in again weekly or on `E-DRIVE-REAUTH`. On WSL, if Chrome shows *This site can't be reached* for the `127.0.0.1` redirect, send that address to the listener from a second Ubuntu terminal with `curl -s '<address>'` and never share it (KI-01; Owner steps §7). Open the printed address, sign in, allow read-only Drive. The refresh token goes to the OS credential store (`keyring`) or `~/.tfai/drive_token.json` (mode 0600; refused if readable by others). Nothing else is printed |
| Register the folders | `manage.py tfai_drive_root_register --company <id> --role INBOX --folder-id <20-Inbox id>`, then the same with `--role PROCESSED` and the `30-Processed` id. The folder must be in My Drive (not a shared drive), have one parent and not overlap another company's folder. `EXPORTS` is registered by the export writer (part I-3) |
| Copy folder for an assistant that cannot copy Drive files (once per company; DEV-06H H-02) | With ChatGPT, or any assistant without a Drive connector that can copy, register only the `INBOX` root yourself, then `manage.py tfai_processed_root_init --company <id>`: the writer creates `TFAI-Processed-<company>` at the top of My Drive and the verifier registers it as the `PROCESSED` root (`E-PROCESSED-ROOT-EXISTS` if the company has one). Needs `OPERATOR_COPY` `PERMITTED` (§8.3) and both client files |
| Copy Inbox files (DEV-06H H-02) | `manage.py tfai_drive_copy --company <id> --inbox-file-id <id> [--inbox-file-id <id> …]`: for each file the verifier reads it (it must be in the company's `INBOX` root, CSV, plain text or PDF, not trashed, one parent, unchanged while read), the writer uploads the same bytes under the same name into the `PROCESSED` root, and the verifier reads the copy back. Prints `COPIED {…}` with `inbox_file_id` and `copy_file_id`: give both ids to the assistant for `source_candidate`, then verify the batch as usual. Nothing is recorded by the copy itself; a refusal (`E-COPY-SOURCE`, `E-COPY-MEDIA`, `E-COPY-READBACK`, `E-COPY-WRITER-ACCESS`) writes nothing or names the copy to trash |
| Verify a batch | `manage.py tfai_source_verify --batch <batch_id> --as <e-mail>`. Each `PENDING` candidate becomes `VERIFIED` or `REJECTED` with a reason; a temporary Drive error leaves it `PENDING` (run again). `--report` lists copies without a candidate and candidates without a copy and changes nothing |
| Sweep | `manage.py tfai_source_sweep --company <id> [--max N] [--restore]`. Prints counts (`unchanged`, `changed`, `relocated`, `unavailable`, `deleted`, `skipped`); `CHANGED`, `RELOCATED`, `DELETED`, and `UNAVAILABLE` beyond the window raise one HIGH `SOURCE_INTEGRITY` exception per source |
| Export folder (once per company) | `manage.py tfai_export_root_init --company <id>`: the writer creates `TFAI-Exports-<company>` at the top of My Drive and the verifier registers it. Never point it at a folder made in the Drive UI: the writer cannot write there (`E-EXPORT-WRITER-ACCESS`) |
| Export to Drive | 1. In the conversation the Owner calls `export_open` (returns `export_id`). 2. `manage.py tfai_export_write --export <id>`: one sub-folder under the export folder, every exportable item copied and read back; run again after an interruption. 3. `manage.py tfai_export_finalize --export <id> --as <Owner e-mail>`: fresh readback, then `INCOMPLETE`, `INVENTORY_REPORT_COMPLETE` or `EVIDENCE_PACKAGE_COMPLETE` with a manifest SHA-256. `export_status` shows the result and whether the package is still current. Do not move or replace files in the export folder: that ends the package's currency. (REV-023 H2I-B02) A readback counts only under the EXPORTS root generation the export folder was bound under; registering the EXPORTS root again (even the same folder) ends it. Each upload holds the registry for its check, upload and record, so a root registration or a compliance decision waits for an upload in flight. (REV-024 H2I-B02) The source copy is checked inside the upload's transaction (current PROCESSED root, active binding, identity lock); the destination folder and the EXPORTS root are created only after the registry lock and under the root current then; completion and custody transfer hold the registry lock to their commit |
| Custody transfer | `custody_record` with `status=COMPLETE`, `evidence_source_id` and the `export_id` of a current `EVIDENCE_PACKAGE_COMPLETE` export; otherwise `E-EXPORT-INCOMPLETE` |
| Recover | Put the file from the independent backup into `30-Processed` through the Drive UI, then `manage.py tfai_source_recover --company <id> --source <id> --file <backup file> --copy-file-id <new copy id> --as <e-mail>`. Both the local file and the new copy must have the proven SHA-256 (`E-RECOVER-HASH` otherwise); the copy becomes the next binding |

### 8.1a Company settings rendition (WP-01; OPS-014, FSD 1.0 FU-28)

| Task | Command |
|---|---|
| Write the accepted settings as a Google Doc | `manage.py tfai_settings_render --company <id>`, with the Operator environment and both Drive clients of §8.1 (the verifier and the export writer), after the company's `EXPORTS` root exists (`tfai_export_root_init`). The writer uploads the rendition of the company's ACCEPTED settings version as a Google Doc (`application/vnd.google-apps.document`) into the `EXPORTS` root and the database records its file id and version. Prints `SETTINGS_RENDERED` with the version, or `SETTINGS_RENDITION_CURRENT` when that version already has a rendition. A pending (unconfirmed) version produces nothing. The Doc is a copy for reading: editing it changes nothing in the product, and the product never reads it back |

### 8.2 Upgrade, rollback and measurements (H-2 §9 H-02, H-06)

**Upgrade.** `tfai_maintenance --on` (drains writers) → create a Neon backup branch and check it exists with the same head as main → `migrate` → `tfai_epoch_bump` → `tfai_contract` → deploy the Worker with the new binding (§5) → check that the previous Worker build is refused (`/healthz` of a preview of the old build answers 503) → `tfai_maintenance --off`. Deploy the Worker first only when both schema heads are within its tested range.

**Rollback.**
1. Maintenance on for both the current and the target branch.
2. Rename the abandoned branch `abandoned-<ts>`; do not delete it before reconciliation.
3. Point `DATABASE_URL` at the target.
4. `tfai_epoch_bump --floor <highest epoch ever deployed>`.
5. Create a new OAuth KV namespace and put its id into `wrangler.toml`.
6. Note the target's last audit id (`SELECT max(id) FROM tfai_audit_event`, the branch point). Set `TFAI_ABANDONED_DB_URL` (read access to the abandoned branch; only in the environment), then `tfai_rollback_inventory --since-audit-id <id> --label abandoned-<ts>`. Revocations of the abandoned branch are re-applied at once; today's registrations are used up.
7. Deploy (§5) and check that the old deployment and old grants are refused.
8. For every open item, `tfai_rollback_reconcile --item <id> --disposition REAPPLIED|DISPOSITIONED --note <why> --as <Owner e-mail>`.
9. REV-025 H2L-N02: security configuration after a rollback or a restore. A restored database holds the channel key recorded when its backup was taken, and a rolled-back Worker keeps its current `TFAI_CHANNEL_KEY` secret. Run `tfai_channel_key --verify` with the Worker's key; on `E-CHANNEL-KEY-MISMATCH` either record the Worker's key with `--rotate`, or, if the key may have been exposed, generate a new key and set it in the Worker and with `--rotate` together. MCP calls are refused (`E-CHANNEL`) until the two match; nothing else depends on the key.

While an instance-level item is open, the instance stays in maintenance (`E-ROLLBACK-OPEN`). A company with an open company-level item stays quarantined; it is released with `company_release` after its restore sweep (`tfai_source_sweep --restore`) and a fresh snapshot.

**Measurements after deployment (H-06).** In the Cloudflare dashboard, take one week's figures and record them in a dated evidence note:
- CPU time and subrequests per `tools/call`, per sign-in and per `/register`;
- KV writes per sign-in;
- Neon compute hours per idle day.

The budget is the free plans.

### 8.3 Recovery drill, compliance, deployment record and real-data admission (H-2 §11, §13; part I-5)

A new or restored instance starts in data class `SYNTHETIC`. While it is `SYNTHETIC`, an ordinary company takes no new evidence: `source_candidate` and the verifier answer `E-DATA-CLASS`. Only the fenced drill company does. The class becomes `REAL` only through `tfai_real_data_admit`, and never goes back. A restore loads the instance record as backed up, so a restored instance keeps its class and its admission records.

**Compliance (§11.2).** Fill a JSON file from `docs/design/TFAI_H2_Compliance_Decision_Input.md`: `paths` (every one of `AI_DRIVE_CONNECTOR` (the assistant's Drive connector, Claude or ChatGPT), `OPERATOR_COPY` (the Operator copy commands of §8.1), `VERIFIER`, `EXPORT_WRITER`, `DATABASE_RETENTION`, `INDEPENDENT_BACKUP`, `DISCONNECTION_HANDLING`, `AGENT_INTAKE` (the K4 intake agent's root registration and custody records, WP-02; `docs/runbook/TFAI_K4_Intake_Setup.md`) with `PERMITTED`, `NOT_USED`, `PROHIBITED` or `UNRESOLVED`), `google_account`, `cloud_project_ids`, `documents` (`url`, `version`, `sha256` of the text you read), `lifecycle` (`accounting_retention`, `on_disconnection`), `note`. Record it with `manage.py tfai_compliance_decide --file decision.json --as <Owner e-mail>` (append-only). After a material change (terms version, account or project, a new path): `manage.py tfai_compliance_reopen --path <PATH> [--path …] --reason "…" --as <Owner e-mail>`. Every operation of a reopened path then refuses (`E-COMPLIANCE-REOPENED`) before any Google access and again in its commit transaction; a `PROHIBITED` or `NOT_USED` path refuses with `E-COMPLIANCE-PATH`. To reopen `AI_DRIVE_CONNECTOR`, first remove the Google Drive connector in your assistant (Claude or ChatGPT), then add `--connector-disconnected`. In a `REAL` instance a new source candidate needs `AI_DRIVE_CONNECTOR` `PERMITTED` unless `OPERATOR_COPY` is `PERMITTED` (DEV-06H H-02). Decide again to close a reopen. (REV-022 H2I-B03) A path is usable only when the latest decision says `PERMITTED`: before any decision, or with `UNRESOLVED`, every custody command refuses (`E-COMPLIANCE-UNDECIDED`, `E-COMPLIANCE-UNRESOLVED`); the only exception is the synthetic recovery drill while the instance is `SYNTHETIC`. Every command checks this before it contacts Google (also `tfai_drive_login`, which before a decision is allowed only in a `SYNTHETIC` instance), and compares its configuration with the decision: `TFAI_DRIVE_ACCOUNT` must be the decision's Google account and the project of each OAuth client file it uses must be among the decision's project ids (`E-COMPLIANCE-CONFIG`). A reopen waits for commits that already checked, and every later commit sees it. (REV-023 H2I-B03) Each command runs as one Operator operation started by that check: the operation records the compliance record it started under, and every later database step of the command is bound to it. A new decision or a reopen recorded while a command runs stops it at its next step (`E-COMPLIANCE-STALE`; nothing more is committed or uploaded); run the command again. A decision or reopen waits for an export upload in flight. (REV-024 H2I-B03) Every Google request of a command (the account check, every metadata and media read, every listing, folder creation and upload) is made inside a transaction bound to the command's operation: a decision or reopen waits for a request in flight, and no request starts after one. The clients are built from exactly the client files the start check approved (their hashes are recorded with the operation). `tfai_drive_login` checks again right before the token exchange (not while you sign in in the browser). A custody commit outside such an operation is refused (`E-COMPLIANCE-UNBOUND`).

**Recovery drill (§11.1; procedure `H2-DRILL-1`).**
0. Deploy the release and record the deployment first (**Deployment record** below): the drill is certified only on the recorded deployment of its release (REV-022 H2I-B05). The drill company is the drill execution (REV-023 H2I-B05): `create` refuses (`E-DRILL-DEPLOYMENT`) without a deployment record of the running epoch and contract, and binds the drill to that record. If another deployment is recorded before the receipt, the receipt is refused; start a new drill (a new drill company) on the new deployment.
1. `manage.py tfai_drill create --as <Owner e-mail>` → `DRILL_COMPANY <id> deployment=<deployment record id>`. The drill company is invisible to Claude, to the web application and to the local web pages.
2. Create its two Drive folders and register them (`tfai_drive_root_register`, §8.1).
3. Put two or more synthetic files into its `20-Inbox` and copy them to `30-Processed`; for each: `manage.py tfai_drill candidate --company <id> --name <file name> --media-type text/plain --inbox-file-id <id> --copy-file-id <id>` → `source=… batch=…`.
4. `tfai_source_verify --batch <batch> --as <Owner e-mail>` for each batch.
5. Run your real independent backup, then `tfai_backup_manifest` and `tfai_backup_attest` for the drill company (§8).
6. Trash the drill copies in Drive and run `tfai_source_sweep --company <id>`.
7. For each drill source: restore the file from the backup, put it into `30-Processed` and run `tfai_source_recover` (§8.1).
8. `manage.py tfai_drill record --company <id> --release-id <deployed release id> --as <Owner e-mail>`. The receipt is read from the database (sources, attestation, observed losses, recovery bindings, hashes, deployment); it is refused (`E-DRILL-INCOMPLETE`) until, for every verified drill source, the latest attestation of the drill company covers it, a sweep after that attestation observed its loss (step 6), and a recovery after that loss holds exactly the attested bytes; and refused (`E-DRILL-DEPLOYMENT`) unless the latest deployment record is this release, epoch and contract digest and is the one the drill was created on, and the attestation was made after the drill started. One receipt per drill (`E-DRILL-RECORDED`). Do not attest the drill company again afterwards: admission uses exactly the attestation the drill restored from.

**Deployment record (§11.3).** After deploying a release (§5, §9): `manage.py tfai_deployment_record --release-record release/<id>/TFAI_Release_Record.json --worker-version-id <version id printed by wrangler>`. It is refused unless the release's contract digest is this database's.

**Phase-1 waiver (TFAI-DEC-MVP-DEV-06H H-03).** For phase 1 the Owner decided to admit real data without the recovery drill and its backup attestation (the Owner keeps his own backup; the instance starts empty). While the instance is `SYNTHETIC`, once: `manage.py tfai_phase1_waiver --reason "…" --as <Owner e-mail>` prints `PHASE1_WAIVER_READY` and the phrase; then type it: `manage.py tfai_phase1_waiver --reason "…" --as <Owner e-mail> --authorization "WAIVE RECOVERY DRILL <instance uid>"` → `PHASE1_WAIVER_RECORDED id=…`. The waiver is immutable, one per instance, and audited. The admission bundle then names the waiver instead of the drill receipt and attestation; deployment, compliance and review checks are unchanged. Without a waiver the drill (above) is still required.

**Real-data admission (§11.3).**
1. The required-review list is the Owner's configuration (REV-022 H2I-B04: REV-014 to REV-017 are required by D-15 in code and cannot be left out; every blocking finding in any fetched record is reconciled, listed or not; `NOT REOPENED` keeps only a closure an earlier record made; the implementation review must be the last record and say `APPROVE`; each request must designate exactly the reviewed commit on its one *Commit to review:* line; REV-023 H2I-B04: the records must be listed in their review order (pre-D-16 records by number, then D-16 records in the order the reviewer posted them, by record comment id, each request before its own record and each reviewing a successor of the previous one's commit; D-15: record numbers are labels reserved in advance, so REV-014 to REV-016, reviewed after REV-029, are listed after it), a second designation line, a second verdict or *Commit reviewed* row, or a blocking finding with an unknown state is refused, the implementation review must close every blocker still outstanding before it, and the tested commit must descend from the commit it reviewed): start from `governance/admission/REQUIRED_REVIEWS.proposed.json`, check every record and finding, set `provenance_confirmed` for records you confirm are the reviewer's unchanged output, and save it as `governance/admission/REQUIRED_REVIEWS.json`. The list names the final implementation review, so it is completed after that review: exactly this file is exempt from the unreviewed-change check and from the release record's code-change check, because you approve it by its SHA-256 in step 4; every other change after the reviewed commit still needs a new implementation review (paths compared without rename detection or trimming, so moving another file onto the list path is still a change of that file, REV-031 R31-B01).
2. Environment: the Operator environment of §8.1 (`TFAI_DRIVE_CLIENT_FILE`, `TFAI_DRIVE_WRITER_CLIENT_FILE`, `TFAI_DRIVE_ACCOUNT`; their project ids must be the ones the compliance decision names). For a private repository, `TFAI_GITHUB_TOKEN` (read-only; environment only).
3. `manage.py tfai_real_data_admit --release-record release/<id>/TFAI_Release_Record.json --as <Owner e-mail>`. It fetches every record (pinned files before D-16; the PR #10 request and record comments after D-16, compared with the stored copies), reconciles the required findings, checks the deployment, drill and backup (or the phase-1 waiver) and compliance records, and prints `ADMISSION_READY`, the evidence-bundle SHA-256, the review-list SHA-256 and the exact phrase. Or it lists every problem (`E-ADMIT-REFUSED`).
4. Type: `manage.py tfai_real_data_admit --release-record … --as <Owner e-mail> --approve-review-list <review-list SHA-256> --authorization "ADMIT REAL DATA <instance uid> <bundle SHA-256>"`. The database re-checks in the same transaction that every version in the bundle is still current (`E-ADMIT-STALE` after a new deployment, backup, drill or compliance record) and sets the class to `REAL`.
5. Change `DATA_CLASS` to `REAL` in `wrangler.toml` and deploy again (§5); `/healthz` shows `"data_class":"REAL"`.

**Web approval application (§13; D-06).** `<PUBLIC_ORIGIN>/app/`: sign in with Google in the same browser that opened the sign-in (a short-lived `__Host-tfai_l` cookie binds the sign-in to that browser; REV-022 H2I-B06) (after Google, a short *Signed in* page opens `/app/` by itself, so the `SameSite=Strict` session cookie is sent; D2-02) (the same bound identity as the assistant connection, §6). It lists the proposals waiting for approval in the companies where you are the Owner; a proposal page shows its lines (amounts in minor units) and its content SHA-256. *Approve this version* approves exactly that version and hash; if the proposal changed meanwhile, nothing is recorded. Sessions last 8 hours, end at sign-out, and end for everyone when the deployment epoch changes. Every page and decision re-checks the session in its own database transaction; a sign-out waits for a decision already in progress. Every write records its channel (`APP` or `MCP` with the OAuth client id) in the audit, written by the call itself. In maintenance mode the Worker refuses new registrations, sign-ins and web sessions as well as every write (REV-022 H2I-B08).

### 8.4 Recovery after a loss, and its drill (WP-09b; TFAI-BDR-S3-001 §11 and §12; OPS-003, NFR-006)

One procedure for a real loss and for a drill. A drill uses a synthetic installation, a test key and the QA project, never production data or the production key. The database in use, if it still exists, is never dropped or overwritten. Everything runs on the recovery workstation from the checkout of the release that made the set (the manifest names its schema head). `manage.py tfai_recovery_run` checks the steps and keeps one drill file with the state, the times and the result of each; a step that fails is corrected and run again, and both runs are counted.

**While the installation works**, after an upgrade and about once a month, right after a nightly set: `manage.py tfai_recovery_run before --out before-<date>.json`. The file holds ids and hashes of the results and of 20 transactions of each company with their lineage, no names and no amounts. Keep it beside the offline key. Without it step 14 still computes everything again, but it cannot compare with the time before the loss.

| Step | Command | Passes when |
|---|---|---|
| 1, 2 | `tfai_recovery_run choose --folder <local copy of TFAI-Backups> --drill drill.json --by "<who>"`; `--at <last good moment, with offset>` or `--set <id>` when needed; `--recovery` for a real loss | a complete set exists. The newest proven set is taken; the answer also names the newest complete one, so choose that with `--set` when it is much younger |
| 3 to 11 | Create a new database in a separate Neon project, install the release (§2), set `TFAI_RECOVER_TARGET_URL` (as `tfai_migrator`, §2 for the pooler), then `tfai_recovery_run restore --folder … --key-file <offline key> --drill drill.json` | marker, manifest, every file, decryption, row counts, schema, sequences, constraints and row security are right. After a failure in step 9 to 11 drop the database and create it again |
| 12 | In the restored database: `tfai_channel_key`, `tfai_identity_bind` with the same Google account as before, `tfai_bk key-register`, `tfai_bk agent-register`. In the Worker: all secrets of `worker/wrangler.toml`. The social insurance numbers need the **same** `SIN_KEY` as before: without that key they cannot be read and must be entered again. Then `tfai_recovery_run config --secret NAME` (once for each secret that is set) `--sin-key-file <file>` `--drill drill.json` | nothing is missing. The Worker cannot show its secrets, so this step trusts the names you give; `/healthz` of the new Worker proves the database part. On the platform also set the **same** `STORE_KEY` as before (without it the encrypted copies cannot be opened) and connect both Google accounts of the platform again on the page Administration |
| 13 | `tfai_source_sweep --company <id> --restore` for every company with its own Drive. The files in the Drive of the platform are looked at by the Worker itself, one after another: open the page Administration and wait until the line "Still to be looked at after a restore" is gone. A missing or changed original is fetched from its encrypted copy, compared with its fingerprint and put back; without a good copy it is marked "Original not available". Then `tfai_recovery_run references --drill drill.json` | every company has a complete sweep. Missing or changed originals are listed |
| 14 | `tfai_recovery_run compute --before before-<date>.json --drill drill.json` | statement balances, approvals, reports, reconciliations and the lineage of the sampled transactions are the same as before |
| 15 | `tfai_recovery_run open --drill drill.json` | always; it is a list. Look up each entry in the ledger or bank: it may have been posted after the set was made |
| 16 | `tfai_recovery_run intake --inbox <company id>=<local copy of its Inbox> --drill drill.json`, one `--inbox` for each company with its own Drive | every file is known or new, and no file is held twice |
| 17 | `company_release` for each company with an outside ledger and without an open problem, then `tfai_recovery_run companies --release --drill drill.json`: it releases the companies without an outside ledger whose files were all looked at and that steps 14 to 16 did not leave open, and names the reason for every other one. A missing original does not keep a company frozen. After the release bind the agent to the company again on the page Settings | at least one company is released and each frozen one has a reason from step 13 to 16 |
| End | `tfai_recovery_run finish --folder … --drill drill.json --lost-at <time of the loss>`; `--record` when the installation that made the set still works | steps 1 to 17 passed. It writes `<set>.RESTORE_VERIFIED.json` beside the set (put it into the Drive folder of the set) with the measured RPO (target 24 hours) and RTO (target 2 working days, Monday to Friday, holidays not counted out) |
| 18 | Return to service: only with the Owner's written authorization. Freeze the old database if it still exists, compare what happened after the set was made, point the Worker to the new database, keep the old one until the Owner confirms | |

**One company alone** (TFAI-DEC-NEXT-006), while the installation works and only the data of one company must go back to an earlier day:

1. Make a new set first (`tfai_bk` or the nightly run), so that nothing of today is lost. Without it the command answers `E-RECOVER-UNSAVED`; `--unsaved` accepts the loss.
2. Set `TFAI_RECOVER_TARGET_URL` to the database in use, as `tfai_migrator`. Rehearse: `manage.py tfai_recover restore-company --folder <local copy of TFAI-Backups> --set <id> --company <id> --key-file <offline key>`. Everything is done, compared and undone; the answer `COMPANY_RESTORE_REHEARSED` lists the files and documents that came after the set, the approvals that go back to the review, the entries posted but not verified, and the people with access. All calls of the installation wait meanwhile, so choose a quiet hour.
3. With the written word of the holder of the company, the same command with `--confirm <the company id again>`. The answer is `COMPANY_RESTORED`. The rows of the company are those of the set, every row of the other companies is compared before and after, and any difference undoes the whole step. The logs and the present rights stay as they are today.
4. Enter again what came after the set; files uploaded after it are uploaded again. Files in the Drive of the platform are looked at by the Worker as in step 13. For a company with its own Drive run `tfai_source_sweep --company <id> --restore`.

The set must be made by the present release and by this installation. A set of an earlier release is restored as a whole into a new database (steps 1 to 17).

The fallback without nightly sets (`tfai_backup`, `tfai_restore`, §8): the steps 12 to 17 are the same commands without `--drill`; there is no set to mark.

The independent drill (OD-040) is not replaced by a drill of the builder.

## 9. Release procedure (builder; T12-05)

1. On a clean tree at the commit to release, run `ops/evidence_run.sh`: a FULL builder run under `evidence/runs/<run_id>/`. Commit that evidence.
2. Run `ops/release_record.py evidence/runs/<run_id>`. It refuses if any of these hold:
   - the tree is dirty;
   - the run is not FULL or not clean;
   - a test failed or was skipped;
   - an outbound attempt was recorded;
   - a prescribed evidence file is missing, the run does not pass a fresh validation, or `run_validation.json`, the derived TEST/RTM files or `derived_status.json` differ from a fresh validation and derivation (REV-014 R14-B02);
   - anything other than `evidence/`, `release/` and exactly `governance/admission/REQUIRED_REVIEWS.json` (the Owner's review list, §8.3) changed after the tested commit. Paths are compared without rename detection and without trimming (REV-031 R31-B01): a file moved onto the list path still counts at its old path, and a failed comparison refuses.

   Otherwise it writes `release/<run_id>/TFAI_Release_Record.json` and `.md`. These hold the tested commit, the head, the fixture hashes, the evidence file hashes, the builder status derived from this run (IDs it did not execute are `NOT_EXECUTED`) and the independent status, which is always `NOT_EXECUTED` in a builder record.
3. Commit the record. Its status is `BUILDER_RELEASE_CANDIDATE`. Independent acceptance (the ChatGPT records) and the Owner's go-live decision are separate. The record never claims either.

## 10. Phase-1 go-live status

All prerequisites of the phase-1 go-live were met or waived by Owner decision (TFAI-DEC-MVP-DEV-06H): compliance decision id 1 (Option A), phase-1 waiver (H-03, replaces drill and attestation), P1 builder self-review as the last review record (H-04), real-data admission, deployment record of the REAL Worker, merge to `main` and tag `v0.1.0-phase1`. Details and evidence: `docs/golive/TFAI_Phase1_GoLive_Completion_Record.md`; known issues: `docs/golive/TFAI_Phase1_Known_Issues.md`.

Still open before the Owner's production acceptance: the acceptance tests of `docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md` (after independent review) and the Owner's acceptance decision. Before phase 2: the recovery drill (KI-09), an independent review of P1 (KI-13) and the browser round trip (KI-12).

Do not repeat §8.3 waiver or admission: both are once per instance.
