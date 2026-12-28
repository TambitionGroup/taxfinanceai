"""WP-14, K3: payroll (FU-40 to FU-46; TFAI-DEC-R1B-002; schema head 51). From the employee record over the timesheet, the
calculation and the approval of the pay run to the remittance, the ledger entry, the reports and the T4 draft. The agent is signed
as K4 signs (operations/bk_agent_client.py); encryption and decryption are the Worker's (worker/test/payroll.test.mjs).
Figures are checked against the worked example and the tables the CRA publishes, and against a second calculation written here.
Isolated synthetic instance; synthetic people, hours and amounts only. The one social insurance number is a fictitious one."""
import base64
import hashlib
import json
import re
import uuid
from datetime import date, datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal as D

import psycopg
import pytest

from .h2 import MY_DRIVE, fid, file_obs
from .test_b05_banking import BANK_MAP
from .test_wp02_intake import CSV, PDF, T0, ag, at, bind, company, files, ok, reg_body, report_root, request_root, under, versions
from .test_wp03_formats import XLSX
from .test_wp12_desk import make, nxt_output, year

SIN = "046 454 286"  # fictitious: numbers that start with 0 are never issued
CIPHER = {"cipher": "v1." + "A" * 16 + "." + "B" * 34, "key": "0123456789abcdef", "last3": "286"}
FOLDER = "2027/26-Timesheet-Payroll"
P1 = dict(frequency="BIWEEKLY", start_date="2027-01-03", end_date="2027-01-16", pay_date="2027-01-22")
P2 = dict(frequency="BIWEEKLY", start_date="2027-01-17", end_date="2027-01-30", pay_date="2027-02-05")
P3 = dict(frequency="BIWEEKLY", start_date="2027-01-31", end_date="2027-02-13", pay_date="2027-02-19")
P4 = dict(frequency="BIWEEKLY", start_date="2027-02-14", end_date="2027-02-27", pay_date="2027-03-05")
HOURLY = dict(name="Synthetic Worker", address="1 Example Road, Toronto ON", start_date="2027-01-04", pay_basis="HOURLY", rate="25.00", frequency="BIWEEKLY",
              week_hours="40", vacation_percent="4", vacation_method="EACH_PERIOD", td1_federal="BASIC", td1_ontario="BASIC", relation="NONE", cpp="NORMAL",
              ei="INSURABLE", overtime_rule="YES", holiday_rule="YES", dental_code="1", effective_from="2027-01-04")
OWNER = {**HOURLY, "name": "Synthetic Owner", "start_date": "2020-01-01", "pay_basis": "SALARY", "rate": "3000.00", "vacation_method": "ACCRUED", "relation": "CONTROLS_40",
         "ei": "NOT_INSURABLE", "ei_reason": "Controls more than 40 percent of the voting shares", "overtime_rule": "NO", "holiday_rule": "NO", "effective_from": "2027-01-01"}
OPENING = dict(until="2027-01-08", gross="3000.00", cpp="164.76", cpp2="0", ei="0", tax="500.00", net="2335.24", pensionable="3000.00", insurable="0", vacation_balance="120.00")


# ---------------------------------------------------------------- the world
def clock(w, when):
    w["now"] = when
    at(w["inst"], when)


def home(w, co):
    """The company bound, with Inbox and Processed below its own folder in the main folder (the shape the desk needs)."""
    bind(w, co)
    for role in ("INBOX", "PROCESSED"):
        rid, folder, _ = request_root(w, co, role)
        chain = [co["home"], w["main"], MY_DRIVE]
        res = ok(report_root(w, co, rid, chain))
        co["roots"][role] = {"folder_id": folder, "chain": chain, "version": res["root_version"]}


@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    w = make(tmp_path_factory.mktemp("wp14-payroll"), "wp14")
    clock(w, T0)
    for n in ("A", "B"):
        co = w["cos"][n] = company(w["inst"], n)
        co["home"] = fid(f"home{n}")
        home(w, co)
        year(w, co, 2026)  # June 2026 to May 2027
    clock(w, datetime(2027, 1, 18, 15, 0, tzinfo=timezone.utc))
    yield w


def do(w, co, tool, **p):
    """The user in the web app."""
    r = w["inst"].web_call(co["owner"], tool, company_id=co["cid"], **p)
    assert r.get("ok") is True, (tool, r)
    return r


def no(w, co, tool, **p):
    r = w["inst"].web_call(co["owner"], tool, company_id=co["cid"], **p)
    assert r.get("ok") is False, (tool, r)
    return r


def host(w, co, tool, **p):
    """The AI host."""
    return w["inst"].call(co["owner"], tool, company_id=co["cid"], **p)


def status(w, co, **p):
    r = host(w, co, "payroll_status", **p)
    assert r["ok"], r
    return r


def one(w, co, period_id):
    return status(w, co, period_id=period_id)["periods"][0]


def line(w, co, period_id, code="E001"):
    return next(x for x in one(w, co, period_id)["lines"] if x["employee_code"] == code)


def codes(w, co, **p):
    return [m["code"] for m in status(w, co, **p)["open"]]


def drop(w, co, data, name, folder=FOLDER, media=CSV):
    """A file in a folder of the Inbox, taken by a run of the agent: (source id, the custody copy)."""
    w["inst"].call(co["owner"], "intake_request", company_id=co["cid"])
    rid = w["inst"].sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING') ORDER BY 1 LIMIT 1", [co["cid"]])[0][0]
    f, c = files(w, co, data, media=media)
    item = {"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": name, "folder": folder}
    ok(ag(w, "agent_intake_progress", {"company_id": co["cid"], "request_id": str(rid), "items": [item]}, company=co["cid"], when=w["now"]))
    seen = {"m1_at": (w["now"] - timedelta(minutes=1)).isoformat(), "m2_at": (w["now"] - timedelta(seconds=30)).isoformat()}
    out = ok(ag(w, "agent_source_register", reg_body(w, co, f, c, name=name, request_id=str(rid), **seen), company=co["cid"], when=w["now"]))
    assert out["outcome"] == "REGISTERED", out
    return out["source_id"], c


def read(w, co, data, name, folder=FOLDER):
    sid, c = drop(w, co, data, name, folder)
    out = ok(ag(w, "agent_parse_source", {"company_id": co["cid"], "source_id": sid, "copy_file_id": c["file_id"], "copy_revision": c["m1"]["head_revision"],
                                          "bytes_base64": base64.b64encode(data).decode()}, company=co["cid"], when=w["now"]))
    assert out["outcome"] == "EXTRACTED", out
    return sid


def sheet(w, co, code, start):
    """The order of the timesheet workbook of one employee and period."""
    return w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = 'TIMESHEET' AND variant LIKE %s ORDER BY version_no DESC LIMIT 1",
                         [co["cid"], f"{code} {start}%"])[0][0]


def filled(spec, hours, extra=""):
    """The text of the workbook after Drive made it a CSV: its lines, its header, one row for each day. hours: {date: {column: hours}}."""
    s = spec["sheets"][0]
    names = [c["title"] for c in s["columns"]]
    out = [f"{spec['title']},,,,,,"] + [f'"{x}",,,,,,' for x in spec["lines"]] + [f'"{x}",,,,,,' for x in spec["notes"]] + [extra + ",,,,,,", ",".join(names)]
    for r in s["rows"]:
        h = hours.get(r[0], {})
        out.append(",".join([r[0], f'"{r[1]}"'] + [h.get(n, "") for n in names[2:]]))
    return ("\r\n".join(out) + "\r\n").encode()


def days(start, *weeks):
    """Regular hours by day: weeks of seven values from Sunday on."""
    d0 = date.fromisoformat(start)
    return {(d0 + timedelta(days=7 * i + j)).isoformat(): {"Regular": f"{h}.00"} for i, wk in enumerate(weeks) for j, h in enumerate(wk) if h}


NORMAL = (0, 8, 8, 8, 8, 8, 0)


def write_all(w):
    """The agent writes every order that waits; every file gets its own bytes, which the test keeps."""
    done = {}
    while True:
        try:
            o = nxt_output(w)
        except AssertionError:
            return done
        bytes_ = {f: f"%PDF-1.4 synthetic {o['output_id']} {f}".encode() for f in o["formats"]}
        res = ok(ag(w, "agent_desk_ack", {"output": {"output_id": o["output_id"], "spec_sha256": o["spec_sha256"], "totals": o["totals"], "archived": [],
                    "files": [{"format": f, "file_id": fid(f.lower()), "name": f"{o['name']}.{f.lower()}", "size_bytes": len(b), "sha256": hashlib.sha256(b).hexdigest(),
                               "folder_id": o["folder_id"]} for f, b in bytes_.items()]}}, when=w["now"]))
        assert res["state"] == "WRITTEN", res
        done[o["name"]] = {**o, "bytes": bytes_}


@pytest.fixture(autouse=True)
def desk_clock(pw, monkeypatch):
    """The desk helpers of WP-12 sign with the clock of this instance."""
    from . import test_wp12_desk as desk
    monkeypatch.setattr(desk, "call", lambda w, method, body: ag(w, method, body, when=w["now"]))


def approval(w, co, period_id):
    """What the approval of a pay run refers to."""
    return {"period_id": period_id, "content_sha256": one(w, co, period_id)["approval"]["content_sha256"]}


def approve(w, co, period_id, **p):
    """A person approves the calculated pay run on the page: its pay slips become final and are written (TFAI-NVR-002, R-174)."""
    r = do(w, co, "payroll_approve", **approval(w, co, period_id), **p)
    assert r["state"] == "APPROVED", r
    return r


def pay_slips(done):
    """The pay slips among the written files (not the ZIP file of all)."""
    return {n: o for n, o in done.items() if n.startswith("Pay slip ")}


# ---------------------------------------------------------------- 1. the formulas, against what the CRA publishes
def deduct(w, pack, **i):
    d = w["inst"].sql("SELECT tfai_payroll_deductions((SELECT data FROM tfai_payroll_packs() WHERE pack = %s), %s::jsonb)", [pack, json.dumps(i)])[0][0]
    return {k: (D(str(v)) if isinstance(v, (int, float)) else v) for k, v in d.items()}


@pytest.mark.req("PAY-003")
def test_the_deductions_agree_with_the_worked_example_and_the_tables_of_the_cra(pw):
    # T4127, 124th edition, the example of a bonus: weekly pay 1,000, bonus 2,500 after an earlier bonus of 1,500
    r = deduct(pw, "T4127-124", p=52, regular=1000, bonus=2500, cpp=True, ei=True, ytd={"bonus": 1500, "bonus_f5": 14.60})
    assert r["cpp"] == D("197.38") and r["f5a"] == D("9.81") and r["f5b"] == D("24.52")
    one_, two = r["factors"]["bonus_step_1"], r["factors"]["bonus_step_2"]
    assert abs(D(str(one_["T1"])) - D("4706.77")) <= D("0.05") and abs(D(str(two["T1"])) - D("4382.56")) <= D("0.05")
    assert abs(D(str(one_["T1"])) - D(str(two["T1"])) - D("324.21")) <= D("0.02")
    # T4032-ON 2027, 26 pay periods, claim code 1: the tables are made for the middle of a pay bracket
    for lo, hi, want in ((1989, 2005, "160.85"), (2989, 3013, "334.75"), (3997, 4029, "539.25")):
        r = deduct(pw, "T4127-124", p=26, regular=(lo + hi) / 2, cpp=True, ei=True)
        assert abs(r["tax_federal"] - D(want)) <= D("1.30"), (lo, r["tax_federal"])


@pytest.mark.req("PAY-003")
@pytest.mark.parametrize("ytd,want", [({"cpp": 4200}, ("9.00", "0.00", "49.20")), ({"cpp": 4209, "pensionable": 76700}, ("0.00", "120.00", "49.20")),
                                      ({"cpp": 4209, "cpp2": 400, "pensionable": 86700, "ei": 1160}, ("0.00", "28.00", "1.12")),
                                      ({"cpp": 4209, "cpp2": 428, "pensionable": 90000, "ei": 1161.12}, ("0.00", "0.00", "0.00"))])
def test_a_contribution_stops_at_the_maximum_of_the_year(pw, ytd, want):
    r = deduct(pw, "T4127-124", p=26, regular=3000, cpp=True, ei=True, ytd=ytd)
    assert (r["cpp"], r["cpp2"], r["ei"]) == tuple(D(x) for x in want)
    assert r["employer_ei"] == (r["ei"] * D("1.4")).quantize(D("0.01"), ROUND_HALF_UP)


@pytest.mark.req("PAY-003")
def test_what_does_not_apply_is_not_deducted_and_a_small_bonus_has_its_own_rule(pw):
    r = deduct(pw, "T4127-124", p=26, regular=3000, cpp=False, ei=False)
    assert r["cpp"] == r["cpp2"] == r["ei"] == r["employer_ei"] == 0 and r["tax_federal"] > 0
    r = deduct(pw, "T4127-124", p=12, regular=0, bonus=1000, cpp=False, ei=False)
    assert r["tax_bonus"] == D("150.00") and r["factors"]["bonus_rule"] == "15 percent"
    assert deduct(pw, "T4127-124", p=26, regular=400, cpp=True, ei=True)["tax_federal"] == 0


def second_calculation(gross, p=26):
    """T4127 Option 1 once more for a pay in the lowest federal bracket, 2027, basic claim amounts: every figure to the cent."""
    c = lambda x: D(x).quantize(D("0.01"), ROUND_HALF_UP)  # noqa: E731
    cpp = c(D("0.0575") * (gross - D("134.61")))
    ei = c(D("0.0164") * gross)
    a = p * (gross - c(cpp * D("0.01") / D("0.0575")))
    credit = min(p * cpp * D("0.0475") / D("0.0575"), D("3477.00")) + min(p * ei, D("1161.12"))
    t1 = c(D("0.14") * a) - c(D("0.14") * D("16879")) - c(D("0.14") * credit) - c(D("0.14") * D("1540"))
    r, k = (D("0.0505"), 0) if a <= 55023 else (D("0.0915"), 2256)
    t4 = c(r * a) - k - c(D("0.0505") * D("13261")) - c(D("0.0505") * credit)
    health = min(D(600), 450 + D("0.25") * (a - 48000)) if a > 48000 else min(D(450), 300 + D("0.06") * (a - 36000))
    assert 36000 < a <= 60044 and t4 < 5940 and 612 - t4 < 0
    return cpp, ei, c((t1 + t4 + c(health)) / p)


# ---------------------------------------------------------------- 2. employees
@pytest.mark.req("PAY-001")
@pytest.mark.req("PAY-009")
def test_an_employee_is_recorded_by_the_user_and_the_rules_of_the_record_hold(pw):
    a = pw["cos"]["A"]
    # over MCP it is a proposal the user confirms; nothing is recorded before
    r = host(pw, a, "employee_set", **HOURLY)
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION" and status(pw, a)["employees"] == []
    done = pw["inst"].web_call(a["owner"], "decision_confirm", company_id=a["cid"], decision_id=r["decision_id"], decision_sha256=r["decision_sha256"])
    assert done["ok"] and done["code"] == "E001" and done["record"]["rate"] == "25.00" and done["sin"] == "MISSING", done
    assert do(pw, a, "employee_set", **OWNER)["code"] == "E002"
    # who controls more than 40 percent is not insurable; an exemption needs its reason; a related person is a question for the CPA
    assert no(pw, a, "employee_set", **{**OWNER, "ei": "INSURABLE"})["code"] == "E-EMPLOYEE-EI"
    assert no(pw, a, "employee_set", **{**OWNER, "ei_reason": ""})["code"] == "E-INPUT-MISSING"
    assert no(pw, a, "employee_set", **{**HOURLY, "cpp": "EXEMPT"})["code"] == "E-INPUT-MISSING"
    assert no(pw, a, "employee_set", **{**HOURLY, "relation": "RELATED"})["code"] == "E-EMPLOYEE-CPA-QUESTION"
    for bad, code in (({"rate": "25.001"}, "E-INPUT-AMOUNT"), ({"rate": 25}, "E-INPUT-AMOUNT"), ({"vacation_percent": "3"}, "E-INPUT-NUMBER"), ({"start_date": "2027-02-30"}, "E-INPUT-DATE"),
                      ({"end_date": "2026-01-01"}, "E-INPUT-DATE"), ({"frequency": "DAILY"}, "E-INPUT"), ({"name": ""}, "E-INPUT-TEXT")):
        assert no(pw, a, "employee_set", **{**HOURLY, **bad})["code"] == code, bad
    assert [e["code"] for e in status(pw, a)["employees"]] == ["E001", "E002"]
    # a change keeps what is left out, and the version before it
    v = do(pw, a, "employee_set", employee_code="E002", effective_from="2027-01-02", address="2 Example Road, Toronto ON")
    assert v["version"] == 2 and v["record"]["rate"] == "3000.00" and len(v["versions"]) == 2
    assert status(pw, pw["cos"]["B"])["employees"] == []


@pytest.mark.req("PAY-011")
@pytest.mark.req("PAY-009")
def test_a_social_insurance_number_is_kept_encrypted_and_no_other_way_in_is_open(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    eid = status(pw, a)["employees"][0]["employee_id"]
    assert host(pw, a, "employee_sin_set", employee_id=eid, **CIPHER)["code"] == "E-USER-ACTION-REQUIRED"
    r = do(pw, a, "employee_sin_set", employee_id=eid, **CIPHER)
    assert r["sin"] == "*** *** 286" and "cipher" not in json.dumps(r)
    assert no(pw, a, "employee_sin_set", employee_id=eid, **{**CIPHER, "cipher": SIN})["code"] == "E-INPUT"
    # a number in any other field, by the web app or the AI host, is refused and stored nowhere
    for field in ("name", "address", "ei_reason", "note"):
        for act in (no, host):
            assert act(pw, a, "employee_set", **{**HOURLY, field: f"Worker {SIN}"})["code"] == ("E-PARAM-UNKNOWN" if field == "note" else "E-INPUT-PRIVATE"), field
    assert host(pw, a, "payroll_amount_set", period_id=str(uuid.uuid4()), employee_code="E001", kind="BONUS", amount="1.00", reason=SIN)["code"] == "E-INPUT-PRIVATE"
    s = json.dumps(status(pw, a))
    assert "*** *** 286" in s and CIPHER["cipher"] not in s and "SIN_MISSING" in s  # the second employee
    assert everywhere(inst, SIN) == [] and everywhere(inst, SIN.replace(" ", "")) == []


def everywhere(inst, text):
    """The tables with a row that shows the text."""
    out = []
    for (t,) in inst.sql("SELECT format('%I.%I', schemaname, tablename) FROM pg_tables WHERE schemaname IN ('public', 'tfai_bk')"):
        if inst.sql(f"SELECT count(*) FROM {t} x WHERE strpos(x::text, %s) > 0", [text])[0][0]:
            out.append(t)
    return out


# ---------------------------------------------------------------- 3. periods and timesheets
@pytest.mark.req("PAY-002")
@pytest.mark.req("PAY-012")
def test_a_period_orders_one_timesheet_for_each_employee_without_the_number(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    for bad, rule in (({"end_date": "2027-01-17"}, "LENGTH"), ({"pay_date": "2027-01-15"}, "PAY_DATE"), ({"frequency": "WEEKLY", "end_date": "2027-01-09"}, "NO_EMPLOYEE")):
        r = no(pw, a, "payroll_period_open", **{**P1, **bad})
        assert (r["code"], r["rule"]) == ("E-PAYROLL-PERIOD", rule), r
    r = do(pw, a, "payroll_period_open", **P1)
    a["p1"] = r["period_id"]
    assert r["timesheets"] == 2
    assert do(pw, a, "payroll_period_open", **P1)["timesheets"] == 0  # the same period again orders nothing
    assert no(pw, a, "payroll_period_open", **{**P1, "start_date": "2027-01-10", "end_date": "2027-01-23", "pay_date": "2027-01-29"})["rule"] == "OVERLAP"
    s = sheet(pw, a, "E001", "2027-01-03")
    assert s["layout"] == "FORM" and len(s["sheets"][0]["rows"]) == 14 and s["sheets"][0]["rows"][0][:2] == ["2027-01-03", "Sunday"]
    text = re.sub(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", "", json.dumps(s))  # a random reference can hold any three digits
    assert "Employee E001 Synthetic Worker" in s["lines"] and "286" not in text
    p = one(pw, a, a["p1"])
    assert p["state"] == "OPEN" and [t["state"] for t in p["timesheets"]] == ["WAITING", "WAITING"]
    done = write_all(pw)
    assert any(o["path"] == "50-Corp-Reports/2026/Payroll" and o["formats"] == ["XLSX"] for o in done.values())
    assert inst.sql("SELECT count(*) FROM tfai_output WHERE report = 'TIMESHEET' AND state = 'WRITTEN'") == [(2,)]


@pytest.mark.req("PAY-012")
@pytest.mark.req("PAY-006")
def test_the_mask_leaves_the_reference_of_a_timesheet_as_it_is(pw):
    """About one identifier in 460 holds nine digits that pass the check digit: masked, its timesheet would not be found."""
    mask = lambda t: pw["inst"].sql("SELECT tfai_sin_mask(%s)", [t])[0][0]  # noqa: E731
    ref = "Reference TFAI-0e676971-7833-4570-9116-a046454286bc-v1"
    assert mask(ref) == ref
    assert mask(f"{SIN}, {ref}, {SIN.replace(' ', '')} and {ref} {SIN.replace(' ', '-')}") == f"*** *** 286, {ref}, *** *** 286 and {ref} *** *** 286"
    assert mask("no number") == "no number" and mask("") == "" and mask(None) is None


@pytest.mark.req("PAY-002")
@pytest.mark.req("PAY-012")
@pytest.mark.req("PAY-006")
def test_a_completed_timesheet_is_read_by_the_system_and_its_faults_are_listed(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    s = sheet(pw, a, "E001", "2027-01-03")
    good = days("2027-01-03", NORMAL, (0, 9, 9, 9, 9, 9, 0))
    good["2027-01-15"] = {"Regular": "8.00", "Overtime": "1.00"}
    find = lambda: [f["code"] for f in one(pw, a, a["p1"])["timesheets"][0]["findings"]]  # noqa: E731
    wrong = days("2027-01-03", NORMAL, (0, 9, 9, 9, 9, 9, 0))          # 45 hours in a week without overtime
    read(pw, a, filled(s, wrong), "t1.csv")
    assert find() == ["OVERTIME"] and "TIMESHEET_REFUSED" in codes(pw, a)
    read(pw, a, filled(s, {**good, "2027-01-04": {"Regular": "eight"}, "2027-01-05": {"Regular": "25"}}), "t2.csv")
    assert find() == ["BAD_HOURS", "BAD_HOURS"]
    read(pw, a, filled(s, {**good, "2027-01-03": {"Regular": "2.00"}}), "t3.csv")
    assert find() == ["NOT_EMPLOYED"]
    read(pw, a, filled(s, good).replace(b"2027-01-06", b"2027-02-06"), "t4.csv")
    assert find() == ["WRONG_PERIOD", "MISSING_DAY"]
    read(pw, a, filled(s, good).replace(b"Employee E001", b"Employee E002"), "t5.csv")
    assert find() == ["UNKNOWN_EMPLOYEE"]
    read(pw, a, filled(s, {}), "t6.csv")
    assert find() == ["NO_HOURS"]
    assert no(pw, a, "payroll_calculate", period_id=a["p1"])["code"] == "E-PAYROLL-TIMESHEET"
    # the right one, with a number somebody wrote on it: accepted, and the number is kept nowhere
    src = read(pw, a, filled(s, good, extra=f"my number is {SIN}"), "t7.csv")
    t = one(pw, a, a["p1"])["timesheets"][0]
    assert (t["state"], t["basis"], t["hours"], t["source_id"]) == ("ACCEPTED", "FILE", "85", src)
    assert everywhere(inst, SIN) == []
    # the same hours again change nothing; other hours are a duplicate and the accepted ones stay
    read(pw, a, filled(s, good) + b"\r\n", "t8.csv")
    read(pw, a, filled(s, days("2027-01-03", NORMAL, NORMAL)), "t9.csv")
    t = one(pw, a, a["p1"])["timesheets"][0]
    assert t["state"] == "ACCEPTED" and t["hours"] == "85"
    assert inst.sql("SELECT findings FROM tfai_timesheet_reading ORDER BY id DESC LIMIT 1")[0][0] == [{"code": "DUPLICATE"}]
    # a timesheet in another folder is a document like any other
    n = inst.sql("SELECT count(*) FROM tfai_timesheet_reading")[0][0]
    read(pw, a, filled(s, days("2027-01-03", NORMAL)), "t10.csv", folder="2027/28-Invoice-Expenses")
    assert inst.sql("SELECT count(*) FROM tfai_timesheet_reading")[0][0] == n


@pytest.mark.req("PAY-002")
@pytest.mark.req("PAY-012")
def test_a_workbook_is_read_through_the_csv_made_from_it(pw):
    """What really arrives: the XLSX, then the CSV Drive makes of it, a derived source of the same folder."""
    a = pw["cos"]["A"]
    s = sheet(pw, a, "E002", "2027-01-03")
    book, _ = drop(pw, a, b"PK\x03\x04 synthetic workbook", "E002.xlsx", media=XLSX)
    data = filled(s, {"2027-01-11": {"Vacation": "8.00"}})
    obs = file_obs(fid("dv"), data, under(a["roots"]["PROCESSED"]), CSV)
    body = {"company_id": a["cid"], "receipt_id": str(uuid.uuid4()), "parent_source_id": book, "method": "DRIVE_CONVERT_CSV", "method_version": "k4-1", "path": "Timesheet",
            "verifier_version": "k4-intake-1", "release_digest": "0" * 64, "m1_at": (pw["now"] - timedelta(minutes=1)).isoformat(), "m2_at": (pw["now"] - timedelta(seconds=30)).isoformat(),
            "root_versions": versions(pw, a), "file": obs}
    d = ok(ag(pw, "agent_derived_register", body, company=a["cid"], when=pw["now"]))
    ok(ag(pw, "agent_container_close", {"company_id": a["cid"], "source_id": book, "outcome": "EXPANDED", "members": 1}, company=a["cid"], when=pw["now"]))
    ok(ag(pw, "agent_parse_source", {"company_id": a["cid"], "source_id": d["source_id"], "copy_file_id": obs["file_id"], "copy_revision": obs["m1"]["head_revision"],
                                     "bytes_base64": base64.b64encode(data).decode()}, company=a["cid"], when=pw["now"]))
    p = one(pw, a, a["p1"])
    assert p["state"] == "READY" and p["timesheets"][1]["hours"] == "8"


# ---------------------------------------------------------------- 4. the calculation
@pytest.mark.req("PAY-003")
def test_a_period_is_calculated_only_with_confirmed_rates_and_known_opening_figures(pw):
    a = pw["cos"]["A"]
    r = no(pw, a, "payroll_calculate", period_id=a["p1"])
    assert (r["code"], r["pack"]) == ("E-PAYROLL-RATES-UNCONFIRMED", "T4127-124")
    assert "RATES_UNCONFIRMED" in codes(pw, a)
    r = do(pw, a, "payroll_rates_confirm", pack="T4127-124")
    assert r["source"].startswith("https://www.canada.ca/") and r["read_on"] and r["data"]["cpp"]["ympe"] == 76700
    assert no(pw, a, "payroll_rates_confirm", pack="T4127-999")["code"] == "E-NOT-FOUND"
    r = no(pw, a, "payroll_calculate", period_id=a["p1"])  # the Owner was paid before this system
    assert (r["code"], r["rule"], r["employee"]) == ("E-PAYROLL-OPENING", "MISSING", "E002")
    assert no(pw, a, "payroll_opening_set", employee_code="E002", **{**OPENING, "net": "2335.25"})["code"] == "E-PAYROLL-OPENING"
    do(pw, a, "payroll_opening_set", employee_code="E002", **OPENING)
    r = do(pw, a, "payroll_calculate", period_id=a["p1"])
    assert r["calculated"] == 2
    f = line(pw, a, a["p1"])["figures"]
    cpp, ei, tax = second_calculation(D("2223.00"))  # 84 h x 25.00, 1 h x 37.50, 4 percent vacation pay
    assert (f["gross"], f["vacation"], f["cpp"], f["ei"], f["tax"], f["cpp2"]) == ("2223.00", "85.50", str(cpp), str(ei), str(tax), "0.00")
    assert D(f["net"]) == D("2223.00") - cpp - ei - tax
    assert f["employer_cpp"] == f["cpp"] and D(f["employer_ei"]) == (ei * D("1.4")).quantize(D("0.01"), ROUND_HALF_UP)
    o = line(pw, a, a["p1"], "E002")["figures"]  # one of ten paid days is vacation: part of the salary, taken from the balance
    assert (o["gross"], o["vacation"], o["ei"], o["employer_ei"], o["cpp"]) == ("3000.00", "300.00", "0.00", "0.00", "164.76")
    assert o["vacation_balance"] == "-72.00"  # 120.00 before, 108.00 earned, 300.00 taken
    assert do(pw, a, "payroll_calculate", period_id=a["p1"])["calculated"] == 0  # the same inputs: the same version


# ---------------------------------------------------------------- 5. a pay slip from elsewhere, and the pay slip of the system
@pytest.mark.req("PAY-013")
def test_a_pay_slip_from_elsewhere_is_compared_and_makes_its_line_final_when_it_agrees(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    done = write_all(pw)
    assert pay_slips(done) == {} and sum(n.startswith("Pay period summary") for n in done) == 1  # a draft has no pay slip
    x = line(pw, a, a["p1"])
    src = drop(pw, a, b"%PDF-1.4 a pay slip of an earlier program", "E001 paid.pdf", media=PDF)[0]
    r = do(pw, a, "payslip_return", pay_line_id=x["pay_line_id"], source_id=src, figures={k: x["figures"][k] for k in ("gross", "vacation", "cpp", "cpp2", "ei", "tax", "net")})
    assert r["state"] == "FINAL" and (r["returned"]["result"], r["returned"]["source_id"]) == ("MATCH", src)
    y = line(pw, a, a["p1"], "E002")
    assert y["state"] == "DRAFT" and one(pw, a, a["p1"])["state"] == "DRAFT"
    # a line of a locked year does not become final any more
    day = inst.sql("SELECT pay_date FROM tfai_pay_period WHERE id = %s", [a["p1"]])[0][0]
    inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) SELECT id, %s, %s, 'LOCK', '{}', (SELECT min(id) FROM auth_user), now() FROM tfai_company WHERE id = (SELECT company_id FROM tfai_pay_period WHERE id = %s)",
             [day - timedelta(days=30), day + timedelta(days=30), a["p1"]])
    with pytest.raises(psycopg.Error, match="E-YEAR-LOCKED"):
        inst.sql("UPDATE tfai_pay_line SET state = 'FINAL' WHERE id = %s", [y["pay_line_id"]])
    inst.sql("DELETE FROM tfai_year_lock")
    # the other one comes back signed and scanned: the AI host reads it, the user confirms what it read
    scan = drop(pw, a, b"%PDF-1.4 signed and scanned", "E002 signed.pdf", media=PDF)[0]
    fig = {k: y["figures"][k] for k in ("gross", "vacation", "cpp", "cpp2", "ei", "tax", "net")}
    assert status(pw, a, period_id=a["p1"])["documents"] == [{"source_id": scan, "name": "E002 signed.pdf"}] and "documents" not in status(pw, a)
    r = host(pw, a, "payslip_return", pay_line_id=y["pay_line_id"], source_id=scan, figures={**fig, "tax": "1.00"})
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION" and line(pw, a, a["p1"], "E002")["returned"] is None
    r = do(pw, a, "payslip_return", pay_line_id=y["pay_line_id"], source_id=scan, figures={**fig, "tax": "1.00"})
    assert r["state"] == "DRAFT" and r["returned"]["differences"] == [{"figure": "tax", "calculated": fig["tax"], "pay_slip": "1.00"}]
    assert "PAYSLIP_DIFFERENT" in codes(pw, a)
    assert no(pw, a, "payslip_return", pay_line_id=y["pay_line_id"], source_id=scan, figures={"gross": "1.00"})["code"] == "E-INPUT-AMOUNT"
    other = drop(pw, a, b"%PDF-1.4 an invoice", "invoice.pdf", folder="2027/28-Invoice-Expenses", media=PDF)[0]
    assert no(pw, a, "payslip_return", pay_line_id=y["pay_line_id"], source_id=other, figures=fig)["code"] == "E-PAYROLL-SOURCE"
    assert do(pw, a, "payslip_return", pay_line_id=y["pay_line_id"], source_id=scan, figures=fig)["state"] == "FINAL"
    assert one(pw, a, a["p1"])["state"] == "FINAL" and status(pw, a, period_id=a["p1"])["documents"] == []
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'PAY_LINE_FINAL'") == [(2,)]
    # what is final does not move
    assert do(pw, a, "payroll_calculate", period_id=a["p1"])["calculated"] == 0
    assert no(pw, a, "payroll_amount_set", period_id=a["p1"], employee_code="E001", kind="BONUS", amount="10.00", reason="x")["code"] == "E-PAYROLL-FINAL"
    assert no(pw, a, "employee_set", employee_code="E001", effective_from="2027-01-10", rate="26.00")["code"] == "E-PAYROLL-FINAL"
    assert do(pw, a, "employee_set", employee_code="E001", effective_from="2027-01-10", address="3 Example Road, Toronto ON")["record"]["rate"] == "25.00"


@pytest.mark.req("PAY-003")
def test_the_pay_slip_shows_what_the_law_asks_and_how_each_figure_was_reached(pw):
    a = pw["cos"]["A"]
    a["slips"] = pay_slips(write_all(pw))
    assert len(a["slips"]) == 2 and {o["path"] for o in a["slips"].values()} == {"Inbox/2026/26-Timesheet-Payroll/Pay-Slips"}  # the payday lies in fiscal year 2026
    s = json.loads(next(o["spec"] for n, o in a["slips"].items() if "E001" in n))
    text = json.dumps(s)
    assert s["layout"] == "SLIP" and "Period 2027-01-03 to 2027-01-16, pay date 2027-01-22" in s["lines"] and "Wage rate 25.00 per hour" in s["lines"]
    assert "Final since the approval of the pay run." in text
    assert "SIN *** *** 286" in text and "46 454" not in text
    assert [r[0] for r in s["sheets"][0]["rows"]] == ["Regular pay", "Overtime", "Vacation pay"] and s["sheets"][0]["rows"][0][1] == "84 h x 25.00"
    assert [r[0] for r in s["sheets"][1]["rows"]] == ["CPP", "CPP2", "EI", "Income tax"]
    assert s["sheets"][2]["rows"][-1][0] == "Net pay" and {t["figure"] for t in s["trace"]} >= {"CPP", "Income tax", "Net pay", "Year to date"}
    assert any("T4127" in t["sources"] and "canada.ca" in t["sources"] for t in s["trace"])
    two = json.loads(next(o["spec"] for n, o in a["slips"].items() if "E002" in n))
    assert next(r for r in two["sheets"][2]["rows"] if r[0] == "Gross pay") == ["Gross pay", 300000, 600000]  # with the opening figures


def test_the_payroll_check_works_every_pay_out_again_from_the_timesheets(pw):
    """TFAI-DEC-R1C-001: the check button of the Payroll page, one fiscal year, only what does not agree."""
    a, inst = pw["cos"]["A"], pw["inst"]
    r = do(pw, a, "year_check", what="PAYROLL", fiscal_year=2026)
    assert (r["compared"], r["items"], r["gaps"]) == (2, [], []), r
    # a stored pay that is not what the timesheet gives: hours and money are both named
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_pay_line l SET inputs = jsonb_set(inputs, '{hours,regular}', '\"80\"'), result = jsonb_set(result, '{gross}', to_jsonb((result ->> 'gross')::bigint - 10000)) "
                  "FROM tfai_employee e WHERE e.id = l.employee_id AND e.code = 'E001' AND l.period_id = %s", [a["p1"]])
        got = c.execute("SELECT items FROM tfai_check_payroll(%s, (SELECT f FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = '2027-05-31'))", [a["cid"], a["cid"]]).fetchone()[0]
        c.rollback()
    assert [(x["code"], x["employee"], x["kind"]) for x in got] == [("PAY_HOURS", "E001", "regular"), ("PAY_AMOUNT", "E001", "gross")], got
    assert got[1]["amount"] == -10000 and (got[0]["timesheet"], got[0]["recorded"]) == ("84", "80")
    assert do(pw, pw["cos"]["B"], "check_list", what="PAYROLL")["check"] is None
    inst.sql("DELETE FROM tfai_year_check")


# ---------------------------------------------------------------- 6. the next periods: hours by the user, order, holidays
def rows(start, hours):
    """The rows of timesheet_record: fourteen days, regular hours as given."""
    d0 = date.fromisoformat(start)
    out = []
    for i in range(14):
        day = (d0 + timedelta(days=i)).isoformat()
        out.append({"date": day, **{k.lower(): v for k, v in hours.get(day, {}).items()}})
    return out


def sheet_id(w, co, period_id, code):
    return next(t["timesheet_id"] for t in one(w, co, period_id)["timesheets"] if t["employee_code"] == code)


def enter(w, co, period_id, start, code, hours, **p):
    return do(w, co, "timesheet_record", timesheet_id=sheet_id(w, co, period_id, code), rows=rows(start, hours), reason="Read from the signed paper", **p)


@pytest.mark.req("PAY-006")
@pytest.mark.req("PAY-002")
def test_a_scanned_timesheet_counts_only_after_the_user_confirms_the_hours(pw):
    """AT-009: what the AI host reads from a photograph is a proposal; a fault is listed, the document stays the evidence."""
    a = pw["cos"]["A"]
    clock(pw, datetime(2027, 2, 1, 15, 0, tzinfo=timezone.utc))
    a["p2"] = do(pw, a, "payroll_period_open", **P2)["period_id"]
    scan = drop(pw, a, b"%PDF-1.4 a photograph of a timesheet", "photo.pdf", media=PDF)[0]
    hours = days(P2["start_date"], NORMAL, NORMAL)
    call_ = dict(timesheet_id=sheet_id(pw, a, a["p2"], "E001"), source_id=scan, rows=rows(P2["start_date"], hours), reason="Read from the photograph")
    r = host(pw, a, "timesheet_record", **call_)
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION" and one(pw, a, a["p2"])["timesheets"][0]["state"] == "WAITING"
    assert "TIMESHEET_WAITING" in codes(pw, a)
    done = pw["inst"].web_call(a["owner"], "decision_confirm", company_id=a["cid"], decision_id=r["decision_id"], decision_sha256=r["decision_sha256"])
    assert done["ok"] and done["state"] == "ACCEPTED", done
    t = one(pw, a, a["p2"])["timesheets"][0]
    assert (t["basis"], t["hours"], t["source_id"]) == ("CONFIRMED", "80", scan)
    bad = no(pw, a, "timesheet_record", **{**call_, "rows": rows(P2["start_date"], {"2027-01-18": {"Regular": "eight"}})[:13]})
    assert bad["code"] == "E-TIMESHEET" and [f["code"] for f in bad["findings"]] == ["BAD_HOURS", "MISSING_DAY", "NO_HOURS"]
    assert no(pw, a, "timesheet_record", **{**call_, "rows": []})["code"] == "E-INPUT"
    other = drop(pw, a, b"%PDF-1.4 another invoice", "invoice2.pdf", folder="2027/28-Invoice-Expenses", media=PDF)[0]
    assert no(pw, a, "timesheet_record", **{**call_, "source_id": other})["code"] == "E-PAYROLL-SOURCE"
    enter(pw, a, a["p2"], P2["start_date"], "E002", {})  # a salary without a day of vacation: an empty sheet is right


@pytest.mark.req("PAY-003")
def test_periods_are_calculated_in_their_order_and_a_change_makes_the_later_ones_stale(pw):
    a = pw["cos"]["A"]
    clock(pw, datetime(2027, 2, 15, 15, 0, tzinfo=timezone.utc))
    a["p3"] = do(pw, a, "payroll_period_open", **P3)["period_id"]
    enter(pw, a, a["p3"], P3["start_date"], "E001", days(P3["start_date"], NORMAL, NORMAL))
    enter(pw, a, a["p3"], P3["start_date"], "E002", {})
    r = no(pw, a, "payroll_calculate", period_id=a["p3"])
    assert (r["code"], r["rule"]) == ("E-PAYROLL-PERIOD", "EARLIER") and {x["start_date"] for x in r["periods"]} == {"2027-01-17"}
    assert do(pw, a, "payroll_calculate", period_id=a["p2"])["calculated"] == 2 and do(pw, a, "payroll_calculate", period_id=a["p3"])["calculated"] == 2
    f = line(pw, a, a["p2"])["figures"]
    cpp, ei, tax = second_calculation(D("2080.00"))
    assert (f["gross"], f["cpp"], f["ei"], f["tax"]) == ("2080.00", str(cpp), str(ei), str(tax))
    # a bonus in the earlier period: over MCP a proposal, by the user at once
    r = host(pw, a, "payroll_amount_set", period_id=a["p2"], employee_code="E001", kind="BONUS", amount="500.00", reason="Year-end result")
    assert r["outcome"] == "AWAITING_USER_CONFIRMATION" and one(pw, a, a["p2"])["amounts"] == []
    do(pw, a, "payroll_amount_set", period_id=a["p2"], employee_code="E001", kind="BONUS", amount="500.00", reason="Year-end result")
    assert [line(pw, a, a[p])["state"] for p in ("p2", "p3")] == ["STALE", "STALE"] and line(pw, a, a["p3"], "E002")["state"] == "DRAFT"
    assert one(pw, a, a["p2"])["state"] == "CALCULATE_AGAIN" and codes(pw, a).count("CALCULATE_AGAIN") == 2
    assert no(pw, a, "payroll_calculate", period_id=a["p3"])["rule"] == "EARLIER"
    assert do(pw, a, "payroll_calculate", period_id=a["p2"])["calculated"] == 1
    b = line(pw, a, a["p2"])["figures"]
    assert b["gross"] == "2600.00" and D(b["tax"]) > tax  # 500.00 and its 4 percent vacation pay
    do(pw, a, "payroll_amount_set", period_id=a["p2"], employee_code="E001", kind="BONUS", amount="NONE", reason="Withdrawn")
    do(pw, a, "payroll_calculate", period_id=a["p2"])
    do(pw, a, "payroll_calculate", period_id=a["p3"])
    assert line(pw, a, a["p2"])["figures"] == f and one(pw, a, a["p3"])["state"] == "DRAFT"
    assert pw["inst"].sql("SELECT count(*) FROM tfai_pay_line WHERE period_id = %s AND state = 'REPLACED'", [a["p2"]])[0][0] == 2  # kept


@pytest.mark.req("PAY-003")
def test_public_holiday_pay_comes_from_the_four_weeks_before_and_is_never_guessed(pw):
    a, b = pw["cos"]["A"], pw["cos"]["B"]
    clock(pw, datetime(2027, 3, 1, 15, 0, tzinfo=timezone.utc))
    for co in (a, b):
        if co is b:
            do(pw, b, "employee_set", **{**HOURLY, "start_date": "2026-01-05"})
            do(pw, b, "payroll_opening_set", employee_code="E001", **{**OPENING, "until": "2027-02-26"})
            do(pw, b, "payroll_rates_confirm", pack="T4127-124")
        co["p4"] = do(pw, co, "payroll_period_open", **P4)["period_id"]
    hours = days(P4["start_date"], (0, 0, 8, 8, 8, 8, 0), NORMAL)
    for co in (a, b):
        enter(pw, co, co["p4"], P4["start_date"], "E001", hours)
    enter(pw, a, a["p4"], P4["start_date"], "E002", {})
    do(pw, a, "payroll_calculate", period_id=a["p4"])
    x = line(pw, a, a["p4"])
    # 160 h x 25.00 and 4 percent, divided by 20 = 208.00; 72 h x 25.00 = 1,800.00; 4 percent of both = 80.32
    assert (x["figures"]["holiday"], x["figures"]["gross"]) == ("208.00", "2088.32"), x["figures"]
    assert any("Family Day" in s[0] for s in x["steps"])
    enter(pw, a, a["p4"], P4["start_date"], "E001", {**hours, "2027-02-15": {"Holiday": "4.00"}})  # worked on the holiday: 4 h x 25.00 x 1.5 besides
    do(pw, a, "payroll_calculate", period_id=a["p4"])
    assert line(pw, a, a["p4"])["figures"]["gross"] == "2244.32"
    # where the four weeks are not in the system, the amount is asked for
    r = no(pw, b, "payroll_calculate", period_id=b["p4"])
    assert (r["code"], r["employee"], r["holiday"]) == ("E-PAYROLL-HOLIDAY-BASE", "E001", "2027-02-15")
    do(pw, b, "payroll_amount_set", period_id=b["p4"], employee_code="E001", kind="HOLIDAY_PAY", amount="200.00", reason="From the payroll of the year before")
    do(pw, b, "payroll_calculate", period_id=b["p4"])
    assert line(pw, b, b["p4"])["figures"]["gross"] == "2080.00"


@pytest.mark.req("PAY-013")
def test_pay_runs_are_approved_in_their_order_and_the_latest_final_period_can_be_opened_again(pw):
    a = pw["cos"]["A"]
    r = no(pw, a, "payroll_approve", **approval(pw, a, a["p3"]))  # the year to date of its pay slips needs the run before it
    assert (r["code"], r["rule"], {x["start_date"] for x in r["periods"]}) == ("E-PAYROLL-PERIOD", "EARLIER", {P2["start_date"]}), r
    assert [line(pw, a, a[p])["state"] for p in ("p2", "p3")] == ["DRAFT", "DRAFT"] and line(pw, a, a["p3"])["returned"] is None
    for p in ("p2", "p3"):
        approve(pw, a, a[p])
        assert one(pw, a, a[p])["state"] == "FINAL"
    slips = pay_slips(write_all(pw))
    pick = lambda code, start: next(o for n, o in sorted(slips.items(), reverse=True) if code in n and start in n)  # noqa: E731
    assert no(pw, a, "payroll_reopen", period_id=a["p2"], reason="Wrong hours")["rule"] == "LATER_FINAL"
    assert no(pw, a, "payroll_reopen", period_id=a["p4"], reason="Wrong hours")["code"] == "E-STATE-TRANSITION"
    assert host(pw, a, "payroll_reopen", period_id=a["p3"], reason="Wrong hours")["outcome"] == "AWAITING_USER_CONFIRMATION"
    r = do(pw, a, "payroll_reopen", period_id=a["p3"], reason="Wrong hours")
    assert r["reopened"] == 2 and one(pw, a, a["p3"])["state"] == "READY" and line(pw, a, a["p4"])["state"] == "STALE"
    enter(pw, a, a["p3"], P3["start_date"], "E001", days(P3["start_date"], NORMAL, (0, 8, 8, 8, 8, 4, 0)))
    do(pw, a, "payroll_calculate", period_id=a["p3"])
    x = line(pw, a, a["p3"])
    assert x["version"] == 2 and x["figures"]["gross"] == "1976.00"  # 76 h
    # the pay slip of before is an old version: it makes nothing final
    old = pick("E001", P3["start_date"])["bytes"]["PDF"]
    assert pay_slips(write_all(pw)) == {}
    for n, data in enumerate((old, old + b"\n")):
        drop(pw, a, data, f"old {n}.pdf", media=PDF)
        assert line(pw, a, a["p3"])["state"] == "DRAFT"
    approve(pw, a, a["p3"])
    assert one(pw, a, a["p3"])["state"] == "FINAL" and len(pay_slips(write_all(pw))) == 2
    do(pw, a, "payroll_calculate", period_id=a["p4"])
    assert pw["inst"].sql("SELECT count(*) FROM tfai_pay_line WHERE company_id = %s AND state = 'REOPENED'", [a["cid"]]) == [(2,)]


# ---------------------------------------------------------------- 7. remittances and the bank
def bank(w, co, start, end, opening, lines):
    """A bank statement of the synthetic company account, through the Inbox: the lines (id by description)."""
    if "acct" not in co:
        w["inst"].settle(co["owner"], "profile_set", company_id=co["cid"], fiscal_year_end="12-31", fiscal_period_start="2027-01-01", functional_currency="CAD")
        co["acct"] = w["inst"].settle(co["owner"], "account_register", company_id=co["cid"], kind="BANK", currency="CAD", institution="Synthetic Bank",
                                      display_name="Chequing", identifier="4321")["account_id"]
        co["map"] = w["inst"].ok(co["owner"], "mapping_create", company_id=co["cid"], kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    data = ("date,description,amount,ref\n" + "".join(f"{d},{t},{x},\n" for d, t, x in lines)).encode()
    src = read(w, co, data, f"bank {start}.csv", folder="2027/21-Bank-Statements")
    closing = D(opening) + sum(D(x) for _, _, x in lines)
    st = w["inst"].ok(co["owner"], "statement_import", company_id=co["cid"], source_id=src, account_id=co["acct"], mapping_id=co["map"],
                      period_start=start, period_end=end, opening=opening, closing=str(closing))["statement_id"]
    return {t: str(i) for i, t in w["inst"].sql("SELECT id, description FROM tfai_txn_line WHERE statement_id = %s", [st])}


def remit(w, co, start):
    return next(r for r in status(w, co)["remittances"] if r["period_from"] == start)


@pytest.mark.req("PAY-015")
@pytest.mark.req("PAY-008")
def test_a_remittance_has_its_amount_and_due_date_and_the_bank_line_proves_it(pw):
    a = pw["cos"]["A"]
    jan, feb = remit(pw, a, "2027-01-01"), remit(pw, a, "2027-02-01")
    want = sum(D(x["figures"][k]) for x in one(pw, a, a["p1"])["lines"] for k in ("cpp", "cpp2", "ei", "tax", "employer_cpp", "employer_cpp2", "employer_ei"))
    assert (D(jan["due_amount"]), jan["due"], jan["payslips"], jan["remitter"]) == (want, "2027-02-15", 2, "REGULAR")
    assert (feb["due"], feb["payslips"], feb["paid"]) == ("2027-03-15", 4, "0.00")
    assert "REMITTANCE_LATE" in codes(pw, a) and "REMITTANCE_DUE" in codes(pw, a)  # March 1
    net = {(p, c): line(pw, a, a[p], c)["figures"]["net"] for p in ("p1", "p2") for c in ("E001", "E002")}
    ids = bank(pw, a, "2027-01-01", "2027-02-28", "50000.00", [
        ("2027-01-22", "Wages one", f"-{net['p1', 'E001']}"), ("2027-01-25", "Wages two", f"-{net['p1', 'E002']}"), ("2027-02-05", "Wages three", f"-{net['p2', 'E001']}"),
        ("2027-02-10", "Receiver General", f"-{jan['due_amount']}"), ("2027-02-11", "Customer", jan["due_amount"]), ("2027-02-12", "Part", "-100.00")])
    jan = remit(pw, a, "2027-01-01")
    assert [c["line_id"] for c in jan["candidates"]] == [ids["Receiver General"]]  # the same amount coming in is none
    assert no(pw, a, "payroll_remittance_match", period_from="2027-01-01", line_id=ids["Customer"])["code"] == "E-PAYROLL-PAYMENT"
    assert no(pw, a, "payroll_remittance_match", period_from="2027-01-02", line_id=ids["Part"])["code"] == "E-NOT-FOUND"
    assert no(pw, a, "payroll_remittance_match", period_from="2027-02-01", line_id=ids["Wages one"])["code"] == "E-PAYROLL-PAYMENT"  # before the period
    r = do(pw, a, "payroll_remittance_match", period_from="2027-01-01", line_id=ids["Receiver General"])
    assert (r["difference"], r["candidates"]) == ("0.00", []) and "REMITTANCE_LATE" not in codes(pw, a)
    assert no(pw, a, "payroll_remittance_match", period_from="2027-01-01", line_id=ids["Receiver General"])["code"] == "E-CONFLICT"
    r = do(pw, a, "payroll_remittance_match", period_from="2027-01-01", line_id=ids["Receiver General"], withdraw=True)
    assert r["paid"] == "0.00" and "REMITTANCE_LATE" in codes(pw, a)
    do(pw, a, "payroll_remittance_match", period_from="2027-01-01", line_id=ids["Receiver General"])
    do(pw, a, "payroll_remittance_match", period_from="2027-02-01", line_id=ids["Part"])
    assert remit(pw, a, "2027-02-01")["paid"] == "100.00"


@pytest.mark.req("PAY-015")
@pytest.mark.parametrize("kind,start,want", [("QUARTERLY", "2027-01-01", [("2027-01-01", "2027-03-31", "2027-04-15")]),
                                             ("ACCELERATED_1", "2027-01-01", [("2027-01-16", "2027-01-31", "2027-02-10"), ("2027-02-01", "2027-02-15", "2027-02-25"),
                                                                              ("2027-02-16", "2027-02-28", "2027-03-10"), ("2027-03-01", "2027-03-15", "2027-03-25")])])
def test_the_remitter_type_divides_the_year_and_moves_the_due_dates(pw, kind, start, want):
    b = pw["cos"]["A"]
    assert no(pw, b, "payroll_settings_set", remitter="QUARTERLY", effective_from="2027-02-01")["code"] == "E-INPUT-DATE"
    assert no(pw, b, "payroll_settings_set", remitter="ACCELERATED_2", effective_from=start)["code"] == "E-INPUT"
    do(pw, b, "payroll_settings_set", remitter=kind, effective_from=start)
    got = pw["inst"].sql("SELECT period_from::text, period_to::text, due::text FROM tfai_payroll_remit(%s, 2027) WHERE lines > 0", [b["cid"]])
    do(pw, b, "payroll_settings_set", remitter="REGULAR", effective_from=start)
    assert got == want


@pytest.mark.req("PAY-015")
def test_a_due_day_on_a_weekend_or_a_holiday_of_the_cra_moves_to_the_next_business_day(pw):
    due = lambda d: pw["inst"].sql("SELECT tfai_cra_due(%s)::text", [d])[0][0]  # noqa: E731
    assert [due(d) for d in ("2027-05-15", "2026-12-25", "2027-02-15", "2027-03-26")] == ["2027-05-17", "2026-12-28", "2027-02-15", "2027-03-30"]


# ---------------------------------------------------------------- 8. the ledger entry
ACCOUNTS = dict(wages_account="6500 Wages", employer_cost_account="6510 Employer CPP and EI", vacation_account="2350 Vacation pay", cra_account="2300 Payroll deductions", net_pay_account="1010")


@pytest.mark.req("PAY-014")
def test_a_final_period_becomes_a_balanced_proposal_and_employee_deductions_are_no_expense(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    assert host(pw, a, "payroll_entry_propose", period_id=a["p4"], **ACCOUNTS)["code"] == "E-PAYROLL-NOT-FINAL"
    assert host(pw, a, "payroll_entry_propose", period_id=a["p1"], **ACCOUNTS)["code"] == "E-ACCOUNT-UNMAPPED"  # no chart of accounts yet
    host(pw, a, "proposal_create", kind="EXPENSE", content={"lines": [{"account": x} for x in ACCOUNTS.values()]})  # refused; the test client imports a chart
    assert host(pw, a, "payroll_entry_propose", period_id=a["p1"], **{**ACCOUNTS, "cra_account": ""})["code"] == "E-INPUT-MISSING"
    r = host(pw, a, "payroll_entry_propose", period_id=a["p1"], **ACCOUNTS)
    assert r["ok"], r
    pid = r["proposal"]["proposal_id"]
    got = inst.ok(a["owner"], "proposal_get", company_id=a["cid"], proposal_id=pid)
    lines = {x["account"]: (x["side"], D(x["amount_minor"]) / 100) for x in got["content"]["lines"]}
    f = [x["figures"] for x in one(pw, a, a["p1"])["lines"]]
    total = lambda *k: sum(D(x[n]) for x in f for n in k)  # noqa: E731
    employer = total("employer_cpp", "employer_cpp2", "employer_ei")
    assert sum(v for s, v in lines.values() if s == "DEBIT") == sum(v for s, v in lines.values() if s == "CREDIT")
    assert lines["6510 Employer CPP and EI"] == ("DEBIT", employer) and lines["1010"] == ("CREDIT", total("net"))
    assert lines["2300 Payroll deductions"] == ("CREDIT", total("cpp", "cpp2", "ei", "tax") + employer)
    assert lines["6500 Wages"] == ("DEBIT", total("gross") - D("300.00") + D("108.00")) and lines["2350 Vacation pay"] == ("DEBIT", D("192.00"))  # vacation taken 300.00, earned 108.00
    assert inst.sql("SELECT status FROM tfai_proposal WHERE id = %s", [pid]) == [("PROPOSED",)]
    assert host(pw, a, "payroll_entry_propose", period_id=a["p1"], **ACCOUNTS)["code"] == "E-CONFLICT"


# ---------------------------------------------------------------- 9. reports, employee list, T4 drafts
def report(w, co, kind):
    r = w["inst"].ok(co["owner"], "output_request", company_id=co["cid"], report=kind, fiscal_year=2027)
    return r, w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = %s ORDER BY version_no DESC LIMIT 1", [co["cid"], kind])[0][0]


@pytest.mark.req("PAY-008")
def test_the_register_and_the_remittance_report_agree_with_the_pay_slips_and_the_bank(pw):
    a = pw["cos"]["A"]
    s = report(pw, a, "PAYROLL_REGISTER")[1]
    reg, by = s["sheets"]
    assert len(reg["rows"]) == 8 and [r[5] for r in reg["rows"]].count("FINAL") == 6
    assert [r[-1] for r in reg["rows"][:4]] == ["PAID 2027-01-22", "PAID 2027-01-25", "PAID 2027-02-05", "NOT SEEN"]
    cents = lambda x: int(D(x) * 100)  # noqa: E731
    assert sum(r[6] for r in reg["rows"]) == sum(cents(x["figures"]["gross"]) for p in ("p1", "p2", "p3", "p4") for x in one(pw, a, a[p])["lines"])
    assert [r[2] for r in by["rows"]] == ["Pay slips", "Opening figures until 2027-01-08", "Pay slips"]
    s = report(pw, a, "PAYROLL_REMITTANCES")[1]
    assert [(r[0], r[4], r[-1]) for r in s["sheets"][0]["rows"]] == [("2027-01-01", "2027-02-15", "PAID"), ("2027-02-01", "2027-03-15", "DIFFERENT"), ("2027-03-01", "2027-04-15", "OPEN")]
    assert [r[3] for r in s["sheets"][1]["rows"]] == ["Receiver General", "Part"]


@pytest.mark.req("PAY-008")
@pytest.mark.req("TAX-024")
def test_the_payroll_account_is_compared_with_the_balance_the_cra_stated(pw):
    """WP-15 (FU-70): on 2027-03-01 the January remittance is owed and paid, 100.00 came in advance for February, which is owed on 2027-03-15."""
    a = pw["cos"]["A"]
    s = report(pw, a, "CRA_ACCOUNTS")[1]
    row = next(r for r in s["sheets"][0]["rows"] if r[0] == "Payroll deductions")
    owed, end = int(D(remit(pw, a, "2027-01-01")["due_amount"]) * 100), -10000
    assert row[1:] == [0, owed, -owed - 10000, end, None, None, None, "Not compared, no balance stated"]
    do(pw, a, "register_set", entries=[{"kind": "CRA", "values": {"account": "PAYROLL", "what": "BALANCE", "day": "2027-02-28", "amount": str(D(end + 1234) / 100)}}])
    row = next(r for r in report(pw, a, "CRA_ACCOUNTS")[1]["sheets"][0]["rows"] if r[0] == "Payroll deductions")
    assert row[4:] == [end, end + 1234, "2027-02-28", -1234, "Differs"]
    pw["inst"].sql("DELETE FROM tfai_register_entry")  # an entry would keep the migration of WP-15 from going back in the last test here


@pytest.mark.req("PAY-004")
@pytest.mark.req("PAY-011")
def test_the_t4_draft_and_the_employee_list_carry_a_place_for_the_number_and_the_cipher_goes_to_the_agent_only(pw):
    a, inst = pw["cos"]["A"], pw["inst"]
    write_all(pw)
    eid = {e["code"]: e["employee_id"] for e in status(pw, a)["employees"]}
    r, s = report(pw, a, "T4_DRAFTS")
    points, slips, summary = (x["rows"] for x in s["sheets"])
    assert "DRAFT - prepared for CPA review - not filed" in s["lines"] and "Due 2028-02-29" in s["lines"]
    one_, two = slips
    lines = [line(pw, a, a[p])["figures"] for p in ("p1", "p2", "p3")]  # what is not final is not in the draft
    cents = lambda k: sum(int(D(x[k]) * 100) for x in lines)  # noqa: E731
    assert one_[1] == "{{SIN:" + eid["E001"] + "}}" and one_[5:10] == [cents("gross"), cents("cpp"), 0, cents("ei"), cents("tax")]
    assert one_[10] == one_[11] == cents("gross") and one_[12] is None and one_[14] == "1"
    assert two[1] == "000000000" and two[12] == "EI" and two[10] == 0 and two[5] == 4 * 300000  # with the opening figures
    text = [f"{k} {c} {p}" for k, c, p in points]
    for part in ("Pay E001 1 pay slips of the year are not final", "Employee E002 Social insurance number missing", "Opening figures until 2027-01-08", "Line 82"):
        assert any(part in t for t in text), (part, text)
    v = {x[0]: x[2] for x in summary}
    assert v["80"] == sum(v[k] for k in ("16", "16A", "27", "27A", "18", "19", "22")) and v["82"] is None and v["14"] == one_[5] + two[5]
    # the agent's call has the ciphertext beside the order, for the Worker; no answer to the user or the AI host has it
    o = nxt_output(pw)
    assert o["path"] == "40-CPA-Worksheets/2027" and o["secrets"] == [{"employee_id": eid["E001"], "cipher": CIPHER["cipher"], "key": CIPHER["key"]}]
    assert "secrets" not in json.dumps(r) and CIPHER["cipher"] not in o["spec"]
    write_all(pw)
    s = report(pw, a, "EMPLOYEE_LIST")[1]
    assert [r[2] for r in s["sheets"][0]["rows"]] == ["{{SIN:" + eid["E001"] + "}}", "MISSING"]
    o = nxt_output(pw)
    assert o["path"] == "70-Employee-Private" and o["formats"] == ["XLSX"]
    write_all(pw)
    assert CIPHER["cipher"] not in json.dumps(inst.ok(a["owner"], "output_list", company_id=a["cid"])) + json.dumps(status(pw, a))
    assert everywhere(inst, CIPHER["cipher"]) == ["public.tfai_employee"]


@pytest.mark.req("PAY-004")
@pytest.mark.req("PAY-011")
def test_the_place_for_a_number_in_the_text_of_a_document_stays_text(pw):
    """The description of a bank or ledger row can hold anything: in any other report the mark is broken and no cipher goes out."""
    a, inst = pw["cos"]["A"], pw["inst"]
    write_all(pw)
    mark = "{{SIN:" + next(e["employee_id"] for e in status(pw, a)["employees"] if e["code"] == "E001") + "}}"
    spec = {"title": "Synthetic", "lines": [mark], "notes": [], "trace": [{"figure": "a", "sources": "b", "rule": "c"}],
            "sheets": [{"name": "Rows", "columns": [{"title": "Text", "type": "TEXT"}], "rows": [["Refund {" + mark + mark]]}]}
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        uid = c.execute("SELECT requested_by_id FROM tfai_output WHERE company_id = %s LIMIT 1", [a["cid"]]).fetchone()[0]
        got = c.execute("SELECT o.spec, o.spec_sha256 = encode(sha256(convert_to(o.spec::text, 'UTF8')), 'hex') FROM public.tfai_output_order(%s, %s, 'PAYROLL_REGISTER', 2027, '', %s, (SELECT f.id FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.start_date = '2027-01-01')) o",
                        [a["cid"], uid, json.dumps(spec), a["cid"]]).fetchone()
    assert "{{SIN:" not in json.dumps(got[0]) and json.dumps(got[0]).count("{ {SIN:") == 3 and got[1] is True
    o = nxt_output(pw)
    assert "secrets" not in o and "{{SIN:" not in o["spec"]
    write_all(pw)


# ---------------------------------------------------------------- 10. isolation, questions for the CPA, the way back
@pytest.mark.req("PAY-009")
@pytest.mark.req("PAY-001")
def test_a_related_person_waits_for_the_cpa_and_nothing_of_one_company_is_seen_in_another(pw):
    a, b = pw["cos"]["A"], pw["cos"]["B"]
    r = do(pw, b, "employee_set", **{**HOURLY, "name": "Synthetic Relative", "relation": "RELATED", "ei": "OPEN", "effective_from": "2027-03-01", "start_date": "2027-03-01"})
    assert "CPA_EI" in codes(pw, b)
    pid = do(pw, b, "payroll_period_open", frequency="BIWEEKLY", start_date="2027-02-28", end_date="2027-03-13", pay_date="2027-03-19")["period_id"]
    for c in ("E001", r["code"]):
        enter(pw, b, pid, "2027-02-28", c, days("2027-02-28", (0, 8, 8, 8, 8, 8, 0), NORMAL))
    x = no(pw, b, "payroll_calculate", period_id=pid)
    assert (x["code"], x.get("employee")) == ("E-EMPLOYEE-CPA-QUESTION", "E002")
    do(pw, b, "employee_set", employee_code="E002", effective_from="2027-03-01", ei="INSURABLE", ei_reason="The CPA answered: terms like those of a stranger")
    assert do(pw, b, "payroll_calculate", period_id=pid)["calculated"] == 2
    # the 0 months of an exemption do not outlive it, also when the page sends them back
    assert do(pw, b, "employee_set", employee_code="E002", effective_from="2027-06-01", cpp="EXEMPT", cpp_reason="Receives a pension")["record"]["cpp_months"] == 0
    assert do(pw, b, "employee_set", employee_code="E002", effective_from="2027-07-01", cpp="NORMAL")["record"]["cpp_months"] == 12
    assert do(pw, b, "employee_set", employee_code="E002", effective_from="2027-08-01", cpp="NORMAL", cpp_months="0")["record"]["cpp_months"] == 12
    # the other company's ids are not found
    ln = line(pw, a, a["p4"])["pay_line_id"]
    for tool, p in (("payroll_calculate", {"period_id": a["p4"]}), ("payroll_reopen", {"period_id": a["p3"], "reason": "x"}), ("payroll_status", {"period_id": a["p1"]}),
                    ("payslip_return", {"pay_line_id": ln, "source_id": str(uuid.uuid4()), "figures": {}}), ("employee_sin_set", {"employee_id": status(pw, a)["employees"][0]["employee_id"], **CIPHER}),
                    ("timesheet_record", {"timesheet_id": sheet_id(pw, a, a["p4"], "E001"), "rows": rows(P4["start_date"], {})})):
        assert no(pw, b, tool, **p)["code"] == "E-NOT-FOUND", tool
    assert "Synthetic Worker" not in json.dumps([e for e in status(pw, b)["employees"] if e["code"] == "E002"])


@pytest.mark.req("PAY-009")
def test_the_migration_goes_back_and_forward_and_refuses_while_a_final_pay_exists(pw):
    from .test_wp12_desk import _functions, _head
    inst = pw["inst"]
    here = _functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")
    with pytest.raises(Exception) as e:
        inst.manage("migrate", "--database", "operator", "banking", "0036_drive_output")
    assert "E-PAYROLL-HISTORY" in str(e.value) + str(getattr(e.value, "stderr", "")) + str(getattr(e.value, "output", "")) and _head(inst) == 51  # the newer migration is reversed, this one is not
    with psycopg.connect(inst.super_url(), autocommit=True) as c:  # test only: past the immutability triggers
        c.execute("SET session_replication_role = replica")
        c.execute("DELETE FROM tfai_user_decision")
        c.execute("DELETE FROM tfai_employee")
    inst.sql("UPDATE tfai_pay_line SET state = 'REPLACED' WHERE state IN ('FINAL', 'REOPENED')")
    inst.manage("migrate", "--database", "operator", "banking", "0036_drive_output")
    assert _head(inst) == 50 and inst.sql("SELECT count(*) FROM pg_class WHERE relname LIKE 'tfai_pay%' OR relname LIKE 'tfai_employee%' OR relname LIKE 'tfai_timesheet%'") == [(0,)]
    assert inst.sql("SELECT count(*) FROM tfai_tool WHERE name ~ '^(payroll|payslip|timesheet|employee)_'") == [(0,)]
    a = pw["cos"]["A"]
    assert inst.ok(a["owner"], "output_list", company_id=a["cid"])["ok"]
    inst.manage("migrate", "--database", "operator", "--noinput")
    inst.accept_inbox()
    assert _head(inst) == 78 and (_functions(inst), inst.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")) == here
