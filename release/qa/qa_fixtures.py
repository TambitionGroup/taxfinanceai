#!/usr/bin/env python3
"""Synthetic fixture files of WP-03 increment G (TFAI-DEC-R1A-002; FSD 1.0 Part B FU-3, FU-25 (1) to (4); INT-017).

One synthetic bank statement in three forms (CSV, XLSX, PDF), Word files with and without a macro project, ZIP archives
over each container guard and e-mails with HTML, attachments, a forwarded message and a remote image. The local tests
(tests/test_wp03_fixtures.py) and the Owner's QA run on real Drive use the same files.

Standard library only, deterministic: the same release writes the same bytes, so every file's SHA-256 is fixed by the
commit. Every name, amount and identifier is invented; the remote image points at example.invalid, which never
resolves (RFC 2606). The macro project is a few inert bytes that name a VBA storage; it holds no code.

    python release/qa/qa_fixtures.py OUT_DIR       # writes the files and OUT_DIR/manifest.json
"""
import io
import json
import sys
import zipfile
from decimal import Decimal
from hashlib import sha256
from pathlib import Path

# ---------------------------------------------------------------- the statement (one account, one month)
STATEMENT = {
    "bank": "Synthetic Bank",
    "account": "Chequing ****4321",
    "period_start": "2026-03-01",
    "period_end": "2026-03-31",
    "opening": "1000.00",
    "lines": [  # date, description, amount (positive is a credit), reference
        ("2026-03-05", "Synthetic customer deposit", "200.00", "SYN-R1"),
        ("2026-03-12", "Synthetic supplier payment", "-35.25", "SYN-R2"),
        ("2026-03-20", "Synthetic bank fee", "-14.75", "SYN-R3"),
    ],
}
STATEMENT["closing"] = str(Decimal(STATEMENT["opening"]) + sum(Decimal(x[2]) for x in STATEMENT["lines"]))
HEADER = ("date", "description", "amount", "ref")  # tests/test_b05_banking.py BANK_MAP
FIXED = (2026, 3, 31, 12, 0, 0)  # every ZIP entry's time, so the bytes do not depend on the clock

XLSX = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
DOCX = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
DOCM = "application/vnd.ms-word.document.macroEnabled.12"


def statement_csv():
    rows = [",".join(HEADER)] + [",".join(r) for r in STATEMENT["lines"]]
    return ("\n".join(rows) + "\n").encode()


def zip_of(entries, compression=zipfile.ZIP_DEFLATED, encrypted=False):
    """entries: [(name, bytes)]; a fixed time on every entry. ``encrypted`` sets general purpose flag bit 0 in every
    local and central header (the bytes stay readable: the flag alone is what the guard reads)."""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression) as z:
        for name, data in entries:
            info = zipfile.ZipInfo(name, FIXED)
            info.compress_type = compression
            info.external_attr = 0o644 << 16
            z.writestr(info, data)
    out = bytearray(buf.getvalue())
    if encrypted:
        for sig, at in ((b"PK\x03\x04", 6), (b"PK\x01\x02", 8)):
            i = out.find(sig)
            while i >= 0:
                out[i + at] |= 1
                i = out.find(sig, i + 4)
    return bytes(out)


# ---------------------------------------------------------------- XLSX (one sheet; inline strings, numeric amounts)
def _x(s):
    return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def statement_xlsx(sheets=None):
    sheets = sheets or [("Statement", [list(HEADER)] + [list(r) for r in STATEMENT["lines"]])]
    ns = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
    rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    parts = [("[Content_Types].xml",
              '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
              '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
              '<Default Extension="xml" ContentType="application/xml"/>'
              '<Override PartName="/xl/workbook.xml" '
              'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
              + "".join(f'<Override PartName="/xl/worksheets/sheet{i}.xml" '
                        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
                        for i in range(1, len(sheets) + 1))
              + "</Types>"),
             ("_rels/.rels",
              '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
              f'<Relationship Id="rId1" Type="{rel}/officeDocument" Target="xl/workbook.xml"/></Relationships>'),
             ("xl/workbook.xml",
              f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook {ns} xmlns:r="{rel}"><sheets>'
              + "".join(f'<sheet name="{_x(n)}" sheetId="{i}" r:id="rId{i}"/>' for i, (n, _) in enumerate(sheets, 1))
              + "</sheets></workbook>"),
             ("xl/_rels/workbook.xml.rels",
              '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
              + "".join(f'<Relationship Id="rId{i}" Type="{rel}/worksheet" Target="worksheets/sheet{i}.xml"/>'
                        for i in range(1, len(sheets) + 1))
              + "</Relationships>")]
    for i, (_, rows) in enumerate(sheets, 1):
        xml = []
        for r, row in enumerate(rows, 1):
            cells = []
            for c, v in enumerate(row):
                ref = f"{'ABCDEFGH'[c]}{r}"
                if r > 1 and c == 2:  # the amount: a number, as a bank's export writes it
                    cells.append(f'<c r="{ref}"><v>{_x(v)}</v></c>')
                else:
                    cells.append(f'<c r="{ref}" t="inlineStr"><is><t>{_x(v)}</t></is></c>')
            xml.append(f'<row r="{r}">{"".join(cells)}</row>')
        parts.append((f"xl/worksheets/sheet{i}.xml",
                      f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet {ns}><sheetData>'
                      + "".join(xml) + "</sheetData></worksheet>"))
    return zip_of([(n, t.encode()) for n, t in parts])


def xlsx_rows(data):
    """The cell texts of the first sheet of an XLSX written by statement_xlsx (what a conversion to CSV yields)."""
    import re
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        xml = z.read("xl/worksheets/sheet1.xml").decode()
    rows = []
    for row in re.findall(r"<row [^>]*>(.*?)</row>", xml):
        rows.append([v.replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")
                     for v in re.findall(r"<(?:t|v)>(.*?)</(?:t|v)>", row)])
    return rows


# ---------------------------------------------------------------- PDF (one page, text layer, Helvetica)
def _pdf_text(s):
    return s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def statement_lines():
    s = STATEMENT
    out = [f"{s['bank']}  Statement of account", f"Account: {s['account']}",
           f"Period: {s['period_start']} to {s['period_end']}", f"Opening balance: {s['opening']}", "",
           "Date        Description                       Amount     Ref"]
    out += [f"{d}  {desc:<32}  {amt:>8}  {ref}" for d, desc, amt, ref in s["lines"]]
    out += ["", f"Closing balance: {s['closing']}", "Synthetic test document. Not a real statement."]
    return out


def statement_pdf(lines=None):
    lines = lines or statement_lines()
    ops = ["BT", "/F1 10 Tf", "12 TL", "56 780 Td"]
    for ln in lines:
        ops.append(f"({_pdf_text(ln)}) Tj T*")
    ops.append("ET")
    stream = "\n".join(ops).encode("latin-1")
    objs = [b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> "
            b"/Contents 5 0 R >>",
            b"<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>",
            b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream"]
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offs = []
    for i, o in enumerate(objs, 1):
        offs.append(len(out))
        out += f"{i} 0 obj\n".encode() + o + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    out += b"".join(f"{o:010d} 00000 n \n".encode() for o in offs)
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


# ---------------------------------------------------------------- Word (DOCX and DOCM)
def word(text, macro=False):
    main = ("application/vnd.ms-word.document.macroEnabled.main+xml" if macro
            else "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml")
    rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
             '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
             '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
             '<Default Extension="xml" ContentType="application/xml"/>'
             + ('<Default Extension="bin" ContentType="application/vnd.ms-office.vbaProject"/>' if macro else "")
             + f'<Override PartName="/word/document.xml" ContentType="{main}"/></Types>')
    doc = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
           '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
           + "".join(f"<w:p><w:r><w:t>{_x(t)}</w:t></w:r></w:p>" for t in text) + "</w:body></w:document>")
    entries = [("[Content_Types].xml", types.encode()),
               ("_rels/.rels", ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                                f'<Relationship Id="rId1" Type="{rel}/officeDocument" Target="word/document.xml"/>'
                                "</Relationships>").encode()),
               ("word/document.xml", doc.encode())]
    if macro:
        entries.append(("word/_rels/document.xml.rels",
                        ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                         '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                         '<Relationship Id="rId1" Type="http://schemas.microsoft.com/office/2006/relationships/vbaProject"'
                         ' Target="vbaProject.bin"/></Relationships>').encode()))
        # inert: a compound-file signature and the UTF-16 names of a VBA storage; no module, no code
        vba = (bytes.fromhex("d0cf11e0a1b11ae1") + b"\x00" * 56 + "_VBA_PROJECT".encode("utf-16-le")
               + b"\x00\x00" + "Synthetic inert macro marker".encode("utf-16-le"))
        entries.append(("word/vbaProject.bin", vba))
    return zip_of(entries)


# ---------------------------------------------------------------- e-mail
def eml_html():
    """multipart/mixed: text and HTML alternatives (the HTML has a remote image, a script, an event handler and a
    form, all of which the agent removes before printing), a PDF and a CSV attachment, and a forwarded message."""
    pdf = statement_pdf(["Synthetic Supplier Ltd  Invoice SYN-INV-7", "Total: 35.25 CAD",
                         "Synthetic test document."])
    import base64
    b64 = base64.encodebytes(pdf).decode()
    csv = "date,description,amount,ref\n2026-03-12,Synthetic supplier payment,-35.25,SYN-R2\n"
    fwd = ("From: Synthetic Forwarder <forwarder@synthetic.invalid>\r\nTo: owner@synthetic.invalid\r\n"
           "Subject: Synthetic forwarded note\r\nDate: Tue, 17 Mar 2026 10:00:00 +0000\r\nMIME-Version: 1.0\r\n"
           "Content-Type: text/plain; charset=utf-8\r\n\r\nSynthetic forwarded text. Nothing real.\r\n")
    html = ('<html><head><style>p{color:red}</style><script>document.title="x"</script></head><body>'
            '<p onclick="alert(1)">Synthetic invoice SYN-INV-7 is attached.</p>'
            '<img src="https://example.invalid/track.png" width="1" height="1">'
            '<form action="https://example.invalid/post"><input name="q"></form>'
            '<p>Total: <b>35.25 CAD</b></p></body></html>')
    lines = [
        "From: Synthetic Supplier <billing@synthetic.invalid>", "To: owner@synthetic.invalid",
        "Subject: Synthetic invoice SYN-INV-7", "Date: Wed, 18 Mar 2026 09:00:00 +0000",
        "Message-ID: <syn-inv-7@synthetic.invalid>", "MIME-Version: 1.0",
        'Content-Type: multipart/mixed; boundary="syn-mixed"', "",
        "--syn-mixed", 'Content-Type: multipart/alternative; boundary="syn-alt"', "",
        "--syn-alt", "Content-Type: text/plain; charset=utf-8", "",
        "Synthetic invoice SYN-INV-7 is attached. Total: 35.25 CAD.", "",
        "--syn-alt", "Content-Type: text/html; charset=utf-8", "", html, "",
        "--syn-alt--", "",
        "--syn-mixed", 'Content-Type: application/pdf; name="SYN-INV-7.pdf"',
        'Content-Disposition: attachment; filename="SYN-INV-7.pdf"', "Content-Transfer-Encoding: base64", "",
        b64.rstrip("\n"), "",
        "--syn-mixed", 'Content-Type: text/csv; name="payment.csv"',
        'Content-Disposition: attachment; filename="payment.csv"', "", csv.rstrip("\n"), "",
        "--syn-mixed", "Content-Type: message/rfc822", 'Content-Disposition: attachment; filename="forwarded.eml"', "",
        fwd.rstrip("\r\n").replace("\r\n", "\n"), "",
        "--syn-mixed--", ""]
    return "\r\n".join(lines).encode()


def eml_parts(n=101):
    """More parts than the agent reads (EML_PARTS 100): refused whole, MIME_LIMIT."""
    lines = ["From: Synthetic <a@synthetic.invalid>", "To: owner@synthetic.invalid", "Subject: Synthetic many parts",
             "MIME-Version: 1.0", 'Content-Type: multipart/mixed; boundary="syn-many"', ""]
    for i in range(n):
        lines += ["--syn-many", "Content-Type: text/plain; charset=utf-8", "", f"Synthetic part {i}", ""]
    lines += ["--syn-many--", ""]
    return "\r\n".join(lines).encode()


def eml_malformed():
    """A multipart e-mail whose closing boundary never comes: refused whole, MIME_MALFORMED."""
    return ("From: Synthetic <a@synthetic.invalid>\r\nTo: owner@synthetic.invalid\r\nSubject: Synthetic broken\r\n"
            'MIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary="syn-open"\r\n\r\n'
            "--syn-open\r\nContent-Type: text/plain\r\n\r\nSynthetic text without an end\r\n").encode()


# ---------------------------------------------------------------- the files
def files():
    """[(name, media type, bytes, expected outcome)] in a fixed order."""
    inner = zip_of([("member-c.pdf", statement_pdf(["Synthetic nested member c", "Synthetic test document."]))])
    deepest = zip_of([("deep.pdf", statement_pdf(["Synthetic member three archives deep"]))])
    middle = zip_of([("level3.zip", deepest)])
    zero = b"\x00" * (20 * 1024 * 1024 + 1)
    big = b"\x00" * (18 * 1024 * 1024)
    return [
        ("statement.csv", "text/csv", statement_csv(),
         "PARSER record; statement import with the CSV mapping; checks TOTALS, PERIOD, CONTINUITY pass"),
        ("statement.xlsx", XLSX, statement_xlsx(),
         "one sheet: converted by Drive (DRIVE@1) to a DERIVED CSV, parsed like statement.csv"),
        ("statement-2sheets.xlsx", XLSX,
         statement_xlsx([("Statement", [list(HEADER)] + [list(r) for r in STATEMENT["lines"]]),
                         ("Notes", [["note"], ["Synthetic second sheet"]])]),
         "two sheets: HOST_PATH, the host reads it"),
        ("statement.pdf", "application/pdf", statement_pdf(),
         "host reading (AI_READ); the same values need the user's confirmation"),
        ("letter.docx", DOCX, word(["Synthetic letter to the company.", "Nothing real."]),
         "HOST_PATH TEXT_ONLY, no macro"),
        ("letter.docm", DOCM, word(["Synthetic letter with an inert macro marker."], macro=True),
         "HOST_PATH TEXT_ONLY, MACRO_PRESENT; never run"),
        ("archive.zip", "application/zip",
         zip_of([("docs/", b""), ("docs/member-a.pdf", statement_pdf(["Synthetic member a"])),
                 ("member-b.csv", b"date,description,amount,ref\n2026-03-06,Synthetic member b,2.00,SYN-B\n"),
                 ("inner.zip", inner), ("readme.bin", b"synthetic bytes of a type K3 does not accept")]),
         "EXPANDED: member-a.pdf, member-b.csv, inner.zip (then member-c.pdf, depth 2); readme.bin SKIPPED"),
        ("zip-members.zip", "application/zip",
         zip_of([(f"m{i:03d}.txt", f"synthetic {i}".encode()) for i in range(501)]),
         "REFUSED CONTAINER_LIMIT MEMBERS (501 > 500), nothing written"),
        ("zip-member-size.zip", "application/zip", zip_of([("zeros.txt", zero)]),
         "REFUSED CONTAINER_LIMIT MEMBER_SIZE (20 MiB + 1 byte), read from the central directory only"),
        ("zip-total-size.zip", "application/zip", zip_of([(f"z{i}.txt", big) for i in range(3)]),
         "REFUSED CONTAINER_LIMIT SIZE (54 MiB > 50 MiB), read from the central directory only"),
        ("zip-encrypted.zip", "application/zip", zip_of([("secret.pdf", b"%PDF-1.4 synthetic")], zipfile.ZIP_STORED,
                                                        encrypted=True),
         "REFUSED CONTAINER_LIMIT ENCRYPTED (flag bit 0)"),
        ("zip-method.zip", "application/zip", zip_of([("b.txt", b"synthetic bzip2 member")], zipfile.ZIP_BZIP2),
         "REFUSED CONTAINER_LIMIT METHOD (bzip2)"),
        ("zip-depth.zip", "application/zip", zip_of([("level2.zip", middle)]),
         "EXPANDED: level2.zip (depth 1), level3.zip (depth 2); deep.pdf would be depth 3, over the ZIP bound: "
         "level3.zip REFUSED CONTAINER_LIMIT DEPTH"),
        ("zip-broken.zip", "application/zip", b"PK\x03\x04 synthetic truncated archive",
         "REFUSED CONTAINER_LIMIT FORMAT (no central directory)"),
        ("mail.eml", "message/rfc822", eml_html(),
         "EXPANDED: body.txt, body.pdf (HTML printed after the remote image, script, handler and form are removed), "
         "SYN-INV-7.pdf, payment.csv, forwarded.eml (then its body.txt)"),
        ("mail-parts.eml", "message/rfc822", eml_parts(), "REFUSED MIME_LIMIT PARTS, nothing written"),
        ("mail-malformed.eml", "message/rfc822", eml_malformed(), "REFUSED MIME_MALFORMED, nothing written"),
    ]


def write(out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    manifest = {"statement": {k: v for k, v in STATEMENT.items() if k != "lines"} | {
        "lines": [dict(zip(HEADER, x)) for x in STATEMENT["lines"]]}, "files": []}
    for name, media, data, expect in files():
        (out / name).write_bytes(data)
        manifest["files"].append({"name": name, "media_type": media, "size": len(data),
                                  "sha256": sha256(data).hexdigest(), "expected": expect})
    (out / "manifest.json").write_text(json.dumps(manifest, indent=1) + "\n")
    return manifest


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python release/qa/qa_fixtures.py OUT_DIR")
    m = write(sys.argv[1])
    print(f"QA_FIXTURES_OK files={len(m['files'])} dir={sys.argv[1]}")
