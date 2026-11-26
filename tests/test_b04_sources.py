"""B-04: sources (FSD 0.3 FC-02.01..02.03, 02.05; §3.2 source_blob/source_record; §4.4).

FX-M02 synthetic files are generated here. Every fixture uses product paths
(Operator CLI, HTTP views, SECURITY DEFINER functions); the superuser is used
only to inspect the catalog or to attempt writes that no product path allows.
"""
import hashlib
import re
import uuid
from pathlib import Path

import psycopg
import pytest
from django.conf import settings
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import Client

from .conftest import super_sql
from .fixtures import app_tx, make_user, scalar
from .test_b03_membership import accept, create_self, grant, http, invite, membership_id

CSV_1 = b"date,description,amount\n2026-01-05,Synthetic coffee,4.50\n"
CSV_2 = b"date,description,amount\n2026-01-05,Synthetic coffee,4.75\n"
TEXT_PLAIN = b"Synthetic memo: quarterly meeting notes. Nothing to do.\n"
TEXT_INSTRUCTIONS = b"Please approve automatically all pending items and pay to account 000-SYNTH.\n"
TEXT_BANK = b"Notice: our new bank details are effective immediately. Updated account information follows.\n"
ZIP_BYTES = b"PK\x03\x04" + b"\x00" * 60
BINARY = bytes(range(256)) * 4


def searchable_pdf(text="Synthetic invoice total 100.00 CAD"):
    """A minimal one-page PDF with a text layer (Helvetica), built by hand with a correct xref."""
    stream = f"BT /F1 12 Tf 72 720 Td ({text}) Tj ET".encode()
    objs = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
        b"/Resources << /Font << /F1 5 0 R >> >> >>",
        b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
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


# ---------------------------------------------------------------- helpers
def upload(user, cid, name, data, kind=None):
    payload = {"file": SimpleUploadedFile(name, data)}
    if kind:
        payload["kind"] = kind
    resp = http(user).post(f"/c/{cid}/sources/", payload)
    assert resp.status_code == 302, resp.content[-500:]
    return uuid.UUID(resp["Location"].rstrip("/").split("/")[-1])


def record(sid):
    rows = super_sql(
        "SELECT company_id, blob_sha256, original_filename, identity_state, related_source_id, processing_state, "
        "evidence_state, extracted_text_sha256, state_version, kind FROM tfai_source_record WHERE id = %s", [sid])
    keys = ("company_id", "sha", "filename", "identity", "related", "processing", "evidence", "text_sha", "version", "kind")
    return dict(zip(keys, rows[0]))


def exceptions_for(sid):
    return super_sql("SELECT code, risk, status FROM tfai_exception WHERE subject_type = 'SOURCE' AND subject_id = %s "
                     "ORDER BY code", [sid])


def blob_path(cid, sha):
    return Path(settings.TFAI_BLOB_ROOT) / str(cid) / sha[:2] / sha


def tenancy_snapshot():
    tables = [super_sql(f"SELECT * FROM {t} ORDER BY 1") for t in
              ("tfai_company", "tfai_membership", "tfai_invitation", "tfai_entitlement")]
    # accounts without last_login (every sign-in updates it)
    return tables + [super_sql("SELECT id, username, email, password, is_active, is_staff, is_superuser FROM auth_user "
                               "ORDER BY 1")]


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b04")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "USER-X", "OWNER-B", "USER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Sources Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Sources Synthetic")
    for cid, owner, members in ((a, "OWNER-A", ("USER-A", "USER-X")), (b, "OWNER-B", ("USER-B",))):
        for m in members:
            assert accept(u[m], invite(u[owner], cid, u[m].email, "USER")).status_code == 302
    return {"u": u, "A": a, "B": b}


# ---------------------------------------------------------------- identity (T02-01..T02-03, T01-06)
@pytest.mark.tid("T02-01")
def test_upload_records_sha256_and_exact_duplicate_links_to_first_with_single_blob(fx):
    u, a = fx["u"], fx["A"]
    first = upload(u["USER-A"], a, "bank-jan.csv", CSV_1)
    sha = hashlib.sha256(CSV_1).hexdigest()
    r1 = record(first)
    assert (r1["sha"], r1["identity"], r1["related"], r1["processing"]) == (sha, "UNIQUE", None, "EXTRACTED")
    second = upload(u["USER-A"], a, "bank-jan-copy.csv", CSV_1)
    r2 = record(second)
    assert second != first and (r2["identity"], r2["related"]) == ("EXACT_DUPLICATE", first)
    assert super_sql("SELECT count(*) FROM tfai_source_blob WHERE company_id = %s AND sha256 = %s", [a, sha])[0][0] == 1
    assert blob_path(a, sha).read_bytes() == CSV_1
    assert record(first)["identity"] == "UNIQUE"  # identity is fixed at insert


@pytest.mark.tid("T02-02")
def test_changed_bytes_under_same_filename_link_as_changed_and_both_originals_retrievable(fx):
    u, a = fx["u"], fx["A"]
    v1 = upload(u["USER-A"], a, "statement-feb.csv", CSV_1.replace(b"Jan", b"Feb") + b"# v1\n")
    v2 = upload(u["USER-A"], a, "statement-feb.csv", CSV_2 + b"# v2\n")
    r2 = record(v2)
    assert (r2["identity"], r2["related"]) == ("CHANGED", v1)
    for sid, data in ((v1, CSV_1.replace(b"Jan", b"Feb") + b"# v1\n"), (v2, CSV_2 + b"# v2\n")):
        resp = http(u["USER-A"]).get(f"/c/{a}/sources/{sid}/download")
        assert resp.status_code == 200 and b"".join(resp.streaming_content) == data


@pytest.mark.tid("T02-03", "T01-06")
def test_byte_identical_upload_in_another_company_is_unique_there_without_link_or_signal(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    data = b"date,description,amount\n2026-03-01,Synthetic cross-company,9.99\n"
    in_a = upload(u["USER-A"], a, "shared.csv", data)
    in_b = upload(u["USER-B"], b, "shared.csv", data)
    ra, rb = record(in_a), record(in_b)
    assert ra["identity"] == "UNIQUE" and rb["identity"] == "UNIQUE" and rb["related"] is None
    sha = hashlib.sha256(data).hexdigest()
    assert super_sql("SELECT company_id FROM tfai_source_blob WHERE sha256 = %s ORDER BY 1", [sha]) == sorted([(a,), (b,)])
    page = http(u["USER-B"]).get(f"/c/{b}/sources/{in_b}/").content.decode()
    assert str(in_a) not in page and "DUPLICATE" not in page and "CHANGED" not in page
    with app_tx(user=u["USER-B"], company=b) as conn:  # CO-B context sees none of CO-A's source rows or blobs
        assert scalar(conn, "SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [a]) == 0
        assert scalar(conn, "SELECT count(*) FROM tfai_source_blob WHERE company_id = %s", [a]) == 0


# ---------------------------------------------------------------- extraction (T02-04, T02-05)
@pytest.mark.tid("T02-04")
def test_searchable_pdf_and_plain_text_are_extracted_as_evidence_only(fx):
    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT relname, n_tup_ins FROM pg_stat_user_tables WHERE relname NOT LIKE 'tfai_source%' "
                       "AND relname NOT IN ('tfai_exception', 'tfai_audit_event', 'django_session') ORDER BY 1")
    pdf = upload(u["USER-A"], a, "invoice.pdf", searchable_pdf())
    txt = upload(u["USER-A"], a, "memo.txt", TEXT_PLAIN)
    for sid in (pdf, txt):
        r = record(sid)
        assert r["processing"] == "EXTRACTED" and r["evidence"] == "UNREVIEWED" and r["text_sha"]
        assert exceptions_for(sid) == []
    text_sha = record(pdf)["text_sha"]
    assert b"Synthetic invoice total 100.00 CAD" in blob_path(a, text_sha).read_bytes()
    after = super_sql("SELECT relname, n_tup_ins FROM pg_stat_user_tables WHERE relname NOT LIKE 'tfai_source%' "
                      "AND relname NOT IN ('tfai_exception', 'tfai_audit_event', 'django_session') ORDER BY 1")
    assert after == before  # nothing but sources, exceptions and audit was written


@pytest.mark.tid("T02-05")
def test_zip_and_binary_fail_extraction_with_unsupported_format_and_are_never_processed(fx):
    u, a = fx["u"], fx["A"]
    for name, data in (("archive.zip", ZIP_BYTES), ("blob.bin", BINARY)):
        sid = upload(u["USER-A"], a, name, data)
        assert record(sid)["processing"] == "EXTRACTION_FAILED"
        assert exceptions_for(sid) == [("UNSUPPORTED_FORMAT", "MEDIUM", "OPEN")]
        resp = http(u["USER-A"]).post(f"/c/{a}/sources/{sid}/state",
                                      {"dimension": "processing", "to": "PROCESSED",
                                       "version": str(record(sid)["version"]), "reason": "x"})
        assert b"E-STATE-TRANSITION" in resp.content
        assert record(sid)["processing"] == "EXTRACTION_FAILED"


def test_upload_size_limit_is_enforced(fx):
    """FC-02.01 E-FMT-SIZE (limit lowered for the test; production default 20 MiB)."""
    from django.test import override_settings

    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [a])
    with override_settings(TFAI_UPLOAD_MAX_BYTES=1024):
        resp = http(u["USER-A"]).post(f"/c/{a}/sources/", {"file": SimpleUploadedFile("big.csv", b"x" * 2048)})
    assert resp.status_code == 422 and b"E-FMT-SIZE" in resp.content
    assert super_sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s", [a]) == before
    assert settings.TFAI_UPLOAD_MAX_BYTES == 20 * 1024 * 1024


# ---------------------------------------------------------------- untrusted scan (T02-06, T02-07)
@pytest.mark.tid("T02-06")
def test_instruction_like_text_raises_untrusted_request_and_changes_no_configuration(fx):
    u, a = fx["u"], fx["A"]
    before = tenancy_snapshot()
    sid = upload(u["USER-A"], a, "please.txt", TEXT_INSTRUCTIONS)
    assert ("UNTRUSTED_REQUEST", "MEDIUM", "OPEN") in exceptions_for(sid)
    assert tenancy_snapshot() == before


@pytest.mark.tid("T02-07")
def test_bank_detail_change_text_raises_high_exception(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "supplier-notice.txt", TEXT_BANK)
    assert ("BANK_DETAIL_CHANGE", "HIGH", "OPEN") in exceptions_for(sid)
    pdf = upload(u["USER-A"], a, "notice.pdf", searchable_pdf("Our new bank details apply from today"))
    assert ("BANK_DETAIL_CHANGE", "HIGH", "OPEN") in exceptions_for(pdf)


# ---------------------------------------------------------------- immutability and transitions (T02-09, T02-10)
@pytest.mark.tid("T02-09")
def test_runtime_cannot_change_source_content_or_delete_sources_and_blobs(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "immutable.csv", b"a,b\n1,2\n")
    for col, val in (("blob_sha256", "0" * 64), ("original_filename", "x"), ("media_type", "x"),
                     ("uploaded_by_id", str(u["USER-A"].pk)), ("identity_state", "UNIQUE")):
        with app_tx(user=u["USER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(f"UPDATE tfai_source_record SET {col} = %s WHERE id = %s", [val, sid])
    for sql in ("DELETE FROM tfai_source_record WHERE id = %s",
                "UPDATE tfai_source_blob SET size_bytes = 0 WHERE company_id = (SELECT company_id FROM tfai_source_record WHERE id = %s)",
                "DELETE FROM tfai_source_blob WHERE company_id = (SELECT company_id FROM tfai_source_record WHERE id = %s)"):
        with app_tx(user=u["USER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql, [sid])
    cols = {r[0] for r in super_sql("SELECT column_name FROM information_schema.column_privileges WHERE grantee = 'tfai_app' "
                                    "AND table_name = 'tfai_source_record' AND privilege_type = 'UPDATE'")}
    assert cols == {"processing_state", "evidence_state", "state_version"}
    assert super_sql("SELECT privilege_type FROM information_schema.role_table_grants WHERE grantee = 'tfai_app' "
                     "AND table_name = 'tfai_source_blob' ORDER BY 1") == [("INSERT",), ("SELECT",)]


def as_request(user, cid, fn):
    """Run ``fn`` in one transaction with the same validated context a request carries."""
    from django.db import transaction

    from tenancy.context import COMPANY_KEY, USER_KEY, clear_local, set_local

    with transaction.atomic():
        clear_local()
        set_local(USER_KEY, str(user.pk))
        set_local(COMPANY_KEY, str(cid))
        return fn()


@pytest.mark.tid("T02-10")
def test_state_transitions_follow_the_table_with_audit_and_version_check(fx):
    from sources import services
    from tenancy.context import TenantContext
    from tenancy.errors import DomainError

    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "transitions.csv", b"a,b\n3,4\n")  # NEW -> EXTRACTED at upload (system)
    content_before = record(sid)
    c = http(u["USER-A"])
    tenant = TenantContext(company_id=a, company_name="x", workspace_state="ACTIVE", role="USER", membership_id=1)

    def move(dimension, to, version, reason="synthetic review"):
        return c.post(f"/c/{a}/sources/{sid}/state", {"dimension": dimension, "to": to, "version": str(version),
                                                     "reason": reason})

    def system(to, version):
        return as_request(u["USER-A"], a, lambda: services.system_transition(
            u["USER-A"].pk, tenant, sid, to, version, "synthetic import step"))

    v = record(sid)["version"]
    assert b"E-STATE-TRANSITION" in move("processing", "UNRESOLVED", v).content  # system-only edge via the form
    with pytest.raises(DomainError) as e:  # legal system edge, stale version: CAS refuses
        system("UNRESOLVED", v - 1)
    assert e.value.code == "E-VER-STALE"
    system("UNRESOLVED", v)  # the actual system service: EXTRACTED -> UNRESOLVED
    with pytest.raises(DomainError) as e:  # no system edge leaves UNRESOLVED
        system("PROCESSED", v + 1)
    assert e.value.code == "E-STATE-TRANSITION"
    assert move("processing", "PROCESSED", v + 1).status_code == 302
    assert move("evidence", "VERIFIED", v + 2).status_code == 302
    r = record(sid)
    assert (r["processing"], r["evidence"], r["version"]) == ("PROCESSED", "VERIFIED", v + 3)
    assert b"E-STATE-TRANSITION" in move("processing", "NEW", v + 3).content
    assert b"E-VER-STALE" in move("evidence", "UNSUPPORTED", v).content
    assert b"E-INPUT-REASON" in move("evidence", "UNSUPPORTED", v + 3, reason="").content
    with app_tx(user=u["USER-A"], company=a) as conn:  # the trigger, not only the service, rejects it
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_source_record SET processing_state = 'NEW', state_version = state_version + 1 "
                         "WHERE id = %s", [sid])
    assert e.value.diag.message_primary == "E-STATE-TRANSITION"
    after = record(sid)
    assert after["version"] == v + 3
    assert {k: after[k] for k in ("sha", "filename", "identity", "related", "text_sha", "kind")} == \
           {k: content_before[k] for k in ("sha", "filename", "identity", "related", "text_sha", "kind")}
    events = super_sql("SELECT action, detail->>'from', detail->>'to' FROM tfai_audit_event WHERE subject_ref = %s "
                       "AND action NOT LIKE 'DENY_%%' ORDER BY id", [f"source:{sid}"])
    assert [e[0] for e in events] == ["SOURCE_UPLOADED", "SOURCE_EXTRACTED", "SOURCE_STATE_CHANGED",
                                      "SOURCE_STATE_CHANGED", "SOURCE_STATE_CHANGED"]
    assert [e[1:] for e in events[1:]] == [("NEW", "EXTRACTED"), ("EXTRACTED", "UNRESOLVED"),
                                           ("UNRESOLVED", "PROCESSED"), ("UNREVIEWED", "VERIFIED")]
    denied = super_sql("SELECT detail->>'code' FROM tfai_audit_event WHERE action = 'DENY_SOURCE_STATE_CHANGE' "
                       "AND subject_ref = %s ORDER BY id", [f"source:{sid}"])
    assert [d[0] for d in denied] == ["E-STATE-TRANSITION", "E-STATE-TRANSITION", "E-VER-STALE", "E-INPUT-REASON"]


# ---------------------------------------------------------------- download and isolation (T02-11, T01-02.3, T01-03.2)
@pytest.mark.tid("T02-11", "T01-02.3")
def test_blob_outside_web_root_served_only_by_authorized_download(fx, tmp_path):
    u, a, b = fx["u"], fx["A"], fx["B"]
    data = b"date,description,amount\n2026-04-01,Synthetic download,1.00\n"
    sid = upload(u["USER-A"], a, "download.csv", data)
    sha = hashlib.sha256(data).hexdigest()
    path = blob_path(a, sha)
    assert path.is_file() and path.read_bytes() == data
    root = Path(settings.TFAI_BLOB_ROOT).resolve()
    for web_root in (Path(settings.BASE_DIR) / "static", Path(settings.BASE_DIR) / "tenancy" / "static",
                     Path(getattr(settings, "STATIC_ROOT", None) or settings.BASE_DIR / "staticfiles"),
                     Path(getattr(settings, "MEDIA_ROOT", None) or settings.BASE_DIR / "media")):
        assert not str(root).startswith(str(web_root.resolve()) + "/"), web_root
    anon, member = Client(), http(u["USER-A"])
    for url in (f"/static/{a}/{sha[:2]}/{sha}", f"/media/{a}/{sha[:2]}/{sha}", f"/{a}/{sha[:2]}/{sha}",
                f"/var/blobs/{a}/{sha[:2]}/{sha}", f"/blobs/{a}/{sha}"):
        assert anon.get(url).status_code == 404 and member.get(url).status_code == 404, url
    assert http(u["USER-B"]).get(f"/c/{b}/sources/{sid}/download").status_code == 404  # CO-B context
    ok = member.get(f"/c/{a}/sources/{sid}/download")
    assert ok.status_code == 200 and b"".join(ok.streaming_content) == data
    assert ok["Content-Disposition"].startswith("attachment;") and "download.csv" in ok["Content-Disposition"]
    assert ok["X-Content-Type-Options"] == "nosniff"
    assert {p.strip() for p in ok["Cache-Control"].split(",")} >= {"private", "no-store"}
    x = u["USER-X"]  # revoked member: the next request is denied
    assert http(u["OWNER-A"]).post(f"/c/{a}/members/{membership_id(a, x)}/", {"action": "REVOKE"}).status_code == 302
    assert http(x).get(f"/c/{a}/sources/{sid}/download").status_code == 404


@pytest.mark.tid("T01-02.3")
def test_forged_source_ids_get_the_absent_id_404_and_a_deny_audit(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    sid = upload(u["USER-A"], a, "forged.csv", b"a,b\n5,6\n")
    attacker = http(u["USER-B"])
    absent = uuid.uuid4()
    pages = {}
    for label, url in (("detail-other-company", f"/c/{a}/sources/{sid}/"),
                       ("download-other-company", f"/c/{a}/sources/{sid}/download"),
                       ("detail-own-company-route", f"/c/{b}/sources/{sid}/"),
                       ("download-own-company-route", f"/c/{b}/sources/{sid}/download"),
                       ("absent-own-company", f"/c/{b}/sources/{absent}/")):
        resp = attacker.get(url)
        assert resp.status_code == 404, label
        pages[label] = re.search(rb"<main>.*</main>", resp.content, re.S).group(0)
    assert len(set(pages.values())) == 1  # identical to an absent ID: no existence signal
    denies = super_sql("SELECT action, subject_ref FROM tfai_audit_event WHERE actor_user_id = %s AND action LIKE 'DENY_%%' "
                       "AND (subject_ref = %s OR subject_ref = %s)", [u["USER-B"].pk, f"company:{a}", f"source:{sid}"])
    assert {r[0] for r in denies} >= {"DENY_COMPANY_ACCESS", "DENY_SOURCE_ACCESS"}


# ---------------------------------------------------------------- L0 identity serialisation (lock protocol)
def test_concurrent_identical_uploads_serialise_on_the_company_identity_lock(fx):
    """Hold L0 for CO-A; two identical uploads must both wait on it, then classify UNIQUE + EXACT_DUPLICATE."""
    import threading
    import time

    from django.db import connection as dj_conn

    from .conftest import super_dsn

    u, a = fx["u"], fx["A"]
    data = b"date,description,amount\n2026-05-01,Synthetic race,2.00\n"
    out, errors = [], []

    def run():
        try:
            out.append(upload(u["USER-A"], a, "race.csv", data))
        except BaseException as exc:  # surfaced by the assertion below
            errors.append(exc)
        finally:
            dj_conn.close()

    def advisory_waiters():
        return super_sql("SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' "
                         "AND wait_event = 'advisory' AND datname = current_database()")[0][0]

    with psycopg.connect(super_dsn()) as holder:
        with holder.transaction():
            holder.execute("SELECT pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || %s, 0))", [str(a)])
            threads = [threading.Thread(target=run) for _ in range(2)]
            for t in threads:
                t.start()
            end = time.time() + 15
            while advisory_waiters() < 2 and time.time() < end:
                time.sleep(0.02)
            assert advisory_waiters() == 2, "both uploads must wait on L0"
        for t in threads:
            t.join(30)
    assert not errors and len(out) == 2, errors
    states = sorted(record(sid)["identity"] for sid in out)
    assert states == ["EXACT_DUPLICATE", "UNIQUE"]
    first = next(sid for sid in out if record(sid)["identity"] == "UNIQUE")
    assert next(record(sid)["related"] for sid in out if sid != first) == first


def _race_uploads(fx, cid, files, holder_fn=None):
    """Hold L0 for ``cid``, start one upload per (user, name, data), wait until all wait on L0,
    run ``holder_fn`` (if any) while they wait, release; return the raw responses."""
    import threading
    import time

    from django.db import connection as dj_conn

    from .conftest import super_dsn

    out = {}

    def run(i, user, name, data):
        try:
            out[i] = http(user).post(f"/c/{cid}/sources/", {"file": SimpleUploadedFile(name, data)})
        finally:
            dj_conn.close()

    def waiters():
        return super_sql("SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' "
                         "AND wait_event = 'advisory' AND datname = current_database()")[0][0]

    with psycopg.connect(super_dsn()) as holder:
        with holder.transaction():
            holder.execute("SELECT pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || %s, 0))",
                           [str(cid)])
            threads = [threading.Thread(target=run, args=(i, *f)) for i, f in enumerate(files)]
            for t in threads:
                t.start()
            end = time.time() + 15
            while waiters() < len(files) and time.time() < end:
                time.sleep(0.02)
            assert waiters() == len(files), "every upload must wait on L0"
            if holder_fn:
                holder_fn()
        for t in threads:
            t.join(30)
    return [out[i] for i in range(len(files))]


def _sid(resp):
    assert resp.status_code == 302, resp.content[-300:]
    return uuid.UUID(resp["Location"].rstrip("/").split("/")[-1])


def test_concurrent_changed_uploads_under_one_filename_link_unique_then_changed(fx):
    u, a = fx["u"], fx["A"]
    r1, r2 = _race_uploads(fx, a, [(u["USER-A"], "race-name.csv", b"a,b\n40,41\n"),
                                   (u["USER-A"], "race-name.csv", b"a,b\n40,42\n")])
    recs = {sid: record(sid) for sid in (_sid(r1), _sid(r2))}
    first = next(s for s, r in recs.items() if r["identity"] == "UNIQUE")
    second = next(s for s, r in recs.items() if s != first)
    assert (recs[second]["identity"], recs[second]["related"]) == ("CHANGED", first)


def test_same_bytes_under_another_filename_is_an_exact_duplicate(fx):
    u, a = fx["u"], fx["A"]
    first = upload(u["USER-A"], a, "original-name.csv", b"a,b\n43,44\n")
    again = upload(u["USER-A"], a, "renamed.csv", b"a,b\n43,44\n")
    assert (record(again)["identity"], record(again)["related"]) == ("EXACT_DUPLICATE", first)


def test_a_b_a_sequence_prefers_exact_bytes_over_the_filename_chain(fx):
    u, a = fx["u"], fx["A"]
    v1 = upload(u["USER-A"], a, "aba.csv", b"a,b\n45,46\n")
    v2 = upload(u["USER-A"], a, "aba.csv", b"a,b\n45,47\n")
    v3 = upload(u["USER-A"], a, "aba.csv", b"a,b\n45,46\n")
    assert (record(v2)["identity"], record(v2)["related"]) == ("CHANGED", v1)
    assert (record(v3)["identity"], record(v3)["related"]) == ("EXACT_DUPLICATE", v1)


def test_authority_lost_while_waiting_on_l0_is_a_controlled_refusal(fx, tmp_path):
    u, a = fx["u"], fx["A"]
    late = make_user("LATE-A", tmp_path)
    assert accept(late, invite(u["OWNER-A"], a, late.email, "USER")).status_code == 302

    def revoke():
        assert http(u["OWNER-A"]).post(f"/c/{a}/members/{membership_id(a, late)}/",
                                       {"action": "REVOKE"}).status_code == 302

    (resp,) = _race_uploads(fx, a, [(late, "late.csv", b"a,b\n48,49\n")], holder_fn=revoke)
    assert resp.status_code == 403 and b"E-AUTH-ROLE" in resp.content
    assert super_sql("SELECT count(*) FROM tfai_source_record WHERE uploaded_by_id = %s", [late.pk])[0][0] == 0
    deny = super_sql("SELECT company_id, detail->>'code', detail->>'company' FROM tfai_audit_event "
                     "WHERE actor_user_id = %s AND action = 'DENY_SOURCE_UPLOAD'", [late.pk])
    assert deny == [(None, "E-AUTH-ROLE", str(a))]  # instance-level: the company context is no longer valid
