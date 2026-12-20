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
  ROUNDS: 3,                  // end-of-run rechecks
  FOLDER: 'application/vnd.google-apps.folder',
  NATIVE_PREFIX: 'application/vnd.google-apps.',
  // the types K3 accepts (tfai_intake_media_ok), mirrored to avoid copying another type; K3 decides
  MEDIA: ['application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'text/html', 'message/rfc822',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
    'application/vnd.ms-word.document.macroEnabled.12'],
  KINDS: {
    'application/vnd.google-apps.document': [
      { kind: 'PDF', mime: 'application/pdf', ext: 'pdf' },
      { kind: 'DOCX', mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', ext: 'docx' }],
    'application/vnd.google-apps.spreadsheet': [
      { kind: 'XLSX', mime: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', ext: 'xlsx' }],
  },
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
    var reqs = inCall_(ctx, 'agent_run_requests', {}, '-').requests;
    var fresh = reqs.filter(function (r) { return !done[r.request_id]; });
    var roots = inCall_(ctx, 'agent_roots', {}, '-');
    if (round === 0) roots = inRootRequests_(ctx, roots, out);
    if (!fresh.length) break;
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
    start: Date.now(), parents: {},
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
