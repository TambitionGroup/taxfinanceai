"""B-06 concurrency with forced interleavings (T05-04, T05-17, T05-23).

The first operation runs inside an open transaction (as a Worker call that has not committed); the
second is started concurrently and must wait on a row lock, then see the committed state. Both
orders are forced for every pair. Synthetic data only."""
import json
import threading
import time

import psycopg
import pytest

from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import call, cred_of, ok
from .test_b03_membership import accept, grant, invite
from .test_b06_proposals import LINES, approved, proposal
from .test_b07_ledger import company


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b06c")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "OWNER-A2", "USER-A", "CPA-A")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    return {"u": u}


def fx_with_second_owner(users):
    fx = company(users)
    assert accept(fx["u"]["OWNER-A2"], invite(fx["u"]["OWNER-A"], fx["A"], fx["u"]["OWNER-A2"].email, "OWNER")).status_code == 302
    return fx


class Held:
    """A tool call executed in a transaction that stays open until commit()."""

    def __init__(self, user, tool, **inp):
        self.conn = psycopg.connect(app_dsn())
        self.res = self.conn.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                                     [tool, json.dumps(cred_of(user)), json.dumps(inp, default=str)]).fetchone()[0]

    def commit(self):
        self.conn.commit()
        self.conn.close()


def concurrently(user, tool, **inp):
    box = {}
    t = threading.Thread(target=lambda: box.update(r=call(user, tool, **inp)), daemon=True)
    t.start()
    time.sleep(0.6)
    box["blocked"] = t.is_alive()
    return t, box


def finish(held, t, box):
    held.commit()
    t.join(15)
    assert not t.is_alive()
    return box["r"]


def decide_args(fx, p, **kw):
    return dict(company_id=fx["A"], proposal_id=p["proposal_id"], lock_version=p["lock_version"], version_no=p["version_no"],
                content_sha256=p["content_sha256"], decision="APPROVE") | kw


def revise_args(fx, p):
    return dict(company_id=fx["A"], proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                content={"entry_date": "2026-03-15", "memo": "Synthetic concurrent v2", "lines": LINES})


def attest_args(fx, p, key):
    return dict(company_id=fx["A"], proposal_id=p["proposal_id"], lock_version=p["lock_version"], external_key=key)


def invariants(pid):
    """I-04…I-06, I-13 after every pair."""
    st, ver = super_sql("SELECT status, current_version_no FROM tfai_proposal WHERE id = %s", [pid])[0]
    live = super_sql("SELECT version_no, actor_id FROM tfai_confirmation WHERE proposal_id = %s AND decision = 'APPROVE' "
                     "AND superseded_at IS NULL AND consumed_at IS NULL", [pid])
    assert (st == "APPROVED_PENDING_POSTING") == (len(live) == 1)
    assert all(v == ver for v, _ in live)  # never an actionable confirmation of a non-current version
    for _, actor in live:  # the confirmer of an actionable approval is an active Owner
        assert super_sql("SELECT count(*) FROM tfai_membership m WHERE m.company_id = (SELECT company_id FROM tfai_proposal "
                         "WHERE id = %s) AND m.user_id = %s AND m.status = 'ACTIVE' AND m.role = 'OWNER'", [pid, actor])[0][0] == 1
    for (v, c) in super_sql("SELECT a.version_no, c.consumed_by_attestation_id = a.id FROM tfai_posting_attestation a "
                            "JOIN tfai_confirmation c ON c.id = a.confirmation_id WHERE a.proposal_id = %s", [pid]):
        assert v == ver and c  # every attestation consumed the confirmation of the current version
    return st


# ---------------------------------------------------------------- T05-04 approve vs new version
@pytest.mark.tid("T05-04")
@pytest.mark.parametrize("first", ["approve", "revise"])
def test_approve_and_new_version_serialize(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = proposal(fx)
    if first == "approve":
        held = Held(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
        t, box = concurrently(u["USER-A"], "proposal_revise", **revise_args(fx, p))
    else:
        held = Held(u["USER-A"], "proposal_revise", **revise_args(fx, p))
        t, box = concurrently(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
    assert held.res["ok"] and box["blocked"]
    assert finish(held, t, box)["code"] == "E-VER-STALE"
    st = invariants(p["proposal_id"])
    assert st == ("APPROVED_PENDING_POSTING" if first == "approve" else "PROPOSED")
    assert not super_sql("SELECT count(*) FROM tfai_posting_attestation WHERE proposal_id = %s", [p["proposal_id"]])[0][0]


# ---------------------------------------------------------------- T05-17 three pairs, both orders
@pytest.mark.tid("T05-17")
@pytest.mark.parametrize("first", ["approve", "attest"])
def test_approve_vs_attest_serialize(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = proposal(fx)
    if first == "approve":
        held = Held(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
        t, box = concurrently(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C1"))
        assert held.res["ok"] and box["blocked"]
        assert finish(held, t, box)["code"] == "E-VER-STALE"
        assert invariants(p["proposal_id"]) == "APPROVED_PENDING_POSTING"
    else:
        held = Held(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C2"))  # not approved: refused, lock released
        t, box = concurrently(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
        assert held.res["code"] == "E-NOT-ACTIONABLE"
        assert finish(held, t, box)["status"] == "APPROVED_PENDING_POSTING"
        assert invariants(p["proposal_id"]) == "APPROVED_PENDING_POSTING"


@pytest.mark.tid("T05-17")
@pytest.mark.parametrize("first", ["attest", "revise"])
def test_attest_vs_new_version_serialize(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = approved(fx)
    if first == "attest":
        held = Held(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C3"))
        t, box = concurrently(u["USER-A"], "proposal_revise", **revise_args(fx, p))
    else:
        held = Held(u["USER-A"], "proposal_revise", **revise_args(fx, p))
        t, box = concurrently(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C4"))
    assert held.res["ok"] and box["blocked"]
    assert finish(held, t, box)["code"] == "E-VER-STALE"
    assert invariants(p["proposal_id"]) == ("POSTED_PENDING_VERIFICATION" if first == "attest" else "PROPOSED")


def membership_of(fx, key):
    return [m for m in ok(fx["u"]["OWNER-A"], "member_list", company_id=fx["A"])["members"]
            if m["user_id"] == fx["u"][key].pk][0]["membership_id"]


@pytest.mark.tid("T05-17")
@pytest.mark.parametrize("first", ["approve", "revoke"])
def test_approve_vs_confirmer_revocation_serialize(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = proposal(fx)
    revoke = dict(company_id=fx["A"], membership_id=membership_of(fx, "OWNER-A2"), action="REVOKE")
    if first == "approve":
        held = Held(u["OWNER-A2"], "proposal_decide", **decide_args(fx, p))
        t, box = concurrently(u["OWNER-A"], "membership_change", **revoke)
        assert held.res["ok"] and box["blocked"]  # the revocation waits for the approval
        assert finish(held, t, box)["ok"]
        assert invariants(p["proposal_id"]) == "PENDING_APPROVAL"
        assert super_sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s", [p["proposal_id"]]) == \
            [("CONFIRMER_REVOKED",)]
    else:
        held = Held(u["OWNER-A"], "membership_change", **revoke)
        t, box = concurrently(u["OWNER-A2"], "proposal_decide", **decide_args(fx, p))
        assert held.res["ok"] and box["blocked"]  # the approval waits for the revocation
        assert finish(held, t, box)["code"] == "E-NOT-FOUND"  # the loser lost its membership: same as absent
        assert invariants(p["proposal_id"]) == "PENDING_APPROVAL"
        assert not super_sql("SELECT count(*) FROM tfai_confirmation WHERE proposal_id = %s", [p["proposal_id"]])[0][0]


# ---------------------------------------------------------------- T05-23 HIGH exception vs attestation
@pytest.mark.tid("T05-23")
@pytest.mark.parametrize("first", ["exception", "attest"])
def test_high_exception_on_the_source_vs_attestation(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = approved(fx)
    raise_args = dict(company_id=fx["A"], subject_type="SOURCE", subject_id=p["source_id"], code="BANK_DETAIL_CHANGE",
                      note="Synthetic changed bank details")
    if first == "exception":
        held = Held(u["USER-A"], "exception_raise", **raise_args)
        t, box = concurrently(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C5"))
        assert held.res["ok"] and box["blocked"]
        assert finish(held, t, box)["code"] == "E-VER-STALE"
        assert invariants(p["proposal_id"]) == "PENDING_APPROVAL"
        assert super_sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s", [p["proposal_id"]]) == \
            [("EXCEPTION_RAISED",)]
    else:
        held = Held(u["USER-A"], "posting_attest", **attest_args(fx, p, "JE-C6"))
        t, box = concurrently(u["USER-A"], "exception_raise", **raise_args)
        assert held.res["ok"] and box["blocked"]
        assert finish(held, t, box)["ok"]
        assert invariants(p["proposal_id"]) == "POSTED_PENDING_VERIFICATION"  # no reversion of a posting fact
        assert super_sql("SELECT count(*) FROM tfai_exception WHERE subject_id = %s AND code = 'BANK_DETAIL_CHANGE' "
                         "AND status = 'OPEN'", [p["source_id"]])[0][0] == 1


@pytest.mark.parametrize("first", ["attest", "revoke"])
@pytest.mark.tid("T05-17")
def test_attest_vs_confirmer_revocation_never_reverts_or_leaves_an_actionable_approval(users, first):
    fx = fx_with_second_owner(users)
    u = fx["u"]
    p = proposal(fx)
    r = call(u["OWNER-A2"], "proposal_decide", **decide_args(fx, p))
    assert r["status"] == "APPROVED_PENDING_POSTING"
    revoke = dict(company_id=fx["A"], membership_id=membership_of(fx, "OWNER-A2"), action="REVOKE")
    if first == "attest":
        held = Held(u["USER-A"], "posting_attest", **attest_args(fx, dict(p, lock_version=r["lock_version"]), "JE-C7"))
        t, box = concurrently(u["OWNER-A"], "membership_change", **revoke)
        assert held.res["ok"] and box["blocked"]
        assert finish(held, t, box)["ok"]
        assert invariants(p["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    else:
        held = Held(u["OWNER-A"], "membership_change", **revoke)
        t, box = concurrently(u["USER-A"], "posting_attest",
                              **attest_args(fx, dict(p, lock_version=r["lock_version"]), "JE-C8"))
        assert held.res["ok"] and box["blocked"]
        assert finish(held, t, box)["code"] == "E-VER-STALE"
        assert invariants(p["proposal_id"]) == "PENDING_APPROVAL"
