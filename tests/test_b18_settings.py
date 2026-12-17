"""B-18 profile versions with stale flags and settings change requests (FSD 0.3 FC-01.10, 01.15, §3.1;
T10-04, T01-28; the request tools are retired by WP-01, FSD 1.0 FU-28). Synthetic companies only."""
import json
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user
from .mcp import call, code, ok, settle
from .test_b03_membership import create_self, grant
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
        add_member(a, u[k])
    settle(u["OWNER-A"], "profile_set", company_id=a, **PROFILE)
    return {"u": u, "A": a}


def old_request(fx, kind, payload, status="OPEN"):
    """An R0 settings change request as an upgraded instance holds it (no tool creates one after WP-01)."""
    u = fx["u"]
    decided = status != "OPEN"
    return str(super_sql(
        "INSERT INTO tfai_settings_change_request (company_id, kind, payload, proposed_by, status, decided_by, "
        "decided_at, applied_ref) VALUES (%s, %s, %s::jsonb, %s, %s, %s, CASE WHEN %s THEN now() END, %s::jsonb) "
        "RETURNING id", [fx["A"], kind, json.dumps(payload), u["CPA-AB"].pk, status,
                         u["OWNER-A"].pk if decided else None, decided,
                         json.dumps({"version_no": 1}) if status == "APPLIED" else None])[0][0])


# ---------------------------------------------------------------- FC-01.15 (T01-28)
@pytest.mark.tid("T01-28")
def test_settings_requests_are_retired_and_any_member_changes_settings_by_confirmed_version(users):
    """FU-35 retired the R0 refusal of a CPA or User decision (every member is an Owner); FSD 1.0 FU-28 (WP-01)
    retires the request tools: the user submits a settings version and confirms it (SET-008). The R0 request list
    stays readable, without the names of the people who proposed or decided."""
    fx = company(users)
    u, a = fx["u"], fx["A"]
    for tool in ("settings_change_propose", "settings_change_decide"):
        assert code(u["CPA-AB"], tool, company_id=a, kind="LEDGER", payload={}) == "E-UNKNOWN-TOOL"
    r1 = old_request(fx, "LEDGER", {"system_name": "Synthetic Books"}, "APPLIED")
    r2 = old_request(fx, "PROFILE", dict(PROFILE, fiscal_period_start="2026-02-01"))
    listed = ok(u["CPA-AB"], "settings_change_list", company_id=a)
    assert listed["read_only"] is True
    assert {r["request_id"]: r["status"] for r in listed["requests"]} == {r1: "APPLIED", r2: "OPEN"}
    assert all("proposed_by" not in r and "decided_by" not in r for r in listed["requests"])
    assert [r["request_id"] for r in ok(u["CPA-AB"], "settings_change_list", company_id=a,
                                        status="OPEN")["requests"]] == [r2]
    # any member (each is an Owner) changes settings by a version they confirm; nothing applies before the confirmation
    before = ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"]
    sub = ok(u["CPA-AB"], "ledger_designate", company_id=a, system_name="Synthetic Books",
             ledger_identity="synthetic-books-cpa", readback_key="TFAI_REFERENCE_IN_MEMO")["settings"]
    assert sub["state"] == "PENDING_CONFIRMATION"
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["designation"] is None
    conf = ok(u["USER-A"], "settings_confirm", company_id=a, version_no=sub["version_no"],
              content_sha256=sub["content_sha256"])
    prof = ok(u["OWNER-A"], "profile_get", company_id=a)
    assert prof["designation"]["ledger_identity"] == "synthetic-books-cpa" and prof["version_no"] == before + 1
    assert conf["applied"]["designation_id"] == prof["designation"]["designation_id"]
    assert conf["applied"]["profile_version_no"] == prof["version_no"]
    # the old open request is not applied by anything and cannot be decided
    assert super_sql("SELECT status FROM tfai_settings_change_request WHERE id = %s", [r2])[0][0] == "OPEN"
    # the database holds the rule against direct runtime SQL
    with app_tx(u["OWNER-B"], a) as c:  # RLS: a non-member's update reaches no row
        cur = c.execute("UPDATE tfai_settings_change_request SET status = 'DECLINED', decided_by = %s, decided_at = now() "
                        "WHERE id = %s", [u["OWNER-B"].pk, r2])
        assert cur.rowcount == 0
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_settings_change_request SET status = 'APPLIED', decided_by = %s, decided_at = now() "
                      "WHERE id = %s", [u["OWNER-A"].pk, r2])  # APPLIED without the real setting
    assert code(u["OWNER-B"], "settings_change_list", company_id=a) == "E-NOT-FOUND"


# ---------------------------------------------------------------- FC-01.10 stale flags (T10-04)
@pytest.mark.tid("T10-04")
def test_material_profile_change_flags_dependent_drafts_stale(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    acct = settle(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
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
    settle(u["OWNER-A"], "profile_set", company_id=a, legal_name="Synthetic Renamed", **PROFILE)
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"] == 2
    assert ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p["proposal_id"])["stale"] is False
    assert ok(u["USER-A"], "workpaper_get", company_id=a, workpaper_id=wp["workpaper_id"])["stale"] is False
    # a material change flags both, and shows which profile version each was prepared under
    settle(u["OWNER-A"], "profile_set", company_id=a, **dict(PROFILE, fiscal_year_end="06-30"))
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
