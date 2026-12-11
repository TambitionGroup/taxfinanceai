# Stage 3 test Worker (V-11, V-15)

Owner-approved on 2026-12-11 (22:03 UTC: deploy a synthetic test Worker; 22:13 UTC: the Owner runs a builder-prepared script in WSL, because the builder's cloud container cannot reach the Cloudflare API).

`deploy_qa_worker.sh` installs the release `v0.1.0-phase1` into a new database `tfai_qa` of the Stage 3 Neon QA project and deploys it as a separate Worker `taxfinanceai-qa` with its own KV namespace and secrets. It refuses any database that lacks the QA project's marker tables, and refuses an instance that is not SYNTHETIC. The production Worker `taxfinanceai` and the production database are never used. Secrets are generated locally and stay in `~/.tfai-qa/secrets.env`; the summary it prints holds none.

Scope of the checks: `/healthz` (database path, binding check), one dynamic client registration, unauthenticated `/mcp`, OAuth metadata, and `wrangler tail` outcomes over the run (V-15 fails on any `exceededCpu`). Authenticated MCP tool calls need a Google OAuth client for the QA origin; they are not part of this run.

Builder dry run (2026-12-11, local PostgreSQL 17.12, Cloudflare and network steps stubbed): database guard, release worktree, install, bootstrap, channel key, contract, generated `wrangler.qa.toml` and re-run behaviour worked; the HTTP checks could not run in the builder container. The real run is the Owner's.
