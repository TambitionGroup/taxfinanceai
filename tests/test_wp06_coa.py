"""WP-06 increment B, K3: the account map from the chart of accounts (FSD 1.0 Part B FU-18 §21; LED-009, YIN-007;
TFAI-DEC-R1B-001). The LED-009 builder fixture: a chart-of-accounts export with 40 accounts, 35 with a GIFI code; the
map holds all 40, the coverage lists the 5 without; proposals and posting instructions only with mapped, active
accounts (E-ACCOUNT-UNMAPPED, nothing created). Synthetic data only."""
import uuid

import pytest

from . import coa_seed
from .b19_world import Books, Inst
from .step5_world import trial_balance
from .test_wp05_match import world

COLS = {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"}
# 40 accounts: the two the synthetic books post to (6200 Office, 1000 Bank), an archived one, 35 more and two
# without a GIFI code; five accounts have none (WITHOUT)
WITHOUT = ["4055", "6055", "7055", "1050", "2950"]
ACCOUNTS = ([("1000", "Bank", "Cash and Bank", "Active", "1001"), ("6200", "Office", "Expense", "Active", "8810"),
             ("5100", "Old supplies", "Expense", "Archived", "8811")]
            + [(f"{h}{n:02d}5", f"Synthetic account {h}{n:02d}5", "Other", "Active",
                "" if f"{h}{n:02d}5" in WITHOUT else f"{h}{n:02d}9") for h in "1234567" for n in range(1, 6)]
            + [("1050", "Petty cash", "Cash and Bank", "Active", ""), ("2950", "Suspense", "Liability", "Active", "")])


def chart(rows, as_of):
    return (f"Chart of Accounts\nExported {as_of}\nAccount Number,Account Name,Type,Status,GIFI\n"
            + "".join(",".join(r) + "\n" for r in rows))


def import_chart(w, rows, as_of):
    bk, i = w["bk"], w["inst"]
    src = i.register(bk.usr, bk.cid, chart(rows, as_of).encode(), f"coa-{uuid.uuid4().hex[:8]}.csv", "text/csv",
                     kind="LEDGER_SNAPSHOT")
    return i.ok(bk.owner, "ledger_report_import", company_id=bk.cid, source_id=src, kind="CHART_OF_ACCOUNTS",
                columns=COLS)


def draft(w, lines):
    bk, i = w["bk"], w["inst"]
    return i.call(bk.usr, "proposal_create", company_id=bk.cid, kind="EXPENSE",
                  content={"entry_date": "2026-03-20", "memo": "Synthetic draft", "lines": lines})


def two(debit, credit="1000 Bank", amount="50.00"):
    return [{"account": debit, "side": "DEBIT", "amount": amount, "currency": "CAD"},
            {"account": credit, "side": "CREDIT", "amount": amount, "currency": "CAD"}]


def proposals(w):
    return w["inst"].sql("SELECT count(*) FROM tfai_proposal WHERE company_id = %s", [w["bk"].cid])[0][0]


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6b")
    bk = Books(inst, "CB")
    yield {"inst": inst, "bk": bk}


# ---------------------------------------------------------------- LED-009
@pytest.mark.req("LED-009")
@pytest.mark.req("YIN-007")
def test_the_map_holds_every_account_and_shows_the_gifi_coverage(cw):
    i, bk = cw["inst"], cw["bk"]
    assert len(ACCOUNTS) == 40 and sum(1 for a in ACCOUNTS if a[4]) == 35
    # before the first chart of accounts: no map, and nothing that names an account is accepted (R1B-REV-005)
    assert i.ok(bk.owner, "coa_map_get", company_id=bk.cid)["state"] == "NO_CHART_OF_ACCOUNTS"
    coa = import_chart(cw, ACCOUNTS, "2026-03-31")
    cw["before"] = bk.approved()  # approved under the first chart
    m = i.ok(bk.owner, "coa_map_get", company_id=bk.cid)
    assert (m["state"], m["map"]["report_id"], m["map"]["as_of"]) == ("MAPPED", coa["report_id"], "2026-03-31")
    assert "age_days" in m["map"] and m["map"]["source_id"] == coa["source_id"]
    assert len(m["accounts"]) == 40 and [a["account_code"] for a in m["accounts"]] == [a[0] for a in ACCOUNTS]
    assert m["coverage"] == {"accounts": 40, "active": 39, "with_gifi": 35, "without_gifi": WITHOUT}  # map order
    office = next(a for a in m["accounts"] if a["account_code"] == "6200")
    assert office == {"account_code": "6200", "account_name": "Office", "account_type": "Expense", "active": True,
                      "gifi_code": "8810", "gifi_basis": "EXPORT"}
    assert next(a for a in m["accounts"] if a["account_code"] == "1050").get("gifi_code") is None


@pytest.mark.req("LED-009")
def test_without_a_chart_of_accounts_every_named_account_is_refused(cw):
    """R1B-REV-005: no chart of accounts is no permission. A proposal version, a ledger correction request and a posting
    instruction that name an account are refused (E-ACCOUNT-UNMAPPED, rule NO_CHART_OF_ACCOUNTS) and create nothing;
    the chart's import stays available."""
    i = cw["inst"]
    bk = Books(i, "CN")
    coa_seed.NO_CHART.add(bk.cid)  # this company has no chart until the test imports one
    assert i.ok(bk.owner, "coa_map_get", company_id=bk.cid)["state"] == "NO_CHART_OF_ACCOUNTS"
    w = {"inst": i, "bk": bk}
    res = draft(w, two("6200 Office"))
    assert (res["ok"], res["code"], res["field"], res["rule"], res["fields"]) == (
        False, "E-ACCOUNT-UNMAPPED", "lines", "NO_CHART_OF_ACCOUNTS", ["1000 Bank", "6200 Office"]), res
    assert proposals(w) == 0
    req = i.call(bk.owner, "ledger_change_request", company_id=bk.cid, action="CREATE", entry_date="2026-03-05",
                 lines=two("6200 Office"), reason="Synthetic request without a chart")
    assert (req["ok"], req["code"], req["rule"]) == (False, "E-ACCOUNT-UNMAPPED", "NO_CHART_OF_ACCOUNTS"), req
    assert i.sql("SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = %s", [bk.cid]) == [(0,)]
    # a proposal approved before the upgrade to WP-06 (simulated: the check is off while it is made): its posting
    # instruction is refused until a chart maps its accounts
    i.sql("ALTER TABLE tfai_proposal_version DISABLE TRIGGER tfai_proposal_version_coa")
    try:
        p = bk.approved()
    finally:
        i.sql("ALTER TABLE tfai_proposal_version ENABLE TRIGGER tfai_proposal_version_coa")
    res = i.call(bk.owner, "posting_instructions", company_id=bk.cid, proposal_id=p["proposal_id"])
    assert (res["ok"], res["code"], res["rule"]) == (False, "E-ACCOUNT-UNMAPPED", "NO_CHART_OF_ACCOUNTS"), res
    assert bk.status(p["proposal_id"]) == "APPROVED_PENDING_POSTING"
    assert i.sql("SELECT tfai_supdoc_account_known(%s, '6200')", [bk.cid]) == [(False,)]
    # the chart arrives: the same paths work
    import_chart(w, ACCOUNTS, "2026-03-31")
    assert i.ok(bk.owner, "posting_instructions", company_id=bk.cid, proposal_id=p["proposal_id"])["instructions"]
    assert draft(w, two("6200 Office"))["ok"] is True


@pytest.mark.req("LED-009")
def test_a_proposal_names_only_mapped_active_accounts_and_nothing_is_created_otherwise(cw):
    i, bk = cw["inst"], cw["bk"]
    # mapped accounts by code, by name and as "code name" are accepted (the synthetic books' own entries included)
    assert bk.approved()["proposal_id"]
    for debit in ("6200", "Office", "6200 Office", "6200  office"):
        assert draft(cw, two(debit))["ok"] is True, debit
    # an empty account stays a draft (R0 ACCOUNT_MISSING)
    assert draft(cw, two(""))["ok"] is True
    n = proposals(cw)
    for debit, refused in (("9999 Unknown", ["9999 Unknown"]), ("5100", ["5100"]), ("Old supplies", ["Old supplies"])):
        res = draft(cw, two(debit))
        assert (res["ok"], res["code"], res["field"], res["fields"]) == (False, "E-ACCOUNT-UNMAPPED", "lines",
                                                                         refused), res
    res = draft(cw, two("9999", credit="8888"))
    assert res["fields"] == ["8888", "9999"]
    assert proposals(cw) == n  # nothing created
    # a revision is checked the same way (the check is on every proposal version)
    p = draft(cw, two("6200"))
    res = i.call(bk.usr, "proposal_revise", company_id=bk.cid, proposal_id=p["proposal_id"],
                 lock_version=p["lock_version"],
                 content={"entry_date": "2026-03-20", "memo": "Synthetic draft", "lines": two("5100")})
    assert (res["ok"], res["code"]) == (False, "E-ACCOUNT-UNMAPPED"), res
    assert i.sql("SELECT count(*) FROM tfai_proposal_version WHERE proposal_id = %s", [p["proposal_id"]]) == [(1,)]
    # WP-05 supplier proposals use the map now
    assert i.sql("SELECT tfai_supdoc_account_known(%s, '6200'), tfai_supdoc_account_known(%s, '5100'), "
                 "tfai_supdoc_account_known(%s, '9999')", [bk.cid] * 3) == [(True, False, False)]


@pytest.mark.req("LED-009")
def test_gifi_codes_set_by_the_user_are_versions_with_a_reason(cw):
    i, bk = cw["inst"], cw["bk"]
    # R1B-REV-012: a GIFI code is the user's decision: over MCP it only awaits the user's confirmation
    pend = i.ok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="1050", gifi_code="1001",
                reason="Synthetic pending")
    assert (pend["outcome"], pend["state"], pend["tool"]) == ("AWAITING_USER_CONFIRMATION", "PENDING", "coa_gifi_set")
    assert i.sql("SELECT count(*) FROM tfai_coa_gifi WHERE company_id = %s", [bk.cid]) == [(0,)]
    r = i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="1050", gifi_code="1001",
             reason="Petty cash is cash (GIFI 1001)")
    assert (r["outcome"], r["gifi_basis"], r["version_no"]) == ("RECORDED", "USER", 1)
    again = i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="1050", gifi_code="1001", reason="Again")
    assert again["outcome"] == "UNCHANGED"
    m = i.ok(bk.owner, "coa_map_get", company_id=bk.cid)
    assert m["coverage"]["with_gifi"] == 36 and m["coverage"]["without_gifi"] == [c for c in WITHOUT if c != "1050"]
    assert next(a for a in m["accounts"] if a["account_code"] == "1050")["gifi_basis"] == "USER"
    # the user overrides the export's code, then clears it
    i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="6200", gifi_code="8811", reason="CPA mapping")
    cleared = i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="6200", gifi_code=None, reason="Not sure")
    assert (cleared["version_no"], cleared["gifi_code"]) == (2, None)
    office = next(a for a in i.ok(bk.owner, "coa_map_get", company_id=bk.cid)["accounts"] if a["account_code"] == "6200")
    assert "gifi_code" not in office and "gifi_basis" not in office
    for kw, err in ((dict(account_code="9999", gifi_code="1001", reason="x"), "E-ACCOUNT-UNMAPPED"),
                    (dict(account_code="1050", gifi_code="10011", reason="x"), "E-INPUT"),
                    (dict(account_code="1050", gifi_code=1001, reason="x"), "E-INPUT"),
                    (dict(account_code="1050", gifi_code="1002", reason="  "), "E-INPUT"),
                    (dict(account_code="1050", reason="x"), "E-INPUT-MISSING"),
                    (dict(account_code="1050", gifi_code="1002", reason="x", posted=True), "E-PARAM-UNKNOWN")):
        assert i.code(bk.owner, "coa_gifi_set", company_id=bk.cid, **kw) == err, kw
    assert i.sql("SELECT account_code, version_no, gifi_code FROM tfai_coa_gifi WHERE company_id = %s "
                 "ORDER BY account_code, version_no", [bk.cid]) == [("1050", 1, "1001"), ("6200", 1, "8811"),
                                                                     ("6200", 2, None)]
    with pytest.raises(Exception, match="E-IMMUTABLE"):
        i.sql("UPDATE tfai_coa_gifi SET reason = 'x' WHERE company_id = %s", [bk.cid])


@pytest.mark.req("LED-009")
def test_without_a_chart_the_accounts_of_the_trial_balance_take_their_codes_in_one_decision(cw):
    """Correction 2: a ledger that exports no chart of accounts still gets its CRA codes. The accounts come from the trial balance; all codes go
    through one decision of the user, all of them or none. A proposal that names an account is refused as before."""
    i = cw["inst"]
    bk = Books(i, "CT")
    coa_seed.NO_CHART.add(bk.cid)
    w = {"inst": i, "bk": bk}
    trial_balance(w, [], end="2026-03-31", extra={"4000": "-500.00", "5200": "500.00"})
    m = i.ok(bk.owner, "coa_map_get", company_id=bk.cid)
    assert (m["state"], [a["account_code"] for a in m["accounts"]], m["coverage"]["with_gifi"]) == ("TRIAL_BALANCE", ["1010", "3500", "4000", "5200"], 0)
    assert draft(w, two("5200 Office supplies"))["code"] == "E-ACCOUNT-UNMAPPED"
    codes = [{"account_code": a, "gifi_code": g} for a, g in (("1010", "1001"), ("3500", "3500"), ("4000", "8000"), ("5200", "8810"))]
    for bad, code, row in ((codes + [{"account_code": "9999", "gifi_code": "8810"}], "E-ACCOUNT-UNMAPPED", 5), (codes + codes[:1], "E-INPUT", 5), ([{**codes[0], "gifi_code": "10"}], "E-INPUT", 1), ([], "E-INPUT", None)):
        r = i.web_call(bk.owner, "coa_gifi_set", company_id=bk.cid, codes=bad, reason="Synthetic codes")
        assert (r["ok"], r["code"], r["field"], r.get("row")) == (False, code, "codes", row), r
    assert i.web_call(bk.owner, "coa_gifi_set", company_id=bk.cid, codes=codes, account_code="1010", reason="Both")["code"] == "E-INPUT"
    assert i.sql("SELECT count(*) FROM tfai_coa_gifi WHERE company_id = %s", [bk.cid]) == [(0,)]  # nothing of a refused list stays
    pend = i.ok(bk.owner, "coa_gifi_set", company_id=bk.cid, codes=codes[:3], reason="Synthetic pending")
    assert pend["outcome"] == "AWAITING_USER_CONFIRMATION"
    r = i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, codes=codes, reason="Synthetic codes")
    assert (r["outcome"], r["accounts"], r["recorded"]) == ("RECORDED", 4, 4)
    # a decision on facts that changed since is not carried out
    late = i.web_call(bk.owner, "decision_confirm", company_id=bk.cid, decision_id=pend["decision_id"], decision_sha256=pend["decision_sha256"])
    assert late["ok"] is False, late
    m = i.ok(bk.owner, "coa_map_get", company_id=bk.cid)
    assert {a["account_code"]: a["gifi_code"] for a in m["accounts"]} == {x["account_code"]: x["gifi_code"] for x in codes} and m["coverage"]["without_gifi"] == []
    assert i.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, codes=codes, reason="Once more")["outcome"] == "UNCHANGED"
    # a chart that is read later takes the place of the trial balance; the codes of the user stay
    import_chart(w, [("5200", "Office supplies", "Expense", "Active", "")], "2026-03-31")
    m = i.ok(bk.owner, "coa_map_get", company_id=bk.cid)
    assert (m["state"], [(a["account_code"], a["gifi_code"]) for a in m["accounts"]]) == ("MAPPED", [("5200", "8810")])


@pytest.mark.req("LED-009")
def test_posting_instructions_are_refused_once_an_account_left_the_map(cw):
    i, bk = cw["inst"], cw["bk"]
    p = cw["before"]  # approved under the first chart of accounts
    assert i.ok(bk.owner, "posting_instructions", company_id=bk.cid, proposal_id=p["proposal_id"])["instructions"]
    # a newer chart: Office is archived
    import_chart(cw, [a if a[0] != "6200" else a[:3] + ("Archived", a[4]) for a in ACCOUNTS], "2026-04-30")
    res = i.call(bk.owner, "posting_instructions", company_id=bk.cid, proposal_id=p["proposal_id"])
    assert (res["ok"], res["code"], res["fields"]) == (False, "E-ACCOUNT-UNMAPPED", ["6200 Office"]), res
    assert bk.status(p["proposal_id"]) == "APPROVED_PENDING_POSTING"  # nothing changed, nothing posted
    # an older chart imported later does not bring Office back (the newest as-of is the map)
    import_chart(cw, ACCOUNTS, "2026-03-15")
    assert i.code(bk.owner, "posting_instructions", company_id=bk.cid,
                  proposal_id=p["proposal_id"]) == "E-ACCOUNT-UNMAPPED"


@pytest.mark.req("OPS-015")
def test_the_map_migration_is_reversible_until_a_gifi_code_is_set(cw, tmp_path_factory, bootstrapped):
    t = Inst("wp06br", tmp_path_factory.mktemp("wp06-coa-rev")).install()

    def state(inst):
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), to_regclass('public.tfai_coa_gifi') IS NOT NULL, "
                        "(SELECT count(*) FROM tfai_tool WHERE name IN ('coa_map_get', 'coa_gifi_set')), "
                        "(SELECT count(*) FROM pg_trigger WHERE tgname = 'tfai_proposal_version_coa'), "
                        "position('tfai_coa_check' IN pg_get_functiondef('tfai_tool_posting_instructions(jsonb)'::regprocedure)) > 0")[0]

    head = state(t)
    assert head == ("82", True, 2, 1, True)
    res = t.manage("migrate", "--database", "operator", "banking", "0014_wp06_reports", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == ("28", False, 0, 0, False)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == head
    # with a GIFI code set by the user the reverse is refused and nothing changes
    res = cw["inst"].manage("migrate", "--database", "operator", "banking", "0014_wp06_reports", check=False)
    assert res.returncode != 0 and "E-LEDGER-HISTORY" in res.stdout + res.stderr
    # increments E, D and C (none recorded in this world) were reversed first; the map is untouched and they come back
    assert state(cw["inst"]) == ("29",) + head[1:]
    res = cw["inst"].manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(cw["inst"]) == head
