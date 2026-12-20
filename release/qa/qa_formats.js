/**
 * TaxFinanceAI QA: the agent's format work on real Google Drive (WP-03 increment G2; TFAI-DEC-R1A-002; FSD 1.0 Part B
 * FU-25 (1) to (4), INT-017). QA ONLY, synthetic data only.
 *
 * Why: the QA instance is SYNTHETIC, so K3 refuses every ordinary company's file at registration (E-DATA-CLASS, WP-02
 * D-15) and the agent's work phase (unzip, MIME read and HTML printing, workbook conversion, Word inspection) never
 * runs on real Drive there. This file runs that work phase, the agent's own functions from agent/k4/intake.js
 * unchanged, on the synthetic fixture files of release/qa/qa_fixtures.py in the Owner's real Drive, with K3 stood in:
 * the Google behaviour is real, K3's decisions are proven locally against the real K3 (tests/test_wp03_fixtures.py).
 *
 * Use it ONLY in its own Apps Script project "TFAI QA Formats" holding, in this order, backup.js, intake.js and this
 * file: it replaces intake.js's inCall_ (the signed call to K2) for the whole project, so that project can never
 * reach K2 or K3. Never add this file to the intake project of an installation. Setup and the expected result:
 * release/qa/README.md §6.
 *
 * Script Properties: TFAI_QAF_IN, the folder holding the 17 fixture files as uploaded (Drive's 'Convert uploads' off);
 * TFAI_QAF_OUT, an empty folder for what the agent writes (members, attachments, the printed HTML, the converted Sheet).
 * Run tfaiQaFormats; the log's one JSON line, TFAI-QA-FORMATS v1, goes into the project thread. It holds fixture names,
 * outcomes, counts, sizes, SHA-256 values of synthetic bytes and the converted CSV's synthetic text; no Drive id, URL
 * or account.
 */

var TFAI_QAF = {
  VERSION: 'qa-formats-1',
  // the action K3's work list gives each media type (wp03_formats.sql tfai_agent_work)
  ACTION: { 'text/csv': 'PARSE', 'text/plain': 'PARSE', 'application/zip': 'EXPAND', 'message/rfc822': 'EXPAND',
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'CONVERT',
            'application/vnd.ms-excel': 'CONVERT',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'INSPECT',
            'application/msword': 'INSPECT', 'application/vnd.ms-word.document.macroEnabled.12': 'INSPECT' },
  ZIP_DEPTH: 2,  // K3's nesting bounds (wp03_formats.sql agent_derived_register)
  EML_DEPTH: 5,
};

var qaf_ = null;  // the K3 stand-in's state while tfaiQaFormats runs

// Replaces intake.js's inCall_ in this QA project: no call leaves Apps Script; the stand-in answers as K3 would for a
// verified source of a bound company, holding K3's nesting bounds, and records what the agent asked.
function inCall_(ctx, method, body, company) {
  if (!qaf_ || ctx !== qaf_.ctx || company !== qaf_.cid) throw err_('E-K4-SETUP', 'QA format check only');
  if (method === 'agent_derived_register') return qafDerived_(body);
  if (method === 'agent_container_close') {
    var src = qaf_.sources[body.source_id];
    src.close = { outcome: body.outcome, code: body.code || null, reason: body.reason || null,
                  members: body.members, skipped: body.skipped, macro: !!body.macro_present };
    return { outcome: body.outcome };
  }
  if (method === 'agent_parse_source') {
    var bytes = Utilities.base64Decode(body.bytes_base64);
    qaf_.sources[body.source_id].parsed = { bytes: bytes.length, sha256: hex_(sha256_(bytes)) };
    return { outcome: 'PARSED' };
  }
  throw err_('E-K4-SETUP', 'QA format check: no ' + method);
}

function qafDerived_(body) {
  var key = body.parent_source_id + '\n' + body.method + '\n' + body.path;
  if (!body.file) return qaf_.derived[key] ? { outcome: 'REGISTERED', source_id: qaf_.derived[key] } : { outcome: 'NONE' };
  var parent = qaf_.sources[body.parent_source_id];
  var family = parent.media_type === 'message/rfc822' ? 'EML' : (parent.media_type === 'application/zip' ? 'ZIP' : 'OTHER');
  var depth = parent.depth + 1;
  if ((family === 'ZIP' && depth > TFAI_QAF.ZIP_DEPTH) || (family === 'EML' && depth > TFAI_QAF.EML_DEPTH)) {
    qaf_.refusals.push('E-CONTAINER-LIMIT');
    throw err_('E-CONTAINER-LIMIT', 'nesting');
  }
  var m = body.file.m1;
  var id = 'qaf-' + (++qaf_.n);
  var mime = TFAI_IN.EXT[(String(body.name).match(/\.([A-Za-z0-9]{1,5})$/) || [])[1]] || m.mime_type;
  qaf_.sources[id] = { id: id, top: parent.top, depth: depth, media_type: mime, name: body.name, parent: parent.id,
                       method: body.method, path: body.path, size: Number(body.file.bytes_read),
                       sha256: body.file.sha256, drive_mime: m.mime_type, file_id: body.file.file_id };
  qaf_.derived[key] = id;
  if (TFAI_QAF.ACTION[mime]) qaf_.queue.push(qafItem_(qaf_.sources[id], body.file.file_id, m.head_revision));
  return { outcome: 'REGISTERED', source_id: id };
}

function qafItem_(src, fileId, revision) {
  return { company_id: qaf_.cid, source_id: src.id, copy_file_id: fileId, copy_revision: revision,
           media_type: src.media_type, name: src.name, size: src.size, action: TFAI_QAF.ACTION[src.media_type],
           derived: src.depth > 0, depth: src.depth };
}

// What K3's work list adds to an item when it is listed (wp03_formats.sql tfai_agent_work, R1A2-REV-004): the members and
// bytes its top container holds already, not counting the item's own.
function qafTotals_(it) {
  var src = qaf_.sources[it.source_id];
  var members = 0, bytes = 0;
  Object.keys(qaf_.sources).forEach(function (k) {
    var d = qaf_.sources[k];
    if (d.parent && d.top === src.top && d.parent !== src.id) { members += 1; bytes += d.size; }
  });
  it.container_members = members;
  it.container_bytes = bytes;
  return it;
}

function tfaiQaFormats() {
  var props = PropertiesService.getScriptProperties();
  var inId = String(props.getProperty('TFAI_QAF_IN') || '').trim();
  var outId = String(props.getProperty('TFAI_QAF_OUT') || '').trim();
  if (!TFAI_IN.ID_RE.test(inId) || !TFAI_IN.ID_RE.test(outId) || inId === outId) {
    throw err_('E-K4-SETUP', 'set TFAI_QAF_IN and TFAI_QAF_OUT to two different Drive folder ids');
  }
  if (inList_(outId, []).length) throw err_('E-K4-SETUP', 'TFAI_QAF_OUT must be empty: use a new folder each run');
  var ctx = { kind: 'QA', props: props, url: 'https://qa.invalid', cred: null, digest: new Array(65).join('0'),
              budget: 330000, start: Date.now(), parents: {}, worked: {} };
  qaf_ = { ctx: ctx, cid: '00000000-0000-4000-8000-000000000a01', sources: {}, derived: {},
           queue: [], refusals: [], n: 0 };
  var job = { cid: qaf_.cid, processed: outId, versions: { INBOX: 1, PROCESSED: 1 } };
  var top = [];
  inList_(inId, []).forEach(function (f) {
    if (f.mimeType === TFAI_IN.FOLDER) return;
    var mime = TFAI_IN.EXT[(String(f.name).match(/\.([A-Za-z0-9]{1,5})$/) || [])[1]] || String(f.mimeType);
    var src = { id: 'qaf-' + (++qaf_.n), depth: 0, media_type: mime, name: String(f.name), size: Number(f.size || 0),
                drive_mime: String(f.mimeType) };
    src.top = src.id;
    qaf_.sources[src.id] = src;
    top.push(src);
    if (TFAI_QAF.ACTION[mime]) qaf_.queue.push(qafItem_(src, f.id, String(f.headRevisionId || '')));
  });
  var errors = {};
  try {
    while (qaf_.queue.length) {
      var it = qaf_.queue.shift();
      if (Date.now() - ctx.start > ctx.budget) throw err_('E-QAF-TIME', 'out of time');
      try {
        inWorkOne_(ctx, job, qafTotals_(it));
      } catch (e) {
        errors[it.source_id] = String(e.code || e.message || e);
      }
    }
    var out = { tfai: 'TFAI-QA-FORMATS v1', version: TFAI_QAF.VERSION, agent: TFAI_IN.VERSION, files: {},
                refusals: qaf_.refusals, seconds: Math.round((Date.now() - ctx.start) / 1000) };
    top.sort(function (a, b) { return a.name < b.name ? -1 : 1; }).forEach(function (s) {
      out.files[s.name] = qafReport_(s, errors);
    });
    var line = JSON.stringify(out);
    props.setProperty('TFAI_QAF_LAST', line.length < 9000 ? line : JSON.stringify({ tfai: out.tfai, too_long: line.length }));
    console.log(line);
    return out;
  } finally {
    qaf_ = null;
  }
}

// one source's result: Drive's type, the close or the parse, its derived sources depth first
function qafReport_(s, errors) {
  var r = { drive_mime: s.drive_mime };
  if (s.close) r.close = s.close;
  if (s.parsed) r.parsed = s.parsed;
  if (errors[s.id]) r.error = errors[s.id];
  var kids = Object.keys(qaf_.sources).map(function (k) { return qaf_.sources[k]; })
    .filter(function (x) { return x.parent === s.id; })
    .sort(function (a, b) { return a.path < b.path ? -1 : 1; });
  if (kids.length) {
    r.derived = kids.map(function (k) {
      var d = { method: k.method, path: k.path.replace(/^[0-9.]+\//, ''), depth: k.depth, mime: k.media_type,
                drive_mime: k.drive_mime, size: k.size, sha256: k.sha256 };
      if (k.method === 'DRIVE_CONVERT_CSV') {
        d.text = Utilities.newBlob(DriveApp.getFileById(k.file_id).getBlob().getBytes()).getDataAsString('UTF-8');
      }
      var sub = qafReport_(k, errors);
      delete sub.drive_mime;
      Object.keys(sub).forEach(function (x) { d[x] = sub[x]; });
      return d;
    });
  }
  return r;
}
