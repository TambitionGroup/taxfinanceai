/**
 * TaxFinanceAI K4, reader of the text of a PDF (Google Apps Script, V8 runtime). Next version, step 4 (R-070).
 *
 * A ledger report with text is read by a fixed program: the same file always gives the same lines, and no AI takes part.
 * The program runs here, beside the file in the owner's storage, because the server's computing time is short and a report of a
 * year has some hundred pages. It shares the Apps Script project with intake.js and uses its inflate (inInflate_) and
 * inBinary_.
 *
 * rdRead_(bytes) answers {pages, text} or {pages, why}. The text has one line of CSV per printed line:
 *
 *   #TFAI-PDF@1,<pages>
 *   #PAGE,<page>,<printed lines>,<lines that begin with a day>
 *   <page>,<cell>,<cell>,...
 *
 * Below a heading that names a debit and a credit, every line has one cell per column of that heading; elsewhere the cells
 * are what stands on the line, from left to right. A description printed on several lines becomes one cell. Nothing is
 * interpreted: K3 recognises the report, reads dates and amounts and does the checks. A character whose meaning the file does
 * not say becomes U+FFFD, which K3 refuses. why: PICTURE (no page has text), ENCRYPTED, FORMAT, SIZE.
 *
 * Read: PDF 1.x and 2.0 with object streams; FlateDecode, ASCII85Decode and ASCIIHexDecode; simple, Type 0 and Type 3 fonts,
 * by ToUnicode or a known encoding; form XObjects; turned pages. Not read: text drawn as lines, LZW, encrypted files.
 */

var TFAI_RD = {
  VERSION: 'PDF@1',
  MAX_PAGES: 1000,
  MAX_STREAM: 33554432,       // bytes of one inflated stream
  MAX_TEXT: 5242880,          // as a CSV file (K3 tfai_format_action)
  DEPTH: 6,                   // form XObjects in one another
  DAY: new RegExp('^([0-9]{4}-[0-9]{2}-[0-9]{2}|[A-Z][a-z]{2,8}\\.? [0-9]{1,2}, [0-9]{4}|[0-9]{1,2} [A-Z][a-z]{2,8}\\.? [0-9]{4})$'),
  AMOUNT: /^[-(]?\s?(CA|US)?[$€£¥]?\s?-?[0-9][0-9,]*(\.[0-9]{1,2})?\)?$/,
  // widths of Helvetica for the characters 32 to 126, for a font of the standard 14 that names none
  HELV: [278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556,
    556, 556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556,
    833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500,
    556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500,
    334, 260, 334, 584],
  // Windows-1252, the characters 128 to 159
  WIN: [0x20ac, 0xfffd, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0xfffd,
    0x017d, 0xfffd, 0xfffd, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a,
    0x0153, 0xfffd, 0x017e, 0x0178],
  GLYPH: { space: 32, exclam: 33, quotedbl: 34, numbersign: 35, dollar: 36, percent: 37, ampersand: 38, quotesingle: 39,
    parenleft: 40, parenright: 41, asterisk: 42, plus: 43, comma: 44, hyphen: 45, minus: 45, period: 46, slash: 47,
    zero: 48, one: 49, two: 50, three: 51, four: 52, five: 53, six: 54, seven: 55, eight: 56, nine: 57, colon: 58,
    semicolon: 59, less: 60, equal: 61, greater: 62, question: 63, at: 64, bracketleft: 91, backslash: 92,
    bracketright: 93, asciicircum: 94, underscore: 95, grave: 96, braceleft: 123, bar: 124, braceright: 125,
    asciitilde: 126, quoteleft: 0x2018, quoteright: 0x2019, quotedblleft: 0x201c, quotedblright: 0x201d, bullet: 0x2022,
    endash: 0x2013, emdash: 0x2014, Euro: 0x20ac, sterling: 163, yen: 165, eacute: 233, egrave: 232, ecircumflex: 234,
    agrave: 224, acircumflex: 226, ccedilla: 231, ocircumflex: 244, ugrave: 249, ucircumflex: 251, icircumflex: 238,
    Eacute: 201, Egrave: 200, Agrave: 192, Ccedilla: 199, fi: 0xfb01, fl: 0xfb02 },
};

// ------------------------------------------------------------------------------------------ entry
function rdRead_(u) {
  try {
    var doc = rdOpen_(u);
    var pages = rdPages_(doc);
    if (!pages.length) return { pages: 0, why: 'FORMAT' };
    var out = ['#TFAI-PDF@1,' + pages.length];
    var state = { columns: null };
    var some = false;
    var size = 0;
    for (var i = 0; i < pages.length; i++) {
      var lines = rdLines_(rdPageText_(doc, pages[i]));
      if (lines.length) some = true;
      var rows = rdRows_(lines, state);
      out.push('#PAGE,' + (i + 1) + ',' + lines.length + ',' + rows.dated);
      rows.cells.forEach(function (cells) {
        var t = [i + 1].concat(cells.map(rdCsv_)).join(',');
        size += t.length + 1;
        out.push(t);
      });
      if (size > TFAI_RD.MAX_TEXT) return { pages: pages.length, why: 'SIZE' };
    }
    if (!some) return { pages: pages.length, why: 'PICTURE' };
    return { pages: pages.length, text: out.join('\n') + '\n' };
  } catch (e) {
    if (e && e.rdWhy) return { pages: 0, why: e.rdWhy };
    throw e;
  }
}

function rdFail_(why) {
  var e = new Error('E-K4-PDF ' + why);
  e.rdWhy = why;
  return e;
}

function rdCsv_(t) {
  var v = String(t).replace(/\s+/g, ' ').trim();
  return /[",]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v;
}

// ------------------------------------------------------------------------------------------ objects
// Values: a number, {n: name}, {s: string of bytes}, an array, {d: dictionary, at, to} (at: its stream), {r: number of an
// object}, {k: keyword}, true, false, null.
function rdLexer_(s, pos) {
  var L = { s: s, pos: pos };
  var WS = /[\x00\t\n\f\r ]/;
  var END = /[\x00\t\n\f\r ()<>[\]{}/%]/;
  function skip() {
    for (;;) {
      while (L.pos < s.length && WS.test(s[L.pos])) L.pos += 1;
      if (s[L.pos] !== '%') return;
      while (L.pos < s.length && s[L.pos] !== '\n' && s[L.pos] !== '\r') L.pos += 1;
    }
  }
  function word() {
    var from = L.pos;
    while (L.pos < s.length && !END.test(s[L.pos])) L.pos += 1;
    return s.slice(from, L.pos);
  }
  function literal() {
    var depth = 1;
    var out = '';
    L.pos += 1;
    while (L.pos < s.length) {
      var c = s[L.pos++];
      if (c === '\\') {
        var e = s[L.pos++];
        var oct = /[0-7]/.test(e) ? e : null;
        if (oct !== null) {
          for (var i = 0; i < 2 && /[0-7]/.test(s[L.pos] || ''); i++) oct += s[L.pos++];
          out += String.fromCharCode(parseInt(oct, 8) & 255);
        } else if (e === '\r') {
          if (s[L.pos] === '\n') L.pos += 1;
        } else if (e !== '\n') {
          var at = 'nrtbf'.indexOf(e);
          out += at < 0 ? e : '\n\r\t\b\f'[at];
        }
      } else if (c === '(') {
        depth += 1;
        out += c;
      } else if (c === ')') {
        depth -= 1;
        if (!depth) return { s: out };
        out += c;
      } else {
        out += c;
      }
    }
    throw rdFail_('FORMAT');
  }
  function hexed() {
    var end = s.indexOf('>', L.pos);
    if (end < 0) throw rdFail_('FORMAT');
    var h = s.slice(L.pos + 1, end).replace(/[^0-9A-Fa-f]/g, '');
    if (h.length % 2) h += '0';
    L.pos = end + 1;
    var out = '';
    for (var i = 0; i < h.length; i += 2) out += String.fromCharCode(parseInt(h.substr(i, 2), 16));
    return { s: out };
  }
  // the next value; undefined at the end
  L.next = function () {
    skip();
    if (L.pos >= s.length) return undefined;
    var c = s[L.pos];
    if (c === '/') {
      L.pos += 1;
      return { n: word().replace(/#([0-9A-Fa-f]{2})/g, function (_, h) { return String.fromCharCode(parseInt(h, 16)); }) };
    }
    if (c === '(') return literal();
    if (c === '<' && s[L.pos + 1] === '<') {
      L.pos += 2;
      var d = {};
      for (;;) {
        var key = L.next();
        if (key === undefined) throw rdFail_('FORMAT');
        if (key && key.k === '>>') return { d: d };
        if (!key || key.n === undefined) throw rdFail_('FORMAT');
        var v = L.value();
        if (v && v.k === '>>') return { d: d };
        d[key.n] = v;
      }
    }
    if (c === '<') return hexed();
    if (c === '>' && s[L.pos + 1] === '>') {
      L.pos += 2;
      return { k: '>>' };
    }
    if (c === '[') {
      L.pos += 1;
      var a = [];
      for (;;) {
        var x = L.value();
        if (x === undefined) throw rdFail_('FORMAT');
        if (x && x.k === ']') return a;
        a.push(x);
      }
    }
    if (c === ']' || c === '{' || c === '}' || c === ')' || c === '>') {
      L.pos += 1;
      return { k: c };
    }
    var w = word();
    if (/^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$/.test(w)) return Number(w);
    if (/^[-+]+[0-9.]+$/.test(w)) return Number(w.replace(/^[-+]+/, '-')) || 0;
    if (w === 'true' || w === 'false') return w === 'true';
    if (w === 'null') return null;
    if (!w) {
      L.pos += 1;
      return { k: c };
    }
    return { k: w };
  };
  // the next value, where "12 0 R" is a reference
  L.value = function () {
    var v = L.next();
    if (typeof v !== 'number' || v < 0 || v % 1) return v;
    var back = L.pos;
    var m = /^[\x00\t\n\f\r ]+[0-9]+[\x00\t\n\f\r ]+R(?![A-Za-z0-9])/.exec(s.substr(back, 24));
    if (!m) return v;
    L.pos = back + m[0].length;
    return { r: v };
  };
  return L;
}

function rdOpen_(u) {
  var s = inBinary_(u);
  if (s.slice(0, 1024).indexOf('%PDF-') < 0) throw rdFail_('FORMAT');
  var doc = { u: u, s: s, o: {}, fonts: {} };
  if (/trailer[\x00\t\n\f\r ]*<<(?:(?!startxref)[\s\S]){0,4000}?\/Encrypt[\x00\t\n\f\r ]/.test(s)) throw rdFail_('ENCRYPTED');
  var re = /(\d{1,10})[\x00\t\n\f\r ]+\d{1,5}[\x00\t\n\f\r ]+obj(?![A-Za-z])/g;
  var packs = [];
  var m;
  while ((m = re.exec(s))) {
    var L = rdLexer_(s, re.lastIndex);
    var v = L.value();
    if (v && v.d) {
      var st = /^[\x00\t\n\f\r ]*stream(\r\n|\n|\r)/.exec(s.substr(L.pos, 64));
      if (st) {
        v.at = L.pos + st[0].length;
        v.to = rdStreamEnd_(s, v);
        L.pos = v.to;
        var type = v.d.Type && v.d.Type.n;
        if (type === 'XRef' && v.d.Encrypt) throw rdFail_('ENCRYPTED');
        if (type === 'ObjStm') packs.push(v);
      }
    }
    doc.o[m[1]] = v;  // the last definition in the file counts
    re.lastIndex = Math.max(re.lastIndex, L.pos);
  }
  packs.forEach(function (p) {
    var body = inBinary_(rdData_(doc, p));
    var head = rdLexer_(body, 0);
    var first = Number(rdGet_(doc, p.d.First));
    var count = Number(rdGet_(doc, p.d.N));
    var at = [];
    for (var i = 0; i < count; i++) at.push([head.next(), head.next()]);
    at.forEach(function (x) {
      if (typeof x[0] !== 'number' || typeof x[1] !== 'number') throw rdFail_('FORMAT');
      doc.o[x[0]] = rdLexer_(body, first + x[1]).value();
    });
  });
  return doc;
}

// where the data of a stream end: at its length when "endstream" follows there, else before the next "endstream"
function rdStreamEnd_(s, v) {
  if (typeof v.d.Length === 'number' && /^[\x00\t\n\f\r ]*endstream/.test(s.substr(v.at + v.d.Length, 20))) return v.at + v.d.Length;
  var end = s.indexOf('endstream', v.at);
  if (end < 0) throw rdFail_('FORMAT');
  if (s[end - 1] === '\n') end -= 1;
  if (s[end - 1] === '\r') end -= 1;
  return Math.max(end, v.at);
}

function rdGet_(doc, v) {
  for (var i = 0; v && v.r !== undefined && i < 20; i++) v = doc.o[v.r];
  return v && v.r !== undefined ? null : v;
}

function rdDict_(doc, v) {
  var x = rdGet_(doc, v);
  return x && x.d ? x.d : {};
}

function rdData_(doc, v) {
  var data = doc.u.subarray ? doc.u.subarray(v.at, v.to) : doc.u.slice(v.at, v.to);
  var filters = [].concat(rdGet_(doc, v.d.Filter) || []);
  var parms = [].concat(rdGet_(doc, v.d.DecodeParms) || []);
  filters.forEach(function (f, i) {
    var name = (rdGet_(doc, f) || {}).n;
    var p = rdDict_(doc, parms[i]);
    if (name === 'FlateDecode' || name === 'Fl') {
      if (data.length < 3 || (data[0] & 15) !== 8 || data[1] & 32) throw rdFail_('FORMAT');
      var r = inInflate_(data, 2, data.length, TFAI_RD.MAX_STREAM, true);
      if (r.why) throw rdFail_(r.why);
      data = rdPredict_(r.data, rdGet_(doc, p.Predictor) || 1, rdGet_(doc, p.Colors) || 1, rdGet_(doc, p.BitsPerComponent) || 8,
        rdGet_(doc, p.Columns) || 1);
    } else if (name === 'ASCIIHexDecode' || name === 'AHx') {
      var h = inBinary_(data).replace(/>[\s\S]*$/, '');
      data = rdBytes_(rdLexer_('<' + h + '>', 0).next().s);
    } else if (name === 'ASCII85Decode' || name === 'A85') {
      data = rdBase85_(inBinary_(data));
    } else {
      throw rdFail_('FORMAT');  // LZW, or a picture's filter
    }
  });
  return data;
}

function rdBytes_(bin) {
  var u = new Uint8Array(bin.length);
  for (var i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
  return u;
}

function rdBase85_(t) {
  var s = t.replace(/~>[\s\S]*$/, '').replace(/^\s*<~/, '').replace(/\s+/g, '');
  var out = [];
  for (var i = 0; i < s.length;) {
    if (s[i] === 'z') {
      out.push(0, 0, 0, 0);
      i += 1;
      continue;
    }
    var g = s.substr(i, 5);
    var v = 0;
    for (var j = 0; j < 5; j++) v = v * 85 + (j < g.length ? g.charCodeAt(j) - 33 : 84);
    for (j = 0; j < g.length - 1; j++) out.push(Math.floor(v / Math.pow(256, 3 - j)) % 256);
    i += 5;
  }
  return new Uint8Array(out);
}

// the PNG predictors of a Flate stream (PDF 32000-1, 7.4.4.4); 1 = none
function rdPredict_(u, predictor, colors, bits, columns) {
  if (predictor < 10) {
    if (predictor === 1) return u;
    throw rdFail_('FORMAT');
  }
  var bpp = Math.max(1, (colors * bits) >> 3);
  var len = (colors * bits * columns + 7) >> 3;
  var rows = Math.floor(u.length / (len + 1));
  var out = new Uint8Array(rows * len);
  for (var y = 0; y < rows; y++) {
    var kind = u[y * (len + 1)];
    for (var x = 0; x < len; x++) {
      var a = x >= bpp ? out[y * len + x - bpp] : 0;
      var b = y ? out[(y - 1) * len + x] : 0;
      var c = y && x >= bpp ? out[(y - 1) * len + x - bpp] : 0;
      var add = 0;
      if (kind === 1) add = a;
      else if (kind === 2) add = b;
      else if (kind === 3) add = (a + b) >> 1;
      else if (kind === 4) {
        var pa = Math.abs(b - c);
        var pb = Math.abs(a - c);
        var pc = Math.abs(a + b - 2 * c);
        add = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      out[y * len + x] = (u[y * (len + 1) + 1 + x] + add) & 255;
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------ pages
function rdPages_(doc) {
  var root = null;
  Object.keys(doc.o).forEach(function (k) {
    var v = doc.o[k];
    if (v && v.d && v.d.Type && v.d.Type.n === 'Catalog') root = v.d;
  });
  if (!root) throw rdFail_('FORMAT');
  var out = [];
  var seen = {};
  (function walk(ref, res, rotate) {
    if (ref && ref.r !== undefined) {
      if (seen[ref.r]) throw rdFail_('FORMAT');
      seen[ref.r] = true;
    }
    var p = rdDict_(doc, ref);
    var own = p.Resources ? rdDict_(doc, p.Resources) : res;
    var turn = p.Rotate !== undefined ? Number(rdGet_(doc, p.Rotate)) || 0 : rotate;
    var kids = rdGet_(doc, p.Kids);
    if (Array.isArray(kids)) {
      kids.forEach(function (k) { walk(k, own, turn); });
    } else {
      out.push({ contents: p.Contents, res: own, rotate: ((turn % 360) + 360) % 360 });
      if (out.length > TFAI_RD.MAX_PAGES) throw rdFail_('SIZE');
    }
  })(root.Pages, {}, 0);
  return out;
}

function rdMul_(a, b) {
  return [a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3], a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3],
    a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5]];
}

// the pieces of text of a page: [{x0, x1, y, size, t}], upright, y growing upwards
function rdPageText_(doc, page) {
  var out = [];
  var c = rdGet_(doc, page.contents);
  var body = [].concat(c || []).map(function (x) {
    var v = rdGet_(doc, x);
    return v && v.at !== undefined ? inBinary_(rdData_(doc, v)) : '';
  }).join('\n');
  var turned = { 0: [1, 0, 0, 1, 0, 0], 90: [0, -1, 1, 0, 0, 0], 180: [-1, 0, 0, -1, 0, 0], 270: [0, 1, -1, 0, 0, 0] };
  rdRun_(doc, body, page.res, turned[page.rotate] || turned[0], out, 0);
  return out;
}

function rdRun_(doc, body, res, ctm, out, depth) {
  var L = rdLexer_(body, 0);
  var fonts = rdDict_(doc, res.Font);
  var forms = rdDict_(doc, res.XObject);
  var g = { ctm: ctm, font: null, size: 0, tc: 0, tw: 0, th: 1, tl: 0, rise: 0 };
  var stack = [];
  var args = [];
  var tm = [1, 0, 0, 1, 0, 0];
  var line = tm;
  function move(x, y) {
    line = rdMul_([1, 0, 0, 1, x, y], line);
    tm = line;
  }
  function show(str) {
    if (!g.font || !str) return;
    var t = '';
    var w = 0;
    var step = g.font.wide ? 2 : 1;
    for (var i = 0; i + step <= str.length; i += step) {
      var code = step === 2 ? str.charCodeAt(i) * 256 + str.charCodeAt(i + 1) : str.charCodeAt(i);
      t += g.font.text(code);
      w += (g.font.width(code) * g.size + g.tc + (step === 1 && code === 32 ? g.tw : 0)) * g.th;
    }
    var at = rdMul_(rdMul_([1, 0, 0, 1, 0, g.rise], tm), g.ctm);
    var end = rdMul_(rdMul_([1, 0, 0, 1, w, g.rise], tm), g.ctm);
    var size = Math.abs(g.size) * Math.sqrt(at[2] * at[2] + at[3] * at[3]);
    if (/\S/.test(t) && Math.abs(end[5] - at[5]) < 0.2 * size + 0.01) {  // upright text only
      out.push({ x0: Math.min(at[4], end[4]), x1: Math.max(at[4], end[4]), y: at[5], size: size, t: t });
    } else if (t && !/\S/.test(t) && out.length) {
      out.push({ x0: Math.min(at[4], end[4]), x1: Math.max(at[4], end[4]), y: at[5], size: size, t: ' ' });
    }
    tm = rdMul_([1, 0, 0, 1, w, 0], tm);
  }
  for (;;) {
    var v = L.next();
    if (v === undefined) break;
    if (!v || v.k === undefined) {
      args.push(v);
      if (args.length > 64) args.shift();
      continue;
    }
    var a = args;
    args = [];
    var n = a.length;
    switch (v.k) {
      case 'q': stack.push(JSON.stringify([g.ctm, g.size, g.tc, g.tw, g.th, g.tl, g.rise]), g.font); break;
      case 'Q':
        if (stack.length) {
          g.font = stack.pop();
          var b = JSON.parse(stack.pop());
          g.ctm = b[0]; g.size = b[1]; g.tc = b[2]; g.tw = b[3]; g.th = b[4]; g.tl = b[5]; g.rise = b[6];
        }
        break;
      case 'cm': if (n >= 6) g.ctm = rdMul_(a.slice(n - 6), g.ctm); break;
      case 'BT': tm = line = [1, 0, 0, 1, 0, 0]; break;
      case 'Tf':
        if (n >= 2 && a[n - 2] && a[n - 2].n !== undefined) {
          g.font = rdFont_(doc, fonts[a[n - 2].n]);
          g.size = Number(a[n - 1]) || 0;
        }
        break;
      case 'Tc': g.tc = Number(a[0]) || 0; break;
      case 'Tw': g.tw = Number(a[0]) || 0; break;
      case 'Tz': g.th = (Number(a[0]) || 100) / 100; break;
      case 'TL': g.tl = Number(a[0]) || 0; break;
      case 'Ts': g.rise = Number(a[0]) || 0; break;
      case 'Td': if (n >= 2) move(a[n - 2], a[n - 1]); break;
      case 'TD': if (n >= 2) { g.tl = -a[n - 1]; move(a[n - 2], a[n - 1]); } break;
      case 'Tm': if (n >= 6) tm = line = a.slice(n - 6); break;
      case 'T*': move(0, -g.tl); break;
      case 'Tj': if (n && a[n - 1]) show(a[n - 1].s); break;
      case "'": move(0, -g.tl); if (n && a[n - 1]) show(a[n - 1].s); break;
      case '"': if (n >= 3) { g.tw = Number(a[n - 3]) || 0; g.tc = Number(a[n - 2]) || 0; move(0, -g.tl); show(a[n - 1] && a[n - 1].s); } break;
      case 'TJ':
        if (Array.isArray(a[n - 1])) {
          a[n - 1].forEach(function (x) {
            if (typeof x === 'number') tm = rdMul_([1, 0, 0, 1, -x / 1000 * g.size * g.th, 0], tm);
            else if (x && x.s !== undefined) show(x.s);
          });
        }
        break;
      case 'BI': {  // a picture in the text: passed over
        var end = /[\x00\t\n\f\r ]EI(?=[\x00\t\n\f\r ]|$)/g;
        end.lastIndex = L.pos;
        L.pos = end.exec(body) ? end.lastIndex : body.length;
        break;
      }
      case 'Do': {
        var form = n && a[n - 1] && a[n - 1].n !== undefined ? rdGet_(doc, forms[a[n - 1].n]) : null;
        if (form && form.d && form.at !== undefined && form.d.Subtype && form.d.Subtype.n === 'Form' && depth < TFAI_RD.DEPTH) {
          var mat = rdGet_(doc, form.d.Matrix);
          rdRun_(doc, inBinary_(rdData_(doc, form)), form.d.Resources ? rdDict_(doc, form.d.Resources) : res,
            Array.isArray(mat) && mat.length === 6 ? rdMul_(mat, g.ctm) : g.ctm, out, depth + 1);
        }
        break;
      }
      default:
    }
  }
}

// ------------------------------------------------------------------------------------------ fonts
// {wide: codes of two bytes, text(code), width(code) as a share of the font size}
function rdFont_(doc, ref) {
  var key = ref && ref.r !== undefined ? ref.r : null;
  if (key !== null && doc.fonts[key]) return doc.fonts[key];
  var f = rdDict_(doc, ref);
  var sub = f.Subtype && f.Subtype.n;
  var wide = sub === 'Type0';
  var uni = rdGet_(doc, f.ToUnicode);
  var map = uni && uni.at !== undefined ? rdCmap_(inBinary_(rdData_(doc, uni))) : {};
  var widths = {};
  var rest = 0;
  var unit = 0.001;
  var names = {};
  if (wide) {
    var dd = rdDict_(doc, (rdGet_(doc, f.DescendantFonts) || [])[0]);
    rest = rdGet_(doc, dd.DW);
    if (typeof rest !== 'number') rest = 1000;
    var w = rdGet_(doc, dd.W) || [];
    for (var i = 0; i < w.length;) {
      var from = rdGet_(doc, w[i]);
      var next = rdGet_(doc, w[i + 1]);
      if (Array.isArray(next)) {
        next.forEach(function (x, j) { widths[from + j] = rdGet_(doc, x); });
        i += 2;
      } else {
        for (var c = from; c <= next && c - from < 65536; c++) widths[c] = rdGet_(doc, w[i + 2]);
        i += 3;
      }
    }
  } else {
    var first = Number(rdGet_(doc, f.FirstChar)) || 0;
    var list = rdGet_(doc, f.Widths);
    rest = Number(rdGet_(doc, rdDict_(doc, f.FontDescriptor).MissingWidth)) || 0;
    if (Array.isArray(list)) {
      list.forEach(function (x, j) { widths[first + j] = rdGet_(doc, x); });
    } else {
      var mono = /Courier/.test((rdGet_(doc, f.BaseFont) || {}).n || '');
      rest = mono ? 600 : 556;
      if (!mono) TFAI_RD.HELV.forEach(function (x, j) { widths[32 + j] = x; });
    }
    var fm = rdGet_(doc, f.FontMatrix);
    if (sub === 'Type3' && Array.isArray(fm)) unit = Math.abs(Number(rdGet_(doc, fm[0]))) || unit;
    var at = 0;
    (rdGet_(doc, rdDict_(doc, f.Encoding).Differences) || []).forEach(function (x) {
      var v = rdGet_(doc, x);
      if (typeof v === 'number') at = v;
      else if (v && v.n !== undefined) names[at++] = v.n;
    });
  }
  var symbol = /Symbol|ZapfDingbats/.test((rdGet_(doc, f.BaseFont) || {}).n || '');
  var out = {
    wide: wide,
    width: function (code) { return (typeof widths[code] === 'number' ? widths[code] : rest) * unit; },
    text: function (code) {
      if (map[code] !== undefined) return map[code];
      if (wide || symbol) return '\ufffd';
      if (names[code] !== undefined) return rdGlyph_(names[code]);
      if (sub === 'Type3') return '\ufffd';
      if (code < 32) return code === 9 || code === 10 || code === 13 ? ' ' : '\ufffd';
      if (code >= 128 && code < 160) return String.fromCharCode(TFAI_RD.WIN[code - 128]);
      return code === 160 ? ' ' : String.fromCharCode(code);
    },
  };
  if (key !== null) doc.fonts[key] = out;
  return out;
}

function rdGlyph_(name) {
  if (/^[A-Za-z]$/.test(name)) return name;
  if (Object.prototype.hasOwnProperty.call(TFAI_RD.GLYPH, name)) return String.fromCharCode(TFAI_RD.GLYPH[name]);
  var m = /^(?:uni([0-9A-Fa-f]{4})|u([0-9A-Fa-f]{4,5}))$/.exec(name);
  return m ? String.fromCodePoint(parseInt(m[1] || m[2], 16)) : '\ufffd';
}

// a ToUnicode CMap: code -> text
function rdCmap_(body) {
  var map = {};
  var num = function (v) {
    var n = 0;
    for (var i = 0; i < v.length; i++) n = n * 256 + v.charCodeAt(i);
    return n;
  };
  var txt = function (v) {
    var t = '';
    for (var i = 0; i + 1 < v.length; i += 2) t += String.fromCharCode(v.charCodeAt(i) * 256 + v.charCodeAt(i + 1));
    return t.replace(/\u00a0/g, ' ').replace(/\u0000/g, '');
  };
  var L = rdLexer_(body, 0);
  var args = [];
  for (;;) {
    var v = L.next();
    if (v === undefined) return map;
    if (!v || v.k === undefined) {
      args.push(v);
      continue;
    }
    if (v.k === 'endbfchar') {
      for (var i = 0; i + 1 < args.length; i += 2) if (args[i].s !== undefined && args[i + 1].s !== undefined) map[num(args[i].s)] = txt(args[i + 1].s);
    } else if (v.k === 'endbfrange') {
      for (i = 0; i + 2 < args.length; i += 3) {
        var a = num(args[i].s || '');
        var b = num(args[i + 1].s || '');
        var to = args[i + 2];
        for (var c = a; c <= b && c - a < 65536; c++) {
          if (Array.isArray(to)) {
            if (to[c - a] && to[c - a].s !== undefined) map[c] = txt(to[c - a].s);
          } else if (to && to.s !== undefined) {
            var t = txt(to.s);
            map[c] = t.slice(0, -1) + String.fromCharCode(t.charCodeAt(t.length - 1) + c - a);
          }
        }
      }
    }
    args = [];
  }
}

// ------------------------------------------------------------------------------------------ lines and cells
// the pieces as printed lines, from the top: [{y, size, parts: [{x0, x1, t}]}]; what stands close together is one part
function rdLines_(pieces) {
  var lines = [];
  pieces.map(function (p, i) { return { p: p, i: i }; }).sort(function (a, b) { return b.p.y - a.p.y || a.i - b.i; })
    .forEach(function (e) {
      var l = lines[lines.length - 1];
      if (l && l.y - e.p.y <= 0.3 * Math.max(l.size, e.p.size)) {
        l.at.push(e.p);
        l.size = Math.max(l.size, e.p.size);
      } else {
        lines.push({ y: e.p.y, size: e.p.size, at: [e.p] });
      }
    });
  lines.forEach(function (l) {
    l.parts = [];
    l.at.sort(function (a, b) { return a.x0 - b.x0 || a.x1 - b.x1; });
    l.at.forEach(function (p) {
      var last = l.parts[l.parts.length - 1];
      var gap = last ? p.x0 - last.x1 : 0;
      if (last && gap <= 0.6 * l.size) {
        last.t += (gap > 0.15 * l.size && !/\s$/.test(last.t) && !/^\s/.test(p.t) ? ' ' : '') + p.t;
        if (/\S/.test(p.t)) last.x1 = Math.max(last.x1, p.x1);
      } else if (/\S/.test(p.t)) {
        l.parts.push({ x0: p.x0, x1: p.x1, t: p.t });
      }
    });
    l.parts.forEach(function (p) { p.t = p.t.replace(/\s+/g, ' ').trim(); });
    delete l.at;
  });
  return lines.filter(function (l) { return l.parts.length; });
}

// the lines as rows of cells; state.columns are those of the last heading with a debit and a credit
function rdRows_(lines, state) {
  var rows = [];
  var dated = 0;
  var headed = false;
  lines.forEach(function (l) {
    var names = l.parts.map(function (p) { return p.t.toLowerCase(); });
    var has = function (w) { return names.some(function (t) { return t.indexOf(w) === 0; }); };
    if (l.parts.length >= 3 && has('debit') && has('credit') && !names.some(function (t) { return TFAI_RD.AMOUNT.test(t); })) {
      state.columns = l.parts.map(function (p) {
        return { x0: p.x0, x1: p.x1, amount: /^(debit|credit|balance|amount|net|starting|opening|ending|closing)/i.test(p.t),
                 text: /^descr/i.test(p.t) };
      });
      headed = true;
      rows.push({ y: l.y, size: l.size, head: true, cells: l.parts.map(function (p) { return p.t; }) });
      return;
    }
    // the rest of a heading printed on two lines, such as "(In Business Currency)"
    if (headed && l.parts.every(function (p) { return /^[(]?((in|business|currency)\b[)\s]*)+$/i.test(p.t); })) return;
    headed = false;
    // a day that a description prints at the beginning of its own line is no row
    if (TFAI_RD.DAY.test(l.parts[0].t) && !(state.columns && state.columns[rdColumn_(state.columns, l.parts[0], -1)].text)) dated += 1;
    if (!state.columns) {
      rows.push({ y: l.y, size: l.size, cells: l.parts.map(function (p) { return p.t; }) });
      return;
    }
    var cells = state.columns.map(function () { return ''; });
    var last = -1;
    l.parts.forEach(function (p) {
      var c = rdColumn_(state.columns, p, last);
      cells[c] += (cells[c] ? ' ' : '') + p.t;
      last = c;
    });
    rows.push({ y: l.y, size: l.size, cells: cells });
  });
  return { dated: dated, cells: rdJoin_(rows, state.columns).map(function (r) { return r.cells; }) };
}

function rdColumn_(cols, p, last) {
  var amount = TFAI_RD.AMOUNT.test(p.t) && /[.]\d\d\)?$/.test(p.t);
  var best = -1;
  var near = Infinity;
  cols.forEach(function (c, i) {
    if (c.amount !== amount || i < last) return;
    var over = Math.min(p.x1, c.x1) - Math.max(p.x0, c.x0);
    var d = over > 0 ? -over : Math.min(Math.abs(p.x0 - c.x0), Math.abs(p.x1 - c.x1));
    if (amount) d = Math.abs(p.x1 - c.x1);  // amounts stand on the right edge of their column
    if (d < near) {
      near = d;
      best = i;
    }
  });
  if (best >= 0 && !amount && last >= 0 && cols[last].text && near > 0) return last;  // the text goes on after a wide gap
  if (best >= 0) return best;
  return last >= 0 ? last : 0;
}

// A line with nothing but text in the description belongs to the nearest line that begins with a day: above, below, or
// around it, as the table sets a description of several lines.
function rdJoin_(rows, cols) {
  var at = cols ? cols.map(function (c) { return !!c.text; }).indexOf(true) : -1;
  if (at < 0) return rows;
  var alone = function (r) { return !r.head && r.cells.length === cols.length && r.cells.every(function (t, i) { return i === at ? t : !t; }); };
  var day = function (r) { return !r.head && r.cells.some(function (t, i) { return i !== at && TFAI_RD.DAY.test(t); }); };
  var more = {};
  rows.forEach(function (r, i) {
    if (!alone(r)) return;
    var best = -1;
    rows.forEach(function (d, j) {
      if (!day(d) || Math.abs(d.y - r.y) > 3.2 * r.size) return;
      for (var k = Math.min(i, j) + 1; k < Math.max(i, j); k++) if (!alone(rows[k])) return;  // another line lies between
      if (best < 0 || Math.abs(d.y - r.y) < Math.abs(rows[best].y - r.y)) best = j;
    });
    if (best >= 0) (more[best] = more[best] || []).push(i);
  });
  var gone = {};
  Object.keys(more).forEach(function (j) {
    var own = more[j].concat(Number(j)).sort(function (a, b) { return a - b; });
    rows[j].cells[at] = own.map(function (i) { return rows[i].cells[at]; }).filter(Boolean).join(' ');
    more[j].forEach(function (i) { gone[i] = true; });
  });
  return rows.filter(function (r, i) { return !gone[i]; });
}
