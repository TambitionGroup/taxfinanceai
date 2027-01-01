/**
 * TaxFinanceAI K4, intake module (Google Apps Script, V8 runtime). WP-02 increment C.
 *
 * On-demand intake from the Owner's Google Drive (FSD 1.0 FU-1, FU-2, FU-25 (3); Annex B §§2-3; OD-046). It shares the
 * Apps Script project with backup.js and uses its helpers (parseCode_, err_, utf8_, hex_, sha256_, deleteTriggers_,
 * intProp_). Intake runs only when requested:
 *
 *   wake-up  K2 POSTs {agent_id, ts, nonce, sig} to this script's web app (doPost). The script checks the HMAC under the
 *            agent key ("TFAI-WAKE-1"), the time (within five minutes) and that the nonce is new, then creates one
 *            one-off trigger about a minute later and answers at once. The body carries no instruction: a forged or
 *            replayed wake-up can at most cause a run that finds no request (Annex B §2 step 2).
 *   run      (tfaiIntakeRun from that trigger, or tfaiIntakeProcessNow from the editor): take the script lock or end;
 *            agent_run_requests; agent_roots; read every pending root request's folder and the chains of every
 *            current root live and report them (K3 registers or refuses the root); then for each request, list the
 *            direct children of the company's Inbox root, report the listing, and take each file not registered at
 *            its head revision through the H-2 steps (FU-2):
 *              1. M1 metadata and parent chain;
 *              2. the copy in the Processed root found by appProperties tfai_src/tfai_rev, else a server-side copy
 *                 with them (several: the oldest is used and COPY_DUPLICATES reported; nothing is deleted);
 *              3. both byte streams read, SHA-256 and MD5 of each (Drive's md5Checksum goes to K3 in M1);
 *              4. M2 metadata of both (K3 requires M1 = M2);
 *              5. agent_source_register (K3 decides; ALREADY_REGISTERED is success).
 *            A Google Doc or Sheet takes the native path N1-N6 (FU-25 (3)): N1 metadata; N2 the export receipts K3
 *            holds (only a receipted artifact is reused; an artifact found by appProperties without a receipt is
 *            reported EXPORT_UNANCHORED and not used); N3 export of each kind without a receipt (Doc: PDF and DOCX,
 *            Sheet: XLSX) through the Drive v3 export endpoint, hashed in memory, written into the Processed root
 *            and receipted (agent_native_export_record); N4 metadata again; N5 every artifact re-read and hashed;
 *            N6 agent_native_source_register.
 *            Each run has a time budget of 4.5 minutes. A file is not started when its estimated time (from its size)
 *            exceeds what is left: the request is reported PARTIAL and one follow-up trigger is made. Before ending,
 *            a run that finished its requests asks K3 again for requests that arrived meanwhile.
 *   formats  (WP-03 E) beside its requests K3 hands each run its work: the verified agent sources still to be read.
 *            K4 reads each from its custody copy: a CSV or TXT goes to K3 as bytes (K3 checks their SHA-256 and stores
 *            the masked text), a ZIP or an e-mail is expanded into derived sources within the FU-25 (1) bounds, a
 *            spreadsheet is converted by Drive to CSV, a Word file is inspected for a macro project; see inWork_. The
 *            text of a ledger report as PDF is written down by the fixed reader in reader.js (inReadPdf_).
 *   accepted (Owner order of 2026-12-25) K3 answers each listed file with its state. HELD: the CPA has not accepted it, so it
 *            is not copied and not read. An accepted file is copied under the standard name K3 gives it. The Inbox may lie in
 *            the client's own Drive and be shared with this account; the folder 99-From-CPA in it is not listed.
 *   desk     (WP-12) a run that finished its requests goes on with the folders, log lines and reports K3 has open (dkStep_
 *            in desk.js, when that file is in the project).
 *   scope    INSTALLATION_UNASSIGNED: the files directly in a common parent of the company's Inbox root that are not
 *            themselves roots are reported UNASSIGNED (SRC-009); none is registered.
 *
 * K4 decides nothing about a file: K3 does (type, size, chain, checksums, duplicates). The pre-checks here (size over
 * 20 MiB, a type K3 does not accept) only avoid copying such a file; K3 records the rejection. K4 never deletes, trashes
 * or moves a file and never changes a file in the Inbox root.
 *
 * Setup (docs/runbook/TFAI_K4_Intake_Setup.md): the backup module's Script Properties TFAI_K2_URL and TFAI_AGENT_CODE,
 * and TFAI_IN_RELEASE_DIGEST (the SHA-256 of this file as released, the receipts' release binding); deploy the project
 * as a web app (execute as me, anyone may call: the HMAC is the check), copy the deployment's web-app URL (.../exec)
 * into TFAI_IN_WEBAPP_URL, then run tfaiIntakeSetup once, which registers that URL with K3. Synthetic data only in
 * tests.
 */

var TFAI_IN = {
  VERSION: 'k4-intake-1',
  RUN: 'tfaiIntakeRun',
  SHARED: 'SHARED_WITH_ME',   // the chain of a folder that lies in another person's Drive (the Inbox of a client)
  FROM_CPA: '99-From-CPA',    // the folder in a client's Inbox for the reports of the CPA (desk.js); its files are not intake
  BUDGET_MS: 270000,          // of the 6-minute execution limit (Annex B §2)
  AFTER_MS: 60000,            // the one-off trigger of a wake-up or a follow-up
  MAX_FOLLOW: 20,             // follow-ups in a row without a finished run
  WAKE_SKEW_S: 300,
  NONCE_KEEP_S: 900,
  NONCE_MAX: 150,             // a Script Property value holds 9 kB
  FILE_MS: 4000,              // per file, plus the reading time of its size
  MS_PER_MIB: 2300,           // about 1.9 s per MiB per stream, +20 %
  NATIVE_MS: 30000,
  MAX_SIZE: 20971520,         // 20 MiB (FU-2; K3 E-FMT-SIZE)
  EXPORT_LIMIT: 10485760,     // Drive export limit, 10 MB (FU-25 (3) N3) [TO VERIFY in V-18]
  ITEMS: 100,                 // listing items per progress call
  TOP: 'TaxFinanceAI',        // the one folder of My Drive that a company set-up looks into (OD-080)
  COMPANIES: 200,             // folders of companies read per set-up
  FOLDER_DEPTH: 6,            // levels of folders below the Inbox root (FU-2, OD-079)
  FOLDERS: 200,               // folders read per request; one not read is shown as a failed item, never passed over
  ROUNDS: 6,                  // end-of-run rechecks (a nested container is read in a later round)
  FOLDER: 'application/vnd.google-apps.folder',
  NATIVE_PREFIX: 'application/vnd.google-apps.',
  // the types K3 accepts (tfai_intake_media_ok), mirrored to avoid copying another type; K3 decides
  MEDIA: ['application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'application/x-ofx', 'text/html', 'message/rfc822',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
    'application/vnd.ms-word.document.macroEnabled.12', 'application/zip', 'application/x-zip-compressed'],
  KINDS: {
    'application/vnd.google-apps.document': [
      { kind: 'PDF', mime: 'application/pdf', ext: 'pdf' },
      { kind: 'DOCX', mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', ext: 'docx' }],
    'application/vnd.google-apps.spreadsheet': [
      { kind: 'XLSX', mime: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', ext: 'xlsx' }],
  },
  // the type of a ZIP member or an e-mail attachment, by its name: only types K3 accepts (WP-03 E)
  EXT: { pdf: 'application/pdf', jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', csv: 'text/csv',
         ofx: 'application/x-ofx', qbo: 'application/x-ofx', qfx: 'application/x-ofx',
         txt: 'text/plain', htm: 'text/html', html: 'text/html', eml: 'message/rfc822',
         xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', xls: 'application/vnd.ms-excel',
         docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', doc: 'application/msword',
         docm: 'application/vnd.ms-word.document.macroEnabled.12', zip: 'application/zip' },
  SHEET: 'application/vnd.google-apps.spreadsheet',
  ZIP_MEMBERS: 500,           // FSD 1.0 FU-25 (1): a ZIP holds at most 500 members and 50 MiB (K3 checks again)
  ZIP_BYTES: 52428800,
  ZIP_DEPTH: 2,               // members at most two archives deep (K3 tfai_agent_derived_register)
  EML_PARTS: 100,             // an e-mail: at most 100 parts nested at most 5 deep
  EML_DEPTH: 5,
  TEXT_PARSER: 'TEXT@1',
  ZIP_METHOD: 'ZIP@2',        // R1A2-REV-004/005: K4's own bounded reader
  EML_METHOD: 'MIME@1',
  CONVERT_METHOD: 'DRIVE@1',
  EXPORT_URL: 'https://www.googleapis.com/drive/v3/files/',
  META: 'id,name,mimeType,size,headRevisionId,md5Checksum,trashed,parents,driveId',
  NATIVE_META: 'id,name,mimeType,version,modifiedTime,trashed,parents,driveId',
  LIST: 'nextPageToken,files(id,name,mimeType,size,headRevisionId,version,sha256Checksum)',
  WEBAPP_RE: /^https:\/\/script\.google\.com\/(a\/[A-Za-z0-9.-]{1,100}\/)?macros\/s\/[A-Za-z0-9_-]{10,200}\/exec$/,
  ID_RE: /^[A-Za-z0-9_-]{1,200}$/,
  REV_RE: /^[A-Za-z0-9_:.-]{1,200}$/,
};

// ------------------------------------------------------------------------------------------ entry points
/** Run once from the editor after deploying the web app: proves the code with K3 and registers the web-app URL. */
function tfaiIntakeSetup() {
  var ctx = inContext_('SETUP');
  // Run from the editor, ScriptApp.getService().getUrl() answers the editor's test URL (.../dev), not the deployment's
  // (.../exec) (QA run 20261218T214016Z, D-16). The Owner therefore copies the web-app URL from the deployment
  // dialog into the Script Property TFAI_IN_WEBAPP_URL; the service URL is used only when it is itself an /exec URL.
  var given = ctx.props.getProperty('TFAI_IN_WEBAPP_URL');
  var svc = null;
  try {
    svc = ScriptApp.getService().getUrl();
  } catch (e) {
    svc = null;
  }
  if (given && !TFAI_IN.WEBAPP_RE.test(String(given).trim())) {
    throw err_('E-K4-SETUP', 'TFAI_IN_WEBAPP_URL is not a web-app URL ending in /exec');
  }
  var url = given ? String(given).trim() : (svc && TFAI_IN.WEBAPP_RE.test(String(svc)) ? String(svc) : null);
  var body = {};
  if (url) body.webapp_url = url;
  var res = inCall_(ctx, 'agent_roots', body, '-');
  var webApp = url ? 'DEPLOYED' : (svc ? 'NEEDS_TFAI_IN_WEBAPP_URL' : 'NOT_DEPLOYED');  // svc: the editor's test URL
  var out = { outcome: 'SETUP', agent_id: ctx.cred.agentId, webapp_url_registered: res.webapp_url_registered === true,
              web_app: webApp, companies: res.companies.length, version: TFAI_IN.VERSION };
  inRecord_(ctx.props, out);
  return out;
}

/** The wake-up from K2 (FU-2 step 1). Answers {ok} only: no detail for a caller that is not K3. */
function doPost(e) {
  var ok = false;
  try {
    ok = inWake_(e);
  } catch (x) {
    ok = false;
  }
  return ContentService.createTextOutput(JSON.stringify({ ok: ok })).setMimeType(ContentService.MimeType.JSON);
}

/** The one-off trigger of a wake-up or a follow-up. */
function tfaiIntakeRun() {
  return inRun_('TRIGGER');
}

/** Process now, from the editor (Annex B §2 step 3, when a wake-up did not arrive). */
function tfaiIntakeProcessNow() {
  return inRun_('PROCESS_NOW');
}

/** The last run, as recorded (for the Owner in the editor). */
function tfaiIntakeLastRun() {
  var last = PropertiesService.getScriptProperties().getProperty('TFAI_IN_LAST');
  return last ? JSON.parse(last) : null;
}

// ------------------------------------------------------------------------------------------ the wake-up
function inWake_(e) {
  var props = PropertiesService.getScriptProperties();
  var text = e && e.postData && typeof e.postData.contents === 'string' ? e.postData.contents : '';
  if (!text || text.length > 1000) return false;
  var b;
  try {
    b = JSON.parse(text);
  } catch (x) {
    return false;
  }
  if (!b || typeof b !== 'object' || Array.isArray(b) || Object.keys(b).sort().join(',') !== 'agent_id,nonce,sig,ts') {
    return false;
  }
  var cred = parseCode_(props.getProperty('TFAI_AGENT_CODE'));
  if (b.agent_id !== cred.agentId || typeof b.ts !== 'string' || !/^[0-9]{1,12}$/.test(b.ts)
      || typeof b.nonce !== 'string' || !/^[0-9a-f]{32}$/.test(b.nonce)
      || typeof b.sig !== 'string' || !/^[0-9a-f]{64}$/.test(b.sig)) {
    return false;
  }
  var now = Math.floor(Date.now() / 1000);
  if (Math.abs(now - Number(b.ts)) > TFAI_IN.WAKE_SKEW_S) return false;
  var want = hex_(Utilities.computeHmacSha256Signature(
    utf8_(['TFAI-WAKE-1', b.agent_id, b.ts, b.nonce].join('\n')), cred.key));
  if (!inSame_(want, b.sig)) return false;
  var lock = LockService.getUserLock();  // not the script lock, which a run holds for minutes
  if (!lock.tryLock(5000)) return false;
  try {
    var seen = {};
    var kept = JSON.parse(props.getProperty('TFAI_IN_NONCES') || '{}');
    Object.keys(kept).forEach(function (k) {
      if (now - kept[k] <= TFAI_IN.NONCE_KEEP_S) seen[k] = kept[k];
    });
    if (seen[b.nonce] || Object.keys(seen).length >= TFAI_IN.NONCE_MAX) return false;  // replayed, or a flood
    seen[b.nonce] = now;
    props.setProperty('TFAI_IN_NONCES', JSON.stringify(seen));
    props.setProperty('TFAI_IN_FOLLOWS', '0');
    var pending = ScriptApp.getProjectTriggers().some(function (t) { return t.getHandlerFunction() === TFAI_IN.RUN; });
    if (pending && props.getProperty('TFAI_IN_LATER')) {  // only a later run for a reminder waits: this wake-up goes first
      deleteTriggers_(TFAI_IN.RUN);
      pending = false;
    }
    props.deleteProperty('TFAI_IN_LATER');
    if (!pending) ScriptApp.newTrigger('tfaiIntakeRun').timeBased().after(TFAI_IN.AFTER_MS).create();  // literal: scope guard
  } finally {
    lock.releaseLock();
  }
  return true;
}

// constant-time comparison of two hex strings of the same length
function inSame_(a, b) {
  if (a.length !== b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// ------------------------------------------------------------------------------------------ the run
function inRun_(kind) {
  var props = PropertiesService.getScriptProperties();
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) {
    // the backup or another intake run holds the lock: one follow-up later, within the bound
    var busy = { outcome: 'BUSY', kind: kind, follow_up: inFollow_(props) };
    inRecord_(props, busy);
    return busy;
  }
  try {
    deleteTriggers_(TFAI_IN.RUN);  // a fired one-off trigger stays listed until deleted; this run does its work
    var ctx = inContext_(kind);
    var out = inCycle_(ctx);
    if (out.outcome !== 'PARTIAL' && typeof dkStep_ === 'function') {
      out.desk = dkStep_(ctx);  // the open folders, lines and reports (desk.js); a fault there is only recorded
      if (out.desk.outcome === 'LATER') out.outcome = 'PARTIAL';
    }
    out.kind = kind;
    if (out.outcome === 'PARTIAL') {
      out.follow_up = inFollow_(props);
    } else {
      props.setProperty('TFAI_IN_FOLLOWS', '0');
      if (out.desk && out.desk.later) inLater_(props, out.desk.later);
    }
    inRecord_(props, out);
    return out;
  } catch (e) {
    inRecord_(props, { outcome: 'FAILED', kind: kind, code: e.code || 'E-K4', error: String(e.message) });
    throw e;
  } finally {
    lock.releaseLock();
  }
}

// one follow-up trigger (the earlier one, fired or not, replaced); false when the bound is reached
function inFollow_(props) {
  var n = intProp_(props, 'TFAI_IN_FOLLOWS', 0, 0, 100000) + 1;
  props.setProperty('TFAI_IN_FOLLOWS', String(n));
  if (n > TFAI_IN.MAX_FOLLOW) return false;
  deleteTriggers_(TFAI_IN.RUN);
  ScriptApp.newTrigger('tfaiIntakeRun').timeBased().after(TFAI_IN.AFTER_MS).create();  // literal: scope guard
  return true;
}

// A reminder to a client waits a few minutes, so that one e-mail tells of several to-dos: one run at that time, unless a
// wake-up has made an earlier one meanwhile
function inLater_(props, seconds) {
  if (ScriptApp.getProjectTriggers().some(function (t) { return t.getHandlerFunction() === TFAI_IN.RUN; })) return;
  props.setProperty('TFAI_IN_LATER', '1');
  ScriptApp.newTrigger('tfaiIntakeRun').timeBased().after(seconds * 1000).create();  // literal: scope guard
}

function inCycle_(ctx) {
  var out = { outcome: 'IDLE', roots: [], requests: [], alerts: [] };
  var done = {};
  for (var round = 0; round < TFAI_IN.ROUNDS; round++) {
    var run = inCall_(ctx, 'agent_run_requests', {}, '-');
    var fresh = run.requests.filter(function (r) { return !done[r.request_id]; });
    var work = (run.work || []).filter(function (w) { return !ctx.worked[inWorkKey_(w)]; });
    var roots = inCall_(ctx, 'agent_roots', {}, '-');
    if (round === 0) roots = inRootRequests_(ctx, roots, out);
    if (!fresh.length && !work.length) break;
    for (var i = 0; i < fresh.length; i++) {
      done[fresh[i].request_id] = true;
      var res;
      try {
        res = inRequest_(ctx, roots, fresh[i]);
      } catch (e) {
        if (!inEnded_(e)) throw e;
        res = { request_id: fresh[i].request_id, scope: fresh[i].scope, state: 'CLOSED', codes: [e.code] };
      }
      out.requests.push(res);
      if (res.state === 'PARTIAL') {
        out.outcome = 'PARTIAL';
        return out;  // the follow-up run takes this request and the rest (agent_run_requests)
      }
    }
    // the formats of the sources registered so far (WP-03 E); a source registered in this round is read in the next
    if (work.length && inWork_(ctx, roots, work, out) === 'PARTIAL') {
      out.outcome = 'PARTIAL';
      return out;
    }
    out.outcome = 'DONE';
    if (inLeft_(ctx) < TFAI_IN.FILE_MS * 2) {
      // no time for the recheck: a request that arrived meanwhile has its own wake-up, or waits for Process now
      break;
    }
  }
  if (out.outcome === 'IDLE' && out.roots.length) out.outcome = 'DONE';
  return out;
}

// ------------------------------------------------------------------------------------------ root requests
// Each pending root request: the folder and the chains of every current root, read live now (R0 §2.2); K3 registers the
// root with the R0 rules or refuses the request. One at a time: a registered root changes the inventory the next one is
// checked against (E-ROOT-INVENTORY-STALE otherwise). Returns the roots as K3 holds them after the last one.
function inRootRequests_(ctx, roots, out) {
  var tried = {};
  for (var n = 0; n < 50; n++) {
    var next = null;
    roots.companies.forEach(function (co) {
      co.root_requests.forEach(function (q) {
        if (!next && !tried[q.request_id]) next = { co: co, q: q };
      });
    });
    if (!next) return roots;
    var q = next.q;
    tried[q.request_id] = true;
    var report;
    try {
      report = { company_id: next.co.company_id, request_id: q.request_id, folder: inFolder_(ctx, q.folder_id),
                 current_chains: inChains_(ctx, roots.inventory) };
    } catch (e) {
      out.alerts.push({ code: e.code || 'E-K4-DRIVE', root_request: q.request_id });  // the request waits
      continue;
    }
    var res = inCall_(ctx, 'agent_roots', { report: report }, '-');
    out.roots.push({ request_id: q.request_id, role: q.role, state: res.state, code: res.code || null });
    roots = inCall_(ctx, 'agent_roots', {}, '-');
  }
  return roots;
}

function inFolder_(ctx, folderId) {
  var x;
  try {
    x = Drive.Files.get(folderId, { fields: 'id,mimeType,trashed,parents,driveId' });
  } catch (e) {
    return { status: 'UNREADABLE' };
  }
  var parents = x.parents || [];
  return { mime_type: String(x.mimeType || ''), trashed: x.trashed ? 'true' : 'false',
           shared_drive: x.driveId ? 'true' : 'false', parent_count: String(parents.length),
           chain: parents.length === 1 ? inChain_(ctx, parents[0]) : parents.length ? parents.slice() : [TFAI_IN.SHARED] };
}

function inChains_(ctx, inventory) {
  var out = {};
  inventory.forEach(function (id) {
    var x = Drive.Files.get(id, { fields: 'id,parents' });
    var parents = x.parents || [];
    if (!parents.length) {  // the Inbox a client shares: Drive names no folder above it
      out[id] = [TFAI_IN.SHARED];
      return;
    }
    if (parents.length !== 1) throw err_('E-VERIFY-CHAIN', 'a current root has ' + parents.length + ' parents');
    out[id] = inChain_(ctx, parents[0]);
  });
  return out;
}

// the complete chain from a parent to the top of My Drive (R0 Chains.of), each folder read once per run
function inChain_(ctx, parentId) {
  var chain = [];
  var cur = parentId;
  while (cur) {
    if (chain.length >= 100 || chain.indexOf(cur) >= 0) throw err_('E-VERIFY-CHAIN', 'no top of My Drive');
    chain.push(cur);
    if (!(cur in ctx.parents)) {
      var p = Drive.Files.get(cur, { fields: 'id,parents' }).parents || [];
      ctx.parents[cur] = p.length === 1 ? p[0] : (p.length ? '<several>' : null);
    }
    if (ctx.parents[cur] === '<several>') throw err_('E-VERIFY-CHAIN', 'a folder with several parents');
    cur = ctx.parents[cur];
  }
  return chain;
}

// ------------------------------------------------------------------------------------------ one request
// ------------------------------------------------------------------------------------------ the set-up of a company (OD-080)
// Reports the folders in TaxFinanceAI, does the one step K3 answers with (make the named folders, or register the two
// folders as any other root request), and reports again until K3 ends it. It names no company itself and changes nothing
// that exists: a folder is only ever added, and only when K3 orders it for this request.
function inSetup_(ctx, roots, req, res) {
  var made = [];
  for (var n = 0; n < 5; n++) {
    var top = inList_('root', null).filter(function (x) { return x.mimeType === TFAI_IN.FOLDER && x.name === TFAI_IN.TOP; });
    var found = top.length === 1 ? inSetupFound_(ctx, top[0].id, made) : [];
    if (!found) {
      res.state = inProgress_(ctx, req, [], 'PARTIAL').request.state;
      return res;
    }
    var a = inCall_(ctx, 'agent_setup', { company_id: req.company_id, request_id: req.request_id, tops: top.length,
                                          found: found }, req.company_id);
    if (a.next === 'CREATE') {
      inSetupMake_(top[0].id, a, made);
    } else if (a.next === 'REGISTER') {
      var after = inRootRequests_(ctx, inCall_(ctx, 'agent_roots', {}, '-'), { roots: [], alerts: res.codes });
      ['companies', 'inventory', 'common_parents'].forEach(function (k) { roots[k] = after[k]; });  // for the requests after this one
    } else {
      break;
    }
  }
  res.state = inProgress_(ctx, req, [], 'DONE').request.state;
  return res;
}

// 'INBOX' or 'PROCESSED' for a folder of that name, with or without a number in front ('20-Inbox'); else null
function inRole_(name) {
  var m = /^(?:[0-9]+[^A-Za-z0-9]*)?(inbox|processed)$/i.exec(String(name || '').trim());
  return m ? m[1].toUpperCase() : null;
}

// The folders directly in TaxFinanceAI, each with the Inbox and Processed folders in it. A folder made in this run is added
// when Drive does not list it yet. null: no time left.
function inSetupFound_(ctx, topId, made) {
  var folders = function (parentId) {
    var got = inList_(parentId, null).filter(function (x) { return x.mimeType === TFAI_IN.FOLDER; });
    made.forEach(function (m) {
      if (m.parent === parentId && !got.some(function (x) { return x.id === m.id; })) got.push(m);
    });
    return got;
  };
  var out = [];
  var all = folders(topId);
  if (all.length > TFAI_IN.COMPANIES) throw err_('E-SETUP-FOLDERS', 'more than ' + TFAI_IN.COMPANIES + ' folders in ' + TFAI_IN.TOP);
  for (var i = 0; i < all.length; i++) {
    if (inLeft_(ctx) < TFAI_IN.FILE_MS) return null;
    var roles = [];
    folders(all[i].id).forEach(function (x) {
      var role = inRole_(x.name);
      if (role) roles.push({ role: role, folder_id: x.id, name: String(x.name).slice(0, 1000) });
    });
    out.push({ folder_id: all[i].id, name: String(all[i].name || '').slice(0, 1000), roles: roles });
  }
  return out;
}

// The folders K3 ordered: the company's own (when none was found), the Inbox and Processed folders, and in a new Inbox one
// folder per year and kind of document. A folder of a kind that already exists is not made twice: a new Inbox is empty.
function inSetupMake_(topId, a, made) {
  var make = function (name, parent) {
    var x = Drive.Files.create({ name: name, mimeType: TFAI_IN.FOLDER, parents: [parent] }, null, { fields: 'id,name' });
    var m = { id: x.id, name: name, parent: parent, mimeType: TFAI_IN.FOLDER };
    made.push(m);
    return m.id;
  };
  var home = a.home.folder_id || make(String(a.home.name), topId);
  a.create.forEach(function (c) {
    var id = make(String(c.name), home);
    if (c.role !== 'INBOX') return;
    a.years.forEach(function (y) {
      var year = make(String(y), id);
      a.kinds.forEach(function (k) { make(String(k), year); });
    });
  });
}

// Every file below the Inbox root and the path of its folder ('2026/banking'; '' directly in the Inbox), level by level.
// A shortcut to a folder is not followed (it is not a folder). A folder below the last level, or beyond the number read
// per request, is returned as a failed item. Folder 26 (timesheets and payroll) is read as every other one (WP-14).
// The paths of the folders read, also the empty ones, are returned too: the Inbox page shows every folder of the Drive.
// null: no time left, the next run starts the listing again.
function inWalk_(ctx, roots, top) {
  var out = { files: [], unread: [] };
  var queue = [{ id: top, path: '', depth: 0 }];
  for (var n = 0; n < queue.length; n++) {
    if (inLeft_(ctx) < TFAI_IN.FILE_MS) return null;
    var at = queue[n];
    inList_(at.id, null).forEach(function (x) {
      if (x.mimeType !== TFAI_IN.FOLDER) {
        x.folder = at.path;
        out.files.push(x);
        return;
      }
      if (roots.inventory.indexOf(x.id) >= 0) return;  // a registered folder has its own listing
      if (at.depth === 0 && x.name === TFAI_IN.FROM_CPA) return;
      var name = String(x.name || '').replace(/\//g, '_');
      var deep = at.depth >= TFAI_IN.FOLDER_DEPTH;
      if (!deep && queue.length <= TFAI_IN.FOLDERS) {
        queue.push({ id: x.id, path: at.path ? at.path + '/' + name : name, depth: at.depth + 1 });
        return;
      }
      var it = { file_id: x.id, revision: 'folder', kind: 'FILE', name: name, step: 'LISTED', state: 'FAILED',
                 error_code: deep ? 'E-INTAKE-FOLDER-DEPTH' : 'E-INTAKE-FOLDER-COUNT' };
      if (at.path) it.folder = at.path;
      out.unread.push(it);
    });
  }
  out.folders = queue.slice(1).map(function (q) { return q.path; });
  return out;
}

function inRequest_(ctx, roots, req) {
  var res = { request_id: req.request_id, scope: req.scope, listed: 0, registered: 0, already: 0, rejected: 0,
              retry: 0, failed: 0, skipped: 0, reports: 0, codes: [], state: null };
  var co = null;
  roots.companies.forEach(function (c) { if (c.company_id === req.company_id) co = c; });
  if (req.scope === 'SETUP') return inSetup_(ctx, roots, req, res);
  if (!co || !co.roots.INBOX || !co.roots.PROCESSED) {
    res.codes.push('E-ROOT-MISSING');  // shown in the status view: roots are named in the AI chat (drive_root_request)
    res.state = inProgress_(ctx, req, [], 'DONE').request.state;
    return res;
  }
  var job = { req: req, cid: req.company_id, inbox: co.roots.INBOX.folder_id, processed: co.roots.PROCESSED.folder_id,
              versions: { INBOX: co.roots.INBOX.version, PROCESSED: co.roots.PROCESSED.version } };
  if (req.scope === 'INSTALLATION_UNASSIGNED') {
    inUnassigned_(ctx, roots, job, res);
    res.state = inProgress_(ctx, req, [], 'DONE').request.state;
    return res;
  }
  if (req.scope === 'INBOX' && typeof mbStep_ === 'function') {  // the invoices that came by e-mail first (desk.js): they are listed below
    var mail = mbStep_(ctx, job);
    res.mail = mail.files;
    res.codes = res.codes.concat(mail.codes);
    if (mail.more) {
      res.state = inProgress_(ctx, req, [], 'PARTIAL').request.state;
      return res;
    }
  }
  // INBOX, and YEARLY:<year> (its window is R1b, WP-04): every file below the Inbox root, with its folder
  var tree = inWalk_(ctx, roots, job.inbox);
  if (!tree) {
    res.state = inProgress_(ctx, req, [], 'PARTIAL').request.state;
    return res;
  }
  for (var u = 0; u < tree.unread.length; u += TFAI_IN.ITEMS) {
    inProgress_(ctx, req, tree.unread.slice(u, u + TFAI_IN.ITEMS), 'RUNNING');
  }
  tree.unread.forEach(function (x) {
    res.failed += 1;
    if (res.codes.indexOf(x.error_code) < 0) res.codes.push(x.error_code);
  });
  var items = [];
  tree.files.forEach(function (f) {
    var native = String(f.mimeType || '').indexOf(TFAI_IN.NATIVE_PREFIX) === 0;
    var rev = native ? 'version:' + String(f.version || '') : String(f.headRevisionId || '');
    if (!TFAI_IN.ID_RE.test(f.id) || !TFAI_IN.REV_RE.test(rev) || rev === 'version:') {
      res.codes.push('E-VERIFY-METADATA');
      return;
    }
    f.native = native;
    f.revision = rev;
    items.push(f);
  });
  res.listed = items.length;
  var todo = [];
  for (var i = 0; i < items.length; i += TFAI_IN.ITEMS) {
    var batch = items.slice(i, i + TFAI_IN.ITEMS);
    var p = inProgress_(ctx, req, batch.map(function (f) {
      var it = { file_id: f.id, revision: f.revision, kind: f.native ? 'NATIVE' : 'FILE', name: String(f.name || ''),
                 step: 'LISTED', state: 'PENDING' };
      if (f.folder) it.folder = f.folder;
      if (f.sha256Checksum) it.sha256 = String(f.sha256Checksum);  // K3 knows by it a pay slip of its own that is put in again
      return it;
    }), 'RUNNING');
    var states = {};
    p.items.forEach(function (it) { states[it.file_id + '\n' + it.revision] = it; });
    batch.forEach(function (f) {
      var it = states[f.id + '\n' + f.revision] || {};
      if (it.folder !== undefined && it.folder !== null) f.folder = String(it.folder);  // the year and the kind a person corrected
      f.copy_name = it.copy_name ? String(it.copy_name) : null;  // the standard name K3 gives the copy
      // registered at this revision, or HELD: the CPA has not accepted the file, so it is neither copied nor read
      if (it.state === 'PENDING' || it.state === 'FAILED') todo.push(f); else res.skipped += 1;
    });
  }
  for (var k = 0; k < todo.length; k++) {
    if (inLeft_(ctx) < inEstimate_(todo[k])) {
      res.state = inProgress_(ctx, req, [], 'PARTIAL').request.state;
      return res;
    }
    var stop = inOne_(ctx, job, todo[k], res);
    if (stop) {
      res.state = stop;
      return res;
    }
  }
  res.state = inProgress_(ctx, req, [], 'DONE', tree.folders).request.state;
  return res;
}

function inEstimate_(f) {
  if (f.native) return TFAI_IN.NATIVE_MS;
  return TFAI_IN.FILE_MS + 2 * Math.ceil(Number(f.size || 0) / 1048576) * TFAI_IN.MS_PER_MIB;
}

// One file. Returns null, or the request's end when K3 closed it (a root replaced during the run: FU-2).
function inOne_(ctx, job, f, res) {
  var step = { name: 'LISTED' };
  try {
    var r = f.native ? inNative_(ctx, job, f, step, res) : inFile_(ctx, job, f, step, res);
    var o = String(r.outcome || '');
    if (o === 'REGISTERED') res.registered += 1;
    else if (o.indexOf('ALREADY_') === 0) res.already += 1;
    else if (o === 'REJECTED' || o === 'DUPLICATE') res.rejected += 1;
    else if (o === 'RETRY') res.retry += 1;
    if (r.reason) res.codes.push(r.reason);
    return null;
  } catch (e) {
    var code = /^E-[A-Z0-9-]{1,60}$/.test(String(e.code || '')) ? e.code : 'E-K4-DRIVE';
    if (code === 'E-K4-K2-RESPONSE' || code === 'E-K4-SETUP') throw e;  // K2 or K3 unavailable: the run fails
    res.failed += 1;
    res.codes.push(code);
    if (inEnded_(e)) return code === 'E-ROOT-NOT-CURRENT' ? 'FAILED' : 'CLOSED';  // K3 ended the request
    try {
      inProgress_(ctx, job.req, [{ file_id: f.id, revision: f.revision, kind: f.native ? 'NATIVE' : 'FILE',
                                   step: step.name, state: 'FAILED', error_code: code }], null);
    } catch (x) {
      if (inEnded_(x)) return 'CLOSED';
      throw x;
    }
    return null;
  }
}

// K3 ended the request: cancelled by the Owner, closed, or failed because a root was replaced during the run (FU-2)
function inEnded_(e) {
  return ['E-ROOT-NOT-CURRENT', 'E-INTAKE-CLOSED', 'E-INTAKE-REQUEST'].indexOf(String(e && e.code)) >= 0;
}

// ------------------------------------------------------------------------------------------ H-2 steps 1-5
function inFile_(ctx, job, f, step, res) {
  var m1At = inNow_();
  var m1 = inMeta_(ctx, f.id);
  if (!m1) return inReject_(ctx, job, f, { head_revision: f.revision, name: String(f.name || '') }, 'E-VERIFY-UNREADABLE');
  if (Number(m1.size) > TFAI_IN.MAX_SIZE) return inReject_(ctx, job, f, m1, 'E-FMT-SIZE');
  if (TFAI_IN.MEDIA.indexOf(m1.mime_type) < 0) return inReject_(ctx, job, f, m1, 'E-VERIFY-TYPE');
  var copyId = inCopyOf_(ctx, job, f, m1, inYearOf_(f.folder), res);
  step.name = 'COPIED';
  inProgress_(ctx, job.req, [{ file_id: f.id, revision: f.revision, kind: 'FILE', step: 'COPIED', state: 'PENDING' }],
              null);
  var c1 = inMeta_(ctx, copyId);
  if (!c1) throw err_('E-VERIFY-UNREADABLE', 'the copy');
  step.name = 'READ';
  var a = inRead_(f.id);
  var b = inRead_(copyId);
  var m2 = inMeta_(ctx, f.id);
  var c2 = inMeta_(ctx, copyId);
  if (!m2 || !c2) throw err_('E-VERIFY-UNREADABLE', 'at M2');
  var body = { company_id: job.cid, request_id: job.req.request_id, receipt_id: Utilities.getUuid(), name: m1.name,
               verifier_version: TFAI_IN.VERSION, release_digest: ctx.digest, m1_at: m1At, m2_at: inNow_(),
               root_versions: job.versions,
               inbox: { file_id: f.id, m1: m1, m2: m2, bytes_read: String(a.length), sha256: a.sha256, md5: a.md5 },
               copy: { file_id: copyId, m1: c1, m2: c2, bytes_read: String(b.length), sha256: b.sha256, md5: b.md5 } };
  return inCall_(ctx, 'agent_source_register', body, job.cid);
}

function inReject_(ctx, job, f, m1, reason) {
  return inCall_(ctx, 'agent_source_register', {
    company_id: job.cid, request_id: job.req.request_id, receipt_id: Utilities.getUuid(), name: String(m1.name || ''),
    verifier_version: TFAI_IN.VERSION, release_digest: ctx.digest, root_versions: job.versions,
    inbox: { file_id: f.id, m1: m1 }, reject_reason: reason }, job.cid);
}

// ------------------------------------------------------------------------------------------ 30-Processed/YYYY (OD-114)
// A copy lies in the folder of the Processed folder that has the name of the year folder its document lies in below the
// Inbox ('2026/25-Banking' -> '2026', the first such name, as K3 reads it). A document below no year folder is copied
// directly into the Processed folder: its content is not read yet, and a year is not guessed. A copy made before is
// looked for directly in the Processed folder and in the year folder, used where it lies, and never moved.
function inYearOf_(path) {
  var parts = String(path || '').split('/');
  for (var i = 0; i < parts.length; i++) {
    if (/^(19|20)[0-9]{2}$/.test(parts[i].trim())) return parts[i].trim();
  }
  return null;
}

// the year folders directly in the Processed folder, oldest first, read once per run
function inYears_(ctx, job) {
  var all = ctx.years || (ctx.years = {});
  if (!all[job.processed]) {
    all[job.processed] = inList_(job.processed, null, true).filter(function (x) { return /^(19|20)[0-9]{2}$/.test(x.name); });
  }
  return all[job.processed];
}

// the files of these appProperties: those directly in the Processed folder first, then those in the year's folder (the
// oldest folder first, when the Owner made a second one of that name), each list oldest first
function inFound_(ctx, job, year, props) {
  var out = inList_(job.processed, props);
  inYears_(ctx, job).forEach(function (y) { if (y.name === year) out = out.concat(inList_(y.id, props)); });
  return out;
}

// the folder a new copy of this year goes into, made when there is none
function inYearFolder_(ctx, job, year) {
  if (!year) return job.processed;
  var years = inYears_(ctx, job);
  for (var i = 0; i < years.length; i++) if (years[i].name === year) return years[i].id;
  var made = Drive.Files.create({ name: year, mimeType: TFAI_IN.FOLDER, parents: [job.processed] }, null, { fields: 'id' });
  years.push({ id: made.id, name: year });
  return made.id;
}

// the year of a work item: that of the folder its custody copy lies in, so that what is made from a copy lies beside it
function inWorkYear_(ctx, job, it) {
  if (it.year === undefined) {
    var m = inMeta_(ctx, it.copy_file_id);
    if (!m) throw err_('E-VERIFY-UNREADABLE', 'the custody copy');
    it.year = null;
    inYears_(ctx, job).forEach(function (y) { if (y.id === m.chain[0]) it.year = y.name; });
  }
  return it.year;
}

// Step 2: the copy made for (file, revision), found by appProperties; else a server-side copy with them.
function inCopyOf_(ctx, job, f, m1, year, res) {
  var fileId = f.id;
  var found = inFound_(ctx, job, year, [['tfai_src', fileId], ['tfai_rev', m1.head_revision]]);
  if (found.length > 1) {
    inCall_(ctx, 'agent_report_exception', { company_id: job.cid, request_id: job.req.request_id,
      code: 'COPY_DUPLICATES', file_id: fileId, name: m1.name,
      detail: { used: found[0].id, others: found.slice(1).map(function (x) { return x.id; }) } }, job.cid);
    res.reports += 1;
  }
  if (found.length) return found[0].id;  // the oldest of its folder (listed by createdTime)
  var made = Drive.Files.copy({ name: f.copy_name || m1.name, parents: [inYearFolder_(ctx, job, year)],
                                appProperties: { tfai_src: fileId, tfai_rev: m1.head_revision } },
                              fileId, { fields: 'id' });
  return made.id;
}

// M1 / M2 of a file: Drive's metadata and its complete parent chain; null when the file cannot be read. Drive has no type of its
// own for the statement files of the banks (OFX, QBO, QFX), so these are known by their name
function inMeta_(ctx, id) {
  var x;
  try {
    x = Drive.Files.get(id, { fields: TFAI_IN.META });
  } catch (e) {
    return null;
  }
  var parents = x.parents || [];
  var m = { name: String(x.name || ''), head_revision: String(x.headRevisionId || ''), size: String(x.size || '0'),
            mime_type: inMimeOf_(x.name) === 'application/x-ofx' ? 'application/x-ofx' : String(x.mimeType || ''), trashed: x.trashed ? 'true' : 'false',
            parent_count: String(parents.length), shared_drive: x.driveId ? 'true' : 'false',
            chain: parents.length === 1 ? inChain_(ctx, parents[0]) : parents.slice() };
  if (x.md5Checksum) m.md5 = String(x.md5Checksum).toLowerCase();
  return m;
}

// the bytes of a file, hashed here (FSD Q3: full own hashing of both streams)
function inRead_(id) {
  var bytes = DriveApp.getFileById(id).getBlob().getBytes();
  return { length: bytes.length, sha256: hex_(sha256_(bytes)), md5: hex_(inMd5_(bytes)) };
}

// ------------------------------------------------------------------------------------------ native N1-N6
function inNative_(ctx, job, f, step, res) {
  var n1At = inNow_();
  var n = inNativeMeta_(ctx, f.id);
  var kinds = n ? TFAI_IN.KINDS[n.mime_type] : null;
  if (!n || !kinds) {
    // unreadable, or a Google type without an export path (a Form, a Slides deck, a shortcut): K3 records the
    // rejection (E-VERIFY-TYPE for a type, else the reason given)
    var shown = n || { file_id: f.id, version: Number(f.revision.slice(8)), mime_type: String(f.mimeType || ''),
                       name: String(f.name || '') };
    return inCall_(ctx, 'agent_native_source_register', {
      company_id: job.cid, request_id: job.req.request_id, receipt_id: Utilities.getUuid(),
      verifier_version: TFAI_IN.VERSION, release_digest: ctx.digest, root_versions: job.versions, native: shown,
      artifacts: [], reject_reason: n ? 'E-VERIFY-TYPE' : 'E-VERIFY-UNREADABLE' }, job.cid);
  }
  var base = { company_id: job.cid, request_id: job.req.request_id, file_id: n.file_id, version: n.version, native: n };
  // N2: the receipted artifacts; an artifact found by appProperties without a receipt is not used
  var got = {};
  inCall_(ctx, 'agent_native_export_record', base, job.cid).receipts.forEach(function (r) { got[r.kind] = r; });
  var anchored = Object.keys(got).map(function (k) { return got[k].artifact_file_id; });
  var year = inYearOf_(f.folder);
  inFound_(ctx, job, year, [['tfai_src', n.file_id], ['tfai_ver', String(n.version)]]).forEach(function (x) {
    if (anchored.indexOf(x.id) >= 0) return;
    inCall_(ctx, 'agent_report_exception', { company_id: job.cid, request_id: job.req.request_id,
      code: 'EXPORT_UNANCHORED', file_id: x.id, name: String(x.name || ''),
      detail: { source_file_id: n.file_id, version: n.version } }, job.cid);
    res.reports += 1;
  });
  // N3: export each kind without a receipt, hashed in memory, written into the Processed root, receipted
  step.name = 'COPIED';
  kinds.forEach(function (k) {
    if (got[k.kind]) return;
    var bytes = inExport_(n.file_id, k.mime);
    if (bytes.length > TFAI_IN.EXPORT_LIMIT || bytes.length < 1) throw err_('E-EXPORT-LIMIT', k.kind);
    var name = (f.copy_name || n.name) + '.' + k.ext;
    var made = Drive.Files.create({ name: name, parents: [inYearFolder_(ctx, job, year)], mimeType: k.mime,
                                    appProperties: { tfai_src: n.file_id, tfai_ver: String(n.version),
                                                     tfai_kind: k.kind } },
                                  Utilities.newBlob(bytes, k.mime, name), { fields: 'id' });
    var meta = inMeta_(ctx, made.id);
    if (!meta) throw err_('E-VERIFY-UNREADABLE', 'the new artifact');
    var art = { file_id: made.id, size: bytes.length, sha256: hex_(sha256_(bytes)), md5: hex_(inMd5_(bytes)),
                chain: meta.chain };
    inCall_(ctx, 'agent_native_export_record', { company_id: job.cid, request_id: job.req.request_id,
      file_id: n.file_id, version: n.version, kind: k.kind, native: n, artifact: art }, job.cid);
    got[k.kind] = { kind: k.kind, artifact_file_id: made.id };
  });
  // N4: the native file again
  var n4 = inNativeMeta_(ctx, f.id);
  if (!n4) throw err_('E-VERIFY-UNREADABLE', 'at N4');
  var n4At = inNow_();
  // N5: every artifact re-read and hashed; Drive's own MD5 beside it
  step.name = 'READ';
  var arts = kinds.map(function (k) {
    var id = got[k.kind].artifact_file_id;
    var meta = inMeta_(ctx, id);
    if (!meta) throw err_('E-EXPORT-UNANCHORED', k.kind + ' artifact unreadable');
    var r = inRead_(id);
    return { kind: k.kind, file_id: id, revision: meta.head_revision, size: r.length, sha256: r.sha256, md5: r.md5,
             drive_md5: meta.md5 || '', chain: meta.chain };
  });
  // N6
  var native = JSON.parse(JSON.stringify(n));
  native.m4 = { version: n4.version, modified_time: n4.modified_time };
  return inCall_(ctx, 'agent_native_source_register', {
    company_id: job.cid, request_id: job.req.request_id, receipt_id: Utilities.getUuid(),
    verifier_version: TFAI_IN.VERSION, release_digest: ctx.digest, n1_at: n1At, n4_at: n4At,
    root_versions: job.versions, native: native, artifacts: arts }, job.cid);
}

function inNativeMeta_(ctx, id) {
  var x;
  try {
    x = Drive.Files.get(id, { fields: TFAI_IN.NATIVE_META });
  } catch (e) {
    return null;
  }
  var parents = x.parents || [];
  var v = Number(x.version);
  if (!(v >= 1) || Math.floor(v) !== v) return null;
  return { file_id: String(x.id), version: v, modified_time: String(x.modifiedTime || ''),
           mime_type: String(x.mimeType || ''), name: String(x.name || ''), trashed: x.trashed ? 'true' : 'false',
           parent_count: String(parents.length), shared_drive: x.driveId ? 'true' : 'false',
           chain: parents.length === 1 ? inChain_(ctx, parents[0]) : parents.slice() };
}

// N3: Drive's export of a Google Doc or Sheet (Drive API v3 files.export, 10 MB limit), with this script's own token
function inExport_(fileId, mime) {
  var resp = UrlFetchApp.fetch(TFAI_IN.EXPORT_URL + encodeURIComponent(fileId) + '/export?mimeType='
    + encodeURIComponent(mime), {
    method: 'get', headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() },
    muteHttpExceptions: true, followRedirects: false,
  });
  var status = resp.getResponseCode();
  if (status === 403 && /exportSizeLimitExceeded/.test(String(resp.getContentText()))) {
    throw err_('E-EXPORT-LIMIT', 'Drive refused the export size');
  }
  if (status !== 200) throw err_('E-K4-EXPORT', 'export answered HTTP ' + status);
  return resp.getContent();
}

// ------------------------------------------------------------------------------------------ formats (WP-03 E)
// The work K3 hands a run beside its requests (agent_run_requests "work"; FSD 1.0 FU-25 (1), INT-017): for each verified
// agent source still to be read, from its custody copy in the Processed root:
//   PARSE        a CSV or TXT up to 5 MiB: its bytes to K3 (agent_parse_source), which computes their SHA-256 against
//                the custody copy's and stores the masked text; FULL_PARSE: the same for a pending parse request
//   EXPAND       a ZIP: its central directory read first (members, sizes, encryption, method) and refused whole over
//                the bounds; each member of an accepted type written into the Processed root and registered as a
//                DERIVED source (ZIP_MEMBER); an e-mail: a bounded MIME read (at most 100 parts, 5 deep), its plain
//                text (EML_TEXT), its HTML sanitized and printed to PDF (EML_HTML_PDF) and its attachments of an accepted
//                type (MIME_DECODE), each a DERIVED source; then the container closed (agent_container_close)
//   CONVERT      a spreadsheet: a Google Sheet made by Drive from the custody copy; one sheet: its CSV export registered
//                (DRIVE_CONVERT_CSV); several sheets or a failed conversion: the AI host reads the file (HOST_PATH)
//   INSPECT      a Word file: a macro project looked for (it is never run); the AI host reads it as text (HOST_PATH)
// K3 decides every registration and every bound again. A derived file is found again by its appProperties
// (tfai_dsrc, tfai_dpath) before one is written, and K3's own record of the derivation is asked first, so a run that
// ends midway repeats nothing. An item that fails stays in K3's work list for the next run.
function inWork_(ctx, roots, items, out) {
  var w = out.work || (out.work = { done: 0, failed: 0, codes: [] });
  for (var i = 0; i < items.length; i++) {
    var it = items[i];
    ctx.worked[inWorkKey_(it)] = true;
    if (inLeft_(ctx) < inWorkEstimate_(it)) return 'PARTIAL';
    var co = null;
    roots.companies.forEach(function (c) { if (c.company_id === it.company_id) co = c; });
    if (!co || !co.roots.INBOX || !co.roots.PROCESSED) {
      w.failed += 1;
      w.codes.push('E-ROOT-MISSING');
      continue;
    }
    var job = { cid: it.company_id, processed: co.roots.PROCESSED.folder_id,
                versions: { INBOX: co.roots.INBOX.version, PROCESSED: co.roots.PROCESSED.version } };
    try {
      var r = inWorkOne_(ctx, job, it);
      w.done += 1;
      if (r && r.code) w.codes.push(r.code);
    } catch (e) {
      var code = /^E-[A-Z0-9-]{1,60}$/.test(String(e.code || '')) ? e.code : 'E-K4-DRIVE';
      if (code === 'E-K4-K2-RESPONSE' || code === 'E-K4-SETUP') throw e;  // K2 or K3 unavailable: the run fails
      w.failed += 1;
      w.codes.push(code);
    }
  }
  return null;
}

function inWorkKey_(it) {
  return String(it.source_id) + '\n' + String(it.parse_request_id || '');
}

function inWorkEstimate_(it) {
  return TFAI_IN.FILE_MS + 3 * Math.ceil(Number(it.size || 0) / 1048576) * TFAI_IN.MS_PER_MIB;
}

function inWorkOne_(ctx, job, it) {
  if (it.action === 'PARSE' || it.action === 'FULL_PARSE') return inParse_(ctx, job, it);
  if (it.action === 'EXPAND' && it.media_type === 'message/rfc822') return inEml_(ctx, job, it);
  if (it.action === 'EXPAND') return inZip_(ctx, job, it);
  if (it.action === 'CONVERT') return inConvert_(ctx, job, it);
  if (it.action === 'INSPECT') return inInspect_(ctx, job, it);
  if (it.action === 'READ') return inReadPdf_(ctx, job, it);
  throw err_('E-K4-WORK', 'unknown action');
}

// the custody copy K3 named, at the revision K3 holds (K3's custody check reports a changed copy)
function inCopyMeta_(ctx, it) {
  if (!TFAI_IN.ID_RE.test(String(it.copy_file_id))) throw err_('E-VERIFY-METADATA', 'copy id');
  var m = inMeta_(ctx, it.copy_file_id);
  if (!m) throw err_('E-VERIFY-UNREADABLE', 'the custody copy');
  if (m.head_revision !== String(it.copy_revision) || m.trashed !== 'false') {
    throw err_('E-PARSER-COPY', 'the custody copy changed');
  }
  return m;
}

// its bytes, the revision checked before and after the read
function inCopyBytes_(ctx, it) {
  inCopyMeta_(ctx, it);
  var bytes = DriveApp.getFileById(it.copy_file_id).getBlob().getBytes();
  inCopyMeta_(ctx, it);
  return bytes;
}

function inParse_(ctx, job, it) {
  var bytes = inCopyBytes_(ctx, it);
  var body = { company_id: job.cid, source_id: it.source_id, copy_file_id: it.copy_file_id,
               copy_revision: it.copy_revision, bytes_base64: Utilities.base64Encode(bytes),
               parser_version: TFAI_IN.TEXT_PARSER };
  if (it.parse_request_id) body.parse_request_id = it.parse_request_id;
  return inCall_(ctx, 'agent_parse_source', body, job.cid);
}

// A ledger report as PDF: the fixed reader (reader.js) writes its text down page by page and K3 checks it (step 4 of the
// next version). No AI takes part. A report that is only a picture is said to be one; a person's AI reads it.
function inReadPdf_(ctx, job, it) {
  if (typeof rdRead_ !== 'function') throw err_('E-K4-READER', 'reader.js is not in the project');
  var bytes = inCopyBytes_(ctx, it);
  var r = rdRead_(inU8_(bytes));
  var body = { company_id: job.cid, source_id: it.source_id, copy_file_id: it.copy_file_id,
               copy_revision: it.copy_revision, sha256: hex_(sha256_(bytes)), parser_version: TFAI_RD.VERSION,
               pages: r.pages || 0 };
  if (r.why) body.no_text = r.why;
  else body.text = r.text;
  return inCall_(ctx, 'agent_parse_source', body, job.cid);
}

function inClose_(ctx, job, it, outcome, code, reason, counts) {
  var body = { company_id: job.cid, source_id: it.source_id, outcome: outcome, members: counts ? counts.members : 0,
               skipped: counts ? counts.skipped : 0, macro_present: !!(counts && counts.macro) };
  if (code) body.code = code;
  if (reason) body.reason = reason;
  var r = inCall_(ctx, 'agent_container_close', body, job.cid);
  return { outcome: r.outcome, code: code || null };
}

// One derived file: K3's record asked first; else the file written into the Processed root (or found there by its
// appProperties, then checked byte for byte), read back between two metadata reads and registered.
function inDerived_(ctx, job, it, d, counts) {
  var base = { company_id: job.cid, parent_source_id: it.source_id, method: d.method, path: d.path };
  var known = inCall_(ctx, 'agent_derived_register', base, job.cid);
  if (known.outcome !== 'NONE') {
    counts.members += 1;
    return known;
  }
  var want = hex_(sha256_(d.bytes));
  var tag = hex_(sha256_(utf8_(d.method + '\n' + d.path))).slice(0, 40);
  var year = inWorkYear_(ctx, job, it);
  var found = inFound_(ctx, job, year, [['tfai_dsrc', it.source_id], ['tfai_dpath', tag]]);
  var fid;
  if (found.length) {
    fid = found[0].id;
  } else {
    fid = Drive.Files.create({ name: d.name, parents: [inYearFolder_(ctx, job, year)], mimeType: d.mime,
                               appProperties: { tfai_dsrc: it.source_id, tfai_dpath: tag } },
                             Utilities.newBlob(d.bytes, d.mime, d.name), { fields: 'id' }).id;
  }
  var m1At = inNow_();
  var m1 = inMeta_(ctx, fid);
  if (!m1) throw err_('E-VERIFY-UNREADABLE', 'the derived file');
  var r = inRead_(fid);
  var m2 = inMeta_(ctx, fid);
  if (!m2) throw err_('E-VERIFY-UNREADABLE', 'the derived file at M2');
  if (r.sha256 !== want) throw err_('E-VERIFY-FILE-MISMATCH', 'the derived file is not what was derived');
  var body = JSON.parse(JSON.stringify(base));
  body.receipt_id = Utilities.getUuid();
  body.method_version = d.version;
  body.name = d.name;
  body.verifier_version = TFAI_IN.VERSION;
  body.release_digest = ctx.digest;
  body.m1_at = m1At;
  body.m2_at = inNow_();
  body.root_versions = job.versions;
  body.file = { file_id: fid, m1: m1, m2: m2, bytes_read: String(r.length), sha256: r.sha256, md5: r.md5 };
  var res;
  try {
    res = inCall_(ctx, 'agent_derived_register', body, job.cid);
  } catch (e) {
    if (e.code === 'E-CONTAINER-LIMIT' || e.code === 'E-CONTAINER-CLOSED' || e.code === 'E-K4-K2-RESPONSE'
        || e.code === 'E-K4-SETUP' || inEnded_(e)) throw e;
    counts.skipped += 1;  // K3 refused this member (type, size, chain): nothing recorded; the container goes on
    counts.codes.push(e.code || 'E-K4-DRIVE');
    return { outcome: 'SKIPPED', code: e.code };
  }
  counts.members += 1;
  return res;
}

// the media type of a member or an attachment, by its name: only the types K3 accepts; null for any other
function inMimeOf_(name) {
  var m = /\.([A-Za-z0-9]{1,5})$/.exec(String(name || ''));
  return m ? (TFAI_IN.EXT[m[1].toLowerCase()] || null) : null;
}

function inBaseName_(path) {
  var s = String(path).replace(/^.*[\/\\]/, '').replace(/[\u0000-\u001f\u007f]/g, '').trim();
  return s.slice(0, 200) || 'member';
}

// ------------------------------------------------------------------------------------------ ZIP
// R1A2-REV-004/005: the archive is read by K4 itself, never by the Apps Script unzip utility. Its structure is checked whole first
// (end record, central directory, every local header, names, overlaps); then every member is inflated into a buffer of
// exactly its declared size (an understated size stops the inflation at that size) and its CRC-32 checked; only when
// the whole archive and the nesting and aggregate bounds of its top container pass is any member registered. Any
// violation refuses the container whole, with no member registered.
function inZip_(ctx, job, it) {
  var depth = Number(it.depth || 0);
  if (depth + 1 > TFAI_IN.ZIP_DEPTH) return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', 'DEPTH');
  var z = inZipRead_(inU8_(inCopyBytes_(ctx, it)), function () { return true; },
                     { members: TFAI_IN.ZIP_MEMBERS - Number(it.container_members || 0),
                       bytes: TFAI_IN.ZIP_BYTES - Number(it.container_bytes || 0) });
  if (z.why) return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', z.why);
  var files = z.entries.filter(function (e) { return !e.dir; });
  var counts = { members: 0, skipped: 0, codes: [] };
  for (var i = 0; i < files.length; i++) {
    var e = files[i];
    var mime = inMimeOf_(e.name);
    if (!mime) {
      counts.skipped += 1;  // a type K3 does not accept: not registered, the rest goes on
      continue;
    }
    // a refusal of K3 for a bound here means K3 and K4 disagree: the run stops on it and the container stays open,
    // so that nothing registered from it is released (tfai_agent_work lists a member only under an EXPANDED parent)
    inDerived_(ctx, job, it, { method: 'ZIP_MEMBER', version: TFAI_IN.ZIP_METHOD, path: e.name,
                               name: inBaseName_(e.name), mime: mime, bytes: inSigned_(e.data) }, counts);
  }
  return inClose_(ctx, job, it, 'EXPANDED', null, counts.skipped ? 'SKIPPED' : null, counts);
}

// bytes as unsigned octets, and back
function inU8_(bytes) {
  var u = new Uint8Array(bytes.length);
  for (var i = 0; i < bytes.length; i++) u[i] = bytes[i] & 255;
  return u;
}

function inSigned_(u) {
  var out = new Array(u.length);
  for (var i = 0; i < u.length; i++) out[i] = u[i] > 127 ? u[i] - 256 : u[i];
  return out;
}

// The archive in u, checked whole: {entries: [{name, dir, usize, data}]} with the data of every member that want(name)
// accepts inflated and its CRC-32 checked, or {why} naming the first violation. With limits {members, bytes}, the
// archive's files and the sum of their declared sizes are bounded before anything is inflated. Refused: no single end
// record; more
// than one disk; ZIP64; a central directory that does not end at the end record; a name that is not valid UTF-8 or
// not declared UTF-8 while not ASCII, absolute, with a drive, a backslash, a control character, an empty, "." or ".."
// segment, or that repeats another name (Unicode NFC, case ignored); encryption or an unknown flag; a method other
// than stored or deflate; a local header that differs from its central record; member data outside the archive's
// member area or overlapping another; a member over 20 MiB; a declared size, CRC-32 or compressed length that the
// data do not match.
function inZipRead_(u, want, limits) {
  var n = u.length;
  var u16 = function (i) { return u[i] | (u[i + 1] << 8); };
  var u32 = function (i) { return (u[i] | (u[i + 1] << 8) | (u[i + 2] << 16)) + u[i + 3] * 16777216; };
  var e = -1;
  for (var k = n - 22; k >= 0 && k >= n - 65557; k--) {
    if (u[k] === 0x50 && u32(k) === 0x06054b50 && k + 22 + u16(k + 20) === n) { e = k; break; }
  }
  if (e < 0) return { why: 'FORMAT' };
  if (e >= 20 && u32(e - 20) === 0x07064b50) return { why: 'ZIP64' };
  var count = u16(e + 10);
  var size = u32(e + 12);
  var off = u32(e + 16);
  if (count === 0xffff || size === 0xffffffff || off === 0xffffffff) return { why: 'ZIP64' };
  if (u16(e + 4) !== 0 || u16(e + 6) !== 0 || u16(e + 8) !== count) return { why: 'FORMAT' };
  if (off + size !== e) return { why: 'FORMAT' };
  var out = [];
  var seen = {};
  var p = off;
  for (var i = 0; i < count; i++) {
    if (p + 46 > e || u32(p) !== 0x02014b50) return { why: 'FORMAT' };
    var flags = u16(p + 8);
    var method = u16(p + 10);
    var nl = u16(p + 28);
    var xl = u16(p + 30);
    var end = p + 46 + nl + xl + u16(p + 32);
    if (end > e || nl < 1 || u16(p + 34) !== 0) return { why: 'FORMAT' };
    if (inZipHas64_(u, p + 46 + nl, p + 46 + nl + xl)) return { why: 'ZIP64' };
    var raw = u.subarray(p + 46, p + 46 + nl);
    var name = inUtf8Strict_(raw);
    if (name === null || (!(flags & 0x0800) && raw.some(function (b) { return b > 127; }))) return { why: 'NAME' };
    if (!inZipPathOk_(name)) return { why: 'PATH' };
    var key = name.replace(/\/$/, '').normalize('NFC').toLowerCase();
    if (seen[key]) return { why: 'DUPLICATE' };
    seen[key] = true;
    if (flags & 0x0041) return { why: 'ENCRYPTED' };
    if (flags & ~0x080e) return { why: 'FLAGS' };
    if (method !== 0 && method !== 8) return { why: 'METHOD' };
    var x = { name: name, dir: /\/$/.test(name), flags: flags, method: method, crc: u32(p + 16), csize: u32(p + 20),
              usize: u32(p + 24), lo: u32(p + 42), raw: raw };
    if (want(name) && x.usize > TFAI_IN.MAX_SIZE) return { why: 'MEMBER_SIZE' };
    if (method === 0 && x.csize !== x.usize) return { why: 'HEADER' };
    if (x.dir && x.usize !== 0) return { why: 'HEADER' };
    out.push(x);
    p = end;
  }
  if (p !== e) return { why: 'FORMAT' };
  if (limits) {
    var files = out.filter(function (y) { return !y.dir; });
    var declared = files.reduce(function (a, y) { return a + y.usize; }, 0);
    if (files.length > limits.members) return { why: 'MEMBERS' };
    if (declared > limits.bytes) return { why: 'SIZE' };
  }
  // the local headers: each where its record says, the same as its record; the data inside the member area
  for (i = 0; i < out.length; i++) {
    x = out[i];
    var lo = x.lo;
    if (lo + 30 > off || u32(lo) !== 0x04034b50) return { why: 'HEADER' };
    var lnl = u16(lo + 26);
    var lxl = u16(lo + 28);
    if (u16(lo + 6) !== x.flags || u16(lo + 8) !== x.method || lnl !== x.raw.length) return { why: 'HEADER' };
    for (var j = 0; j < lnl; j++) if (u[lo + 30 + j] !== x.raw[j]) return { why: 'HEADER' };
    if (inZipHas64_(u, lo + 30 + lnl, lo + 30 + lnl + lxl)) return { why: 'ZIP64' };
    var lcrc = u32(lo + 14);
    var lcs = u32(lo + 18);
    var lus = u32(lo + 22);
    if (!(x.flags & 8) ? (lcrc !== x.crc || lcs !== x.csize || lus !== x.usize)
        : ((lcrc !== 0 && lcrc !== x.crc) || (lcs !== 0 && lcs !== x.csize) || (lus !== 0 && lus !== x.usize))) {
      return { why: 'HEADER' };
    }
    x.start = lo + 30 + lnl + lxl;
    x.stop = x.start + x.csize;
    // a data descriptor follows the data: 12 bytes, or 16 with its signature
    x.next = x.stop + (x.flags & 8 ? (x.stop + 4 <= off && u32(x.stop) === 0x08074b50 ? 16 : 12) : 0);
    if (x.next > off) return { why: 'HEADER' };
  }
  // the members fill the area before the central directory exactly: nothing before, between or after them, no overlap
  var byOff = out.slice().sort(function (a, b) { return a.lo - b.lo; });
  var at = 0;
  for (i = 0; i < byOff.length; i++) {
    if (byOff[i].lo < at) return { why: 'OVERLAP' };
    if (byOff[i].lo > at) return { why: 'FORMAT' };
    at = byOff[i].next;
  }
  if (at !== off) return { why: 'FORMAT' };
  // the data: every member inflated into exactly its declared size, then its CRC-32 compared
  for (i = 0; i < out.length; i++) {
    x = out[i];
    if (x.dir) {
      if (x.method === 8 ? inInflate_(u, x.start, x.stop, 0).why : x.csize !== 0) return { why: 'HEADER' };
      continue;
    }
    if (!want(x.name)) continue;
    var r = x.method === 0 ? { data: u.slice(x.start, x.stop) } : inInflate_(u, x.start, x.stop, x.usize);
    if (r.why) return { why: r.why };
    if (inCrc32_(r.data) !== x.crc) return { why: 'CRC' };
    x.data = r.data;
  }
  return { entries: out.map(function (y) { return { name: y.name, dir: y.dir, usize: y.usize, data: y.data || null }; }) };
}

// a ZIP64 extended-information field (id 1) among the extra fields in u[from, to)
function inZipHas64_(u, from, to) {
  for (var q = from; q + 4 <= to; q += 4 + (u[q + 2] | (u[q + 3] << 8))) {
    if ((u[q] | (u[q + 1] << 8)) === 1) return true;
  }
  return false;
}

// a relative path of named segments, with no control character, backslash or drive
function inZipPathOk_(name) {
  if (name.length > 500 || /[\u0000-\u001f\u007f\\]/.test(name) || /^\//.test(name) || /^[A-Za-z]:/.test(name)) {
    return false;
  }
  var segs = name.replace(/\/$/, '').split('/');
  return segs.every(function (s) { return s !== '' && s !== '.' && s !== '..'; });
}

// UTF-8 bytes as text, or null when they are not valid UTF-8 (overlong forms, surrogates and over U+10FFFF refused)
function inUtf8Strict_(b) {
  var s = '';
  for (var i = 0; i < b.length;) {
    var c = b[i];
    var need = c < 0x80 ? 0 : c >= 0xc2 && c <= 0xdf ? 1 : c >= 0xe0 && c <= 0xef ? 2 : c >= 0xf0 && c <= 0xf4 ? 3 : -1;
    if (need < 0 || i + need >= b.length + (need ? 0 : 1)) return null;
    var cp = need === 0 ? c : c & (0x3f >> need);
    for (var j = 1; j <= need; j++) {
      if ((b[i + j] & 0xc0) !== 0x80) return null;
      cp = (cp << 6) | (b[i + j] & 0x3f);
    }
    if ((need === 2 && (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff))) || (need === 3 && (cp < 0x10000 || cp > 0x10ffff))) {
      return null;
    }
    s += String.fromCodePoint(cp);
    i += need + 1;
  }
  return s;
}

// CRC-32 (ISO-HDLC) of u
function inCrc32_(u) {
  var t = TFAI_IN.CRC || (TFAI_IN.CRC = (function () {
    var tab = new Int32Array(256);
    for (var a = 0; a < 256; a++) {
      var c = a;
      for (var b = 0; b < 8; b++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      tab[a] = c;
    }
    return tab;
  })());
  var crc = -1;
  for (var i = 0; i < u.length; i++) crc = t[(crc ^ u[i]) & 255] ^ (crc >>> 8);
  return (crc ^ -1) >>> 0;
}

// A raw DEFLATE stream (RFC 1951) in src[from, to) inflated into exactly cap bytes: {data}, or {why: 'SIZE'} as soon as
// it would produce more than cap bytes (nothing beyond cap is ever written), {why: 'FORMAT'} when it is not valid, ends
// short of cap or does not end exactly at to. With grow the length is not known (reader.js): up to cap bytes, and what
// follows the stream is left alone.
function inInflate_(src, from, to, cap, grow) {
  var out = new Uint8Array(grow ? Math.min(cap, 65536) : cap);
  var op = 0;
  var pos = from;
  var buf = 0;
  var cnt = 0;
  var BAD = { why: 'FORMAT' };
  var BIG = { why: 'SIZE' };
  function bits(need) {
    while (cnt < need) {
      if (pos >= to) throw BAD;
      buf |= src[pos++] << cnt;
      cnt += 8;
    }
    var v = buf & ((1 << need) - 1);
    buf >>>= need;
    cnt -= need;
    return v;
  }
  function room(more) {  // grow: the room for more bytes, doubled up to cap
    if (op + more <= out.length) return;
    if (!grow || op + more > cap) throw BIG;
    var wide = new Uint8Array(Math.min(cap, Math.max(out.length * 2, op + more)));
    wide.set(out);
    out = wide;
  }
  function decode(h) {
    var code = 0;
    var first = 0;
    var index = 0;
    for (var len = 1; len < 16; len++) {
      code |= bits(1);
      var c = h.count[len];
      if (code - c < first) return h.symbol[index + (code - first)];
      index += c;
      first = (first + c) << 1;
      code <<= 1;
    }
    throw BAD;
  }
  try {
    var last;
    do {
      last = bits(1);
      var type = bits(2);
      if (type === 0) {
        buf = 0;
        cnt = 0;  // to the byte boundary
        if (pos + 4 > to) throw BAD;
        var len = src[pos] | (src[pos + 1] << 8);
        if ((src[pos + 2] | (src[pos + 3] << 8)) !== (~len & 0xffff)) throw BAD;
        pos += 4;
        if (pos + len > to) throw BAD;
        room(len);
        out.set(src.subarray(pos, pos + len), op);
        op += len;
        pos += len;
      } else if (type === 1 || type === 2) {
        var lit;
        var dist;
        if (type === 1) {
          lit = TFAI_IN.FIXED_LIT || (TFAI_IN.FIXED_LIT = inHuff_(inFixedLengths_(288), 288));
          dist = TFAI_IN.FIXED_DIST || (TFAI_IN.FIXED_DIST = inHuff_(new Array(30).fill(5), 30));
        } else {
          var nlen = bits(5) + 257;
          var ndist = bits(5) + 1;
          var ncode = bits(4) + 4;
          if (nlen > 286 || ndist > 30) throw BAD;
          var order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
          var lens = new Array(19).fill(0);
          for (var i = 0; i < ncode; i++) lens[order[i]] = bits(3);
          var lencode = inHuff_(lens, 19);
          if (!lencode) throw BAD;
          var all = [];
          while (all.length < nlen + ndist) {
            var sym = decode(lencode);
            if (sym < 16) {
              all.push(sym);
            } else {
              var rep;
              var val = 0;
              if (sym === 16) {
                if (!all.length) throw BAD;
                val = all[all.length - 1];
                rep = 3 + bits(2);
              } else {
                rep = sym === 17 ? 3 + bits(3) : 11 + bits(7);
              }
              if (all.length + rep > nlen + ndist) throw BAD;
              while (rep--) all.push(val);
            }
          }
          if (!all[256]) throw BAD;
          lit = inHuff_(all.slice(0, nlen), nlen);
          dist = inHuff_(all.slice(nlen), ndist);
          if (!lit || !dist) throw BAD;
        }
        for (;;) {
          var s = decode(lit);
          if (s < 256) {
            if (op >= out.length) room(1);
            out[op++] = s;
          } else if (s === 256) {
            break;
          } else {
            s -= 257;
            if (s >= 29) throw BAD;
            var length = TFAI_INF.LBASE[s] + bits(TFAI_INF.LEXT[s]);
            var ds = decode(dist);
            if (ds >= 30) throw BAD;
            var back = TFAI_INF.DBASE[ds] + bits(TFAI_INF.DEXT[ds]);
            if (back > op) throw BAD;
            room(length);
            for (var q = 0; q < length; q++, op++) out[op] = out[op - back];
          }
        }
      } else {
        throw BAD;
      }
    } while (!last);
  } catch (x) {
    if (x === BAD || x === BIG) return x;
    throw x;
  }
  if (grow) return { data: out.subarray(0, op) };
  if (op !== cap || pos !== to) return BAD;
  return { data: out };
}

var TFAI_INF = {
  LBASE: [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227,
    258],
  LEXT: [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0],
  DBASE: [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097,
    6145, 8193, 12289, 16385, 24577],
  DEXT: [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13],
};

function inFixedLengths_(n) {
  var l = new Array(n);
  for (var i = 0; i < n; i++) l[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
  return l;
}

// the canonical Huffman code of the given code lengths: {count, symbol}, or null when it is over-subscribed
function inHuff_(lengths, n) {
  var count = new Int32Array(16);
  var offs = new Int32Array(16);
  var symbol = new Int32Array(n);
  for (var s = 0; s < n; s++) count[lengths[s]] += 1;
  count[0] = 0;
  var left = 1;
  for (var len = 1; len < 16; len++) {
    left = (left << 1) - count[len];
    if (left < 0) return null;
  }
  for (len = 1; len < 15; len++) offs[len + 1] = offs[len] + count[len];
  for (s = 0; s < n; s++) if (lengths[s]) symbol[offs[lengths[s]]++] = s;
  return { count: count, symbol: symbol };
}

// ------------------------------------------------------------------------------------------ e-mail
function inEml_(ctx, job, it) {
  if (Number(it.depth || 0) + 1 > TFAI_IN.EML_DEPTH) return inClose_(ctx, job, it, 'REFUSED', 'MIME_LIMIT', 'DEPTH');
  var bytes = inCopyBytes_(ctx, it);
  var bin = inBinary_(bytes);
  var st = { parts: 0, leaves: [] };
  try {
    inMime_(bin, 0, bin.length, 0, '1', st);
  } catch (e) {
    if (e.code === 'MIME_LIMIT' || e.code === 'MIME_MALFORMED') {
      return inClose_(ctx, job, it, 'REFUSED', e.code, e.reason || null);
    }
    throw e;
  }
  // the parts of the whole message are known before any is registered; with what its top container already holds,
  // they stay within the container's bound, or nothing is registered (R1A2-REV-005)
  if (st.leaves.length + Number(it.container_members || 0) > TFAI_IN.EML_PARTS) {
    return inClose_(ctx, job, it, 'REFUSED', 'MIME_LIMIT', 'PARTS');
  }
  var outs = [];
  var text = null;
  var html = null;
  st.leaves.forEach(function (l) {
    var attached = l.disposition === 'attachment' || !!l.filename;
    if (!attached && l.type === 'text/plain' && !text) text = l;
    else if (!attached && l.type === 'text/html' && !html) html = l;
    else outs.push(l);  // an attachment, or a further part: registered when its type is accepted, else skipped
  });
  var counts = { members: 0, skipped: 0, codes: [] };
  if (text) {
    inDerived_(ctx, job, it, { method: 'EML_TEXT', version: TFAI_IN.EML_METHOD, path: text.path + '/body.txt',
                               name: 'body.txt', mime: 'text/plain', bytes: inUtf8Of_(text) }, counts);
  }
  if (html) {
    var page = inSanitize_(Utilities.newBlob(inUtf8Of_(html)).getDataAsString('UTF-8'));
    var pdf = Utilities.newBlob(utf8_(page), 'text/html', 'body.html').getAs('application/pdf').getBytes();
    inDerived_(ctx, job, it, { method: 'EML_HTML_PDF', version: TFAI_HTML.VERSION, path: html.path + '/body.pdf',
                               name: 'body.pdf', mime: 'application/pdf', bytes: pdf }, counts);
  }
  outs.forEach(function (l) {
    var name = inBaseName_(l.filename || ('part-' + l.path));
    var mime = l.type === 'message/rfc822' ? 'message/rfc822'
      : (TFAI_IN.MEDIA.indexOf(l.type) >= 0 && inMimeOf_(name) === l.type ? l.type : inMimeOf_(name));
    if (!mime || l.data.length < 1) {
      counts.skipped += 1;  // a type K3 does not accept, or an empty part
      return;
    }
    if (mime === 'message/rfc822' && !/\.eml$/i.test(name)) name += '.eml';
    inDerived_(ctx, job, it, { method: 'MIME_DECODE', version: TFAI_IN.EML_METHOD, path: l.path + '/' + name,
                               name: name, mime: mime, bytes: l.data }, counts);
  });
  return inClose_(ctx, job, it, 'EXPANDED', null, counts.skipped ? 'SKIPPED' : null, counts);
}

function inMimeErr_(code, reason) {
  var e = err_(code, reason);
  e.reason = reason;
  return e;
}

// the bytes as a binary string, one character per byte (the MIME structure is read on it)
function inBinary_(bytes) {
  var s = '';
  for (var i = 0; i < bytes.length; i += 8192) {
    var chunk = [];
    for (var j = i; j < Math.min(i + 8192, bytes.length); j++) chunk.push(bytes[j] & 255);
    s += String.fromCharCode.apply(null, chunk);
  }
  return s;
}

function inBytesOf_(bin) {
  var out = new Array(bin.length);
  for (var i = 0; i < bin.length; i++) {
    var c = bin.charCodeAt(i);
    out[i] = c > 127 ? c - 256 : c;
  }
  return out;
}

// One MIME entity of bin[from, to): its headers, then its parts (multipart) or its decoded body (a leaf).
function inMime_(bin, from, to, depth, path, st) {
  st.parts += 1;
  if (st.parts > TFAI_IN.EML_PARTS) throw inMimeErr_('MIME_LIMIT', 'PARTS');
  if (depth > TFAI_IN.EML_DEPTH) throw inMimeErr_('MIME_LIMIT', 'DEPTH');
  var sep = /\r?\n\r?\n/g;
  sep.lastIndex = from;
  var m = sep.exec(bin);
  var hEnd;
  var bStart;
  if (m && m.index < to) {
    hEnd = m.index;
    bStart = m.index + m[0].length;
  } else if (depth > 0) {
    hEnd = to;
    bStart = to;  // a part of headers only: an empty body
  } else {
    throw inMimeErr_('MIME_MALFORMED', 'HEADERS');
  }
  var h = inHeaders_(bin.slice(from, hEnd));
  if (depth === 0 && !h['content-type'] && !h.from && !h.date && !h['mime-version']) {
    throw inMimeErr_('MIME_MALFORMED', 'HEADERS');
  }
  var ct = inParams_(h['content-type'] || 'text/plain');
  var type = ct.value.toLowerCase();
  if (!/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/.test(type)) throw inMimeErr_('MIME_MALFORMED', 'CONTENT_TYPE');
  if (type.indexOf('multipart/') === 0) {
    var b = ct.params.boundary;
    if (!b || b.length > 70) throw inMimeErr_('MIME_MALFORMED', 'BOUNDARY');
    var dash = '--' + b;
    var cuts = [];
    var pos = bStart;
    var closed = false;
    while (pos < to) {
      var at = bin.indexOf(dash, pos);
      if (at < 0 || at >= to) break;
      var lineStart = at === bStart || bin.charAt(at - 1) === '\n';
      var after = bin.slice(at + dash.length, at + dash.length + 2);
      pos = at + dash.length;
      if (!lineStart) continue;
      var eol = bin.indexOf('\n', at);
      var next = eol < 0 || eol >= to ? to : eol + 1;
      if (after === '--') {
        cuts.push({ at: at, next: next, last: true });
        closed = true;
        break;
      }
      if (!/^[ \t]*\r?$/.test(bin.slice(at + dash.length, eol < 0 ? to : eol))) continue;
      cuts.push({ at: at, next: next, last: false });
    }
    if (!closed || cuts.length < 2) throw inMimeErr_('MIME_MALFORMED', 'BOUNDARY');
    for (var i = 0; i + 1 < cuts.length; i++) {
      var end = cuts[i + 1].at;
      if (bin.charAt(end - 1) === '\n') end -= 1;
      if (bin.charAt(end - 1) === '\r') end -= 1;
      inMime_(bin, cuts[i].next, Math.max(cuts[i].next, end), depth + 1, path + '.' + (i + 1), st);
    }
    return;
  }
  var cte = String(h['content-transfer-encoding'] || '7bit').toLowerCase().trim();
  var raw = bin.slice(bStart, to);
  var data;
  if (cte === 'base64') {
    var clean = raw.replace(/[\r\n\t ]/g, '');
    if (!/^[A-Za-z0-9+\/]*={0,2}$/.test(clean) || clean.length % 4) throw inMimeErr_('MIME_MALFORMED', 'BASE64');
    data = Utilities.base64Decode(clean);
  } else if (cte === 'quoted-printable') {
    data = inBytesOf_(raw.replace(/=\r?\n/g, '').replace(/=([0-9A-Fa-f]{2})/g, function (x, hh) {
      return String.fromCharCode(parseInt(hh, 16));
    }));
  } else if (cte === '7bit' || cte === '8bit' || cte === 'binary') {
    data = inBytesOf_(raw);
  } else {
    throw inMimeErr_('MIME_MALFORMED', 'ENCODING');
  }
  var cd = inParams_(h['content-disposition'] || '');
  st.leaves.push({ path: path, type: type, charset: String(ct.params.charset || 'us-ascii').toLowerCase(),
                   disposition: cd.value.toLowerCase(), filename: cd.params.filename || ct.params.name || null,
                   data: data });
}

// headers: unfolded, names in lower case, the first of each kept
function inHeaders_(text) {
  var out = {};
  text.replace(/\r?\n[ \t]+/g, ' ').split(/\r?\n/).forEach(function (line) {
    var m = /^([A-Za-z0-9-]{1,76}):[ \t]*(.*)$/.exec(line);
    if (m && out[m[1].toLowerCase()] === undefined) out[m[1].toLowerCase()] = m[2].slice(0, 2000);
  });
  return out;
}

// a structured header value and its parameters (quoted or not; RFC 2231 continuations are not joined)
function inParams_(v) {
  var parts = String(v).split(';');
  var out = { value: parts[0].trim(), params: {} };
  parts.slice(1).forEach(function (p) {
    var m = /^\s*([A-Za-z0-9*_.-]{1,40})\s*=\s*(?:"([^"]*)"|([^\s"]*))\s*$/.exec(p);
    if (m) out.params[m[1].toLowerCase()] = m[2] !== undefined ? m[2] : m[3];
  });
  return out;
}

// the text of a leaf in UTF-8 (UTF-8 and US-ASCII as they are; ISO-8859-1 and windows-1252 recoded)
function inUtf8Of_(leaf) {
  var cs = leaf.charset;
  if (cs === 'utf-8' || cs === 'us-ascii' || cs === 'ascii') return leaf.data;
  if (cs === 'iso-8859-1' || cs === 'latin1' || cs === 'windows-1252') {
    return utf8_(Utilities.newBlob(leaf.data).getDataAsString('ISO-8859-1'));
  }
  return leaf.data;  // K3 refuses text that is not UTF-8 (UNSUPPORTED_FORMAT, ENCODING)
}

// R1A2-REV-003, FSD 1.0 FU-25 (2): the HTML of an e-mail rebuilt from scratch before Google prints it. A tokenizer reads
// the markup; the output is a new document holding only text (escaped, every character outside ASCII as a numeric
// reference) and the allowed elements — paragraphs, line breaks, headings, lists, tables and inline emphasis — with no
// attribute at all. script, style, iframe, object, embed, svg, math, head, title, template, form controls and media
// are dropped with everything in them; every other element is dropped and its text kept; a link becomes its text
// followed by its address as plain text (http, https and mailto only; any other is "address not shown"); an
// image becomes the text [image: name]. The output names no resource, so printing it fetches nothing.
var TFAI_HTML = {
  VERSION: 'HTML-ALLOW@2',
  KEEP: { p: 1, br: 1, h1: 1, h2: 1, h3: 1, h4: 1, h5: 1, h6: 1, ul: 1, ol: 1, li: 1, table: 1, thead: 1, tbody: 1,
          tfoot: 1, tr: 1, th: 1, td: 1, caption: 1, b: 1, strong: 1, i: 1, em: 1, u: 1 },
  AS: { div: 'p', pre: 'p', blockquote: 'p', center: 'p', hr: 'br', dl: 'ul', dt: 'li', dd: 'li' },
  // dropped with all they hold (1), or a void element dropped alone (2); with no end tag, the rest of the document
  DROP: { script: 1, style: 1, iframe: 1, frameset: 1, noframes: 1, object: 1, applet: 1, noscript: 1, noembed: 1,
          template: 1, svg: 1, math: 1, head: 1, title: 1, textarea: 1, select: 1, option: 1, button: 1, xmp: 1,
          plaintext: 1, canvas: 1, audio: 1, video: 1, picture: 1, map: 1, embed: 2, frame: 2, param: 2, source: 2,
          track: 2, area: 2, input: 2, link: 2, meta: 2, base: 2, keygen: 2 },
};

function inSanitize_(html) {
  var s = String(html);
  var n = s.length;
  var out = [];
  var stack = [];
  var links = [];
  var i = 0;
  var text = function (t) { out.push(inHtmlText_(t)); };
  while (i < n) {
    var lt = s.indexOf('<', i);
    if (lt < 0) lt = n;
    if (lt > i) text(s.slice(i, lt));
    if (lt >= n) break;
    i = lt;
    if (s.substr(i, 4) === '<!--') {
      var c = s.indexOf('-->', i + 4);
      i = c < 0 ? n : c + 3;
      continue;
    }
    var m = /^<(\/?)([A-Za-z][A-Za-z0-9:_-]{0,40})/.exec(s.substr(i, 45));
    if (!m) {
      if (/^<[!?\/]/.test(s.substr(i, 2))) {  // a declaration, a processing instruction, a bogus comment
        c = s.indexOf('>', i);
        i = c < 0 ? n : c + 1;
      } else {
        text('<');
        i += 1;
      }
      continue;
    }
    var j = i + m[0].length;
    var q = null;
    for (; j < n; j++) {
      var ch = s.charAt(j);
      if (q) { if (ch === q) q = null; } else if (ch === '"' || ch === "'") { q = ch; } else if (ch === '>') { break; }
    }
    var attrs = s.slice(i + m[0].length, j);
    i = j < n ? j + 1 : n;
    var name = m[2].toLowerCase();
    var close = m[1] === '/';
    if (TFAI_HTML.DROP[name]) {
      if (!close && TFAI_HTML.DROP[name] === 1 && !/\/\s*$/.test(attrs)) {
        var re = new RegExp('</' + name + '\\s*>', 'ig');
        re.lastIndex = i;
        var e = re.exec(s);
        i = e ? e.index + e[0].length : n;
      }
      continue;
    }
    if (name === 'a') {
      if (!close) {
        links.push(inHtmlAttr_(attrs, 'href'));
      } else if (links.length) {
        var href = links.pop();
        if (href) text(' (' + (/^(https?:|mailto:)/i.test(href) ? href : 'address not shown') + ')');
      }
      continue;
    }
    if (name === 'img') {
      if (!close) {
        var src = inHtmlAttr_(attrs, 'src') || '';
        var label = inHtmlAttr_(attrs, 'alt') || (/^https?:/i.test(src) ? src.replace(/[?#].*$/, '').split('/').pop() : '')
          || 'inline';
        text('[image: ' + label.slice(0, 100) + ']');
      }
      continue;
    }
    var tag = TFAI_HTML.KEEP[name] ? name : TFAI_HTML.AS[name];
    if (!tag) continue;  // any other element: its tags go, its text stays
    if (tag === 'br') {
      if (!close) out.push('<br>');
      continue;
    }
    if (!close) {
      stack.push(tag);
      out.push('<' + tag + '>');
    } else if (stack.lastIndexOf(tag) >= 0) {
      while (stack.length) {
        var t = stack.pop();
        out.push('</' + t + '>');
        if (t === tag) break;
      }
    }
  }
  while (stack.length) out.push('</' + stack.pop() + '>');
  return '<!DOCTYPE html><html><body>' + out.join('') + '</body></html>';
}

// text for the output: references kept when well formed, every other & escaped, < and > escaped, and every character
// outside printable ASCII written as a numeric reference (the output is ASCII; no charset declaration is needed)
function inHtmlText_(t) {
  return String(t).replace(/&(?!(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[A-Za-z][A-Za-z0-9]{1,31});)/g, '&amp;')
    .replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '')
    .replace(/[^\u0000-\u007f]/gu, function (x) { return "&#" + x.codePointAt(0) + ";"; });
}

// the value of one attribute among attrs, its basic references decoded, or null
function inHtmlAttr_(attrs, name) {
  var re = new RegExp('(?:^|\\s)' + name + '\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s"\'>]+))', 'i');
  var m = re.exec(attrs);
  if (!m) return null;
  var v = m[1] !== undefined ? m[1] : m[2] !== undefined ? m[2] : m[3];
  return v.replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&amp;/g, '&').replace(/[\u0000-\u0020]/g, '').slice(0, 500);
}

// ------------------------------------------------------------------------------------------ spreadsheet
function inConvert_(ctx, job, it) {
  var counts = { members: 0, skipped: 0, codes: [] };
  var path = 'sheet-1.csv';
  var known = inCall_(ctx, 'agent_derived_register', { company_id: job.cid, parent_source_id: it.source_id,
                                                       method: 'DRIVE_CONVERT_CSV', path: path }, job.cid);
  if (known.outcome !== 'NONE') return inClose_(ctx, job, it, 'EXPANDED', null, null, { members: 1, skipped: 0 });
  // R1A2-REV-006: the workbook's own bytes are read first; Drive converts only one visible sheet of stored values
  var why = inWorkbookCheck_(inU8_(inCopyBytes_(ctx, it)), it.media_type);
  if (why === 'MULTI_SHEET') return inClose_(ctx, job, it, 'HOST_PATH', 'MULTI_SHEET', null);
  if (why) return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', why);
  var year = inWorkYear_(ctx, job, it);
  var conv = inFound_(ctx, job, year, [['tfai_conv', it.source_id]]);
  var sheet;
  if (conv.length) {
    sheet = conv[0].id;
  } else {
    try {
      sheet = Drive.Files.copy({ name: inBaseName_(it.name) + ' (converted)', parents: [inYearFolder_(ctx, job, year)],
                                 mimeType: TFAI_IN.SHEET, appProperties: { tfai_conv: it.source_id } },
                               it.copy_file_id, { fields: 'id' }).id;
    } catch (e) {
      return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'CONVERSION');
    }
  }
  var book;
  var csv;
  try {
    book = inZipRead_(inU8_(inExport_(sheet, TFAI_IN.KINDS[TFAI_IN.SHEET][0].mime)), function () { return false; });
    book = book.why ? null : book.entries;
  } catch (e) {
    if (e.code === 'E-K4-K2-RESPONSE') throw e;
    return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'EXPORT');
  }
  var sheets = (book || []).filter(function (e) { return /^xl\/worksheets\/[^\/]+\.xml$/.test(e.name); }).length;
  if (sheets > 1) return inClose_(ctx, job, it, 'HOST_PATH', 'MULTI_SHEET', null);
  if (sheets !== 1) return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'SHEETS');
  try {
    csv = inExport_(sheet, 'text/csv');
  } catch (e) {
    return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'EXPORT');
  }
  if (!csv.length) return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'EMPTY');
  var r = inDerived_(ctx, job, it, { method: 'DRIVE_CONVERT_CSV', version: TFAI_IN.CONVERT_METHOD, path: path,
                                     name: inBaseName_(it.name).replace(/\.[A-Za-z0-9]{1,5}$/, '') + '.csv',
                                     mime: 'text/csv', bytes: csv }, counts);
  if (r.outcome === 'SKIPPED') return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'REFUSED');
  return inClose_(ctx, job, it, 'EXPANDED', null, null, counts);
}

// ------------------------------------------------------------------------------------------ Office structure
// the container format by its first bytes: 'CFB' (an OLE compound file: DOC, XLS), 'ZIP' (OOXML: DOCX, DOCM, XLSX)
function inMagic_(u) {
  var cfb = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
  if (u.length >= 512 && cfb.every(function (b, i) { return u[i] === b; })) return 'CFB';
  if (u.length >= 4 && u[0] === 0x50 && u[1] === 0x4b && u[2] === 3 && u[3] === 4) return 'ZIP';
  return null;
}

// An OLE compound file (MS-CFB, versions 3 and 4) read as K4 needs it: {names: the lower-case names of every
// directory entry, top: the lower-case names of the root storage's direct children, stream(name): the bytes of a
// stream directly under the root, or null}. null when the file does not follow the format (a sector chain that loops
// or leaves the file, a directory that cannot be read).
function inCfb_(u) {
  var n = u.length;
  var u16 = function (i) { return u[i] | (u[i + 1] << 8); };
  var u32 = function (i) { return (u[i] | (u[i + 1] << 8) | (u[i + 2] << 16)) + u[i + 3] * 16777216; };
  if (inMagic_(u) !== 'CFB' || u16(28) !== 0xfffe) return null;
  var shift = u16(30);
  if (!((u16(26) === 3 && shift === 9) || (u16(26) === 4 && shift === 12)) || u16(32) !== 6) return null;
  var ss = 1 << shift;
  var sectors = Math.floor((n - ss) / ss) + (((n - ss) % ss) ? 1 : 0);
  var at = function (k) { return (k + 1) * ss; };
  var END = 0xfffffffe;
  // the FAT, from the 109 header entries of the DIFAT and its chain of DIFAT sectors
  var fatSecs = [];
  for (var i = 0; i < 109; i++) {
    var v = u32(76 + i * 4);
    if (v < sectors) fatSecs.push(v);
  }
  var dif = u32(68);
  for (var g = 0; dif < sectors && g < sectors; g++) {
    for (i = 0; i < ss / 4 - 1; i++) {
      v = u32(at(dif) + i * 4);
      if (v < sectors) fatSecs.push(v);
    }
    dif = u32(at(dif) + ss - 4);
  }
  if (fatSecs.length !== u32(44) || fatSecs.length === 0) return null;
  var fat = [];
  fatSecs.forEach(function (s) {
    for (var j = 0; j < ss / 4; j++) fat.push(at(s) + j * 4 + 4 <= n ? u32(at(s) + j * 4) : END);
  });
  function chain(start, table, limit) {
    var out = [];
    for (var k = start; k !== END; k = table[k]) {
      if (k >= limit || out.length >= limit) return null;
      out.push(k);
    }
    return out;
  }
  function read(start, size) {
    var secs = chain(start, fat, sectors);
    if (!secs || secs.length * ss < size) return null;
    var out = new Uint8Array(size);
    for (var k = 0, o = 0; o < size; k++) {
      var take = Math.min(ss, size - o);
      if (at(secs[k]) + take > n) return null;
      out.set(u.subarray(at(secs[k]), at(secs[k]) + take), o);
      o += take;
    }
    return out;
  }
  var dirSecs = chain(u32(48), fat, sectors);
  if (!dirSecs || !dirSecs.length) return null;
  var dir = [];
  dirSecs.forEach(function (s) {
    for (var off = at(s); off + 128 <= at(s) + ss && off + 128 <= n; off += 128) {
      var nlen = u16(off + 64);
      var type = u[off + 66];
      var name = '';
      if (nlen >= 2 && nlen <= 64 && !(nlen % 2)) {
        for (var c = 0; c < nlen - 2; c += 2) name += String.fromCharCode(u16(off + c));
      }
      dir.push({ name: name.toLowerCase(), type: type, left: u32(off + 68), right: u32(off + 72), child: u32(off + 76),
                 start: u32(off + 116), size: u32(off + 120), high: u32(off + 124) });
    }
  });
  if (!dir.length || dir[0].type !== 5) return null;
  var names = dir.filter(function (d) { return d.type === 1 || d.type === 2; }).map(function (d) { return d.name; });
  // the root's direct children: its child's red-black tree, walked once each
  var top = {};
  var stack = [dir[0].child];
  var visited = {};
  while (stack.length) {
    var id = stack.pop();
    if (id >= dir.length || visited[id]) continue;
    visited[id] = true;
    var d = dir[id];
    if (d.type === 1 || d.type === 2) top[d.name] = d;
    stack.push(d.left, d.right);
  }
  var cutoff = u32(56);
  var mini = null;
  function stream(name) {
    var d = top[name];
    if (!d || d.type !== 2 || d.high !== 0 || d.size > n) return null;
    if (d.size >= cutoff) return read(d.start, d.size);
    if (!mini) {
      var root = dir[0];
      var data = read(root.start, root.size);
      var mfat = read(u32(60), u32(64) * ss);
      if (!data || (u32(64) && !mfat)) return null;
      var table = [];
      for (var j = 0; mfat && j + 4 <= mfat.length; j += 4) {
        table.push((mfat[j] | (mfat[j + 1] << 8) | (mfat[j + 2] << 16)) + mfat[j + 3] * 16777216);
      }
      mini = { data: data, table: table };
    }
    var secs = chain(d.start, mini.table, mini.table.length);
    if (!secs || secs.length * 64 < d.size) return null;
    var out = new Uint8Array(d.size);
    for (var k = 0, o = 0; o < d.size; k++) {
      var take = Math.min(64, d.size - o);
      if (secs[k] * 64 + take > mini.data.length) return null;
      out.set(mini.data.subarray(secs[k] * 64, secs[k] * 64 + take), o);
      o += take;
    }
    return out;
  }
  return { names: names, top: Object.keys(top), stream: stream };
}

// ------------------------------------------------------------------------------------------ Word
// R1A2-REV-013: the format is read from the bytes, not from the media type. A compound file must be a Word document
// (a WordDocument stream); its macro project is a VBA storage or stream anywhere in it. An OOXML package must declare
// a Word main part in [Content_Types].xml; a macro project is a vbaProject or vbaData part, or a macro-enabled
// content type. A file whose bytes are not the format its type says, or that cannot be read as it, is MACRO_SUSPECT:
// treated as holding a macro (the MACRO_PRESENT exception), text only. Nothing is run.
function inInspect_(ctx, job, it) {
  var w = inWordMacro_(inU8_(inCopyBytes_(ctx, it)), it.media_type);
  return inClose_(ctx, job, it, 'HOST_PATH', 'TEXT_ONLY', w.suspect ? 'MACRO_SUSPECT' : null,
                  { members: 0, skipped: 0, macro: w.macro || w.suspect });
}

function inWordMacro_(u, mediaType) {
  var magic = inMagic_(u);
  var SUSPECT = { macro: false, suspect: true };
  var VBA = /^(macros|vba|_vba_project|_vba_project_cur|project|projectwm)$/;
  if (mediaType === 'application/msword') {
    if (magic !== 'CFB') return SUSPECT;
    var c = inCfb_(u);
    if (!c || c.top.indexOf('worddocument') < 0) return SUSPECT;
    return { macro: c.names.some(function (x) { return VBA.test(x); }), suspect: false };
  }
  if (magic !== 'ZIP') return SUSPECT;
  var z = inZipRead_(u, function (name) { return name === '[Content_Types].xml'; });
  if (z.why) return SUSPECT;
  var types = z.entries.filter(function (e) { return e.name === '[Content_Types].xml'; })[0];
  if (!types) return SUSPECT;
  var ct = inUtf8Strict_(types.data);
  if (ct === null || !/wordprocessingml\.document\.main\+xml|ms-word\.document\.macroEnabled\.main\+xml/.test(ct)) {
    return SUSPECT;
  }
  var macro = /macroEnabled|vbaProject|vbaData/i.test(ct)
    || z.entries.some(function (e) { return /(^|\/)(vbaProject\.bin|vbaData\.xml)$/i.test(e.name); });
  return { macro: macro, suspect: false };
}

// ------------------------------------------------------------------------------------------ workbooks
// R1A2-REV-006: a workbook is read before Drive converts it, and goes to the host path unless it is one visible sheet
// of stored values: formulas are never evaluated by a conversion (FSD 1.0 Annex B FU-3), external references and data
// connections never followed, hidden sheets never dropped silently. The reason, or null:
//   MULTI_SHEET, FORMULA, EXTERNAL_LINK, HIDDEN_SHEET, MACRO, ENCRYPTED, LEGACY_FORMAT, FORMAT_MISMATCH, UNREADABLE.
function inWorkbookCheck_(u, mediaType) {
  var magic = inMagic_(u);
  var want = mediaType === 'application/vnd.ms-excel' ? 'CFB' : 'ZIP';
  if (magic !== want) return magic ? 'FORMAT_MISMATCH' : 'UNREADABLE';
  return magic === 'ZIP' ? inXlsxCheck_(u) : inXlsCheck_(u);
}

// REL-R1-REV-004: an element by its local name under any namespace prefix. An XML prefix is any NCName (letters,
// digits, '.', '-', '_' and non-ASCII letters), so the prefix is every run of name characters before one colon, not \w+.
// The tail after the name defaults to a word boundary; a name that does not end there is another element.
function inXmlTag_(local, tail, flags, after) {
  return new RegExp('<(?:[^\\s<>\\/:!?="\']+:)?' + local + (after || '(?![\\w.\\-:])') + (tail || ''), flags || '');
}

// REL-R1-VER-002: XML text or an attribute value with its entity and character references decoded (&amp; &lt; &gt;
// &quot; &apos;, &#NN; and &#xHH;), or null when a reference is malformed, unknown or not a valid XML character, so
// that the caller fails closed.
function inXmlDecode_(v) {
  var bad = false;
  var named = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
  var out = v.replace(/&([^;&\s]{0,12});?/g, function (m, ref) {
    if (m.charAt(m.length - 1) !== ';') { bad = true; return ''; }
    if (Object.prototype.hasOwnProperty.call(named, ref)) return named[ref];
    var n = /^#[0-9]{1,7}$/.test(ref) ? parseInt(ref.slice(1), 10)
      : /^#x[0-9A-Fa-f]{1,6}$/.test(ref) ? parseInt(ref.slice(2), 16) : -1;
    if (n === 0x9 || n === 0xa || n === 0xd || (n >= 0x20 && n <= 0xd7ff) || (n >= 0xe000 && n <= 0xfffd)
        || (n >= 0x10000 && n <= 0x10ffff)) return String.fromCodePoint(n);
    bad = true;
    return '';
  });
  return bad ? null : out;
}

// REL-R1-VER-002: a sheet element is visible only when it has no state attribute, or every attribute whose local name
// is state decodes to exactly "visible"; anything else (hidden, veryHidden in any encoding, a malformed value) is hidden
function inSheetHidden_(tag) {
  var re = /\s([^\s=<>\/"']+)\s*=\s*("([^"]*)"|'([^']*)')/g;
  var m;
  while ((m = re.exec(tag)) !== null) {
    var name = m[1];
    var local = name.slice(name.lastIndexOf(':') + 1);
    if (/^xmlns(:|$)/.test(name) || inXmlDecode_(local) !== 'state') continue;
    var value = inXmlDecode_(m[3] !== undefined ? m[3] : m[4]);
    if (value === null || value.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '') !== 'visible') return true;
  }
  return false;
}

function inXlsxCheck_(u) {
  var z = inZipRead_(u, function (name) {
    return name === '[Content_Types].xml' || name === 'xl/workbook.xml' || /^xl\/worksheets\/[^\/]+\.xml$/.test(name);
  });
  if (z.why) return 'UNREADABLE';
  var text = {};
  for (var i = 0; i < z.entries.length; i++) {
    var e = z.entries[i];
    if (e.data) {
      text[e.name] = inUtf8Strict_(e.data);
      if (text[e.name] === null) return 'UNREADABLE';
    }
  }
  var names = z.entries.map(function (x) { return x.name; });
  if (text['[Content_Types].xml'] === undefined || text['xl/workbook.xml'] === undefined) return 'UNREADABLE';
  if (/macroEnabled|vbaProject/i.test(text['[Content_Types].xml'])
      || names.some(function (x) { return /(^|\/)vbaProject\.bin$/i.test(x); })) return 'MACRO';
  var wb = text['xl/workbook.xml'];
  if (names.some(function (x) { return /^xl\/(externalLinks|queryTables)\/|^xl\/connections\.xml$/i.test(x); })
      || inXmlTag_('externalReferences').test(wb)
      || (wb.match(inXmlTag_('definedName', '[^>]*>([^<]*)', 'g')) || []).some(function (d) {
        var body = inXmlDecode_(d.slice(d.indexOf('>') + 1));  // REL-R1-VER-002: a reference written as &#91; too
        return body === null || body.indexOf('[') >= 0;
      })) {
    return 'EXTERNAL_LINK';
  }
  // the whole start tag: an attribute value may hold '>' (REL-R1-VER-002)
  var sheets = wb.match(inXmlTag_('sheet', '(?:[^>"\']|"[^"]*"|\'[^\']*\')*>', 'g')) || [];
  if (sheets.some(inSheetHidden_)) return 'HIDDEN_SHEET';
  if (names.indexOf('xl/calcChain.xml') >= 0) return 'FORMULA';
  var ws = names.filter(function (x) { return /^xl\/worksheets\/[^\/]+\.xml$/.test(x); });
  if (ws.some(function (x) { return inXmlTag_('f', '', '', '[\\s>\\/]').test(text[x]); })) return 'FORMULA';
  if (sheets.length > 1 || ws.length > 1) return 'MULTI_SHEET';
  if (sheets.length !== 1 || ws.length !== 1) return 'UNREADABLE';
  return null;
}

// a BIFF8 workbook (XLS): its Workbook stream's records
function inXlsCheck_(u) {
  var c = inCfb_(u);
  if (!c) return 'UNREADABLE';
  if (c.top.indexOf('encryptioninfo') >= 0) return 'ENCRYPTED';
  if (c.names.indexOf('_vba_project_cur') >= 0 || c.names.indexOf('vba') >= 0) return 'MACRO';
  if (c.top.indexOf('workbook') < 0) return c.top.indexOf('book') >= 0 ? 'LEGACY_FORMAT' : 'UNREADABLE';
  var s = c.stream('workbook');
  if (!s || s.length < 8) return 'UNREADABLE';
  var sheets = 0;
  var why = null;
  for (var p = 0; p + 4 <= s.length;) {
    var type = s[p] | (s[p + 1] << 8);
    var len = s[p + 2] | (s[p + 3] << 8);
    var d = p + 4;
    if (d + len > s.length) return 'UNREADABLE';
    if (p === 0 && (type !== 0x0809 || len < 4 || (s[d] | (s[d + 1] << 8)) !== 0x0600)) return 'LEGACY_FORMAT';
    if (type === 0x002f) return 'ENCRYPTED';                                     // FILEPASS
    if (type === 0x01ae && len >= 4 && !((s[d + 2] === 1 && s[d + 3] === 4) || (s[d + 2] === 1 && s[d + 3] === 0x3a))) {
      why = why || 'EXTERNAL_LINK';                                              // SUPBOOK other than this workbook
    }
    if (type === 0x0085 && len >= 6) {                                           // BOUNDSHEET
      if ((s[d + 4] & 3) !== 0) why = why || 'HIDDEN_SHEET';
      sheets += 1;
    }
    if (type === 0x0006 || type === 0x0221 || type === 0x04bc || type === 0x0236) why = why || 'FORMULA';
    p = d + len;
  }
  if (why) return why;
  if (sheets > 1) return 'MULTI_SHEET';
  return sheets === 1 ? null : 'UNREADABLE';
}

// ------------------------------------------------------------------------------------------ SRC-009
// The files directly in a common parent of this company's Inbox root, outside every current root: UNASSIGNED.
function inUnassigned_(ctx, roots, job, res) {
  roots.common_parents.forEach(function (p) {
    if (p.roots.indexOf(job.inbox) < 0) return;
    inList_(p.folder_id, null).forEach(function (x) {
      if (x.mimeType === TFAI_IN.FOLDER || roots.inventory.indexOf(x.id) >= 0 || !TFAI_IN.ID_RE.test(x.id)) return;
      inCall_(ctx, 'agent_report_exception', { company_id: job.cid, request_id: job.req.request_id,
        code: 'UNASSIGNED', file_id: x.id, name: String(x.name || ''), detail: { parent_id: p.folder_id } }, job.cid);
      res.reports += 1;
    });
  });
}

// ------------------------------------------------------------------------------------------ Drive listing
// The direct children of a folder, not trashed, oldest first; with props, only those carrying every appProperty; with
// folders, only the folders.
function inList_(folderId, props, folders) {
  if (!TFAI_IN.ID_RE.test(String(folderId))) throw err_('E-VERIFY-CHAIN', 'not a Drive id');
  var q = "'" + folderId + "' in parents and trashed = false";
  (props || []).forEach(function (kv) {
    if (!TFAI_IN.REV_RE.test(kv[1])) throw err_('E-VERIFY-METADATA', 'appProperty value');
    q += " and appProperties has { key='" + kv[0] + "' and value='" + kv[1] + "' }";
  });
  if (folders) q += " and mimeType = '" + TFAI_IN.FOLDER + "'";
  var out = [];
  var token = null;
  do {
    var page = Drive.Files.list({ q: q, fields: TFAI_IN.LIST, pageSize: 100, orderBy: 'createdTime',
                                  pageToken: token || undefined });
    (page.files || []).forEach(function (x) { out.push(x); });
    token = page.nextPageToken || null;
  } while (token);
  return out;
}

// ------------------------------------------------------------------------------------------ signed calls (FU-1)
// As backup.js k3_, with the company header of a company-scope tool (X-TFAI-Company = the body's company_id).
// raw: the answer may be a file (an attachment from Outlook, desk.js); then its bytes are returned
function inCall_(ctx, method, body, company, raw) {
  var bytes = utf8_(JSON.stringify(body));
  var ts = String(Math.floor(Date.now() / 1000));
  var nonce = Utilities.getUuid().replace(/-/g, '').toLowerCase();
  var sts = ['TFAI-AGENT-1', method, ctx.cred.agentId, company, ts, nonce, hex_(sha256_(bytes))].join('\n');
  var sig = hex_(Utilities.computeHmacSha256Signature(utf8_(sts), ctx.cred.key));
  var resp;
  try {
    resp = UrlFetchApp.fetch(ctx.url + '/agent/v1/' + method, {
      method: 'post', contentType: 'application/json', payload: bytes,
      headers: { 'X-TFAI-Agent-Id': ctx.cred.agentId, 'X-TFAI-Company': company, 'X-TFAI-Timestamp': ts,
                 'X-TFAI-Nonce': nonce, 'X-TFAI-Signature': sig },
      muteHttpExceptions: true, followRedirects: false,
    });
  } catch (e) {
    throw err_('E-K4-K2-RESPONSE', method + ' not answered');  // the run fails; the next run resumes (FU-2)
  }
  var status = resp.getResponseCode();
  if (raw && status === 200) {
    var heads = resp.getHeaders() || {};
    var type = Object.keys(heads).filter(function (h) { return h.toLowerCase() === 'content-type'; }).map(function (h) { return String(heads[h]); })[0] || '';
    if (/^application\/octet-stream\b/i.test(type)) return resp.getContent();
  }
  var res;
  try {
    res = JSON.parse(resp.getContentText());
  } catch (e) {
    throw err_('E-K4-K2-RESPONSE', method + ' answered HTTP ' + status + ' without JSON');
  }
  if (!res || res.ok !== true) {
    var code = res && typeof res.code === 'string' ? res.code : 'E-K4-K2-RESPONSE';
    throw err_(status >= 500 && !(res && res.code) ? 'E-K4-K2-RESPONSE' : code, method + ' HTTP ' + status);
  }
  return res.result;
}

function inProgress_(ctx, req, items, runState, folders) {
  var body = { company_id: req.company_id, request_id: req.request_id, items: items };
  if (folders) body.folders = folders;
  if (runState) body.run_state = runState;
  return inCall_(ctx, 'agent_intake_progress', body, req.company_id);
}

// ------------------------------------------------------------------------------------------ helpers
function inContext_(kind) {
  var props = PropertiesService.getScriptProperties();
  var url = String(props.getProperty('TFAI_K2_URL') || '').trim().replace(/\/+$/, '');
  if (!/^https:\/\/[A-Za-z0-9.-]+(:[0-9]+)?$/.test(url)) {
    throw err_('E-K4-SETUP', 'TFAI_K2_URL must be https://<worker host> without a path');
  }
  var digest = String(props.getProperty('TFAI_IN_RELEASE_DIGEST') || '').trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(digest)) {
    throw err_('E-K4-SETUP', 'TFAI_IN_RELEASE_DIGEST must be the SHA-256 of intake.js as released');
  }
  return {
    kind: kind, props: props, url: url, cred: parseCode_(props.getProperty('TFAI_AGENT_CODE')), digest: digest,
    budget: intProp_(props, 'TFAI_IN_BUDGET_MS', TFAI_IN.BUDGET_MS, 0, TFAI_IN.BUDGET_MS),
    start: Date.now(), parents: {}, worked: {},
  };
}

function inLeft_(ctx) {
  return ctx.budget - (Date.now() - ctx.start);
}

function inNow_() {
  return new Date(Date.now()).toISOString();
}

function inMd5_(bytes) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, bytes);
}

// the run's summary: counts and codes only, no file names
function inRecord_(props, res) {
  var copy = JSON.parse(JSON.stringify(res));
  copy.at = inNow_();
  copy.version = TFAI_IN.VERSION;
  props.setProperty('TFAI_IN_LAST', JSON.stringify(copy));
  console.log(JSON.stringify(copy));
}
