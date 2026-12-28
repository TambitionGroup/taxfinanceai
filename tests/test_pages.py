"""TFAI-DEC-NEXT-002, step 3 of the next version, K3: one request for a page, and the one switch for the fiscal year (banking 0051; TFAI-NVR-002 R-017, R-030,
R-033, R-034, R-035, R-043, R-103). A page names its reads; the database answers them in one call, each with the checks of a call of its own, for the
year of the switch and with what waits in every year. A client gets the years too, is counted once for a page, and a page that asks again by itself is
not counted at all. A decision card names the files it acts on. A year whose return is filed takes a file with a reason, a closed one takes none.
Isolated synthetic instances; synthetic data only."""
import json
from datetime import timedelta

import psycopg

from .h2 import fid
from .test_r1c_clients import T0, client, clock, cpa, cpa_no, cw, did, entry, fresh, look, use  # noqa: F401
from .test_wp02_intake import CSV, company, files, ok
from .test_wp12_desk import year
from .test_wp15_registers import put
from .test_wui_folders import _functions, _head

SPAN = "INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) VALUES (%s, %s, %s, %s, 'SHORT', 'OPEN', 'REGULAR', 1, %s)"
LIST = {"name": "list", "tool": "invoice_documents", "year": "LIST"}
ONE = {"name": "one", "tool": "check_list", "year": "FY"}
END = {"name": "end", "tool": "check_list", "year": "END"}
PAY = {"name": "pay", "tool": "payroll_status", "year": "PAY"}
FILES = {"name": "files", "tool": "inbox_list", "input": {"state": "WAITING"}, "year": "FOLDER"}


def page(w, who, *reads, **p):
    """The one request of a page, in the session of a client or of the Owner."""
    for again in (False, True):
        s = who if "token" in who else w["inst"].web_session(who, fresh=again)
        with psycopg.connect(w["inst"].app_dsn(), autocommit=True) as c:
            r = c.execute("SELECT tfai_web_page(%s::jsonb, %s, %s::jsonb)", [s["binding"], s["token"], json.dumps({"reads": list(reads), **p}, default=str)]).fetchone()[0]
        if r.get("code") != "E-WEB-SESSION" or "token" in who:
            break
    return r


def asked(r):
    """What each read was asked, without the company."""
    return {x["name"]: {k: v for k, v in x["input"].items() if k != "company_id"} for x in r["results"]}


def short(w, co, name, start, end):
    """A fiscal year of less than twelve months, as the settings make one."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute(SPAN, [co["cid"], f"FY{end}", start, end, name])


# R-030, R-033, R-034 (5.3)
def test_a_page_asks_once_and_every_read_takes_the_chosen_year(cw):  # noqa: F811
    w, a = cw, cw["cos"]["A"]
    year(w, a, 2025)
    r = did(page(w, a["owner"], {"name": "todo", "tool": "todo_list"}, LIST, ONE, END, PAY, FILES, company=a["cid"]))
    assert [x["name"] for x in r["results"]] == ["todo", "list", "one", "end", "pay", "files"] and {x["input"]["company_id"] for x in r["results"]} == {a["cid"]}
    # nothing chosen: the year of today, 18 December 2026
    this, last = {"fiscal_year": 2026, "period_end": "2027-05-31"}, {"fiscal_year": 2025, "period_end": "2026-05-31"}
    assert (r["year"]["name"], r["all"], r["company"]["company_id"], r["client"]) == ("2026", False, a["cid"], False)
    assert asked(r) == {"todo": {}, "list": this, "one": this, "end": {"period_end": "2027-05-31"}, "pay": {"year": 2026, "period_end": "2027-05-31"}, "files": {"state": "WAITING", "year": "2026"}}
    by = {x["name"]: x["result"] for x in r["results"]}
    assert by["todo"]["ok"] and by["list"]["ok"] and by["one"]["ok"] and by["files"]["ok"], by
    # the answer of a read is the answer of the same call made alone
    assert by["files"] == use_alone(w, a, "inbox_list", state="WAITING", year="2026") and by["one"] == use_alone(w, a, "check_list", **this)
    assert [(y["name"], y["start"], y["end"], y["present"], y["closed"], y["filed"]) for y in r["years"]] == [("2025", "2025-06-01", "2026-05-31", False, False, False), ("2026", "2026-06-01", "2027-05-31", True, False, False)]
    # a chosen one, for every read of the page
    r = did(page(w, a["owner"], LIST, ONE, FILES, company=a["cid"], year="2025"))
    assert r["year"]["name"] == "2025" and asked(r) == {"list": last, "one": last, "files": {"state": "WAITING", "year": "2025"}}
    # "All": the lists hold all years, a page of one year shows the present one
    r = did(page(w, a["owner"], LIST, ONE, FILES, company=a["cid"], year="all"))
    assert (r["all"], r["year"]["name"]) == (True, "2026") and asked(r) == {"list": {}, "one": this, "files": {"state": "WAITING"}}
    # the browser keeps a choice for each company; the address of the page wins; a year that is not there is the present one
    kept = {a["cid"]: "2025", w["cos"]["B"]["cid"]: "all"}
    pick = lambda **p: (lambda x: (x["year"]["name"], x["all"]))(did(page(w, a["owner"], years=kept, **p)))  # noqa: E731
    assert pick(company=a["cid"]) == ("2025", False) and pick(company=a["cid"], year="2026") == ("2026", False) and pick(company=a["cid"], year="all") == ("2026", True)
    assert pick(company=a["cid"], year="2031") == ("2026", False) and pick(company=w["cos"]["B"]["cid"]) == ("2026", True)


def use_alone(w, co, tool, **p):
    return did(w["inst"].web_call(co["owner"], tool, company_id=co["cid"], **p))


# R-035 (5.4)
def test_two_years_that_begin_in_one_calendar_year_stay_apart(cw):  # noqa: F811
    w, b = cw, cw["cos"]["B"]
    short(w, b, "2026", "2026-01-10", "2026-05-31")
    w["inst"].sql("UPDATE tfai_fiscal_period SET year_name = '2026-2' WHERE company_id = %s AND start_date = '2026-06-01'", [b["cid"]])
    first, second = (did(page(w, b["owner"], LIST, ONE, PAY, company=b["cid"], year=y)) for y in ("2026", "2026-2"))
    assert [(r["year"]["name"], r["year"]["start"]) for r in (first, second)] == [("2026", "2026-01-10"), ("2026-2", "2026-06-01")]
    for r, end in ((first, "2026-05-31"), (second, "2027-05-31")):
        assert asked(r) == {"list": {"fiscal_year": 2026, "period_end": end}, "one": {"fiscal_year": 2026, "period_end": end}, "pay": {"year": 2026, "period_end": end}}
        assert all(x["result"].get("code") != "E-OUTPUT-YEAR" for x in r["results"]), r["results"]  # which of the two is never a question
    assert did(page(w, b["owner"], company=b["cid"]))["year"]["name"] == "2026-2"  # today lies in the second


# R-030
def test_a_page_only_reads_and_a_read_may_take_a_value_of_an_earlier_one(cw):  # noqa: F811
    w, a = cw, cw["cos"]["A"]
    for reads in ([{"name": "x", "tool": "inbox_recheck"}], [{"name": "x", "tool": "no_such_tool"}], [ONE] * 25):
        r = page(w, a["owner"], *reads, company=a["cid"])
        assert (r["ok"], r["code"], r["field"]) == (False, "E-INPUT", "reads"), r
    first = {"name": "years", "tool": "fiscal_period_list"}
    then = {"name": "day", "tool": "fiscal_period_list", "ref": {"date": ["years", "periods", "0", "start"]}}
    left = {"name": "none", "tool": "fiscal_period_list", "ref": {"date": ["years", "periods", "9", "start"]}}
    r = did(page(w, a["owner"], first, left, then, company=a["cid"]))
    assert [x["name"] for x in r["results"]] == ["years", "day"] and r["results"][1]["result"]["period_of_date"]["name"] == "2025"
    # a refusal of one read is the answer of that read; the page goes on
    r = did(page(w, a["owner"], {"name": "bad", "tool": "fiscal_period_list", "input": {"date": "31 May"}}, first, company=a["cid"]))
    assert (r["results"][0]["result"]["code"], r["results"][0]["result"]["field"], r["results"][1]["result"]["ok"]) == ("E-INPUT", "date", True)


# R-030, R-017
def test_a_company_that_is_not_the_users_is_not_asked_about(cw):  # noqa: F811
    w, a = cw, cw["cos"]["A"]
    c = company(w["inst"], "C")
    r = did(page(w, c["owner"], LIST, ONE, FILES, {"name": "mine", "tool": "company_list"}, company=a["cid"], year="2025"))
    assert "company" not in r and "year" not in r and r["years"] == [] and [x["name"] for x in r["results"]] == ["mine"]
    assert [x["company_id"] for x in r["companies"]] == [c["cid"]] and a["cid"] not in json.dumps(r)
    # Home without a company opens one at work, never an archived one
    assert did(page(w, a["owner"], or_first=True))["company"]["company_id"] == a["cid"]
    w["inst"].sql("UPDATE tfai_company SET archived_at = now() WHERE id = %s", [a["cid"]])
    try:
        r = did(page(w, a["owner"], company=a["cid"], or_first=True, archived=True))
        assert r["company"]["company_id"] == w["cos"]["B"]["cid"] and {x["company_id"]: x.get("archived", False) for x in r["companies"]} == {a["cid"]: True, w["cos"]["B"]["cid"]: False}
        assert did(page(w, a["owner"], ONE, company=a["cid"], archived=True))["company"]["company_id"] == a["cid"]
    finally:
        w["inst"].sql("UPDATE tfai_company SET archived_at = NULL WHERE id = %s", [a["cid"]])


# R-030, R-033
def test_a_client_has_the_switch_is_counted_once_for_a_page_and_not_for_a_page_that_asks_again_by_itself(cw, client):  # noqa: F811
    w, a = cw, cw["cos"]["A"]
    clock(w, T0)
    s = fresh(w)
    use_of = lambda: w["inst"].sql("SELECT coalesce(sum(calls), 0)::int, coalesce(sum(quarters), 0)::int FROM tfai_client_use WHERE company_id = %s", [a["cid"]])[0]  # noqa: E731
    did(use(w, s, "todo_list", a))
    calls, quarters = use_of()
    reads = ({"name": "todo", "tool": "todo_list"}, FILES, ONE, {"name": "tasks", "tool": "task_list"})
    log = w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a["cid"]])
    r = did(page(w, s, *reads, company=a["cid"], year="2025"))
    assert (r["client"], r["year"]["name"], [x["company_id"] for x in r["companies"]]) == (True, "2025", [a["cid"]]) and use_of() == (calls + 1, quarters)
    by = {x["name"]: x["result"] for x in r["results"]}
    assert by["todo"]["ok"] and by["files"]["ok"] and by["one"]["ok"] and by["tasks"] == {"ok": False, "code": "E-AUTH-ROLE"}
    assert w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s", [a["cid"]]) == log  # nobody tried what the page did not ask for
    # by itself: no count, and it ends a quarter of an hour after the person's last step
    clock(w, T0 + timedelta(minutes=14))
    did(page(w, s, *reads, company=a["cid"], auto=True))
    assert use_of() == (calls + 1, quarters)
    clock(w, T0 + timedelta(minutes=16))
    assert page(w, s, *reads, company=a["cid"], auto=True) == {"ok": False, "code": "E-PAGE-IDLE"} and use_of() == (calls + 1, quarters)
    did(page(w, s, *reads, company=a["cid"]))
    assert use_of() == (calls + 2, quarters + 1)
    # the page of the Owner may ask again as long as it is open
    did(page(w, a["owner"], ONE, company=a["cid"], auto=True))
    assert page(w, {**s, "token": "0" * 64}, ONE, company=a["cid"], auto=True)["code"] == "E-WEB-SESSION"
    clock(w, T0)


# R-033 (5.3), R-103 (13.3, 13.7), note N5 on step 2
def test_the_switch_says_what_waits_and_a_file_for_a_filed_or_a_closed_year_is_not_taken_silently(cw):  # noqa: F811
    w, a, inst = cw, cw["cos"]["A"], cw["inst"]
    clock(w, T0)
    waits = lambda: {y["name"]: y["waiting"] for y in did(page(w, a["owner"], company=a["cid"]))["years"]}  # noqa: E731
    was = waits()
    sent = {}
    for n, folder in (("lease.csv", "2025/10-Bank-Statement"), ("rent.csv", "2025/10-Bank-Statement"), ("power.csv", "2026/10-Bank-Statement"), ("note.csv", "")):
        f, _ = files(w, a, f"date,amount\n2026-01-02,{len(sent)}.00\n".encode(), media=CSV)
        sent[n] = entry(f, n, folder)
    look(w, a, *sent.values())
    now = waits()
    assert {k: now[k] - was[k] for k in now} == {"2025": 2, "2026": 1}  # a file outside a year folder stands on Home, in no year
    ref = lambda n: {"file_id": sent[n]["file_id"], "revision": sent[n]["revision"]}  # noqa: E731
    # an AI proposes to accept: the card names the files, not their identifiers in Google Drive
    p = did(inst.call(a["owner"], "inbox_decide", company_id=a["cid"], decision="ACCEPT", files=[ref("rent.csv"), ref("lease.csv")]))
    d = next(x for x in did(inst.web_call(a["owner"], "decision_list", company_id=a["cid"]))["decisions"] if x["decision_id"] == p["decision_id"])
    assert d["about"] == [{"file": n, "folder": "2025/10-Bank-Statement"} for n in ("lease.csv", "rent.csv")] and d["originals"] == {}
    did(inst.web_call(a["owner"], "decision_decline", company_id=a["cid"], decision_id=p["decision_id"]))
    # the return of 2025 is recorded as filed: a file for it needs a reason, and the refusal says for which year
    put({"inst": inst, "bk": type("B", (), {"owner": a["owner"], "cid": a["cid"]})}, "RETURN", type="T2", year="2025", state="FILED_BY_CPA", filed="2026-11-20")
    assert [(y["name"], y["filed"], y["closed"]) for y in did(page(w, a["owner"], company=a["cid"]))["years"]] == [("2025", True, False), ("2026", False, False)]
    take = lambda n, **p: inst.web_call(a["owner"], "inbox_decide", company_id=a["cid"], decision="ACCEPT", files=[ref(n)], **p)  # noqa: E731
    r = take("lease.csv")
    assert (r["code"], r["field"], r["year"], r["period_end"], len(r["allowed"]), r["items"]) == ("E-REASON-MISSING", "reason_code", 2025, "2026-05-31", 10, []), r
    r = take("lease.csv", reason_code="LATE")
    assert (r["code"], r["field"], r["allowed"][0]) == ("E-INPUT", "reason_code", "WRONG_ACCOUNT"), r
    r = take("lease.csv", reason_code="OTHER")
    assert (r["code"], r["field"]) == ("E-INPUT-TEXT", "reason"), r
    assert inst.sql("SELECT state FROM tfai_inbox_file WHERE file_id = %s", [sent["lease.csv"]["file_id"]]) == [("WAITING",)]
    r = did(take("lease.csv", reason_code="LATE_DOCUMENT", reason="Found in a drawer"))
    assert r["filed"] == [{"fiscal_year": 2025, "year_name": "2025", "period_end": "2026-05-31", "lines_recorded": False, "lines": []}]
    assert inst.sql("SELECT detail ->> 'reason' FROM tfai_audit_event WHERE company_id = %s AND action = 'INBOX_ACCEPTED' ORDER BY id DESC LIMIT 1", [a["cid"]]) == [("A document arrived later: Found in a drawer",)]
    assert "filed" not in did(take("power.csv"))  # the other year is not filed
    # closed: nothing more comes in; "all" takes what it may and leaves the rest where it is
    inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, '2025-06-01', '2026-05-31', 'LOCK', 'Synthetic', '{}', %s, now())", [a["cid"], a["owner"]["id"]])
    r = take("rent.csv", reason_code="LATE_DOCUMENT")
    assert (r["code"], r["year"], r["period_end"]) == ("E-YEAR-LOCKED", 2025, "2026-05-31"), r
    assert did(inst.web_call(a["owner"], "inbox_decide", company_id=a["cid"], decision="ACCEPT", all=True))["files"] == 1
    assert dict(inst.sql("SELECT name, state FROM tfai_inbox_file WHERE company_id = %s AND name = ANY (%s)", [a["cid"], ["rent.csv", "note.csv"]])) == {"rent.csv": "WAITING", "note.csv": "ACCEPTED"}
    assert [(y["name"], y["filed"], y["closed"]) for y in did(page(w, a["owner"], company=a["cid"]))["years"]] == [("2025", False, True), ("2026", False, False)]
    inst.sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [a["cid"]])


# R-033
def test_the_papers_of_one_year_are_asked_for_with_that_year(cw):  # noqa: F811
    w, a, b = cw, cw["cos"]["A"], cw["cos"]["B"]
    r = use_alone(w, a, "worklist", fiscal_year=2025, period_end="2026-05-31")["overview"]
    assert (r["year"]["name"], r["year"]["start"], r["year"]["end"]) == ("2025", "2025-06-01", "2026-05-31"), r.get("year")
    assert use_alone(w, a, "worklist")["overview"].keys() == r.keys() - {"year"}
    assert cpa_no(w, b, "worklist", fiscal_year=2026) == "E-OUTPUT-YEAR"  # two begin in 2026
    assert use_alone(w, b, "worklist", fiscal_year=2026, period_end="2026-05-31")["overview"]["year"]["name"] == "2026"


def test_the_migration_goes_back_and_forward(cw):  # noqa: F811
    inst = cw["inst"]
    tools = "SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t"
    here, now = (_functions(inst), inst.sql(tools)), _head(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0050_year_identity")
    assert _head(inst) == 64 and inst.sql("SELECT to_regproc('public.tfai_web_page') IS NULL, client_use FROM tfai_tool WHERE name = 'fiscal_period_list'") == [(True, "NO")]
    inst.manage("migrate", "--database", "operator")
    assert _head(inst) == now and (_functions(inst), inst.sql(tools)) == here
