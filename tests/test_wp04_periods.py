"""WP-04 increment A, K3: fiscal periods as data (FSD 1.0 Part B FU-5; Annex B §6 FU-5; TAX-002, YIN-009; AT-057 in
builder form; TFAI-DEC-R1B-001).

The company settings (S04, WP-01) stay the only place where fiscal periods are entered; when a settings version is
ACCEPTED, public.tfai_fiscal_period follows in the same transaction. A fact is attributed to the period that contains
its own date, never by a folder or file name. Synthetic companies only."""
import json

import psycopg
import pytest

from .conftest import super_dsn, super_sql
from .mcp import call, code, ok, settle
from .test_wp01_settings import Y2025, Y2026, confirm, fiscal, full, new_company, submit, users  # noqa: F401

# a June to May company with a short first year (incorporated in the autumn of 2025)
JM_FIRST = {"F-052": "2025-09-15", "F-053": "2026-05-31", "F-054": "SHORT", "F-056": "OPEN"}
JM_2027 = {"F-052": "2026-06-01", "F-053": "2027-05-31", "F-054": "REGULAR", "F-056": "OPEN"}


def accept(who, cid, content):
    """Submits a settings content and confirms it when it waits for the user; returns the ACCEPTED version."""
    res = submit(who, cid, content)
    assert res["ok"] is True, res
    v = res["settings"]
    if v["state"] == "PENDING_CONFIRMATION":
        v = confirm(who, cid, v)
    assert v["state"] == "ACCEPTED", v
    return v


def june_may(fx, cid, periods=(JM_FIRST, JM_2027)):
    return full(fx, cid, fiscal=fiscal(periods, fye=(5, 31), first=2026))


def rows(cid, withdrawn=False):
    return super_sql("SELECT label, start_date::text, end_date::text, kind, status, reason, settings_version_no "
                     "FROM tfai_fiscal_period WHERE company_id = %s AND (%s OR status <> 'WITHDRAWN') "
                     "ORDER BY start_date, created_at", [cid, withdrawn])


def listed(who, cid, **kw):
    return ok(who, "fiscal_period_list", company_id=cid, **kw)


def period_of(who, cid, date):
    p = listed(who, cid, date=date)["period_of_date"]
    return None if p is None else p["label"]


def as_role(role, sql, params=None):
    """A superuser connection that switches to a database role for one statement."""
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        conn.execute(f"SET ROLE {role}" if role in ("tfai_svc", "tfai_app") else "RESET ROLE")
        cur = conn.execute(sql, params)
        return cur.fetchall() if cur.description else None


def sql_error(sql, params, role=None):
    with pytest.raises(psycopg.Error) as e:
        if role is None:
            super_sql(sql, params)
        else:
            as_role(role, sql, params)
    return e.value


# ---------------------------------------------------------------- TAX-002, YIN-009
@pytest.mark.req("TAX-002")
@pytest.mark.req("YIN-009")
def test_a_june_to_may_company_with_a_short_first_year_and_a_december_company_keep_their_own_periods(users):
    u = users["u"]
    a = new_company(users)
    v = submit(u["OWNER-A"], a, june_may(users, a))["settings"]
    assert v["state"] == "PENDING_CONFIRMATION" and rows(a) == []  # a pending version is never used
    v = confirm(u["OWNER-A"], a, v)
    no = v["version_no"]
    assert rows(a) == [("FY2026-05-31", "2025-09-15", "2026-05-31", "SHORT", "OPEN", "FIRST_YEAR", no),
                       ("FY2027-05-31", "2026-06-01", "2027-05-31", "REGULAR", "OPEN", "REGULAR", no)]
    got = listed(u["USER-A"], a)["periods"]
    assert [(p["label"], p["days"], p["reason"]) for p in got] == [("FY2026-05-31", 259, "FIRST_YEAR"),
                                                                    ("FY2027-05-31", 365, "REGULAR")]
    # attribution by the fact's own date: June 1 never belongs to the year that ends May 31
    assert period_of(u["OWNER-A"], a, "2026-05-31") == "FY2026-05-31"
    assert period_of(u["OWNER-A"], a, "2026-06-01") == "FY2027-05-31"
    assert period_of(u["OWNER-A"], a, "2025-09-14") is None  # before the first period
    # a second company in the same installation with a December 31 year end keeps its own periods
    b = new_company(users)
    accept(u["OWNER-A"], b, full(users, b))
    assert [r[0] for r in rows(b)] == ["FY2025-12-31", "FY2026-12-31"]
    assert period_of(u["OWNER-A"], b, "2026-06-01") == "FY2026-12-31"
    assert rows(a)[1][0] == "FY2027-05-31"  # unchanged by the other company
    # the derivation is audited with the settings version it came from
    det = super_sql("SELECT detail FROM tfai_audit_event WHERE action = 'FISCAL_PERIODS_DERIVED' AND company_id = %s",
                    [a])
    assert len(det) == 1 and det[0][0]["created"] == ["FY2026-05-31", "FY2027-05-31"]
    assert det[0][0]["settings_version_no"] == no


@pytest.mark.req("TAX-002")
def test_a_june_statement_in_a_folder_named_2025_is_attributed_by_its_own_dates(users):
    """The folder name is not an input of attribution: only dates are. A set of dates in one period gives that
    period; a date outside every period is E-PERIOD-NONE; dates in two periods are E-CROSS-PERIOD (FU-5)."""
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    # a June 2026 statement found under "2025/" in the custody tree: its period is the one of its own dates
    june = ["2026-06-01", "2026-06-15", "2026-06-30"]
    assert super_sql("SELECT (tfai_fiscal_period_require(%s, %s::date[])).label", [a, june]) == [("FY2026-12-31",)]
    e = sql_error("SELECT tfai_fiscal_period_require(%s, %s::date[])", [a, ["2026-12-31", "2027-01-02"]])
    assert str(e.diag.message_primary) == "E-PERIOD-NONE" and json.loads(e.diag.message_detail) == {"date": "2027-01-02"}
    e = sql_error("SELECT tfai_fiscal_period_require(%s, %s::date[])", [a, ["2025-12-31", "2026-01-01"]])
    assert str(e.diag.message_primary) == "E-CROSS-PERIOD"
    assert json.loads(e.diag.message_detail) == {"periods": ["FY2025-12-31", "FY2026-12-31"], "date": "2026-01-01"}
    e = sql_error("SELECT tfai_fiscal_period_require(%s, %s::date[])", [a, []])
    assert str(e.diag.message_primary) == "E-INPUT"


@pytest.mark.req("TAX-002")
def test_a_changed_year_end_is_recorded_with_its_reason_and_a_dropped_period_is_withdrawn_not_deleted(users):
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    first = super_sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND start_date = '2026-01-01'", [a])
    # the year end moves to June 30: 2026 becomes a short year, the next year ends June 30, 2027
    short = {"F-052": "2026-01-01", "F-053": "2026-06-30", "F-054": "SHORT", "F-056": "OPEN"}
    nxt = {"F-052": "2026-07-01", "F-053": "2027-06-30", "F-054": "REGULAR", "F-056": "OPEN"}
    v2 = accept(u["OWNER-A"], a, full(users, a, fiscal=fiscal((Y2025, short, nxt), fye=(6, 30), first=2025)))
    assert [r[:6] for r in rows(a)] == [
        ("FY2025-12-31", "2025-01-01", "2025-12-31", "REGULAR", "FINALIZED", "REGULAR"),
        ("FY2026-06-30", "2026-01-01", "2026-06-30", "SHORT", "OPEN", "YEAR_END_CHANGE"),
        ("FY2027-06-30", "2026-07-01", "2027-06-30", "REGULAR", "OPEN", "REGULAR")]
    # the period keeps its identity (its start date): same row, new end, label and settings version
    assert super_sql("SELECT id, settings_version_no FROM tfai_fiscal_period WHERE company_id = %s "
                     "AND start_date = '2026-01-01'", [a]) == [(first[0][0], v2["version_no"])]
    assert period_of(u["OWNER-A"], a, "2026-07-01") == "FY2027-06-30"
    # the last period is dropped from the settings: its row is WITHDRAWN and kept
    accept(u["OWNER-A"], a, full(users, a, fiscal=fiscal((Y2025, short), fye=(6, 30), first=2025)))
    assert [r[0] for r in rows(a)] == ["FY2025-12-31", "FY2026-06-30"]
    assert [(r[0], r[4]) for r in rows(a, withdrawn=True)][-1] == ("FY2027-06-30", "WITHDRAWN")
    assert period_of(u["OWNER-A"], a, "2026-07-01") is None
    got = listed(u["OWNER-A"], a, include_withdrawn=True)["periods"]
    assert [(p["label"], p["status"], p["withdrawn_at"] is not None) for p in got][-1] == ("FY2027-06-30", "WITHDRAWN",
                                                                                         True)
    # listed again later: a new row, the withdrawn one stays as it was
    accept(u["OWNER-A"], a, full(users, a, fiscal=fiscal((Y2025, short, nxt), fye=(6, 30), first=2025)))
    assert [(r[0], r[4]) for r in rows(a, withdrawn=True)] == [
        ("FY2025-12-31", "FINALIZED"), ("FY2026-06-30", "OPEN"), ("FY2027-06-30", "WITHDRAWN"),
        ("FY2027-06-30", "OPEN")]


@pytest.mark.req("TAX-002")
def test_overlapping_periods_are_refused_by_the_settings_and_by_the_exclusion_constraint(users):
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    bad = {"F-052": "2026-06-01", "F-053": "2027-05-31", "F-054": "SHORT", "F-056": "OPEN"}
    res = submit(u["OWNER-A"], a, full(users, a, fiscal=fiscal((Y2025, Y2026, bad))))
    assert (res["ok"], res["code"], res["rule"]) == (False, "E-FIELD-RULE", "F-052"), res
    # below the settings, the table itself refuses an overlap (exclusion constraint), whatever path wrote it
    no = rows(a)[0][6]
    e = sql_error("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, "
                  "settings_version_no) VALUES (%s, 'FY2027-05-31', '2026-06-01', '2027-05-31', 'SPECIAL', 'OPEN', "
                  "'SPECIAL', %s)", [a, no])
    assert e.sqlstate == "23P01" and "tfai_fiscal_period_no_overlap" in str(e)
    # a period longer than 53 weeks is refused too
    e = sql_error("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, "
                  "settings_version_no) VALUES (%s, 'FY2029-01-10', '2028-01-01', '2029-01-10', 'SPECIAL', 'OPEN', "
                  "'SPECIAL', %s)", [a, no])
    assert e.sqlstate == "23514"


@pytest.mark.req("TAX-002")
def test_a_finalized_period_is_locked(users):
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    # FINALIZED in the settings: the row is FINALIZED with its time, and a fact dated in it is refused
    fin = super_sql("SELECT status, finalized_at IS NOT NULL FROM tfai_fiscal_period WHERE company_id = %s "
                    "AND label = 'FY2025-12-31'", [a])
    assert fin == [("FINALIZED", True)]
    e = sql_error("SELECT tfai_fiscal_period_writable(%s, '2025-07-01')", [a])
    assert str(e.diag.message_primary) == "E-PERIOD-FINALIZED"
    assert json.loads(e.diag.message_detail) == {"period": "FY2025-12-31", "date": "2025-07-01"}
    super_sql("SELECT tfai_fiscal_period_writable(%s, '2026-07-01')", [a])  # OPEN: allowed
    # the settings refuse a change to it (WP-01), and the row refuses any change or delete
    moved = dict(Y2025, **{"F-054": "SPECIAL"})
    res = submit(u["OWNER-A"], a, full(users, a, fiscal=fiscal((moved, Y2026))))
    assert (res["ok"], res["code"]) == (False, "E-PERIOD-FINALIZED"), res
    for sql in ("UPDATE tfai_fiscal_period SET end_date = '2025-11-30', label = 'FY2025-11-30' "
                "WHERE company_id = %s AND label = 'FY2025-12-31'",
                "UPDATE tfai_fiscal_period SET status = 'OPEN', finalized_at = NULL "
                "WHERE company_id = %s AND label = 'FY2025-12-31'",
                "DELETE FROM tfai_fiscal_period WHERE company_id = %s AND label = 'FY2025-12-31'"):
        e = sql_error(sql, [a])
        assert str(e.diag.message_primary) == "E-IMMUTABLE", sql
    # a content that shows the FINALIZED period otherwise (a path that skipped the settings checks) leaves the row
    # as it is and says so
    acc = super_sql("SELECT content, version_no FROM tfai_settings_version WHERE company_id = %s AND state = 'ACCEPTED'",
                    [a])[0]
    c = acc[0]
    c["fiscal"]["periods"][0].update({"F-053": "2025-11-30", "F-056": "OPEN"})
    out = as_role("tfai_svc", "SELECT tfai_fiscal_period_sync(%s, %s::jsonb, %s)", [a, json.dumps(c), acc[1]])[0][0]
    assert out["kept_finalized"] == ["FY2025-12-31"] and out["withdrawn"] == [] and out["updated"] == []
    assert rows(a)[0][:5] == ("FY2025-12-31", "2025-01-01", "2025-12-31", "REGULAR", "FINALIZED")
    # an OPEN period that the settings finalize becomes FINALIZED and is then locked
    fin26 = dict(Y2026, **{"F-056": "FINALIZED"})
    accept(u["OWNER-A"], a, full(users, a, fiscal=fiscal((Y2025, fin26))))
    assert [r[4] for r in rows(a)] == ["FINALIZED", "FINALIZED"]
    e = sql_error("SELECT tfai_fiscal_period_writable(%s, '2026-07-01')", [a])
    assert str(e.diag.message_primary) == "E-PERIOD-FINALIZED"


@pytest.mark.req("TAX-002")
def test_the_list_tool_checks_its_input_and_shows_only_the_selected_company(users):
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    assert code(u["OWNER-A"], "fiscal_period_list", company_id=a, date="2026-13-01") == "E-INPUT"
    assert code(u["OWNER-A"], "fiscal_period_list", company_id=a, include_withdrawn="yes") == "E-INPUT"
    assert listed(u["OWNER-A"], a, date="2026-02-28")["period_of_date"]["label"] == "FY2026-12-31"
    # another user's company: nothing is shown
    res = call(u["OWNER-B"], "fiscal_period_list", company_id=a)
    assert res["ok"] is False, res
    b = new_company(users, "OWNER-B")
    assert listed(u["OWNER-B"], b)["periods"] == []  # no accepted settings yet: no periods
    # the runtime role has no grant on the table (only the K3 functions read it)
    e = sql_error("SELECT count(*) FROM tfai_fiscal_period", None, role="tfai_app")
    assert e.sqlstate == "42501"


@pytest.mark.req("YIN-009")
def test_the_r0_profile_tool_also_derives_the_periods(users):
    """profile_set (kept from R0) writes an ACCEPTED settings version: the periods follow it like any other."""
    u = users["u"]
    a = new_company(users)
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="05-31", fiscal_period_start="2026-06-01",
           functional_currency="CAD")
    got = [(r[0], r[1], r[2], r[4]) for r in rows(a)]
    assert got == [("FY2027-05-31", "2026-06-01", "2027-05-31", "OPEN")], got
