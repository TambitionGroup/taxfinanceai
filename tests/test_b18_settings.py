"""B-18 profile versions with stale flags and settings change requests (FSD 0.3 FC-01.10, 01.15, §3.1;
T10-04, T01-28). Synthetic companies only."""
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .mcp import call, code, ok
from .test_b03_membership import accept, create_self, grant, invite
from .test_b06_proposals import LINES

PROFILE = dict(fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b18")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-AB", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


def company(users):
    u = users["u"]
    a = create_self(u["OWNER-A"], f"CO-A {uuid.uuid4().hex[:6]} Synthetic")
    for k, role in (("USER-A", "USER"), ("CPA-AB", "CPA")):
        assert accept(u[k], invite(u["OWNER-A"], a, u[k].email, role)).status_code == 302
    ok(u["OWNER-A"], "profile_set", company_id=a, **PROFILE)
    return {"u": u, "A": a}


def propose(fx, who, kind, payload):
    return ok(fx["u"][who], "settings_change_propose", company_id=fx["A"], kind=kind, payload=payload)


def decide(fx, who, rid, decision):
    return call(fx["u"][who], "settings_change_decide", company_id=fx["A"], request_id=rid, decision=decision)


# ---------------------------------------------------------------- FC-01.15 (T01-28)
@pytest.mark.tid("T01-28")
def test_members_propose_settings_and_only_the_owner_applies_or_declines(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    r1 = propose(fx, "CPA-AB", "LEDGER", {"system_name": "Synthetic Books", "ledger_identity": "synthetic-books-cpa",
                                          "readback_key": "TFAI_REFERENCE_IN_MEMO"})
    r2 = propose(fx, "USER-A", "LEDGER", {"system_name": "Other Books", "ledger_identity": "synthetic-books-user",
                                          "readback_key": "LEDGER_ENTRY_ID"})
    assert r1["status"] == r2["status"] == "OPEN" and r1["proposed_by"] == u["CPA-AB"].pk
    assert code(u["USER-A"], "settings_change_propose", company_id=a, kind="BILLING", payload={}) == "E-INPUT-KIND"
    assert code(u["USER-A"], "settings_change_propose", company_id=a, kind="PROFILE", payload="x") == "E-INPUT-PAYLOAD"
    # proposing changes nothing
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["designation"] is None
    # CPA (and User) cannot apply or decline
    for who in ("CPA-AB", "USER-A"):
        assert decide(fx, who, r1["request_id"], "APPLY")["code"] == "E-AUTH-ROLE"
        assert decide(fx, who, r2["request_id"], "DECLINE")["code"] == "E-AUTH-ROLE"
    before = ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"]
    applied = decide(fx, "OWNER-A", r1["request_id"], "APPLY")
    assert applied["ok"] and applied["status"] == "APPLIED" and applied["decided_by"] == u["OWNER-A"].pk
    prof = ok(u["OWNER-A"], "profile_get", company_id=a)
    assert prof["designation"]["ledger_identity"] == "synthetic-books-cpa"  # the real setting version exists
    assert prof["version_no"] == before + 1 and applied["applied_ref"]["designation_id"] == prof["designation"]["designation_id"]
    declined = decide(fx, "OWNER-A", r2["request_id"], "DECLINE")
    assert declined["status"] == "DECLINED" and "applied_ref" not in declined or declined["applied_ref"] is None
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["designation"]["ledger_identity"] == "synthetic-books-cpa"
    assert decide(fx, "OWNER-A", r1["request_id"], "DECLINE")["code"] == "E-STATE-TRANSITION"
    assert decide(fx, "CPA-AB", r1["request_id"], "APPLY")["code"] == "E-AUTH-ROLE"
    listed = {r["request_id"]: r["status"] for r in ok(u["CPA-AB"], "settings_change_list", company_id=a)["requests"]}
    assert listed == {r1["request_id"]: "APPLIED", r2["request_id"]: "DECLINED"}
    # a profile and a provider-policy request apply through the real setting functions
    r3 = propose(fx, "CPA-AB", "PROFILE", dict(PROFILE, fiscal_period_start="2026-02-01"))
    assert decide(fx, "OWNER-A", r3["request_id"], "APPLY")["applied_ref"]["version_no"] == before + 2
    r4 = propose(fx, "USER-A", "PROVIDER_POLICY", {"allowed_providers": ["MOCK_A"], "allowed_categories": ["AMOUNTS"],
                                                   "max_calls_per_task": 2})
    assert decide(fx, "OWNER-A", r4["request_id"], "APPLY")["applied_ref"]["version_no"] == 1
    # a membership request applies through the real membership function; the invitation token goes to
    # the Owner in the result only, never into the stored request
    r6 = propose(fx, "USER-A", "MEMBERSHIP", {"action": "INVITE", "email": "new-cpa@example.test", "role": "CPA"})
    inv = decide(fx, "OWNER-A", r6["request_id"], "APPLY")
    assert inv["status"] == "APPLIED" and inv["result"]["token"] and inv["applied_ref"] == {"action": "INVITE", "role": "CPA"}
    stored = super_sql("SELECT payload::text, applied_ref::text FROM tfai_settings_change_request WHERE id = %s",
                       [r6["request_id"]])[0]
    assert inv["result"]["token"] not in stored[0] + stored[1]
    assert super_sql("SELECT count(*) FROM tfai_invitation WHERE company_id = %s AND role = 'CPA' AND consumed_at IS NULL",
                     [a])[0][0] == 1
    # an apply the real function refuses leaves the request OPEN
    r5 = propose(fx, "USER-A", "PROVIDER_POLICY", {"allowed_providers": ["MOCK_A"], "allowed_categories": ["AMOUNTS"],
                                                   "max_calls_per_task": 2, "paid_enabled": True})
    assert decide(fx, "OWNER-A", r5["request_id"], "APPLY")["code"] == "E-PAID-DISABLED"
    assert super_sql("SELECT status FROM tfai_settings_change_request WHERE id = %s", [r5["request_id"]])[0][0] == "OPEN"
    # the database holds the rule against direct runtime SQL
    with app_tx(u["CPA-AB"], a) as c:  # RLS: a CPA's update reaches no row
        cur = c.execute("UPDATE tfai_settings_change_request SET status = 'DECLINED', decided_by = %s, decided_at = now() "
                        "WHERE id = %s", [u["CPA-AB"].pk, r5["request_id"]])
        assert cur.rowcount == 0
    assert super_sql("SELECT status FROM tfai_settings_change_request WHERE id = %s", [r5["request_id"]])[0][0] == "OPEN"
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_settings_change_request SET status = 'APPLIED', decided_by = %s, decided_at = now() "
                      "WHERE id = %s", [u["OWNER-A"].pk, r5["request_id"]])  # APPLIED without the real setting
    assert code(u["OWNER-B"], "settings_change_list", company_id=a) == "E-NOT-FOUND"


# ---------------------------------------------------------------- FC-01.10 stale flags (T10-04)
@pytest.mark.tid("T10-04")
def test_material_profile_change_flags_dependent_drafts_stale(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    acct = ok(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    from .test_b05_banking import BANK_MAP, csv_bytes
    from .test_h1_sources import register
    smap = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    src = register(u["USER-A"], a, csv_bytes(("date", "description", "amount", "ref"), [("2026-03-05", "Synthetic", "-120.00", "")]),
                   f"s-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    st = ok(u["USER-A"], "statement_import", company_id=a, source_id=src, account_id=acct, mapping_id=smap,
            period_start="2026-03-01", period_end="2026-03-31", opening="120.00", closing="0.00")["statement_id"]
    line = str(super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    ev = ok(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
           content={"entry_date": "2026-03-05", "memo": "Synthetic chair", "lines": LINES})
    tpl = [t for t in ok(u["OWNER-A"], "workpaper_template_list", company_id=a)["templates"] if t["enabled"]][0]
    ok(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
       template_sha256=tpl["sha256"])
    wp = ok(u["USER-A"], "workpaper_create", company_id=a, template_id=tpl["template_id"], title="Synthetic WP",
            period_start="2026-01-01", period_end="2026-12-31")
    got = ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p["proposal_id"])
    assert got["profile_version_no"] == 1 and got["stale"] is False and wp["stale"] is False
    # a non-material change (legal name) creates a version but flags nothing
    ok(u["OWNER-A"], "profile_set", company_id=a, legal_name="Synthetic Renamed", **PROFILE)
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"] == 2
    assert ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p["proposal_id"])["stale"] is False
    assert ok(u["USER-A"], "workpaper_get", company_id=a, workpaper_id=wp["workpaper_id"])["stale"] is False
    # a material change flags both, and shows which profile version each was prepared under
    ok(u["OWNER-A"], "profile_set", company_id=a, **dict(PROFILE, fiscal_year_end="06-30"))
    prof = ok(u["OWNER-A"], "profile_get", company_id=a)
    assert prof["version_no"] == 3 and prof["material_changed"] is True
    got = ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p["proposal_id"])
    assert got["stale"] is True and got["profile_version_no"] == 1
    wget = ok(u["USER-A"], "workpaper_get", company_id=a, workpaper_id=wp["workpaper_id"])
    assert wget["stale"] is True and wget["profile_version_no"] == 1
    assert [w["stale"] for w in ok(u["USER-A"], "workpaper_list", company_id=a)["workpapers"]] == [True]
    assert ok(u["USER-A"], "workpaper_export", company_id=a, workpaper_id=wp["workpaper_id"])["stale"] is True
    assert [x["stale"] for x in ok(u["USER-A"], "proposal_list", company_id=a)["proposals"]] == [True]
    # a new version of the proposal prepared under the current profile is no longer stale
    r = ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=p["proposal_id"], lock_version=got["lock_version"],
           content={"entry_date": "2026-03-05", "memo": "Synthetic chair (revised)", "lines": LINES})
    assert r["stale"] is False and r["profile_version_no"] == 3
