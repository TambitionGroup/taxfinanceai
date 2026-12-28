"""TFAI-DEC-NEXT-002, step 3 of the next version, K3: the identity, the name and the state of a fiscal year (banking 0050; TFAI-NVR-002 R-099, R-100,
R-102, R-103, R-162, R-181, R-196). A year is called by the calendar year in which it begins, "2025-2" when a second one begins in it; reports, folders and returns belong
to the year itself, so that a corrected first day changes names only. Nobody marks a year as reviewed while something of it is open; a later change
makes the review out of date; a filed year still takes work with a reason, a closed one takes none; a reopened one makes the reports before it out of
date. Isolated synthetic instances; every expected amount is worked out here by hand. Synthetic data only."""
import json

import psycopg
import pytest

from .b19_world import Books
from .h2 import fid
from .step5_world import no_papers
from .test_wp02_intake import company
from .test_wp04_periods import accept, june_may, listed
from .test_wp01_settings import new_company, users  # noqa: F401
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp06_cpa import pdf_reading, record
from .test_wp12_desk import ack, drain, folders, make, nxt, nxt_output, order, place, written
from .test_wp13_invoices import export, refused, web
from .test_wp15_registers import put
from .test_wui_folders import _functions, _head

ROOTS = ("40-CPA-Worksheets", "50-Corp-Reports", "90-Archive")
Y31, Y32 = ("2031-06-01", "2032-05-31", "REGULAR"), ("2032-06-01", "2033-05-31", "REGULAR")
LOCK = "INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, %s, %s, 'LOCK', 'Synthetic', '{}', %s, now())"
LATE = ("2032-01-10", "2032-05-31", "SHORT")  # the same first year, when the company turns out to be younger


def no(w, q, *a):
    """What a statement of the database is refused with."""
    with pytest.raises(psycopg.Error) as e:
        w["inst"].sql(q, a)
    return e.value.diag.message_primary


def sync(w, co, *years):
    """The years as an accepted settings version lists them; what followed from it."""
    periods = [{"F-052": a, "F-053": b, "F-054": k, "F-056": "OPEN"} for a, b, k in years]
    return w["inst"].sql("SELECT tfai_fiscal_period_sync(%s, %s::jsonb, 1)", [co["cid"], json.dumps({"fiscal": {"periods": periods}})])[0][0]


def years(w, co):
    return w["inst"].sql("SELECT id::text, year_name, start_date::text, end_date::text FROM tfai_fiscal_period WHERE company_id = %s AND status <> 'WITHDRAWN' ORDER BY start_date", [co["cid"]])


def tree(w, co):
    """The folders of the years: path -> the folder in Drive."""
    return dict(w["inst"].sql("SELECT path, folder_id FROM tfai_drive_folder WHERE company_id = %s AND path ~ '/20[0-9]{2}' ORDER BY path", [co["cid"]]))


def reports(w, co):
    return w["inst"].sql("SELECT o.version_no, o.name, o.folder, o.year_name, f.end_date::text, o.state FROM tfai_output o JOIN tfai_fiscal_period f ON f.id = o.period_id WHERE o.company_id = %s ORDER BY f.end_date, o.version_no", [co["cid"]])


def moved(w):
    """The agent gives every folder the name it should have; the orders it got."""
    out, w["order"] = [], None
    for _ in range(5):
        n = nxt(w)
        w["order"], m = n["output"] or w["order"], n["moves"]  # an answer without a new folder may already hand out the next report
        if not m:
            return out
        out += m
        ack(w, folders=[{k: f[k] for k in ("company_id", "path", "parent_id", "folder_id")} for f in m])
    raise AssertionError("the folders never end")


# ---------------------------------------------------------------- 1. names
# R-162 (5.22)
def test_a_year_is_called_by_the_calendar_year_in_which_it_begins(users):  # noqa: F811
    who = users["u"]["OWNER-A"]
    a = new_company(users)
    accept(who, a, june_may(users, a))
    p = {x["end"]: x for x in listed(who, a)["periods"]}
    assert [(p[e]["name"], p[e]["year"]) for e in ("2026-05-31", "2027-05-31")] == [("2025", 2025), ("2026", 2026)]


@pytest.fixture(scope="module")
def nw(tmp_path_factory, bootstrapped):
    """A company with two years, June to May, their folders in Drive, and one report in the first of them."""
    w = make(tmp_path_factory.mktemp("year-names"), "yrn")
    co = w["co"] = w["cos"]["A"] = company(w["inst"], "A")
    co["home"] = fid("homeA")
    place(w, co)
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:  # the version of the settings that the years come from
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_settings_version (company_id, version_no, state, content, content_sha256, material_sha256, origin, superseded_at) "
                  "VALUES (%s, 1, 'SUPERSEDED', '{}', encode(sha256('{}'), 'hex'), repeat('0', 64), 'SYNTHETIC', now())", [co["cid"]])
    sync(w, co, Y31, Y32)
    folders(w)
    assert order(w, co, fiscal_year=2031)["name"] == "17 Missing documents 2031 v1"
    assert ack(w, output=written(nxt_output(w)))["state"] == "WRITTEN"
    drain(w)
    return w


# R-181 (14.9)
def test_a_corrected_first_day_changes_names_and_folders_and_nothing_that_belongs_to_the_year(nw):
    w, co = nw, nw["co"]
    inst = w["inst"]
    was, there, wrote = years(w, co), tree(w, co), reports(w, co)
    assert [x[1] for x in was] == ["2031", "2032"] and set(there) == {f"{r}/{y}" for r in ROOTS for y in (2031, 2032)}
    done = sync(w, co, LATE, Y32)
    assert (done["withdrawn"], done["created"], done["updated"]) == ([], [], ["FY2032-05-31"])
    # the same two years: the second one that begins in 2032 is "2032-2"
    now = years(w, co)
    assert [(x[0], x[1]) for x in now] == [(was[0][0], "2032"), (was[1][0], "2032-2")] and now[0][2] == "2032-01-10"
    assert tree(w, co) == {p.replace("/2032", "/2032-2").replace("/2031", "/2032"): f for p, f in there.items()}
    # the list before and after is on record, one entry for each main folder
    log = dict(inst.sql("SELECT source_ref, text FROM tfai_event_log WHERE company_id = %s AND code = 'YEAR_FOLDERS_RENAMED'", [co["cid"]]))
    assert set(log) == {f"folders:{r}" for r in ROOTS}
    assert "50-Corp-Reports/2031 is now 50-Corp-Reports/2032; 50-Corp-Reports/2032 is now 50-Corp-Reports/2032-2" in log["folders:50-Corp-Reports"]
    # Drive follows: the same folders under their new names, each named once
    m = moved(w)
    assert sorted((x["path"], x["name"], x["folder_id"]) for x in m) == sorted((p, p.split("/")[1], f) for p, f in tree(w, co).items())
    assert nxt(w)["folders"] == [] and moved(w) == []
    # the report belongs to its year; the file that is written keeps its name
    assert reports(w, co) == [(1, wrote[0][1], "50-Corp-Reports/2032", "2032", "2032-05-31", "WRITTEN")]
    # the next one is the second version of the same report, and the first goes to the archive of the year
    ask = lambda **p: inst.call(co["owner"], "output_request", company_id=co["cid"], report="MISSING_DOCUMENTS", **p)  # noqa: E731
    assert ask(fiscal_year=2032)["code"] == ask(fiscal_year=2031)["code"] == "E-OUTPUT-YEAR"  # two years begin in 2032, none in 2031
    r = ask(period_end="2032-05-31")
    assert (r["name"], r["version"], r["folder"], r["fiscal_year"], r["year_name"]) == ("17 Missing documents 2032 v2", 2, "50-Corp-Reports/2032", 2032, "2032"), r
    o = nxt_output(w)
    assert (o["archive"]["path"], len(o["archive"]["files"])) == ("90-Archive/2032", 2)
    ack(w, output=written(o, archived=[{"file_id": f["file_id"], "state": "MOVED"} for f in o["archive"]["files"]]))
    two = ask(fiscal_year=2032, period_end="2033-05-31")
    assert (two["name"], two["version"], two["folder"]) == ("17 Missing documents 2032-2 v1", 1, "50-Corp-Reports/2032-2"), two
    # corrected back: the old names, and the order that waits goes along
    sync(w, co, Y31, Y32)
    assert [(x[0], x[1]) for x in years(w, co)] == [(was[0][0], "2031"), (was[1][0], "2032")] and tree(w, co) == there
    assert [(x[0], x[1], x[2], x[5]) for x in reports(w, co)] == [(1, "17 Missing documents 2031 v1", "50-Corp-Reports/2031", "SUPERSEDED"), (2, "17 Missing documents 2032 v2", "50-Corp-Reports/2031", "WRITTEN"),
                                                                  (1, "17 Missing documents 2032 v1", "50-Corp-Reports/2032", "REQUESTED")]
    moved(w)
    ack(w, output=written(w["order"] or nxt_output(w)))


# R-181
def test_the_first_day_of_a_closed_year_stays(nw):
    w, co = nw, nw["co"]
    w["inst"].sql(LOCK, [co["cid"], "2031-06-01", "2032-05-31", co["owner"]["id"]])
    periods = json.dumps({"fiscal": {"periods": [{"F-052": a, "F-053": b, "F-054": k, "F-056": "OPEN"} for a, b, k in (LATE, Y32)]}})
    assert no(w, "SELECT tfai_fiscal_period_sync(%s, %s::jsonb, 1)", co["cid"], periods) == "E-YEAR-LOCKED"
    assert [x[1] for x in years(w, co)] == ["2031", "2032"]
    w["inst"].sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [co["cid"]])


# R-162 (5.22)
def test_a_recorded_return_names_its_year_by_the_last_day(nw):
    w, co = nw, nw["co"]
    inst = w["inst"]
    say = lambda **v: inst.web_call(co["owner"], "register_set", company_id=co["cid"], entries=[{"kind": "RETURN", "values": {"state": "PREPARED", **v}}])  # noqa: E731
    got = lambda r: inst.sql("SELECT content ->> 'year', content ->> 'year_end' FROM tfai_register_entry WHERE item_id = %s ORDER BY version_no DESC LIMIT 1", [r["entries"][0]["item_id"]])[0]  # noqa: E731
    assert got(say(type="T2", year="2031")) == ("2031", "2032-05-31")
    r = say(type="GST_HST", year="2031", year_end="2033-05-31")
    assert (r.get("code"), r.get("field"), r.get("rule")) == ("E-REGISTER-RULE", "year_end", "NOT_A_YEAR_END"), r
    assert got(say(type="T4", year="2031")) == ("2031", None)  # slips go by the calendar year
    sync(w, co, LATE, Y32)
    r = say(type="GST_HST", year="2032")
    assert (r.get("code"), r.get("field"), r.get("rule")) == ("E-REGISTER-RULE", "year_end", "PERIOD_NEEDED"), r
    assert got(say(type="GST_HST", year="2032", year_end="2033-05-31")) == ("2032", "2033-05-31")
    sync(w, co, Y31, Y32)
    moved(w)


# ---------------------------------------------------------------- 2. the update of a present installation, and its way back
# R-162 (5.22)
def test_the_update_renames_once_and_goes_back_with_the_old_names(nw):
    w, co = nw, nw["co"]
    inst, cid = w["inst"], co["cid"]
    state = lambda: (years(w, co), tree(w, co), reports(w, co), _functions(inst))  # noqa: E731
    here = state()
    inst.sql(LOCK, [cid, "2031-06-01", "2032-05-31", co["owner"]["id"]])
    asked = inst.call(co["owner"], "year_lock_set", company_id=cid, fiscal_year=2031, act="UNLOCK", note="Synthetic reason")
    assert asked.get("outcome") == "AWAITING_USER_CONFIRMATION", asked
    inst.sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [cid])
    decision = "SELECT state FROM tfai_user_decision WHERE id = %s"
    inst.manage("migrate", "--database", "operator", "banking", "0049_ledger_book")
    # before the update a year is called by the year in which it ends, and so are its folders, reports and returns
    assert _head(inst) == 63 and inst.sql("SELECT to_regclass('public.tfai_year_review') IS NULL") == [(True,)]
    there = tree(w, co)
    assert there == {p.replace("/2032", "/2033").replace("/2031", "/2032"): f for p, f in here[1].items()}
    assert set(inst.sql("SELECT fiscal_year, folder FROM tfai_output WHERE company_id = %s", [cid])) == {(2032, "50-Corp-Reports/2032"), (2033, "50-Corp-Reports/2033")}
    returns = "SELECT content ->> 'type', content ->> 'year', content ->> 'year_end' FROM tfai_register_entry WHERE company_id = %s AND kind = 'RETURN' ORDER BY id"
    assert inst.sql(returns, [cid]) == [("T2", "2032", None), ("T4", "2031", None), ("GST_HST", "2033", None)]
    assert inst.sql(decision, [asked["decision_id"]]) == [("DECLINED",)]  # its number would mean another year
    # the update: every record takes the name of its year; the same folders, files and versions
    inst.sql("DELETE FROM tfai_event_log WHERE code = 'YEAR_FOLDERS_RENAMED'")
    inst.manage("migrate", "--database", "operator")
    now = state()
    assert now[0] == here[0] and now[1] == here[1] and now[3] == here[3]
    assert [x[2:] for x in now[2]] == [x[2:] for x in here[2]]
    assert inst.sql(returns, [cid]) == [("T2", "2031", "2032-05-31"), ("T4", "2031", None), ("GST_HST", "2032", "2033-05-31")]
    assert inst.sql("SELECT count(*) FROM tfai_event_log WHERE company_id = %s AND code = 'YEAR_FOLDERS_RENAMED'", [cid]) == [(3,)]
    assert sorted(x["name"] for x in moved(w)) == ["2031"] * 3 + ["2032"] * 3
    # a review is a decision of a person: with one on record there is no way back
    inst.sql("INSERT INTO tfai_year_review (company_id, period_id, act, facts_sha256, shown, acted_by_id, acted_at) VALUES (%s, %s, 'REVIEWED', repeat('0', 64), '{}', %s, now())", [cid, here[0][0][0], co["owner"]["id"]])
    r = inst.manage("migrate", "--database", "operator", "banking", "0049_ledger_book", check=False)
    assert r.returncode != 0 and "E-YEAR-HISTORY" in r.stderr and _head(inst) == 64
    assert no(w, "UPDATE tfai_year_review SET note = 'x' WHERE company_id = %s", cid) == no(w, "DELETE FROM tfai_year_review WHERE company_id = %s", cid) == "E-IMMUTABLE"


# ---------------------------------------------------------------- 3. "Reviewed"
CHQ, USD = "1010 Chequing", "1060 US chequing"
START, END = "2025-12-01", "2025-12-31"
CHART = [("1010", "Chequing", "Cash and Bank", "1001"), ("1060", "US chequing", "Cash and Bank", "1001"), ("3500", "Common shares", "Equity", "3500"), ("5900", "Bank charges", "Operating Expense", "")]
JOURNAL = [("2025-11-01", CHQ, "1000.00"), ("2025-11-01", USD, "7.00"), ("2025-12-15", CHQ, "-20.00"), ("2025-12-16", USD, "-7.00")]  # against 3500 and 5900; 5.00 USD at 1.4000


@pytest.fixture(scope="module")
def rev(tmp_path_factory, bootstrapped):
    """A year of one month, December 2025, with a line in Canadian and one in US dollars and nothing done yet."""
    inst = world(tmp_path_factory, "rev", lines=False)
    bk = Books(inst, "REV")
    w = {"inst": inst, "bk": bk, "usd": new_account(bk, "6622", currency="USD", name="USD account")}
    with psycopg.connect(inst.super_url(), autocommit=False) as c:  # a year that Settings of this fixture do not hold
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) VALUES (%s, 'FY2025-12-31', %s, %s, 'SHORT', 'OPEN', 'FIRST_YEAR', 1, '2025')", [bk.cid, START, END])
    w["st"] = {}
    for name, acct, line, opening, closing in (("cad", bk.acct, ("2025-12-15", "MONTHLY FEE", "-20.00"), "1000.00", "980.00"), ("usd", w["usd"], ("2025-12-16", "USD FEE", "-5.00"), "5.00", "0.00")):
        _, st = csv_import(bk, acct, START, END, [line], opening, closing)
        assert st.get("balance_state") == "BALANCED", st
        w["st"][name] = st["statement_id"]
    rows = []
    for n, (day, account, amount) in enumerate(JOURNAL):
        v, other = float(amount), "3500 Common shares" if day < START else "5900 Bank charges"
        a, b = (f"{v:.2f}", "") if v > 0 else ("", f"{-v:.2f}")
        rows += [(f"E-{n}", f"J-{n}", day, account, a, b, "Fee"), (f"E-{n}", f"J-{n}", day, other, b, a, "Contra")]
    bk.snapshot(src=bk.snapshot_source(rows, start="2025-11-01")[0])
    rules(w)
    no_papers(inst)
    return w


def rules(w):
    w["inst"].dok(w["bk"].owner, "reconciliation_rules_set", company_id=w["bk"].cid, reason="Synthetic reconciliation rules",
                  rules={"tolerances": {"CAD": "0.01"}, "materiality": "100.00", "ledger_accounts": {w["bk"].acct: CHQ, w["usd"]: USD}, "fx_rates": []})


def state(w):
    return web(w, "year_review", fiscal_year=2025)


def codes(w):
    return [x["code"] for x in state(w)["missing_counts"]]


def press(w, act="REVIEWED", **p):
    return web(w, "year_review_set", fiscal_year=2025, act=act, **p)


def pressed_no(w, act="REVIEWED", **p):
    r = w["inst"].web_call(w["bk"].owner, "year_review_set", company_id=w["bk"].cid, fiscal_year=2025, act=act, **p)
    assert r.get("ok") is False, r
    return r


# R-099 (13.1, 13.9)
def test_a_year_with_something_open_is_not_reviewed_and_every_point_is_named(rev):
    w, bk = rev, rev["bk"]
    s = state(w)
    assert (s["stage"], s["review"], s["year_name"], s["period_start"], s["period_end"]) == ("OPEN", None, "2025", START, END)
    assert [(x["code"], x["count"]) for x in s["missing_counts"]] == [("LINES_UNCONFIRMED", 2), ("NO_LEDGER", 1), ("NOT_RECONCILED", 1), ("INVOICES_NOT_CHECKED", 2), ("NO_TRIAL_BALANCE", 1), ("RATE_FETCHING", 1)], s["missing"]
    points = {x["code"]: x for x in s["missing"]}
    # each point leads to what is missing: the statement, the amount without a rate
    assert {x["statement_id"] for x in s["missing"] if x["code"] == "LINES_UNCONFIRMED"} == set(w["st"].values())
    assert (points["RATE_FETCHING"]["day"], points["RATE_FETCHING"]["currency"], points["RATE_FETCHING"]["amount_minor"]) == ("2025-12-16", "USD", 500)
    r = pressed_no(w)
    assert (r["code"], r["items"]) == ("E-REVIEW-OPEN", s["missing_counts"]), r
    assert state(w)["stage"] == "OPEN" and not w["inst"].sql("SELECT 1 FROM tfai_year_review WHERE company_id = %s", [bk.cid])
    # the list of the years says the same; an unknown year or press is refused
    assert [(y["year_name"], y["stage"]) for y in web(w, "year_review")["years"]] == [("2026", "OPEN"), ("2025", "OPEN")]
    assert refused(w, "year_review", fiscal_year=2024)[0] == "E-OUTPUT-YEAR" and refused(w, "year_review_set", fiscal_year=2025, act="DONE") == ("E-INPUT", "act")


def confirm_lines(w):
    marks = {}
    for x in web(w, "line_confirm_list", **{"from": START, "to": END})["lines"]:
        marks.setdefault(x["statement_id"], []).append(x["mark"])
    return web(w, "line_confirm", statements=[{"statement_id": s, "lines": " ".join(v)} for s, v in marks.items()])


# R-196 (13.10), R-099
def test_the_points_go_one_after_the_other_and_an_old_rate_is_listed_and_accepted(rev):
    w, bk, inst = rev, rev["bk"], rev["inst"]
    # confirmed, and still nobody has said what the lines are for
    assert confirm_lines(w)["lines"] == 2
    assert [(x["code"], x["text"]) for x in state(w)["missing"] if x["code"].startswith("LINE")] == [("LINE_NEEDS_ANSWER", "MONTHLY FEE"), ("LINE_NEEDS_ANSWER", "USD FEE")]
    assert "LINE_NEEDS_ANSWER" in [x["code"] for x in pressed_no(w)["items"]]
    for (line,) in inst.sql("SELECT id::text FROM tfai_txn_line WHERE company_id = %s", [bk.cid]):
        inst.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=line, reason="Fee of the bank", **{"class": "OPERATING_EXPENSE"})
    assert "LINE_NEEDS_ANSWER" not in codes(w)
    # a rate 26 days older than the line: used, and listed
    inst.bank_rates(("USD", "2025-11-20", "1.4000"), ("USD", "2025-12-17", "1.4100"))
    s = state(w)
    assert not {"RATE_MISSING", "RATE_FETCHING"} & {x["code"] for x in s["missing"]}
    assert [(x["day"], x["currency"], x["amount_minor"], x["value_minor"], x["rate_date"]) for x in s["old_rates"]] == [("2025-12-16", "USD", 500, 700, "2025-11-20")]
    assert {"NOT_RECONCILED", "NO_LEDGER"} <= set(codes(w))
    # the reports of the ledger: one account has no code
    export(w, f"Chart of Accounts\nExported {END}\nAccount Number,Account Name,Type,Status,GIFI\n" + "".join(f"{c},{n},{t},Active,{g}\n" for c, n, t, g in CHART), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"})
    export(w, f"Synthetic\nAccount Transactions (General Ledger)\nDate Range: {START} to {END}\n\nAccount Number,Date,Description,Debit,Credit\n1010,2025-12-15,Fee,,20.00\n1060,2025-12-16,Fee,,7.00\n5900,2025-12-15,Fee,20.00,\n5900,2025-12-16,Fee,7.00,\n",
           "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})
    trial(w, fee="27.00")
    assert [(x["code"], x.get("account")) for x in state(w)["missing"] if x["code"] in ("NO_TRIAL_BALANCE", "ACCOUNT_WITHOUT_CODE")] == [("ACCOUNT_WITHOUT_CODE", "5900 Bank charges")]
    inst.dok(bk.owner, "coa_gifi_set", company_id=bk.cid, account_code="5900", gifi_code="8710", reason="Synthetic code")
    # the year is compared with its ledger, the invoices with it
    done = web(w, "reconcile_year", fiscal_year=2025)
    assert (done["open_differences"], done["counts"]["BANK"], done["counts"]["BALANCE"]) == (0, {"n": 2, "groups": {"AGREES": 2}}, {"n": 2, "groups": {"AGREES": 2}}), done
    assert state(w)["missing"] == []


def trial(w, fee):
    """The trial balance of the last day; chequing takes the difference."""
    v = {"1010": 1007.0 - float(fee), "3500": -1007.0, "5900": float(fee)}
    names = {c: n for c, n, *_ in CHART}
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{f'{x:.2f}' if x > 0 else ''},{f'{-x:.2f}' if x < 0 else ''}\n" for c, x in v.items())
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), f"trial balance {fee}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    w["inst"].ok(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=END, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})


# R-100 (13.4), R-099
def test_a_review_holds_until_something_changes_and_is_taken_back_with_a_reason(rev):
    w, bk, inst = rev, rev["bk"], rev["inst"]
    # an AI can only propose it; the person confirms the card
    r = inst.call(bk.owner, "year_review_set", company_id=bk.cid, fiscal_year=2025, act="REVIEWED")
    assert r.get("outcome") == "AWAITING_USER_CONFIRMATION" and state(w)["stage"] == "OPEN", r
    done = inst.web_call(bk.owner, "decision_confirm", company_id=bk.cid, decision_id=r["decision_id"], decision_sha256=r["decision_sha256"])
    assert done["ok"] and done["stage"] == "REVIEWED", done
    s = state(w)
    assert (s["stage"], s["review"]["out_of_date"], s["history"][0]["act"], s["history"][0]["old_rates"]) == ("REVIEWED", False, "REVIEWED", 1)
    assert pressed_no(w)["code"] == "E-REVIEW-DONE"
    # other work leaves it as it is; a figure of the year does not
    inst.ok(bk.owner, "log_add", company_id=bk.cid, kind="EVENT", text="Synthetic")
    assert state(w)["stage"] == "REVIEWED"
    trial(w, fee="28.00")
    s = state(w)
    assert (s["stage"], s["review"]["out_of_date"]) == ("OPEN", True)
    assert [(y["year_name"], y["stage"]) for y in web(w, "year_review")["years"]] == [("2026", "OPEN"), ("2025", "OPEN")]
    # the ledger changed after the reconciliation too: it runs again, and the dollar between the bank and the ledger gets its reason
    assert [(x["code"], x["reason"]) for x in s["missing"]] == [("NOT_RECONCILED", "OUT_OF_DATE")]
    assert web(w, "reconcile_year", fiscal_year=2025)["open_differences"] == 1
    assert [(x["code"], x["reason"], x["count"]) for x in state(w)["missing"]] == [("NOT_RECONCILED", "DIFFERENCES", 1)]
    key, = [x["key"] for x in web(w, "reconcile_list", fiscal_year=2025)["items"]]
    assert web(w, "difference_explain", fiscal_year=2025, keys=[key], reason_code="OTHER", reason="Synthetic: a dollar of the bank")["open_differences"] == 0
    assert press(w, note="Looked at again")["stage"] == "REVIEWED"
    assert pressed_no(w, "WITHDRAWN")["code"].startswith("E-INPUT")
    s = press(w, "WITHDRAWN", note="One receipt is missing")
    assert (s["stage"], s["review"], [h["act"] for h in s["history"]]) == ("OPEN", None, ["WITHDRAWN", "REVIEWED", "REVIEWED"])
    assert pressed_no(w, "WITHDRAWN", note="Again")["code"] == "E-REVIEW-NONE"
    assert press(w)["stage"] == "REVIEWED"
    log = [x[0] for x in inst.sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND text LIKE '%%eview%%' ORDER BY id", [bk.cid])]
    assert log[-4:] == ["Fiscal year 2025 reviewed.", "Fiscal year 2025 reviewed.", "The review of fiscal year 2025 was taken back: One receipt is missing.", "Fiscal year 2025 reviewed."], log


# R-100, R-103 (13.3, 13.4, 13.7)
def test_a_filed_year_takes_an_entry_a_closed_one_nothing_and_a_reopened_one_marks_the_reports(rev):
    w, bk, inst = rev, rev["bk"], rev["inst"]
    old = web(w, "output_request", report="TRIAL_BALANCE", fiscal_year=2025)
    put(w, "RETURN", type="T2", year="2025", state="FILED_BY_CPA", filed="2026-05-01")
    assert state(w)["stage"] == "FILED"
    w["src"], w["rec"] = pdf_reading(bk, [("aje_1.date", END), ("aje_1.description", "Accrued fee"), ("aje_1.line.1.account_code", "5900"), ("aje_1.line.1.debit", "3.00"), ("aje_1.line.2.account_code", "3500"), ("aje_1.line.2.credit", "3.00"),
                                          ("aje_2.date", END), ("aje_2.description", "Late fee"), ("aje_2.line.1.account_code", "5900"), ("aje_2.line.1.debit", "4.00"), ("aje_2.line.2.account_code", "3500"), ("aje_2.line.2.credit", "4.00")], kind="OTHER", label="cpa-entries")
    r = record(w, locator="aje_1", kind="BOOK")  # the return is filed: work goes on, but not without a reason
    assert (r["code"], r["field"], r["year"], r["period_end"], r["allowed"][-2:], r["items"]) == ("E-REASON-MISSING", "reason_code", 2025, END, ["CRA_NOTICE", "OTHER"], []), r
    r = record(w, locator="aje_1", kind="BOOK", reason_code="CPA_ENTRY")
    assert r["ok"] and r["filed"] == [{"fiscal_year": 2025, "year_name": "2025", "period_end": END, "lines_recorded": False, "lines": []}], r
    lock = lambda act: inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, %s, %s, %s, 'Synthetic', '{}', %s, now())", [bk.cid, START, END, act, bk.owner["id"]])  # noqa: E731
    lock("LOCK")
    assert state(w)["stage"] == "CLOSED"
    r = record(w, locator="aje_2", kind="BOOK")
    assert (r["code"], r["fiscal_year"], r["period_end"]) == ("E-YEAR-LOCKED", 2025, END), r
    assert pressed_no(w)["code"] == "E-YEAR-LOCKED"
    mine = lambda: {x["output_id"]: x.get("out_of_date", False) for x in web(w, "output_list", fiscal_year=2025)["versions"]}  # noqa: E731
    assert mine()[old["output_id"]] is False
    lock("UNLOCK")
    assert state(w)["stage"] == "FILED" and mine()[old["output_id"]] is True
    assert record(w, locator="aje_2", kind="BOOK", reason_code="CPA_ENTRY")["ok"]  # the return is still filed
    new = web(w, "output_request", report="TRIAL_BALANCE", fiscal_year=2025)
    assert mine()[new["output_id"]] is False


# R-102 (13.8)
def test_a_closed_year_shows_its_registers_as_they_were(rev):
    w, bk, inst = rev, rev["bk"], rev["inst"]
    act = lambda x: inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, %s, %s, %s, 'Synthetic', '{}', %s, now())", [bk.cid, START, END, x, bk.owner["id"]])  # noqa: E731
    shown = lambda year: {e["item_id"]: (e["version_no"], e["values"].get("disposed"), e.get("later", False)) for e in web(w, "register_list", fiscal_year=year)["entries"] if e["kind"] == "ASSET"}  # noqa: E731
    desk = put(w, "ASSET", name="Desk", category="FURNITURE", how="PURCHASE", acquired="2025-12-05", cost="1000.00", method="NONE")
    assert shown(2025) == shown(2026) == {desk: (1, None, False)}
    act("LOCK")
    # the desk is sold in the year after, and a lamp is bought there: the closed year shows neither
    put(w, "ASSET", item=desk, reason="Sold to a neighbour", disposed="2026-02-01", disposal="SOLD", proceeds="300.00")
    lamp = put(w, "ASSET", name="Lamp", category="FURNITURE", how="PURCHASE", acquired="2026-03-01", cost="80.00", method="NONE")
    assert shown(2025) == {desk: (1, None, True)} and shown(2026) == {desk: (2, "2026-02-01", False), lamp: (1, None, False)}
    # what counts in the closed year stays, whoever asks
    r = inst.web_call(bk.owner, "register_set", company_id=bk.cid, entries=[{"item_id": desk, "values": {"cost": "900.00"}, "reason": "Another cost"}])
    assert (r["ok"], r["code"], r["period_end"]) == (False, "E-YEAR-LOCKED", END), r
    # opened again, the year follows the register
    act("UNLOCK")
    assert shown(2025) == {desk: (2, "2026-02-01", False), lamp: (1, None, False)}
