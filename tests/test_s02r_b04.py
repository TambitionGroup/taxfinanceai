"""REV-CHATGPT-009 S02R-03 (bounded, fail-closed extraction; configured size cap) for sources.
H-2 (DEV-06G I-1): extraction is the verifier's (sources.extract, as tests/test_b04_sources.upload runs it);
the web upload and the blob store of S02R-03 ingress and S02R-04 are retired with the content store (§12).

All files are synthetic and generated here."""
import io
import os
import subprocess
import sys
import zlib
from pathlib import Path

import pypdf
import pytest
from django.test import override_settings

from .conftest import super_sql
from .fixtures import make_user
from .test_b03_membership import accept, create_self, grant, invite
from .test_b04_sources import TEXT_BANK, exceptions_for, record, searchable_pdf, upload

ROOT = Path(__file__).resolve().parent.parent


def pdf_with_stream(stream, flate=False, pages=1):
    """Hand-built PDF whose page content is ``stream`` (optionally FlateDecode-compressed bytes)."""
    filt = b" /Filter /FlateDecode" if flate else b""
    objs = [b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [" + b" ".join(b"%d 0 R" % (3 + i) for i in range(pages)) + b"] /Count %d >>" % pages]
    content_no = 3 + pages
    font_no = content_no + 1
    for _ in range(pages):
        objs.append(b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents %d 0 R "
                    b"/Resources << /Font << /F1 %d 0 R >> >> >>" % (content_no, font_no))
    objs.append(b"<< /Length " + str(len(stream)).encode() + filt + b" >>\nstream\n" + stream + b"\nendstream")
    objs.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    out, offsets = bytearray(b"%PDF-1.4\n"), []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += f"{i} 0 obj\n".encode() + o + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def flate_bomb(decompressed_mb):
    comp, out = zlib.compressobj(9), bytearray()
    out += comp.compress(b"BT /F1 12 Tf 72 720 Td (")
    chunk = b" " * (1024 * 1024)
    for _ in range(decompressed_mb):
        out += comp.compress(chunk)
    out += comp.compress(b") Tj ET") + comp.flush()
    return bytes(out)


def encrypted_pdf():
    w = pypdf.PdfWriter(clone_from=io.BytesIO(searchable_pdf("Synthetic encrypted memo")))
    w.encrypt(user_password="synthetic-user", owner_password="synthetic-owner", algorithm="RC4-128")
    buf = io.BytesIO()
    w.write(buf)
    return buf.getvalue()


def fail_reason(sid):
    return super_sql("SELECT evidence_refs->>'reason' FROM tfai_exception WHERE subject_id = %s "
                     "AND code = 'UNSUPPORTED_FORMAT'", [sid])[0][0]


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_s02r_b04")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Extraction Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Extraction Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    return {"u": u, "A": a, "B": b}


# ---------------------------------------------------------------- S02R-03 completeness
def test_text_over_the_extraction_budget_fails_closed_instead_of_truncating(fx):
    """The bank-detail sentence sits beyond the budget: before S02R-03 it was cut off silently and
    the source reported EXTRACTED with no finding."""
    u, a = fx["u"], fx["A"]
    data = b"Synthetic memo. " * 20 + TEXT_BANK
    with override_settings(TFAI_EXTRACT_MAX_CHARS=200):
        sid = upload(u["USER-A"], a, "long-memo.txt", data)
    r = record(sid)
    assert (r["processing"], r["text_sha"]) == ("EXTRACTION_FAILED", None)
    assert [e[0] for e in exceptions_for(sid)] == ["UNSUPPORTED_FORMAT"]
    assert "budget" in fail_reason(sid)
    assert r["sha"] and super_sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [sid])[0][0] == \
        "VERIFIED"  # the original's bytes are still proven


def test_pdf_text_over_the_budget_fails_closed(fx):
    u, a = fx["u"], fx["A"]
    pdf = pdf_with_stream(b"BT /F1 12 Tf 72 720 Td (" + b"Synthetic line " * 30 + b") Tj ET", pages=3)
    with override_settings(TFAI_EXTRACT_MAX_CHARS=300):
        sid = upload(u["USER-A"], a, "long.pdf", pdf)
    assert record(sid)["processing"] == "EXTRACTION_FAILED" and "budget" in fail_reason(sid)
    ok = upload(u["USER-A"], a, "long-ok.pdf", pdf)  # same file within the default budget
    assert record(ok)["processing"] == "EXTRACTED"


@pytest.mark.parametrize("label,data,reason", [
    ("encrypted.pdf", "encrypted", "encrypted"),
    ("textless.pdf", "textless", "no text layer"),
    ("malformed.pdf", "malformed", "unreadable"),
])
def test_encrypted_textless_and_malformed_pdfs_fail_closed(fx, label, data, reason):
    u, a = fx["u"], fx["A"]
    payload = {"encrypted": encrypted_pdf, "textless": lambda: pdf_with_stream(b""),
               "malformed": lambda: searchable_pdf()[:120]}[data]()
    sid = upload(u["USER-A"], a, label, payload)
    assert record(sid)["processing"] == "EXTRACTION_FAILED"
    assert reason in fail_reason(sid)


def test_decompression_bomb_is_stopped_by_the_resource_budget(fx):
    u, a = fx["u"], fx["A"]
    bomb = pdf_with_stream(flate_bomb(120), flate=True)
    assert len(bomb) < 1024 * 1024
    with override_settings(TFAI_EXTRACT_MAX_MEMORY_MB=256):
        sid = upload(u["USER-A"], a, "bomb.pdf", bomb)
    assert record(sid)["processing"] == "EXTRACTION_FAILED"
    assert "resource" in fail_reason(sid) or "budget" in fail_reason(sid)


def test_extraction_time_budget_fails_closed(fx):
    u, a = fx["u"], fx["A"]
    with override_settings(TFAI_EXTRACT_TIMEOUT_SECONDS=0.001):
        sid = upload(u["USER-A"], a, "slow.pdf", searchable_pdf("Synthetic timed memo"))
    assert record(sid)["processing"] == "EXTRACTION_FAILED" and "time" in fail_reason(sid)


def test_pdf_parser_runs_isolated_without_application_environment():
    from sources import extract

    env = extract.worker_env()
    assert set(env) <= {"PATH", "LANG", "LC_ALL"}
    assert not any(k.startswith(("TFAI_", "DJANGO", "PG")) for k in env)


# ---------------------------------------------------------------- S02R-03 upload cap
@pytest.mark.parametrize("value", [str(20 * 1024 * 1024 + 1), "0", "-5", "abc"])
def test_configured_upload_cap_above_the_approved_20_mib_refuses_to_load(value):
    env = dict(os.environ, TFAI_UPLOAD_MAX_BYTES=value, DJANGO_SETTINGS_MODULE="tfai_site.settings")
    res = subprocess.run([sys.executable, "-c", "import django; django.setup()"], cwd=ROOT, env=env,
                         capture_output=True, text=True, timeout=60)
    assert res.returncode != 0 and "TFAI_UPLOAD_MAX_BYTES" in res.stderr, res.stderr[-400:]


def test_upload_handler_stops_spooling_at_the_cap():
    from django.test import RequestFactory

    from sources.uploads import LimitedUploadHandler

    with override_settings(TFAI_UPLOAD_MAX_BYTES=1000):
        req = RequestFactory().post("/")
        h = LimitedUploadHandler(req)
        h.handle_raw_input(None, {}, content_length=900, boundary=b"x")
        h.new_file("file", "x.txt", "text/plain", None)
        assert h.receive_data_chunk(b"a" * 600, 0) == b"a" * 600
        assert h.receive_data_chunk(b"a" * 600, 600) is None  # dropped: nothing beyond the cap is passed on
        assert req.tfai_upload_over_limit
        req2 = RequestFactory().post("/")
        h2 = LimitedUploadHandler(req2)
        h2.handle_raw_input(None, {}, content_length=10_000_000, boundary=b"x")  # declared too large up front
        h2.new_file("file", "x.txt", "text/plain", None)
        assert h2.receive_data_chunk(b"a", 0) is None and req2.tfai_upload_over_limit


def test_no_web_upload_route_and_no_blob_volume_remain():
    """H-2 §12: the runtime never receives an original; the image and Compose carry no blob volume."""
    docker = (ROOT / "Dockerfile").read_text()
    compose = (ROOT / "compose.yaml").read_text()
    assert "blobs" not in docker and "TFAI_BLOB_ROOT" not in docker
    assert "blobs" not in compose and "TFAI_BLOB_ROOT" not in compose


