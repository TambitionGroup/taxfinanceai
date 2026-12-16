# Stage 3 Apps Script probe: Owner setup (about 10 minutes)

**What this is:** a verification spike for the K4 Google-side agent (Architecture rev 0.2 §4.1, §9.1 V-01, V-02, V-04, V-05, V-06). It is not product code. It uses **synthetic data only**. It works inside one folder it creates, `TFAI-Stage3-Probe` in your My Drive, and touches nothing else. Gmail is called once (`getProfile`) only to see whether a personal script may use the restricted `gmail.readonly` scope; no message, label or address is read or reported. No cost.

**Use your own Google account** (the one that will later run TaxFinanceAI), because the point is to see how a consumer account behaves.

## Steps

1. Open <https://script.google.com>, click **New project**, rename it `TFAI Stage 3 Probe`.
2. **Project Settings** (gear icon) → tick **Show "appsscript.json" manifest file in editor**.
3. In the editor, open `appsscript.json` and replace its whole content with this repository file `docs/rereview/stage3/apps_script_probe/appsscript.json`.
4. Open `Code.gs` and replace its whole content with `docs/rereview/stage3/apps_script_probe/Code.gs`. Save (Ctrl+S).
5. In the function list at the top, choose **probeSetup** and click **Run**. Google asks for authorization:
   - choose your account;
   - you will see **"Google hasn't verified this app"**; click **Advanced** → **Go to TFAI Stage 3 Probe (unsafe)**. This is expected for your own unpublished script. Please **note exactly what the screens say** (a screenshot is fine), because this is part of test V-02;
   - allow the listed permissions.
6. Run **probeIntake**. It may take 1–3 minutes.
7. Run **startOverlapProbe**. Wait 2 minutes.
8. Run **startHeartbeat**.
9. Run **probeReport**.
10. Tell me in the thread "probe done". I read `TFAI-Stage3-Probe/TFAI-Stage3-Results.json` myself through my Drive connector; you do not need to copy anything.

Leave the project in place for about 3 days (the hourly heartbeat tests whether triggers keep running without new consent). I will then ask you to run **probeReport** once more, and finally **probeCleanup**, which deletes the triggers and moves the probe folder to the trash. You can also remove the script's access at any time in your Google Account → Security → Third-party access.

## What each run tests

| Run | Tests |
|---|---|
| probeSetup | Creating 1, 5, 10 and 20 MiB synthetic files, a synthetic PDF statement and a CSV |
| probeIntake | V-01 time and quota for reading and hashing up to 20 MiB; V-04 the H-2 receipt fields (M1, M2, SHA-256, MD5, chain to My Drive) with the hashes compared to the builder's independently computed values and to Drive's own MD5/SHA-256; V-05 restartable copy; Drive OCR text of the PDF |
| startOverlapProbe | V-03 two runs started together: only one may hold the script lock |
| startHeartbeat | V-02 trigger persistence |
| probeReport | Collects the above; checks the restricted Gmail scope |

## Quota figures used for planning (to be confirmed by the run)

Apps Script quotas page (last updated 2026-09-03), consumer accounts, as read on 2026-12-11 through a summarized fetch (verify on the page): 6 min per execution; 90 min per day total trigger runtime; 20 triggers per user per script; 20,000 URL Fetch calls per day; 50 MB per URL Fetch response; 50,000 Properties reads/writes per day; 30 simultaneous executions per user. Source: <https://developers.google.com/apps-script/guides/services/quotas>.
