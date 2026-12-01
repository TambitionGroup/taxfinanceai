"""REV-CHATGPT-009 S02R-02 (OWNER_PENDING resolution, member raise) and S02R-05 (DENY audit,
controlled refusal on lost authority) for the exception register."""
import re
import uuid

import pytest
from django.db import transaction

from tenancy import authority
from tenancy.context import COMPANY_KEY, USER_KEY, TenantContext, clear_local, set_local
from tenancy.errors import DomainError

from .conftest import super_sql
from .fixtures import make_user
from .test_b03_membership import TOKEN_RE, accept, create_self, error_code, grant, http, invite
from .test_b04_sources import TEXT_BANK, TEXT_INSTRUCTIONS, upload
from .test_b08_exceptions import exc_id, exc_rows, resolve


def denies(actor, action, subject_ref):
    return [r[0] for r in super_sql("SELECT detail->>'code' FROM tfai_audit_event WHERE actor_user_id = %s "
                                    "AND action = %s AND subject_ref = %s ORDER BY id", [actor.pk, action, subject_ref])]


def raise_member(user, cid, sid, code="BANK_DETAIL_CHANGE", note="supplier letter looks altered"):
    return http(user).post(f"/c/{cid}/exceptions/raise", {"subject_type": "SOURCE", "subject_id": str(sid),
                                                          "code": code, "note": note})


def main_of(resp):
    return re.search(rb"<main>.*</main>", resp.content, re.S).group(0)


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_s02r_b08")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B", "CPA-C", "OWNER-C")}
    for k in ("OWNER-A", "OWNER-B", "CPA-C"):
        grant(u[k], "COMPANY_CREATE")
    grant(u["CPA-C"], "CPA_CLIENT_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Raise Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Raise Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    resp = http(u["CPA-C"]).post("/companies/new/", {"legal_name": "CO-C Pending Synthetic", "mode": "CPA_CLIENT",
                                                     "owner_email": u["OWNER-C"].email})
    assert resp.status_code == 200 and TOKEN_RE.search(resp.content.decode())
    c = uuid.UUID(re.search(r'href="/c/([0-9a-f-]+)/"', resp.content.decode()).group(1))
    return {"u": u, "A": a, "B": b, "C": c}


# ---------------------------------------------------------------- S02R-02 OWNER_PENDING matrix
def test_pending_workspace_cpa_resolves_medium_but_not_high(fx):
    u, c = fx["u"], fx["C"]
    cpa = u["CPA-C"]
    assert super_sql("SELECT workspace_state FROM tfai_company WHERE id = %s", [c])[0][0] == "OWNER_PENDING"
    # H-2 Owner amendment A-1 (DEV-06G D-G1): the CPA runs the verifier for a client company, also while pending
    medium = exc_id(upload(cpa, c, "pending-medium.txt", TEXT_INSTRUCTIONS), "UNTRUSTED_REQUEST")
    high_src = upload(cpa, c, "pending-high.txt", TEXT_BANK)
    assert super_sql("SELECT r.committed_by_id FROM tfai_verification_receipt r WHERE r.source_id = %s", [high_src]) == \
        [(cpa.pk,)]
    high = exc_id(high_src, "BANK_DETAIL_CHANGE")
    assert resolve(cpa, c, medium).status_code == 302
    resp = resolve(cpa, c, high, evidence="called supplier")
    assert resp.status_code == 403 and error_code(resp) == "E-AUTH-ROLE"
    assert [r for r in exc_rows(high_src) if r[0] == high][0][3] == "OPEN"
    assert denies(cpa, "DENY_EXCEPTION_RESOLVE", f"exception:{high}") == ["E-AUTH-ROLE"]
    pending = TenantContext(company_id=c, company_name="x", workspace_state="OWNER_PENDING", role="CPA",
                            membership_id=1)
    assert authority.allowed(pending, authority.Action.RESOLVE_EXCEPTION)
    assert authority.allowed(pending, authority.Action.RAISE_EXCEPTION)
    assert not authority.allowed(pending, authority.Action.RESOLVE_EXCEPTION_HIGH)
    owner_pending = TenantContext(company_id=c, company_name="x", workspace_state="OWNER_PENDING", role="OWNER",
                                  membership_id=1)
    assert not authority.allowed(owner_pending, authority.Action.RESOLVE_EXCEPTION_HIGH)  # matrix: Denied


# ---------------------------------------------------------------- S02R-02 member raise (FC-09.01)
def test_member_raises_a_catalogue_exception_on_a_source_with_audit(fx):
    u, a = fx["u"], fx["A"]
    sid = upload(u["USER-A"], a, "member-raise.csv", b"date,description,amount\n2026-06-01,Synthetic,1.00\n")
    assert raise_member(u["USER-A"], a, sid).status_code == 302
    row = super_sql("SELECT id, code, risk, status, raised_by_kind, raised_by_id, evidence_refs FROM tfai_exception "
                    "WHERE subject_id = %s", [sid])
    assert len(row) == 1
    eid, code, risk, status, kind, by, refs = row[0]
    assert (code, risk, status, kind, by) == ("BANK_DETAIL_CHANGE", "HIGH", "OPEN", "USER", u["USER-A"].pk)
    assert refs == {"note": "supplier letter looks altered"}  # risk comes from the catalogue, not the member
    ev = super_sql("SELECT actor_user_id, detail->>'origin' FROM tfai_audit_event WHERE action = 'EXCEPTION_RAISED' "
                   "AND subject_ref = %s", [f"exception:{eid}"])
    assert ev == [(u["USER-A"].pk, "USER")]


def test_member_raise_refusals_are_audited_and_change_nothing(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    sid = upload(u["USER-A"], a, "member-refused.txt", b"Synthetic plain memo for refusal checks\n")
    before = super_sql("SELECT count(*) FROM tfai_exception")[0][0]
    resp = raise_member(u["USER-A"], a, sid, code="BALANCE_FAILED")  # not raisable on a source by a member
    assert resp.status_code == 422 and error_code(resp) == "E-INPUT-CODE"
    resp = raise_member(u["USER-A"], a, sid, note="  ")
    assert resp.status_code == 422 and error_code(resp) == "E-INPUT-REASON"
    foreign = raise_member(u["OWNER-B"], b, sid)  # CO-A source id under CO-B context
    absent = raise_member(u["OWNER-B"], b, uuid.uuid4())
    assert foreign.status_code == absent.status_code == 404 and main_of(foreign) == main_of(absent)
    assert super_sql("SELECT count(*) FROM tfai_exception")[0][0] == before
    assert denies(u["USER-A"], "DENY_EXCEPTION_RAISE", f"source:{sid}") == ["E-INPUT-CODE", "E-INPUT-REASON"]
    assert denies(u["OWNER-B"], "DENY_EXCEPTION_RAISE", f"source:{sid}") == ["E-NOT-FOUND"]


# ---------------------------------------------------------------- S02R-05 resolve refusals and lost authority
def test_resolve_refusals_are_audited_and_absent_equals_foreign(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    src = upload(u["USER-A"], a, "resolve-refusals.txt", TEXT_BANK)
    eid = exc_id(src, "BANK_DETAIL_CHANGE")
    assert resolve(u["USER-A"], a, eid, evidence="x").status_code == 403
    assert resolve(u["OWNER-A"], a, eid).status_code == 422  # evidence missing
    foreign = resolve(u["OWNER-B"], b, eid, evidence="x")
    absent_id = uuid.uuid4()
    absent = resolve(u["OWNER-B"], b, absent_id, evidence="x")
    assert foreign.status_code == absent.status_code == 404 and main_of(foreign) == main_of(absent)
    assert [r for r in exc_rows(src) if r[0] == eid][0][3] == "OPEN"
    assert denies(u["USER-A"], "DENY_EXCEPTION_RESOLVE", f"exception:{eid}") == ["E-AUTH-ROLE"]
    assert denies(u["OWNER-A"], "DENY_EXCEPTION_RESOLVE", f"exception:{eid}") == ["E-INPUT-EVIDENCE"]
    assert denies(u["OWNER-B"], "DENY_EXCEPTION_RESOLVE", f"exception:{eid}") == ["E-NOT-FOUND"]
    assert denies(u["OWNER-B"], "DENY_EXCEPTION_RESOLVE", f"exception:{absent_id}") == ["E-NOT-FOUND"]


def test_resolution_after_role_loss_is_a_controlled_refusal(fx):
    """The request's tenant still says OWNER, but the membership is now USER (authority lost
    between the middleware check and the write): RLS WITH CHECK refuses, mapped to E-AUTH-ROLE."""
    u, a = fx["u"], fx["A"]
    src = upload(u["USER-A"], a, "role-loss.txt", TEXT_BANK)
    eid = exc_id(src, "BANK_DETAIL_CHANGE")
    stale = TenantContext(company_id=a, company_name="x", workspace_state="ACTIVE", role="OWNER", membership_id=1)
    from exceptions import services

    with pytest.raises(DomainError) as e:
        with transaction.atomic():
            clear_local()
            set_local(USER_KEY, str(u["USER-A"].pk))
            set_local(COMPANY_KEY, str(a))
            services.resolve(u["USER-A"].pk, stale, eid, "reason", "evidence")
    assert e.value.code == "E-AUTH-ROLE"
    assert [r for r in exc_rows(src) if r[0] == eid][0][3] == "OPEN"
