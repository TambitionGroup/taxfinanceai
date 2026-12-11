# Deployment finding D2-01: consent form-action blocks the redirect to Google; consent errors surface as Worker exceptions

| Field | Value |
|---|---|
| Source | First Owner deployment (step 2 of runbook §8.3), 2026-12-04, release `20261204T131844Z-d8c1f9` (tested `d9ecb10`), Worker version `b7d7c091-a86e-46f5-b40f-30a31de6e86f` on `taxfinanceai.walter-luo.workers.dev`, synthetic instance `88228f13-3127-459f-8b53-a30674e22b62`. Builder-observed with `wrangler tail` (read-only); no request body, header or token recorded |
| Finding owner | Builder (found in deployment, not by an independent review). ID `D2-01`; it is not a reviewer finding and the builder does not close it |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; not deployed; synthetic data only |
| Code | `worker/src/app.js` (`consentFormAction`, `page(..., formAction)`, `defaultHandler` error handling) |
| Tests | `worker/test/worker.test.mjs` (describe `D2-01 consent page in a browser`, 5 cases); `worker/test/static.test.mjs` (fetch-use line pin moved by the edit); `tests/test_worker.py` (expected Node pass count 19 → 24) |
| Docs | runbook §5 (`/healthz` example: schema head 4), §6 step 1, §7 rows 2–3 |

## 1. Observation

Connecting Claude to the deployed Worker failed in the Claude desktop app and in Chrome. The Worker log showed, for each attempt: `POST /register` 201, `GET /authorize` 200, `POST /authorize` 302 (Allow accepted, `Location` = Google's sign-in), then a second `POST /authorize` that threw `AuthorizationError: This authorization was not started in this browser; start again` (uncaught; Cloudflare error 1101). No `/callback` request ever arrived. The Owner reported that the first click on *Allow* left the page unchanged and the second showed error 1101.

## 2. Cause

1. The consent page was served with `Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'`. CSP Level 3 applies `form-action` to every redirect that follows a form submission, and Chromium enforces it: the 302 from `POST /authorize` to `https://accounts.google.com/...` is blocked and the page stays as it was. The same holds for *Deny*, whose redirect goes to the client's redirect URI (`https://claude.ai/...`).
2. `approveConsent` consumes the consent transaction and clears its binding cookie in the first response. A second submission of the same page therefore has no binding cookie. The library raises `AuthorizationError` by design (the security behaviour is correct), but `defaultHandler` did not catch it, so the Worker failed with an exception. An unknown `client_id` on `GET /authorize` and a `/callback` without its binding cookie failed the same way.
3. The Node tests call the Worker directly with `redirect: 'manual'` and asserted only the 302; no test looked at the page's CSP against the redirect target.

## 3. Correction

| Part | Change |
|---|---|
| form-action | The consent page (only that page) sends `form-action 'self' https://accounts.google.com <origin of the validated redirect URI>`. `consentFormAction(redirectUri)` adds the redirect origin only for `https:` and `http:` URIs (loopback clients), from `new URL(...).origin`, so nothing else from the URI reaches the header; a custom-scheme or unparsable URI adds nothing (Deny then cannot leave the page in a browser; Allow is unaffected). The redirect URI is the one `parseAuthRequest` validated against the registered client. Every other page keeps `form-action 'self'`; `/app/` is unchanged (its sign-in is a link, not a form). |
| Errors | `defaultHandler.fetch` wraps the routes. An `AuthorizationError` with a library-built `redirectTo` (an error for a validated client redirect URI) is sent there; otherwise it is a 400 page *Cannot connect TaxFinanceAI* with the library's description, escaped, and `form-action 'self'`. Any other error is re-thrown as before (no change to the 503 handling of the database paths). |

## 4. Tests and evidence

Failing first, on the released Worker source (`d4b0f21`, `worker/src/app.js` of the release) with the new tests: `evidence/d2/D2_failing_first_d4b0f21.log`. The 19 existing cases pass and the 5 new cases fail: the form-action/redirect-target case, the `consentFormAction` unit case (no such function), the second-Allow case (exception), the unknown-client case (exception) and the unbound-callback case (exception). With the correction all 24 pass. Full suite and builder FULL run: see the evidence commit named in the review request.

## 5. Remaining limitations

The correction is verified against the CSP header in the Node tests, not in a browser engine; the browser behaviour is verified when the Owner connects after the redeployment. Deploying this correction needs a new release record and a new deployment record, which in turn precede the recovery drill (runbook §8.3 step 0).
