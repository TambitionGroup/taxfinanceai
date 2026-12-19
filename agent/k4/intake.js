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
 *            spreadsheet is converted by Drive to CSV, a Word file is inspected for a macro project; see inWork_.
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
  ROUNDS: 6,                  // end-of-run rechecks (a nested container is read in a later round)
  FOLDER: 'application/vnd.google-apps.folder',
  NATIVE_PREFIX: 'application/vnd.google-apps.',
  // the types K3 accepts (tfai_intake_media_ok), mirrored to avoid copying another type; K3 decides
  MEDIA: ['application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'text/html', 'message/rfc822',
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
         txt: 'text/plain', htm: 'text/html', html: 'text/html', eml: 'message/rfc822',
         xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', xls: 'application/vnd.ms-excel',
         docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', doc: 'application/msword',
         docm: 'application/vnd.ms-word.document.macroEnabled.12', zip: 'application/zip' },
  SHEET: 'application/vnd.google-apps.spreadsheet',
  ZIP_MEMBERS: 500,           // FSD 1.0 FU-25 (1): a ZIP holds at most 500 members and 50 MiB (K3 checks again)
  ZIP_BYTES: 52428800,
  EML_PARTS: 100,             // an e-mail: at most 100 parts nested at most 5 deep
  EML_DEPTH: 5,
  TEXT_PARSER: 'TEXT@1',
  ZIP_METHOD: 'ZIP@1',
  EML_METHOD: 'MIME@1',
  CONVERT_METHOD: 'DRIVE@1',
  EXPORT_URL: 'https://www.googleapis.com/drive/v3/files/',
  META: 'id,name,mimeType,size,headRevisionId,md5Checksum,trashed,parents,driveId',
  NATIVE_META: 'id,name,mimeType,version,modifiedTime,trashed,parents,driveId',
  LIST: 'nextPageToken,files(id,name,mimeType,size,headRevisionId,version)',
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
    out.kind = kind;
    if (out.outcome === 'PARTIAL') {
      out.follow_up = inFollow_(props);
    } else {
      props.setProperty('TFAI_IN_FOLLOWS', '0');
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
           chain: parents.length === 1 ? inChain_(ctx, parents[0]) : parents.slice() };
}

function inChains_(ctx, inventory) {
  var out = {};
  inventory.forEach(function (id) {
    var x = Drive.Files.get(id, { fields: 'id,parents' });
    var parents = x.parents || [];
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
function inRequest_(ctx, roots, req) {
  var res = { request_id: req.request_id, scope: req.scope, listed: 0, registered: 0, already: 0, rejected: 0,
              retry: 0, failed: 0, skipped: 0, reports: 0, codes: [], state: null };
  var co = null;
  roots.companies.forEach(function (c) { if (c.company_id === req.company_id) co = c; });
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
  // INBOX, and YEARLY:<year> (its window is R1b, WP-04): the direct children of the Inbox root
  var files = inList_(job.inbox, null).filter(function (f) { return f.mimeType !== TFAI_IN.FOLDER; });
  var items = [];
  files.forEach(function (f) {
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
      return { file_id: f.id, revision: f.revision, kind: f.native ? 'NATIVE' : 'FILE', name: String(f.name || ''),
               step: 'LISTED', state: 'PENDING' };
    }), 'RUNNING');
    var states = {};
    p.items.forEach(function (it) { states[it.file_id + '\n' + it.revision] = it.state; });
    batch.forEach(function (f) {
      var s = states[f.id + '\n' + f.revision];
      if (s === 'PENDING' || s === 'FAILED') todo.push(f); else res.skipped += 1;  // registered at this revision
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
  res.state = inProgress_(ctx, req, [], 'DONE').request.state;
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
  var copyId = inCopyOf_(ctx, job, f.id, m1, res);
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

// Step 2: the copy made for (file, revision), found by appProperties; else a server-side copy with them.
function inCopyOf_(ctx, job, fileId, m1, res) {
  var found = inList_(job.processed, [['tfai_src', fileId], ['tfai_rev', m1.head_revision]]);
  if (found.length > 1) {
    inCall_(ctx, 'agent_report_exception', { company_id: job.cid, request_id: job.req.request_id,
      code: 'COPY_DUPLICATES', file_id: fileId, name: m1.name,
      detail: { used: found[0].id, others: found.slice(1).map(function (x) { return x.id; }) } }, job.cid);
    res.reports += 1;
  }
  if (found.length) return found[0].id;  // the oldest (listed by createdTime)
  var made = Drive.Files.copy({ name: m1.name, parents: [job.processed],
                                appProperties: { tfai_src: fileId, tfai_rev: m1.head_revision } },
                              fileId, { fields: 'id' });
  return made.id;
}

// M1 / M2 of a file: Drive's metadata and its complete parent chain; null when the file cannot be read
function inMeta_(ctx, id) {
  var x;
  try {
    x = Drive.Files.get(id, { fields: TFAI_IN.META });
  } catch (e) {
    return null;
  }
  var parents = x.parents || [];
  var m = { name: String(x.name || ''), head_revision: String(x.headRevisionId || ''), size: String(x.size || '0'),
            mime_type: String(x.mimeType || ''), trashed: x.trashed ? 'true' : 'false',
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
  inList_(job.processed, [['tfai_src', n.file_id], ['tfai_ver', String(n.version)]]).forEach(function (x) {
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
    var made = Drive.Files.create({ name: n.name + '.' + k.ext, parents: [job.processed], mimeType: k.mime,
                                    appProperties: { tfai_src: n.file_id, tfai_ver: String(n.version),
                                                     tfai_kind: k.kind } },
                                  Utilities.newBlob(bytes, k.mime, n.name + '.' + k.ext), { fields: 'id' });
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
  var found = inList_(job.processed, [['tfai_dsrc', it.source_id], ['tfai_dpath', tag]]);
  var fid;
  if (found.length) {
    fid = found[0].id;
  } else {
    fid = Drive.Files.create({ name: d.name, parents: [job.processed], mimeType: d.mime,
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
function inZip_(ctx, job, it) {
  var bytes = inCopyBytes_(ctx, it);
  var dir = inZipDir_(bytes);
  if (!dir) return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', 'FORMAT');
  var files = dir.filter(function (e) { return !e.dir; });
  var total = 0;
  var why = null;
  files.forEach(function (e) {
    total += e.usize;
    if (e.flags & 1) why = why || 'ENCRYPTED';
    if (e.method !== 0 && e.method !== 8) why = why || 'METHOD';
    if (e.usize > TFAI_IN.MAX_SIZE) why = why || 'MEMBER_SIZE';
  });
  if (files.length > TFAI_IN.ZIP_MEMBERS) why = why || 'MEMBERS';
  if (total > TFAI_IN.ZIP_BYTES) why = why || 'SIZE';
  if (why) return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', why);
  var blobs;
  try {
    blobs = Utilities.unzip(Utilities.newBlob(bytes, 'application/zip', 'container.zip'));
  } catch (e) {
    return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', 'FORMAT');
  }
  var byName = {};
  blobs.forEach(function (b) { byName[b.getName()] = b; });
  var counts = { members: 0, skipped: 0, codes: [] };
  for (var i = 0; i < files.length; i++) {
    var e = files[i];
    var mime = inMimeOf_(e.name);
    var blob = byName[e.name];
    if (!mime || !blob) {
      counts.skipped += 1;  // a type K3 does not accept, or a member the archive did not yield
      continue;
    }
    var data = blob.getBytes();
    if (data.length !== e.usize) {
      if (counts.members === 0) return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', 'FORMAT');
      counts.skipped += 1;
      continue;
    }
    try {
      inDerived_(ctx, job, it, { method: 'ZIP_MEMBER', version: TFAI_IN.ZIP_METHOD, path: e.name,
                                 name: inBaseName_(e.name), mime: mime, bytes: data }, counts);
    } catch (x) {
      // the nesting bound: an archive too deep takes no member (FU-25 (1)); refused whole when nothing came from it
      if (x.code === 'E-CONTAINER-LIMIT' && counts.members === 0) {
        return inClose_(ctx, job, it, 'REFUSED', 'CONTAINER_LIMIT', 'DEPTH');
      }
      if (x.code === 'E-CONTAINER-LIMIT') {
        counts.skipped += 1;
        counts.codes.push(x.code);
        continue;
      }
      throw x;
    }
  }
  return inClose_(ctx, job, it, 'EXPANDED', null, counts.skipped ? 'SKIPPED' : null, counts);
}

// The central directory of a ZIP archive: [{name, flags, method, csize, usize, dir}], or null when it cannot be read
// (no end record, ZIP64, entries outside the archive). Read before anything is decompressed.
function inZipDir_(bytes) {
  var n = bytes.length;
  var u16 = function (i) { return (bytes[i] & 255) | ((bytes[i + 1] & 255) << 8); };
  var u32 = function (i) { return (u16(i) + u16(i + 2) * 65536); };
  var e = -1;
  for (var k = n - 22; k >= 0 && k >= n - 65557; k--) {
    if (u32(k) === 0x06054b50) { e = k; break; }
  }
  if (e < 0) return null;
  var count = u16(e + 10);
  var size = u32(e + 12);
  var off = u32(e + 16);
  if (count === 0xffff || off === 0xffffffff || off + size > e) return null;
  var out = [];
  var p = off;
  for (var i = 0; i < count; i++) {
    if (p + 46 > e || u32(p) !== 0x02014b50) return null;
    var nl = u16(p + 28);
    var end = p + 46 + nl + u16(p + 30) + u16(p + 32);
    if (end > e || nl < 1) return null;
    var name = Utilities.newBlob(bytes.slice(p + 46, p + 46 + nl)).getDataAsString('UTF-8');
    out.push({ name: name, flags: u16(p + 8), method: u16(p + 10), csize: u32(p + 20), usize: u32(p + 24),
               dir: /\/$/.test(name) });
    p = end;
  }
  return out;
}

// ------------------------------------------------------------------------------------------ e-mail
function inEml_(ctx, job, it) {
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
    inDerived_(ctx, job, it, { method: 'EML_HTML_PDF', version: TFAI_IN.EML_METHOD, path: html.path + '/body.pdf',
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

// The HTML of an e-mail made inert before Google prints it: no script, style, frame, form, embedded object or image,
// no event handler, no link or other reference that could be fetched (a remote image is a read receipt).
function inSanitize_(html) {
  var s = String(html).replace(/<!--[\s\S]*?-->/g, '');
  s = s.replace(/<(script|style|iframe|object|embed|applet|noscript|template|svg|math|title|head)\b[\s\S]*?<\/\1\s*>/gi, '');
  s = s.replace(/<\/?(script|style|iframe|frame|frameset|object|embed|applet|link|meta|base|form|input|button|select|textarea|img|picture|video|audio|source|track|svg|math|html|head|body)\b[^>]*>/gi, '');
  s = s.replace(/\s(on[a-z]+|style|src|srcset|href|background|action|formaction|xlink:href|poster|lowsrc|dynsrc|data|cite|longdesc|usemap|ping)\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/gi, '');
  return '<!DOCTYPE html><html><head><meta charset="utf-8"></head><body>' + s + '</body></html>';
}

// ------------------------------------------------------------------------------------------ spreadsheet
function inConvert_(ctx, job, it) {
  var counts = { members: 0, skipped: 0, codes: [] };
  var path = 'sheet-1.csv';
  var known = inCall_(ctx, 'agent_derived_register', { company_id: job.cid, parent_source_id: it.source_id,
                                                       method: 'DRIVE_CONVERT_CSV', path: path }, job.cid);
  if (known.outcome !== 'NONE') return inClose_(ctx, job, it, 'EXPANDED', null, null, { members: 1, skipped: 0 });
  inCopyMeta_(ctx, it);  // the custody copy is the one K3 holds
  var conv = inList_(job.processed, [['tfai_conv', it.source_id]]);
  var sheet;
  if (conv.length) {
    sheet = conv[0].id;
  } else {
    try {
      sheet = Drive.Files.copy({ name: inBaseName_(it.name) + ' (converted)', parents: [job.processed],
                                 mimeType: TFAI_IN.SHEET, appProperties: { tfai_conv: it.source_id } },
                               it.copy_file_id, { fields: 'id' }).id;
    } catch (e) {
      return inClose_(ctx, job, it, 'HOST_PATH', 'CONVERSION_FAILED', 'CONVERSION');
    }
  }
  var book;
  var csv;
  try {
    book = inZipDir_(inExport_(sheet, TFAI_IN.KINDS[TFAI_IN.SHEET][0].mime));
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

// ------------------------------------------------------------------------------------------ Word
function inInspect_(ctx, job, it) {
  var bytes = inCopyBytes_(ctx, it);
  var macro = it.media_type === 'application/vnd.ms-word.document.macroEnabled.12';
  if (it.media_type === 'application/msword') {
    macro = macro || inHasVba_(bytes);
  } else {
    var dir = inZipDir_(bytes);
    macro = macro || !!(dir && dir.some(function (e) { return /(^|\/)(vbaProject\.bin|vbaData\.xml)$/i.test(e.name); }));
  }
  return inClose_(ctx, job, it, 'HOST_PATH', 'TEXT_ONLY', null, { members: 0, skipped: 0, macro: macro });
}

// a Word 97-2003 file with a macro project: the compound file names its VBA storage in UTF-16
function inHasVba_(bytes) {
  var bin = inBinary_(bytes);
  return ['_VBA_PROJECT', 'Macros'].some(function (w) {
    return bin.indexOf(w.split('').join('\u0000') + '\u0000') >= 0;
  });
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
// The direct children of a folder, not trashed, oldest first; with props, only those carrying every appProperty.
function inList_(folderId, props) {
  if (!TFAI_IN.ID_RE.test(String(folderId))) throw err_('E-VERIFY-CHAIN', 'not a Drive id');
  var q = "'" + folderId + "' in parents and trashed = false";
  (props || []).forEach(function (kv) {
    if (!TFAI_IN.REV_RE.test(kv[1])) throw err_('E-VERIFY-METADATA', 'appProperty value');
    q += " and appProperties has { key='" + kv[0] + "' and value='" + kv[1] + "' }";
  });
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
function inCall_(ctx, method, body, company) {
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

function inProgress_(ctx, req, items, runState) {
  var body = { company_id: req.company_id, request_id: req.request_id, items: items };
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
