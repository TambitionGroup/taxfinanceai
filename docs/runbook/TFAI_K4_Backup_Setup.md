# K4 backup agent: setup and the real-Drive test (QA)

| Field | Value |
|---|---|
| Design | TFAI-BDR-S3-001 §§3 to 5 (set states, nightly cycle, Drive retention); FSD 1.0 FU-1 (signed agent requests, registration code in Script Properties), FU-7 (backup rotation, pruning log), FU-33 (b) step 7 (the reset log's Daily Log copy); OD-055; D-07 |
| Code | `agent/k4/backup.js` and `agent/k4/appsscript.json` (WP-09a increment C; the Daily Log step, increment D3) |
| Authority | D-13 (WP-09a); WP-09a plan decision 2026-12-16 20:54 UTC: K4 is tested on real Drive at the end of increment C, as a step the Owner runs. QA only: the QA Neon project and the QA Worker `taxfinanceai-qa`. Synthetic data only, zero cost |
| Who | The Owner, in the Owner's own Google account (the builder cannot reach Google Drive, Neon or Cloudflare) |
| Time | About 30 minutes, plus one look the next morning |

## 1. What K4 does

K4 is a small Google Apps Script program in your Google account. Once a night (a time trigger, 2 to 3 AM in the script's time zone, America/Toronto) it asks the Worker's backup module for the database's encrypted backup set and copies it into the folder `TFAI-Backups` of your Google Drive: one sub-folder per set, holding the encrypted parts (`.pgp`), the manifest and, written last, the completion marker. The next night it reads the set back from Drive, checks every file's SHA-256, and only then lets the database drop its staging copy. A night without a business change is skipped. When K3's retention (14 daily, 8 weekly, 12 monthly, 7 yearly; the newest complete and the newest restore-verified set always kept) names a set, K4 has K3 log the pruning first and then moves that set's folder to the Drive trash, where it stays recoverable for 30 days. K4 never deletes anything forever, never touches anything outside `TFAI-Backups`, and holds no key that can decrypt a set: the private key stays with you.

Every request K4 sends is signed with the agent key in its registration code (FSD FU-1); K3 refuses and logs anything else. When a night fails, Google sends its usual failure e-mail for the trigger; that is the alert in R1a.

Step 10 of the night (increment D3): when a reset, archive or deletion request has ended (done, cancelled or stopped), K3 writes one plain-text entry for it to a queue. K4 appends each waiting entry at the end of the Google Doc named by the Script Property `TFAI_DAILY_LOG_DOC`, after a marker line `[TFAI reset log, Daily Log entry <n>, <hash>]`, saves the document, and only then tells K3 the entry is appended. If that acknowledgement is lost, the next run finds the marker in the document and appends nothing twice. K4 only appends: it never edits, moves or removes anything already in the document. Without the property the entries wait in K3, and the web status page (`/app/status`) lists them as waiting.

Step 11 (WP-12, from schema head 50 on, when the file `desk` is in the project): the folders, log lines and reports that no run of the day has written. `docs/runbook/TFAI_K4_Intake_Setup.md` section 1b describes them. A fault there gives the alert `E-K4-DESK` with its code and does not touch the backup, which is finished by then.

## 2. Before you start

1. A QA run with the K4 preparation, from a checkout of the commit named in the project thread (`release/qa/README.md` §3):

   ```bash
   bash ~/tfai-qa-src/release/qa/qa_run.sh <commit> --k4
   ```

   Every result in its summary must be PASS, `K4_PREPARATION` included. Paste the summary block into the project thread as usual. Keep two things out of the thread and out of Git: the QA Worker URL the script prints, and the registration code in `~/.tfai-qa/k4/registration_code`.
2. A desktop browser signed in to the Google account whose Drive should hold the QA backups.

## 3. Create the Apps Script project

1. Open <https://script.google.com>, **New project**. Rename it (click "Untitled project") to `TFAI K4 backup (QA)`.
2. **Project Settings** (gear icon): tick **Show "appsscript.json" manifest file in editor**.
3. **Editor** (`<>` icon): open `appsscript.json`, select all, and replace it with the content of `agent/k4/appsscript.json` from the commit. It sets the time zone, the V8 runtime, the Drive API advanced service (v3) and exactly four permissions: Google Docs (to append the reset log's entries to the Daily Log document, step 10), Google Drive, external requests (to call the Worker) and triggers.
4. Open `Code.gs`, select all, and replace it with the content of `agent/k4/backup.js` from the commit. Save (Ctrl+S).
5. In the left panel under **Services** you should now see **Drive**. If it is missing, click **+** next to Services, choose **Drive API**, version **v3**, identifier `Drive`, **Add**.

## 4. Enter the settings

**Project Settings**, **Script Properties**, **Add script property**, once for each row:

| Property | Value |
|---|---|
| `TFAI_K2_URL` | The QA Worker URL from the QA run's last lines, `https://taxfinanceai-qa.<your subdomain>.workers.dev`, with no path and no trailing slash |
| `TFAI_AGENT_CODE` | The one line in `~/.tfai-qa/k4/registration_code`. In the WSL terminal, `clip.exe < ~/.tfai-qa/k4/registration_code` copies it to the Windows clipboard; paste it into the value field |
| `TFAI_DAILY_LOG_DOC` | For the QA test: the id of a new, empty Google Doc you create for it, for example `TFAI QA Daily Log (synthetic)`, never your real Daily Log (QA entries are synthetic). The id is the part of the document's address between `/d/` and `/edit`. Keep it out of the thread and out of Git. Leave this property out and the entries simply wait in K3 |

**Save script properties**. Optional: `TFAI_BK_HOUR` (0 to 23, default 2) moves the nightly hour.

## 5. Run the setup

1. In the editor, choose the function **tfaiBackupSetup** in the toolbar's function list and click **Run**.
2. The first run asks for authorization: **Review permissions**, choose your account. Google then says "Google hasn't verified this app", because the script is your own and unpublished: **Advanced**, **Go to TFAI K4 backup (QA) (unsafe)**, check the four permissions listed in §3 step 3, **Allow**.
3. The **Execution log** must end with one line like `{"outcome":"SETUP","agent_id":"…","folder":"TFAI-Backups","hour":2,…}`. The setup first calls the Worker: an error here (for example `E-AGENT-UNKNOWN`, `E-K4-SETUP`) means a setting in §4 is wrong; nothing was created.
4. **Triggers** (clock icon): exactly one trigger, function `tfaiBackupNight`, time-based, day timer, 2 AM to 3 AM. In Google Drive, `My Drive` now has an empty folder `TFAI-Backups`.

### 5a. A project created before increment D3

If you set up the project with the increment C code, replace `appsscript.json` and `Code.gs` as in §3 steps 3 and 4 with the content of the new commit and save. The new code needs one more permission (Google Docs), so Google must ask you once more before the next night: choose **tfaiDailyLogNow**, **Run**, and allow the four permissions as in §5 step 2. Without this, the next scheduled night fails with an authorization error. Then add `TFAI_DAILY_LOG_DOC` (§4) when you want the Daily Log copy, and run **tfaiDailyLogNow** again. Its log line ends with `"daily_log":{"outcome":"DONE","appended":[…],"already":[],"pending":0}` (`NOT_CONFIGURED` without the property). Running **tfaiBackupSetup** again is not needed; it does no harm.

## 6. Run two nights by hand

1. Choose **tfaiBackupNight**, **Run**. The log ends with a line whose `outcome` is `COMPLETE` (with `set_id` and the number of files `written`). In Drive, `TFAI-Backups/<set id>/` holds the `.pgp` parts, `<set id>.manifest.json` and `<set id>.COMPLETE`. If the outcome is `CONTINUE`, the set was larger than one run allows: K4 has scheduled `tfaiBackupContinue` one minute later; wait two minutes and look again (§8).
2. Run **tfaiBackupNight** again. The log ends with `"outcome":"SKIPPED_UNCHANGED"` and `"released":[{"set_id":"…","outcome":"RELEASED"}]`: K4 re-read the set in Drive, K3 compared every file's SHA-256 with its own record and released its staging copy, and nothing has changed since, so no new set was made.
3. In the WSL terminal:

   ```bash
   bash ~/tfai-qa-src/release/qa/qa_run.sh <commit> --k4-check
   ```

   It asks for the QA owner URL as before and prints a `TFAI-QA-K4-SUMMARY v1` block. Paste that block into the project thread. Expected: `"result":"PASS"`.

## 7. The next morning

1. Apps Script, **Executions**: one run of `tfaiBackupNight` of type **Time-Driven** between 2 and 3 AM, status **Completed**. Run `--k4-check` again and paste the block: it shows one more `SKIPPED_UNCHANGED`.
2. A failed night shows status **Failed** there, and Google e-mails you the error. `tfaiBackupLastRun` (Run, then read the log) shows the last recorded result, and so does the Script Property `TFAI_BK_LAST`.
3. A night whose backup succeeded but whose Daily Log step failed (for example the document was deleted, or `TFAI_DAILY_LOG_DOC` is not a document id) also shows **Failed**, with `E-K4-ALERT E-K4-DAILY-LOG <code>`; its log line still holds the backup's outcome. Nothing is lost: the entries stay waiting in K3 and the next night, or **tfaiDailyLogNow** after you fix the property, appends them.

## 8. Revocation test, then clean-up

1. `bash ~/tfai-qa-src/release/qa/qa_run.sh <commit> --k4-revoke` (revokes the agent and deletes the code file).
2. Run **tfaiBackupNight** once more in the editor. It must fail with `E-AGENT-REVOKED`; Drive is unchanged.
3. `--k4-check` again and paste the block: `"result":"PASS"`, with `refused_after_revoke` and `no_run_after_revoke` true.
4. Clean-up, all reversible and all yours to decide:
   - Apps Script, **Triggers**: delete the `tfaiBackupNight` trigger (otherwise the revoked agent fails every night and Google e-mails you each time). Or delete the whole project.
   - Delete the Script Property `TFAI_AGENT_CODE`.
   - Google Drive: the folder `TFAI-Backups` holds only synthetic QA data; move it to the trash when you no longer need it.
   - Google Account, **Security**, **Your connections to third-party apps and services**: remove `TFAI K4 backup (QA)` if you deleted the project.

## 9. Notes

- K4 uses the full Drive permission rather than the narrower "files this app created" permission, because a re-registered K4 (a new agent after a revocation) must still see and verify the folders its predecessor wrote. It reads and writes only inside `TFAI-Backups`.
- An Apps Script run may last 6 minutes and time triggers 90 minutes a day; K4 stops a run at 4.5 minutes and continues one minute later, at most 12 times a night (`E-K4-CONTINUATIONS` beyond that).
- The Daily Log step appends at most 20 entries a run and starts only with at least 30 seconds of the run left; the rest wait for the next run.
- The readable ZIP copy of a reset request's backup set (`<set id>.<company id>.readable.zip`, increment D3) is not written by K4. The Operator's `tfai_recover verify-company --reset-request` writes it from the decrypted, restore-verified set into the local `TFAI-Backups` folder it read the set from, beside the set's sub-folder. It reaches your Drive when that local folder is the one Google Drive for desktop syncs, or when you upload it yourself; K4 does not touch it.
- If the QA Worker is later deployed against another QA database (a new QA run), this agent is unknown there and every night fails with `E-AGENT-UNKNOWN`: delete the trigger first.
- Production use is a later step with its own authorization and its own registration on the production installation; nothing here touches production.
