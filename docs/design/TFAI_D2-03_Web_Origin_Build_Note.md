# Deployment finding D2-03: web approval POSTs refused as cross-site (Referrer-Policy no-referrer → Origin: null)

| Field | Value |
|---|---|
| Source | Owner synthetic deployment, 2026-12-04 14:06, Worker version `c91a0371-7955-480e-8de9-8404354e50fd` (release `20261204T181511Z-f4abe2`, deployment record 2): *Sign out* on `/app/` answered "Refused — Cross-site request refused." |
| Finding owner | Builder (found in deployment). ID `D2-03`; not a reviewer finding; the builder does not close it |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; not deployed (to be deployed together with D2-02); synthetic data only |
| Code | `worker/src/web.js` (`HEADERS['referrer-policy']`: `no-referrer` → `same-origin`) |
| Tests | `worker/test/worker.test.mjs` (H-2 §13, new case `D2-03 …`); `tests/test_worker.py` (expected Node pass count 25 → 26) |

## 1. Cause

Every `/app/` page was served with `Referrer-Policy: no-referrer`. Under the Fetch standard's *serializing a request origin*, a non-CORS request whose referrer policy is `no-referrer` carries `Origin: null`. A form POST from the application's own page (*Sign out*, *Approve this version*, *Reject*) therefore arrived with `Origin: null`, and the same-origin check (`origin` header must equal `PUBLIC_ORIGIN`, then `Sec-Fetch-Site`, then the session's CSRF token) refused it. The Node tests set `Origin` explicitly and could not show this. Approvals in the web application (D-06) were therefore impossible; approvals in the conversation (D-12) were unaffected.

## 2. Correction

The application's pages send `Referrer-Policy: same-origin`: the browser sends its real origin on same-origin requests and sends no referrer to any other site (the Google sign-in link, any external navigation). The POST checks are unchanged: `Origin` must equal the public origin exactly (`null` is still refused), `Sec-Fetch-Site` must be `same-origin` when present, and the CSRF token must match the session. No other header, cookie or check changes. The consent page of the MCP connection (`app.js`) sends no Referrer-Policy and is not affected.

## 3. Tests and evidence

Failing first, on `worker/src/web.js` as reviewed in REV-035 (`7199004`) with the new case: `evidence/d2/D2-03_failing_first_7199004.log` (the new case fails on the header; 25 pass). With the correction all 26 Node cases pass. The new case also asserts that a POST with `Origin: null` is still refused and that the same-origin sign-out works. Full suite and builder FULL run: see the evidence commit named in the review request.

## 4. Remaining limitations

Verified at the header level in Node; the browser behaviour (Sign out and an approval from `/app/`) is verified after the redeployment, together with D2-02 (R34-N01, R35-N01 integration note).
