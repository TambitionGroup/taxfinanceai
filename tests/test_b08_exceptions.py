"""B-08: exceptions register, resolution and history (FSD 0.3 FC-09.01..09.04; §4.8).

Exceptions are raised by product paths (B-04 source upload). Resolution is exercised over HTTP
and, for the database guards, as the runtime role with the same context a request would carry.
"""
import re
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .test_b03_membership import accept, create_self, error_code, grant, http, invite
from . import h2
from .test_b04_sources import TEXT_BANK, TEXT_INSTRUCTIONS, upload


def exc_rows(subject_id):
    return super_sql("SELECT id, code, risk, status, resolved_by_id, resolved_at, resolution_reason, resolution_evidence "
                     "FROM tfai_exception WHERE subject_id = %s ORDER BY code", [subject_id])


def exc_id(subject_id, code):
    return next(r[0] for r in exc_rows(subject_id) if r[1] == code)


def resolve(user, cid, eid, reason="synthetic review complete", evidence=None):
    data = {"reason": reason}
    if evidence is not None:
        data["evidence"] = evidence
    return http(user).post(f"/c/{cid}/exceptions/{eid}/resolve", data)


def actions(subject_ref):
    return [r[0] for r in super_sql("SELECT action FROM tfai_audit_event WHERE subject_ref = %s ORDER BY id",
                                    [subject_ref])]


def snapshot_except_exceptions():
    """Every product table except the exception register and the audit log (resolution writes those)."""
    tables = [r[0] for r in super_sql(
        "SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
        "WHERE n.nspname = 'public' AND c.relkind = 'r' AND (c.relname LIKE 'tfai\\_%%' OR c.relname = 'auth_user') "
        "AND c.relname NOT IN ('tfai_exception', 'tfai_audit_event') ORDER BY 1")]
    snap = {}
    for t in tables:
        cols = "id, username, email, password, is_active" if t == "auth_user" else "*"
        snap[t] = super_sql(f"SELECT {cols} FROM {t} ORDER BY 1")
    return snap


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b08")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Exceptions Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Exceptions Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    return {"u": u, "A": a, "B": b}


# ---------------------------------------------------------------- FC-09.02 resolution rules
def test_member_resolves_medium_exception_with_reason_and_audit(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "medium.txt", TEXT_INSTRUCTIONS)
    eid = exc_id(sid, "UNTRUSTED_REQUEST")
    assert resolve(u["USER-A"], a, eid).status_code == 302
    (_, code, risk, status, by, at, reason, _), = [r for r in exc_rows(sid) if r[0] == eid]
    assert (code, risk, status, by, reason) == ("UNTRUSTED_REQUEST", "MEDIUM", "RESOLVED", u["USER-A"].pk,
                                                "synthetic review complete")
    assert at is not None
    assert actions(f"exception:{eid}") == ["EXCEPTION_RAISED", "EXCEPTION_RESOLVED"]


def test_high_exception_resolution_is_owner_only_and_needs_evidence(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "bank-notice.txt", TEXT_BANK)
    eid = exc_id(sid, "BANK_DETAIL_CHANGE")
    resp = resolve(u["USER-A"], a, eid, evidence="called supplier on file number")
    assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ROLE"
    with app_tx(user=u["USER-A"], company=a) as conn:  # the policy (role from membership), not only the service
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("UPDATE tfai_exception SET status = 'RESOLVED', resolved_by_id = %s, resolution_reason = 'x', "
                         "resolution_evidence = 'y' WHERE id = %s", [u["USER-A"].pk, eid])
    resp = resolve(u["OWNER-A"], a, eid)
    assert resp.status_code == 422 and error_code(resp) == "E-INPUT-EVIDENCE"
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # trigger requires evidence for HIGH even for the Owner
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_exception SET status = 'RESOLVED', resolved_by_id = %s, resolution_reason = 'x' "
                         "WHERE id = %s", [u["OWNER-A"].pk, eid])
    assert e.value.diag.message_primary == "E-INPUT-EVIDENCE"
    assert exc_rows(sid)[0][3] == "OPEN"
    assert resolve(u["OWNER-A"], a, eid, evidence="called supplier on file number").status_code == 302
    row = [r for r in exc_rows(sid) if r[0] == eid][0]
    assert (row[3], row[4], row[7]) == ("RESOLVED", u["OWNER-A"].pk, "called supplier on file number")


def textless_pdf(fx, name):
    """H-2: UNSUPPORTED_FORMAT comes from a verified PDF whose local text extraction failed."""
    data = f"%PDF-1.4 synthetic textless {uuid.uuid4().hex}".encode()
    return h2.verify(fx["u"]["USER-A"], fx["A"], data, name, media="application/pdf",
                     extraction_failed_reason="no text layer")["source_id"]


def test_resolution_needs_a_reason_and_is_final(fx):
    u, a = fx["u"], fx["A"]
    sid = textless_pdf(fx, "final.pdf")
    eid = exc_id(sid, "UNSUPPORTED_FORMAT")
    resp = resolve(u["USER-A"], a, eid, reason="   ")
    assert resp.status_code == 422 and error_code(resp) == "E-INPUT-REASON"
    assert resolve(u["USER-A"], a, eid).status_code == 302
    resp = resolve(u["OWNER-A"], a, eid, reason="again")
    assert resp.status_code == 422 and error_code(resp) == "E-STATE-TRANSITION"
    for sql in ("UPDATE tfai_exception SET status = 'OPEN', resolved_by_id = NULL, resolved_at = NULL, "
                "resolution_reason = '' WHERE id = %s",
                "UPDATE tfai_exception SET resolution_reason = 'rewritten' WHERE id = %s"):
        with app_tx(user=u["OWNER-A"], company=a) as conn:
            with pytest.raises(psycopg.Error) as e:
                conn.execute(sql, [eid])
        assert e.value.diag.message_primary == "E-STATE-TRANSITION", sql
    assert [r for r in exc_rows(sid) if r[0] == eid][0][6] == "synthetic review complete"


def test_exception_core_columns_are_immutable_and_rows_cannot_be_deleted_or_forged(fx):
    u, a = fx["u"], fx["A"]
    sid = textless_pdf(fx, "immutable-exc.pdf")
    eid = exc_id(sid, "UNSUPPORTED_FORMAT")
    for col, val in (("code", "OTHER"), ("risk", "LOW"), ("subject_id", str(uuid.uuid4())), ("raised_by_kind", "USER"),
                     ("company_id", str(fx["B"]))):
        with app_tx(user=u["OWNER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(f"UPDATE tfai_exception SET {col} = %s WHERE id = %s", [val, eid])
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("DELETE FROM tfai_exception WHERE id = %s", [eid])
    forged = ("INSERT INTO tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs, "
              "raised_by_kind, raised_by_id, status, raised_at, resolution_reason, resolution_evidence) "
              "VALUES (gen_random_uuid(), %s, 'OTHER', 'LOW', 'SOURCE', %s, '{}'::jsonb, %s, %s, %s, now(), '', '')")
    for kind, by, status in (("SYSTEM", None, "RESOLVED"), ("USER", u["OWNER-A"].pk, "RESOLVED"),
                             ("SYSTEM", u["USER-A"].pk, "OPEN"), ("USER", u["OWNER-B"].pk, "OPEN")):
        with app_tx(user=u["USER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(forged, [a, sid, kind, by, status])
    with app_tx(user=u["USER-A"], company=a) as conn:  # another company's id under this context
        with pytest.raises(psycopg.Error) as e:  # subject trigger (fires first) or RLS WITH CHECK
            conn.execute(forged, [fx["B"], sid, "SYSTEM", None, "OPEN"])
    assert isinstance(e.value, psycopg.errors.InsufficientPrivilege) or e.value.diag.message_primary == "E-INPUT-SUBJECT"


# ---------------------------------------------------------------- T05-13 (PARTIAL: no proposals before B-06)
@pytest.mark.tid("T05-13")
def test_resolving_every_open_exception_changes_no_other_record(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "everything.txt", TEXT_INSTRUCTIONS + TEXT_BANK)
    open_ids = [r[0] for r in exc_rows(sid) if r[3] == "OPEN"]
    assert len(open_ids) >= 2
    before = snapshot_except_exceptions()
    for eid in open_ids:
        assert resolve(u["OWNER-A"], a, eid, evidence="synthetic evidence reference").status_code == 302
    assert {r[3] for r in exc_rows(sid)} == {"RESOLVED"}
    assert snapshot_except_exceptions() == before  # source state, tenancy and all other tables unchanged
    src = super_sql("SELECT processing_state, evidence_state FROM tfai_source_record WHERE id = %s", [sid])[0]
    assert src == ("EXTRACTED", "UNREVIEWED")  # no implicit verification or processing


# ---------------------------------------------------------------- T05-10 (PARTIAL: source and exception lifecycle)
@pytest.mark.tid("T05-10")
def test_every_source_and_exception_transition_is_audited_and_audit_is_append_only(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "lifecycle.txt", TEXT_INSTRUCTIONS)
    eid = exc_id(sid, "UNTRUSTED_REQUEST")
    c = http(u["USER-A"])
    v = super_sql("SELECT state_version FROM tfai_source_record WHERE id = %s", [sid])[0][0]
    assert c.post(f"/c/{a}/sources/{sid}/state", {"dimension": "evidence", "to": "VERIFIED", "version": str(v),
                                                 "reason": "synthetic check"}).status_code == 302
    assert resolve(u["USER-A"], a, eid).status_code == 302
    assert actions(f"source:{sid}") == ["SOURCE_CANDIDATE", "SOURCE_VERIFIED", "SOURCE_EXTRACTED",
                                        "SOURCE_STATE_CHANGED"]
    assert actions(f"exception:{eid}") == ["EXCEPTION_RAISED", "EXCEPTION_RESOLVED"]
    actors = {r[0] for r in super_sql("SELECT actor_user_id FROM tfai_audit_event WHERE subject_ref IN (%s, %s)",
                                      [f"source:{sid}", f"exception:{eid}"])}
    assert actors == {u["USER-A"].pk, u["OWNER-A"].pk}  # H-2: the Owner ran the verifier
    for sql in ("UPDATE tfai_audit_event SET action = 'x' WHERE subject_ref = %s",
                "DELETE FROM tfai_audit_event WHERE subject_ref = %s"):
        with app_tx(user=u["OWNER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql, [f"source:{sid}"])
    assert len(actions(f"source:{sid}")) == 4


# ---------------------------------------------------------------- UI.11 list and FC-09.04 history
def test_exception_list_is_company_scoped_and_shows_owner_only_for_high(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    sid = upload(u["USER-A"], a, "list-high.txt", TEXT_BANK)
    eid = exc_id(sid, "BANK_DETAIL_CHANGE")
    page = http(u["USER-A"]).get(f"/c/{a}/exceptions/").content.decode()
    row = re.search(rf"<tr><td>BANK_DETAIL_CHANGE</td>.*?/sources/{sid}/.*?</tr>", page, re.S).group(0)
    assert "Owner only" in row and f"/exceptions/{eid}/resolve" not in row
    owner_row = re.search(rf"<tr><td>BANK_DETAIL_CHANGE</td>.*?/sources/{sid}/.*?</tr>",
                          http(u["OWNER-A"]).get(f"/c/{a}/exceptions/").content.decode(), re.S).group(0)
    assert f"/exceptions/{eid}/resolve" in owner_row and 'name="evidence"' in owner_row
    other = http(u["OWNER-B"]).get(f"/c/{b}/exceptions/?status=ALL").content.decode()
    assert str(sid) not in other and str(eid) not in other
    resp = resolve(u["OWNER-B"], b, eid, evidence="x")  # CO-B context cannot reach a CO-A exception
    assert resp.status_code == 404 and error_code(resp) is None  # the generic 404 page, as for an absent ID
    assert [r for r in exc_rows(sid) if r[0] == eid][0][3] == "OPEN"


def test_history_is_read_only_company_scoped_and_filterable_by_subject(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    sid = upload(u["USER-A"], a, "history.csv", b"a,b\n9,10\n")
    other = upload(u["USER-A"], a, "history-other.csv", b"a,b\n11,12\n")
    page = http(u["USER-A"]).get(f"/c/{a}/history/", {"subject": f"source:{sid}"}).content.decode()
    assert f"source:{sid}" in page and f"source:{other}" not in page
    assert page.count("SOURCE_CANDIDATE") == 1 and page.count("SOURCE_VERIFIED") == 1
    assert str(sid) not in http(u["OWNER-B"]).get(f"/c/{b}/history/").content.decode()
    assert http(u["USER-A"]).post(f"/c/{a}/history/", {"subject": "x"}).status_code == 405
