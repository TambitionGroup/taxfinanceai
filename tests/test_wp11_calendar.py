"""WP-11, K3: the compliance calendar and the plan of the Todoist sync (FU-30, FU-60 to FU-63; TFAI-DEC-R1B-002; schema head 55).
The dates of the six company profiles are written here by hand from the CRA pages the rules cite. Synthetic data only."""
import json
import re
from datetime import datetime, timezone

import psycopg
import pytest

from .test_b07_ledger import KEY_ONLY
from .test_wp01_settings import TAX, fiscal, ledger, profile
from .test_wp02_intake import at, company
from .test_wp05_match import world
from .test_wp09a_backup import binding_of, bk_login
from .test_wp12_desk import _functions, _head

UTC = timezone.utc
NOW = datetime(2026, 1, 10, 15, tzinfo=UTC)
NO_GST = {"F-036": False, "F-037": None, "F-038": None, "F-039": None}
NO_PAY = {"F-041": False, "F-042": None}


def year(start, end, reason="REGULAR", status="OPEN"):
    return {"F-052": start, "F-053": end, "F-054": reason, "F-056": status}


def made(inst, name, periods, fye=(12, 31), tax=None, since="2020-01-15", accept=True):
    """A company with accepted settings: the only facts the calendar uses."""
    w = company(inst, name)
    w["inst"] = inst
    lmap = inst.ok(w["owner"], "mapping_create", company_id=w["cid"], kind="LEDGER_SNAPSHOT", spec=KEY_ONLY)["mapping_id"]
    w["content"] = {"profile": profile(**{"F-010": f"CO-{name} Synthetic", "F-012": f"S-{name}", "F-016": since}), "tax": {}, "ledger": ledger(lmap, identity=f"books-{name.lower()}"),
                    "fiscal": fiscal(periods, fye, int(periods[0]["F-053"][:4]))}
    if accept:
        change(w, **(tax or {}))
    return w


def change(w, **tax):
    """A new version of the settings with these tax facts."""
    inst = w["inst"]
    w["tax"] = {**w.get("tax", TAX), **tax}
    c = dict(w["content"], tax={k: v for k, v in w["tax"].items() if v is not None})
    base = inst.ok(w["owner"], "settings_get", company_id=w["cid"])["current_version_no"] or 0
    v = inst.ok(w["owner"], "settings_submit", company_id=w["cid"], base_version_no=base, content=c, unresolved=[])["settings"]
    inst.ok(w["owner"], "settings_confirm", company_id=w["cid"], version_no=v["version_no"], content_sha256=v["content_sha256"])


def web(w, tool, **p):
    r = w["inst"].web_call(w["owner"], tool, company_id=w["cid"], **p)
    assert r.get("ok") is True, (tool, r)
    return r


def refused(w, tool, **p):
    r = w["inst"].web_call(w["owner"], tool, company_id=w["cid"], **p)
    assert r.get("ok") is False, (tool, r)
    return r["code"], r.get("field")


def table(r, *rules, state="OPEN"):
    """{rule: [due days]} of what is stored."""
    out = {}
    for d in r["deadlines"]:
        if d["state"] == state and (not rules or d["rule"] in rules):
            out.setdefault(d["rule"], []).append(d.get("due") or d["why"])
    return {k: sorted(v) for k, v in out.items()}


@pytest.fixture(scope="module")
def cal(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "cal")
    at(inst, NOW)
    return inst


CASES = {
    # name: (periods, year-end, tax facts, incorporation, open deadlines, not applicable)
    "CCPC": ([year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], (12, 31), {}, "2020-01-15", {
        "T2-RETURN": ["2026-06-30"],                                          # six months; the year 2026 is due 2027-06-30, after the horizon of 15 months
        "T2-BALANCE": ["2026-03-31", "2027-03-31"],                           # three months: CCPC, small business deduction, income below the limit
        "T2-INSTALMENT": ["2026-03-31", "2026-06-30", "2026-09-30", "2026-12-31", "2027-03-31"],  # one quarter less a day
        "GST-RETURN": ["2026-01-31", "2026-04-30", "2026-07-31", "2026-10-31", "2027-01-31"],     # one month after each quarter
        "T4": ["2026-02-28", "2027-02-28"]}, {"GST-INSTALMENT": "NOT_ANNUAL", "T5": "NO_DIVIDENDS"}),
    "MARCH": ([year("2025-04-01", "2026-03-31"), year("2026-04-01", "2027-03-31")], (3, 31), {"F-030": False, "F-031": None, "F-033": None, "F-034": None, "F-035": "MONTHLY", "F-039": "MONTHLY", "F-043": True, **NO_PAY},
              "2020-01-15", {
        "T2-RETURN": ["2026-09-30"], "T2-BALANCE": ["2026-05-31"],            # two months: no CCPC
        "T2-INSTALMENT": ["2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30", "2026-05-31", "2026-06-30", "2026-07-31", "2026-08-31", "2026-09-30", "2026-10-31", "2026-11-30", "2026-12-31",
                          "2027-01-31", "2027-02-28", "2027-03-31"],
        "GST-RETURN": ["2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30", "2026-05-31", "2026-06-30", "2026-07-31", "2026-08-31", "2026-09-30", "2026-10-31", "2026-11-30", "2026-12-31",
                       "2027-01-31", "2027-02-28", "2027-03-31"],
        "T5": ["2026-02-28", "2027-02-28"]}, {"GST-INSTALMENT": "NOT_ANNUAL", "T4": "NO_PAYROLL"}),
    "ANNUAL": ([year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], (12, 31), {"F-039": "ANNUAL", "F-040": True, "F-035": "NONE", **NO_PAY}, "2020-01-15", {
        "T2-RETURN": ["2026-06-30"], "T2-BALANCE": ["2026-03-31", "2027-03-31"],
        "GST-RETURN": ["2026-03-31", "2027-03-31"],                           # three months after the fiscal year-end
        "GST-INSTALMENT": ["2026-01-31", "2026-04-30", "2026-07-31", "2026-10-31", "2027-01-31"]},  # one month after each fiscal quarter
        {"T2-INSTALMENT": "NONE_STATED", "T4": "NO_PAYROLL", "T5": "NO_DIVIDENDS"}),
    "NEW": ([year("2025-10-10", "2026-09-23", "SHORT")], (9, 23), {"F-033": "0.00", "F-038": "2025-10-10", **NO_PAY}, "2025-10-10", {
        "T2-RETURN": ["2027-03-23"], "T2-BALANCE": ["2026-12-23"],            # the same day of the sixth and third month
        "T2-INSTALMENT": ["2026-12-23", "2027-03-23"],                        # the second tax year; none in the first
        "GST-RETURN": ["2026-01-23", "2026-04-23", "2026-07-23", "2026-10-23", "2027-01-23"]}, {"T2-INSTALMENT": "NEW_COMPANY", "GST-INSTALMENT": "NOT_ANNUAL", "T4": "NO_PAYROLL", "T5": "NO_DIVIDENDS"}),
    "AUGUST": ([year("2024-09-01", "2025-08-31"), year("2025-09-01", "2026-08-31")], (8, 31), {"F-033": "600000.00", **NO_GST}, "2020-01-15", {
        "T2-RETURN": ["2026-02-28", "2027-02-28"] , "T2-BALANCE": ["2026-10-31"],  # the income is above the business limit: two months
        "T2-INSTALMENT": ["2026-02-28", "2026-05-31", "2026-08-31", "2026-11-30", "2027-02-28"], "T4": ["2026-02-28", "2027-02-28"]},
        {"GST-RETURN": "NOT_REGISTERED", "GST-INSTALMENT": "NOT_REGISTERED", "T5": "NO_DIVIDENDS"}),
    "LATE": ([year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], (12, 31), {"F-043": True, "F-038": "2026-05-01", **NO_PAY}, "2020-01-15", {
        "GST-RETURN": ["2026-07-31", "2026-10-31", "2027-01-31"], "T5": ["2026-02-28", "2027-02-28"], "T2-RETURN": ["2026-06-30"], "T2-BALANCE": ["2026-03-31", "2027-03-31"],
        "T2-INSTALMENT": ["2026-03-31", "2026-06-30", "2026-09-30", "2026-12-31", "2027-03-31"]}, {"T4": "NO_PAYROLL", "GST-INSTALMENT": "NOT_ANNUAL"}),
}


@pytest.mark.req("TAX-026")
@pytest.mark.parametrize("name", CASES)
def test_the_dates_are_those_of_the_cra_pages(cal, name):
    periods, fye, tax, since, expected, none = CASES[name]
    w = made(cal, name, periods, fye, tax, since)
    r = web(w, "calendar_list")
    assert r["deadlines"] == [] and r["pending"], r
    web(w, "calendar_update")
    r = web(w, "calendar_list")
    assert table(r) == expected
    assert {k: v[0] for k, v in table(r, state="NOT_APPLICABLE").items()} == none
    assert r["pending"] == [] and r["gaps"] == []
    for d in r["deadlines"]:
        rule = next(x for x in r["rules"] if x["rule"] == d["rule"])
        assert d["rule_version"] == rule["version"] == 1 and rule["source"].startswith("https://www.canada.ca/en/") and rule["read_on"] == "2026-12-24"
        assert len(d["note"]) > 20 and d["key"] == f"TFAI-DL-{d['id']}"
        # a weekend or a holiday is only a remark: the day itself is never moved
        assert ("received_by" in d) == (d["state"] == "OPEN" and d.get("received_by", d["due"]) > d["due"])


@pytest.fixture(scope="module")
def moving(cal):
    w = made(cal, "MOVING", [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")])
    web(w, "calendar_update")
    return w


def one(w, rule, **kw):
    """The one deadline of a rule whose fields have these values."""
    r = [d for d in web(w, "calendar_list", details=True, all=True)["deadlines"] if d["rule"] == rule and all(d.get(k) == v for k, v in kw.items())]
    assert len(r) == 1, (rule, kw, r)
    return r[0]


@pytest.mark.req("TAX-026")
def test_a_missing_fact_is_a_gap_and_a_weekend_only_a_remark(cal, moving):
    d = one(moving, "T4", due="2026-02-28")  # a Saturday
    assert d["received_by"] == "2026-03-02" and d["days"] == 49
    w = made(cal, "GAPS", [year("2026-01-01", "2026-12-31")], accept=False)
    assert refused(w, "calendar_update") == ("E-SETTINGS-NOT-ACCEPTED", "settings")
    assert web(w, "calendar_list")["deadlines"] == []


@pytest.mark.req("TAX-027")
def test_a_changed_fact_moves_only_its_own_deadlines_and_keeps_the_reason(moving):
    w = moving
    before = {d["id"]: d for d in web(w, "calendar_list", details=True)["deadlines"]}
    change(w, **{"F-033": "700000.00"})  # above the business limit: two months instead of three
    r = web(w, "calendar_list")
    assert [(p["move"], p["title"], p["old_due"], p["new_due"]) for p in r["pending"]] == [
        ("CHANGE", "Corporate tax balance for the year to 2025-12-31", "2026-03-31", "2026-02-28"), ("CHANGE", "Corporate tax balance for the year to 2026-12-31", "2027-03-31", "2027-02-28")]
    r = web(w, "calendar_update")
    assert (r["new"], r["changed"], r["done"]) == (0, 2, 0)
    after = {d["id"]: d for d in web(w, "calendar_list", details=True)["deadlines"]}
    moved = {i for i in after if after[i]["version_no"] != before[i]["version_no"]}
    assert {after[i]["rule"] for i in moved} == {"T2-BALANCE"} and set(after) == set(before)
    d = one(w, "T2-BALANCE", due="2026-02-28")
    assert {k: d["changes"][0][k] for k in ("old_due", "new_due", "reason", "origin", "settings_version")} == {
        "old_due": "2026-03-31", "new_due": "2026-02-28", "reason": "Settings version 2.", "origin": "USER", "settings_version": 2}
    assert [c["new_due"] for c in d["changes"]] == ["2026-02-28", "2026-03-31"]
    # monthly GST/HST returns: the quarters that are also month-ends stay the same deadline, the others are new
    change(w, **{"F-039": "MONTHLY"})
    web(w, "calendar_update")
    assert len(table(web(w, "calendar_list"), "GST-RETURN")["GST-RETURN"]) == 15
    assert one(w, "GST-RETURN", due="2026-04-30")["version_no"] == 1
    # no dividends -> dividends -> none: the same deadline, never taken away
    change(w, **{"F-043": True})
    web(w, "calendar_update")
    t5 = one(w, "T5", due="2026-02-28")
    change(w, **{"F-043": False, "F-039": "QUARTERLY"})
    web(w, "calendar_update")
    d = one(w, "T5", id=t5["id"])
    assert (d["state"], d["why"], d.get("due")) == ("NOT_APPLICABLE", "NO_DIVIDENDS", None) and d["changes"][0]["reason"].endswith("No dividends or interest paid.")
    gone = [d for d in web(w, "calendar_list", all=True)["deadlines"] if d.get("why") == "REPLACED"]
    assert len(gone) == 10 and all(d["rule"] == "GST-RETURN" for d in gone)
    assert len(table(web(w, "calendar_list"), "GST-RETURN")["GST-RETURN"]) == 5


@pytest.mark.req("TAX-027")
def test_a_new_rule_version_touches_only_its_rule_and_needs_a_reason(moving):
    w, inst = moving, moving["inst"]
    old = inst.sql("SELECT pg_get_functiondef('tfai_calendar_rules()'::regprocedure)")[0][0]
    row = ("SELECT 'T4', 2, 'T4 slips and summary', '{\"month\": 3}'::jsonb, 'https://www.canada.ca/en/synthetic.html', date '2027-01-05', date '2027-01-06', '%s'")
    ids = {d["id"]: (d["version_no"], d.get("due")) for d in web(w, "calendar_list", all=True)["deadlines"]}
    try:
        for reason, good in (("", False), ("Synthetic: the CRA moved the day to the end of March", True)):
            inst.sql(old.replace("  VALUES\n", "  " + row % reason + "\n  UNION ALL VALUES\n"))
            if not good:
                assert refused(w, "calendar_update")[0] == "E-CALENDAR-REASON"
                assert {d["id"]: (d["version_no"], d.get("due")) for d in web(w, "calendar_list", all=True)["deadlines"]} == ids
        assert web(w, "calendar_update")["changed"] == 2
        now = {d["id"]: d for d in web(w, "calendar_list", all=True, details=True)["deadlines"]}
        moved = [d for i, d in now.items() if d["version_no"] != ids[i][0]]
        assert sorted((d["rule"], d["changes"][0]["old_due"], d["due"], d["rule_version"]) for d in moved) == [("T4", "2026-02-28", "2026-03-31", 2), ("T4", "2027-02-28", "2027-03-31", 2)]
        assert moved[0]["changes"][0]["reason"] == "Rule T4 version 2: Synthetic: the CRA moved the day to the end of March"
    finally:
        inst.sql(old)
    # a day is never changed without its reason, whoever tries
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        with pytest.raises(psycopg.Error, match="E-CALENDAR-REASON"):
            c.execute("UPDATE tfai_deadline SET due = due + 1 WHERE company_id = %s AND rule_id = 'T4' AND due IS NOT NULL", [w["cid"]])


@pytest.mark.req("TAX-026")
def test_the_user_marks_a_deadline_and_a_filed_return_is_done_by_its_record(cal):
    w = made(cal, "MARK", [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")])
    inst = cal
    web(w, "calendar_update")
    d = one(w, "GST-RETURN", due="2026-01-31")
    b = one(w, "T2-BALANCE", due="2026-03-31")
    assert refused(w, "calendar_mark", deadline_id=b["id"], done=True, day="2026-01-11") == ("E-INPUT", "day")  # not in the future
    assert refused(w, "calendar_mark", deadline_id=999999, done=True) == ("E-NOT-FOUND", "deadline_id")
    assert refused(w, "calendar_mark", deadline_id=b["id"]) == ("E-INPUT", "done")
    assert refused(w, "calendar_mark", deadline_id=b["id"], done=False) == ("E-CALENDAR-STATE", "deadline_id")
    # over MCP it is a proposal the user confirms
    r = inst.ok(w["owner"], "calendar_mark", company_id=w["cid"], deadline_id=b["id"], done=True, day="2026-01-09")
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION" and one(w, "T2-BALANCE", id=b["id"])["state"] == "OPEN"
    r = web(w, "decision_confirm", decision_id=r["decision_id"], decision_sha256=r["decision_sha256"])
    x = one(w, "T2-BALANCE", id=b["id"])
    assert (x["state"], x["done_on"], x["done_by"], x["changes"][0]["reason"]) == ("DONE", "2026-01-09", "USER", "Marked as done by the user.")
    assert web(w, "calendar_mark", deadline_id=b["id"], done=False, reason="The bank refused the payment")["deadline"]["state"] == "OPEN"
    # a return recorded as filed
    web(w, "gst_record", entries=[{"kind": "FILED", "period_end": "2025-12-31", "day": "2026-01-08", "amount": "100.00", "outside": True}])
    assert [p["move"] for p in web(w, "calendar_list")["pending"]] == ["DONE"]
    assert web(w, "calendar_update")["done"] == 1
    x = one(w, "GST-RETURN", id=d["id"])
    assert (x["state"], x["done_on"], x["done_by"]) == ("DONE", "2026-01-08", "RECORD")
    assert refused(w, "calendar_mark", deadline_id=d["id"], done=False) == ("E-CALENDAR-STATE", "deadline_id")
    ev = web(w, "gst_list", fiscal_year=2025)["events"][0]
    web(w, "gst_record", entries=[{"kind": "VOID", "event_id": ev["event_id"], "reason": "Recorded by mistake"}])
    web(w, "calendar_update")
    assert one(w, "GST-RETURN", id=d["id"])["changes"][0]["reason"] == "The record of filing was taken back."
    assert one(w, "GST-RETURN", id=d["id"])["state"] == "OPEN"


# ---------------------------------------------------------------- the daily run and Todoist (FU-61, FU-63)
def step(inst, name, **p):
    with psycopg.connect(bk_login(inst), autocommit=True) as c:
        return c.execute("SELECT tfai_bk.calendar_step(%s::jsonb, %s, %s::jsonb)", [json.dumps(binding_of(inst)), name, json.dumps(p)]).fetchone()[0]


class Todo:
    """What Todoist does with the commands the sync uses."""

    def __init__(self):
        self.projects, self.sections, self.tasks, self.notes, self.seen, self.n, self.log = {}, {}, {}, [], {}, 100, []
        self.clock = "2026-01-10T15:00:00Z"

    def new(self):
        self.n += 1
        return f"id{self.n}"

    def sync(self, commands):
        assert len(commands) <= 100
        ids, status = {}, {}
        for c in commands:
            if c["uuid"] in self.seen:  # the same command is not carried out twice
                status[c["uuid"]] = "ok"
                ids.update(self.seen[c["uuid"]])
                continue
            a, made = {k: ids.get(v, v) if isinstance(v, str) else v for k, v in c["args"].items()}, {}
            self.log.append(c["type"])
            if c["type"] == "project_add":
                made = {c["temp_id"]: self.new()}
                self.projects[made[c["temp_id"]]] = a["name"]
            elif c["type"] == "section_add":
                assert a["project_id"] in self.projects
                made = {c["temp_id"]: self.new()}
                self.sections[made[c["temp_id"]]] = a["name"]
            elif c["type"] == "item_add":
                assert a["project_id"] in self.projects and a["section_id"] in self.sections
                made = {c["temp_id"]: self.new()}
                self.tasks[made[c["temp_id"]]] = {"section": a["section_id"], "content": a["content"], "description": a["description"], "due": a["due"]["date"], "done": None, "added": f"{self.n:06d}"}
            elif c["type"] == "item_update":
                self.tasks[a["id"]].update(content=a["content"], description=a["description"], due=a["due"]["date"])
            elif c["type"] == "item_close":
                self.tasks[a["id"]]["done"] = self.clock
            elif c["type"] == "item_uncomplete":
                self.tasks[a["id"]]["done"] = None
            elif c["type"] == "note_add":
                self.notes.append((a["item_id"], a["content"]))
            else:
                raise AssertionError(c)
            ids.update(made)
            self.seen[c["uuid"]] = made
            status[c["uuid"]] = "ok"
        return ids, status

    def read(self, b):
        """What the Worker hands to the database: only tasks with a key or an associated id, and none of their other text."""
        out = []
        for i, t in self.tasks.items():
            m = re.search(r"TFAI-DL-([0-9]+)", t["description"])
            if t["done"] and datetime.fromisoformat(t["done"]) < datetime.fromisoformat(b["done_since"]):
                continue  # completed before the time asked for
            if m or i in b["tasks"]:
                out.append({"id": i, "section": t["section"], "key": m and m[1], "due": t["due"], "done": t["done"], "added": t["added"]})
        return {"project_id": next((i for i, n in self.projects.items() if n == "TaxFinanceAI"), None), "sections": [{"id": i, "name": n} for i, n in self.sections.items()], "tasks": out}

    def of(self, w):
        """{key number: task id} of the tasks in the section of a company."""
        name = w["content"]["profile"]["F-012"]
        out = {}
        for i, t in self.tasks.items():
            if self.sections[t["section"]] == name:
                out.setdefault(int(re.search(r"TFAI-DL-([0-9]+)", t["description"])[1]), []).append(i)
        return out


def run(inst, todo, lose=None, tick=True):
    """One run as the Worker does it. lose: 'before' or 'after' = the answer to the first write is lost, not carried out or carried out."""
    if tick:
        assert step(inst, "TICK")["failed"] == 0
    b = step(inst, "BEGIN", by="DAILY", token=True)
    if "run" not in b:
        return b
    for _ in range(9):
        p = step(inst, "PLAN", run=b["run"], **todo.read(b))
        if "end" in p:
            return p
        if lose:
            if lose == "after":
                todo.sync(p["commands"])
            return step(inst, "FAILED", run=b["run"], reason="UNKNOWN_OUTCOME")
        ids, status = todo.sync(p["commands"])
        r = step(inst, "RESULT", run=b["run"], ids=ids, status=status, more=p["more"])
        if "end" in r:
            return r
    raise AssertionError("the run does not end")


def open_ids(w):
    return {d["id"] for d in web(w, "calendar_list", all=True)["deadlines"] if d["state"] == "OPEN"}


@pytest.fixture(scope="module")
def pair(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "todo")
    at(inst, NOW)
    ws = [made(inst, n, [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], tax=t) for n, t in (("ALPHA", {}), ("BETA", {**NO_PAY, **NO_GST}))]
    return {"inst": inst, "a": ws[0], "b": ws[1], "todo": Todo()}


@pytest.mark.req("TAX-028")
def test_the_daily_run_makes_one_task_for_each_deadline_in_the_section_of_its_company(pair):
    inst, a, b, todo = pair["inst"], pair["a"], pair["b"], pair["todo"]
    assert run(inst, todo) == {"ok": True, "end": "OFF"} and todo.log == []  # the calendar is there, Todoist is off until the user sets it
    assert open_ids(a) and open_ids(b)
    for w in (a, b):
        web(w, "calendar_set", todoist=True)
    assert run(inst, todo) == {"ok": True, "end": "OK"}
    assert list(todo.projects.values()) == ["TaxFinanceAI"] and sorted(todo.sections.values()) == ["S-ALPHA", "S-BETA"]
    for w in (a, b):
        assert set(todo.of(w)) == open_ids(w) and all(len(v) == 1 for v in todo.of(w).values())  # what does not apply has no task
        for d in web(w, "calendar_list")["deadlines"]:
            if d["state"] == "OPEN":
                t = todo.tasks[todo.of(w)[d["id"]][0]]
                assert (t["content"], t["due"], d["todoist"]) == (d["title"], d["due"], "LINKED") and "https://www.canada.ca/en/" in t["description"]
    n = len(todo.log)
    for _ in range(3):
        assert run(inst, todo) == {"ok": True, "end": "OK"}
    assert len(todo.log) == n


@pytest.mark.req("TAX-028")
def test_a_change_updates_its_task_and_what_no_longer_applies_is_closed_with_a_comment(pair):
    inst, b, todo = pair["inst"], pair["b"], pair["todo"]
    d = one(b, "T2-BALANCE", due="2026-03-31")
    task = todo.of(b)[d["id"]][0]
    inst_id = {x["id"] for x in web(b, "calendar_list")["deadlines"] if x["rule"] == "T2-INSTALMENT" and x["state"] == "OPEN"}
    change(b, **{"F-033": "700000.00", "F-035": "NONE"})
    assert run(inst, todo)["end"] == "OK"
    assert todo.tasks[task]["due"] == "2026-02-28" and todo.tasks[task]["done"] is None
    said = [c for i, c in todo.notes if i == task]
    assert len(said) == 1 and said[0].startswith("Due date changed from 2026-03-31 to 2026-02-28. Settings version 2.") and "canada.ca" in said[0]
    closed = {todo.of(b)[i][0] for i in inst_id}
    assert closed and all(todo.tasks[i]["done"] for i in closed)
    assert closed <= {t for t, c in todo.notes if c.startswith("No longer applicable. Settings version 2: the settings give other periods now.")}, todo.notes
    n = (len(todo.log), len(todo.notes))
    assert run(inst, todo)["end"] == "OK" and (len(todo.log), len(todo.notes)) == n
    # they apply again: the same tasks are opened, none is made
    change(b, **{"F-035": "QUARTERLY"})
    assert run(inst, todo)["end"] == "OK"
    assert not any(todo.tasks[i]["done"] for i in closed) and "item_add" not in todo.log[n[0]:]


@pytest.mark.req("TAX-028")
def test_what_the_user_does_in_todoist_comes_back(pair):
    inst, a, todo = pair["inst"], pair["a"], pair["todo"]
    d = one(a, "T4", due="2026-02-28")
    task = todo.of(a)[d["id"]][0]
    todo.tasks[task]["done"] = "2026-01-10T03:30:00Z"  # the evening before in Ontario
    assert run(inst, todo)["end"] == "OK"
    x = one(a, "T4", id=d["id"])
    assert (x["state"], x["done_on"], x["done_by"], x["changes"][0]["reason"]) == ("DONE", "2026-01-09", "TODOIST", "Completed in Todoist.")
    todo.tasks[task]["done"] = None
    assert run(inst, todo)["end"] == "OK"
    assert one(a, "T4", id=d["id"])["state"] == "OPEN"
    todo.tasks[task]["due"] = "2026-06-01"  # the day is the day of the CRA
    n = len(todo.notes)
    assert run(inst, todo)["end"] == "OK"
    assert todo.tasks[task]["due"] == "2026-02-28" and len(todo.notes) == n + 1 and "kept by TaxFinanceAI" in todo.notes[-1][1]
    # done here: closed there, once
    web(a, "calendar_mark", deadline_id=d["id"], done=True)
    assert run(inst, todo)["end"] == "OK"
    assert todo.tasks[task]["done"] and todo.notes[-1] == (task, "Done on 2026-01-10. Marked as done by the user.")
    n = len(todo.log)
    assert run(inst, todo)["end"] == "OK" and len(todo.log) == n
    # opened again a month later: the same task, not a second one
    at(inst, datetime(2026, 2, 12, 15, tzinfo=UTC))
    todo.clock = "2026-02-12T15:00:00Z"
    assert run(inst, todo)["end"] == "OK"
    web(a, "calendar_mark", deadline_id=d["id"], done=False)
    n = len(todo.tasks)
    assert run(inst, todo)["end"] == "OK"
    assert todo.tasks[task]["done"] is None and len(todo.tasks) == n and all(len(v) == 1 for v in todo.of(a).values())
    web(a, "calendar_mark", deadline_id=d["id"], done=True)
    assert run(inst, todo)["end"] == "OK"
    at(inst, NOW)


@pytest.mark.req("TAX-028")
@pytest.mark.parametrize("lose", ["before", "after"])
def test_a_lost_answer_is_settled_by_reading_back(pair, lose):
    inst, b, todo = pair["inst"], pair["b"], pair["todo"]
    change(b, **{"F-043": lose == "before"})
    if lose == "after":
        change(b, **{"F-043": False, "F-041": True, "F-042": "RP0001"})
    before = len(todo.tasks)
    r = run(inst, todo, lose=lose)
    assert r == {"ok": True, "end": "SYNC_FAILED", "reason": "UNKNOWN_OUTCOME"}
    states = [x[0] for x in inst.sql("SELECT state FROM tfai_todo_link WHERE company_id = %s AND task_id IS NULL", [b["cid"]])]
    assert states == ["UNKNOWN"] * 2
    assert web(b, "calendar_list")["sync"]["state"] == "SYNC_FAILED"
    n, notes = todo.log.count("item_add"), len(todo.notes)
    assert run(inst, todo) == {"ok": True, "end": "OK"}
    assert len(todo.tasks) == before + 2 and all(len(v) == 1 for v in todo.of(b).values())
    assert todo.log.count("item_add") - n == (0 if lose == "after" else 2)
    if lose == "after":  # the closing of the T5 tasks was carried out: nothing is said again
        assert len(todo.notes) == notes
    assert inst.sql("SELECT count(*) FROM tfai_event_log WHERE code = 'SYNC_FAILED' AND state = 'OPEN'")[0][0] == 0


@pytest.mark.req("TAX-028")
def test_duplicates_and_foreign_tasks_are_named_and_left_alone(pair):
    inst, a, b, todo = pair["inst"], pair["a"], pair["b"], pair["todo"]
    d = one(a, "T2-RETURN", due="2026-06-30")
    task = todo.of(a)[d["id"]][0]
    copy, foreign = todo.new(), todo.new()
    todo.tasks[copy] = dict(todo.tasks[task], added="999999")
    beta = next(i for i, n in todo.sections.items() if n == "S-BETA")
    todo.tasks[foreign] = dict(todo.tasks[task], section=beta, due="2030-01-01", added="999999")
    planted = dict(todo.tasks[foreign])
    n = len(todo.log)
    for _ in range(3):
        assert run(inst, todo)["end"] == "OK"
    assert todo.log[n:] == ["note_add"] and todo.notes[-1] == (copy, f"duplicate of {task}; not used")
    assert todo.tasks[foreign] == planted and copy in todo.tasks
    assert [(o["kind"], o["key"]) for o in web(a, "calendar_list")["odd_tasks"]] == [("DUPLICATE", d["key"])]
    assert [(o["kind"], o["key"]) for o in web(b, "calendar_list")["odd_tasks"]] == [("OTHER_COMPANY", d["key"])]
    del todo.tasks[copy], todo.tasks[foreign]  # the user cleans up
    assert run(inst, todo)["end"] == "OK"
    assert web(a, "calendar_list")["odd_tasks"] == web(b, "calendar_list")["odd_tasks"] == []


@pytest.mark.req("TAX-028")
def test_a_second_run_ends_and_a_refused_token_leaves_the_deadlines(pair):
    inst, a, todo = pair["inst"], pair["a"], pair["todo"]
    before = web(a, "calendar_list")["deadlines"]
    with psycopg.connect(inst.super_url()) as c:  # the lock is held elsewhere
        c.execute("SELECT pg_advisory_xact_lock(hashtextextended('tfai-todoist-sync', 0))")
        assert step(inst, "BEGIN", by="USER", token=True) == {"ok": False, "code": "BUSY"}
    b = step(inst, "BEGIN", by="USER", token=True)
    assert step(inst, "BEGIN", by="DAILY", token=True) == {"ok": False, "code": "BUSY"}  # a run is going on
    assert step(inst, "PLAN", run="00000000-0000-0000-0000-000000000000", **todo.read(b)) == {"ok": False, "code": "BUSY"}
    assert web(a, "calendar_list")["sync"]["running"] is True
    assert step(inst, "FAILED", run=b["run"], reason="AUTH") == {"ok": True, "end": "SYNC_FAILED", "reason": "AUTH"}
    s = web(a, "calendar_list")
    assert (s["sync"]["state"], s["sync"]["reason"], s["sync"]["running"]) == ("SYNC_FAILED", "AUTH", False) and s["deadlines"] == before
    assert step(inst, "BEGIN", by="DAILY", token=False) == {"ok": True, "end": "SYNC_FAILED", "reason": "NO_TOKEN"}
    assert [x[0] for x in inst.sql("SELECT text FROM tfai_event_log WHERE code = 'SYNC_FAILED' AND state = 'OPEN'")][0].startswith("The Todoist sync failed: Todoist refused the token.")
    assert run(inst, todo)["end"] == "OK"
    # a run that never came back: the lease ends, what it had handed out is unknown
    change(a, **{"F-043": True})
    step(inst, "TICK")
    b = step(inst, "BEGIN", by="DAILY", token=True)
    assert len(step(inst, "PLAN", run=b["run"], **todo.read(b))["commands"]) == 2
    at(inst, datetime(2026, 1, 10, 15, 6, tzinfo=UTC))
    n = len(todo.tasks)
    assert run(inst, todo)["end"] == "OK" and len(todo.tasks) == n + 2
    at(inst, NOW)
    # the entry is closed to the application login and to a build that does not fit
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c, pytest.raises(psycopg.Error, match="permission denied"):
        c.execute("SELECT public.tfai_calendar_step('{}', 'TICK', '{}')")
    with psycopg.connect(bk_login(inst), autocommit=True) as c:
        assert c.execute("SELECT tfai_bk.calendar_step('{}', 'TICK', '{}')").fetchone()[0] == {"ok": False, "code": "E-BINDING-MISMATCH"}


# R-133 (18.3; next version, step 5): net tax of 2025 of 4,000.10; three quarters of 1,000.03 and the last one of 1,000.01
@pytest.mark.req("TAX-022")
def test_an_instalment_of_the_hst_shows_its_amount_and_what_it_rests_on(cal):
    w = made(cal, "HSTPAY", [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], tax={"F-039": "ANNUAL", "F-040": True, "F-035": "NONE", **NO_PAY})
    web(w, "gst_record", entries=[{"kind": "FILED", "period_end": "2025-12-31", "day": "2026-01-08", "amount": "4000.10", "outside": True}])
    web(w, "calendar_update")

    def shown(rows):
        return {d["to"]: tuple(d.get(k) for k in ("due", "amount", "paid", "basis", "basis_to", "no_amount")) for d in rows if d["rule"] == "GST-INSTALMENT"}

    parts = {"2025-12-31": ("2026-01-31", None, None, None, None, "FIRST_YEAR"), **{q: (due, amount, 0, "FILED", "2025-12-31", None) for q, due, amount in (
        ("2026-03-31", "2026-04-30", 100003), ("2026-06-30", "2026-07-31", 100003), ("2026-09-30", "2026-10-31", 100003), ("2026-12-31", "2027-01-31", 100001))}}
    assert shown(web(w, "calendar_list")["deadlines"]) == parts
    # on the Home page with what was paid; the amount goes to no other service
    at(cal, datetime(2026, 4, 10, 15, tzinfo=UTC))
    web(w, "gst_record", entries=[{"kind": "INSTALMENT", "period_end": "2026-12-31", "day": "2026-04-09", "amount": "600.00"}])
    assert shown(web(w, "worklist")["overview"]["deadlines"]) == {"2025-12-31": parts["2025-12-31"], "2026-03-31": ("2026-04-30", 100003, 60000, "FILED", "2025-12-31", None)}
    said = cal.sql("SELECT tfai_todo_text(d)::text FROM tfai_deadline d WHERE d.company_id = %s AND d.rule_id = 'GST-INSTALMENT' AND d.to_date = '2026-03-31'", [w["cid"]])[0][0]
    assert "1000.03" not in said and "100003" not in said and "4000" not in said
    at(cal, NOW)


@pytest.mark.req("TAX-026")
def test_reminders_come_once_for_each_day_set_and_end_with_the_deadline(cal):
    w = made(cal, "REMIND", [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")], tax={**NO_PAY, "F-035": "NONE"})
    inst = cal

    def said(state="OPEN"):
        return [x[0] for x in inst.sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND kind = 'REMINDER' AND code = 'DEADLINE_DUE' AND state = %s ORDER BY id", [w["cid"], state])]

    assert web(w, "calendar_set", remind_days=[1, 7, 30, 7])["settings"]["remind_days"] == [30, 7, 1]
    assert refused(w, "calendar_set", remind_days=[]) == refused(w, "calendar_set", remind_days=[121]) == ("E-INPUT", "remind_days")
    name = "GST/HST return and payment for 2025-10-01 to 2025-12-31"
    for day, text in ((10, f"{name} is due on 2026-01-31, in 21 day(s)."), (11, None), (24, f"{name} is due on 2026-01-31, in 7 day(s)."), (30, f"{name} is due on 2026-01-31, in 1 day(s).")):
        at(inst, datetime(2026, 1, day, 15, tzinfo=UTC))
        old = said()
        step(inst, "TICK")
        step(inst, "TICK")
        assert said() == ([text] if text else old), day
    # the Home page has what is late or due within 30 days, the late one first (FU-62)
    home = [(d["rule"], d["due"], d["days"]) for d in web(w, "worklist")["overview"]["deadlines"]]
    assert home == [("GST-RETURN", "2026-01-31", 1)]
    at(inst, datetime(2026, 2, 1, 15, tzinfo=UTC))
    assert [(d["rule"], d["days"]) for d in web(w, "worklist")["overview"]["deadlines"]] == [("GST-RETURN", -1)]
    step(inst, "TICK")
    assert said()[0] == f"{name} was due on 2026-01-31 and is not marked as done."
    web(w, "calendar_mark", deadline_id=one(w, "GST-RETURN", due="2026-01-31")["id"], done=True)
    step(inst, "TICK")
    assert not [t for t in said() if t.startswith(name)] and len([t for t in said("CLOSED") if t.startswith(name)]) == 4
    at(inst, NOW)


def test_the_migration_is_reversible_and_history_stops_it(pair, tmp_path_factory, bootstrapped):
    pair["inst"].forget_marks()
    with pytest.raises(AssertionError, match="E-CALENDAR-HISTORY"):
        pair["inst"].manage("migrate", "--database", "operator", "banking", "0040_gst")
    inst = world(tmp_path_factory, "calrev")
    now, functions = _head(inst), _functions(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0040_gst")
    assert _head(inst) == 54
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now == 78 and _functions(inst) == functions
