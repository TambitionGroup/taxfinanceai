# Synthetic deployment integration note, 2026-12-04 (R34-N01, R35-N01, R36-N01)

| Field | Value |
|---|---|
| Kind | Builder integration evidence on the Owner's synthetic deployment. Not independent; not acceptance |
| Instance | `88228f13-3127-459f-8b53-a30674e22b62`, data class `SYNTHETIC`, deploy epoch 1, mode NORMAL, schema head 4, contract digest `7e93a321…` |
| Deployment | record 3 (`tfai_deployment_record`), release `release/20261204T200930Z-541b24/` (tested `35e6c62`, REV-036 final), Worker version `6e7da948-a8e1-41dd-bcb2-dbab9ba6b55b` at `https://taxfinanceai.walter-luo.workers.dev`, deployed 2026-12-04 16:32 America/Toronto |
| Browser | Google Chrome 158.0.8127.37 on Windows (the Owner's) |
| Not recorded | cookies, CSRF values, OAuth codes, tokens, full callback URLs, the channel key (never displayed) |

## 1. Observed

| # | Check | Result | Source |
|---|---|---|---|
| 1 | `/healthz` | `{"ok":true,"schema_head":4,"schema_range":[4,4],"bindings_ok":true,"data_class":"SYNTHETIC"}` | deploy script output |
| 2 | `/app/` `Referrer-Policy` | `same-origin` (D2-03) | deploy script, response header |
| 3 | Channel key | rotated in the Worker secret and the database without being displayed; `CHANNEL_KEY_MATCH fingerprint=847946955a53` (the key exposed in chat at 12:00 is void since deployment 2) | `tfai_channel_key --verify` |
| 4 | Unknown OAuth client on `/authorize` | 400 page, no Cloudflare 1101 (D2-01), at deployment 2 | deploy script probe |
| 5 | Claude connector (DCR, consent, Google, callback) | connected in Chrome after one *Allow* (D2-01) at deployment 2; the Worker log (`wrangler tail`, summarized without query strings) showed one `POST /authorize` 302 and no second submission | Owner, builder log summary |
| 6 | Identity binding | `IDENTITY_BOUND user_id=1` (H-05) | `tfai_identity_bind` |
| 7 | MCP tool call through the connector | `company_list` → `{"ok":true,"companies":[]}` from the builder session, after deployments 2 and 3 (the second call after the key rotation of deployment 3) | builder session |
| 8 | Web approval sign-in | after Google, the application opened signed in without a manual reload (D2-02); before the correction the Owner had needed Enter in the address bar | Owner, 16:33–16:34 |
| 9 | Web approval sign-out | *Sign out* worked; before the correction it answered "Cross-site request refused" (D2-03) | Owner, 16:33–16:34 |
| 10 | Signed-in page | "No company where you are the Owner." | Owner screenshot |

## 2. Not observed, and why

- **Approve and reject of synthetic proposals in `/app/` (R36-N01), refused old session after sign-out, refused callback replay in the browser (R35-N01).** Approve/reject needs a submitted proposal, and a proposal validates only with a link to evidence (`LINK_MISSING` otherwise). While the instance is `SYNTHETIC`, an ordinary company takes no new evidence (`source_candidate` → `E-DATA-CLASS`, runbook §8.3), and the Owner's decision D-14 rules out a synthetic trial. The drill company, the only one that takes evidence, is fenced from every runtime path. These checks are therefore made with the first proposals after admission; the server-side checks are covered by the Node and pytest suites (`tests/test_worker.py`, H-2 §13 cases).
- **Deny on the consent page in a browser (R34-N01).** Not exercised; covered at the header and redirect level by the D2-01 Node case.
