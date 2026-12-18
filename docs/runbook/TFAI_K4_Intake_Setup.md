# K4 intake agent: setup and the real-Drive test (QA)

| Field | Value |
|---|---|
| Design | FSD 1.0 FU-1 (signed agent requests), FU-2 (on-demand intake, H-2 steps 1-5), FU-25 (3) (Google Docs and Sheets, N1-N6); Annex B §§2-3; OD-046 |
| Code | `agent/k4/intake.js` with `agent/k4/backup.js` and `agent/k4/appsscript.json` (WP-02 increment C) |
| Authority | TFAI-DEC-R1A-002 (WP-02). QA only: the QA Neon project and the QA Worker. Synthetic data only, zero cost. This is increment D, a step the Owner runs; the builder cannot reach Google Drive, Neon or Cloudflare |
| Before | The QA instance's compliance record names the new path `AGENT_INTAKE` (runbook §8.3, `tfai_compliance_decide`; a synthetic QA record, not the decision for real data). Without it the agent's root and custody writes are refused (`E-COMPLIANCE-UNDECIDED`) |
| Time | About 45 minutes |

## 1. What the intake module does

Intake runs only when you ask for it: the **Process Inbox** button on a company's Inbox page (`/app/c/<company>/inbox`), or `intake_request` in the AI chat. The Worker then sends one signed wake-up to the script's web app. The script checks the signature (HMAC under the agent key), the time (within five minutes) and that the wake-up was not seen before, makes one trigger about a minute later and answers at once. The wake-up carries no instruction: the run asks K3 which requests are open.

A run takes the script lock (shared with the backup; when the backup holds it, the run tries again a minute later), registers any root folder you named in the AI chat (`drive_root_request`) after reading the folder and every registered root live, and then, for each open request, lists the files directly in the company's Inbox folder. For each file not yet registered at its current revision it:

1. reads Drive's metadata and the folder chain up to My Drive;
2. finds its copy in the company's Processed folder by two hidden properties (`tfai_src`, `tfai_rev`), or makes a server-side copy carrying them;
3. reads the bytes of the file and of the copy and computes SHA-256 and MD5 of both;
4. reads the metadata again (a change during the read is retried at the next run);
5. asks K3 to register the file. K3 decides: type, size (20 MiB at most), chain, checksums and duplicates.

A Google Doc or Sheet has no bytes of its own. The script exports it (Doc: PDF and DOCX; Sheet: XLSX) through the Drive export endpoint with its own token, writes the exports into the Processed folder, has K3 record a receipt for each, reads them back and registers the Doc or Sheet version from the receipted exports. An export found in Processed without a receipt is reported, not used.

The script never deletes, trashes, moves or changes a file, and never changes anything in the Inbox. A run stops taking files after 4.5 minutes, reports the request as partial and wakes itself once more for the rest. Its summary (counts and codes, no file names) is in the Script Property `TFAI_IN_LAST` and the execution log.

## 2. Add the intake module to the K4 project

Use the Apps Script project of the backup agent (`docs/runbook/TFAI_K4_Backup_Setup.md`): both modules share its registration code and its settings.

1. **Editor**: replace `appsscript.json` with `agent/k4/appsscript.json` from the commit. It adds the `webapp` section (execute as you, anyone may call it: the signature is the check). The four permissions are unchanged.
2. Replace `Code.gs` with `agent/k4/backup.js` from the commit. Add a script file (**+**, **Script**) named `intake` and paste `agent/k4/intake.js` into it. Save.
3. Compute the release digest of the intake file on your computer, from the checkout of the commit:

   ```bash
   sha256sum agent/k4/intake.js
   ```

4. **Project Settings**, **Script Properties**: add `TFAI_IN_RELEASE_DIGEST` with the 64 hex characters printed. `TFAI_K2_URL` and `TFAI_AGENT_CODE` are already there from the backup setup. Keep all three out of the project thread and out of Git.

## 3. Deploy the web app and register it

1. **Deploy**, **New deployment**, type **Web app**. Execute as: **Me**. Who has access: **Anyone**. **Deploy**, and approve the permissions it asks for.
2. In the editor, select the function `tfaiIntakeSetup` and **Run**. The log shows `"outcome":"SETUP"`, `"web_app":"DEPLOYED"`, `"webapp_url_registered":true`. Do not paste the web-app URL into the thread.
3. After every later change of the code, use **Deploy**, **Manage deployments**, edit the deployment and choose **New version**: the URL stays the same.

## 4. The real-Drive test (synthetic files only)

1. In My Drive, make a folder `TFAI QA Clients` with two folders in it, `QA-A Inbox` and `QA-B Inbox`, and two folders at the top of My Drive, `QA-A Processed` and `QA-B Processed`.
2. For two synthetic QA companies (A and B), in the AI chat: bind the agent (Inbox page, **Bind the automation agent**), then ask the AI to call `drive_root_request` for each company's Inbox and Processed folder, with the folder id from the folder's address in Drive.
3. Put synthetic files into `QA-A Inbox`: one small PDF, one CSV, one Google Doc, one Google Sheet, one ZIP file. Put one synthetic PDF directly into `TFAI QA Clients`.
4. On company A's Inbox page, press **Process Inbox**. The QA instance is `SYNTHETIC`, so an ordinary company takes no evidence (H-2 §11): K3 runs every check of the file and refuses only at the very last step, the source's verification, with `E-DATA-CLASS`. Within about two minutes the page (reload it) shows the request ended with four items failed `E-DATA-CLASS` (the PDF, the CSV, the Doc, the Sheet: every check before that step passed on real Drive data) and the ZIP rejected (`E-VERIFY-TYPE`). `QA-A Processed` holds the two copies and three exports (`.pdf`, `.docx` of the Doc, `.xlsx` of the Sheet). Nothing in `QA-A Inbox` changed. Any other code on one of the four files is a finding.
5. Press **Process Inbox** again: the four files end `E-DATA-CLASS` again and nothing new appears in `QA-A Processed` (the copies and the receipted exports are reused). Registration itself is tested locally against a real K3 (`tests/test_wp02_intake.py`, `tests/test_wp02_k4.py`).
6. In the AI chat, call `intake_request` for company A with scope `INSTALLATION_UNASSIGNED`: the loose PDF in `TFAI QA Clients` is reported as unassigned, not registered.
7. If a wake-up did not arrive (the request stays "waiting" for more than five minutes), run `tfaiIntakeProcessNow` from the editor; the page shows a hint when the wake-up failed three times.
8. Paste into the project thread: the Inbox page's counts for each step and the output of `tfaiIntakeLastRun` (counts and codes only).

## 5. What to keep out of Git and the thread

The web-app URL, the registration code, Drive folder and file ids, and the release digest of the deployed copy stay in your Google account and on your computer. The QA results go to the project thread as counts and codes.
