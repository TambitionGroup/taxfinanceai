"""REV-CHATGPT-009 S02R-03 (bounded, fail-closed extraction; upload cap at ingress),
S02R-04 (blob store containment and durability) and S02R-05 (DENY audit) for sources.

All files are synthetic and generated here."""
import io
import os
import subprocess
import sys
import zlib
from pathlib import Path

import pypdf
import pytest
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings

from .conftest import super_sql
from .fixtures import make_user
from .test_b03_membership import accept, create_self, error_code, grant, http, invite
from .test_b04_sources import TEXT_BANK, blob_path, exceptions_for, record, searchable_pdf, upload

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
    assert blob_path(a, r["sha"]).read_bytes() == data  # original retained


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


def test_oversized_upload_is_refused_at_ingress_with_deny_audit(fx):
    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [a])[0][0]
    with override_settings(TFAI_UPLOAD_MAX_BYTES=1000):
        resp = http(u["USER-A"]).post(f"/c/{a}/sources/", {"file": SimpleUploadedFile("big.txt", b"x" * 5000)})
    assert resp.status_code == 422 and error_code(resp) == "E-FMT-SIZE"
    assert super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [a])[0][0] == before
    codes = super_sql("SELECT detail->>'code' FROM tfai_audit_event WHERE actor_user_id = %s "
                      "AND action = 'DENY_SOURCE_UPLOAD' AND subject_ref = %s", [u["USER-A"].pk, f"company:{a}"])
    assert codes == [("E-FMT-SIZE",)]


# ---------------------------------------------------------------- S02R-04 blob store containment and integrity
def deny_codes(user, action, subject_ref):
    return [r[0] for r in super_sql("SELECT detail->>'code' FROM tfai_audit_event WHERE actor_user_id = %s "
                                    "AND action = %s AND subject_ref = %s ORDER BY id", [user.pk, action, subject_ref])]


def test_missing_blob_file_is_a_controlled_integrity_refusal(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "will-vanish.csv", b"a,b\n21,22\n")
    path = blob_path(a, record(sid)["sha"])
    path.unlink()
    resp = http(u["USER-A"]).get(f"/c/{a}/sources/{sid}/download")
    assert resp.status_code == 500 and error_code(resp) == "E-BLOB-INTEGRITY"
    assert deny_codes(u["USER-A"], "DENY_SOURCE_DOWNLOAD", f"source:{sid}") == ["E-BLOB-INTEGRITY"]


def test_symlinked_blob_file_is_never_followed(fx, tmp_path):
    u, a = fx["u"], fx["A"]
    data = b"a,b\n23,24\n"
    sid = upload(u["USER-A"], a, "symlinked.csv", data)
    path = blob_path(a, record(sid)["sha"])
    outside = tmp_path / "outside-copy"
    outside.write_bytes(data)  # identical bytes: the link itself is the refusal reason
    path.unlink()
    path.symlink_to(outside)
    resp = http(u["USER-A"]).get(f"/c/{a}/sources/{sid}/download")
    assert resp.status_code == 500 and error_code(resp) == "E-BLOB-INTEGRITY"


def test_company_directory_symlink_outside_the_blob_root_is_refused(fx, tmp_path):
    u, b = fx["u"], fx["B"]
    from django.conf import settings

    company_dir = Path(settings.TFAI_BLOB_ROOT) / str(b)
    assert not company_dir.exists()
    company_dir.symlink_to(tmp_path)
    try:
        before = super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [b])[0][0]
        resp = http(u["OWNER-B"]).post(f"/c/{b}/sources/", {"file": SimpleUploadedFile("escape.csv", b"a,b\n1,1\n")})
        assert resp.status_code == 500 and error_code(resp) == "E-BLOB-INTEGRITY"
        assert super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [b])[0][0] == before
        assert not any(tmp_path.rglob("*"))  # nothing written through the link
    finally:
        company_dir.unlink()


def test_reuse_checks_the_registered_size_and_storage_key(fx):
    u, a = fx["u"], fx["A"]
    import hashlib

    data = b"a,b\n25,26\n"
    sha = hashlib.sha256(data).hexdigest()
    super_sql("INSERT INTO tfai_source_blob (company_id, sha256, size_bytes, storage_key, created_at) "
              "VALUES (%s, %s, %s, %s, now())", [a, sha, len(data) + 1, f"{a}/{sha[:2]}/{sha}"])
    resp = http(u["USER-A"]).post(f"/c/{a}/sources/", {"file": SimpleUploadedFile("meta.csv", data)})
    assert resp.status_code == 500 and error_code(resp) == "E-BLOB-INTEGRITY"
    assert super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s AND blob_sha256 = %s",
                     [a, sha])[0][0] == 0


def test_tampered_existing_file_is_not_reused(fx):
    u, a = fx["u"], fx["A"]
    data = b"a,b\n27,28\n"
    sid = upload(u["USER-A"], a, "tamper.csv", data)
    path = blob_path(a, record(sid)["sha"])
    os.chmod(path, 0o640)
    path.write_bytes(b"tampered")
    resp = http(u["USER-A"]).post(f"/c/{a}/sources/", {"file": SimpleUploadedFile("tamper-again.csv", data)})
    assert resp.status_code == 500 and error_code(resp) == "E-BLOB-INTEGRITY"


def test_blob_publication_fsyncs_file_and_directory(fx, monkeypatch):
    u, a = fx["u"], fx["A"]
    import stat

    from sources import services

    synced = []
    real = os.fsync

    def spy(fd):
        synced.append(stat.S_ISDIR(os.fstat(fd).st_mode))
        return real(fd)

    monkeypatch.setattr(services.os, "fsync", spy)
    upload(u["USER-A"], a, "fsync.csv", b"a,b\n29,30\n")
    assert False in synced and True in synced  # the file, then its directory after the rename


# ---------------------------------------------------------------- S02R-04 startup guard
def test_blob_root_guard_requires_disjoint_existing_writable_root(tmp_path):
    from django.conf import settings

    from tenancy.runtime_guard import blob_root_errors

    static = Path(settings.BASE_DIR) / "tenancy" / "static"
    link = tmp_path / "link-into-static"
    link.symlink_to(static, target_is_directory=True)
    cases = {"inside web root": static / "blobs", "contains web root": Path(settings.BASE_DIR),
             "symlink into web root": link, "missing": tmp_path / "absent"}
    ids = {}
    for label, root in cases.items():
        with override_settings(TFAI_BLOB_ROOT=root):
            ids[label] = [e.id for e in blob_root_errors()]
    assert ids == {"inside web root": ["tfai.E005"], "contains web root": ["tfai.E005"],
                   "symlink into web root": ["tfai.E005"], "missing": ["tfai.E006"]}
    with override_settings(TFAI_BLOB_ROOT=tmp_path):
        assert blob_root_errors() == []


def test_wsgi_load_refused_when_blob_root_overlaps_a_web_root():
    from .test_c03_runtime_config import load_wsgi, runtime_env

    env = runtime_env()
    env["TFAI_BLOB_ROOT"] = str(ROOT)  # contains every app's static directory
    res = load_wsgi(env)
    assert res.returncode != 0 and "WSGI_LOADED" not in res.stdout and "tfai.E005" in res.stderr


def test_image_and_compose_provision_a_persistent_writable_blob_volume():
    import json

    from .test_c03_runtime_config import DOCKER, _docker_ok, canary_files

    docker = (ROOT / "Dockerfile").read_text()
    assert "mkdir -p /app/var/blobs" in docker and "chown -R tfai:tfai /app/var" in docker
    assert docker.index("chown -R tfai:tfai /app/var") < docker.index("USER tfai")
    if not _docker_ok():
        pytest.skip("docker daemon unavailable")
    with canary_files():
        res = subprocess.run([DOCKER, "compose", "--profile", "operator", "config", "--format", "json"], cwd=ROOT,
                             capture_output=True, text=True, timeout=60)
    assert res.returncode == 0, res.stderr[-1500:]
    cfg = json.loads(res.stdout)
    for name in ("app", "operator"):
        svc = cfg["services"][name]
        mounts = [(v["type"], v["source"], v["target"]) for v in svc.get("volumes", [])]
        assert ("volume", "tfai_blobs", "/app/var/blobs") in mounts, (name, mounts)
        assert svc["environment"]["TFAI_BLOB_ROOT"] == "/app/var/blobs"
    assert "tfai_blobs" in cfg["volumes"]
