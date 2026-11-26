"""Architecture H-1 call contract (tfai_api_call): authentication, company context, catalogue,
refusal-with-DENY, maintenance, and the SQL authority matrix mirroring tenancy.authority."""
import uuid

import pytest

from tenancy import authority

from .conftest import super_sql
from .fixtures import make_user
from .mcp import call, code, connect, ok
from .test_b03_membership import accept, create_self, grant, http, invite, membership_id


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h1")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A API Synthetic")
    b = create_self(u["OWNER-B"], "CO-B API Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    return {"u": u, "A": a, "B": b}


def test_sql_authority_matrix_mirrors_the_application_matrix(bootstrapped):
    rows = {r[0]: (set(r[1]), r[2]) for r in super_sql("SELECT action, roles, pending_allowed FROM tfai_authority")}
    expected = {a.value: (set(authority.MATRIX[a]), a in authority.PENDING_ALLOWED) for a in authority.Action}
    assert rows == expected


def test_unauthenticated_and_unknown_calls_are_refused(fx):
    u, a = fx["u"], fx["A"]
    assert code({"user_id": str(u["OWNER-A"].pk), "connection_id": str(uuid.uuid4())}, "exception_list",
                company_id=a) == "E-AUTH-REQUIRED"
    other = connect(u["OWNER-B"])
    forged = dict(other, user_id=str(u["OWNER-A"].pk))  # connection of B presented as A
    assert code(forged, "exception_list", company_id=a) == "E-AUTH-REQUIRED"
    assert code({"user_id": "1; drop", "connection_id": "x"}, "exception_list", company_id=a) == "E-AUTH-REQUIRED"
    assert code(u["OWNER-A"], "no_such_tool", company_id=a) == "E-UNKNOWN-TOOL"
    revoked = connect(u["OWNER-A"])
    super_sql("UPDATE tfai_connection SET revoked_at = now() WHERE id = %s", [revoked["connection_id"]])
    assert code(revoked, "exception_list", company_id=a) == "E-AUTH-REQUIRED"


def test_company_context_requires_active_membership_with_identical_refusal_and_deny(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    assert ok(u["OWNER-A"], "exception_list", company_id=a)["exceptions"] == []
    foreign = call(u["OWNER-B"], "exception_list", company_id=a)
    absent = call(u["OWNER-B"], "exception_list", company_id=uuid.uuid4())
    malformed = call(u["OWNER-B"], "exception_list", company_id="not-a-uuid")
    assert foreign == absent == malformed == {"ok": False, "code": "E-NOT-FOUND"}
    denies = super_sql("SELECT company_id, subject_ref FROM tfai_audit_event WHERE actor_user_id = %s "
                       "AND action = 'DENY_COMPANY_ACCESS' AND subject_ref = %s", [u["OWNER-B"].pk, f"company:{a}"])
    assert denies == [(None, f"company:{a}")]
    x = make_user("LATE-X", __import__("pathlib").Path(__import__("tempfile").mkdtemp()))
    assert accept(x, invite(u["OWNER-A"], a, x.email, "USER")).status_code == 302
    assert ok(x, "exception_list", company_id=a)
    assert http(u["OWNER-A"]).post(f"/c/{a}/members/{membership_id(a, x)}/", {"action": "REVOKE"}).status_code == 302
    assert code(x, "exception_list", company_id=a) == "E-NOT-FOUND"  # next call denied after revocation


def test_maintenance_mode_refuses_mutating_tools_but_allows_reads(fx):
    u, a = fx["u"], fx["A"]
    super_sql("ALTER TABLE tfai_instance DROP CONSTRAINT tfai_instance_mode")  # B-11A extends the mode set
    try:
        super_sql("UPDATE tfai_instance SET mode = 'MAINTENANCE' WHERE id = 1")
        assert ok(u["OWNER-A"], "exception_list", company_id=a)
        assert code(u["OWNER-A"], "exception_raise", company_id=a, subject_type="SOURCE", subject_id=uuid.uuid4(),
                    code="UNTRUSTED_REQUEST", note="x") == "E-MAINTENANCE"
    finally:
        super_sql("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")
        super_sql("ALTER TABLE tfai_instance ADD CONSTRAINT tfai_instance_mode CHECK (mode IN ('NORMAL', 'QUARANTINED'))")


def test_refusal_rolls_back_the_tool_work_and_records_deny(fx):
    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT count(*) FROM tfai_exception")[0][0]
    sid = uuid.uuid4()
    assert code(u["USER-A"], "exception_raise", company_id=a, subject_type="SOURCE", subject_id=sid,
                code="UNTRUSTED_REQUEST", note="synthetic") == "E-NOT-FOUND"
    assert super_sql("SELECT count(*) FROM tfai_exception")[0][0] == before
    deny = super_sql("SELECT company_id, detail->>'code', detail->>'tool' FROM tfai_audit_event WHERE actor_user_id = %s "
                     "AND action = 'DENY_EXCEPTION_RAISE' AND subject_ref = %s", [u["USER-A"].pk, f"source:{sid}"])
    assert deny == [(a, "E-NOT-FOUND", "exception_raise")]


def test_every_catalogued_tool_function_exists_and_is_invoker(bootstrapped):
    rows = super_sql("SELECT t.name, p.prosecdef FROM tfai_tool t LEFT JOIN pg_proc p ON p.proname = t.fn "
                     "AND p.pronamespace = 'public'::regnamespace")
    assert rows and all(secdef is False for _, secdef in rows), rows
