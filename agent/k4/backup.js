/**
 * TaxFinanceAI K4, backup module (Google Apps Script, V8 runtime). WP-09a increment C.
 *
 * Runs in the Owner's Google account (TFAI-BDR-S3-001 §§2 to 5; FSD 1.0 FU-1, FU-7; OD-055). One run per night (a
 * daily time trigger) and its continuations:
 *
 *   1. ask K3 for the staged set and the retention decision (agent_backup_manifest with set_id null);
 *   2. resume this agent's open set: re-check the files already in Drive, fetch and write only the missing ones;
 *   3. re-verify a COMPLETE set in Drive (folder, marker, manifest hash, strict file list, Drive sha256Checksum of
 *      every part) and only then ask K3 to release its staging copy (agent_backup_release);
 *   5-8. begin a new set (K3 skips a night without a business change), write every part to
 *      TFAI-Backups/<set_id>/<set_id>.<table>.<nnnnn>.pgp and re-read it, then the manifest, then the completion
 *      marker last, verify the folder and report to K3 (agent_backup_complete);
 *   9. retention: for each set K3 names, check that the folder is that set (marker and manifest hash), have K3 authorize
 *      and log the pruning (agent_backup_prune; FU-7), move the folder to the Drive trash (recoverable for 30 days),
 *      then report the trash step (agent_backup_prune, trashed true), which K3 records as the pruning. A set K3
 *      names as authorized was left half done (a Drive fault, a lost answer): its folder is trashed now, or found in
 *      the trash, and the trash step reported;
 *  10. the Daily Log (WP-09a increment D3; FSD FU-33 (b) step 7): the reset log's entries K3 queued for the Owner's
 *      Daily Log (agent_daily_log_next), each appended at the end of the Google Doc named by the Script Property
 *      TFAI_DAILY_LOG_DOC after its marker line, unless that marker is already in the document, then acknowledged
 *      (agent_daily_log_ack). A lost acknowledgement appends nothing twice. Without the property the entries wait in
 *      K3, and the web status page shows them. tfaiDailyLogNow does the same step at once.
 *  11. the desk (WP-12, desk.js, when that file is in the project): the folders, log lines and reports no wake-up has
 *      brought along during the day.
 *
 * Every call is signed as FSD FU-1 "Canonical signed bytes" defines and goes to the Worker's backup module
 * (POST <K2>/agent/v1/<tool>). The registration code (TFAI-AGENT-1.<agent id>.<key>) is kept in Script Properties
 * (FU-1 step 2) and is never logged. K4 decides nothing about which set to keep: K3 does (tfai_bk.retention).
 *
 * Deletion (NFR-013): K4 never deletes a file forever. It moves to the trash only (a) a damaged or duplicate copy of a
 * file of the open set it is writing, before writing it again (writeFile_), and (b) the folder of a set whose pruning
 * K3 has authorized and logged (trashSet_). Folders K3 does not name, unfinished folders and everything outside
 * TFAI-Backups are never touched.
 *
 * K4 only appends to the Daily Log: it never edits, moves or removes a paragraph of it.
 *
 * Setup (docs/runbook/TFAI_K4_Backup_Setup.md): Script Properties TFAI_K2_URL (https://<worker host>, no path) and
 * TFAI_AGENT_CODE (the registration code shown once), then run tfaiBackupSetup once; for step 10 also
 * TFAI_DAILY_LOG_DOC (the Daily Log's document id, kept in the Owner's account only). Synthetic data only in tests.
 */

var TFAI_BK = {
  VERSION: 'k4-backup-1',
  FOLDER: 'TFAI-Backups',
  MARKER_FORMAT: 'TFAI-BACKUP-3-COMPLETE',
  MANIFEST_FORMAT: 'TFAI-BACKUP-3',
  NIGHT: 'tfaiBackupNight',
  CONTINUE: 'tfaiBackupContinue',
  BUDGET_MS: 270000,          // of the 6-minute execution limit
  MIN_BEGIN_MS: 90000,        // a begin is not started with less time left
  CONTINUE_AFTER_MS: 60000,
  MAX_CONTINUATIONS: 12,      // within the 90 minutes of trigger time a day
  BATCH: 500,
  HOUR: 2,
  DAILY_LOG_LIMIT: 20,        // entries per run; the rest wait for the next run
  MIN_DAILY_LOG_MS: 30000,    // the Daily Log step is not started with less time left
};

// ------------------------------------------------------------------------------------------ entry points
/** Run once from the editor after setting the two Script Properties. Installs the nightly trigger. */
function tfaiBackupSetup() {
  var props = PropertiesService.getScriptProperties();
  var ctx = context_('SETUP');
  var hour = intProp_(props, 'TFAI_BK_HOUR', TFAI_BK.HOUR, 0, 23);
  var st = k3_(ctx, 'agent_backup_manifest', { set_id: null });  // proves the URL, the code and the authority
  var root = findOrCreateRoot_(props);
  deleteTriggers_(TFAI_BK.NIGHT);
  deleteTriggers_(TFAI_BK.CONTINUE);
  ScriptApp.newTrigger('tfaiBackupNight').timeBased().everyDays(1).atHour(hour).create();  // literal: scope guard
  var out = { outcome: 'SETUP', agent_id: ctx.cred.agentId, folder: root.getName(), hour: hour,
              staged: st.staged, version: TFAI_BK.VERSION };
  record_(props, out);
  return out;
}

/** The nightly trigger. */
function tfaiBackupNight() {
  return run_('NIGHT');
}

/** A one-off continuation of a night that ran out of time. */
function tfaiBackupContinue() {
  return run_('CONTINUE');
}

/** Step 10 at once: the reset log's waiting entries appended to the Owner's Daily Log (FSD FU-33 (b) step 7). */
function tfaiDailyLogNow() {
  var props = PropertiesService.getScriptProperties();
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) {
    return { outcome: 'BUSY', kind: 'DAILY_LOG' };
  }
  try {
    var res = { outcome: 'DAILY_LOG', kind: 'DAILY_LOG', daily_log: dailyLog_(context_('DAILY_LOG')) };
    record_(props, res);
    return res;
  } catch (e) {
    record_(props, { outcome: 'FAILED', kind: 'DAILY_LOG', code: e.code || 'E-K4', error: String(e.message) });
    throw e;
  } finally {
    lock.releaseLock();
  }
}

/** The last run, as recorded (for the Owner in the editor). */
function tfaiBackupLastRun() {
  var last = PropertiesService.getScriptProperties().getProperty('TFAI_BK_LAST');
  return last ? JSON.parse(last) : null;
}

// ------------------------------------------------------------------------------------------ the night
function run_(kind) {
  var props = PropertiesService.getScriptProperties();
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(1000)) {
    return { outcome: 'BUSY', kind: kind };  // another run of this script holds the lock
  }
  try {
    deleteTriggers_(TFAI_BK.CONTINUE);  // a fired continuation trigger is removed; a new one is made when needed
    var n = kind === 'CONTINUE' ? intProp_(props, 'TFAI_BK_CONTINUATIONS', 0, 0, 1000) + 1 : 0;
    props.setProperty('TFAI_BK_CONTINUATIONS', String(n));
    if (kind !== 'CONTINUE') props.deleteProperty('TFAI_BK_TONIGHT');  // a new night has made no set yet
    if (n > TFAI_BK.MAX_CONTINUATIONS) {
      throw err_('E-K4-CONTINUATIONS', 'the night needed more than ' + TFAI_BK.MAX_CONTINUATIONS + ' continuations');
    }
    var ctx = context_(kind);
    var res = cycle_(ctx);
    if (res.outcome === 'CONTINUE') {
      ScriptApp.newTrigger('tfaiBackupContinue').timeBased().after(TFAI_BK.CONTINUE_AFTER_MS).create();
    } else {
      res.daily_log = dailyLogStep_(ctx, res);  // step 10, once the night's backup has settled
      if (typeof dkStep_ === 'function') {  // step 11 (WP-12): the folders, log lines and reports still open (desk.js)
        res.desk = dkStep_(ctx);
        if (res.desk.outcome === 'FAILED') res.alerts.push({ code: 'E-K4-DESK', detail: res.desk.codes.join(' ') });
      }
    }
    res.kind = kind;
    record_(props, res);
    if (res.alerts.length) {
      // the trigger's failure notice is the Owner's alert; the work of the night is done and recorded
      var alert = err_('E-K4-ALERT', res.alerts.map(function (a) { return a.code + ' ' + (a.set_id || a.detail); })
        .join('; '));
      alert.recorded = true;
      throw alert;
    }
    return res;
  } catch (e) {
    if (!e.recorded) record_(props, { outcome: 'FAILED', kind: kind, code: e.code || 'E-K4', error: String(e.message) });
    throw e;
  } finally {
    lock.releaseLock();
  }
}

// One night makes at most one set. A set of an earlier night that is still open is finished, then the night goes on
// as BDR §4 step 2 says (release, then begin); the set begun tonight is only finished, also by a continuation, and
// its release waits for the next night's re-verification in Drive.
function cycle_(ctx) {
  var root = rootFolder_(ctx);
  var out = { outcome: null, set_id: null, released: [], written: 0, pruned: [], alerts: [] };
  for (var i = 0; i < 8; i++) {
    var staged = k3_(ctx, 'agent_backup_manifest', { set_id: null }).staged;
    if (staged && staged.state === 'COMPLETE') {
      if (staged.set_id === ctx.tonight) return settle_(ctx, root, out, 'COMPLETE', staged.set_id);
      out.released.push(release_(ctx, root, staged.set_id));
      continue;
    }
    if (staged && staged.own) {
      var up = upload_(ctx, root, staged.set_id, out);
      if (up === 'CONTINUE') return finish_(out, 'CONTINUE', staged.set_id);
      if (staged.set_id === ctx.tonight) return settle_(ctx, root, out, up, staged.set_id);
      continue;
    }
    // no staged set, or another agent's open set: begin refuses it (E-BK-OPEN-SET), or abandons it when that agent
    // was revoked
    // tonight's set is no longer staged (another agent released it, or it was abandoned): no second set tonight
    if (ctx.tonight) return settle_(ctx, root, out, 'NOT_STAGED', ctx.tonight);
    if (left_(ctx) < TFAI_BK.MIN_BEGIN_MS) return finish_(out, 'CONTINUE', null);
    var b = k3_(ctx, 'agent_backup_begin', { batch: ctx.batch });
    if (b.outcome !== 'MATERIALIZED') return settle_(ctx, root, out, b.outcome, b.set_id);  // SKIPPED_UNCHANGED
    ctx.tonight = b.set_id;
    ctx.props.setProperty('TFAI_BK_TONIGHT', b.set_id);
    var up2 = upload_(ctx, root, b.set_id, out);
    if (up2 === 'CONTINUE') return finish_(out, 'CONTINUE', b.set_id);
    return settle_(ctx, root, out, up2, b.set_id);
  }
  throw err_('E-K4-LOOP', 'the night did not settle');
}

// BDR §4 step 9, then the night's result.
function settle_(ctx, root, out, outcome, setId) {
  retention_(ctx, root, k3_(ctx, 'agent_backup_manifest', { set_id: null }).retention, out);
  return finish_(out, outcome, setId);
}

function finish_(out, outcome, setId) {
  out.outcome = outcome;
  out.set_id = setId;
  return out;
}

// BDR §4 steps 6 to 8: the parts that are missing or damaged, then the manifest, then the marker; verify; report.
function upload_(ctx, root, sid, out) {
  var text = k3_(ctx, 'agent_backup_manifest', { set_id: sid }).manifest_text;
  var manifest = JSON.parse(text);
  if (manifest.format !== TFAI_BK.MANIFEST_FORMAT || manifest.set_id !== sid) {
    throw err_('E-BK-MANIFEST', sid + ' is not a ' + TFAI_BK.MANIFEST_FORMAT + ' manifest of this set');
  }
  var folder = setFolder_(root, sid, true);
  var files = listFiles_(folder);
  var parts = expectedParts_(manifest);
  for (var i = 0; i < parts.length; i++) {
    var p = parts[i];
    if (good_(files[p.file], p.cipher_sha256)) continue;  // resumed: a good copy is already in Drive
    if (left_(ctx) <= 0) return 'CONTINUE';
    var got = k3_(ctx, 'agent_backup_part', { set_id: sid, table: p.table, part_no: p.part_no });
    var bytes = Utilities.base64Decode(got.cipher_b64);
    if (got.cipher_sha256 !== p.cipher_sha256 || hex_(sha256_(bytes)) !== p.cipher_sha256) {
      throw err_('E-BK-PART-CHECKSUM', p.file);
    }
    writeFile_(folder, files, p.file, bytes, p.cipher_sha256);
    out.written += 1;
  }
  var manifestBytes = utf8_(text);
  var manifestSha = hex_(sha256_(manifestBytes));
  writeFile_(folder, files, sid + '.manifest.json', manifestBytes, manifestSha);
  var markerBytes = utf8_(JSON.stringify({ format: TFAI_BK.MARKER_FORMAT, manifest_sha256: manifestSha, set_id: sid }));
  writeFile_(folder, files, sid + '.COMPLETE', markerBytes, hex_(sha256_(markerBytes)));  // the marker, last
  var report = verifyFolder_(folder, sid);
  return k3_(ctx, 'agent_backup_complete',
             { set_id: sid, report: { manifest_sha256: report.manifest_sha256, parts: report.parts } }).outcome;
}

// BDR §4 steps 3 and 4: re-verify the complete set in Drive; only a verified set is released in K3.
function release_(ctx, root, sid) {
  var folder = setFolder_(root, sid, false);
  var report = verifyFolder_(folder, sid);
  var outcome = k3_(ctx, 'agent_backup_release', { set_id: sid, drive: report }).outcome;
  return { set_id: sid, outcome: outcome };
}

// BDR §5 and FU-7: K3's decision, applied after checking that each folder is the set K3 names. Each pruning has two
// K3 steps around the Drive step (review TFAI-RR-R1A-WP09A1-001, W9A1-REV-001): authorize (logged), trash, report the
// trash (recorded as pruned). A Drive fault leaves the set authorized and listed again; the next night finishes it.
function retention_(ctx, root, ret, out) {
  var list = (ret && ret.prune) || [];
  for (var i = 0; i < list.length; i++) {
    var p = list[i];
    if (left_(ctx) <= 0) {
      out.alerts.push({ code: 'E-K4-PRUNE-DEFERRED', set_id: p.set_id });  // retried the next night
      break;
    }
    var folders = foldersNamed_(root, p.set_id);
    if (p.authorized === true && folders.length === 0) {
      // authorized, and its folder is no longer in Drive: trashed on an earlier night whose report K3 did not get
      var inTrash = foldersNamed_(root, p.set_id, true);
      if (inTrash.length === 1 && isSetFolder_(inTrash[0], p.set_id, p.manifest_sha256, true)) {
        reportTrashed_(ctx, p);
        out.pruned.push(p.set_id);
        continue;
      }
    }
    if (folders.length !== 1) {
      out.alerts.push({ code: folders.length ? 'E-K4-PRUNE-AMBIGUOUS' : 'E-K4-PRUNE-NOT-FOUND', set_id: p.set_id });
      continue;
    }
    if (!isSetFolder_(folders[0], p.set_id, p.manifest_sha256, false)) {
      out.alerts.push({ code: 'E-K4-PRUNE-MISMATCH', set_id: p.set_id });
      continue;
    }
    try {
      if (!trashSet_(ctx, folders[0], p)) {
        out.alerts.push({ code: 'E-K4-PRUNE-DRIVE', set_id: p.set_id });  // authorized; retried the next night
        continue;
      }
    } catch (e) {
      if (e.code !== 'E-BK-RETAINED') throw e;
      out.alerts.push({ code: e.code, set_id: p.set_id });  // K3 no longer names it (a drill verified it, say)
      continue;
    }
    reportTrashed_(ctx, p);
    out.pruned.push(p.set_id);
  }
}

// K3 authorizes and logs the pruning, then the folder goes to the Drive trash. Returns false when Drive refused the
// trash step: the folder stays, the set stays authorized and listed, and the next night tries again.
function trashSet_(ctx, folder, p) {
  var outcome = k3_(ctx, 'agent_backup_prune', { set_id: p.set_id, manifest_sha256: p.manifest_sha256 }).outcome;
  if (outcome !== 'AUTHORIZED' && outcome !== 'ALREADY_AUTHORIZED') throw err_('E-K4-PRUNE', outcome);
  try {
    folder.setTrashed(true);  // the Drive trash keeps it for 30 days; nothing is deleted forever
  } catch (e) {
    return false;
  }
  return true;
}

function reportTrashed_(ctx, p) {
  var outcome = k3_(ctx, 'agent_backup_prune',
                    { set_id: p.set_id, manifest_sha256: p.manifest_sha256, trashed: true }).outcome;
  if (outcome !== 'PRUNED' && outcome !== 'ALREADY_PRUNED') throw err_('E-K4-PRUNE', outcome);
}

// The folder holds the set: its marker names the set and the manifest hash, and the manifest file has that hash. In a
// trashed folder every file reads as trashed, and a copy trashed while the set was written may be there too: there,
// some marker and some manifest must match.
function isSetFolder_(folder, sid, manifestSha, inTrash) {
  var files = listFiles_(folder, inTrash);
  var markers = inTrash ? (files[sid + '.COMPLETE'] || []) : [one_(files[sid + '.COMPLETE'])];
  var manifests = inTrash ? (files[sid + '.manifest.json'] || []) : [one_(files[sid + '.manifest.json'])];
  var markerOk = markers.some(function (marker) {
    if (!marker) return false;
    try {
      var m = JSON.parse(text_(marker.getBlob().getBytes()));
      return m.format === TFAI_BK.MARKER_FORMAT && m.set_id === sid && m.manifest_sha256 === manifestSha;
    } catch (e) {
      return false;
    }
  });
  return markerOk && manifests.some(function (manifest) { return !!manifest && checksum_(manifest) === manifestSha; });
}

// BDR §4 step 3: one marker, the manifest hash equal to the marker, a strict file list and every part's SHA-256
// equal to the manifest. Returns the report K3's complete and release compare with the staged hashes.
function verifyFolder_(folder, sid) {
  var files = listFiles_(folder);
  var markerName = sid + '.COMPLETE';
  var manifestName = sid + '.manifest.json';
  Object.keys(files).forEach(function (name) {
    if (files[name].length !== 1) throw err_('E-BK-DRIVE-FILES', sid + ' holds ' + files[name].length + ' copies of ' + name);
  });
  if (!files[markerName]) throw err_('E-BK-DRIVE-MARKER', sid + ' has no completion marker');
  if (!files[manifestName]) throw err_('E-BK-DRIVE-MANIFEST', sid + ' has no manifest');
  var manifestBytes = files[manifestName][0].getBlob().getBytes();
  var manifestSha = hex_(sha256_(manifestBytes));
  var marker, manifest;
  try {
    marker = JSON.parse(text_(files[markerName][0].getBlob().getBytes()));
    manifest = JSON.parse(text_(manifestBytes));
  } catch (e) {
    throw err_('E-BK-DRIVE-MANIFEST', sid + ' marker or manifest is not JSON');
  }
  if (marker.format !== TFAI_BK.MARKER_FORMAT || marker.set_id !== sid || marker.manifest_sha256 !== manifestSha) {
    throw err_('E-BK-DRIVE-MANIFEST', sid + ' marker and manifest disagree');
  }
  if (manifest.format !== TFAI_BK.MANIFEST_FORMAT || manifest.set_id !== sid) {
    throw err_('E-BK-DRIVE-MANIFEST', sid + ' manifest is not a ' + TFAI_BK.MANIFEST_FORMAT + ' manifest of this set');
  }
  var want = {};
  expectedParts_(manifest).forEach(function (p) { want[p.file] = p.cipher_sha256; });
  // a drill writes <set_id>.RESTORE_VERIFIED.json into the folder (BDR §3); nothing else may be there
  var present = Object.keys(files).filter(function (n) {
    return n !== markerName && n !== manifestName && n !== sid + '.RESTORE_VERIFIED.json';
  }).sort();
  var wanted = Object.keys(want).sort();
  if (present.join('\n') !== wanted.join('\n')) {
    throw err_('E-BK-DRIVE-FILES', sid + ' missing ' + JSON.stringify(wanted.filter(function (n) { return !files[n]; }))
      + ' extra ' + JSON.stringify(present.filter(function (n) { return !(n in want); })));
  }
  var parts = {};
  wanted.forEach(function (name) {
    var got = checksum_(files[name][0]);
    if (got !== want[name]) throw err_('E-BK-DRIVE-CHECKSUM', name);
    parts[name] = got;
  });
  return { marker_manifest_sha256: marker.manifest_sha256, manifest_sha256: manifestSha, parts: parts };
}

function expectedParts_(manifest) {
  var out = [];
  Object.keys(manifest.tables || {}).sort().forEach(function (t) {
    (manifest.tables[t].parts || []).forEach(function (p) {
      out.push({ table: t, part_no: p.part_no, file: p.file, cipher_sha256: p.cipher_sha256 });
    });
  });
  return out;
}

// ------------------------------------------------------------------------------------------ Drive
function findOrCreateRoot_(props) {
  var id = props.getProperty('TFAI_BK_FOLDER_ID');
  if (id) return rootFolder_({ props: props });
  var found = foldersNamed_(DriveApp.getRootFolder(), TFAI_BK.FOLDER);
  if (found.length > 1) throw err_('E-K4-FOLDER', 'more than one ' + TFAI_BK.FOLDER + ' folder in My Drive');
  var root = found.length ? found[0] : DriveApp.getRootFolder().createFolder(TFAI_BK.FOLDER);
  props.setProperty('TFAI_BK_FOLDER_ID', root.getId());
  return root;
}

function rootFolder_(ctx) {
  var id = ctx.props.getProperty('TFAI_BK_FOLDER_ID');
  if (!id) throw err_('E-K4-SETUP', 'run tfaiBackupSetup first');
  var root = DriveApp.getFolderById(id);
  if (root.isTrashed()) throw err_('E-K4-FOLDER', TFAI_BK.FOLDER + ' is in the trash');
  return root;
}

function setFolder_(root, sid, create) {
  var found = foldersNamed_(root, sid);
  if (found.length === 1) return found[0];
  if (found.length === 0 && create) return root.createFolder(sid);
  throw err_('E-BK-DRIVE-FOLDER', sid + (found.length ? ' has ' + found.length + ' folders' : ' has no folder'));
}

// The folders of that name, not trashed (or, with inTrash, only those in the trash: Drive iterators list both).
function foldersNamed_(parent, name, inTrash) {
  var out = [];
  var it = parent.getFoldersByName(name);
  while (it.hasNext()) {
    var f = it.next();
    if (f.isTrashed() === !!inTrash) out.push(f);
  }
  return out;
}

function listFiles_(folder, withTrashed) {
  var out = {};
  var it = folder.getFiles();
  while (it.hasNext()) {
    var f = it.next();
    if (f.isTrashed() && !withTrashed) continue;
    (out[f.getName()] = out[f.getName()] || []).push(f);
  }
  return out;
}

function one_(list) {
  return list && list.length === 1 ? list[0] : null;
}

function good_(list, sha) {
  return !!(list && list.length === 1 && checksum_(list[0]) === sha);
}

// Write a file of the open set and re-read it from Drive (BDR §4 step 6). A damaged or duplicate copy of the same
// name is moved to the trash first.
function writeFile_(folder, files, name, bytes, sha) {
  var existing = files[name] || [];
  if (existing.length === 1 && checksum_(existing[0]) === sha) return existing[0];
  existing.forEach(function (f) { f.setTrashed(true); });
  var created = folder.createFile(Utilities.newBlob(bytes, 'application/octet-stream', name));
  var back = DriveApp.getFileById(created.getId()).getBlob().getBytes();
  if (hex_(sha256_(back)) !== sha) throw err_('E-BK-DRIVE-CHECKSUM', name + ' differs after writing');
  files[name] = [created];
  return created;
}

// Drive's own SHA-256 of the stored content (Advanced Drive service v3); the bytes are hashed here when Drive has
// not computed it yet.
function checksum_(file) {
  var meta = Drive.Files.get(file.getId(), { fields: 'sha256Checksum' });
  if (meta && meta.sha256Checksum) return String(meta.sha256Checksum).toLowerCase();
  return hex_(sha256_(file.getBlob().getBytes()));
}

// ------------------------------------------------------------------------------------------ signed calls (FU-1)
function k3_(ctx, method, body) {
  var bytes = utf8_(JSON.stringify(body));
  var ts = String(Math.floor(Date.now() / 1000));
  var nonce = Utilities.getUuid().replace(/-/g, '').toLowerCase();
  var headers = signedHeaders_(ctx.cred, method, bytes, ts, nonce);
  var resp = UrlFetchApp.fetch(ctx.url + '/agent/v1/' + method, {
    method: 'post', contentType: 'application/json', payload: bytes, headers: headers,
    muteHttpExceptions: true, followRedirects: false,
  });
  var status = resp.getResponseCode();
  var res;
  try {
    res = JSON.parse(resp.getContentText());
  } catch (e) {
    throw err_('E-K4-K2-RESPONSE', method + ' answered HTTP ' + status + ' without JSON');
  }
  if (!res || res.ok !== true) {
    throw err_((res && res.code) || 'E-K4-K2-RESPONSE', (res && res.detail) || (method + ' HTTP ' + status));
  }
  return res.result;
}

// string_to_sign = "TFAI-AGENT-1\n" + method + "\n" + agent_id + "\n" + company_or_dash + "\n" + ts + "\n" + nonce
//                  + "\n" + hex(SHA-256(body_bytes));  sig = hex(HMAC-SHA256(key, UTF-8(string_to_sign)))
function signedHeaders_(cred, method, bodyBytes, ts, nonce) {
  var sts = ['TFAI-AGENT-1', method, cred.agentId, '-', ts, nonce, hex_(sha256_(bodyBytes))].join('\n');
  var sig = hex_(Utilities.computeHmacSha256Signature(utf8_(sts), cred.key));
  return { 'X-TFAI-Agent-Id': cred.agentId, 'X-TFAI-Company': '-', 'X-TFAI-Timestamp': ts, 'X-TFAI-Nonce': nonce,
           'X-TFAI-Signature': sig };
}

function parseCode_(code) {
  var m = /^TFAI-AGENT-1\.([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})$/
    .exec(String(code || '').trim());
  if (!m) throw err_('E-AGENT-CODE', 'TFAI_AGENT_CODE is not a registration code');
  var key = Utilities.base64DecodeWebSafe(m[2] + '=');
  if (key.length !== 32) throw err_('E-AGENT-CODE', 'the key of TFAI_AGENT_CODE is not 32 bytes');
  return { agentId: m[1], key: key };
}

// ------------------------------------------------------------------------------------------ the Daily Log (step 10)
// In the night: a failure of the Daily Log does not undo the backup; it is the night's alert, and the entries wait.
function dailyLogStep_(ctx, out) {
  if (left_(ctx) < TFAI_BK.MIN_DAILY_LOG_MS) return { outcome: 'LATER' };
  try {
    return dailyLog_(ctx);
  } catch (e) {
    out.alerts.push({ code: 'E-K4-DAILY-LOG', detail: e.code || 'E-K4' });
    return { outcome: 'FAILED', code: e.code || 'E-K4' };
  }
}

// The waiting entries, oldest first: each is checked against its hash, appended after its marker line unless the marker
// is already a paragraph of the document, saved, and only then acknowledged.
function dailyLog_(ctx) {
  var docId = String(ctx.props.getProperty('TFAI_DAILY_LOG_DOC') || '').trim();
  if (!docId) return { outcome: 'NOT_CONFIGURED' };
  if (!/^[A-Za-z0-9_-]{20,200}$/.test(docId)) {
    throw err_('E-K4-SETUP', 'TFAI_DAILY_LOG_DOC must be the id of a Google Docs document');
  }
  var next = k3_(ctx, 'agent_daily_log_next', { limit: TFAI_BK.DAILY_LOG_LIMIT });
  var out = { outcome: 'DONE', appended: [], already: [], pending: next.pending };
  if (!next.entries.length) return out;
  var doc = DocumentApp.openById(docId);
  for (var i = 0; i < next.entries.length; i++) {
    var e = next.entries[i];
    if (hex_(sha256_(utf8_(e.entry))) !== e.entry_sha256) {
      throw err_('E-DAILY-LOG-MISMATCH', 'entry ' + e.entry_no + ' differs from its hash');
    }
    var body = doc.getBody();
    if (body.getText().split('\n').indexOf(e.marker) >= 0) {
      out.already.push(e.entry_no);  // appended by a run whose acknowledgement was lost
    } else {
      body.appendParagraph(e.marker);
      e.entry.split('\n').forEach(function (line) { body.appendParagraph(line); });
      doc.saveAndClose();
      doc = DocumentApp.openById(docId);
      out.appended.push(e.entry_no);
    }
    k3_(ctx, 'agent_daily_log_ack', { entry_no: e.entry_no, entry_sha256: e.entry_sha256 });
    out.pending -= 1;
  }
  return out;
}

// ------------------------------------------------------------------------------------------ helpers
function context_(kind) {
  var props = PropertiesService.getScriptProperties();
  var url = String(props.getProperty('TFAI_K2_URL') || '').trim().replace(/\/+$/, '');
  if (!/^https:\/\/[A-Za-z0-9.-]+(:[0-9]+)?$/.test(url)) {
    throw err_('E-K4-SETUP', 'TFAI_K2_URL must be https://<worker host> without a path');
  }
  return {
    kind: kind, props: props, url: url, cred: parseCode_(props.getProperty('TFAI_AGENT_CODE')),
    batch: intProp_(props, 'TFAI_BK_BATCH', TFAI_BK.BATCH, 1, 100000),
    budget: intProp_(props, 'TFAI_BK_BUDGET_MS', TFAI_BK.BUDGET_MS, 0, TFAI_BK.BUDGET_MS),
    start: Date.now(),
    tonight: kind === 'CONTINUE' ? props.getProperty('TFAI_BK_TONIGHT') : null,  // the set this night began
  };
}

function left_(ctx) {
  return ctx.budget - (Date.now() - ctx.start);
}

function intProp_(props, name, dflt, lo, hi) {
  var v = props.getProperty(name);
  if (v === null || v === undefined || v === '') return dflt;
  var n = Number(v);
  if (!/^[0-9]+$/.test(String(v)) || n < lo || n > hi) throw err_('E-K4-SETUP', name + ' must be a whole number ' + lo + '..' + hi);
  return n;
}

function record_(props, res) {
  var copy = JSON.parse(JSON.stringify(res));
  copy.at = new Date(Date.now()).toISOString();
  copy.version = TFAI_BK.VERSION;
  props.setProperty('TFAI_BK_LAST', JSON.stringify(copy));
  console.log(JSON.stringify(copy));
}

function deleteTriggers_(handler) {
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === handler) ScriptApp.deleteTrigger(t);
  });
}

function err_(code, detail) {
  var e = new Error(detail ? code + ': ' + detail : code);
  e.code = code;
  return e;
}

function utf8_(text) {
  return Utilities.newBlob('').setDataFromString(String(text), 'UTF-8').getBytes();
}

function text_(bytes) {
  return Utilities.newBlob(bytes).getDataAsString('UTF-8');
}

function sha256_(bytes) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, bytes);
}

function hex_(bytes) {
  var s = '';
  for (var i = 0; i < bytes.length; i++) {
    var b = bytes[i] < 0 ? bytes[i] + 256 : bytes[i];
    s += (b < 16 ? '0' : '') + b.toString(16);
  }
  return s;
}
