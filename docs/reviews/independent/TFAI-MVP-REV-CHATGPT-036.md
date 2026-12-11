<!-- Stored per docs/reviews/REVIEW_EXCHANGE_PROTOCOL.md (D-16). Source: https://github.com/walter-luo/taxfinanceai/pull/10#issuecomment-7422831343 ; author: walter-luo ; created: 2026-12-04T20:06:17Z ; body sha256: 0377ae323305c8d67dd7542664f03157ddf8e7ee04dd1d3109072b95aedfc4a3. The text below this comment is the comment body, byte-for-byte. -->
REVIEW-RECORD TFAI-MVP-REV-CHATGPT-036

| Field | Value |
|---|---|
| Record ID | TFAI-MVP-REV-CHATGPT-036 |
| Commit reviewed | cac1a8e2874acc75fa016775b2287995d859fab9 |
| Review date | 2026-12-04, America/Toronto |
| Stage | Independent implementation review of deployment finding D2-03 (web approval POST origin), blocking-only |
| Verdict | APPROVE |
| Tests executed by reviewer | NOT EXECUTED |

### 1. Prior finding dispositions

| ID | State |
|---|---|
| R31-B01 | CLOSED — operations/admission.py:255–261,379–389 and ops/release_record.py:59–64,117–128 are unchanged in the exact four-commit comparison; the lossless path checks and exact-file exemption remain intact. |
| H2I-B04 | NOT REOPENED — operations/admission.py:220–252,274–392 is unchanged. The Owner review list preserves the earlier records and findings, demotes REV-034 and appends REV-035 as the sole final implementation review, with provenance confirmed. I compared the stored REV-035 record and request bodies with live comments 7421147601 and 7421080207; both match exactly after removing the storage header. |
| R14-B01 | CLOSED — no skills SQL, migration, manual-result authorization or source-eligibility implementation changed. |
| R14-B02 | CLOSED — ops/release_record.py:45–47,86–158 is unchanged; fresh validation, deterministic derivation, no-skips and code-change checks remain enforced. |
| R16-B01 | CLOSED — no restore, migration or fallback MATCH implementation changed. |
| D06D-R01 | CLOSED — no restore-time obligation-preservation or fallback MATCH implementation changed. |

**D2-03 assessment.** The correction addresses the reported failure without weakening the POST authorization boundary. I independently verified the normative cause against WHATWG Fetch §3.2, algorithm for appending a request Origin header (https://fetch.spec.whatwg.org/#origin-header). For a non-CORS form POST, no-referrer causes a null Origin; same-origin preserves the serialized origin for a same-origin request without redirect taint, but nulls it for a cross-origin request. Strictly, this policy-dependent step belongs to appending the Origin header, rather than the earlier origin-serialization algorithm named in the build note. W3C Referrer Policy §3.3 (https://www.w3.org/TR/referrer-policy/#referrer-policy-same-origin) independently confirms that same-origin permits a same-origin Referer and omits it across origins.

- I compared the entire worker/src/web.js contents at 67319a2 and cac1a8e. The only difference is the one header value plus two explanatory comment lines, at :18–20. The four-commit comparison identifies no other changed production source file.
- worker/src/web.js:83–118 retains session lookup, exact Origin equality, rejection of any present Sec-Fetch-Site other than same-origin, session-bound CSRF hash comparison, server-side session revocation and version/lock/hash-bound proposal_decide. worker/src/app.js:192–197 still passes the configured PUBLIC_ORIGIN (with the pre-existing request-origin fallback) to handleWeb. A literal null or missing Origin is not accepted as a valid configured public origin. No fallback accepting a null Origin, broadened CORS access, or new write path is introduced.
- worker/src/web.js:15–25,39,54–80 preserves the other security headers, strict session cookie, browser-binding login cookie, single-use state, PKCE, nonce and D2-02 intermediate HTML navigation. The fixed refresh and fallback link remain same-origin. The shared header change also applies to callback HTML; it does allow same-origin Referer URLs, unlike no-referrer, which warrants the limited logging precaution below. No cross-origin Referer disclosure is introduced.
- worker/test/worker.test.mjs:462–475 exercises the header on signed-out, callback and signed-in responses; a valid-session sign-out with explicit Origin null must fail, while a valid same-origin sign-out must succeed. The existing exact-version approval, cross-origin/same-site refusal, invalid CSRF, forged cookie and sign-out revocation checks remain at :483–519. tests/test_worker.py:92–102 retains the Node exit/failure checks and increases the required pass count from 25 to 26. The failing-first artifact evidence/d2/D2-03_failing_first_7199004.log:141–179 reports 25 passes and one failure on the old header value, not a browser reproduction of the original POST behavior.

### 2. New blocking findings

None established within the requested implementation delta.

### 3. Non-blocking advice

R36-N01 — Extend the already planned synthetic browser integration verification after the combined D2-02/D2-03 redeployment: without manually injecting Origin or Cookie, verify automatic signed-in arrival, ordinary sign-out, and both approval and rejection of separate synthetic proposals with correct version/hash and resulting audit/state, then verify the old session is refused. Record the actual deployment identity, browser/version, statuses and sanitized Origin/Sec-Fetch-Site observations. Do not capture cookies, CSRF values, OAuth codes or complete callback URLs. Because same-origin Referer may include the callback query on the follow-up navigation or proposal identifiers on internal navigation, ensure request/referrer logs are appropriately redacted; the callback consumes state and exchanges the code before issuing the page, so no new blocking authorization failure was established. If necessary, consider retaining no-referrer specifically on callback-only responses as a separately reviewed hardening change; do not weaken the POST gate for privacy configurations that suppress Origin. The browser-level regression remains a separately authorized follow-up, not a reason to edit reviewed code/tests merely to incorporate this record.

### 4. Evidence, limitations and sequencing

Independent static review of the pinned commit and exact range 67319a2..cac1a8e, including the governing agent/DEVOPS instructions, D-16 protocol, previous review/response, review-list transition, production source, test changes, failing-first log and builder evidence. No reviewer tests, browser, database, smoke, admission validator or evidence hash recomputation were executed.

Builder FULL run evidence/runs/20261204T190753Z-3b6f7b/run_validation.json:2–6,24–34 reports 758 collected and passed, no optional skips, tested commit 51a995b095755ae12abfe2b49a84409abc061288. environment.json:4–7,16–17 reports clean pre/post-run tree and zero pytest/smoke exit codes; test_run.log:846–850 reports both Worker wrappers passing and 758 total passes; fresh_install_smoke.log:109 reports SMOKE_OK. These are inspected builder artifacts, not independently reproduced results. The exact comparison 51a995b..cac1a8e adds only the review request and evidence.

Store this record and request per D-16, confirm live provenance, append REV-036 as the sole final implementation review while preserving the earlier records and findings, then produce fresh FULL no-skips builder evidence and the new release record from the clean successor. The prior release/deployment does not certify either correction. Combined synthetic redeployment requires Owner authorization, a new deployment record, actual browser verification and the recovery drill bound to that deployment; compliance, backup and separate typed Owner real-data authorization remain required.

APPROVE is limited to the requested blocking-only static implementation review. It is not independent test execution, release, deployment, real-data admission, merge or Owner acceptance. Only the Owner accepts work.