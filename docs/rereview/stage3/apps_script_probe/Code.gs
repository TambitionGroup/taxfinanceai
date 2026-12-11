/**
 * TaxFinanceAI Stage 3 feasibility probe (K4 Google-side agent). SYNTHETIC DATA ONLY.
 *
 * Verification spike, not product code. It works only inside one folder it creates,
 * "TFAI-Stage3-Probe" in My Drive, and never reads, lists, moves or deletes anything else.
 * Gmail is touched once (getProfile) only to observe consent behaviour for a restricted scope;
 * no message, label or address is read or reported.
 *
 * Run order: probeSetup → probeIntake → startOverlapProbe (wait 2 minutes) → startHeartbeat
 * → probeReport. Every run writes TFAI-Stage3-Results.json in the probe folder.
 * Remove everything afterwards with probeCleanup (deletes triggers and the probe folder).
 *
 * Covers: V-01 (quotas, 20 MiB, SHA-256 speed), V-02 (trigger persistence, consent),
 * V-03/V-05 Apps Script side (LockService overlap, restartable copy), V-04 (H-2-equivalent
 * receipt fields), V-06 setup (synthetic PDF and CSV for AI-host reading; Drive OCR text).
 */

var FOLDER_NAME = 'TFAI-Stage3-Probe';
var RESULTS_NAME = 'TFAI-Stage3-Results.json';
var SIZES_MIB = [1, 5, 10, 20];
var EXPECTED = { // computed independently by the builder in Python from the same generator
  1:  { sha256: 'd4a95fd90a2ea53d0d3932eefbf549f75c783d1a8226d2bd0342aea6331b4afb', md5: 'd7abd581dcb0a5b6a07ec419220faded' },
  5:  { sha256: '8e798eb74967a72cc6b3895a54ccb3f152f81c090ec031c1ebf1b017097dfd40', md5: '246c50988cad9fa9e1e69dcf26ce15f2' },
  10: { sha256: 'c69bcf405cfcc64741a362a76c3fc8a8c3465971f3c48f6f51680deabab413a1', md5: 'f17b8625b1fc5c5136ad651175d660a9' },
  20: { sha256: '486100309c1b7646b435c9ac60b4e82d3105cfe53c49471bb152ff67bbaf70ca', md5: '117faca505efbe6b2af46796e2b7957f' }
};
var PDF_SHA256 = 'fff78f2457feb235b00db613bb5e4ef8da081506c25ddbdc5c8aa6ae4d3559e6';
var PDF_B64 = 'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA2MTIgNzkyXSAvQ29udGVudHMgNCAwIFIgL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgNSAwIFIgPj4gPj4gPj4KZW5kb2JqCjQgMCBvYmoKPDwgL0xlbmd0aCAzMjkgPj4Kc3RyZWFtCkJUIC9GMSAxMSBUZiA1MCA3NTAgVGQgMTQgVEwKKFRGQUkgU1lOVEhFVElDIFRFU1QgU1RBVEVNRU5UIC0gTk9UIEEgUkVBTCBET0NVTUVOVCkgVGogVCoKKEJhbms6IFpaIFN5bnRoZXRpYyBCYW5rICAgQWNjb3VudDogKioqKjAwMDApIFRqIFQqCihQZXJpb2Q6IDIwMjYtMDEtMDEgdG8gMjAyNi0wMS0zMSkgVGogVCoKKDIwMjYtMDEtMDUgIERlcG9zaXQgICAgICAgICAgICAxLDI1MC4wMCkgVGogVCoKKDIwMjYtMDEtMTIgIE9mZmljZSBzdXBwbGllcyAgICAgIC04NC4zNykgVGogVCoKKDIwMjYtMDEtMzEgIENsb3NpbmcgYmFsYW5jZSAgICAzLDQxNS42MykgVGogVCoKRVQKZW5kc3RyZWFtCmVuZG9iago1IDAgb2JqCjw8IC9UeXBlIC9Gb250IC9TdWJ0eXBlIC9UeXBlMSAvQmFzZUZvbnQgL0NvdXJpZXIgPj4KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDI0MSAwMDAwMCBuIAowMDAwMDAwNjIwIDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNiAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNjg4CiUlRU9GCg==';
var META_FIELDS = 'id,name,mimeType,size,md5Checksum,sha256Checksum,headRevisionId,version,modifiedTime,parents,trashed,driveId';

// ------------------------------------------------------------------ helpers

function hex_(bytes) {
  return bytes.map(function (b) { return ('0' + (b & 0xff).toString(16)).slice(-2); }).join('');
}

function folder_() {
  var it = DriveApp.getRootFolder().getFoldersByName(FOLDER_NAME);
  return it.hasNext() ? it.next() : null;
}

function sub_(name) {
  var f = folder_();
  var it = f.getFoldersByName(name);
  return it.hasNext() ? it.next() : f.createFolder(name);
}

function results_() {
  var f = folder_();
  var it = f.getFilesByName(RESULTS_NAME);
  if (!it.hasNext()) return { file: f.createFile(RESULTS_NAME, '{}', 'application/json'), data: {} };
  var file = it.next();
  return { file: file, data: JSON.parse(file.getBlob().getDataAsString() || '{}') };
}

function record_(section, value) {
  var lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    var r = results_();
    r.data[section] = value;
    r.data.updated = new Date().toISOString();
    r.file.setContent(JSON.stringify(r.data, null, 2));
  } finally {
    lock.releaseLock();
  }
}

function synthetic_(seed, mib) { // same generator as the builder's Python: 64-byte lines, 16384 per MiB
  var dots = '................................';
  var parts = new Array(mib * 16384);
  var s = ('0' + seed).slice(-2);
  for (var k = 0; k < parts.length; k++) {
    parts[k] = 'TFAI-SYNTHETIC s=' + s + ' l=' + ('0000000' + k).slice(-8) + ' ' + dots + '\n';
  }
  return parts.join('');
}

function meta_(id) {
  return Drive.Files.get(id, { fields: META_FIELDS });
}

function chain_(meta) { // R0 Chains.of: parent chain to the top of My Drive
  var top = DriveApp.getRootFolder().getId();
  var chain = [], outside = !!meta.driveId, most = (meta.parents || []).length;
  var cur = meta.parents ? meta.parents[0] : null;
  while (cur && chain.length < 100) {
    chain.push(cur);
    if (cur === top) return { chain: chain, most: most, outside: outside };
    var f = Drive.Files.get(cur, { fields: 'id,parents,driveId,trashed,mimeType' });
    outside = outside || !!f.driveId;
    most = Math.max(most, (f.parents || []).length);
    cur = f.parents ? f.parents[0] : null;
  }
  return { chain: chain, most: most, outside: true };
}

function observe_(id) { // R0 read(): M1, bytes, SHA-256 and MD5, M2
  var t0 = Date.now();
  var m1 = meta_(id);
  var c1 = chain_(m1);
  var t1 = Date.now();
  var bytes = DriveApp.getFileById(id).getBlob().getBytes();
  var t2 = Date.now();
  var sha = hex_(Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, bytes));
  var md5 = hex_(Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, bytes));
  var t3 = Date.now();
  var m2 = meta_(id);
  return {
    file_id: id, m1: m1, m2: m2, chain: c1, bytes_read: String(bytes.length), sha256: sha, md5: md5,
    ms: { metadata_and_chain: t1 - t0, read_bytes: t2 - t1, digests: t3 - t2, total: Date.now() - t0 }
  };
}

// ------------------------------------------------------------------ runs

/** Run 1: creates the probe folder, Inbox and Processed subfolders and the synthetic files. */
function probeSetup() {
  var f = folder_() || DriveApp.getRootFolder().createFolder(FOLDER_NAME);
  var inbox = sub_('20-Inbox'), processed = sub_('30-Processed');
  var out = { started: new Date().toISOString(), files: {} };
  SIZES_MIB.forEach(function (mib) {
    var name = 'synthetic-' + mib + 'MiB.txt';
    if (inbox.getFilesByName(name).hasNext()) { out.files[name] = 'exists'; return; }
    var t0 = Date.now();
    var file = inbox.createFile(Utilities.newBlob(synthetic_(mib, mib), 'text/plain', name));
    out.files[name] = { id: file.getId(), create_ms: Date.now() - t0 };
  });
  if (!inbox.getFilesByName('synthetic-statement.pdf').hasNext()) {
    inbox.createFile(Utilities.newBlob(Utilities.base64Decode(PDF_B64), 'application/pdf', 'synthetic-statement.pdf'));
  }
  if (!inbox.getFilesByName('synthetic-transactions.csv').hasNext()) {
    inbox.createFile('synthetic-transactions.csv',
      'date,description,amount\n2026-01-05,Deposit,1250.00\n2026-01-12,Office supplies,-84.37\n', 'text/csv');
  }
  out.inbox_id = inbox.getId();
  out.processed_id = processed.getId();
  out.finished = new Date().toISOString();
  record_('setup', out);
}

/** Run 2: the H-2 verifier steps as K4 would run them, for every Inbox file; timings and receipt fields. */
function probeIntake() {
  var lock = LockService.getScriptLock();
  if (!lock.tryLock(0)) { record_('intake_skipped', new Date().toISOString()); return; }
  var runStart = Date.now();
  var out = { started: new Date().toISOString(), items: [] };
  try {
    var inbox = sub_('20-Inbox'), processed = sub_('30-Processed');
    var files = inbox.getFiles();
    while (files.hasNext()) {
      var src = files.next();
      var item = { name: src.getName() };
      try {
        // Restartable copy (V-05): reuse an existing copy recorded for this source and head revision.
        var srcMeta = meta_(src.getId());
        var key = 'copy:' + src.getId() + ':' + srcMeta.headRevisionId;
        var props = PropertiesService.getScriptProperties();
        var copyId = props.getProperty(key);
        if (copyId) {
          item.copy = 'reused';
        } else {
          var tc = Date.now();
          copyId = Drive.Files.copy({ name: src.getName(), parents: [processed.getId()] }, src.getId(), { fields: 'id' }).id;
          props.setProperty(key, copyId);
          item.copy = 'created';
          item.copy_ms = Date.now() - tc;
        }
        var inObs = observe_(src.getId());
        var cpObs = observe_(copyId);
        var mib = parseInt((item.name.match(/^synthetic-(\d+)MiB/) || [])[1], 10);
        item.receipt = {
          verifier_kind: 'APPS_SCRIPT', verifier_version: 'tfai-k4-probe-1',
          inbox: { file_id: inObs.file_id, sha256: inObs.sha256, md5: inObs.md5, bytes_read: inObs.bytes_read,
                   head_revision: inObs.m1.headRevisionId, m1_m2_equal: inObs.m1.headRevisionId === inObs.m2.headRevisionId && inObs.m1.md5Checksum === inObs.m2.md5Checksum,
                   chain_reaches_my_drive: !inObs.chain.outside, max_parents: inObs.chain.most },
          copy: { file_id: cpObs.file_id, sha256: cpObs.sha256, md5: cpObs.md5, bytes_read: cpObs.bytes_read,
                  head_revision: cpObs.m1.headRevisionId, m1_m2_equal: cpObs.m1.headRevisionId === cpObs.m2.headRevisionId,
                  chain_reaches_my_drive: !cpObs.chain.outside }
        };
        item.checks = {
          copy_equals_inbox: inObs.sha256 === cpObs.sha256,
          own_md5_equals_drive_md5: inObs.md5 === inObs.m1.md5Checksum,
          drive_sha256_present: !!inObs.m1.sha256Checksum,
          own_sha256_equals_drive_sha256: inObs.m1.sha256Checksum ? inObs.sha256 === inObs.m1.sha256Checksum : null,
          matches_builder_expected: mib ? inObs.sha256 === EXPECTED[mib].sha256 && inObs.md5 === EXPECTED[mib].md5
                                        : (item.name === 'synthetic-statement.pdf' ? inObs.sha256 === PDF_SHA256 : null)
        };
        item.ms = { inbox: inObs.ms, copy: cpObs.ms };
      } catch (e) {
        item.error = String(e);
      }
      out.items.push(item);
      if (Date.now() - runStart > 300000) { out.stopped_early = 'time budget 5 min'; break; }
    }
    out.ocr = ocrProbe_();
  } finally {
    out.total_ms = Date.now() - runStart;
    record_('intake', out);
    lock.releaseLock();
  }
}

/** Drive's own PDF-to-text conversion (no product-side PDF library exists in Apps Script). */
function ocrProbe_() {
  try {
    var inbox = sub_('20-Inbox');
    var pdf = inbox.getFilesByName('synthetic-statement.pdf').next();
    var doc = Drive.Files.copy({ name: 'ocr-tmp', mimeType: 'application/vnd.google-apps.document', parents: [folder_().getId()] },
                               pdf.getId(), { ocrLanguage: 'en', fields: 'id' });
    var resp = UrlFetchApp.fetch('https://www.googleapis.com/drive/v3/files/' + doc.id + '/export?mimeType=text%2Fplain',
                                 { headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() }, muteHttpExceptions: true });
    var text = resp.getContentText();
    Drive.Files.remove(doc.id);
    return { http: resp.getResponseCode(), text: text.slice(0, 1000),
             closing_balance_found: text.indexOf('3,415.63') >= 0, deposit_found: text.indexOf('1,250.00') >= 0 };
  } catch (e) {
    return { error: String(e) };
  }
}

/** Run 3: two one-off triggers fire about together; only one may hold the script lock. */
function startOverlapProbe() {
  ScriptApp.newTrigger('overlapProbe').timeBased().after(1000).create();
  ScriptApp.newTrigger('overlapProbe').timeBased().after(1000).create();
  record_('overlap_started', new Date().toISOString());
}

function overlapProbe() {
  var id = Utilities.getUuid();
  var lock = LockService.getScriptLock();
  var got = lock.tryLock(0);
  var props = PropertiesService.getScriptProperties();
  props.setProperty('overlap:' + id, JSON.stringify({ at: new Date().toISOString(), got_lock: got }));
  if (got) { Utilities.sleep(20000); lock.releaseLock(); }
}

/** Run 4: hourly heartbeat for trigger persistence (V-02); leave it for several days. */
function startHeartbeat() {
  ScriptApp.newTrigger('heartbeat').timeBased().everyHours(1).create();
  heartbeat();
}

function heartbeat() {
  var props = PropertiesService.getScriptProperties();
  var n = parseInt(props.getProperty('hb:count') || '0', 10) + 1;
  props.setProperty('hb:count', String(n));
  if (!props.getProperty('hb:first')) props.setProperty('hb:first', new Date().toISOString());
  props.setProperty('hb:last', new Date().toISOString());
}

/** Run 5 (and again after a few days): collects everything into the results file. */
function probeReport() {
  var props = PropertiesService.getScriptProperties().getProperties();
  var overlap = Object.keys(props).filter(function (k) { return k.indexOf('overlap:') === 0; })
                                  .map(function (k) { return JSON.parse(props[k]); });
  var gmail;
  try { Gmail.Users.getProfile('me'); gmail = 'gmail.readonly call succeeded'; } catch (e) { gmail = 'failed: ' + String(e).slice(0, 200); }
  record_('report', {
    at: new Date().toISOString(),
    overlap: { runs: overlap, holders: overlap.filter(function (o) { return o.got_lock; }).length },
    heartbeat: { count: props['hb:count'] || '0', first: props['hb:first'] || null, last: props['hb:last'] || null },
    triggers: ScriptApp.getProjectTriggers().map(function (t) { return t.getHandlerFunction(); }),
    gmail_restricted_scope: gmail,
    runtime: { v8: typeof Array.prototype.flat === 'function' }
  });
}

/** Removes the probe: all triggers of this project and the probe folder (to trash). */
function probeCleanup() {
  ScriptApp.getProjectTriggers().forEach(function (t) { ScriptApp.deleteTrigger(t); });
  PropertiesService.getScriptProperties().deleteAllProperties();
  var f = folder_();
  if (f) f.setTrashed(true);
}
