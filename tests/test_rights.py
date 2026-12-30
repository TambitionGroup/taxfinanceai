"""TFAI-DEC-NEXT-002, step 3 of the next version, K3: the rights of the four roles (schema head 66; TFAI-NVR-002 OD-120, OD-164 to OD-167; R-002, R-010,
R-011, R-013, R-014, R-016 to R-020, R-023, R-025 to R-027, R-149, R-164, R-194, R-200, R-202, R-204, R-206; criteria 4.1 to 4.5, 4.7, 4.11 to
4.15, 4.18, 4.26 to 4.29, 4.31, 4.32, 4.34). One platform
with two own companies of its administrator (one of them the development and test company), a CPA who joined it and holds two companies of their users, the
same CPA and another one added to an own company, and a user in each company of the CPA. A person signs in as the Worker signs them in and calls as the web
app calls; an AI calls over its connection; the tables are asked with the login of the web app. Every address, name and amount is made up."""
import json
import uuid
from datetime import datetime, timedelta, timezone

import psycopg
import pytest

from .b19_world import BANK_MAP, Books, Inst
from .conftest import synth_email
from .test_editions import admin, edition
from .test_pages import page
from .test_r1c_clients import did, enter, use
from .test_wp02_intake import at
from .test_wui_folders import _functions, _head

GMAIL = {n: f"{n}.rights@gmail.com" for n in ("ada", "ben", "cy", "dot", "uma", "uri")}
NAME = {"ada": "Ada Example", "ben": "Ben Example", "cy": "Cy Example", "dot": "Dot Example"}
# what stands in one company only: found anywhere else it has leaked
MARKED = {"O1": "QUARTZ-LANTERN", "O2": "COPPER-HERON", "K1": "VIOLET-ANVIL", "K2": "AMBER-THISTLE"}
STEP3 = ("cpa_add", "person_list", "person_end", "holder_offer", "holder_accept", "holder_offer_end", "holder_offer_list", "cpa_admit", "cpa_list", "account_suspend", "company_mark_set",
         "platform_access_set", "platform_access_end", "platform_access_list")


def sign_in(w, n):
    r, s = enter(w, f"google-rights-{n}", GMAIL[n])
    did(r)
    w["s"][n] = s
    return s


def me(w, n):
    """The account as an AI connection or the database names it."""
    if n == "admin":
        return w["admin"]
    return {"id": w["inst"].sql("SELECT user_id FROM tfai_cpa_account WHERE gmail = %s UNION ALL SELECT user_id FROM tfai_client WHERE gmail = %s", [GMAIL[n], GMAIL[n]])[0][0]}


def by(w, n, tool, co=None, **p):
    """One call of the web app by this person."""
    p.update({"company_id": w[co]} if co else {})
    return admin(w, tool, **p) if n == "admin" else use(w, w["s"][n], tool, **p)


def ai(w, n, tool, co=None, **p):
    """One call of an AI connection in the name of this person; it knows more tools than the web app."""
    p.update({"company_id": w[co]} if co else {})
    return w["inst"].call(me(w, n), tool, **p)


def web(w):
    """The tools the web app offers; the others are used by an AI or by the Apps Script."""
    if "web" not in w:
        w["web"] = {n for n in tools(w, "true") if by(w, "admin", n, "O2", no_such_parameter=1).get("code") != "E-UNKNOWN-TOOL"}
        assert len(w["web"]) > 100
    return w["web"]


def call(w, n, tool, co=None, **p):
    """By the web app where it has the tool, else by an AI."""
    return (by if tool in web(w) else ai)(w, n, tool, co, **p)


def ask(w, uid, co, sql, *args):
    """The database asked without a tool, with the login of the web app: the answer, or the refusal."""
    with psycopg.connect(w["inst"].app_dsn()) as c:
        c.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)", [str(uid), str(co)])
        try:
            r = c.execute(sql, args).fetchone()[0]
        except psycopg.Error as exc:
            return str(exc).splitlines()[0]
    return r["code"] if isinstance(r, dict) and r.get("ok") is False else r


def denied(w, action, uid, co=None):
    return [c for (c,) in w["inst"].sql("SELECT detail ->> 'code' FROM tfai_audit_event WHERE action = %s AND actor_user_id = %s AND company_id IS NOT DISTINCT FROM %s ORDER BY id", [action, uid, co])]


def tools(w, where):
    return [n for (n,) in w["inst"].sql(f"SELECT name FROM tfai_tool WHERE {where} ORDER BY name")]


def rows_of(w, co):
    """How many rows each table holds for a company, the log apart."""
    inst = w["inst"]
    names = [t for (t,) in inst.sql("SELECT c.relname::text FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped "
                                    "WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relname NOT IN ('tfai_audit_event', 'tfai_event_log') ORDER BY 1")]
    return dict(inst.sql(" UNION ALL ".join(f"SELECT '{t}', count(*) FROM {t} WHERE company_id = %(c)s" for t in names), {"c": co}))


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("rights")
    inst = Inst("rgt", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-rgt"), "--password-file", str(pw))
    assert edition(inst, "PLATFORM")["edition"] == "PLATFORM"
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    w = {"inst": inst, "admin": {"id": uid, "email": email}, "s": {}}
    # two own companies of the administrator, with a bank line and an entry each; the second is the development and test company
    for k, n in (("O1", "RGA"), ("O2", "RGB")):
        w["books" + k] = Books(inst, n, owner=w["admin"])
        w[k] = w["books" + k].cid
        w["books" + k].approved()
    did(by(w, "admin", "company_mark_set", "O2", marked=True))
    # a CPA who joined the platform opens two companies of their own users
    did(by(w, "admin", "cpa_admit", gmail=GMAIL["ada"], name=NAME["ada"]))
    ada = sign_in(w, "ada")
    for k, n, u in (("K1", "RGK", "uma"), ("K2", "RGL", "uri")):
        w[k] = did(use(w, ada, "company_create", legal_name=f"CO-{n} Synthetic", code=n))["company_id"]
        did(by(w, "ada", "client_set", k, gmail=GMAIL[u], month_limit="744"))
        sign_in(w, u)
        inst.settle(me(w, "ada"), "profile_set", company_id=w[k], fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")
    # the same CPA and another one work in the first own company; a third one works in the second for a while
    for n, k in (("ada", "O1"), ("ben", "O1")):
        did(by(w, "admin", "cpa_add", k, gmail=GMAIL[n], name=NAME[n]))
    sign_in(w, "ben")
    for k, text in MARKED.items():
        did(by(w, "admin" if k[0] == "O" else "ada", "todo_add", k, title=f"Matter {text}", detail=f"Synthetic detail {text}"))
    return w


# 4.1, 4.18 (R-016, R-164, R-204)
def test_an_added_cpa_works_at_once_and_the_owner_stays_the_holder(rw):
    w, o1 = rw, rw["O1"]
    seen = {c["company_id"]: c for c in did(by(w, "ada", "company_list"))["companies"]}
    assert [(seen[w[k]]["kind"], seen[w[k]]["role"], seen[w[k]]["holder"]) for k in ("O1", "K1", "K2")] == [("OWN", "CPA", False), ("CPA", "CPA", True), ("CPA", "CPA", True)]
    r = did(by(w, "ben", "company_list"))
    assert ([c["company_id"] for c in r["companies"]], r.get("may_open"), r["administrator"]) == ([o1], None, False)
    # the work: a matter for the owner, and the lines of the bank statement
    did(by(w, "ben", "todo_add", "O1", title="A synthetic question of the added CPA"))
    lines = did(by(w, "ben", "line_confirm_list", "O1"))["lines"]
    assert len(lines) == 1
    did(by(w, "ben", "line_confirm", "O1", statements=[{"statement_id": lines[0]["statement_id"], "lines": lines[0]["mark"]}]))
    assert w["inst"].sql("SELECT tfai_line_counts(company_id, id) FROM tfai_txn_line WHERE company_id = %s", [o1]) == [(True,)]
    p = did(by(w, "admin", "person_list", "O1"))
    assert (p["kind"], p["you_hold"], [h["name"] for h in p["holders"]]) == ("OWN", True, [w["admin"]["email"]])
    assert {(x["name"], x["role"], x.get("holder", False)) for x in p["people"]} >= {(w["admin"]["email"], "OWNER", True), (NAME["ada"], "CPA", False), (NAME["ben"], "CPA", False)}
    # the address of a person is told to the holder alone
    assert {x.get("gmail") for x in p["people"]} - {None} == {GMAIL["ada"], GMAIL["ben"]}
    assert all("gmail" not in x for x in did(by(w, "ben", "person_list", "O1"))["people"])
    assert by(w, "admin", "cpa_add", "O1", gmail=GMAIL["ben"], name=NAME["ben"])["code"] == "E-PERSON-PRESENT"
    assert by(w, "ada", "cpa_add", "K1", gmail=GMAIL["ben"], name=NAME["ben"])["code"] == "E-PERSON-ROLE"  # a company of a CPA has one CPA


# 4.1, 4.26 (R-016, R-194)
def test_nobody_but_the_holder_resets_archives_or_deletes(rw):
    w, inst = rw, rw["inst"]
    before, state = rows_of(w, w["O1"]), "SELECT workspace_state, archived_at, legal_name FROM tfai_company WHERE id = ANY (%s::uuid[]) ORDER BY id"
    here = inst.sql(state, [[w["O1"], w["K1"]]])
    ways = ("RESET", "ARCHIVE", "DELETE")
    # the added CPAs, also the one who holds companies elsewhere: by a call and by the function behind it
    for n in ("ada", "ben"):
        sign_in(w, n)
        assert [by(w, n, "reset_request", "O1", action=a, scope="COMPANY")["code"] for a in ways] == ["E-HOLDER-ONLY"] * 3
        assert [ask(w, me(w, n)["id"], w["O1"], "SELECT tfai_reset_open(%s, 'COMPANY')", a) for a in ways] == ["E-HOLDER-ONLY"] * 3
        assert denied(w, "DENY_RESET", me(w, n)["id"], w["O1"]) == ["E-HOLDER-ONLY"] * 6  # each attempt is in the log of the company
    # the user of a company, and the administrator for a company of a CPA
    assert [by(w, "uma", "reset_request", "K1", action=a, scope="COMPANY")["code"] for a in ways] == ["E-AUTH-ROLE"] * 3
    assert [ask(w, me(w, "uma")["id"], w["K1"], "SELECT tfai_reset_open(%s, 'COMPANY')", a) for a in ways] == ["E-HOLDER-ONLY"] * 3
    assert [by(w, "admin", "reset_request", "K1", action=a, scope="COMPANY")["code"] for a in ways] == ["E-NOT-FOUND"] * 3
    assert [ask(w, w["admin"]["id"], w["K1"], "SELECT tfai_reset_open(%s, 'COMPANY')", a) for a in ways] == ["E-NOT-FOUND"] * 3
    # an AI in the name of the holder
    for a in ways:
        assert inst.call(w["admin"], "reset_request", company_id=w["O1"], action=a, scope="COMPANY")["code"] == "E-RESET-WEB-ONLY"
        assert ask(w, w["admin"]["id"], w["O1"], "SELECT tfai_tool_reset_request(%s::jsonb)", json.dumps({"action": a, "scope": "COMPANY"})) == "E-RESET-WEB-ONLY"
    assert inst.sql("SELECT count(*) FROM tfai_reset_request") == [(0,)] and inst.sql(state, [[w["O1"], w["K1"]]]) == here and rows_of(w, w["O1"]) == before
    # and whatever else belongs to the holder: who is added, who takes over, the Drive, the end of the company here
    names = tools(w, "allowed_to = 'HOLDER'")
    assert {"cpa_add", "holder_offer", "client_set", "platform_access_set", "drive_root_request", "agent_bind", "company_offboard"} <= set(names)
    assert {n: inst.call(me(w, "ben"), n, company_id=w["O1"])["code"] for n in names} == dict.fromkeys(names, "E-HOLDER-ONLY")
    assert rows_of(w, w["O1"]) == before


# 4.2, 4.14 (R-017, R-027, R-149)
def test_a_company_of_somebody_else_is_not_found_and_the_answer_names_the_own_companies(rw):
    w, inst = rw, rw["inst"]
    own = lambda r: {c["company_id"]: c.get("test_company", False) for c in r["companies"]}  # noqa: E731
    for n, foreign, mine in (("ada", "O2", {"O1", "K1", "K2"}), ("ben", "K1", {"O1"}), ("admin", "K1", {"O1", "O2"}), ("uri", "K1", {"K2"})):
        there, nowhere = (by(w, n, "inbox_list", company_id=x) for x in (w[foreign], str(uuid.uuid4())))
        assert there == nowhere and (there["ok"], there["code"]) == (False, "E-NOT-FOUND"), (n, there)
        assert own(there) == {w[k]: n == "admin" and k == "O2" for k in mine}, n  # the mark is told to the administrator only
        assert w[foreign] not in json.dumps(there) and inst.sql("SELECT legal_name FROM tfai_company WHERE id = %s", [w[foreign]])[0][0] not in json.dumps(there), n
        assert "E-NOT-FOUND" in denied(w, "DENY_COMPANY_ACCESS", me(w, n)["id"])
    # the same for an AI program, and for a call that writes
    r = inst.call(w["admin"], "todo_add", company_id=w["K1"], title="Synthetic")
    assert (r["code"], set(own(r))) == ("E-NOT-FOUND", {w["O1"], w["O2"]})
    # an object of the own company that does not exist says nothing about companies
    r = ai(w, "admin", "source_get", "O1", source_id=str(uuid.uuid4()))
    assert r["code"] == "E-NOT-FOUND" and "companies" not in r


# 4.3, 4.27, 4.28 (R-010, R-018, R-200)
def test_the_administrator_sees_the_own_companies_and_no_row_of_a_company_of_a_cpa(rw):
    w, inst = rw, rw["inst"]
    r = did(by(w, "admin", "company_list"))
    assert {c["company_id"]: (c["kind"], c.get("test_company", False)) for c in r["companies"]} == {w["O1"]: ("OWN", False), w["O2"]: ("OWN", True)}
    assert r["administrator"] is True and {c["company_id"] for c in did(by(w, "admin", "client_list"))["clients"]} == {w["O1"], w["O2"]}
    p = did(page(w, w["admin"], {"name": "todo", "tool": "todo_list"}, {"name": "settings", "tool": "settings_get"}, company=w["K1"]))
    assert "company" not in p and p["results"] == [] and w["K1"] not in json.dumps(p) and MARKED["K1"] not in json.dumps(p)
    # the CPAs are listed with counts, never with the names of their companies
    r = did(by(w, "admin", "cpa_list"))
    a = next(x for x in r["cpas"] if x["name"] == NAME["ada"])
    assert (a["admitted"], a["suspended"], a["companies_held"], a["companies_added_to"]) == (True, False, 2, 1) and "CO-" not in json.dumps(r)
    # every table the web app may read, asked for this company in the name of the administrator, and once in the name of its CPA
    tables = [t for (t,) in inst.sql("SELECT c.relname::text FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped "
                                     "WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND has_table_privilege('tfai_app', c.oid, 'SELECT') ORDER BY 1")]
    assert len(tables) > 40
    found = {}
    for n in ("admin", "ada"):
        with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
            c.execute("SELECT set_config('app.user_id', %s, false), set_config('app.company_id', %s, false)", [str(me(w, n)["id"]), w["K1"]])
            found[n] = {t for t in tables if c.execute(f"SELECT count(*) FROM {t} WHERE company_id = %s", [w["K1"]]).fetchone()[0]}  # noqa: S608
            assert (c.execute("SELECT count(*) FROM tfai_company WHERE id = %s", [w["K1"]]).fetchone()[0] == 1) is (n == "ada")
    assert found["admin"] == set() and {"tfai_membership", "tfai_settings_version"} <= found["ada"]


# 4.4, 4.13 (R-002, R-010, R-011, R-025)
def test_a_user_reaches_no_step_of_the_people_and_reads_nothing_of_the_work_of_an_ai(rw):
    w, inst = rw, rw["inst"]
    text = "Compare the synthetic HARBOUR-SPARROW invoices"
    did(by(w, "ada", "skill_release_activate", "K1"))
    ai = me(w, "ada")
    t = did(inst.call(ai, "task_create", company_id=w["K1"], purpose=text, skill_key="RECONCILE_MONTH_V1"))
    did(inst.call(ai, "task_run_start", company_id=w["K1"], task_id=t["task_id"], task_version=t["task_version"], host_label="Claude"))
    assert "HARBOUR-SPARROW" in json.dumps(did(by(w, "ada", "task_list", "K1")))
    used = dict(inst.sql("SELECT name, client_use FROM tfai_tool"))
    assert {used[n] for n in STEP3} == {"NO"}
    for n in STEP3:
        assert by(w, "uma", n, "K1")["code"] == "E-AUTH-ROLE", n
    for n in ("task_list", "invoice_mark", "line_confirm", "extraction_confirm", "year_review_set"):
        assert by(w, "uma", n, "K1")["code"] == "E-AUTH-ROLE", n
    # everything a user may read, asked one after the other: the list of open work too
    read = [n for n in used if used[n] == "READ" and n in web(w)]
    answers = {n: by(w, "uma", n, "K1") for n in read}
    assert len(read) > 20 and answers["todo_list"]["ok"] and answers["log_list"]["ok"]
    assert [n for n, r in answers.items() if "SPARROW" in json.dumps(r)] == []
    did(inst.call(ai, "task_cancel", company_id=w["K1"], task_id=t["task_id"], task_version=did(inst.call(ai, "task_get", company_id=w["K1"], task_id=t["task_id"]))["task_version"]))


# 4.5, 4.7 (R-013, R-014)
def test_an_access_that_ended_is_refused_on_the_open_page_and_the_records_keep_the_name(rw):
    w, inst = rw, rw["inst"]
    did(by(w, "admin", "cpa_add", "O2", gmail=GMAIL["cy"], name=NAME["cy"]))
    sign_in(w, "cy")
    did(by(w, "cy", "todo_add", "O2", title="A synthetic matter of Cy"))
    before = rows_of(w, w["O2"])
    line = next(x for x in did(by(w, "admin", "person_list", "O2"))["people"] if x["name"] == NAME["cy"])
    assert line["added_by"] == w["admin"]["email"] and "until" not in line
    did(by(w, "admin", "person_end", "O2", member_id=line["member_id"]))
    # the page was open: the next call of the same session is refused and says why, and so are reads
    for tool, p in (("todo_add", {"title": "Synthetic"}), ("todo_list", {}), ("person_list", {})):
        r = by(w, "cy", tool, "O2", **p)
        assert (r["code"], r["reason"], r["companies"]) == ("E-NOT-FOUND", "ACCESS_ENDED", []), tool
    assert did(by(w, "cy", "company_list"))["companies"] == []
    ended = next(x for x in did(by(w, "admin", "person_list", "O2"))["people"] if x["name"] == NAME["cy"])
    assert (ended["member_id"], ended["since"], ended["ended_by"]) == (line["member_id"], line["since"], w["admin"]["email"]) and ended["until"] > ended["since"]
    assert rows_of(w, w["O2"]) == before  # nothing is deleted
    assert inst.sql("SELECT tfai_person_name(created_by_id) FROM tfai_client_todo WHERE company_id = %s AND title = 'A synthetic matter of Cy'", [w["O2"]]) == [(NAME["cy"],)]
    # added again, the CPA gets a new line and the old one stays
    did(by(w, "admin", "cpa_add", "O2", gmail=GMAIL["cy"], name=NAME["cy"]))
    did(by(w, "cy", "todo_list", "O2"))
    lines = [x for x in did(by(w, "admin", "person_list", "O2"))["people"] if x["name"] == NAME["cy"]]
    assert sorted("until" in x for x in lines) == [False, True]
    # an added CPA ends nobody else's access, and leaves without asking; the holder does not leave while nobody else holds the company
    people = did(by(w, "cy", "person_list", "O2"))["people"]
    mine, holder = (next(x["member_id"] for x in people if x.get(k)) for k in ("you", "holder"))
    other = next(x["member_id"] for x in people if x["role"] == "OWNER" and not x.get("holder"))
    assert by(w, "cy", "person_end", "O2", member_id=other)["code"] == "E-HOLDER-ONLY"
    assert by(w, "admin", "person_end", "O2", member_id=holder)["code"] == "E-HOLDER-LEAVE"
    assert inst.call(w["admin"], "person_end", company_id=w["O2"], member_id=mine)["code"] == "E-USER-ACTION-REQUIRED"  # never an AI
    did(by(w, "cy", "person_end", "O2", member_id=mine))
    assert by(w, "cy", "todo_list", "O2")["reason"] == "ACCESS_ENDED"
    assert [a for (a,) in inst.sql("SELECT action FROM tfai_audit_event WHERE company_id = %s AND action IN ('CPA_ADDED', 'PERSON_ENDED') ORDER BY id", [w["O2"]])] == ["CPA_ADDED", "PERSON_ENDED"] * 2


# 4.12 (R-010, R-023, R-204)
def test_what_a_cpa_answers_for_is_done_by_the_cpa_where_there_is_one(rw):
    w = rw
    names = tools(w, "allowed_to = 'CPA_FIRST'")
    assert {"year_review_set", "reconciliation_run", "workpaper_conclude", "year_status_transition", "cpa_package"} <= set(names)
    assert {n: call(w, "admin", n, "O1")["code"] for n in names} == dict.fromkeys(names, "E-CPA-DOES")
    assert next(c for c in did(by(w, "admin", "company_list"))["companies"] if c["company_id"] == w["O1"])["cpa_does"] is True
    # the second own company has no CPA: its owner does this work, and what is still refused is refused for the work itself
    assert not [n for n in names if call(w, "admin", n, "O2").get("code") in ("E-CPA-DOES", "E-HOLDER-ONLY", "E-AUTH-ROLE", "E-ADMIN-ONLY")]
    r = by(w, "admin", "year_review_set", "O2", act="REVIEWED", fiscal_year=2026, period_end="2026-12-31")
    assert r["ok"] is True or r["code"] == "E-REVIEW-OPEN", r
    # for the CPA of the company the same step is open, whoever holds the company
    for k in ("O1", "K1"):
        r = by(w, "ada", "year_review_set", k, act="REVIEWED", fiscal_year=2026, period_end="2026-12-31")
        assert r["ok"] is True or r["code"] == "E-REVIEW-OPEN", (k, r)


# 4.15 (R-026)
def test_every_tool_refuses_a_parameter_it_does_not_name(rw):
    w, inst = rw, rw["inst"]
    names = tools(w, "true")
    assert len(names) == 338 and tools(w, "params IS NULL") == []
    wrong = {}
    for n in names:
        r = inst.call(w["admin"], n, company_id=w["O2"], no_such_parameter="synthetic")
        if (r.get("ok"), r.get("code"), r.get("param")) != (False, "E-PARAM-UNKNOWN", "no_such_parameter"):
            wrong[n] = r
    assert wrong == {}


# 4.11 (R-020)
def test_a_suspended_account_reads_and_exports_and_changes_nothing(rw):
    w, inst = rw, rw["inst"]
    uid = me(w, "ada")["id"]
    assert by(w, "ada", "account_suspend", user_id=uid, suspended=True, reason="Synthetic reason")["code"] == "E-NOT-FOUND"
    r = did(by(w, "admin", "account_suspend", user_id=uid, suspended=True, reason="Synthetic reason"))["cpa"]
    assert (r["suspended"], r["admitted"]) == (True, True)
    try:
        before = {k: rows_of(w, w[k]) for k in ("O1", "K1")}
        assert did(by(w, "ada", "company_list"))["suspended"] is True
        for n in ("todo_list", "settings_get", "transaction_list", "person_list", "log_list"):
            did(call(w, "ada", n, "K1"))
        assert did(ai(w, "ada", "full_export", "K1"))["label"] == "FULL EXPORT"
        # every change, in a company the CPA holds and in one they were added to, by the page and by an AI
        change = tools(w, "NOT read_only AND NOT while_suspended AND needs_company")
        for k in ("K1", "O1"):
            codes = {n: inst.call(me(w, "ada"), n, company_id=w[k])["code"] for n in change}
            assert set(codes.values()) <= {"E-ACCOUNT-SUSPENDED", "E-HOLDER-ONLY", "E-ADMIN-ONLY", "E-NOT-FOUND"} and codes["todo_add"] == "E-ACCOUNT-SUSPENDED", codes
        assert [by(w, "ada", n, **p)["code"] for n, p in (("company_create", {"legal_name": "CO-NO Synthetic"}), ("holder_accept", {"offer_id": str(uuid.uuid4())}))] == ["E-ACCOUNT-SUSPENDED"] * 2
        assert ask(w, uid, w["K1"], "SELECT tfai_reset_open('DELETE', 'COMPANY')") == "E-ACCOUNT-SUSPENDED"
        assert {k: rows_of(w, w[k]) for k in ("O1", "K1")} == before
    finally:
        did(by(w, "admin", "account_suspend", user_id=uid, suspended=False, reason="Synthetic reason ended"))
    did(by(w, "ada", "todo_add", "K1", title="Open again"))
    assert inst.sql("SELECT action, acted_as, detail ->> 'reason' FROM tfai_audit_event WHERE action LIKE 'ACCOUNT\\_%%' AND subject_ref = %s ORDER BY id", [f"user:{uid}"]) == [
        ("ACCOUNT_SUSPENDED", "ADMINISTRATOR", "Synthetic reason"), ("ACCOUNT_REOPENED", "ADMINISTRATOR", "Synthetic reason ended")]


# 4.27 (R-010, R-200)
def test_the_log_says_in_what_capacity_a_person_acted(rw):
    w, inst = rw, rw["inst"]
    did(by(w, "admin", "cpa_admit", gmail=GMAIL["dot"], name=NAME["dot"]))
    for n, k in (("admin", "O1"), ("ada", "O1"), ("ada", "K1")):
        did(by(w, n, "todo_add", k, title="Synthetic capacity"))
    t = did(by(w, "uma", "todo_list", "K1"))["open"][0]
    did(by(w, "uma", "todo_answer", "K1", todo_id=str(t["todo_id"]), answer="DONE", note="A synthetic answer"))
    last = lambda n, k, tool: inst.sql("SELECT acted_as FROM tfai_audit_event WHERE actor_user_id = %s AND company_id = %s AND action = 'CALL_CHANNEL' AND subject_ref = %s ORDER BY id DESC LIMIT 1",  # noqa: E731
                                       [me(w, n)["id"], w[k], f"tool:{tool}"])[0][0]
    assert [last(*x) for x in (("admin", "O1", "todo_add"), ("ada", "O1", "todo_add"), ("ada", "K1", "todo_add"), ("uma", "K1", "todo_answer"))] == ["OWNER", "CPA", "CPA", "CLIENT"]
    assert inst.sql("SELECT acted_as, company_id FROM tfai_audit_event WHERE action = 'CPA_ADMITTED' ORDER BY id DESC LIMIT 1") == [("ADMINISTRATOR", None)]


# 4.29 (R-019, R-200)
def test_the_administrator_reads_a_company_of_a_cpa_only_while_the_cpa_allows_it(rw):
    w, inst = rw, rw["inst"]
    t0 = datetime.now(timezone.utc) + timedelta(minutes=1)
    lists = lambda: {k: v for k, v in did(by(w, "admin", "company_list")).items() if k != "ok"}  # noqa: E731
    mine = lists()
    assert by(w, "admin", "platform_access_set", "O1", hours=24, reason="Synthetic")["code"] == "E-COMPANY-KIND"
    assert by(w, "ada", "platform_access_set", "K1", hours=48, reason="Synthetic")["code"] == "E-INPUT"
    assert by(w, "uma", "platform_access_set", "K1", hours=24, reason="Synthetic")["code"] == "E-AUTH-ROLE"
    assert inst.call(me(w, "ada"), "platform_access_set", company_id=w["K1"], hours=24, reason="Synthetic")["code"] == "E-USER-ACTION-REQUIRED"
    try:
        at(inst, t0)
        a = did(by(w, "ada", "platform_access_set", "K1", reason="A synthetic question"))  # one day when nothing else is said
        assert datetime.fromisoformat(a["ends_at"]) == t0 + timedelta(hours=24)
        assert by(w, "ada", "platform_access_set", "K1", hours=1, reason="Synthetic")["code"] == "E-ACCESS-OPEN"
        assert MARKED["K1"] in json.dumps(did(by(w, "admin", "todo_list", "K1")))
        did(by(w, "admin", "settings_get", "K1"))
        # reading only, this company only, a page only; the own lists do not change, and the tables open nothing
        before = rows_of(w, w["K1"])
        for n in tools(w, "NOT read_only AND needs_company"):
            if n in web(w):
                assert by(w, "admin", n, "K1")["code"] == "E-ACCESS-READ-ONLY", n
        assert rows_of(w, w["K1"]) == before
        assert by(w, "admin", "todo_list", "K2")["code"] == "E-NOT-FOUND" and inst.call(w["admin"], "todo_list", company_id=w["K1"])["code"] == "E-NOT-FOUND"
        assert lists() == mine and w["K1"] not in json.dumps(did(by(w, "admin", "client_list")))
        assert ask(w, w["admin"]["id"], w["K1"], "SELECT count(*) FROM tfai_membership WHERE company_id = %s", w["K1"]) == 0
        # the CPA sees every page with its time and who looked; the administrator sees what is open
        g = next(x for x in did(by(w, "ada", "platform_access_list"))["given"] if x["access_id"] == a["access_id"])
        assert (g["open"], g["hours"], g["reason"], g["legal_name"]) == (True, 24, "A synthetic question", "CO-RGK Synthetic")
        assert {x for v in g["views"] for x in v["what"]} == {"todo_list", "settings_get"} and {v["by"] for v in g["views"]} == {w["admin"]["email"]}
        assert [datetime.fromisoformat(v["at"]) for v in g["views"]] == [t0, t0]
        assert [x["company_id"] for x in did(by(w, "admin", "platform_access_list"))["open"]] == [w["K1"]]
        # it ends by a button, and by itself
        did(by(w, "ada", "platform_access_end", "K1", access_id=a["access_id"]))
        assert by(w, "admin", "todo_list", "K1")["code"] == "E-NOT-FOUND"
        did(by(w, "ada", "platform_access_set", "K1", hours=1, reason="A second question"))
        did(by(w, "admin", "todo_list", "K1"))
        at(inst, t0 + timedelta(minutes=61))
        assert by(w, "admin", "todo_list", "K1")["code"] == "E-NOT-FOUND" and did(by(w, "admin", "platform_access_list"))["open"] == []
    finally:
        inst.sql("DELETE FROM tfai_clock_override")
    assert denied(w, "DENY_COMPANY_ACCESS", w["admin"]["id"]).count("E-ACCESS-READ-ONLY") > 50


# 4.32, 4.34 (R-202, R-206)
def test_nothing_of_one_company_shows_in_another_whoever_looks(rw):
    w, inst = rw, rw["inst"]
    # a standing instruction for "all companies" means the companies held by the person who gave it
    for n, k in (("admin", "O1"), ("ada", "K1")):
        did(ai(w, n, "requirement_add", k, words=f"Always name {MARKED[k]}", understanding=f"I name {MARKED[k]}", effect="AT_ONCE", for_all_companies=True))
    r = ai(w, "ada", "requirement_add", "O1", words="Synthetic", understanding="Synthetic", effect="AT_ONCE", for_all_companies=True)
    assert (r["code"], r["field"]) == ("E-HOLDER-ONLY", "for_all_companies")
    told = {k: json.dumps(did(ai(w, "admin" if k[0] == "O" else "ada", "requirement_list", k))) for k in MARKED}
    assert {k: [m for m in ("O1", "K1") if MARKED[m] in v] for k, v in told.items()} == {"O1": ["O1"], "O2": ["O1"], "K1": ["K1"], "K2": ["K1"]}
    for n, k in (("admin", "O1"), ("ada", "K1")):
        for x in did(ai(w, n, "requirement_list", k))["requirements"]:
            did(ai(w, n, "requirement_change", k, requirement_no=x["requirement_no"], change="WITHDRAW"))
    # every tool that reads one company, asked for each company of a person and for its fiscal year where it takes one: no text, name or number of another
    # company, and so nothing in the T2 papers that proposes the other company of the same owner as an associated corporation
    legal = dict(inst.sql("SELECT id::text, legal_name FROM tfai_company"))
    takes = dict(inst.sql("SELECT name, params FROM tfai_tool WHERE read_only AND needs_company"))
    year = {"fiscal_year": 2026, "period_end": "2026-12-31"}
    assert len(takes) > 75 and "tax_worksheets" in takes
    leaks, answered = [], set()
    for n, cos in (("admin", ("O1", "O2")), ("ada", ("O1", "K1", "K2")), ("ben", ("O1",)), ("uma", ("K1",)), ("uri", ("K2",))):
        for k in cos:
            others = [t for x in MARKED if x != k for t in (MARKED[x], w[x], legal[w[x]])]
            for tool, params in takes.items():
                if tool in web(w) or n in NAME or n == "admin":
                    r = call(w, n, tool, k, **{f: v for f, v in year.items() if f in params})
                    answered |= {tool} if r["ok"] else set()
                    leaks += [(n, k, tool, t) for t in others if t in json.dumps(r)]
    assert leaks == [] and len(answered) > 40 and {"todo_list", "history", "log_list", "person_list", "transaction_list"} <= answered


# 4.31 (R-202)
def test_the_companies_from_before_keep_everything_and_nothing_is_guessed_from_a_name(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("rights-move")
    inst = Inst("rgm", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-rgm"), "--password-file", str(pw))
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    w = {"inst": inst, "admin": {"id": uid, "email": email}}
    first = Books(inst, "RGM", owner=w["admin"])
    first.approved()
    test = inst.ok(w["admin"], "company_create", legal_name="Development and test company Synthetic")["company_id"]  # the name says it, the mark does not follow from it
    inst.ok(w["admin"], "mapping_create", company_id=test, kind="STATEMENT", spec=BANK_MAP)
    inst.ok(w["admin"], "company_offboard", company_id=test)  # a company that was exported once to leave
    kept = lambda: ({c: {t: n for t, n in rows_of(w, c).items() if n and t != "tfai_company_holder"} for c in (first.cid, test)},  # noqa: E731
                    inst.sql("SELECT company_id, count(*), sum(amount_minor) FROM tfai_txn_line GROUP BY 1"), inst.sql("SELECT id, legal_name, workspace_state, archived_at, created_at FROM tfai_company ORDER BY id"),
                    inst.sql("SELECT id, company_id, user_id, role, status FROM tfai_membership ORDER BY id"))
    here, functions, head = kept(), _functions(inst), _head(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0051_pages")
    inst.manage("migrate", "--database", "operator", "tenancy", "0015_two_roles")
    assert _head(inst) == 65 and kept() == here and inst.sql("SELECT to_regclass('public.tfai_installation') IS NULL") == [(True,)]
    inst.manage("migrate", "--database", "operator")
    assert _head(inst) == head and _functions(inst) == functions and kept() == here
    assert inst.sql("SELECT kind, test_mark, count(*) FROM tfai_company GROUP BY 1, 2") == [("OWN", False, 2)]
    assert inst.sql("SELECT company_id::text, user_id FROM tfai_company_holder WHERE valid_until IS NULL ORDER BY 1") == sorted((c, uid) for c in (first.cid, test))
    assert [(c["company_id"], c["archived"], c["holder"]) for c in did(admin(w, "company_list"))["companies"]] == [(first.cid, False, True), (test, False, True)]
    # both are listed by the installation, and only the command of the operator makes it a platform
    r = edition(inst, "PLATFORM")
    assert (r["edition"], r["administrator"], r["companies"]) == ("PLATFORM", email, {"own": 2, "of_cpas": 0, "marked": 0})
    did(admin(w, "company_mark_set", company_id=test, marked=True))
    assert inst.sql("SELECT action, acted_as, detail -> 'marked' FROM tfai_audit_event WHERE action = 'COMPANY_MARK_SET'") == [("COMPANY_MARK_SET", "ADMINISTRATOR", True)]
    # what was recorded about people and rights is not taken back by a reverse of the migration
    r = inst.manage("migrate", "--database", "operator", "banking", "0051_pages", check=False)
    assert r.returncode != 0 and "E-RIGHTS-HISTORY" in r.stderr and _head(inst) == 66  # the later steps hold no history here and went back
