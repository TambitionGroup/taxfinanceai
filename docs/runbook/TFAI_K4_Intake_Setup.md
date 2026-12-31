# K4 intake agent: setup and the real-Drive test (QA)

| Field | Value |
|---|---|
| Design | FSD 1.0 FU-1 (signed agent requests), FU-2 (on-demand intake, H-2 steps 1-5), FU-25 (3) (Google Docs and Sheets, N1-N6); Annex B §§2-3; OD-046 |
| Code | `agent/k4/intake.js` with `agent/k4/backup.js` and `agent/k4/appsscript.json` (WP-02 increment C); from schema head 50 on also `agent/k4/desk.js` (WP-12) |
| Authority | TFAI-DEC-R1A-002 (WP-02). QA only: the QA Neon project and the QA Worker. Synthetic data only, zero cost. This is increment D, a step the Owner runs; the builder cannot reach Google Drive, Neon or Cloudflare |
| Before | The instance's compliance record names the new path `AGENT_INTAKE` (runbook §8.3, `tfai_compliance_decide`). Without it the agent's root and custody writes are refused (`E-COMPLIANCE-UNDECIDED`). For the QA test (§4) `qa_run.sh --intake` records a synthetic QA record that permits `AGENT_INTAKE` only; it is not the decision for real data |
| Time | About 60 minutes for the QA test, most of it the QA run's other phases |

## 1. What the intake module does

Intake runs only when you ask for it: the **Process Inbox** button on a company's Inbox page (`/app/c/<company>/inbox`), or `intake_request` in the AI chat. The Worker then sends one signed wake-up to the script's web app. The script checks the signature (HMAC under the agent key), the time (within five minutes) and that the wake-up was not seen before, makes one trigger about a minute later and answers at once. The wake-up carries no instruction: the run asks K3 which requests are open.

A run takes the script lock (shared with the backup; when the backup holds it, the run tries again a minute later), registers any root folder you named in the AI chat (`drive_root_request`) after reading the folder and every registered root live, and then, for each open request, lists the files directly in the company's Inbox folder. For each file not yet registered at its current revision it:

1. reads Drive's metadata and the folder chain up to My Drive;
2. finds its copy in the company's Processed folder by two hidden properties (`tfai_src`, `tfai_rev`), or makes a server-side copy carrying them;
3. reads the bytes of the file and of the copy and computes SHA-256 and MD5 of both;
4. reads the metadata again (a change during the read is retried at the next run);
5. asks K3 to register the file. K3 decides: type, size (20 MiB at most), chain, checksums and duplicates.

A Google Doc or Sheet has no bytes of its own. The script exports it (Doc: PDF and DOCX; Sheet: XLSX) through the Drive export endpoint with its own token, writes the exports into the Processed folder, has K3 record a receipt for each, reads them back and registers the Doc or Sheet version from the receipted exports. An export found in Processed without a receipt is reported, not used.

From schema head 46 on, the script reads the Inbox folder and the folders below it, at most 6 levels deep and 200 folders per request. A folder beyond these limits is shown on the Inbox page as a failed item. From head 48 on, a folder whose name says payroll, pay stubs, pay slips or timesheets is not opened: such files can carry a social insurance number. The Inbox page names it as left alone, and the database refuses a file listed in one. The script never deletes, trashes, moves or changes a file, and never changes anything in the Inbox. A run stops taking files after 4.5 minutes, reports the request as partial and wakes itself once more for the rest. Its summary (counts and codes, no file names) is in the Script Property `TFAI_IN_LAST` and the execution log.

From small update 1 on ([build note](../design/TFAI_SU1_Build_Note.md)), the copy of a file from the Inbox folder of a year goes to `30-Processed/<year>`; the script makes that folder once. A file without a year folder is copied to `30-Processed` itself. Copies from before stay where they are and are found there. The database does not change for this; the script is pasted again and its digest set again (section 2, steps 2 to 4, and section 3, step 8).

### 1a. Set up a company in one step (from schema head 47 on)

On the Inbox page of the company press **Set up this company**, or let the AI chat call `company_setup_request`. The script then looks into the folder `TaxFinanceAI` of My Drive. A folder there belongs to the company when its name is the company's legal name or short code; capital letters, spaces and punctuation do not matter. In it, the folders named `Inbox` and `Processed` (a number in front is allowed, as in `20-Inbox`) become the company's roots. A missing one is made (`20-Inbox`, `30-Processed`), and a new Inbox gets the folders `<year>/<kind>` for the last three fiscal years on record. Nothing that exists is renamed, moved or removed, and no document is registered.

The result is on the Inbox page after about a minute. The script asks instead of guessing: when no folder carries the company's name but others hold an Inbox or Processed folder, when several carry it, or when an Inbox lies directly in `TaxFinanceAI` and may be common to several companies, the page offers the company folders it found and **None of these, make new folders**. When the company's folder holds two Inbox or two Processed folders, nothing is registered until one is renamed. Folders outside `TaxFinanceAI` are named as before (`drive_root_request`).

### 1b. Folders, reports, requirements and the event log (from schema head 50 on)

After the requests of a run the script asks K3 for the other open work, and the nightly run does the same. `desk.js` does it:

- **Folders.** In the main folder `TaxFinanceAI`: `10-Governance` and `60-Daily-Logs`. In each company folder whose Inbox and Processed folders are registered: `40-CPA-Worksheets`, `50-Corp-Reports` and `90-Archive` with one folder for each of the latest three fiscal years, and `70-Employee-Private`. A folder that exists under this exact name is used. Two folders of one name are reported and neither is used: rename one.
- **Documents.** The Google Doc `Temporary Requirements` in `10-Governance` and one Google Doc `Event Log <year>` in `60-Daily-Logs`. The script only adds lines at the end. What you write into them stays, but the system does not read it: tell the AI a requirement, and it records the line.
- **Reports.** `output_request` in the AI chat orders a report; one or two minutes later an XLSX and a PDF lie in the folder of the year. The files of the version before move to `90-Archive/<year>`. A file you changed, moved or removed is left as it is. The script deletes nothing.

The main folder must be named `TaxFinanceAI`, every company folder must lie directly in it, and the Inbox and Processed folders directly in the company folder. With another layout nothing is written and the event log shows the fault `E-OUTPUT-LAYOUT`; reading the Inbox is not affected.

## 2. Add the intake module to the K4 project

In operation, use the Apps Script project of the backup agent (`docs/runbook/TFAI_K4_Backup_Setup.md`): both modules share its registration code and its settings. For the QA test (§4) use a project of its own, as `qa_run.sh --intake` prints: the same three files, its own registration code, and no backup trigger.

1. **Editor**: replace `appsscript.json` with `agent/k4/appsscript.json` from the commit. It adds the `webapp` section (execute as you, anyone may call it: the signature is the check). The four permissions are unchanged.
2. Replace `Code.gs` with `agent/k4/backup.js` from the commit. Add a script file (**+**, **Script**) named `intake` and paste `agent/k4/intake.js` into it. From schema head 50 on add a third script file named `desk` with `agent/k4/desk.js`, and from schema head 69 on a fourth named `reader` with `agent/k4/reader.js`: it reads the text of the ledger reports that come as PDF. Save.
3. Compute the release digest of the intake file on your computer, from the checkout of the commit:

   ```bash
   sha256sum agent/k4/intake.js
   ```

4. **Project Settings**, **Script Properties**: add `TFAI_IN_RELEASE_DIGEST` with the 64 hex characters printed. `TFAI_K2_URL` and `TFAI_AGENT_CODE` are already there from the backup setup. Keep all three out of the project thread and out of Git.

## 3. Deploy the web app and register it

1. **Deploy**, **New deployment**, type **Web app**. Execute as: **Me**. Who has access: **Anyone**. **Deploy**, and approve the permissions it asks for.
2. The deployment dialog shows the **Web app URL** (it ends in `/exec`). **Copy** it and add it in **Project Settings**, **Script Properties** as `TFAI_IN_WEBAPP_URL`. (Run from the editor, the script itself only sees the editor's test URL ending in `/dev`, which K3 does not accept; QA run of 2026-12-18, D-16.)
3. In the editor, select the function `tfaiIntakeSetup` and **Run**. The log shows `"outcome":"SETUP"`, `"web_app":"DEPLOYED"`, `"webapp_url_registered":true`. `"web_app":"NEEDS_TFAI_IN_WEBAPP_URL"` means step 2 was missed. Do not paste the web-app URL into the thread.
4. **Order of an upgrade to schema head 46, 47 or 48 (Inbox folders, one-step set-up, payroll folders left alone).** First the database and the Worker, then this script. The earlier script works with the new database; it reads only the files directly in the Inbox. The new script on a database below head 46 fails with `E-INTAKE-ITEM` for a file in a folder. With the earlier script a set-up request ends with `E-ROOT-MISSING` and changes nothing. Set `TFAI_IN_RELEASE_DIGEST` again (section 2, step 3).
5. **Order of an upgrade to schema head 50 (folders, reports, requirements, event log).** First the database and the Worker, then the script: replace `Code.gs` (`backup.js`) and `intake`, add the file `desk`, set `TFAI_IN_RELEASE_DIGEST` again, and deploy a new version (step 8). The permissions are the same, so Google does not ask again. The earlier script works with the new database: it reads the Inbox as before, and folders, lines and reports wait. The new script on a database below head 49 also reads the Inbox as before; its log then shows `E-AGENT-TOOL` for the desk, and a night ends with the alert `E-K4-DESK`.
6. **Order of an upgrade to schema head 51 (payroll).** First the Worker secret `SIN_KEY` ([runbook](TFAI_Runbook.md) section 3), then the database and the Worker, then the script: replace all three files, set `TFAI_IN_RELEASE_DIGEST` again, and deploy a new version (step 8). The permissions are the same. From then on the folder `26-Timesheet-Payroll` is read; the earlier script leaves it alone. Payroll files that already lie there are registered with the first run.
7. **Order of an upgrade to schema head 62 (two kinds of users, invoices by e-mail).** First the database and the Worker, then the script, on the same day. The earlier script works with the new database: it takes only accepted files, but it does not send reminders, share folders, read the mailbox or give a copy its standard name.
   1. Replace `appsscript.json`, `intake` and `desk`; `backup.js` is unchanged. The manifest adds the Gmail service and two permissions: to send e-mail as you, and to read your e-mail. Under **Services**, **Drive** and **Gmail** are listed. When the script belongs to a Google Cloud project of your own and not to its default project, enable the Gmail API there first ([Google](https://developers.google.com/apps-script/guides/services/advanced)).
   2. Set `TFAI_IN_RELEASE_DIGEST` again (section 2, step 3).
   3. Run `tfaiIntakeSetup` in the editor. Google asks again, because the permissions changed: **Review permissions**, your account, **Advanced**, **Go to** the project, tick every permission, **Allow**. Until this is done the triggers of the script, also the nightly backup, can stop with "Authorization required".
   4. Deploy a new version (step 8).
8. After every later change of the code, use **Deploy**, **Manage deployments**, edit the deployment and choose **New version**: the URL stays the same.

## 4. The real-Drive test (QA, synthetic files only)

The QA Worker has no Google sign-in (`GOOGLE_CLIENT_ID` is `not-configured`), so its Inbox page and the AI chat cannot be used on QA. `qa_run.sh --intake` stands in for them: it asks for the roots and the intake requests through `tfai_api_call` as the Owner, exactly the tool calls the page and the chat make, and sends each wake-up as the Worker does (`worker/src/intake.js` `sendWake`): K3's signed body from `tfai_bk.intake_wake` on the `tfai_backup` login, POSTed to the agent's web app without following the redirect, the outcome reported back to K3. Everything the agent itself does goes through the QA Worker. The Worker's own wake-up path is builder-tested (`worker/test/intake.test.mjs`).

1. In WSL, from your checkout: `git fetch origin && bash release/qa/qa_run.sh <commit> --intake`. Phases 1 to 8 run as in every QA run. Keep the terminal open: phase 9 waits for you.
2. Phase 9 records the synthetic QA compliance record (`AGENT_INTAKE` `PERMITTED`, every other path `UNRESOLVED`), makes a second synthetic company, registers one intake agent (no backup authority) bound to both, and prints what to do in the browser:
   - a new Apps Script project `TFAI QA Intake` with the three files of §2 from the commit;
   - its Script Properties `TFAI_K2_URL` (the QA Worker URL it prints), `TFAI_AGENT_CODE` (`clip.exe < ~/.tfai-qa/intake/registration_code`) and `TFAI_IN_RELEASE_DIGEST` (printed);
   - the web-app deployment and `tfaiIntakeSetup` of §3;
   - in My Drive: a folder `TFAI QA Clients` holding `QA-A Inbox`, `QA-B Inbox` and one loose synthetic PDF; `QA-A Processed` and `QA-B Processed` at the top of My Drive; into `QA-A Inbox` one small synthetic PDF, one CSV (uploaded as a file, not converted), one Google Doc, one Google Sheet and one ZIP file. `QA-B Inbox` stays empty.
3. Press Enter in the terminal. The run checks that K3 holds the web-app URL, then asks for the four folders (paste each folder's address from Drive).
4. The run asks for the four roots and company A's first `INBOX` request and sends its wake-up. The agent's run (about a minute after the wake-up) registers the roots, then processes the Inbox. The QA instance is `SYNTHETIC`, so an ordinary company takes no evidence (H-2 §11): K3 runs every check of a file and refuses only at the very last step, the source's verification, with `E-DATA-CLASS`. Expected: the request closes `FAILED` with five files seen and none done, because every item failed (FSD 1.0 request states: `FAILED` when every item failed); the PDF, the CSV, the ZIP, the Doc and the Sheet fail `E-DATA-CLASS` (every check before that step passed on real Drive data; from WP-03 a ZIP is an accepted intake type, so it no longer ends `E-VERIFY-TYPE`); no rejected source. Since the correction of R1A2-REV-008 (WP-02 build note D-19) the data-class gate runs before anything of a file is written: no intake or export receipt, no native source, no file name on any item or report, and only the code and the method in each refusal's audit event; the Doc and the Sheet are refused at the first export step, so nothing is exported. `QA-A Processed` holds the three copies (PDF, CSV, ZIP) only. Nothing in `QA-A Inbox` changed. Any other code is a finding.
5. A second `INBOX` request: it closes `FAILED` again and the five files end `E-DATA-CLASS` again and nothing new is made (the copies are found again by their Drive properties and reused; still no export and no receipt). Registration itself is tested locally against a real K3 (`tests/test_wp02_intake.py`, `tests/test_wp02_k4.py`).
6. An `INSTALLATION_UNASSIGNED` request: `TFAI QA Clients` is the common parent of two companies' Inbox folders, so its loose PDF is reported `UNASSIGNED`, not registered.
7. If a request is not closed after ten minutes (`TFAI_QA_INTAKE_WAIT_S`, default 600), the run says so: run `tfaiIntakeProcessNow` once in the editor and it waits once more.
8. The run revokes the agent and removes its code file, then prints the summary (`INTAKE_REAL_DRIVE`, the checks, and per request the counts and codes). Paste the summary block into the project thread. Afterwards you may delete the `TFAI QA Intake` project and the QA folders: the agent is revoked.

## 5. What to keep out of Git and the thread

The web-app URL, the registration code, Drive folder and file ids, and the release digest of the deployed copy stay in your Google account and on your computer. The QA results go to the project thread as counts and codes.
