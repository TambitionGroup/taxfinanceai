/**
 * TaxFinanceAI K4, desk module (Google Apps Script, V8 runtime). WP-12 (TFAI-DEC-R1B-002; FU-36 to FU-39).
 *
 * Writes what K3 orders into the Owner's Google Drive. It shares the Apps Script project with backup.js and intake.js and
 * uses their helpers. It has no trigger of its own: dkStep_ runs at the end of an intake run (a wake-up starts one) and
 * at the end of the nightly run. K3 hands over the open work with agent_desk_next and records each answer with
 * agent_desk_ack:
 *
 *   folders  find the named folder in its parent, or make it: 10-Governance and 60-Daily-Logs in the main folder,
 *            40-CPA-Worksheets, 50-Corp-Reports, 70-Employee-Private and 90-Archive in a company folder, and the years.
 *            Two folders of one name are reported, neither is used.
 *   moves    a folder K3 has on record gets the name of its fiscal year, and its place under the folder above when that is
 *            another one: the same folder with the same files. Nothing in it is touched.
 *   notes    append lines to a Google Doc: the temporary requirements, and the event log of a year. Every line starts with
 *            its number; a line whose number the document already holds is not appended again (a lost answer).
 *   output   build one report from K3's specification as XLSX, PDF or CSV, add up the control totals again, write the files,
 *            read back their checksums, then move the files of the earlier version to 90-Archive. The papers for the CPA
 *            (step 5 of the next version) have two layouts of their own: PAPER, a leadsheet with empty places for the
 *            initials, and LETTER, a letter of the firm. Their pages are broken here, and each one says that it is a draft.
 *            REPORT (step 7) is a report of the books: a check that fails stands at its top with both amounts.
 *   ZIP      (WP-16, FU-78) an output of the kind ZIP names files by their Drive id. Each one is read, compared with its
 *            recorded SHA-256 and put in unchanged; one that differs or is gone stops the whole ZIP.
 *
 *   job      one step for a client (Owner order of 2026-12-25), one at a time:
 *            SHARE    the Processed folder of the company, to read, with the client's Google account; Drive sends no e-mail;
 *            UNSHARE  that share is taken back, by the id Drive gave it, or by the address when the id never arrived;
 *            COPY     a report made for the client, into 99-From-CPA/YYYY of the client's Inbox;
 *            NAME     the copy of an accepted invoice in the Processed folder gets the name of its number (2026-12-27);
 *            MAIL     the reminder of open to-dos, sent from the account of this script. K3 names the account the Owner signs
 *                     in with; any other account sends nothing (E-MAIL-SENDER). The text comes with the order.
 *
 *   mailbox  (Owner order of 2026-12-25) the invoices that arrive by e-mail. Before an Inbox is read (intake.js inRequest_),
 *            the Gmail account of the Owner is read, with a read-only permission, and there only the messages with the
 *            label K3 names for the company (@Corp/Invoice/<code>). Their attachments, or the message as a PDF when it has none,
 *            are saved as new files in the folder for expense invoices of that Inbox. There they wait for the CPA like every
 *            other file. A message is saved once; the mailbox itself is never changed.
 *            Outlook (step 7, OD-206): the same for the mail folder that K3 names for the company (Invoice <code>). The server
 *            reads it with the permission that the Owner gave at Microsoft; this script asks the server and holds no permission.
 *
 * The module calculates nothing but the control totals and decides nothing. It changes only what it made: a line is
 * added to its own documents, a file is moved only when it is the one K3 has on record and its content is unchanged, a folder
 * gets another name only when K3 has it on record, and only a share it made is taken back. It deletes and trashes nothing. A fault is reported to K3 by its code and never stops an intake or a backup run.
 * Synthetic data only in tests.
 */

var TFAI_DK = {
  VERSION: 'k4-desk-11',
  TOP: 'TaxFinanceAI',        // the main folder; no other folder is written to
  ROUNDS: 60,
  MIN_MS: 120000,             // a round is not started with less time left: a ZIP of 100 files or 40 MB is one round
  DOC: 'application/vnd.google-apps.document',
  FOLDER: 'application/vnd.google-apps.folder',
  XLSX: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  PDF: 'application/pdf',
  CSV: 'text/csv',
  ZIP: 'application/zip',
  FROM_CPA: '99-From-CPA',    // as TFAI_IN.FROM_CPA
  MAILS: 30,                  // the last reminders sent are remembered, so that a lost answer sends none twice
  META: 'id,name,mimeType,trashed,parents,size,sha256Checksum,appProperties',
  MAIL_PAGES: 10,             // pages of 500 messages read of a label
  INITIALS: ['Prepared by: ____________  Date: ____________', 'Reviewed by: ____________  Date: ____________'],
  NARROW: 5,                  // a paper with at most so many columns is printed upright
  MAIL_CLOSED: ['E-MAIL-SIGNIN', 'E-MAIL-KEY', 'E-MAIL-SECRET', 'E-MAIL-WIDE'],  // Outlook gives nothing until the Owner has done something
  MAIL_SMALL: 30000,          // a picture inside the text below this size is a logo or a signature
  // cell styles of the workbook (dkStyles_)
  S: { TEXT: 0, HEAD: 1, MONEY: 2, DATE: 3, INT: 4, SUM_MONEY: 5, SUM_INT: 6, TITLE: 7, DECIMAL: 8, SUM_DATE: 9, WRAP: 10, WRAP_HEAD: 11 },
};

/** The open desk work of this run. run: a context with url, cred, budget and start. Never throws. */
function dkStep_(run) {
  var ctx = { url: run.url, cred: run.cred, budget: run.budget, start: run.start };
  var out = { outcome: 'IDLE', folders: 0, lines: 0, files: 0, jobs: 0, codes: [] };
  try {
    for (var n = 0; n < TFAI_DK.ROUNDS; n++) {
      if (inLeft_(ctx) < TFAI_DK.MIN_MS) {
        out.outcome = 'LATER';
        return out;
      }
      var next = inCall_(ctx, 'agent_desk_next', {}, '-');
      if (next.blocked) out.blocked = next.blocked;
      out.later = next.later || 0;  // seconds until the next reminder is due
      var moves = next.moves || [];
      if (!moves.length && !next.folders.length && !next.notes.length && !next.output && !next.job) return out;  // K3 asks for a failed one again later
      out.outcome = 'DONE';
      if (moves.length) dkFolders_(ctx, moves, out, dkMove_);
      if (next.folders.length) dkFolders_(ctx, next.folders, out, dkFolder_);
      next.notes.forEach(function (d) { dkNotes_(ctx, d, out); });
      if (next.output) dkOutput_(ctx, next.output, out);
      if (next.job) dkJob_(ctx, next.job, out);
    }
    out.outcome = 'LATER';
  } catch (e) {
    out.outcome = 'FAILED';
    out.codes.push(e.code || 'E-K4');
  }
  return out;
}

// the answer to one order: work() returns the fields, a fault becomes its code
function dkTry_(out, answer, work) {
  try {
    var r = work();
    Object.keys(r).forEach(function (k) { answer[k] = r[k]; });
  } catch (e) {
    answer.code = /^E-[A-Z0-9-]{1,60}$/.test(e.code || '') ? e.code : 'E-DESK-DRIVE';
    if (e.path !== undefined) answer.path = e.path;
    out.codes.push(answer.code);
  }
  return answer;
}

function dkMeta_(id) {
  var x;
  try {
    x = Drive.Files.get(id, { fields: TFAI_DK.META });
  } catch (e) {
    return null;
  }
  return x && !x.trashed ? x : null;
}

// Drive's own checksum; read from the bytes while Drive has none yet
function dkSum_(x) {
  return x.sha256Checksum || checksum_(DriveApp.getFileById(x.id));
}

function dkIn_(x, parentId) {
  return (x.parents || []).indexOf(parentId) >= 0;
}

// the one item of this name and type in a folder; null when there is none
function dkFind_(parentId, name, mime) {
  var found = inList_(parentId).filter(function (x) { return x.name === name && x.mimeType === mime; });
  if (found.length > 1) throw err_('E-DESK-DOUBLE', 'two items of one name');
  return found.length ? found[0].id : null;
}

// ------------------------------------------------------------------------------------------ folders
function dkFolders_(ctx, orders, out, work) {
  var acks = orders.map(function (f) {
    var a = { path: f.path, parent_id: f.parent_id };
    if (f.company_id) a.company_id = f.company_id;
    return dkTry_(out, a, function () { return { folder_id: work(f) }; });
  });
  inCall_(ctx, 'agent_desk_ack', { folders: acks }, '-');
  out.folders += acks.filter(function (a) { return a.folder_id; }).length;
}

function dkFolder_(f) {
  if (f.path === '') {  // the main folder is only checked, never made
    var top = dkMeta_(f.folder_id);
    if (!top || top.mimeType !== TFAI_DK.FOLDER || top.name !== TFAI_DK.TOP) throw err_('E-DESK-MAIN', 'not the main folder');
    return top.id;
  }
  var up = dkMeta_(f.parent_id);
  if (!up || up.mimeType !== TFAI_DK.FOLDER) throw err_('E-DESK-PARENT', 'the folder above is gone');
  return dkFind_(f.parent_id, f.name, TFAI_DK.FOLDER)
    || Drive.Files.create({ name: f.name, mimeType: TFAI_DK.FOLDER, parents: [f.parent_id] }, null, { fields: 'id' }).id;
}

// the folder keeps its id and its files; a run whose answer was lost finds the name and the place done
function dkMove_(f) {
  var x = dkMeta_(f.folder_id);
  if (!x || x.mimeType !== TFAI_DK.FOLDER) throw err_('E-DESK-GONE', 'the folder is not there');
  var up = dkMeta_(f.parent_id);
  if (!up || up.mimeType !== TFAI_DK.FOLDER) throw err_('E-DESK-PARENT', 'the folder above is gone');
  var where = { fields: 'id' };
  if (!dkIn_(x, f.parent_id)) {
    where.addParents = f.parent_id;
    where.removeParents = (x.parents || []).join(',');
  }
  if (x.name !== f.name || where.addParents) Drive.Files.update({ name: f.name }, x.id, null, where);
  return x.id;
}

// ------------------------------------------------------------------------------------------ documents
function dkNotes_(ctx, d, out) {
  var a = dkTry_(out, { path: d.path, parent_id: d.parent_id }, function () {
    var id = d.doc_id;
    if (id) {
      var x = dkMeta_(id);
      if (!x || x.mimeType !== TFAI_DK.DOC || !dkIn_(x, d.parent_id)) throw err_('E-DESK-GONE', 'the document is not there');
    } else {
      if (!dkMeta_(d.parent_id)) throw err_('E-DESK-PARENT', 'the folder above is gone');
      id = dkFind_(d.parent_id, d.name, TFAI_DK.DOC)
        || Drive.Files.create({ name: d.name, mimeType: TFAI_DK.DOC, parents: [d.parent_id] }, null, { fields: 'id' }).id;
    }
    d.entries.forEach(function (e) {
      if (e.line.indexOf(e.key + ' | ') !== 0 || hex_(sha256_(utf8_(e.line))) !== e.sha256) {
        throw err_('E-DESK-HASH', 'a line differs from its hash');
      }
    });
    var doc = DocumentApp.openById(id);
    var body = doc.getBody();
    var have = {};
    body.getText().split('\n').forEach(function (line) { have[line.split(' | ')[0]] = true; });
    d.entries.forEach(function (e) { if (!have[e.key]) body.appendParagraph(e.line); });
    doc.saveAndClose();
    return { folder_id: id, keys: d.entries.map(function (e) { return e.key; }) };
  });
  inCall_(ctx, 'agent_desk_ack', { notes: a }, '-');
  if (!a.code) out.lines += a.keys.length;
}

// ------------------------------------------------------------------------------------------ reports
function dkOutput_(ctx, o, out) {
  var a = dkTry_(out, { output_id: o.output_id }, function () {
    if (hex_(sha256_(utf8_(o.spec))) !== o.spec_sha256) throw err_('E-OUTPUT-SPEC', 'the specification differs from its hash');
    var spec = JSON.parse(o.spec);
    var totals = dkTotals_(spec);
    if (JSON.stringify(totals.map(dkTotalKey_)) !== JSON.stringify(o.totals.map(dkTotalKey_))) {
      throw err_('E-OUTPUT-TOTALS', 'a control total differs');
    }
    dkSecrets_(spec, o.secrets);
    if (o.logo) spec.logo_data = o.logo;  // step 7: the picture on a quote or an invoice; the specification names it by its fingerprint
    dkFolderThere_(o.folder_id, o.path);
    if (o.archive) dkFolderThere_(o.archive.folder_id, o.archive.path);
    var files = o.formats.map(function (fmt) { return dkFile_(o, spec, totals, fmt); });
    return { spec_sha256: o.spec_sha256, totals: totals, files: files, archived: o.archive ? dkArchive_(o.archive) : [] };
  });
  var r = inCall_(ctx, 'agent_desk_ack', { output: a }, '-');
  if (r.state === 'WRITTEN') out.files += a.files.length;
  else if (!a.code) out.codes.push(r.code);
}

// WP-14 (FU-40): an employee's number stands in the order as a mark; the Worker sends the numbers beside it. They go into the
// file only: not into the answer, the log or a property. A number that did not come stops the file.
function dkSecrets_(spec, secrets) {
  spec.sheets.forEach(function (sh) {
    sh.rows.forEach(function (r) {
      r.forEach(function (v, k) {
        if (typeof v !== 'string' || v.indexOf('{{SIN:') < 0) return;
        r[k] = v.replace(/\{\{SIN:([0-9a-f-]{36})\}\}/g, function (all, id) {
          var n = (secrets || {})[id];
          if (!/^[0-9]{3} [0-9]{3} [0-9]{3}$/.test(n || '')) throw err_('E-SIN-KEY', 'a number did not come with the order');
          return n;
        });
      });
    });
  });
}

function dkTotalKey_(t) {
  return [t.sheet, t.column, t.total];
}

function dkFolderThere_(id, path) {
  var x = dkMeta_(id);
  if (x && x.mimeType === TFAI_DK.FOLDER) return;
  var e = err_('E-DESK-GONE', 'the folder is not there');
  e.path = path;
  throw e;
}

// One file of the report: the one written by a run whose answer was lost, else a new one; its checksum is read back.
function dkFile_(o, spec, totals, fmt) {
  var name = o.name + '.' + fmt.toLowerCase();
  var x = null;
  inList_(o.folder_id, [['tfai_output', o.output_id], ['tfai_format', fmt]]).forEach(function (f) {
    var m = dkMeta_(f.id);
    if (!x && m && m.name === name && (m.appProperties || {}).tfai_sha256 === dkSum_(m)) x = m;
  });
  if (!x) {
    var bytes = fmt === 'XLSX' ? dkXlsx_(spec, totals, o.name) : fmt === 'PDF' ? dkPdf_(spec, totals, o.name)
      : fmt === 'CSV' ? dkCsv_(spec) : fmt === 'ZIP' ? dkZip_(spec, name) : null;
    if (!bytes) throw err_('E-OUTPUT-FORMAT', 'a format this version does not write');
    var sha = hex_(sha256_(bytes));
    var id = Drive.Files.create({ name: name, mimeType: TFAI_DK[fmt], parents: [o.folder_id],
                                  appProperties: { tfai_output: o.output_id, tfai_format: fmt, tfai_sha256: sha } },
                                Utilities.newBlob(bytes, TFAI_DK[fmt], name), { fields: 'id' }).id;
    x = dkMeta_(id);
    if (!x || dkSum_(x) !== sha) throw err_('E-OUTPUT-CHECKSUM', 'the file in Drive differs');
  }
  return { format: fmt, file_id: x.id, name: x.name, size_bytes: Number(x.size), sha256: dkSum_(x), folder_id: o.folder_id };
}

// The files of the earlier version go to the archive folder. One that was changed, moved or removed stays as it is.
function dkArchive_(a) {
  return a.files.map(function (f) {
    var x = dkMeta_(f.file_id);
    var state = !x ? 'GONE' : dkIn_(x, a.folder_id) ? 'MOVED' : dkSum_(x) !== f.sha256 ? 'CHANGED'
      : !dkIn_(x, a.from_id) ? 'ELSEWHERE' : 'MOVE';
    if (state === 'MOVE') {
      Drive.Files.update({}, x.id, null, { addParents: a.folder_id, removeParents: a.from_id, fields: 'id,parents' });
      state = 'MOVED';
    }
    return { file_id: f.file_id, state: state };
  });
}

// ------------------------------------------------------------------------------------------ for a client
function dkJob_(ctx, j, out) {
  var a = dkTry_(out, { kind: j.kind, id: j.id }, function () {
    if (j.kind === 'SHARE') return { result_id: dkShare_(j) };
    if (j.kind === 'UNSHARE') return dkUnshare_(j);
    if (j.kind === 'COPY') return { result_id: dkCopy_(j) };
    if (j.kind === 'NAME') return dkName_(j);
    if (j.kind === 'MOVE') return dkPlace_(j);
    if (j.kind === 'MAIL') return dkMail_(j);
    throw err_('E-DESK-JOB', 'a step this version does not know');
  });
  inCall_(ctx, 'agent_desk_ack', { job: a }, '-');
  if (!a.code) out.jobs += 1;
}

// the id of the permission; Drive answers the one that is there when the same account is named again
function dkShare_(j) {
  var x = dkMeta_(j.folder_id);
  if (!x || x.mimeType !== TFAI_DK.FOLDER) throw err_('E-DESK-GONE', 'the folder is not there');
  return Drive.Permissions.create({ type: 'user', role: 'reader', emailAddress: j.email }, j.folder_id,
                                  { sendNotificationEmail: false, fields: 'id' }).id;
}

function dkUnshare_(j) {
  var there = function () {
    return (Drive.Permissions.list(j.folder_id, { fields: 'permissions(id,type,role,emailAddress)', pageSize: 100 }).permissions || [])
      .filter(function (p) {
        return j.permission_id ? p.id === j.permission_id
          : p.type === 'user' && p.role === 'reader' && !!j.email && dkGmail_(p.emailAddress) === dkGmail_(j.email);
      });
  };
  if (dkMeta_(j.folder_id)) {
    there().forEach(function (p) { Drive.Permissions.remove(j.folder_id, p.id); });
    if (there().length) throw err_('E-DESK-SHARE', 'the share is still there');
  }
  return {};
}

// one account of Google however its address is written: Gmail ignores case, dots and what follows a plus sign
function dkGmail_(a) {
  var m = /^([^@]+)@(gmail|googlemail)\.com$/.exec(String(a || '').toLowerCase());
  return m ? m[1].split('+')[0].replace(/\./g, '') + '@gmail.com' : String(a || '').toLowerCase();
}

// the folder at the end of a path of names; what is missing on the way is made
function dkPath_(root, path) {
  return path.reduce(function (parent, name) {
    return dkFind_(parent, name, TFAI_DK.FOLDER)
      || Drive.Files.create({ name: name, mimeType: TFAI_DK.FOLDER, parents: [parent] }, null, { fields: 'id' }).id;
  }, root);
}

// the copy an earlier run made, else a new one; the folders on the way are made when they are missing
function dkCopy_(j) {
  if (!dkMeta_(j.id)) throw err_('E-DESK-GONE', 'the report is not there');
  if (!dkMeta_(j.folder_id)) throw err_('E-DESK-PARENT', 'the Inbox is not there');
  if (j.path[0] !== TFAI_DK.FROM_CPA) throw err_('E-DESK-JOB', 'not the folder for the reports of the CPA');
  var to = dkPath_(j.folder_id, j.path);
  var have = inList_(to, [['tfai_copy_of', j.id]]);
  return have.length ? have[0].id
    : Drive.Files.copy({ name: j.name, parents: [to], appProperties: { tfai_copy_of: j.id } }, j.id, { fields: 'id' }).id;
}

// the copy of an accepted invoice in the Processed folder gets the name of its number; its content and place stay
function dkName_(j) {
  var x = dkMeta_(j.id);
  if (!x) throw err_('E-DESK-GONE', 'the copy is not there');
  if (x.name !== j.name) Drive.Files.update({ name: j.name }, j.id, null, { fields: 'id,name' });
  return {};
}

// the copy of a file that a person corrected or took out goes to the folder of its year, or to the archive; its content stays
function dkPlace_(j) {
  var x = dkMeta_(j.id);
  if (!x) throw err_('E-DESK-GONE', 'the copy is not there');
  if (!dkMeta_(j.folder_id)) throw err_('E-DESK-PARENT', 'the folder is not there');
  var p = j.path || [];
  var year = /^[0-9]{4}(-[0-9]{1,2})?$/;
  if (!(p.length === 0 || (p.length === 1 && year.test(p[0])) || (p.length === 2 && p[0] === '90-Archive' && year.test(p[1])))) throw err_('E-DESK-JOB', 'not a folder for a copy');
  var to = dkPath_(j.folder_id, p);
  if (dkIn_(x, to)) return {};
  Drive.Files.update({}, x.id, null, { addParents: to, removeParents: (x.parents || []).join(','), fields: 'id,parents' });
  return {};
}

function dkMail_(j) {
  var props = PropertiesService.getScriptProperties();
  var sent = JSON.parse(props.getProperty('TFAI_DK_MAILS') || '[]');
  if (sent.indexOf(j.id) >= 0) return {};
  var me = Drive.About.get({ fields: 'user(emailAddress)' }).user.emailAddress;
  if (!j.sender || String(me).toLowerCase() !== String(j.sender).toLowerCase()) throw err_('E-MAIL-SENDER', 'another account');
  if (!j.email || !j.subject || !j.body) throw err_('E-DESK-JOB', 'a reminder without its text');
  if (MailApp.getRemainingDailyQuota() < 1) throw err_('E-MAIL-QUOTA', 'no e-mail left today');
  MailApp.sendEmail({ to: j.email, subject: j.subject, body: j.body, name: 'TaxFinanceAI' });
  props.setProperty('TFAI_DK_MAILS', JSON.stringify(sent.concat([j.id]).slice(-TFAI_DK.MAILS)));
  return {};
}

// ------------------------------------------------------------------------------------------ the mailbox (OD-024, AD-04)
// The invoices of one company that arrived by e-mail. Returns { files, codes, more }; more: messages wait for the next run.
// Gmail and Outlook are read one after the other. A fault of one is told to K3 and keeps neither the other nor the Inbox from being read.
function mbStep_(ctx, job) {
  var out = { files: 0, codes: [], more: false };
  var call = function (step, more, raw) {
    var b = { company_id: job.cid, request_id: job.req.request_id, step: step };
    Object.keys(more || {}).forEach(function (k) { b[k] = more[k]; });
    return inCall_(ctx, 'agent_mail', b, job.cid, raw);
  };
  var a = call('START');
  (a.label ? [mbGmail_(a)] : []).concat(a.outlook ? [mbOutlook_(call)] : []).forEach(function (box) {
    if (!out.more) mbBox_(ctx, job, a, box, call, out);
  });
  return out;
}

// One mailbox: list() names its messages, open() reads one and bytes() one of its files; words: how K3 is asked about it
function mbBox_(ctx, job, a, box, call, out) {
  var ask = function (step, more) { return call(step, Object.assign({}, box.words, more)); };
  var found = function (list, code) {
    var b = {};
    b[box.key] = list;
    if (code) b.code = code;
    return ask('FOUND', b).open;
  };
  var list;
  try {
    list = box.list();
  } catch (e) {
    var code = mbCode_(e, 'E-MAIL-BOX');
    found([], code);
    if (code !== 'E-MAIL-LABEL') out.codes.push(code);
    return;
  }
  var open = 0;
  for (var i = 0; i === 0 || i < list.length; i += box.chunk) open = found(list.slice(i, i + box.chunk));
  while (open) {
    if (inLeft_(ctx) < TFAI_DK.MIN_MS) {
      out.more = true;
      return;
    }
    var ids = ask('NEXT').messages;
    if (!ids.length) return;
    for (var n = 0; n < ids.length; n++) {
      var m = mbOne_(job, a, box, ids[n]);
      if (!m.code) out.files += m.files.length; else if (m.code !== 'E-MAIL-TWO' && m.code !== 'E-MAIL-OWN') out.codes.push(m.code);
      ask('DONE', { message: m });
      if (TFAI_DK.MAIL_CLOSED.indexOf(m.code) >= 0) return;  // the mailbox is closed, the message is not at fault
    }
  }
}

function mbCode_(e, other) {
  return /^E-MAIL-[A-Z-]{1,40}$/.test(e.code || '') ? e.code : other;
}

// The mailbox of the Owner in Gmail, read by this script itself
function mbGmail_(a) {
  var box = { words: {}, key: 'ids', chunk: 500 };
  box.list = function () {
    var l = mbList_(a);
    box.label = l.label;
    box.others = l.others;
    box.me = l.me;
    return l.ids;
  };
  box.open = function (id, out) { return mbMessage_(box, id, out); };
  box.bytes = function (id, p) {
    return mbBytes_(p.body.attachmentId ? Gmail.Users.Messages.Attachments.get('me', id, p.body.attachmentId).data : p.body.data);
  };
  return box;
}

// The mailbox of the Owner in Outlook (step 7, OD-206). The server reads it with the permission the Owner gave there; this script gets the messages of the
// one folder K3 names for the company, never the permission. A message has the same form as one of Gmail
function mbOutlook_(call) {
  var words = { box: 'OUTLOOK' };
  var ask = function (step, more, raw) { return call(step, Object.assign({}, words, more), raw); };
  return {
    words: words, key: 'messages', chunk: 200,
    list: function () { return ask('LOOK').messages; },
    open: function (id, out) {
      var r = ask('OPEN', { id: id });
      out.received_at = new Date(r.message.received_at).toISOString();
      out.sender = r.message.sender.slice(0, 500);
      out.subject = r.message.subject.slice(0, 500);
      out.skipped = r.skipped;  // links to files in a cloud store: their files are not in the message
      if (r.message.own) throw err_('E-MAIL-OWN', 'written by this account');
      return r.parts;
    },
    bytes: function (id, p) { return ask('PART', { id: id, part: p.body.attachmentId }, true); },
  };
}

// the messages with the label of the company, in the account the Owner signs in with; spam and trash are not listed
function mbList_(a) {
  if (typeof Gmail === 'undefined') throw err_('E-MAIL-ACCESS', 'the Gmail service is not switched on');
  var me = Drive.About.get({ fields: 'user(emailAddress)' }).user.emailAddress;
  if (!a.account || String(me).toLowerCase() !== String(a.account).toLowerCase()) throw err_('E-MAIL-ACCOUNT', 'another account');
  var labels = Gmail.Users.Labels.list('me').labels || [];
  var label = labels.filter(function (l) {
    return String(l.name).toLowerCase() === a.label.toLowerCase();
  })[0];
  if (!label) throw err_('E-MAIL-LABEL', 'no such label');
  var ids = [];
  var token = null;
  for (var n = 0; n < TFAI_DK.MAIL_PAGES; n++) {
    var page = Gmail.Users.Messages.list('me', { labelIds: [label.id], maxResults: 500, pageToken: token || undefined });
    (page.messages || []).forEach(function (m) { ids.push(m.id); });
    token = page.nextPageToken || null;
    if (!token) break;
  }
  // the labels of the other companies of this account: a message with two of them waits for a person
  var others = (a.others || []).map(function (n) { return String(n).toLowerCase(); });
  return { label: label.id, ids: ids, me: String(me).toLowerCase(),
           others: labels.filter(function (l) { return others.indexOf(String(l.name).toLowerCase()) >= 0; }).map(function (l) { return l.id; }) };
}

// one message of Gmail: who sent it and when, and its parts
function mbMessage_(box, id, out) {
  var m = Gmail.Users.Messages.get('me', id, { format: 'full' });
  var on = m.labelIds || [];
  // the label is asked of the message itself once more: a message without it is not opened further
  if (on.indexOf(box.label) < 0 || on.indexOf('TRASH') >= 0 || on.indexOf('SPAM') >= 0) throw err_('E-MAIL-MOVED', 'the label is gone');
  var head = function (name) {
    return String(((m.payload.headers || []).filter(function (h) { return h.name.toLowerCase() === name; })[0] || {}).value || '').replace(/[\u0000-\u001f\u007f]+/g, ' ');
  };
  out.received_at = new Date(Number(m.internalDate)).toISOString();
  out.sender = head('from').slice(0, 500);
  out.subject = head('subject').slice(0, 500);
  out.skipped = 0;
  if (box.others.some(function (l) { return on.indexOf(l) >= 0; })) throw err_('E-MAIL-TWO', 'the labels of two companies');
  // an answer that this account wrote to someone else; one it sent to itself is read
  if (on.indexOf('SENT') >= 0 && (head('to') + ' ' + head('cc')).toLowerCase().indexOf(box.me) < 0) throw err_('E-MAIL-OWN', 'written by this account');
  var parts = { files: [], html: [], text: [] };
  mbParts_(m.payload, parts);
  return parts;
}

// one message: what of it was saved, or why nothing was
function mbOne_(job, a, box, id) {
  var out = { id: id };
  try {
    var parts = box.open(id, out);
    var day = Utilities.formatDate(new Date(out.received_at), 'America/Toronto', 'yyyy-MM-dd');
    var who = (/^\s*"?([^"<]*?)"?\s*</.exec(out.sender) || [])[1] || out.sender.replace(/^.*@|>.*$/g, '');
    var first = day + ' ' + mbName_(who, 40);
    var save = [];
    var inline = 0;
    parts.files.forEach(function (p) {
      var name = mbName_(p.filename, 120);
      var mime = inMimeOf_(name) || (TFAI_IN.MEDIA.indexOf(p.mimeType) >= 0 ? p.mimeType : null);
      if (mbSmall_(p, mime)) return;
      if (!mime || !(p.body.size > 0) || p.body.size > TFAI_IN.MAX_SIZE || save.length === 100) {
        out.skipped += 1;
        return;
      }
      if (mbInText_(p, mime)) inline += 1;
      save.push({ name: first + ' - ' + name, mime: mime, bytes: function () { return box.bytes(id, p); } });
    });
    // an invoice in the text itself: the message is printed, rebuilt first as every HTML of an e-mail; pictures inside the text are no attachment
    if (save.length === inline) {
      save.push({ name: first + ' - ' + mbName_(out.subject || 'E-mail', 100) + '.pdf', mime: 'application/pdf', bytes: function () {
        return mbPrint_(out, day, parts);
      } });
    }
    var folder;
    try {
      var year = (a.folders.periods || []).filter(function (y) { return y.from <= day && day <= y.to; })[0];  // the fiscal year of the day
      folder = dkPath_(job.inbox, (year ? year.path : a.folders.years[day.slice(0, 4)] || day.slice(0, 4) + '/' + a.folders.name).split('/'));
    } catch (e) {
      throw err_('E-MAIL-FOLDER', 'the folder for the invoices');
    }
    out.files = save.map(function (f, n) {
      var have = inList_(folder, [['tfai_mail', id], ['tfai_part', String(n)]]);  // from a run whose answer was lost
      if (have.length) return have[0].id;
      var blob = Utilities.newBlob(f.bytes(), f.mime, f.name);
      try {
        return Drive.Files.create({ name: f.name, mimeType: f.mime, parents: [folder], appProperties: { tfai_mail: id, tfai_part: String(n) } },
                                  blob, { fields: 'id' }).id;
      } catch (e) {
        throw err_('E-MAIL-FOLDER', 'the folder takes no file');
      }
    });
    return out;
  } catch (e) {
    delete out.files;
    out.code = mbCode_(e, 'E-MAIL-READ');
    return out;
  }
}

// the leaves of a message as Gmail decoded it, also those of a message inside it: named ones are files, the others its text
function mbParts_(p, out) {
  if (p.parts && p.parts.length) {
    p.parts.forEach(function (x) { mbParts_(x, out); });
  } else if (p.filename) {
    if (!/\.(ics|p7s|asc|vcf)$/i.test(p.filename)) out.files.push(p);  // an invitation, a signature or a card is no document
  } else if (p.body && p.body.data && (p.mimeType === 'text/html' || p.mimeType === 'text/plain')) {
    out[p.mimeType === 'text/html' ? 'html' : 'text'].push(p);
  }
}

// a small picture that belongs to the text (a logo, the picture of a signature)
function mbSmall_(p, mime) {
  return p.body.size < TFAI_DK.MAIL_SMALL && mbInText_(p, mime);
}

// a picture inside the text, of any size
function mbInText_(p, mime) {
  return /^image\//.test(mime || p.mimeType)
    && (p.headers || []).some(function (h) { return /^(content-id|x-attachment-id)$/i.test(h.name) || (/^content-disposition$/i.test(h.name) && /^\s*inline/i.test(h.value)); });
}

// a field of bytes: the advanced service gives bytes, the interface itself base64url text
function mbBytes_(d) {
  return typeof d === 'string' ? Utilities.base64DecodeWebSafe(d + '==='.slice(0, (4 - d.length % 4) % 4)) : d;
}

// a name from outside as a file name: the end stays, it says the type
function mbName_(v, max) {
  var s = String(v || '').replace(/[\u0000-\u001f\u007f\/\\:*?"<>|]+/g, ' ').replace(/\s+/g, ' ').trim();
  return s.length > max ? s.slice(0, max - 13) + '... ' + s.slice(-9) : s;
}

function mbPrint_(msg, day, parts) {
  var text = function (p) { return Utilities.newBlob(mbBytes_(p.body.data)).getDataAsString('UTF-8'); };
  var body = parts.html.length ? parts.html.map(text).join('<br>')
    : parts.text.map(function (p) { return inHtmlText_(text(p)).replace(/\r?\n/g, '<br>'); }).join('<br>');
  var page = inSanitize_('<h3>' + inHtmlText_(msg.subject || 'E-mail') + '</h3><p>From: ' + inHtmlText_(msg.sender) + '<br>Received: ' + day + '</p>' + body);
  return Utilities.newBlob(utf8_(page), 'text/html', 'message.html').getAs(TFAI_DK.PDF).getBytes();
}

function dkTotals_(spec) {
  var out = [];
  spec.sheets.forEach(function (sh, s) {
    sh.columns.forEach(function (c, k) {
      if (!c.sum) return;
      var t = sh.rows.reduce(function (n, r) { return n + (r[k] === null ? 0 : r[k]); }, 0);
      if (!Number.isSafeInteger(t)) throw err_('E-OUTPUT-TOTALS', 'a total is too large');
      out.push({ sheet: s, column: k, total: t });
    });
  });
  return out;
}

// The sheets as printed: the ordered ones, then where the figures come from (not on a form to fill in)
function dkSheets_(spec, totals) {
  var sheets = spec.sheets.map(function (sh, s) {
    return { name: sh.name, columns: sh.columns, rows: sh.rows, text: sh.text === true, page: sh.page === true, marks: sh.marks || [],
             totals: totals.filter(function (t) { return t.sheet === s; }) };
  });
  if (spec.layout === 'FORM' || spec.layout === 'LETTER') return sheets;
  var text = function (t) { return { title: t, type: 'TEXT' }; };
  sheets.push({ name: spec.layout === 'SLIP' ? 'How it was calculated' : 'Trace', columns: [text('Figure'), text('Sources'), text('Rule')], totals: [], marks: [], page: true,
                rows: spec.trace.map(function (t) { return [t.figure, t.sources, t.rule]; }) });
  return sheets;
}

// whole minor units as a decimal number, without floating point: -105 -> "-1.05"
function dkMoney_(n, grouped) {
  var s = String(Math.abs(n));
  while (s.length < 3) s = '0' + s;
  var whole = s.slice(0, -2);
  if (grouped) whole = whole.replace(/\B(?=([0-9]{3})+$)/g, ',');
  return (n < 0 ? '-' : '') + whole + '.' + s.slice(-2);
}

// ------------------------------------------------------------------------------------------ XLSX
function dkXml_(v) {
  return String(v).replace(/[^\t\n\r\u0020-\uD7FF\uE000-\uFFFD]/g, function (c) { return /[\uD800-\uDFFF]/.test(c) ? c : ''; })
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function dkCol_(k) {
  return (k >= 26 ? String.fromCharCode(64 + Math.floor(k / 26)) : '') + String.fromCharCode(65 + k % 26);
}

function dkCell_(col, row, type, v, style) {
  if (v === null || v === undefined || v === '') return '';
  var at = '<c r="' + dkCol_(col) + row + '" s="' + style + '"';
  if (type === 'TEXT') return at + ' t="inlineStr"><is><t xml:space="preserve">' + dkXml_(v) + '</t></is></c>';
  if (type === 'MONEY') v = dkMoney_(v);
  if (type === 'DATE') v = Math.round(Date.parse(v + 'T00:00:00Z') / 86400000) + 25569;  // days since 1899-12-30
  return at + '><v>' + v + '</v></c>';
}

function dkSheetXml_(spec, sh, name) {
  var S = TFAI_DK.S;
  var rows = [];
  var line = function (cells) { rows.push('<row r="' + (rows.length + 1) + '">' + cells(rows.length + 1) + '</row>'); };
  var bold = { TEXT: S.HEAD, MONEY: S.SUM_MONEY, INT: S.SUM_INT, DATE: S.SUM_DATE, DECIMAL: S.HEAD };
  line(function (n) { return dkCell_(0, n, 'TEXT', spec.title, S.TITLE); });
  spec.lines.concat([name], spec.draft ? [spec.draft].concat(TFAI_DK.INITIALS) : [], spec.notes)
    .forEach(function (t) { line(function (n) { return dkCell_(0, n, 'TEXT', t, S.TEXT); }); });
  line(function () { return ''; });
  if (!sh.text) line(function (n) { return sh.columns.map(function (c, k) { return dkCell_(k, n, 'TEXT', c.title, S.HEAD); }).join(''); });
  var first = rows.length + 1;
  sh.rows.forEach(function (r, i) {
    var style = sh.text ? { TEXT: sh.marks[i] ? S.WRAP_HEAD : S.WRAP } : sh.marks[i] ? bold : S;
    line(function (n) { return sh.columns.map(function (c, k) { return dkCell_(k, n, c.type, r[k], style[c.type]); }).join(''); });
  });
  if (sh.totals.length) {
    line(function (n) {
      return sh.columns.map(function (c, k) {
        var t = sh.totals.filter(function (x) { return x.column === k; })[0];
        if (!t) return k === 0 ? dkCell_(0, n, 'TEXT', 'Total', S.HEAD) : '';
        var sum = sh.rows.length ? '<f>SUM(' + dkCol_(k) + first + ':' + dkCol_(k) + (n - 1) + ')</f>' : '';
        return '<c r="' + dkCol_(k) + n + '" s="' + (c.type === 'MONEY' ? S.SUM_MONEY : S.SUM_INT) + '">' + sum
          + '<v>' + (c.type === 'MONEY' ? dkMoney_(t.total) : t.total) + '</v></c>';
      }).join('');
    });
  }
  var cols = sh.columns.map(function (c, k) {
    var w = sh.rows.reduce(function (m, r) { return Math.max(m, r[k] === null ? 0 : String(r[k]).length); }, c.title.length);
    return '<col min="' + (k + 1) + '" max="' + (k + 1) + '" width="' + (sh.text ? 110 : Math.min(Math.max(w + 3, 12), 60)) + '" customWidth="1"/>';
  }).join('');
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    + '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    + '<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>'
    + '<sheetViews><sheetView workbookViewId="0"><pane ySplit="' + (first - 1) + '" topLeftCell="A' + first
    + '" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
    + '<cols>' + cols + '</cols><sheetData>' + rows.join('') + '</sheetData>'
    + '<pageSetup orientation="' + (spec.draft && sh.columns.length <= TFAI_DK.NARROW ? 'portrait' : 'landscape') + '" fitToHeight="0"/>'
    + (spec.draft ? '<headerFooter><oddFooter>' + dkXml_('&L' + spec.draft.replace(/&/g, '&&') + '&RPage &P of &N') + '</oddFooter></headerFooter>' : '')
    + '</worksheet>';
}

function dkStyles_() {
  var xf = function (num, font, wrap) {
    return '<xf numFmtId="' + num + '" fontId="' + font + '" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1"'
      + (num === 164 ? ' applyAlignment="1"><alignment horizontal="left"/></xf>' : wrap ? ' applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf>' : '/>');
  };
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    + '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    + '<numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy\\-mm\\-dd"/></numFmts>'
    + '<fonts count="3"><font><sz val="10"/><name val="Arial"/></font><font><b/><sz val="10"/><name val="Arial"/></font>'
    + '<font><b/><sz val="14"/><name val="Arial"/></font></fonts>'
    + '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
    + '<borders count="1"><border/></borders>'
    + '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    + '<cellXfs count="12">' + xf(0, 0) + xf(0, 1) + xf(4, 0) + xf(164, 0) + xf(1, 0) + xf(4, 1) + xf(1, 1) + xf(0, 2) + xf(0, 0) + xf(164, 1) + xf(0, 0, true) + xf(0, 1, true)
    + '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';
}

function dkXlsx_(spec, totals, name) {
  var sheets = dkSheets_(spec, totals);
  var head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
  var rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  var pack = 'http://schemas.openxmlformats.org/package/2006/';
  var type = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
  var parts = [
    ['[Content_Types].xml', head + '<Types xmlns="' + pack + 'content-types">'
      + '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      + '<Default Extension="xml" ContentType="application/xml"/>'
      + '<Override PartName="/xl/workbook.xml" ContentType="' + type + 'sheet.main+xml"/>'
      + '<Override PartName="/xl/styles.xml" ContentType="' + type + 'styles+xml"/>'
      + sheets.map(function (s, i) {
        return '<Override PartName="/xl/worksheets/sheet' + (i + 1) + '.xml" ContentType="' + type + 'worksheet+xml"/>';
      }).join('') + '</Types>'],
    ['_rels/.rels', head + '<Relationships xmlns="' + pack + 'relationships"><Relationship Id="rId1" Type="' + rel
      + '/officeDocument" Target="xl/workbook.xml"/></Relationships>'],
    ['xl/workbook.xml', head + '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="' + rel + '"><sheets>'
      + sheets.map(function (s, i) { return '<sheet name="' + dkXml_(s.name) + '" sheetId="' + (i + 1) + '" r:id="rId' + (i + 1) + '"/>'; }).join('')
      + '</sheets></workbook>'],
    ['xl/_rels/workbook.xml.rels', head + '<Relationships xmlns="' + pack + 'relationships">'
      + sheets.map(function (s, i) {
        return '<Relationship Id="rId' + (i + 1) + '" Type="' + rel + '/worksheet" Target="worksheets/sheet' + (i + 1) + '.xml"/>';
      }).join('') + '<Relationship Id="rId' + (sheets.length + 1) + '" Type="' + rel + '/styles" Target="styles.xml"/></Relationships>'],
    ['xl/styles.xml', dkStyles_()],
  ].concat(sheets.map(function (s, i) { return ['xl/worksheets/sheet' + (i + 1) + '.xml', dkSheetXml_(spec, s, name)]; }));
  return Utilities.zip(parts.map(function (p) { return Utilities.newBlob(utf8_(p[1]), 'application/xml', p[0]); }), 'report.xlsx').getBytes();
}

// ------------------------------------------------------------------------------------------ PDF
function dkShow_(type, v) {
  return v === null || v === undefined ? '' : type === 'MONEY' ? dkMoney_(v, true) : dkXml_(v);
}

// a day, a month and a number with a hyphen stay on one line
function dkWhole_(t) {
  return /^[^\s<&]{1,24}$/.test(t) && t.indexOf('-') > 0 ? '<span style="white-space:nowrap">' + t + '</span>'
    : t.replace(/\b\d{4}-\d{2}(-\d{2})?\b[.,;:)]?/g, '<span style="white-space:nowrap">$&</span>');
}

function dkPdf_(spec, totals, name) {
  var show = dkShow_;
  var cell = function (tag, c, v) {
    return '<' + tag + (c.type === 'MONEY' || c.type === 'INT' || c.type === 'DECIMAL' ? ' align="right"' : ' align="left"') + '>' + v + '</' + tag + '>';
  };
  var html = spec.layout === 'SALE' ? dkSale_(spec, spec.logo_data) : spec.layout === 'REPORT' ? dkReport_(spec, totals, name) : spec.draft ? dkPaper_(spec, totals, name) : '<html><head><meta charset="utf-8"><style>@page{size:letter ' + (spec.layout === 'SLIP' ? 'portrait' : 'landscape') + ';margin:1.5cm}'
    + 'body{font-family:Arial,sans-serif;font-size:8pt}h1{font-size:14pt;margin:0 0 4pt}h2{font-size:10pt;margin:12pt 0 3pt}'
    + 'p{margin:1pt 0}table{border-collapse:collapse;width:100%}th,td{border:0.5pt solid #999;padding:2pt 4pt;vertical-align:top}'
    + 'th{background:#eee}</style></head><body><h1>' + dkXml_(spec.title) + '</h1>'
    + spec.lines.concat([name], spec.notes).map(function (t) { return '<p>' + dkXml_(t) + '</p>'; }).join('')
    + dkSheets_(spec, totals).map(function (sh) {
      return '<h2>' + dkXml_(sh.name) + '</h2><table><thead><tr>'
        + sh.columns.map(function (c) { return cell('th', c, dkXml_(c.title)); }).join('') + '</tr></thead><tbody>'
        + sh.rows.map(function (r) {
          return '<tr>' + sh.columns.map(function (c, k) { return cell('td', c, show(c.type, r[k])); }).join('') + '</tr>';
        }).join('')
        + (sh.totals.length ? '<tr>' + sh.columns.map(function (c, k) {
          var t = sh.totals.filter(function (x) { return x.column === k; })[0];
          return cell('th', c, t ? show(c.type, t.total) : k === 0 ? 'Total' : '');
        }).join('') + '</tr>' : '') + '</tbody></table>';
    }).join('') + '</body></html>';
  var bytes = Utilities.newBlob(html, 'text/html', name + '.html').getAs(TFAI_DK.PDF).getBytes();
  if (bytes.length < 5 || bytes[0] !== 37 || bytes[1] !== 80 || bytes[2] !== 68 || bytes[3] !== 70) throw err_('E-OUTPUT-PDF', 'no PDF');
  return bytes;
}

// ------------------------------------------------------------------------------------------ papers and letters for the CPA
// Next version, step 5 (TFAI-DEC-NEXT-004, design section 12). The pages are broken here and not by the printer, so that each page
// carries its heading and the words that it is a draft. How many lines a row takes is estimated on the safe side.
function dkPaper_(spec, totals, name) {
  var letter = spec.layout === 'LETTER';
  var sheets = dkSheets_(spec, totals);
  var tall = letter || sheets.every(function (sh) { return sh.columns.length <= TFAI_DK.NARROW; });
  var cover = sheets[0].name === 'Cover';
  var notes = (letter ? [] : spec.lines.slice(1)).concat(spec.notes);
  // the lines of a table that fit under the heading, and the characters that fit into the width
  var size = letter ? { lines: 34, chars: 100 } : tall ? { lines: 38, chars: 118 } : { lines: 28, chars: 160 };
  if (cover) sheets = sheets.slice(0, -1).concat([{ name: 'Notes', columns: [{ title: 'Text', type: 'TEXT' }], rows: notes.map(function (t) { return [t]; }), text: true,
    page: true, marks: [], totals: [] }], [Object.assign({}, sheets[sheets.length - 1], { page: false })]);
  var used = cover ? 0 : notes.reduce(function (n, t) { return n + Math.ceil(t.length / size.chars); }, 0);
  var pages = dkPages_(sheets, size, used);
  return '<html><head><meta charset="utf-8"><style>@page{size:letter ' + (tall ? 'portrait' : 'landscape') + ';margin:1.5cm}'
    + 'body,table{font-family:Arial,sans-serif;font-size:' + (letter ? '9.5' : '8.5') + 'pt}h1{font-size:13pt;margin:0 0 3pt}h2{font-size:10pt;margin:9pt 0 3pt}p{margin:0 0 5pt}'
    + 'table{border-collapse:collapse;width:100%}table.r td,table.r th{border:0.5pt solid #999;padding:2pt 4pt;vertical-align:top}table.r th{background:#eee}'
    + 'table.h td{vertical-align:top;padding:0 4pt 6pt 0}tr.H td{font-weight:bold;background:#f5f5f5}tr.S td{font-weight:bold}tr.T td{font-weight:bold;border-top:1pt solid #000}'
    + '.d{font-weight:bold;margin:0 0 6pt}.f{font-size:7pt;color:#444;margin-top:4pt}</style></head><body>'
    + pages.map(function (page, i) {
      return '<div class="pg"' + (i < pages.length - 1 ? ' style="page-break-after:always"' : '') + '>'
        + (letter ? dkLetterHead_(spec, i === 0 || (page[0].first && page[0].sh.page)) : dkLeadHead_(spec))
        + '<p class="d">' + dkXml_(spec.draft) + '</p>'
        + (i === 0 && !cover ? notes.map(function (t) { return '<p>' + dkXml_(t) + '</p>'; }).join('') : '')
        + page.map(function (b) { return dkBlock_(b, letter); }).join('')
        + '<p class="f">' + dkXml_(name) + ', page ' + (i + 1) + ' of ' + pages.length + '</p></div>';
    }).join('') + '</body></html>';
}

// Next version, step 7 (R-270; TFAI-DEC-NEXT-007): one of the 15 reports of the books, with the same rows and figures as the page. The first page names the
// company, the days and the way of counting; a check that fails stands above the figures with both amounts, and all checks stand after them.
function dkReport_(spec, totals, name) {
  var checks = spec.checks || [];
  var wrong = checks.filter(function (c) { return !c.ok; });
  var both = function (c) { return c.names ? c.names : c.one + ' ' + dkMoney_(c.a, true) + ', ' + c.other + ' ' + dkMoney_(c.b, true); };
  var sheets = dkSheets_(spec, totals);
  var trace = Object.assign({}, sheets[sheets.length - 1], { name: 'How it was calculated', page: false });
  var tall = spec.sheets.every(function (sh) { return sh.columns.length <= TFAI_DK.NARROW; });
  var text = function (t) { return { title: t, type: 'TEXT' }; };
  var money = function (t) { return { title: t, type: 'MONEY' }; };
  sheets = sheets.slice(0, -1).concat(checks.length ? [{ name: 'Checks', columns: [text('Check'), text('First figure'), money('Amount'), text('Second figure'), money('Amount'), text('Result')],
    rows: checks.map(function (c) { return c.names ? [c.says, c.names, null, '', null, 'Open'] : [c.says, c.one, c.a, c.other, c.b, c.ok ? 'Agrees' : 'Differs']; }), marks: [], totals: [] }] : [], [trace]);
  var size = tall ? { lines: 40, chars: 118 } : { lines: 27, chars: 160 };
  var long = function (n, t) { return n + Math.ceil(t.length / (size.chars * 0.85)); };
  var used = Math.max(0, spec.head.length - 3) + spec.notes.reduce(long, 0) + wrong.reduce(function (n, c) { return long(n + 1, c.says + ' ' + both(c)); }, 0);
  var pages = dkPages_(sheets, size, used);
  var days = spec.head.filter(function (h) { return h[0] === 'Period' || h[0] === 'Day'; }).map(function (h) { return h[1]; })[0] || '';
  return '<html><head><meta charset="utf-8"><style>@page{size:letter ' + (tall ? 'portrait' : 'landscape') + ';margin:1.5cm}'
    + 'body,table{font-family:Arial,sans-serif;font-size:9pt;color:#1a1a1a}h1{font-size:15pt;margin:0 0 2pt;color:#1F4E79}h2{font-size:10.5pt;margin:9pt 0 3pt;color:#1F4E79}p{margin:0 0 5pt}'
    + 'table{border-collapse:collapse;width:100%}table.r td,table.r th{border:0;border-bottom:0.5pt solid #d5dbe1;padding:2pt 4pt;vertical-align:top}table.r th{border-bottom:1pt solid #1F4E79;color:#1F4E79}'
    + 'table.h td{vertical-align:top;padding:0 8pt 2pt 0}table.h{margin-bottom:6pt}tr.H td{font-weight:bold;background:#eef2f6}tr.S td{font-weight:bold;border-top:0.5pt solid #1a1a1a}tr.T td{font-weight:bold;border-top:1pt solid #1a1a1a;border-bottom:1.5pt solid #1a1a1a}'
    + '.bad{border:1pt solid #a61b1b;color:#a61b1b;padding:4pt 6pt;margin:0 0 6pt}.f{font-size:7pt;color:#444;margin-top:4pt}</style></head><body>'
    + pages.map(function (page, i) {
      return '<div class="pg"' + (i < pages.length - 1 ? ' style="page-break-after:always"' : '') + '>'
        + (i === 0 ? '<table class="h"><tr><td width="60%"><h1>' + dkXml_(spec.title) + '</h1></td><td align="right"><b>Tambition</b></td></tr></table><table class="h">'
          + spec.head.map(function (h) { return '<tr><td width="18%">' + dkXml_(h[0]) + '</td><td><b>' + dkXml_(h[1]) + '</b></td></tr>'; }).join('') + '</table>'
          + wrong.map(function (c) { return '<div class="bad"><b>' + (c.names ? 'This point is open: ' : 'This check does not agree: ') + dkXml_(c.says) + '</b><br>' + dkXml_(both(c)) + '</div>'; }).join('')
          + spec.notes.map(function (t) { return '<p>' + dkWhole_(dkXml_(t)) + '</p>'; }).join('')
          : '<table class="h"><tr><td><b>' + dkXml_(spec.title) + '</b>, ' + dkXml_(spec.head[0][1]) + ', ' + dkXml_(days) + '</td><td align="right"><b>Tambition</b></td></tr></table>')
        + page.map(function (b) { return dkBlock_(b, false); }).join('')
        + '<p class="f">' + dkXml_(name) + ', page ' + (i + 1) + ' of ' + pages.length + '</p></div>';
    }).join('') + '</body></html>';
}

// how wide each column is, in parts of the width, and how many lines each row takes
function dkWide_(sh) {
  var w = sh.columns.map(function (c, k) {
    return Math.min(sh.rows.reduce(function (m, r) { return Math.max(m, dkShow_(c.type, r[k]).length); }, Math.max(c.title.length, 6)), 60) + 2;
  });
  var all = w.reduce(function (a, b) { return a + b; }, 0);
  return w.map(function (x) { return x / all; });
}

function dkHigh_(sh, r, wide, chars) {
  return Math.max.apply(null, sh.columns.map(function (c, k) {
    var t = dkShow_(c.type, r[k]);
    return /^\S{0,24}$/.test(t) ? 1 : Math.ceil(t.length / Math.max(4, Math.floor(chars * wide[k] * 0.85) - 2));  // a day, an amount and a number never break (dkWhole_)
  }));
}

// the rows on their pages. A heading does not stand last on a page and a total not alone on one; a row longer than a page has one to itself.
function dkPages_(sheets, size, used) {
  var pages = [];
  var left = 0;
  sheets.forEach(function (sh) {
    var wide = sh.text ? [1] : dkWide_(sh);
    var need = sh.rows.map(function (r) { return dkHigh_(sh, r, wide, size.chars); });
    if (sh.totals.length && need.length) need[need.length - 1] += 1;
    var titles = sh.text ? 1 : 2 + dkHigh_({ columns: sh.columns.map(function () { return { type: 'TEXT' }; }) }, sh.columns.map(function (c) { return c.title; }), wide, size.chars);
    var i = 0;
    var first = true;
    do {
      if (!pages.length || (first && sh.page) || left < titles + (need[i] || 1)) {
        left = size.lines - (pages.length ? 0 : used);
        pages.push([]);
      }
      left -= titles;
      var from = i;
      while (i < need.length && (i === from || need[i] <= left)) left -= need[i++];
      if (i < need.length && i - 1 > from && need.slice(i).every(function (n, k) { return sh.marks[i + k] === 'T'; })) i -= 1;
      while (i < need.length && i - 1 > from && sh.marks[i - 1] === 'H') i -= 1;
      pages[pages.length - 1].push({ sh: sh, wide: wide, from: from, to: i, first: first, last: i === need.length });
      if (i < need.length) left = 0;
      first = false;
    } while (i < need.length);
  });
  return pages;
}

function dkLeadHead_(spec) {
  var h = spec.head;
  var line = '____________';
  return '<table class="h"><tr><td width="60%"><h1>' + dkXml_(h.title || spec.title) + '</h1>' + dkXml_(h.company) + (h.period ? '<br>' + dkXml_(h.period) : '') + '</td>'
    + '<td>' + (h.firm ? '<b>' + dkXml_(h.firm) + '</b><br>' : '') + (h.number ? 'Paper ' + dkXml_(h.number) : '') + '</td>'
    + '<td align="right">Prepared by ' + line + ' Date ' + line + '<br><br>Reviewed by ' + line + ' Date ' + line + '</td></tr></table>';
}

function dkLetterHead_(spec, whole) {
  var h = spec.head;
  var some = function (list) { return list.filter(function (t) { return t; }).map(dkXml_).join('<br>'); };
  if (!whole) return '<p>' + dkXml_(h.company) + '</p>';
  return '<table class="h"><tr><td width="60%"><h1>' + dkXml_(h.firm || '') + '</h1>' + some([h.address, h.phone, h.email]) + '</td></tr></table>'
    + '<p>' + some([h.company, h.to]) + '</p>';
}

function dkBlock_(b, letter) {
  var sh = b.sh;
  var rows = sh.rows.slice(b.from, b.to);
  var title = letter || (sh.text && sh.marks.indexOf('H') >= 0) || sh.name === 'Cover' ? '' : '<h2>' + dkXml_(sh.name) + (b.first ? '' : ', continued') + '</h2>';
  if (sh.text) {
    return title + '<div' + (sh.name === 'Cover' ? ' align="center"' : '') + '>' + rows.map(function (r, i) {
      var t = dkXml_(r[0]) || '&nbsp;';
      return sh.marks[b.from + i] === 'H' ? '<h2>' + t + '</h2>' : '<p>' + t + '</p>';
    }).join('') + '</div>';
  }
  var cell = function (tag, c, k, v) {
    return '<' + tag + (c.type === 'MONEY' || c.type === 'INT' || c.type === 'DECIMAL' ? ' align="right"' : ' align="left"')
      + (tag === 'th' ? ' width="' + Math.round(b.wide[k] * 100) + '%"' : '') + '>' + v + '</' + tag + '>';
  };
  return title + '<table class="r"><thead><tr>' + sh.columns.map(function (c, k) { return cell('th', c, k, dkXml_(c.title)); }).join('') + '</tr></thead><tbody>'
    + rows.map(function (r, i) {
      return '<tr class="' + (sh.marks[b.from + i] || '') + '">' + sh.columns.map(function (c, k) { return cell('td', c, k, c.type === 'MONEY' ? dkShow_(c.type, r[k]) : dkWhole_(dkShow_(c.type, r[k]))); }).join('') + '</tr>';
    }).join('')
    + (rows.length ? '' : '<tr><td colspan="' + sh.columns.length + '">None</td></tr>')
    + (b.last && sh.totals.length ? '<tr class="T">' + sh.columns.map(function (c, k) {
      var t = sh.totals.filter(function (x) { return x.column === k; })[0];
      return cell('td', c, k, t ? dkShow_(c.type, t.total) : k === 0 ? 'Total' : '');
    }).join('') + '</tr>' : '') + '</tbody></table>';
}

// ------------------------------------------------------------------------------------------ quotes, invoices and credit notes
// Next version, step 7 (R-255): the paper that a customer gets. The database gives every word and every amount as they stand on it (tfai_sale_paper);
// here they are only set, in one of three layouts and in the language of the customer. The web app shows the same page beside the form, so nothing
// is styled by a style sheet: the converters keep tables, widths and inline styles.
var TFAI_SALE = {
  EN: { QUOTE: 'Quote', INVOICE: 'Invoice', CREDIT_NOTE: 'Credit note', number: 'Number', draft: 'Draft', date: 'Date', until: 'Valid until', due: 'Due date', terms: 'Terms', now: 'Due on receipt', days: '{n} days',
        reference: 'Your reference', of: 'For invoice', reason: 'Reason', bill: 'Bill to', ship: 'Ship to', item: 'Item', quantity: 'Quantity', price: 'Price', tax: 'Tax', amount: 'Amount',
        SUBTOTAL: 'Subtotal', DISCOUNT: 'Discount', TOTAL: 'Total', DEPOSIT: 'Deposit requested', GST_ZERO: 'GST/HST, zero-rated', GST_EXEMPT: 'GST/HST, exempt', exempt: 'Exempt', gst: 'GST/HST number', phone: 'Phone',
        notes: 'Notes and terms', cad: 'In Canadian dollars', rate: 'rate of {day}, {source}', BANK: 'Bank of Canada', OWN: 'own rate',
        RECEIPT: 'Receipt', STATEMENT: 'Statement of account', customer: 'Customer', period: 'From - to', method: 'Received by', ETRANSFER: 'E-transfer', TRANSFER: 'Bank transfer', CHEQUE: 'Cheque', CASH: 'Cash', CARD: 'Card', OTHER: 'Other',
        invoice: 'Invoice', paid: 'Paid', left: 'Still open', what: 'Transaction', balance: 'Balance', RECEIVED: 'Payment received', FEE: 'Fee of the bank, taken over', REST: 'Kept as your credit',
        OPENING: 'Opening balance', CLOSING: 'Closing balance', BALANCE: 'Balance', REFUND: 'Refund', WRITTEN_OFF: 'Written off', BACK: 'Write-off taken back', CREDIT: 'Your credit',
        NOT_DUE: 'Not yet due', D30: '1 to 30 days late', D60: '31 to 60 days late', D90: '61 to 90 days late', OLDER: 'More than 90 days late' },
  ZH: { QUOTE: '报价单', INVOICE: '发票', CREDIT_NOTE: '贷项通知单', number: '号码', draft: '草稿', date: '日期', until: '有效期至', due: '到期日', terms: '付款条件', now: '收到即付', days: '{n} 天',
        reference: '贵方参考号', of: '对应发票', reason: '原因', bill: '客户', ship: '送货地址', item: '项目', quantity: '数量', price: '单价', tax: '税', amount: '金额',
        SUBTOTAL: '小计', DISCOUNT: '折扣', TOTAL: '合计', DEPOSIT: '应付订金', GST_ZERO: 'GST/HST 零税率', GST_EXEMPT: 'GST/HST 免税', exempt: '免税', gst: 'GST/HST 号码', phone: '电话',
        notes: '备注和条款', cad: '折合加元', rate: '{day}汇率，{source}', BANK: '加拿大银行', OWN: '自定汇率',
        RECEIPT: '收款收据', STATEMENT: '对账单', customer: '客户', period: '起止日期', method: '收款方式', ETRANSFER: '电子转账', TRANSFER: '银行转账', CHEQUE: '支票', CASH: '现金', CARD: '银行卡', OTHER: '其他',
        invoice: '发票', paid: '已付', left: '未付', what: '事项', balance: '余额', RECEIVED: '收到付款', FEE: '银行手续费（由我方承担）', REST: '留作贵方余额',
        OPENING: '期初余额', CLOSING: '期末余额', BALANCE: '余额', REFUND: '退款', WRITTEN_OFF: '已核销', BACK: '核销已撤回', CREDIT: '贵方余额',
        NOT_DUE: '未到期', D30: '逾期 1 至 30 天', D60: '逾期 31 至 60 天', D90: '逾期 61 至 90 天', OLDER: '逾期超过 90 天' },
  ZHT: { QUOTE: '報價單', INVOICE: '發票', CREDIT_NOTE: '貸項通知單', number: '號碼', draft: '草稿', date: '日期', until: '有效期至', due: '到期日', terms: '付款條件', now: '收到即付', days: '{n} 天',
         reference: '貴方參考號', of: '對應發票', reason: '原因', bill: '客戶', ship: '送貨地址', item: '項目', quantity: '數量', price: '單價', tax: '稅', amount: '金額',
         SUBTOTAL: '小計', DISCOUNT: '折扣', TOTAL: '合計', DEPOSIT: '應付訂金', GST_ZERO: 'GST/HST 零稅率', GST_EXEMPT: 'GST/HST 免稅', exempt: '免稅', gst: 'GST/HST 號碼', phone: '電話',
         notes: '備註和條款', cad: '折合加元', rate: '{day}匯率，{source}', BANK: '加拿大銀行', OWN: '自訂匯率',
         RECEIPT: '收款收據', STATEMENT: '對帳單', customer: '客戶', period: '起止日期', method: '收款方式', ETRANSFER: '電子轉帳', TRANSFER: '銀行轉帳', CHEQUE: '支票', CASH: '現金', CARD: '銀行卡', OTHER: '其他',
         invoice: '發票', paid: '已付', left: '未付', what: '事項', balance: '餘額', RECEIVED: '收到付款', FEE: '銀行手續費（由我方承擔）', REST: '留作貴方餘額',
         OPENING: '期初餘額', CLOSING: '期末餘額', BALANCE: '餘額', REFUND: '退款', WRITTEN_OFF: '已核銷', BACK: '核銷已撤回', CREDIT: '貴方餘額',
         NOT_DUE: '未到期', D30: '逾期 1 至 30 天', D60: '逾期 31 至 60 天', D90: '逾期 61 至 90 天', OLDER: '逾期超過 90 天' },
  LOGO: [190, 62],            // the largest logo on the paper, in points
};

function dkSale_(spec, logo) {
  var s = spec.sale;
  var W = TFAI_SALE[s.language] || TFAI_SALE.EN;
  // two languages: the one of the customer with English beside it; for a customer who reads English, Simplified Chinese stands beside it
  var B = s.layout !== 'TWO_LANGUAGES' ? null : W === TFAI_SALE.EN ? TFAI_SALE.ZH : TFAI_SALE.EN;
  var framed = s.layout === 'FRAMED';
  var hide = s.hide || [];
  var own = s.columns || {};
  var ink = '#' + (/^[0-9A-Fa-f]{6}$/.test(s.colour) ? s.colour : '1F4E79');
  var x = dkXml_;
  var words = function (k, fill) {
    return [W, B].filter(function (l) { return l; }).map(function (l) {
      return Object.keys(fill || {}).reduce(function (t, f) { return t.replace('{' + f + '}', typeof fill[f] === 'object' ? fill[f][l === TFAI_SALE.EN ? 'EN' : l === TFAI_SALE.ZH ? 'ZH' : 'ZHT'] : fill[f]); }, l[k]);
    }).filter(function (t, i, all) { return all.indexOf(t) === i; });
  };
  var word = function (k, fill) { return words(k, fill).join(' / '); };
  // a day, a number and the word of each language stay whole: a line ends between them
  var whole = function (list, between) { return list.filter(function (t) { return t; }).map(function (t) { return '<span style="white-space:nowrap;">' + x(t) + '</span>'; }).join(between); };
  var said = function (k) { return B ? whole(words(k), ' / ') : x(word(k)); };
  var text = function (t) { return x(t).replace(/\r?\n/g, '<br>'); };
  var lines = function (list) { return list.filter(function (t) { return t; }).map(text).join('<br>'); };
  var cell = function (html, style, attrs) { return '<td' + (attrs || '') + ' style="vertical-align:top;' + style + '">' + html + '</td>'; };
  var table = function (rows, style) { return '<table width="100%" cellspacing="0" cellpadding="0" style="width:100%;border-collapse:collapse;font-size:9.5pt;line-height:1.35;' + (style || '') + '">' + rows + '</table>'; };  // a table does not take the size of the page over
  var small = 'font-size:8pt;color:#555555;';
  var name = s.title ? x(s.title) : said(s.kind === 'PLAN' ? 'INVOICE' : s.kind);

  // the head: who sells on the left, what the paper is on the right
  var k = s.logo && logo ? Math.min(TFAI_SALE.LOGO[0] / s.logo.width, TFAI_SALE.LOGO[1] / s.logo.height, 1) : 0;
  var c = s.company;
  var seller = (k ? '<img src="' + x(logo) + '" width="' + Math.round(s.logo.width * k / 0.75) + '" height="' + Math.round(s.logo.height * k / 0.75) + '" alt=""><br>' : '')
    + '<span style="font-size:13pt;font-weight:bold;">' + x(c.name) + '</span><br>'
    + lines([c.legal].concat(c.lines || [], [c.phone ? word('phone') + ' ' + c.phone : '', c.email, c.gst ? word('gst') + ' ' + c.gst : '']));
  var facts = [['number', s.number || (s.table ? '' : word('draft'))], ['date', s.date], ['period', whole(String(s.period || '').split(' - '), ' - '), true], ['method', s.method ? word(s.method) : ''], ['until', s.until], ['due', s.due],
    ['terms', s.terms === undefined || s.terms === null ? '' : Number(s.terms) === 0 ? word('now') : word('days', { n: s.terms })],
    ['reference', s.reference], ['of', s.of ? whole([s.of.number, s.of.date], ', ') : '', true], ['reason', s.reason]]
    .filter(function (f) { return f[1]; });
  var head = '<span style="font-size:20pt;font-weight:bold;color:' + (framed ? '#FFFFFF' : ink) + ';">' + name + '</span>'
    + (s.subheading ? '<br><span style="font-size:10pt;' + (framed ? 'color:#FFFFFF;' : '') + '">' + text(s.subheading) + '</span>' : '');
  var list = table(facts.map(function (f) {
    return '<tr>' + cell(x(word(f[0])), 'padding:1pt 8pt 1pt 0;text-align:right;' + small, ' align="right" width="50%"') + cell('<b>' + (f[2] ? f[1] : text(f[1])) + '</b>', 'padding:1pt 0;text-align:right;', ' align="right"') + '</tr>';
  }).join(''));
  var top = framed
    ? table('<tr>' + cell(head, 'padding:10pt 12pt;background-color:' + ink + ';color:#FFFFFF;', ' bgcolor="' + ink + '"') + '</tr>')
      + table('<tr>' + cell(seller, 'padding:12pt 12pt 0 0;', ' width="55%"') + cell(list, 'padding:12pt 0 0 0;', ' width="45%"') + '</tr>')
    : table('<tr>' + cell(seller, 'padding:0 12pt 0 0;', ' width="55%"') + cell(head + '<br>' + list, 'text-align:right;', ' width="45%" align="right"') + '</tr>')
      + '<p style="margin:10pt 0 0;border-top:2pt solid ' + ink + ';font-size:2pt;">&nbsp;</p>';

  // who buys, and where the goods go
  var u = s.customer || { name: '' };
  var party = function (key, html) { return '<span style="' + small + 'font-weight:bold;">' + x(word(key)) + '</span><br>' + html; };
  var box = framed ? 'padding:8pt;border:0.75pt solid ' + ink + ';' : 'padding:0 12pt 0 0;';
  var buyers = [party(s.table ? 'customer' : 'bill', '<b>' + x(u.name) + '</b><br>' + lines([u.contact].concat(u.lines || [])))];
  if (s.ship) buyers.push(party('ship', lines([s.ship.name].concat(s.ship.lines || [], [s.ship.phone, s.ship.note]))));
  var parties = table('<tr>' + buyers.map(function (b) { return cell(b, box, ' width="50%"'); }).join('') + (buyers.length < 2 ? cell('&nbsp;', 'padding:0;', ' width="50%"') : '') + '</tr>', 'margin:12pt 0;');

  // the lines
  var shown = function (key) { return hide.indexOf(key) < 0; };
  var title = function (key) { return own[key] ? x(own[key]) : said(key); };
  var right = 'text-align:right;white-space:nowrap;';
  var cols = [{ t: title('item'), w: 0, v: function (l) {
    return (l.name ? '<b>' + x(l.name) + '</b>' : '') + (l.name && l.description ? '<br>' : '') + (l.description ? text(l.description) : '');
  } }];
  if (shown('QUANTITY')) cols.push({ t: title('quantity'), w: 13, r: true, v: function (l) { return x(l.quantity || '') + (l.unit && shown('UNIT') ? ' ' + x(l.unit) : ''); } });
  if (shown('PRICE')) cols.push({ t: title('price'), w: 14, r: true, v: function (l) { return x(l.price || ''); } });
  if (shown('TAX')) cols.push({ t: said('tax'), w: 12, r: true, v: function (l) { return x((l.taxes || '').replace('Exempt', W.exempt)); } });
  cols.push({ t: title('amount'), w: 16, r: true, v: function (l) { return x(l.amount); } });
  // a receipt and a statement of account bring a table of their own; what stands in a cell is a text, or a word of the table above with its number
  if (s.table) cols = s.table.columns.map(function (col, i) {
    return { t: said(col.key), w: 18, r: col.right, v: function (l) { return x(typeof l[i] === 'object' && l[i] ? word(l[i].key) + (l[i].text ? ' ' + l[i].text : '') : l[i] || ''); } };
  });
  var wide = s.table ? cols.filter(function (col, i) { return /^(invoice|what)$/.test(s.table.columns[i].key); })[0] : cols[0];
  if (wide) wide.w = cols.reduce(function (n, col) { return n - (col === wide ? 0 : col.w); }, 100);
  var line = framed ? 'border:0.75pt solid ' + ink + ';' : 'border-bottom:0.5pt solid #BBBBBB;';
  var body = !cols.length ? '' : table('<thead><tr>' + cols.map(function (col) {
    return '<th width="' + col.w + '%"' + (framed ? ' bgcolor="' + ink + '"' : '') + ' align="' + (col.r ? 'right' : 'left') + '" style="padding:5pt 6pt;font-size:8.5pt;text-align:' + (col.r ? 'right' : 'left') + ';'
      + (framed ? 'background-color:' + ink + ';color:#FFFFFF;' + line : 'color:' + ink + ';border-bottom:1.25pt solid ' + ink + ';') + '">' + col.t + '</th>';
  }).join('') + '</tr></thead><tbody>' + (s.table ? s.table.rows : s.lines).map(function (l) {
    return '<tr style="page-break-inside:avoid;">' + cols.map(function (col) { return cell(col.v(l) || '&nbsp;', 'padding:5pt 6pt;' + line + (col.r ? right : ''), col.r ? ' align="right"' : ''); }).join('') + '</tr>';
  }).join('') + '</tbody>');

  // the sums
  var strong = function (r) { return /^(TOTAL|RECEIVED|BALANCE|CLOSING)$/.test(r.key); };
  var sums = s.sums.map(function (r) {
    var label = r.key === 'TAX' ? (r.code ? word(r.code) : r.name + ' ' + r.rate + ' %' + (r.number ? ' (' + r.number + ')' : ''))
      : word(r.key) + (r.key === 'DISCOUNT' && r.percent ? ' ' + r.percent + ' %' : strong(r) ? ' ' + s.currency : '');
    var big = strong(r) ? 'font-weight:bold;font-size:11.5pt;border-top:1.25pt solid ' + ink + ';' : '';
    return '<tr>' + cell(x(label), 'padding:3pt 6pt;text-align:right;' + big, ' align="right"') + cell(x(r.value), 'padding:3pt 6pt;' + right + big, ' align="right" width="30%"') + '</tr>';
  }).join('');
  var cad = !s.cad ? '' : '<p style="margin:6pt 0 0;' + small + '">' + x(word('cad') + ': ' + s.cad.total + ' CAD'
    + (/[1-9]/.test(s.cad.tax) ? ' (' + word('tax') + ' ' + s.cad.tax + ' CAD)' : '') + '; ' + word('rate', { day: s.cad.day, source: /Bank/.test(s.cad.source) ? { EN: TFAI_SALE.EN.BANK, ZH: TFAI_SALE.ZH.BANK, ZHT: TFAI_SALE.ZHT.BANK }
      : { EN: TFAI_SALE.EN.OWN, ZH: TFAI_SALE.ZH.OWN, ZHT: TFAI_SALE.ZHT.OWN } }) + ': ' + s.cad.rate) + '</p>';
  var foot = table('<tr>' + cell(cad || '&nbsp;', 'padding:0 12pt 0 0;', ' width="40%"') + cell(table(sums), 'padding:0;', ' width="60%"') + '</tr>', 'margin:10pt 0 0;page-break-inside:avoid;');

  return '<html><head><meta charset="utf-8"><title>' + x(spec.title) + '</title><style>@page{size:letter portrait;margin:1.6cm}</style></head>'
    + '<body style="font-family:Arial,sans-serif;font-size:9.5pt;line-height:1.35;color:#111111;margin:0;">'
    + top + parties + body + foot
    + (s.notes ? '<p style="margin:16pt 0 2pt;' + small + 'font-weight:bold;">' + x(word('notes')) + '</p><p style="margin:0;">' + text(s.notes) + '</p>' : '')
    + (s.footer ? '<p align="center" style="margin:18pt 0 0;text-align:center;' + small + '">' + text(s.footer) + '</p>' : '')
    + '</body></html>';
}

// ------------------------------------------------------------------------------------------ CSV (WP-16)
// One table for another program: the first sheet and the ones that continue it (same columns). No title, no totals.
function dkCsv_(spec) {
  var columns = spec.sheets[0].columns;
  var same = JSON.stringify(columns);
  var rows = [columns.map(function (c) { return c.title; })];
  spec.sheets.forEach(function (sh) {
    if (JSON.stringify(sh.columns) !== same) return;
    sh.rows.forEach(function (r) {
      rows.push(columns.map(function (c, k) { return r[k] === null ? '' : c.type === 'MONEY' ? dkMoney_(r[k]) : r[k]; }));
    });
  });
  return utf8_('\uFEFF' + dkCsvText_(rows));
}

// a text that a spreadsheet program would run as a formula gets an apostrophe in front; a plain number stays a number
function dkCsvText_(rows) {
  return rows.map(function (r) {
    return r.map(function (v) {
      var t = String(v);
      if (/^[=+\-@\t\r]/.test(t) && !/^[+-]?[0-9][0-9.,]*$/.test(t)) t = "'" + t;
      return /[",\r\n]/.test(t) ? '"' + t.replace(/"/g, '""') + '"' : t;
    }).join(',') + '\r\n';
  }).join('');
}

// ------------------------------------------------------------------------------------------ ZIP (WP-16)
function dkZip_(spec, name) {
  var list = [['File', 'Bytes', 'SHA-256']];
  var parts = spec.members.map(function (m) {
    var blob = null;
    var bytes = null;
    try {
      blob = dkMeta_(m.file_id) && DriveApp.getFileById(m.file_id).getBlob();
      bytes = blob && blob.getBytes();
    } catch (e) {
      bytes = null;
    }
    if (!bytes || bytes.length !== m.size || hex_(sha256_(bytes)) !== m.sha256) throw err_('E-PACKAGE-FILE', 'a file differs from its record or is gone');
    list.push([m.path, m.size, m.sha256]);
    return blob.setName(m.path);
  });
  return Utilities.zip(parts.concat([Utilities.newBlob(utf8_('\uFEFF' + dkCsvText_(list)), TFAI_DK.CSV, 'MANIFEST.csv')]), name).getBytes();
}
