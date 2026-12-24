# WP-08 build note, part 1: the web app as an assistant

| Field | Value |
|---|---|
| Document | TFAI-FD-R1B2-002 |
| Packet | WP-08, first part: the Home page, the question bar, the two languages and the look of every web view. The rest of WP-08 is listed in section 7 |
| Authority | Owner, 2026-12-24 03:47 UTC (the web app is to be redone, warm, interactive and with the feel of an AI assistant); 04:02 UTC (fixed rules only, no model connected); 04:04 UTC (prototype accepted: language button Chinese and English, style button, temple blue as default, a soft rounded Kai typeface for Chinese). To be entered in the Owner Directive Register as OD-110 after PR #64 is merged. Terms of D-13: synthetic data only; merge and deployment need a separate Owner authorization |
| Branch | `feat/wp-08-web-assistant`, from main after PR #80 (`c35a57b`) |
| Schema | Unchanged. No migration, no new database function, no new tool |
| Status | Implemented, Builder-tested. Not independently verified. Not deployed |

## 1. What changes for the user

- **FU-80, Home.** Home speaks first: a greeting by the hour in Ontario, then the one matter to do now with the document or the form it needs, then one press to the next matter. A reading is confirmed beside its document on Home itself. Settings are asked for a few at a time. At the side stand the accounts with the closing balances of their last statements, what has arrived for each month of the fiscal year, and the latest documents.
- **FU-81, question bar.** Prepared questions and a free question. Both are answered from the company's own records.
- **Languages (OD-072, OD-077).** Two buttons on every signed-in page, English and Simplified Chinese, one language at a time. Without a choice, the first language of the browser decides.
- **Look (OD-078 to OD-083).** The three looks stay behind the style button; temple blue stays the default. Chinese is set in LXGW WenKai.

## 2. FU-80 Home

1. The matters, in the order of the work: company settings that block the work, the Drive agent, documents not read, readings to confirm, open problems, decisions, proposals, missing documents. Once a version of the settings is accepted, fields left empty block nothing and come last. Each comes from a record; a matter disappears only when its record says it is done.
2. "Leave it for now" goes to the next matter and changes nothing.
3. Every action on Home is the existing action of the page it comes from: same route, same CSRF check, same database function, same confirmation. Home adds no way to accept, confirm or decide anything. After an action started on Home, the user returns to Home at the next matter.
4. Balances are labelled as the closing balances printed on the last statements, with their date.
5. The page works without its script; the script only adds the copy button and the sign of a running step.

## 3. FU-81 Question bar

1. `POST /app/ask` matches the question to one rule by its words, English or Chinese (`worker/src/ask.js`), and answers from the records Home already read. It writes nothing. The question is not stored and not logged.
2. **No AI model is called.** The Worker's outbound hosts for data are unchanged. The page says so under the box.
3. Tax, payroll, profit, spending, "why" and "should" questions are refused a rule on purpose and are never guessed. These, and every question no rule covers, are handed over as words to copy into the user's own AI assistant, with links that open Claude or ChatGPT. Only the user sends them.
4. Accepted limit: rules read words, not meaning. A question worded unusually can get the hand-over, or the answer of a neighbouring rule; each answer names what it shows.

## 4. The two languages

1. Pages are built in English. When the user chose Chinese, the finished page passes once through `worker/src/lang.js`, which replaces whole texts found in the dictionary `worker/src/zh.js` and escapes them again. Data (names, documents, amounts, codes) has no entry, and elements marked `translate="no"` are not read. Stored data, codes, tool names and logs stay English.
2. The choice is a cookie of the web app (`POST /app/language`), not a company setting. The sign-in and consent pages follow it but carry no button, because a press there would leave the sign-in.
3. A text without an entry stays wholly English. So that this does not happen unnoticed, `worker/test/chinese.mjs` puts every page made by a Node test into Chinese and fails the file with each missing sentence.

## 5. The typeface

LXGW WenKai, SIL Open Font License 1.1 (licence text: `worker/licences/OFL-LXGW-WenKai.txt`). `tools/build_kai_font.py` cuts it to the characters the pages use and writes `worker/src/kai_fonts.js`; the Worker serves it itself, so no other host is asked. A character outside the set, for example in a Chinese company name, is shown in the Kai typeface of the user's device. Figures and Latin text keep Source Sans. A test fails when a page uses a Chinese character that is not in the set.

## 6. Usage findings corrected

| Id | Finding | Disposition |
|---|---|---|
| UL-070 | The web app is a set of tables without warmth or guidance (Owner, 2026-12-24) | Corrected: FU-80, FU-81 |
| UL-071 | The web app is English only although OD-072 asks for two languages | Corrected: section 4 |

## 7. Not in this part

Still open in WP-08: installation as an app and its offline shell (UI-013), blocking of wrong input as it is typed (UI-017), company logo (UI-016), the selector for 100 companies (SET-015), batch approval (GATE-004), exports from the web (UI-007), the status view items of OPS-005, and the complete acceptance runs of UI-001 to UI-018 with AT-024, AT-068 and AT-078. No acceptance scenario is claimed here.

## 8. Tests

| What | Where |
|---|---|
| Matters, order, return to Home, settings groups, escaping, greeting, rules in both languages | `worker/test/home_view.test.mjs` |
| Language choice, dictionary holes, no added markup, characters of the typeface, form messages | `worker/test/lang.test.mjs` |
| Every page of the Node tests has its Chinese | `worker/test/chinese.mjs` |
| Routes `/app/language` and `/app/ask`: CSRF, return address, nothing stored | `worker/test/worker.test.mjs` |
| Contrast of the looks | `worker/test/look.test.mjs` |
| Routes, hosts and handlers against the registry | `governance/TFAI_Scope_Guard.json`, `tools/scope_guard.py` |

The results are in the pull request, bound to its head commit. Checked by the builder in Chromium at 360, 390, 768 and 1440 px, in both languages and the three looks, with invented data: no page wider than the screen, no text below 12 px, no console error of the views. NOT_EXECUTED: a real phone, Safari, a screen reader.
