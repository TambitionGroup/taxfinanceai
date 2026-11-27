# TFAI-MVP-REV-REQ-DEV06E-W: blocking-only review of the MCP Worker

| Field | Value |
|---|---|
| Packet | DEV-06E: Cloudflare Worker (TFAI-DEC-MVP-DEV-06E §1). B-22 and B-23 follow on the same branch |
| Branch / base | `dev/sprint-05` → base `dev/sprint-04` (PR #10) |
| Code head under review | the head named in the PR description |
| Builder evidence | the run named in the PR description, under `evidence/runs/`. BUILDER evidence only |
| Status | Implemented and builder-tested on PostgreSQL 17 in Node 22. Not deployed. Not independently accepted |
| Review rule | Blocking findings only: tenant isolation, financial data integrity, authorization (TFAI-DEC-MVP-DEV-06C §2) |
| Record to produce | TFAI-MVP-REV-CHATGPT-014 |

## 1. What changed

- **`worker/`.** A thin Cloudflare Worker in JavaScript ES modules:
  - OAuth 2.1 authorization server for MCP clients (`@cloudflare/workers-oauth-provider` 1.4.0), with a consent page and Google sign-in;
  - stateless MCP at `/mcp`;
  - tool mapping to `tfai_api_call`;
  - R2 presigned upload to staging keys, verification of the actual bytes, content-addressed storage, short-lived download links.
- **`api/sql/w01_worker.sql`** (migration `api/0004_worker`):
  - `tfai_api_signin` (SECURITY DEFINER; binds a verified Google subject to a provisioned account; no self-registration);
  - the tool `source_upload_authorize`.
- **Tests:**
  - `tests/test_w01_worker_db.py`: database side;
  - `worker/test/worker.test.mjs`: the Worker running unchanged in Node against this session's test database as `tfai_app`, with KV and R2 faked and Google's token endpoint faked; any other fetch fails;
  - `worker/test/static.test.mjs`;
  - `tests/test_worker.py`: runs both Node suites inside pytest.
- **Design:** `docs/design/TFAI_Worker_Design.md`, decisions W-01 to W-13, with threats (§4), FSD deviations (§6) and test notes (§7). The Worker code came before its tests; the mutation checks in §7 show that the tests catch the key controls.

## 2. Areas to check (go-live predicates ARCH-H1 §8)

1. **Identity.** `cred` comes only from the encrypted grant. Arguments that carry credential keys are refused. Every call rechecks the connection, account and membership in the database. A revoked connection stops working on the next call.
2. **Sign-in.** Check that `tfai_api_signin` cannot bind a subject to the wrong account, open a second subject for one account, or reopen a revoked connection. Check the `id_token` claim checks (W-03).
3. **Upload evidence.**
   - The hash and size are computed from the stored bytes.
   - `source_register` and `source_download` cannot be called by the client.
   - The ticket binds the user, the company and the staging key.
   - Content keys are never overwritten.
   - CSV text is always the bytes (S03R-05).
4. **Download.** Links are issued only after the audited database authorization, are valid 5 min, cover one object, and carry an attachment disposition.
5. **Outbound and configuration.**
   - The only outbound fetch is Google's token endpoint. CIMD is disabled, so no client-supplied URL is fetched.
   - `wrangler.toml` holds no secret.

## 3. Known limits (not claimed)

- Nothing is deployed. Cloud resources and `wrangler deploy` are Owner actions (ARCH-H1).
- The Neon HTTP adapter (`worker/src/db.js` `neonQuery`) is not exercised locally. It is covered by the end-to-end check after deployment.
- Hashing 20 MiB may exceed the free-plan CPU limit. This is to be measured after deployment.

## 4. Prompt for ChatGPT

```text
You are the independent reviewer for TaxFinanceAI (walter-luo/taxfinanceai). Produce record
TFAI-MVP-REV-CHATGPT-014: a blocking-only review of the MCP Worker on branch dev/sprint-05 (base dev/sprint-04,
PR #10) at the code head named in the PR description. Read docs/reviews/TFAI-MVP-REV-REQ-DEV06E_Worker_Review_Request.md,
docs/design/TFAI_Worker_Design.md, worker/src/*.js, api/sql/w01_worker.sql, tests/test_w01_worker_db.py and
worker/test/worker.test.mjs. Builder evidence is under evidence/runs/ (named in the PR); treat it as builder evidence only.

Report BLOCKING findings only, in three classes: (1) tenant isolation, (2) financial data integrity,
(3) authorization. Check the five areas in section 2 of the request and the go-live predicates of
docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md section 8. Anything else is a short
non-blocking note. Output: verdict (APPROVE / APPROVE_WITH_CONDITIONS / REQUEST_CHANGES), a table of blocking
findings (ID, class, file:line, failure scenario, required correction), non-blocking notes, and whether the FSD
deviations in design section 6 may be written into the FSD. Do not modify the repository or mark anything
accepted that you did not verify.
```
