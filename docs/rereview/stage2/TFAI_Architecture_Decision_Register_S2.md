# TaxFinanceAI — Architecture Decision Register (Stage 2, proposed)

| Field | Value |
|---|---|
| Document ID | TFAI-ADR-S2-001 |
| Revision | 0.1 PROPOSED (2026-12-11) |
| Prepared by | Claude (builder) |
| Status | **PROPOSED.** Each decision is the builder's recommendation for independent review. None is an Owner decision. None needs the Owner unless marked **Owner** in the last column |
| Companion | `TFAI_Architecture_S2.md` |

| ID | Question | Options considered | Recommendation | Reason | Requirements | Stage 3 check | Owner |
|---|---|---|---|---|---|---|---|
| AD-01 | Keep the R0 runtime (Worker + Neon + PostgreSQL functions)? | A keep; B move to a server (Django, as in the old project instructions); C other serverless | **A** | Built, tested, deployed, free; no redevelopment (Stage 1 principle) | All | Worker CPU of the web API on Free | — |
| AD-02 | Where does Google Drive access run, so intake needs no command line? | A Owner WSL CLI (today); B Worker with a server-side Google token; C Apps Script in the Owner's account (K4); D the AI host's own Drive connector | **C** | B needs a restricted Drive scope or cannot see Inbox files (`drive.file`), and the Worker's 10 ms CPU cannot hash 20 MiB; D gives claims, not byte proof; C runs the existing H-2 verifier protocol as the Owner, automatically, free | INT-016, OPS-001, CORE-015 | Apps Script quotas, 20 MiB blobs, SHA-256 speed, trigger persistence | — |
| AD-03 | Keep the H-2 byte-proof protocol? | A keep unchanged with a new verifier kind; B simplify to Drive MD5 only | **A** | Proven design (REV-021 APPROVE); only the executor changes | INT-016, DOC-*, SRC-* | Same receipts produced by K4 as by the WSL verifier on a synthetic set | — |
| AD-04 | How is mail read (R2)? | A K4 script (GmailApp search by label; Graph delta for Outlook.com); B AI host's Gmail/Outlook connectors; C custom server-side mailbox integration in the Worker | **A**, with B as a manual fallback | A enforces the folder scope on the retrieval request and runs on a schedule (S1R3-05, EML-012); B cannot enforce scope in TaxFinanceAI and has no schedule; C needs restricted-scope verification for Gmail and is excluded by S1R3-05 unless necessary | EML-001, EML-008, EML-011…EML-013, VEH-018, OD-024, OD-026 | Graph permission needed for bodies and attachments on personal accounts; token storage in Apps Script; Gmail label search behaviour | — |
| AD-05 | How does the AI host see an original? | A host's own Drive connector by file id; B MCP tool returning text or page images; C both | **C**, A first | A needs no new code; B covers hosts without a Drive connector; extraction is always a claim confirmed by the operator | INT-002, INT-014, INT-015 | Both hosts on PDF, scan, image, DOCX, XLSX, ZIP | — |
| AD-06 | What is the backup file format and scope? | A logical export by the database in chunks + manifest; B `pg_dump` from a host with a shell; C Neon PITR only | **A** | No shell in the operating path (OPS-001); C is forbidden as the sole mechanism by OD-030; A reuses the existing export functions | OPS-009, NFR-006 | Export speed and chunk size on Neon Free | — |
| AD-07 | How are backup files protected? | A encrypt in the database with the Owner's public key (pgcrypto); B encrypt in Apps Script; C rely on Drive access control only | **A** | K4 and Drive never see clear data; no secret key in any component | OPS-009 | pgcrypto on Neon Free; key generation step for the Owner | **Owner** generates the key pair once (one step) |
| AD-08 | How is restore proven without exposing the production private key? | A Claude holds the production private key for drills; B per-release drill in the review environment with its own key + nightly manifest check + Owner one-time decrypt check of production; C Owner runs every drill | **B** | A puts a master secret in the builder's environment; C contradicts OD-033; B proves the code path every release and the production key once | OPS-003, NFR-006 | — | **Owner** one decrypt check at setup and after key change |
| AD-09 | Where do settings live? | A YAML file per company in Drive `00-Settings/`, imported as versions; B web form; C database only via tools | **A** | OD-029; versioned import keeps history and validation | SET-008, EML-011, YIN-009 | YAML parsing in Apps Script or in the database | — |
| AD-10 | How is AI-host task control built? | A reuse `tfai_task*` tables with state, generation, fenced writes, lazy timeouts; B new workflow engine; C extend the frozen lease runtime | **A** | OD-033 forbids a workflow engine; C revives the frozen runtime; A reuses tables and idempotency | AI-029…AI-031, CORE-015 | — | — |
| AD-11 | How is the AI host identified for provider policy? | A label the OAuth client at registration (DCR) and carry it on the grant; B trust a header from the client | **A** | B is client-controlled | AI-032, AI-026 | Whether each host's connector uses a stable client registration | — |
| AD-12 | Is there a review environment for independent tests? | A second Neon branch + second Worker on workers.dev, synthetic data; B review only documents | **A** | Lets ChatGPT test through tools without production access (OPS-006); also hosts release restore drills | OPS-006, OPS-003 | Free-plan room for a second Worker and branch | — |
| AD-13 | Web app technology | A static single-page app served as Worker static assets, calling a JSON API; B server-rendered HTML in the Worker; C separate hosting | **A** | Static assets keep Worker CPU low; one deploy unit | UI-011…UI-013 | CPU per API call | — |
| AD-14 | Release records | A Markdown + JSON in Git per release, staged (OPS-007); B database table | **A** | Reviewable on GitHub; survives a database restore | OPS-007, OPS-008 | — | — |

## Assumptions to confirm in Stage 3 (all)

1. Apps Script on a consumer Google account can run a 15-minute trigger, handle 20 MiB files and compute SHA-256 within its quotas.
2. Apps Script triggers keep running after the first consent without periodic re-consent.
3. Microsoft Graph delegated access for a personal account can be kept by the script with a refresh token, with the least permission that returns bodies and attachments.
4. Neon Free supports pgcrypto and exports a company's data in acceptable time.
5. The Worker web API stays under 10 ms CPU per call on Free.
6. Claude and ChatGPT can read originals through their own Drive connectors or an MCP tool result.

If an assumption fails, Stage 3 states the alternative and its cost; any cost goes to the Owner first.
