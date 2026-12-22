# H-2 compliance decision input (for the Owner's determination, §11.2)

| Field | Value |
|---|---|
| Status | Factual input prepared by the builder, 2026-11-30; paths renamed and P1b added 2026-12-04 (TFAI-DEC-MVP-DEV-06H H-02). **Not a legal opinion.** The builder and the reviewer make no legal determination. The Owner decides, with `tfai_compliance_decide`, before real data (D-15) |
| Sources read | Google Workspace AI Tools Addendum (https://workspace.google.com/terms/ai-tools/, last modified 2026-11-24); Google Workspace API usage tiers and rollout (https://developers.google.com/workspace/guides/quota-usage-tiers); Drive API scopes (https://developers.google.com/workspace/drive/api/guides/api-specific-auth); Google API Services User Data Policy (https://developers.google.com/terms/api-services-user-data-policy); Workspace API user data and developer policy (https://developers.google.com/workspace/workspace-api-user-data-developer-policy) |

## 1. Published facts (as read on 2026-11-30)

| # | Fact | Source |
|---|---|---|
| F1 | The Addendum covers tools that access Workspace data through Google access points, including AI agents, AI harnesses, AI models and third-party tools | Addendum |
| F2 | A tool that is, or is driven by, an AI agent, harness or model must use a Google MCP. The rollout page states it from **2027-02-01**: AI agents or similar tools must use Google Workspace MCP servers or the Google Workspace CLI; agents calling REST APIs directly are limited to Standard Tier quotas | Addendum; rollout page |
| F3 | Data obtained through such tools may not be kept after the tool is disconnected or its access revoked; Google technical information may be stored at most 30 days; use is limited to active, user-authorized tasks; no model training | Addendum |
| F4 | The Addendum page does not say whether it covers personal (consumer) Google accounts | Addendum (silent) |
| F5 | Standard Tier: no billing account or card; usage never produces a charge; over-limit requests are throttled. From **2027-04-01** standard limits are enforced on all Cloud projects | Rollout page |
| F6 | The rollout page names no exception for consumer accounts, developer-only apps or apps in Testing status; its internal-use exception applies only within one Workspace organization | Rollout page |
| F7 | `drive.readonly` is a **restricted** scope: restricted scope OAuth app verification; storing or transmitting restricted-scope data on servers requires a security assessment; only some app categories (backup and sync, productivity and education, reporting and security) qualify. The page states verification for public apps and names no exception for personal, internal, Testing or developer-only apps | Drive scopes page |
| F8 | `drive.file` is non-sensitive and recommended; it covers files the app creates and files the user opens or shares with the app (Picker) | Drive scopes page |
| F9 | Google documents cases where OAuth app verification is not needed (development and testing, limited audiences) and a separate **Personal** mode limited to the creator's own Google account: it needs no OAuth verification and is not subject to the 7-day refresh-token expiry of External Testing. Personal mode is chosen when the Cloud project is created; an existing External or Internal project cannot switch to it. A verification exception does not by itself settle the restricted-data security assessment (F7), the permitted app categories, the Addendum (F1–F4) or retention | https://support.google.com/cloud/answer/13464323 ; https://support.google.com/cloud/answer/15549945 |

## 2. The paths and what each one does

| Path | Actor | Google data touched | Enters TaxFinanceAI? |
|---|---|---|---|
| P1 `AI_DRIVE_CONNECTOR`: the AI assistant's Google Drive connector | Claude or ChatGPT (AI), under the Owner's account with that provider | Listing, metadata, server-side copy (Claude), reading for planning | Only file ids and names, as claims |
| P1b `OPERATOR_COPY`: Operator copy (`tfai_processed_root_init`, `tfai_drive_copy`) | Deterministic CLI started by the Owner; no AI in the loop; reads with the verifier credential, writes with the export-writer credential (`drive.file`) | Bytes of one Inbox original, written unchanged into the writer-created PROCESSED root | No (the candidate and the verifier then work as for P1) |
| P2 `VERIFIER` (`drive.readonly`) | Deterministic CLI started by the Owner on the Owner's computer; no AI in the loop | Metadata and bytes of Inbox originals and copies | Yes: hashes, verified CSV text, extracted PDF text, metadata, sent to Neon |
| P3 `EXPORT_WRITER` (`drive.file`) | Deterministic CLI started by the Owner | Creates and writes only its own export folders and files | No (writes out) |
| P4 `DATABASE_RETENTION` | Neon | Verified text and derived accounting records | — |
| P5 `INDEPENDENT_BACKUP` | The Owner | Copy of the Drive evidence | — |
| P6 `DISCONNECTION_HANDLING` | Owner removes P1 or revokes P2/P3 | — | Determines what must be deleted, if anything |
| P7 `AGENT_INTAKE` (added 2026-12-18, WP-02) | The K4 Apps Script agent in the Owner's Google account, started only by the Owner's intake request (PWA button or AI chat tool) or the Owner's *Process now*; deterministic, no AI in the loop; the Apps Script project's own OAuth grant (Drive, external requests) | Lists Inbox roots, reads metadata and bytes of Inbox originals, makes server-side copies and exports of Google Docs and Sheets into the Processed root | Yes: metadata and hashes (SHA-256, MD5), sent to K3 through the signed agent channel. **Corrected 2026-12-22 (since WP-03):** also file content: the bytes of a CSV or TXT file of at most 5 MiB (`agent_parse_source`), including the CSV made from a sheet of a spreadsheet and the text part of an e-mail; K3 stores the masked text in Neon. PDF, image and Word files stay in Drive; the agent sends no content of them |

## 3. Questions the Owner must answer in the decision

1. Does the Addendum apply to the Owner's account (personal Google account, F4)? If unknown, record `UNRESOLVED` (admission is then refused for the affected paths).
2. P1: the assistant's connector is AI-driven. Is its use under the Addendum the provider's obligation (Anthropic for Claude, OpenAI for ChatGPT), and is any TaxFinanceAI data "obtained through" it (TaxFinanceAI receives only ids and names as claims)? When the assistant has no Drive connector, or one that cannot copy, record P1 `NOT_USED` and P1b `PERMITTED`; when only P1 is used, P1b may be `NOT_USED`. Real-data candidates need P1 `PERMITTED` unless P1b is `PERMITTED`.
2a. P1b: the Operator copy is deterministic (like P2 and P3) and adds no new Google scope: it uses the verifier credential to read and the writer credential to write. Confirm that the writer's `drive.file` use for evidence copies is within the same determination as P3.
3. P2: The verifier is not AI-driven (F2). Which OAuth mode is used (F9: Personal mode in a new project, or External Testing)? Is that the Owner's determination? `drive.readonly` is restricted (F7) and the verifier transmits restricted-scope data (text) to a server (Neon): does the verification or security-assessment requirement apply to an app in Testing used only by its developer for the developer's own records? If not determinable, record `UNRESOLVED`; a possible alternative is `drive.file` with files opened through a picker (F8), which would change the verifier design.
4. P4/P5/P6: How long must accounting records be kept (statutory retention), and what is deleted on disconnection or revocation, if F3 is found to apply to any path? Finalized accounting records are never deleted automatically.
5. Billing: confirm that every path stays in the Standard Tier and no billing account is linked (F5, D-01).

5a. P7: the agent is not AI-driven (F2) and runs as an Apps Script project under the Owner's own account. Does the Owner's determination for P2 (scope, OAuth mode, restricted-scope data) also cover P7, which sends metadata and hashes and, since WP-03, the content of CSV and TXT files (as P2 does for CSV text)? If not determinable, record `UNRESOLVED`; agent registration is then refused (`E-COMPLIANCE-UNRESOLVED`), except for a recovery-drill company while the instance is SYNTHETIC.

6. Before real data: confirm the actual OAuth configuration of each project (mode, scopes, audience) and that no billing account is linked.

## 4. Effect of the decision in the system

`tfai_compliance_decide` stores, per path, `PERMITTED | NOT_USED | PROHIBITED | UNRESOLVED`, the account and project ids, and the SHA-256 of the text of each document as the Owner read it. Admission (§11.3) requires every enabled path `PERMITTED`. `tfai_compliance_reopen` (terms change, account or project change, new path) makes every operation of an affected path refuse before any Google access or evidence entry; the Owner disconnects the assistant's Drive connector (Claude or ChatGPT) when `AI_DRIVE_CONNECTOR` is affected. Acceptance of uncertainty is recorded as `UNRESOLVED`, never as `PERMITTED`.
