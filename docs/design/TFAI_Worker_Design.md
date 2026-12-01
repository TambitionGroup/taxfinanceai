# TFAI MCP Worker: detailed design (DEV-06E)

| Field | Value |
|---|---|
| Status | Proposed by the builder, then implemented and builder-tested. Not independently accepted |
| Authority | TFAI-DEC-MVP-DEV-06E (Worker development and local tests). TFAI-DEC-MVP-ARCH-H1: Owner actions for cloud resources and deployment |
| Architecture | `docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md` §1, §2 and the go-live predicates in §8 |
| Code | `worker/` (JavaScript ES modules). Database part: `api/sql/w01_worker.sql` |

## 1. Shape

The Worker is a thin adapter between MCP clients and the database. Every business rule stays in PostgreSQL. The Worker does only five things:

1. It signs users in. It acts as an OAuth 2.1 authorization server for MCP clients, using `@cloudflare/workers-oauth-provider`, with Google as the identity step.
2. It speaks MCP: stateless JSON-RPC over Streamable HTTP at `/mcp`. Methods are `initialize`, `ping`, `tools/list` and `tools/call`. It runs no sessions and needs no Durable Object.
3. It maps each MCP tool to one `SELECT public.tfai_api_call(tool, cred, input)` executed as `tfai_app`. `cred` comes only from the verified OAuth grant.
4. It moves bytes: R2 presigned upload to a staging key, verification of the actual bytes, and short-lived presigned download links.
5. It refuses everything else.

## 2. Decisions

| ID | Decision | Rejected alternative | Reason |
|---|---|---|---|
| W-01 | A minimal stateless MCP handler written for this Worker (JSON-RPC 2.0; protocol versions 2025-06-18 and 2025-03-26). Notifications get 202. GET and DELETE on `/mcp` get 405. | The MCP SDK `McpAgent`, which needs Durable Objects | No session state is needed, one handler is easy to test, and there are fewer moving parts. |
| W-02 | One Worker is both authorization server and resource (`OAuthProvider`). DCR at `/register`, token at `/oauth/token`, a consent page before Google. | Split Workers | One deploy unit, one Owner. |
| W-03 | Google sign-in uses the authorization-code flow with PKCE (S256), a `nonce`, scopes `openid email`. The `id_token` is taken from Google's token endpoint over TLS and authenticated with the client secret. The Worker checks `iss`, `aud`, `exp`, `nonce` and `email_verified`. Signature verification is omitted (OIDC Core §3.1.3.7, TLS server validation). | JWKS signature verification | The token comes directly from Google on an authenticated back channel. It is never presented by the client. |
| W-04 | `tfai_api_signin(provider, subject_sha256, email)` (SECURITY DEFINER) binds a Google subject to an **already provisioned**, active account with that verified email. It returns the existing connection, or opens one. There is no self-registration. An account is bound to one Google subject. A revoked connection stays refused. | Creating accounts at sign-in | Accounts come only from the Operator CLI (`tfai_provision_user`), as in B-01. |
| W-05 | `cred` = `{user_id, connection_id}` from the encrypted grant props only. Any `cred`, `user_id` or `connection_id` key in the tool arguments is refused (`E-INPUT-CRED`). The database rechecks the connection, the account and the membership on every call (`tfai_api_authn`, `tfai_api_call`). | Trusting the props alone | Revocation in the database takes effect on the next call, without waiting for token expiry. |
| W-06 | Tools come from the database catalogue (`tfai_tool`, ordered by name), minus the Worker-mediated tools `source_register` and `source_download`, plus three Worker tools: `source_upload_begin`, `source_upload_complete` and `source_download_link`. The input schema is a generic object; the database validates every input. | Hand-written schemas per tool | One source of truth. The database already refuses malformed input. |
| W-07 | Upload begins with the database tool `source_upload_authorize` (`IMPORT_SOURCES`, quarantine-allowed), which writes an audit event. The Worker then issues an HMAC-signed ticket `{c, u, k, e, n, m, kind}`: company, user, staging key `staging/<company_id>/<uuid>`, expiry 15 min, filename, media type, kind. It also returns a presigned R2 `PUT` URL for that exact staging key, valid 15 min. | Upload through the Worker body | This is the approved H-1 pattern (presign). The Worker never holds an upload open. |
| W-08 | `source_upload_complete` runs these steps. (1) Verify the ticket: signature, expiry, same user, same company. (2) Read the staging object through the R2 binding. Refuse if missing, empty or larger than 20 MiB. (3) Compute SHA-256 and size from the actual bytes. (4) Put the bytes at `<company_id>/<sha[0:2]>/<sha>` only if no object exists there. An existing object must have the same size, else `E-BLOB-INTEGRITY`. It is never overwritten. (5) Call `source_register` with the computed hash and size. (6) Delete the staging object. | Trusting the client hash or a successful PUT | Go-live predicate §8.2. |
| W-09 | The text sent with `source_register` depends on the media. For `text/csv` and `text/plain`, the Worker decodes the actual bytes as UTF-8 (fatal on error) and sends that text; client-supplied text is refused for these types. For other media (PDF, images), the client may supply the extracted text. It is evidence only, masked by the database (FC-02.01, T03-12). `STATEMENT_CSV` and `LEDGER_SNAPSHOT` are therefore always the original bytes (S03R-05). | Client text for CSV | S03R-05. |
| W-10 | `source_download_link` calls the database `source_download` tool (membership rechecked, audited). It then presigns a `GET` for the returned storage key, valid 5 min, with `response-content-disposition: attachment` and `response-content-type: application/octet-stream`. | Streaming through the Worker | Short-lived, object-specific links (§8.2). |
| W-11 | No outbound requests except three: Google's token endpoint, the Neon HTTP endpoint (database driver), and R2 through the binding. Presigned URLs are signed locally, not fetched. A static test lists every `fetch(` in `worker/src`. | | Same rule as T02-08 and T04-14. |
| W-12 | Configuration: `wrangler.toml` holds only names and bindings (`OAUTH_KV`, `BLOBS`). Secrets are set by the Owner with `wrangler secret put`: `DATABASE_URL` (role `tfai_app`), `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `TICKET_SECRET`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`. Plain variables: `R2_ACCOUNT_ID`, `R2_BUCKET`. None is committed. | | ARCH-H1. |
| W-13 | Tests run in Node 22 against the real PostgreSQL 17 test database as `tfai_app`. KV and R2 are faked in memory. Google's token endpoint is a fake `fetch`. Any other `fetch` fails the test. The OAuth provider library runs unchanged; its `cloudflare:workers` import is resolved to a stub. The Neon HTTP adapter is not exercised locally: it is about ten lines, and is covered by the end-to-end check after the Owner deploys (H-1 plan, day 9). | workerd or miniflare | The tests run on the same database and in the same session as the Python suite (`tests/test_worker.py`). |

## 3. Tool results

The MCP result is `{content: [{type: "text", text: <JSON>}], structuredContent: <JSON>, isError: !ok}`. A database refusal `{ok: false, code}` is passed through unchanged, so the client sees the same `E-…` codes as the tests. A Worker refusal uses the same shape. Its codes are:

| Code | Meaning |
|---|---|
| `E-TOOL-UNKNOWN` | the tool is not in the list |
| `E-INPUT-CRED` | the arguments carry credential keys |
| `E-TICKET` | the ticket is invalid, expired, or belongs to another user or company |
| `E-UPLOAD-MISSING` | no object at the staging key |
| `E-FMT-SIZE` | the object is empty or larger than 20 MiB |
| `E-BLOB-INTEGRITY` | an existing final object has a different size |
| `E-TEXT-ENCODING` | `text/csv` or `text/plain` bytes are not valid UTF-8 |
| `E-INPUT-TEXT` | client text was given for `text/csv` or `text/plain` |

Unexpected Worker errors return a JSON-RPC internal error with no detail.

## 4. Threats addressed

| Threat | Control |
|---|---|
| A forged or relayed identity | `cred` is built only from the grant, every call rechecks it in the database (W-05), and the arguments cannot carry credentials. |
| A fake hash or size for an upload | The hash and size are computed by the Worker from the stored bytes (W-08). `source_register` cannot be called by the client (W-06). |
| Overwriting evidence | Final keys are content-addressed and written only when absent. Presigned PUTs target staging keys only. |
| A cross-company upload | The ticket binds company and user, and is HMAC-signed. The database rechecks membership at `source_register`. The staging key holds the company id. |
| A leaked download link | Valid 5 min, one object only, issued only after an audited database authorization. |
| AI-reconstructed CSV used as evidence | W-09 and S03R-05. |

## 5. Not covered here

These are Owner actions under ARCH-H1, recorded in the B-22 runbook:

- creating the Neon project, the `tfai_app` role and running the migrations on Neon;
- creating the R2 bucket, its CORS rule and the R2 API token;
- creating the KV namespace;
- creating the Google OAuth client and its redirect URI `https://<worker>/callback`;
- `wrangler deploy`;
- the end-to-end check through Claude.

One limit remains open. Hashing a 20 MiB upload may exceed the Workers free-plan CPU limit (ARCH-H1 §6). It is to be measured after deployment; a paid plan is an Owner decision.

## 6. FSD deviations, to be recorded at the next baseline update

| FSD row | FSD 0.3 text | Worker behaviour | Basis |
|---|---|---|---|
| FC-02.03 download | streams the blob, with "no signed or bearer URLs" | a presigned R2 `GET`, valid 5 min, object-specific, with an attachment disposition, issued after the audited database authorization | ARCH-H1 §8.3 |
| FC-02.01 upload | web form upload | presigned `PUT` to a staging key, then Worker verification of the actual bytes before `source_register` (W-07, W-08) | ARCH-H1 §1, §8.2 |
| Sign-in (C-02) | Django web login | Google sign-in bound to a provisioned account (W-04); OAuth 2.1 tokens for MCP clients | ARCH-H1 §1 |

## 7. Builder test notes

The Worker code was written before its Node tests, which breaks the test-first rule used elsewhere in this project. To show that the tests can catch a broken control, seven controls were reverted one at a time. The Worker suite failed each time:

1. the credential-key refusal;
2. hiding `source_register`;
3. the ticket's user and company binding;
4. the no-overwrite size check;
5. the nonce check;
6. the `email_verified` check;
7. the refusal of client text for CSV.

Mutation checks were run on 2026-11-27, and the sources were then restored. The database part (`tests/test_w01_worker_db.py`) was written test-first: it failed before the implementation existed.
