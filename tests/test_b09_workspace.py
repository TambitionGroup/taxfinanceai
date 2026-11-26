"""B-09 worklist and views as H-1 tools (FSD 0.3 UI.01–UI.06, UI.10, UI.13; FC-01.03–01.08, 01.14).

Under Architecture H-1 the AI host renders the views; these tools are the views' data and actions.
Synthetic companies, people and amounts only."""
import json
import re
import uuid

import pytest

from .conftest import super_sql
from .fixtures import make_user
from .mcp import call, code, ok
from .test_b03_membership import grant
from .test_b06_proposals import LINES, decide, proposal
from .test_b07_ledger import company, entry, posted, snapshot
from .test_h1_sources import register


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b09")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B", "NEW-1", "NEW-2", "CPA-X", "NOBODY")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    grant(u["CPA-X"], "CPA_CLIENT_CREATE")
    from .test_b03_membership import create_self
    return {"u": u, "B": create_self(u["OWNER-B"], "CO-B Workspace Synthetic")}


# ---------------------------------------------------------------- UI.01 company list, switcher, create
@pytest.mark.tid("T01-01")
def test_company_list_and_create_through_tools(users):
    u = users["u"]
    made = ok(u["OWNER-A"], "company_create", legal_name="CO-W Synthetic Ltd")
    assert made["role"] == "OWNER" and made["workspace_state"] == "ACTIVE"
    mine = ok(u["OWNER-A"], "company_list")["companies"]
    assert made["company_id"] in [c["company_id"] for c in mine]
    assert users["B"] not in [c["company_id"] for c in mine]  # own ACTIVE memberships only
    assert code(u["NOBODY"], "company_create", legal_name="CO-N Synthetic") == "E-AUTH-ENTITLEMENT"
    assert ok(u["NOBODY"], "company_list")["companies"] == []


# ---------------------------------------------------------------- UI.02 members and invitations (production roles)
@pytest.mark.tid("T10-01")
def test_owner_invites_a_cpa_who_accepts_and_can_be_revoked(users):
    u = users["u"]
    a = ok(u["OWNER-A"], "company_create", legal_name="CO-M Synthetic Ltd")["company_id"]
    assert code(u["OWNER-A"], "member_invite", company_id=a, email=u["NEW-1"].email, role="USER") == "E-ROLE-INVALID"
    inv = ok(u["OWNER-A"], "member_invite", company_id=a, email=u["NEW-1"].email, role="CPA")
    assert re.fullmatch(r"[0-9a-f]{64}", inv["token"]) and inv["expires_in_hours"] == 168
    assert not super_sql("SELECT count(*) FROM tfai_invitation WHERE token_sha256 = %s", [inv["token"]])[0][0]
    assert code(u["NEW-2"], "invitation_accept", token=inv["token"]) == "E-INV-RECIPIENT"
    assert ok(u["NEW-1"], "invitation_accept", token=inv["token"])["company_id"] == a
    assert code(u["NEW-1"], "member_invite", company_id=a, email=u["NEW-2"].email, role="CPA") == "E-AUTH-ROLE"
    members = ok(u["OWNER-A"], "member_list", company_id=a)
    row = [m for m in members["members"] if m["email"] == u["NEW-1"].email][0]
    assert (row["role"], row["status"]) == ("CPA", "ACTIVE")
    assert any(i["intended_email"] == u["NEW-1"].email and i["state"] == "ACCEPTED" for i in members["invitations"])
    ok(u["OWNER-A"], "membership_change", company_id=a, membership_id=row["membership_id"], action="REVOKE")
    assert code(u["NEW-1"], "worklist", company_id=a) == "E-NOT-FOUND"
    assert code(u["OWNER-B"], "member_list", company_id=a) == "E-NOT-FOUND"


def test_cpa_creates_a_client_company_whose_owner_accepts(users):
    u = users["u"]
    made = ok(u["CPA-X"], "company_create_client", legal_name="CO-C Client Synthetic", owner_email=u["NEW-2"].email)
    assert made["workspace_state"] == "OWNER_PENDING" and re.fullmatch(r"[0-9a-f]{64}", made["token"])
    assert ok(u["NEW-2"], "invitation_accept", token=made["token"])["company_id"] == made["company_id"]
    roles = {c["company_id"]: c["role"] for c in ok(u["CPA-X"], "company_list")["companies"]}
    assert roles[made["company_id"]] == "CPA"
    assert ok(u["NEW-2"], "worklist", company_id=made["company_id"])["company"]["workspace_state"] == "ACTIVE"


# ---------------------------------------------------------------- UI.13 worklist counts
def test_worklist_counts_and_lists_what_needs_attention(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    pending = proposal(fx)                       # PENDING_APPROVAL
    att = posted(fx)                             # POSTED_PENDING_VERIFICATION
    snapshot(fx, entry(att["key"], lines=[dict(LINES[0], amount="1.00"), dict(LINES[1], amount="1.00")]))  # MISMATCH HIGH
    w = ok(u["OWNER-A"], "worklist", company_id=a)
    assert [p["proposal_id"] for p in w["pending_approvals"]] == [pending["proposal_id"]]
    assert w["proposals_by_status"]["PENDING_APPROVAL"] == 1
    assert w["proposals_by_status"]["POSTED_PENDING_VERIFICATION"] == 1
    assert w["open_exceptions_by_risk"]["HIGH"] >= 1
    assert w["snapshot"]["age_seconds"] >= 0 and w["snapshot"]["as_of"]
    assert w["unresolved"]["lines_without_event"] == 0 and w["unresolved"]["unresolved_matches"] == 0
    assert w["deliveries"] is None  # invoice delivery arrives with B-15
    src = register(u["USER-A"], a, b"date,description,amount,ref\n2026-05-02,Synthetic open line,-3.00,\n",
                   f"o-{uuid.uuid4().hex[:6]}.csv", "text/csv")["source_id"]
    ok(u["USER-A"], "statement_import", company_id=a, source_id=src, account_id=fx["acct"], mapping_id=fx["map"],
       period_start="2026-05-01", period_end="2026-05-31", opening="3.00", closing="0.00")
    assert ok(u["OWNER-A"], "worklist", company_id=a)["unresolved"]["lines_without_event"] == 1


# ---------------------------------------------------------------- views usable, actions match role (T10-01)
def tool_names():
    return {r[0]: r[1] for r in super_sql("SELECT name, needs_company FROM tfai_tool")}


@pytest.mark.tid("T10-01")
def test_views_are_usable_by_every_role_and_actions_match_the_authority(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    att = posted(fx)
    pid = att["proposal_id"]
    stmt = super_sql("SELECT id FROM tfai_statement WHERE company_id = %s LIMIT 1", [a])[0][0]
    src = super_sql("SELECT id FROM tfai_source_record WHERE company_id = %s LIMIT 1", [a])[0][0]
    views = [("worklist", {}), ("source_list", {}), ("source_get", {"source_id": src}), ("account_list", {}),
             ("statement_get", {"statement_id": stmt}), ("statement_coverage", {"account_id": fx["acct"]}),
             ("transaction_list", {}), ("proposal_list", {}), ("proposal_get", {"proposal_id": pid}),
             ("proposal_history", {"proposal_id": pid}), ("readback_list", {"proposal_id": pid}),
             ("exception_list", {}), ("profile_get", {}), ("member_list", {})]
    catalogue = tool_names()
    actions = {}
    for k in ("OWNER-A", "CPA-A", "USER-A"):
        for tool, inp in views:
            ok(u[k], tool, company_id=a, **inp)
        actions[k] = set(ok(u[k], "worklist", company_id=a)["actions"])
    assert {"proposal_decide", "match_resolve", "ledger_designate", "member_invite", "profile_set"} <= actions["OWNER-A"]
    assert not {"proposal_decide", "match_resolve", "ledger_designate", "member_invite"} & actions["CPA-A"]
    assert {"proposal_create", "posting_attest", "snapshot_import", "worklist"} <= actions["CPA-A"]
    for k in ("CPA-A", "USER-A"):  # every company tool not offered is refused by the authority check
        for tool in sorted(t for t, needs in catalogue.items() if needs and t not in actions[k]):
            assert call(u[k], tool, company_id=a)["code"] == "E-AUTH-ROLE", (k, tool)


# ---------------------------------------------------------------- UI.06 proposal detail history
def test_proposal_history_shows_versions_confirmations_attestation_and_readback(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    r = decide(u["OWNER-A"], fx, p)
    rev = ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=p["proposal_id"], lock_version=r["lock_version"],
             content={"entry_date": "2026-03-15", "memo": "Synthetic revised", "lines": LINES})
    for step in ("proposal_validate", "proposal_submit"):
        rev = ok(u["USER-A"], step, company_id=a, proposal_id=p["proposal_id"], lock_version=rev["lock_version"])
    r2 = decide(u["OWNER-A"], fx, rev)
    att = ok(u["USER-A"], "posting_attest", company_id=a, proposal_id=p["proposal_id"], lock_version=r2["lock_version"],
             external_key="JE-HIST")
    snapshot(fx, entry("JE-HIST"))
    h = ok(u["CPA-A"], "proposal_history", company_id=a, proposal_id=p["proposal_id"])
    assert [v["version_no"] for v in h["versions"]] == [1, 2] and h["versions"][1]["content"]["memo"] == "Synthetic revised"
    assert [(c["version_no"], c["state"]) for c in h["confirmations"]] == [(1, "SUPERSEDED"), (2, "CONSUMED")]
    assert h["confirmations"][0]["superseded_reason"] == "VERSION_CHANGED"
    assert h["attestations"][0]["attestation_id"] == att["attestation_id"]
    assert h["readbacks"][0]["result"] == "MATCH" and h["status"] == "VERIFIED_POSTED"
    assert {e["reason"] for e in h["validity_events"]} == {"VERSION_CHANGED"}


# ---------------------------------------------------------------- UI.04 coverage and T10-05 labels
@pytest.mark.tid("T10-05")
def test_statement_coverage_gaps_and_balances_carry_their_as_of(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    for start, end, day in (("2026-03-01", "2026-03-31", "2026-03-05"), ("2026-05-01", "2026-05-31", "2026-05-05")):
        s = register(u["USER-A"], a, f"date,description,amount,ref\n{day},Synthetic {day},10.00,\n".encode(),
                     f"c-{uuid.uuid4().hex[:6]}.csv", "text/csv")["source_id"]
        ok(u["USER-A"], "statement_import", company_id=a, source_id=s, account_id=fx["acct"], mapping_id=fx["map"],
           period_start=start, period_end=end, opening="0.00", closing="10.00")
    cov = ok(u["OWNER-A"], "statement_coverage", company_id=a, account_id=fx["acct"])
    assert cov["gaps"] == [{"from": "2026-04-01", "to": "2026-04-30"}] and cov["overlaps"] == []
    assert cov["statements"][0]["balance_formula"] == "0 + 1000 = 1000 (closing 1000)"
    w = ok(u["OWNER-A"], "worklist", company_id=a)
    bal = [b for b in w["balances"] if b["account_id"] == fx["acct"]][0]
    assert bal["as_of"] == "2026-05-31" and bal["closing_minor"] == 1000 and bal["basis"] == "STATEMENT"
    stmt = super_sql("SELECT id FROM tfai_statement WHERE company_id = %s LIMIT 1", [a])[0][0]
    rendered = json.dumps([w, cov, ok(u["OWNER-A"], "account_list", company_id=a),
                           ok(u["OWNER-A"], "statement_get", company_id=a, statement_id=stmt)])
    assert not re.search(r"\b(closed|locked|close[ds]? period|period lock)\b", rendered, re.I)


# ---------------------------------------------------------------- UI.10 exception register filters
def test_exception_register_filters_by_risk_subject_and_status(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    att = posted(fx)
    snapshot(fx, entry(att["key"], lines=[dict(LINES[0], amount="2.00"), dict(LINES[1], amount="2.00")]))
    high = ok(u["OWNER-A"], "exception_list", company_id=a, risk="HIGH")["exceptions"]
    assert high and {e["risk"] for e in high} == {"HIGH"}
    subj = ok(u["OWNER-A"], "exception_list", company_id=a, subject_type="PROPOSAL", subject_id=att["proposal_id"])
    assert {e["code"] for e in subj["exceptions"]} >= {"READBACK_MISMATCH"}
    assert ok(u["OWNER-A"], "exception_list", company_id=a, risk="LOW")["exceptions"] == []
    assert code(u["OWNER-A"], "exception_list", company_id=a, risk="SEVERE") == "E-INPUT-FILTER"
