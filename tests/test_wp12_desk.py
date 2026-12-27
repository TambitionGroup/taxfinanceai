"""WP-12, K3: the desk of the automation agent (FU-36, FU-37; OD-084, OD-085; TFAI-DEC-R1B-002; schema head 50): which folders,
lines and reports it is handed, what of its answers is believed, and that a fault of one order stops no other. The agent is
signed as K4 signs (operations/bk_agent_client.py); the writing itself is tested with a Drive in worker/test/k4_desk.test.mjs.
Isolated synthetic instances; synthetic data only."""
import hashlib
import json
import uuid
from datetime import datetime, timezone

import psycopg
import pytest

from .b19_world import Inst
from .conftest import synth_email
from .h2 import MY_DRIVE, fid
from .test_wp02_intake import ag, bind, company, current_chains, ok, refused
from .test_wp09a_backup import binding_of, bk_login, register_agent
from .test_wui_folders import _functions, _head
from operations import bk_agent_client as sig

YEARS = ("40-CPA-Worksheets", "50-Corp-Reports", "90-Archive")
REPORT = "MISSING_DOCUMENTS"


def make(tmp, label):
    inst = Inst(label, tmp).install().accept_inbox().accept_lines()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email(f"first-{label}"), "--password-file", str(pw))
    return {"inst": inst, "cred": sig.parse_code(register_agent(inst, f"k4-{label}", authority=False)), "binding": binding_of(inst),
            "main": fid("main"), "cos": {}}


@pytest.fixture(scope="module")
def dw(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("wp12-desk"), "wp12")
    for n in ("A", "B"):
        co = w["cos"][n] = company(w["inst"], n)
        co["home"] = fid(f"home{n}")
        place(w, co)
        year(w, co, 2031)
    yield w


def place(w, co, main=None, done_home=None):
    bind(w, co)
    for role in ("INBOX", "PROCESSED"):
        folder = fid(role.lower())
        q = w["inst"].ok(co["owner"], "drive_root_request", company_id=co["cid"], root=role, folder_id=folder)
        home = done_home if role == "PROCESSED" and done_home else co["home"]
        seen = {"mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false", "parent_count": "1",
                "chain": [home, main or w["main"], MY_DRIVE]}
        assert ok(call(w, "agent_roots", {"report": {"company_id": co["cid"], "request_id": q["request_id"], "folder": seen,
                                                     "current_chains": current_chains(w["inst"])}}))["state"] == "REGISTERED"


def year(w, co, y):
    """The fiscal year June to May that begins in y; it is called y (R-162)."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) "
                  "VALUES (%s, %s, %s, %s, 'REGULAR', 'OPEN', 'REGULAR', 1, %s)", [co["cid"], f"FY{y + 1}-05-31", f"{y}-06-01", f"{y + 1}-05-31", str(y)])


def call(w, method, body):
    return ag(w, method, body, when=datetime.now(timezone.utc))


def nxt(w):
    return ok(call(w, "agent_desk_next", {}))


def ack(w, **b):
    return ok(call(w, "agent_desk_ack", b))


def folders(w, limit=9):
    """The agent's first rounds: every folder K3 asks for gets an id; the orders by path."""
    asked = []
    for _ in range(limit):
        n = nxt(w)
        if not n["folders"]:
            return n, asked
        asked += n["folders"]
        ack(w, folders=[{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")}
                        for f in n["folders"]])
    raise AssertionError("the folders never end")


def written(o, **over):
    a = {"output_id": o["output_id"], "spec_sha256": o["spec_sha256"], "totals": o["totals"],
         "files": [{"format": f, "file_id": fid(f.lower()), "name": f"{o['name']}.{f.lower()}", "size_bytes": 900, "sha256": hashlib.sha256(f.encode()).hexdigest(),
                    "folder_id": o["folder_id"]} for f in ("XLSX", "PDF")], "archived": []}
    a.update(over)
    return a


def order(w, co, **p):
    return w["inst"].ok(co["owner"], "output_request", company_id=co["cid"], report=REPORT, **{"fiscal_year": 2031, **p})


def later(w, minutes=11):
    w["inst"].sql("UPDATE tfai_output SET tried_at = tried_at - make_interval(mins => %s) WHERE tried_at IS NOT NULL", [minutes])
    w["inst"].sql("UPDATE tfai_drive_folder SET tried_at = tried_at - make_interval(mins => %s)", [minutes])


def row(w, oid, cols="state, tries, code"):
    return w["inst"].sql(f"SELECT {cols} FROM tfai_output WHERE id = %s", [oid])[0]


# ---------------------------------------------------------------- folders
@pytest.mark.req("SRC-009")
def test_the_main_folder_is_proven_first_then_each_company_gets_its_own_folders(dw):
    n = nxt(dw)
    assert n["folders"] == [{"path": "", "name": "TaxFinanceAI", "parent_id": "-", "folder_id": dw["main"]}] and not n["notes"] and not n["output"]
    ack(dw, folders=[{"path": "", "parent_id": "-", "code": "E-DESK-MAIN"}])  # another name: nothing else is asked for
    assert nxt(dw)["folders"] == [] and nxt(dw)["blocked"] == "E-OUTPUT-LAYOUT"
    later(dw)
    n, asked = folders(dw)
    by = {(f.get("company_id"), f["path"]): f for f in asked}
    assert by[(None, "10-Governance")]["parent_id"] == by[(None, "60-Daily-Logs")]["parent_id"] == dw["main"]
    for co in dw["cos"].values():
        mine = {p: f for (c, p), f in by.items() if c == co["cid"]}
        assert set(mine) == {*YEARS, "70-Employee-Private", *(f"{p}/2031" for p in YEARS)}
        assert {mine[p]["parent_id"] for p in (*YEARS, "70-Employee-Private")} == {co["home"]}
    assert [f["path"] for f in asked].index("50-Corp-Reports") < [f["path"] for f in asked].index("50-Corp-Reports/2031")
    # asked once: known now, and the fault of the main folder is over
    assert nxt(dw)["folders"] == []
    assert dw["inst"].sql("SELECT state FROM tfai_event_log WHERE code = 'E-DESK-MAIN'") == [("CLOSED",)]


@pytest.mark.req("SRC-009")
def test_two_folders_of_one_name_are_a_fault_and_wait_ten_minutes(dw):
    a = dw["cos"]["A"]
    dw["inst"].sql("DELETE FROM tfai_drive_folder WHERE company_id = %s AND path = '70-Employee-Private'", [a["cid"]])
    f = nxt(dw)["folders"]
    assert [x["path"] for x in f] == ["70-Employee-Private"]
    ack(dw, folders=[{"company_id": a["cid"], "path": f[0]["path"], "parent_id": f[0]["parent_id"], "code": "E-DESK-DOUBLE"}])
    assert nxt(dw)["folders"] == []
    assert dw["inst"].sql("SELECT state, text FROM tfai_event_log WHERE company_id = %s AND code = 'E-DESK-DOUBLE'", [a["cid"]]) == [
        ("OPEN", "Folder or document not usable: 70-Employee-Private, E-DESK-DOUBLE.")]
    later(dw)
    folders(dw)
    assert dw["inst"].sql("SELECT state FROM tfai_event_log WHERE company_id = %s AND code = 'E-DESK-DOUBLE'", [a["cid"]]) == [("CLOSED",)]


@pytest.mark.req("SRC-009")
def test_a_company_with_the_name_of_a_main_folder_cannot_be_created(dw):
    owner = dw["cos"]["A"]["owner"]
    for name in ("10-Governance", "60 daily logs", "00-Operations"):
        assert dw["inst"].code(owner, "company_create", legal_name=name) == "E-COMPANY-NAME-RESERVED", name


# ---------------------------------------------------------------- documents
@pytest.mark.req("OPS-014")
def test_waiting_lines_are_handed_over_once_in_order_with_their_hash(dw):
    a = dw["cos"]["A"]
    r = dw["inst"].ok(a["owner"], "requirement_add", company_id=a["cid"], words="bank | first\nplease", understanding="Bank before cards.", effect="AT_ONCE")
    n, _ = folders(dw)
    docs = {d["path"].split("/")[1].split(" ")[0]: d for d in n["notes"]}
    assert set(docs) == {"Temporary", "Event"} and all("doc_id" in d and d["doc_id"] is None for d in n["notes"])
    t = docs["Temporary"]["entries"]
    assert [e["key"] for e in t] == [f"T-{r['requirement_no']}.1"]
    assert "Said: bank | first please | Understood: Bank before cards." in t[0]["line"] and "CO-A Synthetic" in t[0]["line"]
    for d in n["notes"]:
        assert [int(e["key"].split("-")[1].split(".")[0]) for e in d["entries"]] == sorted(int(e["key"].split("-")[1].split(".")[0]) for e in d["entries"])
        for e in d["entries"]:
            assert e["line"].startswith(e["key"] + " | ") and "\n" not in e["line"]
            assert hashlib.sha256(e["line"].encode()).hexdigest() == e["sha256"]
    # only the lines the agent names are written; the others wait
    ev = docs["Event"]
    ack(dw, notes={"path": ev["path"], "parent_id": ev["parent_id"], "folder_id": "synthEventDoc01", "keys": [ev["entries"][0]["key"]]})
    again = next(d for d in nxt(dw)["notes"] if d["path"] == ev["path"])
    assert again["doc_id"] == "synthEventDoc01" and ev["entries"][0]["key"] not in [e["key"] for e in again["entries"]]
    assert ev["entries"][1]["key"] in [e["key"] for e in again["entries"]]
    # the document is gone: it is made again at once; the lines written before stay marked as written
    ack(dw, notes={"path": ev["path"], "parent_id": ev["parent_id"], "code": "E-DESK-GONE"})
    assert next(d for d in nxt(dw)["notes"] if d["path"] == ev["path"])["doc_id"] is None
    drain(dw)
    assert nxt(dw)["notes"] == []


def drain(w):
    for _ in range(9):
        notes = nxt(w)["notes"]
        if not notes:
            return
        for d in notes:
            ack(w, notes={"path": d["path"], "parent_id": d["parent_id"], "folder_id": d["doc_id"] or fid("doc"), "keys": [e["key"] for e in d["entries"]]})


# ---------------------------------------------------------------- reports
@pytest.mark.req("CLS-003")
def test_a_report_is_believed_only_when_it_equals_the_order(dw):
    a = dw["cos"]["A"]
    r = order(dw, a)
    assert (r["version"], r["state"], r["unchanged"], r["name"], r["folder"]) == (
        1, "REQUESTED", False, "17 Missing documents 2031 v1", "50-Corp-Reports/2031")
    assert order(dw, a)["unchanged"] is True  # the same content: the same order
    o = nxt_output(dw)
    assert o["output_id"] == r["output_id"] and hashlib.sha256(o["spec"].encode()).hexdigest() == o["spec_sha256"] and o["archive"] is None
    assert nxt(dw)["output"] is None  # it is being written: not handed out twice
    wrong = [("E-OUTPUT-TOTALS", {"totals": [{**t, "total": t["total"] + 1} for t in o["totals"]]}), ("E-OUTPUT-SPEC", {"spec_sha256": "0" * 64})]
    for want, over in wrong:
        res = ack(dw, output=written(o, **over))
        assert (res["state"], res["code"]) == ("REQUESTED", want)
    bad = written(o)
    bad["files"][0]["folder_id"] = "anotherFolder01"
    assert ack(dw, output=bad)["code"] == "E-OUTPUT-FILES"
    assert ack(dw, output=written(o, files=written(o)["files"][:1]))["code"] == "E-OUTPUT-FILES"
    assert row(dw, o["output_id"], "state, files") == ("REQUESTED", [])
    assert ack(dw, output=written(o))["state"] == "WRITTEN"
    assert ack(dw, output=written(o))["state"] == "WRITTEN"  # a repeated answer changes nothing
    v = dw["inst"].ok(a["owner"], "output_list", company_id=a["cid"])["versions"]
    assert [(x["version"], x["state"], len(x["files"])) for x in v] == [(1, "WRITTEN", 2)]
    assert dw["inst"].ok(dw["cos"]["B"]["owner"], "output_list", company_id=dw["cos"]["B"]["cid"])["versions"] == []
    assert order(dw, a)["unchanged"] is True and nxt(dw)["output"] is None


def nxt_output(w):
    """The next order, as the agent comes to it: a call that asks for no folder may already hand one out."""
    for _ in range(9):
        n = nxt(w)
        if n["folders"]:
            ack(w, folders=[{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")} for f in n["folders"]])
        for d in n["notes"]:
            ack(w, notes={"path": d["path"], "parent_id": d["parent_id"], "folder_id": d["doc_id"] or fid("doc"), "keys": [e["key"] for e in d["entries"]]})
        if n["output"]:
            return n["output"]
    raise AssertionError("no order")


def change(w, co, text="Changed"):
    """Something the report shows changes: here the name of the company."""
    with psycopg.connect(w["inst"].super_url()) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_company SET legal_name = legal_name || %s WHERE id = %s", [" " + text, co["cid"]])


@pytest.mark.req("OPS-016")
def test_a_new_version_replaces_the_earlier_one_whose_files_go_to_the_archive(dw):
    a = dw["cos"]["A"]
    change(dw, a)
    assert order(dw, a)["version"] == 2
    o = nxt_output(dw)
    old = o["archive"]
    assert len(old["files"]) == 2 and old["path"] == "90-Archive/2031" and old["from_id"] == o["folder_id"] != old["folder_id"]
    res = ack(dw, output=written(o, archived=[{"file_id": old["files"][0]["file_id"], "state": "MOVED"}, {"file_id": old["files"][1]["file_id"], "state": "CHANGED"}]))
    assert res["state"] == "WRITTEN"
    v = {x["version"]: x for x in dw["inst"].ok(a["owner"], "output_list", company_id=a["cid"], fiscal_year=2031)["versions"]}
    assert (v[1]["state"], v[2]["state"]) == ("SUPERSEDED", "WRITTEN")
    assert sorted(f["archived"] for f in v[1]["files"]) == ["CHANGED", "MOVED"] and all(f["sha256"] for f in v[1]["files"])
    assert dw["inst"].sql("SELECT count(*) FROM tfai_event_log WHERE company_id = %s AND code = 'OUTPUT_NOT_ARCHIVED'", [a["cid"]]) == [(1,)]


@pytest.mark.req("OPS-008")
def test_an_order_that_fails_gives_way_to_the_others_and_ends_after_three_tries(dw):
    a, b = dw["cos"]["A"], dw["cos"]["B"]
    change(dw, a, "Again")
    first, second = order(dw, a), order(dw, b)
    o = nxt_output(dw)
    assert o["output_id"] == first["output_id"]
    assert ack(dw, output={"output_id": o["output_id"], "code": "E-DESK-DRIVE"})["state"] == "REQUESTED"
    o2 = nxt_output(dw)  # in the same run
    assert o2["output_id"] == second["output_id"] and ack(dw, output=written(o2))["state"] == "WRITTEN"
    assert nxt(dw)["output"] is None
    for tries in (2, 3):
        later(dw)
        assert nxt_output(dw)["output_id"] == first["output_id"] and row(dw, first["output_id"])[1] == tries
        state = ack(dw, output={"output_id": first["output_id"], "code": "E-DESK-DRIVE"})["state"]
    assert state == "FAILED" and row(dw, first["output_id"]) == ("FAILED", 3, "E-DESK-DRIVE")
    fault = dw["inst"].sql("SELECT state, text FROM tfai_event_log WHERE company_id = %s AND source_ref = %s AND kind = 'FAULT'", [a["cid"], f"output:{first['output_id']}"])
    assert fault == [("OPEN", "Report not written: 17 Missing documents 2031 v3, E-DESK-DRIVE.")]
    assert refused(call(dw, "agent_desk_ack", {"output": written(o)})) == "E-OUTPUT-STATE"  # never WRITTEN afterwards
    # a new order is a new version, its archive the last one that was written; it ends the fault
    assert order(dw, a)["version"] == 4
    o = nxt_output(dw)
    assert len(o["archive"]["files"]) == 2 and ack(dw, output=written(o))["state"] == "WRITTEN"
    assert dw["inst"].sql("SELECT state FROM tfai_event_log WHERE source_ref = %s AND kind = 'FAULT'", [f"output:{first['output_id']}"]) == [("CLOSED",)]


@pytest.mark.req("OPS-008")
def test_a_lost_answer_is_tried_again_and_three_lost_answers_end_the_order(dw):
    a = dw["cos"]["A"]
    change(dw, a, "Lost")
    r = order(dw, a)
    for _ in range(3):
        assert nxt_output(dw)["output_id"] == r["output_id"]
        later(dw)
    assert nxt(dw)["output"] is None
    assert row(dw, r["output_id"]) == ("FAILED", 3, "E-OUTPUT-NO-ANSWER")


@pytest.mark.req("SRC-009")
def test_a_year_folder_that_is_gone_is_made_again_before_the_next_try(dw):
    a = dw["cos"]["A"]
    r = order(dw, a)
    o = nxt_output(dw)
    assert ack(dw, output={"output_id": o["output_id"], "code": "E-DESK-GONE", "path": "50-Corp-Reports/2031"})["state"] == "REQUESTED"
    f = nxt(dw)["folders"]
    assert [x["path"] for x in f] == ["50-Corp-Reports/2031"]
    o = nxt_output(dw)
    assert o["output_id"] == r["output_id"] and ack(dw, output=written(o))["state"] == "WRITTEN"
    # the folder above is gone: found or made first
    dw["inst"].sql("DELETE FROM tfai_drive_folder WHERE company_id = %s AND path = '40-CPA-Worksheets/2031'", [a["cid"]])
    f = nxt(dw)["folders"][0]
    ack(dw, folders=[{"company_id": a["cid"], "path": f["path"], "parent_id": f["parent_id"], "code": "E-DESK-PARENT"}])
    assert [x["path"] for x in nxt(dw)["folders"]] == ["40-CPA-Worksheets"]
    folders(dw)


@pytest.mark.req("CLS-003")
def test_a_report_needs_its_name_and_a_year_with_one_fiscal_period(dw):
    b = dw["cos"]["B"]
    ask = lambda **p: dw["inst"].call(b["owner"], "output_request", company_id=b["cid"], **p)  # noqa: E731
    assert ask(report="NOTHING", fiscal_year=2031)["code"] == "E-OUTPUT-REPORT"
    for y in (2030, "x", 1):
        assert ask(report=REPORT, fiscal_year=y)["code"] == "E-OUTPUT-YEAR"
    with psycopg.connect(dw["inst"].super_url()) as c:  # two fiscal years that begin in one calendar year
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) "
                  "VALUES (%s, 'FY2031-05-31', '2031-01-01', '2031-05-31', 'SHORT', 'OPEN', 'YEAR_END_CHANGE', 1, '2031-2')", [b["cid"]])
    assert ask(report=REPORT, fiscal_year=2031)["code"] == "E-OUTPUT-YEAR"
    r = ask(report=REPORT, fiscal_year=2031, period_end="2031-05-31")
    assert r["ok"] and (r["name"], r["folder"], r["year_name"], r["period_end"]) == ("17 Missing documents 2031-2 v1", "50-Corp-Reports/2031-2", "2031-2", "2031-05-31")
    assert ask(report=REPORT, fiscal_year=2031, period_end="2031-11-30")["code"] == "E-OUTPUT-YEAR"


@pytest.mark.req("NFR-021")
def test_a_specification_without_a_trace_or_with_a_wrong_cell_makes_no_order(dw):
    good = {"title": "T", "lines": [], "notes": [], "trace": [{"figure": "all", "sources": "s", "rule": "r"}],
            "sheets": [{"name": "One", "columns": [{"title": "A", "type": "TEXT"}, {"title": "M", "type": "MONEY", "sum": True}], "rows": [["x", -105], [None, 205]]}]}

    def totals(s):
        with psycopg.connect(dw["inst"].super_url()) as c:
            return c.execute("SELECT tfai_output_totals(%s::jsonb)", [json.dumps(s)]).fetchone()[0]

    def fails(s):
        with pytest.raises(psycopg.Error) as e:
            totals(s)
        return str(e.value).split("\n")[0]

    assert totals(good) == [{"sheet": 0, "column": 1, "total": 100}]
    assert fails({**good, "trace": []}) == "E-TRACE-MISSING"
    assert fails({**good, "trace": [{"figure": "all", "sources": "", "rule": "r"}]}) == "E-TRACE-MISSING"
    sheet = good["sheets"][0]
    for rows in ([["x", 1.5]], [["x", "1"]], [["x"]], [[1, 1]]):
        assert fails({**good, "sheets": [{**sheet, "rows": rows}]}) == "E-OUTPUT-SPEC", rows
    assert totals({**good, "layout": "FORM"}) and fails({**good, "layout": "FORM", "sheets": [sheet, {**sheet, "name": "Two"}]}) == "E-OUTPUT-SPEC"
    assert fails({**good, "layout": "POSTER"}) == "E-OUTPUT-SPEC"
    for name in ("Trace", "a/b", "", "x" * 32):
        assert fails({**good, "sheets": [{**sheet, "name": name}]}) == "E-OUTPUT-SPEC", name


KINDS = """CREATE OR REPLACE FUNCTION tfai_output_kinds() RETURNS TABLE (report text, no text, title text, folder text, formats text[], basis text, fn text)
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ VALUES
  ('MISSING_DOCUMENTS', '17', 'Missing documents', '50-Corp-Reports/YYYY', '{PDF,XLSX}'::text[], 'FISCAL', 'tfai_report_missing_documents'),
  ('T_SLIP', '', 'Slip', '50-Corp-Reports/YYYY/Payroll', '{PDF}', 'EVENT', ''),
  ('T_LIST', '', 'List', '70-Employee-Private', '{XLSX}', 'NONE', 'tfai_test_spec'),
  ('T_CAL', '98', 'Calendar', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_test_spec') $fn$"""
SPEC = """CREATE FUNCTION tfai_test_spec(p_company uuid, p_year int, per tfai_fiscal_period) RETURNS jsonb LANGUAGE sql STABLE AS $fn$
  SELECT CASE WHEN p_year = 2029 THEN NULL ELSE jsonb_build_object('title', 'T', 'lines', '[]'::jsonb, 'notes', '[]'::jsonb,
    'trace', '[{"figure": "all", "sources": "s", "rule": "r"}]'::jsonb, 'sheets', jsonb_build_array(jsonb_build_object('name', 'One',
    'columns', '[{"title": "A", "type": "TEXT"}]'::jsonb, 'rows', jsonb_build_array(jsonb_build_array((SELECT legal_name FROM public.tfai_company WHERE id = p_company)))))) END $fn$"""


@pytest.mark.req("CLS-003")
def test_a_kind_says_its_formats_its_folder_and_what_its_year_is(dw):
    """Payroll and tax work need them: a slip that a step orders, in a folder below the year; a list without a year; a calendar year."""
    inst, a = dw["inst"], dw["cos"]["A"]
    before = inst.sql("SELECT pg_get_functiondef('tfai_output_kinds()'::regprocedure)")[0][0]
    ask = lambda **p: inst.call(a["owner"], "output_request", company_id=a["cid"], **p)  # noqa: E731
    make_ = lambda o: {**written(o), "files": [f for f in written(o)["files"] if f["format"] in o["formats"]]}  # noqa: E731
    try:
        inst.sql(KINDS)
        inst.sql(SPEC)
        inst.sql("GRANT EXECUTE ON FUNCTION tfai_test_spec(uuid, int, tfai_fiscal_period) TO tfai_svc")
        assert ask(report="T_SLIP", fiscal_year=2031)["code"] == "E-OUTPUT-REPORT"
        assert {k["report"]: k["year"] for k in inst.ok(a["owner"], "output_list", company_id=a["cid"])["reports"]} == {
            REPORT: "FISCAL", "T_LIST": "NONE", "T_CAL": "CALENDAR"}
        # a step orders a slip: its folder is made with the folder above it, one PDF is written and nothing else is believed
        with psycopg.connect(inst.super_url()) as c:
            c.execute("SET LOCAL ROLE tfai_svc")
            c.execute("SELECT tfai_output_order(%s, 1, 'T_SLIP', 2030, 'E001 2030-01-15', "
                      "tfai_test_spec(%s, 2030, NULL) || '{\"layout\": \"SLIP\"}', NULL)", [a["cid"], a["cid"]])
        _, asked = folders(dw)
        paths = [f["path"] for f in asked if f.get("company_id") == a["cid"]]
        assert paths.index("50-Corp-Reports/2030") < paths.index("50-Corp-Reports/2030/Payroll") and "90-Archive/2030" in paths
        later(dw)
        o = nxt_output(dw)
        assert (o["name"], o["path"], o["formats"]) == ("Slip E001 2030-01-15 v1", "50-Corp-Reports/2030/Payroll", ["PDF"])
        assert ack(dw, output=written(o))["code"] == "E-OUTPUT-FILES"
        later(dw)
        assert ack(dw, output=make_(nxt_output(dw)))["state"] == "WRITTEN"
        # no year in the name; the version before stays in the folder and is no fault
        for v in (1, 2):
            r = ask(report="T_LIST")
            assert (r["name"], r["folder"], r["fiscal_year"]) == (f"List v{v}", "70-Employee-Private", 0)
            o = nxt_output(dw)
            assert o["archive"] is None and ack(dw, output=make_(o))["state"] == "WRITTEN"
            change(dw, a, "List")
        old = inst.sql("SELECT state, files FROM tfai_output WHERE report = 'T_LIST' AND version_no = 1")[0]
        assert old[0] == "SUPERSEDED" and [f["archived"] for f in old[1]] == ["KEPT"]
        assert inst.sql("SELECT count(*) FROM tfai_event_log WHERE code = 'OUTPUT_NOT_ARCHIVED' AND text LIKE '%%List%%'") == [(0,)]
        # a calendar year needs no fiscal year; a report with nothing in it is not made
        assert ask(report="T_CAL", fiscal_year=2028)["name"] == "98 Calendar 2028 v1"
        assert ask(report="T_CAL", fiscal_year=2029)["state"] == "NOT_APPLICABLE"
        assert ask(report="T_CAL")["code"] == ask(report="T_CAL", fiscal_year=2028, period_end="2028-12-31")["code"] == "E-OUTPUT-YEAR"
        assert inst.sql("SELECT count(*) FROM tfai_output WHERE report = 'T_CAL'") == [(1,)]
    finally:
        inst.sql("DELETE FROM tfai_output WHERE report LIKE 'T\\_%%'")
        inst.sql("DROP FUNCTION IF EXISTS tfai_test_spec(uuid, int, tfai_fiscal_period)")
        inst.sql(before)


@pytest.mark.req("SRC-007")
def test_the_desk_calls_refuse_what_has_no_place_in_them(dw):
    a = dw["cos"]["A"]
    for body in ({}, {"folders": []}, {"folders": [{"path": "x", "parent_id": "p"}]}, {"folders": [{"path": "../x", "parent_id": "p", "folder_id": "f"}]},
                 {"notes": {"path": "50-Corp-Reports", "parent_id": "p", "folder_id": "f", "keys": []}},
                 {"output": {"output_id": "x", "code": "E-X"}}, {"folders": [{"path": "x", "parent_id": "p", "folder_id": "f"}], "output": {}}):
        assert call(dw, "agent_desk_ack", body)["ok"] is False, body
    assert refused(call(dw, "agent_desk_ack", {"output": {"output_id": str(uuid.uuid4()), "code": "E-DESK-DRIVE"}})) == "E-NOT-FOUND"
    assert ag(dw, "agent_desk_next", {}, company=a["cid"], when=datetime.now(timezone.utc))["ok"] is False  # an installation call


# ---------------------------------------------------------------- the wake-up
def wake(w, report=None):
    with psycopg.connect(bk_login(w["inst"])) as c:
        r = c.execute("SELECT tfai_bk.desk_wake(%s::jsonb, %s)", [json.dumps(w["binding"]), report]).fetchone()[0]
    assert r["ok"], r
    return r["result"]


@pytest.mark.req("OPS-013")
def test_the_agent_is_woken_at_once_for_an_order_and_at_most_every_ten_minutes_for_the_log(dw):
    inst, a = dw["inst"], dw["cos"]["A"]
    assert wake(dw) == {"due": False}  # no web app registered yet
    inst.sql("UPDATE tfai_agent SET webapp_url = 'https://script.google.com/macros/s/AKfycbSyntheticDesk0001/exec', webapp_url_at = now()")
    drain(dw)
    inst.sql("UPDATE tfai_output SET state = 'FAILED', code = 'E-TEST', closed_at = now() WHERE state = 'REQUESTED'")
    assert wake(dw) == {"due": False}  # nothing waits
    inst.ok(a["owner"], "log_add", company_id=a["cid"], kind="EVENT", text="Something happened.")
    first = wake(dw)
    assert first["due"] and set(first["body"]) == {"agent_id", "ts", "nonce", "sig"}
    assert wake(dw, "SENT") == {"wake": "SENT"}
    assert wake(dw) == {"due": False}
    inst.ok(a["owner"], "log_add", company_id=a["cid"], kind="EVENT", text="Something else happened.")
    assert wake(dw) == {"due": False}
    inst.ok(a["owner"], "requirement_add", company_id=a["cid"], words="w", understanding="u", effect="AT_ONCE")
    assert wake(dw)["due"] is True
    inst.sql("UPDATE tfai_agent SET desk_wake_at = desk_wake_at - interval '11 minutes'")
    assert wake(dw)["due"] is True
    drain(dw)


# ---------------------------------------------------------------- layout, reset and reverse: instances of their own
@pytest.mark.req("OPS-014")
def test_company_folders_in_two_main_folders_stop_every_writing_with_one_fault(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("wp12-layout"), "wp12l")
    inst = w["inst"]
    a, b = company(inst, "A"), company(inst, "B")
    a["home"], b["home"] = fid("homeA"), fid("homeB")
    assert nxt_err(w) == "E-AGENT-COMPANY" or nxt(w)["blocked"] == "E-OUTPUT-NO-FOLDERS"
    place(w, a)
    assert nxt(w)["blocked"] is None
    place(w, b, main=fid("othermain"))
    for _ in range(2):
        n = nxt(w)
        assert (n["blocked"], n["folders"], n["notes"], n["output"]) == ("E-OUTPUT-LAYOUT", [], [], None)
    assert inst.sql("SELECT count(*), max(times) FROM tfai_event_log WHERE code = 'E-OUTPUT-LAYOUT' AND state = 'OPEN' GROUP BY company_id") == [(1, 1), (1, 1)]
    assert inst.ok(a["owner"], "output_list", company_id=a["cid"])["blocked"] == "E-OUTPUT-LAYOUT"

    # the reverse: the tables and tools go, every changed function is as before, and forward again gives the same
    here = _functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")
    inst.manage("migrate", "--database", "operator", "banking", "0035_statement_accept")
    assert _head(inst) == 49
    assert inst.sql("SELECT count(*) FROM pg_class WHERE relname IN ('tfai_output', 'tfai_requirement', 'tfai_event_log', 'tfai_drive_folder')") == [(0,)]
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name ~ '^(output|requirement|log)_'") == [(0,)]
    assert not [r for r in _functions(inst) if "desk" in str(r)]
    assert inst.ok(a["owner"], "company_create", legal_name="60-Daily-Logs")["ok"]
    inst.manage("migrate", "--database", "operator", "--noinput")
    inst.accept_inbox()
    assert _head(inst) == 71 and (_functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")) == here
    # a requirement is in the user's own words: with one of them the tables stay
    inst.ok(a["owner"], "requirement_add", company_id=a["cid"], words="short answers", understanding="Answer in three lines.", effect="AT_ONCE")
    res = inst.manage("migrate", "--database", "operator", "banking", "0035_statement_accept", check=False)
    assert res.returncode != 0 and "E-REQUIREMENT-HISTORY" in res.stdout + res.stderr and _head(inst) == 50


def nxt_err(w):
    r = call(w, "agent_desk_next", {})
    return None if r["ok"] else r["code"]


@pytest.mark.req("OPS-013")
def test_an_inbox_that_was_not_read_completely_is_a_fault_until_a_complete_run(dw):
    inst, co = dw["inst"], company(dw["inst"], "I")
    co["home"] = fid("homeI")
    place(dw, co)
    faults = lambda: inst.sql("SELECT code, state, times, text FROM tfai_event_log WHERE company_id = %s AND kind = 'FAULT' ORDER BY id",  # noqa: E731
                              [co["cid"]])

    def run(*states):
        rid = inst.ok(co["owner"], "intake_request", company_id=co["cid"])["request_id"]
        items = [{"file_id": fid("x"), "revision": "r1", "name": "Synthetic secret name.zip", "step": "READ", "state": s,
                  **({"error_code": "E-CONTAINER-LIMIT"} if s == "FAILED" else {})} for s in states]
        return ok(ag(dw, "agent_intake_progress", {"company_id": co["cid"], "request_id": rid, "items": items, "run_state": "DONE"},
                     company=co["cid"], when=datetime.now(timezone.utc)))["request"]["state"]
    assert run("FAILED") == run("FAILED") == "FAILED"
    assert run("FAILED", "PENDING") == "DONE"
    got = faults()
    assert [g[:3] for g in got] == [("E-INTAKE-ALL-FAILED", "OPEN", 2), ("E-INTAKE-FILES", "OPEN", 1)]
    assert not any("secret" in g[3] for g in got)
    assert run() == "DONE"
    assert [g[1] for g in faults()] == ["CLOSED", "CLOSED"]
    # a request the unbound agent can no longer run
    inst.ok(co["owner"], "intake_request", company_id=co["cid"])
    inst.ok(co["owner"], "agent_unbind", company_id=co["cid"])
    assert faults()[-1][:3] == ("E-AGENT-COMPANY", "OPEN", 1)
