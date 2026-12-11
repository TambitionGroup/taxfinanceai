# Deployment finding D2-02: web approval sign-in loops (Strict session cookie not sent after Google's redirect)

| Field | Value |
|---|---|
| Source | Owner synthetic deployment, 2026-12-04 13:41, release `20261204T181511Z-f4abe2` (tested `4775cc1`), Worker version `c91a0371-7955-480e-8de9-8404354e50fd`, deployment record 2. The MCP connection (D2-01) works; the web approval application (`/app/`, §13) does not |
| Finding owner | Builder (found in deployment). ID `D2-02`; not a reviewer finding; the builder does not close it |
| Status | IMPLEMENTED and builder-TESTED on `dev/sprint-04`. Not independently reviewed; not deployed; synthetic data only |
| Code | `worker/src/web.js` (`/app/callback` success response) |
| Tests | `worker/test/worker.test.mjs` (H-2 §13: sign-in case updated, new case `D2-02 …`); `tests/test_worker.py` (expected Node pass count 24 → 25) |
| Docs | runbook §8.3 *Web approval application* |

## 1. Observation

After *Sign in with Google* on `/app/`, the browser came back to the same sign-in page every time. The Owner then pressed Enter in the address bar on `/app/`: the approvals page appeared signed in ("No company where you are the Owner."). The server-side session had been opened; only the first request after the callback arrived without the session cookie.

## 2. Cause

`/app/callback` set `__Host-tfai_s` (`SameSite=Strict`) and answered `303 Location: /app/`. That response is part of the top-level navigation that Google's redirect started, which is cross-site. Browsers do not attach `SameSite=Strict` cookies to requests in a navigation chain with a cross-site initiator, so the `GET /app/` that followed the 303 had no session and rendered the sign-in link. A navigation the user starts (Enter, reload) is same-site and carries the cookie. The Node tests pass cookies explicitly and could not show this.

## 3. Correction

On success `/app/callback` answers `200` with a small same-origin page (the application's usual headers: CSP `default-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'`, `no-store`, `X-Frame-Options: DENY`, `no-referrer`, `nosniff`) that sets the same two cookies as before (the session cookie, still `Secure; HttpOnly; SameSite=Strict`, and the cleared login cookie) and opens `/app/` with `<meta http-equiv="refresh" content="0;url=/app/">` plus a *Continue* link. The refresh is a new navigation started by a same-origin document, so the Strict cookie is sent. Nothing else changes: the single-use state, PKCE, nonce, browser binding (`__Host-tfai_l`, H2I-B06), the refusal pages and every session check are as before. The SameSite policy is not weakened.

## 4. Tests and evidence

Failing first, on the released `worker/src/web.js` (`ea8f6da`) with the new tests: `evidence/d2/D2-02_failing_first_ea8f6da.log`: the updated sign-in case and the new D2-02 case fail (303 with `Location`); the two cases that reuse the session cookie from the sign-in case fail with them; 21 pass. With the correction all 25 Node cases pass. Full suite and builder FULL run: see the evidence commit named in the review request.

## 5. Remaining limitations

Verified against the response in Node, not in a browser engine; the browser behaviour is verified when the Owner signs in after the redeployment (R34-N01 integration note).
