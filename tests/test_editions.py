"""TFAI-DEC-NEXT-002, step 3 of the next version, K3 and the command line: one program, three editions (schema head 66; TFAI-NVR-002 OD-165 to OD-167;
R-149, R-201, R-203 to R-205, R-207; criteria 4.30, 4.33, 4.35 to 4.38). Three empty databases are installed as the platform, as an owner edition and as a
CPA edition, each with an administrator of its own and nothing taken over from another installation. What an edition does not hold is refused on the
page (what the page is told an account may open), by a direct call, and by the tables themselves. The edition is set on the command line and nowhere
else; without it an installation is an owner edition. Isolated synthetic instances; synthetic data only."""
import json
import re
import subprocess
import uuid
from pathlib import Path

import psycopg
import pytest

from .b19_world import Inst
from .conftest import synth_email
from .test_r1c_clients import did, enter, use

ROOT = Path(__file__).resolve().parent.parent
RAW = "INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id, kind) VALUES (%s, 'CO-RAW Synthetic', 'ACTIVE', %s, %s)"


def show(inst):
    return json.loads(inst.manage("tfai_installation", "--show").stdout.strip().splitlines()[-1])


def edition(inst, value):
    """The command of the operator: what it answers, or the refusal it prints."""
    r = inst.manage("tfai_installation", "--edition", value, "--by", "the operator of the test", check=False)
    return json.loads(r.stdout.strip().splitlines()[-1]) if r.returncode == 0 else r.stderr.strip().splitlines()[-1]


def installed(label, tmp, value=None):
    """An empty database, its first account, and the edition: the three commands of an installation."""
    inst = Inst(label, tmp).install()
    empty = {t: inst.sql(f"SELECT count(*) FROM {t}")[0][0] for t in ("auth_user", "tfai_company", "tfai_connection", "tfai_installation", "tfai_administrator", "tfai_cpa_account", "tfai_drive_root")}
    pw = tmp / f"{label}.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email(f"first-{label}"), "--password-file", str(pw))
    before = show(inst)
    after = edition(inst, value) if value else before
    uid, email = inst.sql("SELECT id, email FROM auth_user")[0]
    w = {"inst": inst, "admin": {"id": uid, "email": email}, "empty": empty, "before": before, "after": after}
    w["told"] = account(w)
    # the first company, with something in it, and then another one: both opened in the web app
    kind = after["edition"][:3]
    w["opened"] = [did(admin(w, "company_create", legal_name=f"CO-{kind}1 Synthetic", code=f"{kind}1"))]
    w["first"] = w["opened"][0]["company_id"]
    did(admin(w, "todo_add", company_id=w["first"], title="A synthetic matter of the first company"))
    w["opened"].append(did(admin(w, "company_create", legal_name=f"CO-{kind}2 Synthetic", code=f"{kind}2")))
    w["second"] = w["opened"][1]["company_id"]
    return w


def admin(w, tool, **p):
    return w["inst"].web_call(w["admin"], tool, **p)


def account(w, s=None):
    """What the page is told about the account that is signed in; the page shows "Add a company" by it."""
    r = did(use(w, s, "company_list") if s else admin(w, "company_list"))
    return {k: r.get(k) for k in ("may_open", "administrator", "edition")}, [c["company_id"] for c in r["companies"]]


def direct(w, uid, sql, *args, company=None):
    """The database asked without a tool, with the login of the web app: the refusal, or None."""
    try:
        with psycopg.connect(w["inst"].app_dsn()) as c:
            c.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)", [str(uid), str(company or "")])
            c.execute(sql, args)
            c.rollback()
    except psycopg.Error as exc:
        return str(exc).splitlines()[0]
    return None


def table(w, sql, *args):
    """The tables asked by the superuser: they refuse whoever writes."""
    try:
        w["inst"].sql(sql, args)
    except psycopg.Error as exc:
        return str(exc).splitlines()[0]
    return None


OPEN = "SELECT tfai_create_company('CO-DIRECT Synthetic')"


@pytest.fixture(scope="module")
def three(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("editions")
    return {"PLATFORM": installed("edp", tmp, "PLATFORM"), "OWNER": installed("edo", tmp), "CPA": installed("edc", tmp, "CPA")}


# 4.37, 4.38 (R-203, R-207)
def test_an_empty_database_is_installed_as_each_of_the_three(three):
    for value, w in three.items():
        assert set(w["empty"].values()) == {0}, (value, w["empty"])  # a new installation brings no account, no company and no value along
        b = w["before"]
        assert (b["edition"], b["edition_set"], b["set_by"], b["administrator"], b["companies"]) == ("OWNER", False, None, w["admin"]["email"], {"own": 0, "of_cpas": 0, "marked": 0})
        a = w["after"]
        assert (a["edition"], a["edition_set"]) == (value, value != "OWNER")
        assert w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'EDITION_SET'") == [(0 if value == "OWNER" else 1,)]
        kind = "CPA" if value == "CPA" else "OWN"
        assert w["told"] == ({"may_open": kind, "administrator": True, "edition": value}, [])
        # the first company and any other open in the web app, and the person who opens one holds it
        for n, r in enumerate(w["opened"], 1):
            assert (r["kind"], r["role"], r["holder"], r["code"], r["workspace_state"]) == (kind, "CPA" if kind == "CPA" else "OWNER", True, f"{value[:3]}{n}", "ACTIVE")


# 4.30 (R-201)
def test_another_company_opens_the_same_way_and_starts_empty(three):
    for value, w in three.items():
        inst = w["inst"]
        assert sorted(account(w)[1]) == sorted([w["first"], w["second"]])
        assert [len(did(admin(w, "todo_list", company_id=w[x]))["open"]) for x in ("first", "second")] == [1, 0]
        # nothing of the first company stands in it: only what the opening itself wrote
        tables = [t for (t,) in inst.sql("SELECT c.relname::text FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped "
                                         "WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') ORDER BY 1")]
        rows = {t: inst.sql(f"SELECT count(*) FROM {t} WHERE company_id = %s", [w["second"]])[0][0] for t in tables}
        assert {t for t, n in rows.items() if n} <= {"tfai_membership", "tfai_company_holder", "tfai_company_key", "tfai_audit_event", "tfai_event_log"}, rows
        # a code belongs to one company, and a company needs a name
        there = inst.sql("SELECT count(*) FROM tfai_company")
        assert admin(w, "company_create", legal_name="CO-X Synthetic", code=f"{value[:3]}1")["code"] == "E-CLIENT-CODE-TAKEN"
        assert admin(w, "company_create", legal_name="  ")["code"] == "E-INPUT-NAME"
        assert inst.sql("SELECT count(*) FROM tfai_company") == there  # the refused ones left nothing behind


# 4.33, 4.35 (R-201, R-203, R-204, R-149)
def test_what_an_edition_does_not_hold_is_refused_on_the_page_by_a_call_and_by_the_tables(three):
    p, o, c = three["PLATFORM"], three["OWNER"], three["CPA"]
    # the platform: a CPA who joined opens companies of this CPA; one who was only added to an own company opens none; a user opens none
    did(admin(p, "cpa_admit", gmail="ada.example@gmail.com", name="Ada Example"))
    did(admin(p, "cpa_add", company_id=p["first"], gmail="ben.example@gmail.com", name="Ben Example"))
    ada, ben = (enter(p, f"google-ed-{n}", f"{n}.example@gmail.com") for n in ("ada", "ben"))
    did(ada[0]), did(ben[0])
    p["ada"], p["ben"] = ada[1], ben[1]
    assert account(p, p["ada"]) == ({"may_open": "CPA", "administrator": False, "edition": "PLATFORM"}, [])
    assert account(p, p["ben"]) == ({"may_open": None, "administrator": False, "edition": "PLATFORM"}, [p["first"]])
    r = did(use(p, p["ada"], "company_create", legal_name="CO-ADA Synthetic"))
    assert (r["kind"], r["role"], r["holder"]) == ("CPA", "CPA", True)
    p["of_ada"] = r["company_id"]
    did(use(p, p["ada"], "client_set", company_id=p["of_ada"], code="ADA1", gmail="uma.example@gmail.com", month_limit="744"))
    uma = enter(p, "google-ed-uma", "uma.example@gmail.com")
    did(uma[0])
    assert use(p, p["ben"], "company_create", legal_name="CO-NO Synthetic")["code"] == "E-AUTH-ENTITLEMENT"
    assert use(p, uma[1], "company_create", legal_name="CO-NO Synthetic")["code"] == "E-AUTH-ROLE"
    uid = lambda w, mail: w["inst"].sql("SELECT user_id FROM tfai_cpa_account WHERE gmail = %s UNION ALL SELECT user_id FROM tfai_client WHERE gmail = %s", [mail, mail])[0][0]  # noqa: E731
    assert "E-AUTH-ENTITLEMENT" in direct(p, uid(p, "ben.example@gmail.com"), OPEN) and "E-AUTH-ENTITLEMENT" in direct(p, uid(p, "uma.example@gmail.com"), OPEN)
    assert p["inst"].sql("SELECT detail ->> 'code' FROM tfai_audit_event WHERE action = 'DENY_COMPANY_CREATE' AND detail ->> 'code' LIKE 'E-AUTH-%' ORDER BY id") == [("E-AUTH-ENTITLEMENT",), ("E-AUTH-ROLE",)]
    # admitted, the added CPA opens companies as well
    did(admin(p, "cpa_admit", gmail="ben.example@gmail.com", name="Ben Example"))
    assert account(p, p["ben"])[0]["may_open"] == "CPA"
    did(admin(p, "cpa_admit", gmail="ben.example@gmail.com", active=False))
    assert account(p, p["ben"])[0]["may_open"] is None
    # an owner edition: own companies only, with a CPA or without; nobody is admitted, and no company of a CPA exists
    did(admin(o, "cpa_add", company_id=o["first"], gmail="cy.example@gmail.com", name="Cy Example"))
    cy = enter(o, "google-ed-cy", "cy.example@gmail.com")
    did(cy[0])
    assert account(o, cy[1]) == ({"may_open": None, "administrator": False, "edition": "OWNER"}, [o["first"]])
    assert use(o, cy[1], "company_create", legal_name="CO-NO Synthetic")["code"] == "E-AUTH-ENTITLEMENT"
    r = admin(o, "cpa_admit", gmail="cy.example@gmail.com", name="Cy Example")
    assert (r["code"], r["rule"]) == ("E-EDITION", "PLATFORM")
    o["inst"].sql("INSERT INTO tfai_entitlement (user_id, kind) VALUES (%s, 'COMPANY_CREATE')", [uid(o, "cy.example@gmail.com")])  # even with the right of a platform
    assert use(o, cy[1], "company_create", legal_name="CO-NO Synthetic")["code"] == "E-AUTH-ENTITLEMENT" and "E-AUTH-ENTITLEMENT" in direct(o, uid(o, "cy.example@gmail.com"), OPEN)
    assert "E-COMPANY-KIND" in table(o, RAW, uuid.uuid4(), o["admin"]["id"], "CPA")
    # a CPA edition: companies of its CPA only
    assert "E-COMPANY-KIND" in table(c, RAW, uuid.uuid4(), c["admin"]["id"], "OWN")
    # a kind is for ever, wherever the company is
    for w, kind in ((p, "CPA"), (o, "CPA"), (c, "OWN")):
        assert "E-COMPANY-KIND" in table(w, "UPDATE tfai_company SET kind = %s WHERE id = %s", kind, w["first"])


# 4.36 (R-205)
def test_a_cpa_edition_has_one_cpa_who_is_its_administrator(three):
    w = three["CPA"]
    users = {}
    for co, n in ((w["first"], "vic"), (w["second"], "wyn")):
        did(admin(w, "client_set", company_id=co, gmail=f"{n}.example@gmail.com", month_limit="744"))
        r, users[co] = enter(w, f"google-ed-{n}", f"{n}.example@gmail.com")
        did(r)
        did(admin(w, "todo_add", company_id=co, title=f"A synthetic question to {n}"))
    for co, s in users.items():
        assert account(w, s)[1] == [co] and did(use(w, s, "todo_list", company_id=co))["open"]
        other = next(x for x in users if x != co)
        assert use(w, s, "todo_list", company_id=other)["code"] == "E-NOT-FOUND"
    # no second CPA and no authorization for a platform
    r = admin(w, "cpa_add", company_id=w["first"], gmail="xan.example@gmail.com", name="Xan Example")
    assert (r["code"], r["rule"]) == ("E-PERSON-ROLE", "COMPANY_OF_A_CPA")
    assert admin(w, "cpa_admit", gmail="xan.example@gmail.com", name="Xan Example")["code"] == "E-EDITION"
    assert admin(w, "platform_access_set", company_id=w["first"], hours=24, reason="Synthetic question")["code"] == "E-EDITION"
    assert "E-EDITION-PEOPLE" in table(w, "INSERT INTO tfai_cpa_account (user_id, name, gmail, gmail_key, added_by_id, added_at) VALUES (%s, 'X', 'x.example@gmail.com', 'xexample', %s, now())",
                                       w["admin"]["id"], w["admin"]["id"])
    assert w["inst"].sql("SELECT count(*) FROM tfai_cpa_account") == [(0,)]


# 4.37 (R-203)
def test_the_edition_is_changed_on_the_command_line_only_and_never_against_the_companies(three):
    p, o, c = three["PLATFORM"], three["OWNER"], three["CPA"]
    # no tool takes the value, and the login of the web app can neither write it nor call the command
    assert p["inst"].sql("SELECT name FROM tfai_tool WHERE 'edition' = ANY (params) OR fn LIKE '%edition%'") == []
    r = admin(o, "company_create", legal_name="CO-NO Synthetic", edition="PLATFORM")
    assert (r["code"], r["param"]) == ("E-PARAM-UNKNOWN", "edition")
    for sql in ("SELECT tfai_op_edition_set('PLATFORM', 'x')", "SELECT tfai_op_administrator_set('x', 'x')", "UPDATE tfai_installation SET edition = 'PLATFORM'",
                "INSERT INTO tfai_installation (edition, set_by, set_at) VALUES ('PLATFORM', 'x', now())", "SELECT edition FROM tfai_installation"):
        assert "permission denied" in direct(o, o["admin"]["id"], sql), sql
    # a value the companies contradict is refused, and they are named by number, never by name
    ids = lambda w, kind: sorted(str(x) for (x,) in w["inst"].sql("SELECT id FROM tfai_company WHERE kind = %s", [kind]))  # noqa: E731
    said = lambda w, value: re.fullmatch(r"CommandError: (E-[A-Z-]+): (.+)", edition(w["inst"], value)).groups()  # noqa: E731
    for w, value, kind in ((p, "CPA", "OWN"), (p, "OWNER", "CPA"), (o, "CPA", "OWN"), (c, "OWNER", "CPA")):
        code, items = said(w, value)
        assert (code, sorted(items.split(", "))) == ("E-EDITION-COMPANIES", ids(w, kind)), (value, items)
        assert "Synthetic" not in items
    assert [show(w["inst"])["edition"] for w in (p, o, c)] == ["PLATFORM", "OWNER", "CPA"]
    # a marked company belongs to the platform alone
    did(admin(p, "company_mark_set", company_id=p["second"], marked=True))
    code, items = said(p, "OWNER")
    assert (code, sorted(items.split(", "))) == ("E-EDITION-COMPANIES", sorted([p["second"], *ids(p, "CPA")]))
    did(admin(p, "company_mark_set", company_id=p["second"], marked=False))
    r = admin(o, "company_mark_set", company_id=o["first"], marked=True)
    assert (r["code"], r["rule"]) == ("E-EDITION", "PLATFORM")
    assert "E-TEST-MARK" in table(o, "UPDATE tfai_company SET test_mark = true WHERE id = %s", o["first"])
    # no other value exists
    assert o["inst"].manage("tfai_installation", "--edition", "ENTERPRISE", check=False).returncode != 0
    assert "tfai_installation" in table(o, "INSERT INTO tfai_installation (edition, set_by, set_at) VALUES ('ENTERPRISE', 'x', now())")
    assert edition(o["inst"], "OWNER")["edition_set"] is True  # the value said outright


# 4.38 (R-203, R-207)
FIXED = {"OAuth client": r"\d{6,}-[a-z0-9]{20,}\.apps\.googleusercontent\.com", "database endpoint": r"\bep-[a-z]+-[a-z]+-[a-z0-9]{6,}|[\w-]+\.neon\.tech", "web address": r"[\w-]+\.workers\.dev",
         "e-mail address": r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+", "Google Drive file or folder": r"(?<![\w+/=.-])(?:1[\w-]{32}|1[\w-]{43}|0[AB][\w-]{17,26})(?![\w+/=.-])",
         "identifier": r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b", "key": r"sk-ant-\w|AIza[\w-]{20}|GOCSPX-|BEGIN [A-Z ]*PRIVATE KEY|npg_\w{8}"}
PROGRAM = ("agent", "api", "banking", "contracts", "core", "delivery", "exceptions", "ledger", "manage.py", "operations", "ops", "proposals", "skills", "sources", "tenancy", "tfai_site", "tools", "worker/src",
           "worker/wrangler.toml", "workpapers", "workspace", ".env.app.example", ".env.db.example", ".env.operator.example")


def found(text):
    return {(k, m.group(0)) for k, p in FIXED.items() for m in re.finditer(p, text)}


def test_the_program_and_an_installed_database_hold_no_value_of_an_installation(three):
    files = subprocess.run(["git", "ls-files", "--", *PROGRAM], cwd=ROOT, capture_output=True, text=True, check=True).stdout.splitlines()
    assert len(files) > 400
    seen = {}
    for f in files:
        try:
            text = (ROOT / f).read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue  # a picture
        for hit in found(text):
            seen.setdefault(hit, set()).add(f)
    maker = [(k, v) for (k, v), where in seen.items() if where == {"worker/src/look.js"}]  # who makes the program, in one place: the same in every installation
    assert len(maker) == 1 and maker[0][0] == "e-mail address", maker
    rest = {hit: sorted(where) for hit, where in seen.items() if hit not in maker and not hit[1].endswith("@synthetic.invalid") and not re.fullmatch(r"([0-9])\1{7}-\1{4}-[0-9]\1{3}-[0-9]\1{3}-\1{12}", hit[1])}
    assert rest == {}
    # the settings of the Worker are empty until it is deployed
    settings = dict(re.findall(r'^(\w+) = "([^"]*)"', (ROOT / "worker/wrangler.toml").read_text(encoding="utf-8"), re.M))
    assert (settings["PUBLIC_ORIGIN"] + settings["FORMER_ORIGIN"], settings["INSTANCE_UID"], settings["CONTRACT_DIGEST"], settings["id"]) == ("", "", "", "REPLACE_AT_DEPLOY")
    # and the database: every row of the reference tables an installation brings along, searched as text
    inst = three["OWNER"]["inst"]
    for (t,) in inst.sql("SELECT c.relname::text FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relname LIKE 'tfai_%' "
                         "AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname IN ('company_id', 'user_id', 'actor_user_id') AND NOT a.attisdropped) ORDER BY 1"):
        text = inst.sql(f"SELECT string_agg(t::text, E'\\n') FROM {t} t")[0][0] or ""
        assert not {h for h in found(text) if h[0] not in ("identifier", "e-mail address")}, t
        assert not re.search(r"@(?!synthetic\.invalid|gmail\.com|googlemail\.com|example\.)[a-z0-9-]+\.[a-z]{2,}", text), t
