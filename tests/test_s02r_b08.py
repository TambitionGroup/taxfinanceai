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
from .fixtures import add_member, make_user, super_company
from .test_b03_membership import create_self, error_code, grant, http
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
    a = create_self(u["OWNER-A"], "CO-A Raise Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Raise Synthetic")
    add_member(a, u["USER-A"])
    # FU-35: no product path creates an OWNER_PENDING company any more; this R0 history state is written by the harness
    c = super_company("CO-C Pending Synthetic", u["CPA-C"], state="OWNER_PENDING")
    return {"u": u, "A": a, "B": b, "C": c}


# ---------------------------------------------------------------- S02R-02 OWNER_PENDING matrix
def test_pending_workspace_owner_resolves_medium_but_not_high(fx):
    """OWNER_PENDING is an R0 history state after FU-35 (written by the harness); the pending matrix still holds."""
    u, c = fx["u"], fx["C"]
    one = u["CPA-C"]  # the one role: an Owner of the pending company
    assert super_sql("SELECT workspace_state FROM tfai_company WHERE id = %s", [c])[0][0] == "OWNER_PENDING"
    # H-2 Owner amendment A-1 (DEV-06G D-G1): the user runs the verifier, also while pending
    medium = exc_id(upload(one, c, "pending-medium.txt", TEXT_INSTRUCTIONS), "UNTRUSTED_REQUEST")
    high_src = upload(one, c, "pending-high.txt", TEXT_BANK)
    assert super_sql("SELECT r.committed_by_id FROM tfai_verification_receipt r WHERE r.source_id = %s", [high_src]) == \
        [(one.pk,)]
    high = exc_id(high_src, "BANK_DETAIL_CHANGE")
    assert resolve(one, c, medium).status_code == 302
    resp = resolve(one, c, high, evidence="called supplier")
    assert resp.status_code == 403 and error_code(resp) == "E-WS-PENDING"
    assert [r for r in exc_rows(high_src) if r[0] == high][0][3] == "OPEN"
    assert denies(one, "DENY_EXCEPTION_RESOLVE", f"exception:{high}") == ["E-WS-PENDING"]
    pending = TenantContext(company_id=c, company_name="x", workspace_state="OWNER_PENDING", role="OWNER",
                            membership_id=1)
    assert authority.allowed(pending, authority.Action.RESOLVE_EXCEPTION)
    assert authority.allowed(pending, authority.Action.RAISE_EXCEPTION)
    assert not authority.allowed(pending, authority.Action.RESOLVE_EXCEPTION_HIGH)  # matrix: Denied while pending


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
    assert resolve(u["OWNER-A"], a, eid).status_code == 422  # evidence missing
    foreign = resolve(u["OWNER-B"], b, eid, evidence="x")
    absent_id = uuid.uuid4()
    absent = resolve(u["OWNER-B"], b, absent_id, evidence="x")
    assert foreign.status_code == absent.status_code == 404 and main_of(foreign) == main_of(absent)
    assert [r for r in exc_rows(src) if r[0] == eid][0][3] == "OPEN"
    assert denies(u["OWNER-A"], "DENY_EXCEPTION_RESOLVE", f"exception:{eid}") == ["E-INPUT-EVIDENCE"]
    assert denies(u["OWNER-B"], "DENY_EXCEPTION_RESOLVE", f"exception:{eid}") == ["E-NOT-FOUND"]
    assert denies(u["OWNER-B"], "DENY_EXCEPTION_RESOLVE", f"exception:{absent_id}") == ["E-NOT-FOUND"]


def test_resolution_after_authority_loss_is_a_controlled_refusal(fx, tmp_path):
    """FU-35: a role cannot change, so authority is lost only by revocation (test-only here). The request's tenant
    still says OWNER, but the membership was revoked between the middleware check and the write: the write is
    refused under control and changes nothing."""
    u, a = fx["u"], fx["A"]
    late = make_user("LATE-R", tmp_path)
    add_member(a, late)
    src = upload(u["OWNER-A"], a, "authority-loss.txt", TEXT_BANK)
    eid = exc_id(src, "BANK_DETAIL_CHANGE")
    stale = TenantContext(company_id=a, company_name="x", workspace_state="ACTIVE", role="OWNER", membership_id=1)
    super_sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() WHERE company_id = %s AND user_id = %s",
              [a, late.pk])
    from exceptions import services

    with pytest.raises(DomainError) as e:
        with transaction.atomic():
            clear_local()
            set_local(USER_KEY, str(late.pk))
            set_local(COMPANY_KEY, str(a))
            services.resolve(late.pk, stale, eid, "reason", "evidence")
    assert e.value.code == "E-NOT-FOUND", e.value.code
    assert [r for r in exc_rows(src) if r[0] == eid][0][3] == "OPEN"
