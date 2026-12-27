"""WP-17, K3: the rented home, the vehicle, tolls and parking (FU-51 to FU-54; TFAI-DEC-R1B-002; schema head 53). One synthetic
company whose owner rents a home and drives an own car. Areas, rent, trips and bills are invented; every expected figure is written
here by hand. The file of the tracking app is invented too: its columns are found by their titles. Synthetic data only."""
import base64
import json
import uuid
from datetime import datetime, timedelta, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .b19_world import Books
from .h2 import fid, file_obs
from .test_wp01_settings import TAX, account, profile
from .test_wp02_intake import CSV, T0, ag, at, company, ok, under, versions
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp12_desk import _functions, _head, make, year
from .test_wp13_invoices import GST, buy, export, full, problems, refused, run, web
from .test_wp14_payroll import clock, drop, home, read

Y = 2026
COA = [("1010", "Chequing", "Cash and Bank"), ("2100", "Corporate card", "Credit Card"), ("2000", "Accounts payable", "Liability"), ("2400", "Due to shareholder", "Liability"),
       ("2210", "GST/HST", "Liability"), ("5200", "Office supplies", "Operating Expense"), ("5600", "Office rent", "Operating Expense"), ("5610", "Utilities", "Operating Expense"),
       ("5620", "Internet", "Operating Expense"), ("5700", "Vehicle allowance", "Operating Expense"), ("5710", "Tolls and parking", "Operating Expense")]
HOME = dict(effective_from="2026-01-01", unit="SQFT", payer="OWNER", names=["Sam Example"], reason="Areas as measured by the owner",
            areas=[{"name": "Office", "size": "150", "use": "BUSINESS"}, {"name": "Den", "size": "250", "use": "SHARED", "percent": "50"}, {"name": "Living rooms", "size": "600", "use": "PERSONAL"}],
            kinds={"INTERNET": "50"}, rent={"amount": "2000.00", "day": 1, "landlord": "Birchgrove Properties", "includes": ["WATER"]},
            accounts={"RENT": "5600", "ELECTRICITY": "5610", "GAS": "5610", "INTERNET": "5620"})
HOME_APRIL = {**HOME, "effective_from": "2026-04-01", "reason": "The den is private again",
              "areas": [{"name": "Office", "size": "200", "use": "BUSINESS"}, {"name": "Living rooms", "size": "800", "use": "PERSONAL"}]}
CAR = dict(effective_from="2026-01-01", owner="OWNER", description="Own car", payer="OWNER", ontario_90=True, names=["Sam Example"], reason="The car is in the owner's name",
           accounts={"ALLOWANCE": "5700", "TOLL": "5710", "PARKING": "5710"})
# (date, from, to, activity, purpose, kilometres): business 1,200 in January, 1,500 in February, 1,400 in March, 1,500 in April, 300 in June
TRIPS = [("01/12/2026", "Home", "Kingston", "Business", "Acme workshop", "700.0"), ("01/20/2026", "Home", "Ottawa", "Business", "Acme review", "500.0"), ("01/24/2026", "Home", "Cottage", "Personal", "", "180.0"),
         ("02/10/2026", "Home", "Sudbury", "Business", "Bluewater survey", "1,500.0"), ("03/03/2026", "Home", "Toronto", "Business", "Acme meeting", "600.0"),
         ("03/18/2026", "Home", "Windsor", "Business", "Cedar visit", "800.0"), ("04/14/2026", "Home", "Sudbury", "Business", "Bluewater survey", "1,500.0"),
         ("05/09/2026", "Home", "Mall", "Personal", "", "20.0"), ("06/16/2026", "Home", "Barrie", "", "", "300.0")]


def triplog(trips, start="01/01/2026", end="06/30/2026", unit="km", total=None):
    """The CSV of a tracking app, invented: a few lines of heading, the titles, one row for each trip, a total."""
    out = ["TripLog Mileage Report", f"Period: {start} - {end}", "", f"Date,Start Location,End Location,Activity,Purpose,Mileage ({unit}),Vehicle"]
    out += [f'{d},{a},"{b}, ON",{act},{why},"{km}",Car' for d, a, b, act, why, km in trips]
    out.append(f'Total,,,,,"{total if total is not None else sum(D(t[5].replace(",", "")) for t in trips)}",')
    return "\r\n".join(out) + "\r\n"


def parse(inst, text, received="2026-07-10", **hint):
    return inst.sql("SELECT tfai_mileage_parse(%s, %s, %s)", [text, json.dumps(hint), received])[0][0]


def put_report(w, text, name="triplog.csv"):
    """The text of a CSV of folder 28 as the reader stores it. The way there over the agent is tested in test_wp14_payroll.py."""
    i, bk = w["inst"], w["bk"]
    src = i.register(bk.usr, bk.cid, text.encode(), name, "text/csv")
    i.sql("SELECT tfai_mileage_store(%s, %s, tfai_mileage_parse(%s, '{}', tfai_today()), NULL, '')", [bk.cid, src, text])
    return src


def gl_text(rows):
    out = ["Synthetic\nAccount Transactions (General Ledger)\nDate Range: 2026-01-01 to 2026-12-31\n", "Account Number,Date,Description,Debit,Credit"]
    for code, _, _ in COA:
        for day, text, amounts in rows:
            if code in amounts:
                v = D(amounts[code])
                out.append(f"{code},{day},{text},{v if v > 0 else ''},{-v if v < 0 else ''}")
    return "\n".join(out) + "\n"


def gl(w, rows):
    return export(w, gl_text(rows), "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})


SUPPLIES = ("2026-03-05", "Northwind Office Supply", {"5200": "100.00", "2210": "13.00", "2100": "-113.00"})


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    return rented_home(tmp_path_factory, "costs")


def rented_home(tmp_path_factory, name):
    inst = world(tmp_path_factory, name)
    bk = Books(inst, "INV")
    w = {"inst": inst, "bk": bk}
    w["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card")
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": "CO-INV Synthetic"})
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=dict(now["content"], profile=p, tax=dict(TAX), accounts=accounts), unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    export(w, "Chart of Accounts\nExported 2026-06-30\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{n},{t},Active\n" for c, n, t in COA), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    gl(w, [SUPPLIES])
    _, st = csv_import(bk, bk.acct, "2026-01-01", "2026-12-31", [], "10000.00", "10000.00")
    _, st = csv_import(bk, w["card"], "2026-01-01", "2026-12-31", [("2026-03-06", "NORTHWIND OFFICE 0042", "-113.00")], "0.00", "113.00")
    assert st["balance_state"] == "BALANCED", st
    buy(w, "Northwind Office Supply", "113.00", "2026-03-05", number="R-1001", subtotal="100.00", tax="13.00", lines=[("Paper and toner", "100.00")])
    sam = "Sam Example"
    buy(w, "Lakefront Hydro", "113.00", "2026-04-10", kind="BILL", number="HY-4", subtotal="100.00", tax="13.00", buyer=sam, service_from="2026-03-12", service_to="2026-04-10", description="Electricity", due_date="2026-04-30")
    buy(w, "Northline Internet", "90.40", "2026-02-05", kind="BILL", number="NI-2", subtotal="80.00", tax="10.40", buyer=sam, due_date="2026-02-20")
    buy(w, "Town of Example", "61.00", "2026-03-31", kind="BILL", number="WA-1", gst=None, buyer=sam, description="Water and wastewater")
    buy(w, "407 ETR", "48.60", "2026-03-20", kind="BILL", number="T-900", buyer=sam, service_from="2026-02-20", service_to="2026-03-19")
    buy(w, "Green P Parking", "8.00", "2026-03-03", number="P-1", gst=None, buyer=None)
    buy(w, "Green P Parking", "6.00", "2026-05-20", number="P-2", gst=None, buyer=None)
    buy(w, "Petro-Canada", "56.50", "2026-03-18", number="F-1", subtotal="50.00", tax="6.50", buyer=None)
    at(inst, datetime(2026, 7, 20, 15, 0, tzinfo=timezone.utc))
    return w


def uses(w):
    return {(d["use"], d["number"]): d for d in full(w, "EXPENSE")["documents"]}


# ---------------------------------------------------------------- 1. the reader
@pytest.mark.req("VEH-002")
@pytest.mark.req("VEH-003")
@pytest.mark.req("VEH-004")
def test_a_mileage_report_is_read_by_its_titles_and_never_guessed(cw):
    i = cw["inst"]
    r = parse(i, triplog(TRIPS))
    assert (r["state"], r["from"], r["to"], len(r["trips"]), r["findings"]) == ("READY", "2026-01-01", "2026-06-30", 9, [])
    t = r["trips"][3]
    assert (t["d"], t["dist"], t["unit"], t["km"], t["to"], t["act"], t["purpose"]) == ("2026-02-10", "1500.0".replace("1500.0", "1,500.0"), "KM", "1500", "Sudbury, ON", "Business", "Bluewater survey")
    # miles: the original stays beside the kilometres
    m = parse(i, triplog([("01/13/2026", "A", "B", "Business", "x", "100.0")], unit="mi"))
    assert (m["trips"][0]["dist"], m["trips"][0]["unit"], m["trips"][0]["km"]) == ("100.0", "MI", "160.934")
    # day or month first is decided by the whole column; when it cannot be, it is a question
    few = [("01/02/2026", "A", "B", "Business", "x", "10")]
    assert parse(i, triplog(few))["trips"][0]["d"] == "2026-01-02"  # the period above the table ends on 06/30
    amb = triplog(few, "01/01/2026", "05/06/2026")
    r = parse(i, amb)
    assert (r["state"], r["findings"], r["trips"]) == ("OPEN", [{"code": "DATE_AMBIGUOUS"}], [])
    r = parse(i, amb, date_format="DMY", from_date="2026-01-01", to_date="2026-06-30")
    assert (r["state"], r["trips"][0]["d"]) == ("READY", "2026-02-01")
    # no unit anywhere: open; a line of trips that cannot be read: open; a total that differs, a trip twice: said
    r = parse(i, triplog(TRIPS).replace("Mileage (km)", "Mileage"))
    assert (r["state"], [f["code"] for f in r["findings"]]) == ("OPEN", ["UNIT_UNKNOWN"])
    r = parse(i, triplog(TRIPS).replace('"600.0"', '"six hundred"'))
    assert r["state"] == "OPEN" and {"code": "ROWS_UNREAD", "count": 1} in r["findings"]
    r = parse(i, triplog(TRIPS + [TRIPS[0]], total="9000"))
    assert [f["code"] for f in r["findings"]] == ["TRIPS_TWICE", "TOTAL_DIFFERS"] and len(r["trips"]) == 9
    # no period above the table: the whole months of the trips, and said
    r = parse(i, "\n".join(triplog(TRIPS).splitlines()[3:]))
    assert (r["from"], r["to"], r["findings"]) == ("2026-01-01", "2026-06-30", [{"code": "DAYS_FROM_TRIPS"}])
    # another layout: semicolons, ISO dates, odometer, a cell with a line break, a file cut inside a cell
    other = 'Trip date;Origin;Destination;Category;Notes;Distance;Unit;Odometer start;Odometer end\n2026-02-03;A;"B\nSuite 4";Work;Site visit;12.5;km;1000;1012\n2026-02-04;B;A;Work;Site visit;90;km;1012;1040\n'
    r = parse(i, other)
    assert (r["state"], [x["km"] for x in r["trips"]], r["trips"][0]["to"]) == ("READY", ["12.5", "90"], "B Suite 4")
    assert {"code": "DISTANCE_ODD", "count": 1} in r["findings"]
    assert parse(i, other + '2026-02-05;B;"A')["state"] == "OPEN"
    # an invoice list is no list of trips
    assert parse(i, "Date,Description,Amount\n2026-02-03,Paper,12.50\n") is None


@pytest.mark.req("VEH-006")
@pytest.mark.req("VEH-008")
def test_the_step_and_the_rate_follow_the_calendar_year(cw):
    """Two reports split at December 31, a year of July to June; the kilometres before the first report are stated once."""
    i = cw["inst"]
    co = Books(i, "STEP")
    w = {"inst": i, "bk": co}
    web(w, "vehicle_set", effective_from="2025-01-01", owner="OWNER", payer="OWNER", ontario_90=True, opening_km={"2025": "4500"}, reason="Synthetic car")
    put_report(w, triplog([("07/15/2025", "A", "B", "Business", "x", "1000"), ("12/16/2025", "A", "B", "Business", "x", "100")], "07/01/2025", "12/31/2025"), "a.csv")
    put_report(w, triplog([("01/15/2026", "A", "B", "Business", "x", "1000")], "01/01/2026", "06/30/2026"), "b.csv")
    m = {x[0]["month"]: x[0] for x in i.sql("SELECT tfai_vehicle_months(%s, '2025-07-01', '2026-06-30')", [co.cid])}
    assert len(m) == 12 and {x["state"] for x in m.values()} == {"READY"}
    # 500 km at 72 cents and 500 at 66; then 66; in January the count starts again at 73
    assert [m[k]["amount"] for k in ("2025-07", "2025-08", "2025-12", "2026-01", "2026-06")] == [69000, 0, 6600, 73000, 0]
    assert m["2025-07"]["before"] == "4500" and m["2026-01"]["before"] == "0"
    # without the stated kilometres the first year waits, the second does not
    web(w, "vehicle_set", effective_from="2025-02-01", owner="OWNER", payer="OWNER", ontario_90=True, reason="Used from February on")
    i.sql("DELETE FROM tfai_cost_setting WHERE company_id = %s AND effective_from = '2025-01-01'", [co.cid])
    m = {x[0]["month"]: x[0] for x in i.sql("SELECT tfai_vehicle_months(%s, '2025-07-01', '2026-06-30')", [co.cid])}
    assert (m["2025-12"]["state"], m["2026-01"]["state"]) == ("HELD", "READY")
    # a year without a rate waits for the official figure
    assert refused(w, "vehicle_rate_set", year=2028, first_cents="78", after_cents="72", source_url="https://example.com/rates", read_on="2026-07-01", reason="A copy")[1] == "source_url"
    assert refused(w, "vehicle_rate_set", year=2026, first_cents="78", after_cents="72", source_url="https://www.canada.ca/x", read_on="2026-07-01", reason="Again")[1] == "year"
    r = web(w, "vehicle_rate_set", year=2028, first_cents="78", after_cents="72", source_url="https://www.canada.ca/en/department-finance/synthetic.html", read_on="2026-07-01", reason="Announced limits")
    assert (r["first"], r["after"]) == ("78", "72")


# ---------------------------------------------------------------- 2. the settings and the bills
@pytest.mark.req("OFC-013")
@pytest.mark.req("OFC-004")
def test_the_share_comes_from_the_areas_of_the_day(cw):
    w = cw
    # before anything is said about the home: one question for all its bills, and nothing is owner-paid yet
    r = run(w, "EXPENSE")
    assert ("OFFICE_NOT_SET", "", "") in problems(r) and not [p for p in r["problems"] if p["code"] == "OFFICE_SHARE_MISSING"]
    mixed = [dict(HOME["areas"][0], unit="SQM"), *HOME["areas"][1:]]
    assert refused(w, "office_set", **{**HOME, "areas": mixed}) == ("E-OFFICE-UNIT", "areas")
    assert refused(w, "office_set", **{**HOME, "areas": [dict(HOME["areas"][0], use="OTHER")]}) == ("E-INPUT", "areas")
    assert refused(w, "office_set", **{**HOME, "accounts": {"RENT": "9999"}}) == ("E-ACCOUNT-UNMAPPED", "accounts")
    r = web(w, "office_set", **HOME)
    assert (r["share"], r["area_share"], r["rent"]["amount_minor"], r["rent"]["payer"]) == ("27.5", "27.5", 200000, "OWNER")  # (150 + 125) of 1,000
    assert web(w, "office_set", **HOME_APRIL)["share"] == "20"
    share = lambda use, a, b: w["inst"].sql("SELECT tfai_office_share(%s, %s, %s, %s)::float", [w["bk"].cid, use, a, b])[0][0]
    assert share("ELECTRICITY", "2026-03-12", "2026-04-10") == 25.0  # 20 days at 27.5 and 10 days at 20
    assert share("INTERNET", "2026-03-12", "2026-04-10") == 50.0 and share("GAS", "2025-12-31", "2026-01-31") is None
    # an AI host proposes, the user decides
    out = w["inst"].call(w["bk"].owner, "vehicle_set", company_id=w["bk"].cid, **CAR)
    assert out["ok"] and out["outcome"] == "AWAITING_USER_CONFIRMATION" and w["inst"].sql("SELECT count(*) FROM tfai_cost_setting WHERE kind = 'VEHICLE' AND company_id = %s", [w["bk"].cid]) == [(0,)]


@pytest.mark.req("OFC-002")
@pytest.mark.req("OFC-008")
@pytest.mark.req("OFC-014")
@pytest.mark.req("VEH-009")
@pytest.mark.req("VEH-010")
@pytest.mark.req("VEH-012")
@pytest.mark.req("VEH-018")
def test_every_bill_is_known_by_its_use_and_nothing_is_counted_twice(cw):
    w = cw
    use = lambda text: w["inst"].sql("SELECT tfai_cost_use(%s)", [text])[0][0]
    assert [use(x) for x in ("Rent for June", "Truck rental, two days", "Equipment rent", "Enbridge Gas", "Esso gasoline", "Example Power 640 kWh", "Auto insurance", "Tenant insurance")] == [
        "RENT", None, None, "GAS", "VEHICLE_COST", "ELECTRICITY", "VEHICLE_COST", "HOME_INSURANCE"]
    web(w, "vehicle_set", **CAR)
    w["report"] = put_report(w, triplog(TRIPS))
    r = run(w, "EXPENSE")
    d = uses(w)
    seen = {k: (x["value"], x["share"], x["itc"], x["ledger"], x["payment"]) for k, x in d.items()}
    assert seen[("ELECTRICITY", "HY-4")] == (11300, 25, 325, "MISSING", "OWNER_PAID")
    assert seen[("INTERNET", "NI-2")] == (9040, 50, 520, "MISSING", "OWNER_PAID")
    assert seen[("TOLL", "T-900")] == (4860, 100, 0, "MISSING", "OWNER_PAID")
    assert seen[("PARKING", "P-1")] == (800, 100, 0, "MISSING", "OWNER_PAID")
    assert seen[("WATER", "WA-1")][3:] == ("NOT_NEEDED", "NOT_NEEDED") and seen[("VEHICLE_COST", "F-1")][3:] == ("NOT_NEEDED", "NOT_NEEDED")
    assert seen[(None, "R-1001")] == (11300, 100, 1300, "MATCHED", "PAID")
    # the agreed rent of each month up to today, the allowance of each month up to the first open one
    rent = {n: v for (u, n), v in seen.items() if u == "RENT"}
    assert sorted(rent) == [f"2026-0{m}" for m in range(1, 8)] and rent["2026-03"] == (200000, 27.5, 0, "MISSING", "OWNER_PAID") and rent["2026-04"][1] == 20
    allow = {n: v[:3] for (u, n), v in seen.items() if u == "ALLOWANCE"}
    assert allow == {"2026-01": (87600, 100, 10078), "2026-02": (109500, 100, 12597), "2026-03": (102200, 100, 11758),
                     "2026-04": (105900, 100, 12183)}  # April passes 5,000 km: 900 at 73 cents, 600 at 67; June has an open trip
    found = [x for x in problems(r) if x[0] not in ("LEDGER_MISSING",)]
    assert found == [("INCLUDED_IN_RENT", "Town of Example", "WA-1"), ("IN_ALLOWANCE", "Petro-Canada", "F-1"), ("NO_TRIP", "Green P Parking", "P-2"),
                     ("PARKING_TAX_UNKNOWN", "", ""), ("TRIPS_UNRESOLVED", "", "")], found
    w["trip"] = next(p for p in r["problems"] if p["code"] == "TRIPS_UNRESOLVED")
    assert w["trip"]["detail"].startswith("1 trips, 300 km, 2026-06-16")


@pytest.mark.req("VEH-005")
@pytest.mark.req("VEH-007")
def test_the_user_says_what_the_open_trips_were(cw):
    w = cw
    ask = lambda **a: dict(fiscal_year=Y, side="EXPENSE", answers=[a])
    assert refused(w, "invoice_answer", **ask(subject="TRIPS:nothing", question="TRIP", answer="BUSINESS", reason="Acme fair"))[0] == "E-INVOICE-SUBJECT"
    assert refused(w, "invoice_answer", **ask(subject=w["trip"]["subject"], question="TRIP", answer="MAYBE", reason="Acme fair"))[0] == "E-INPUT"
    web(w, "invoice_answer", **ask(subject=w["trip"]["subject"], question="TRIP", answer="BUSINESS", reason="Acme fair in Barrie"))
    d = uses(w)
    assert (d[("ALLOWANCE", "2026-06")]["value"], d[("ALLOWANCE", "2026-06")]["itc"]) == (20100, 2312)
    assert ("ALLOWANCE", "2026-05") not in d  # no business kilometre, no allowance
    # a document that is another thing than its words say
    hydro = d[("ELECTRICITY", "HY-4")]["id"]
    web(w, "invoice_answer", **ask(subject=f"DOC:{hydro}", question="USE", answer="NONE", reason="A bill of the shop"))
    assert uses(w)[(None, "HY-4")]["share"] == 100
    web(w, "invoice_answer", **ask(subject=f"DOC:{hydro}", question="USE", answer="ELECTRICITY", reason="It is the home after all"))
    # whose cost it is settles the fuel; the second parking stays, with the reason
    d = uses(w)
    web(w, "invoice_answer", **ask(subject=f"DOC:{d[('VEHICLE_COST', 'F-1')]['id']}", question="COST", answer="PERSONAL", reason="Fuel is in the allowance"))
    r = web(w, "invoice_answer", **ask(subject=f"DOC:{d[('PARKING', 'P-2')]['id']}", question="FINDING", target="NO_TRIP", answer="ACCEPT", reason="Came by train, a client paid later"))
    assert r["counts"]["by_code"].get("NO_TRIP") is None and r["counts"]["by_code"].get("IN_ALLOWANCE") is None


# ---------------------------------------------------------------- 3. the ledger
@pytest.mark.req("OFC-009")
@pytest.mark.req("OFC-015")
@pytest.mark.req("VEH-014")
@pytest.mark.req("VEH-016")
def test_one_entry_for_each_month_and_the_next_export_closes_it(cw):
    w = cw
    r = web(w, "cost_entry", fiscal_year=Y, months=["2026-03"])
    assert len(r["entries"]) == 1 and r["held"] == 0 and r["entries"][0]["documents"] == 4
    e = r["entries"][0]
    assert e["instructions"]["entry_date"] == "2026-03-31"
    lines = {x["account"]: (x["side"], x["amount"]) for x in e["instructions"]["lines"]}
    # rent 550.00; allowance 1,022.00 less its tax 117.58; toll 48.60 and parking 8.00; the owner is owed the whole
    assert lines == {"5600": ("DEBIT", "550.00"), "5700": ("DEBIT", "904.42"), "5710": ("DEBIT", "56.60"), "2210": ("DEBIT", "117.58"), "2400": ("CREDIT", "1628.60")}
    assert {x["ledger"] for (u, n), x in uses(w).items() if u and x["issue"][:7] == "2026-03" and x["ledger"] != "NOT_NEEDED"} == {"INSTRUCTED"}
    # nothing twice: the same month has nothing left
    assert refused(w, "cost_entry", fiscal_year=Y, months=["2026-03"])[0] == "E-COST-NOTHING"
    # the user enters it; the next export carries the reference
    entry = ("2026-03-31", f"Owner-paid costs {e['token']}", {"5600": "550.00", "5700": "904.42", "5710": "56.60", "2210": "117.58", "2400": "-1628.60"})
    gl(w, [SUPPLIES, entry])
    r = run(w, "EXPENSE")
    got = {k: (x["ledger"], x["how"]) for k, x in uses(w).items() if k[0] and x["issue"][:7] == "2026-03" and x["ledger"] != "NOT_NEEDED"}
    assert set(got.values()) == {("MATCHED", "REFERENCE")} and len(got) == 4, got
    assert "LEDGER_ONLY" not in r["counts"]["by_code"] and sum(r["tie"]["classes"].values()) == r["tie"]["ledger"] == 10000 + 55000 + 90442 + 5660
    # another amount in the ledger is a difference, for all of them
    gl(w, [SUPPLIES, (entry[0], entry[1], {**entry[2], "5600": "500.00", "2400": "-1578.60"})])
    run(w, "EXPENSE")
    assert {x["ledger"] for (u, n), x in uses(w).items() if u and x["issue"][:7] == "2026-03" and x["ledger"] != "NOT_NEEDED"} == {"DIFFERENCE"}
    gl(w, [SUPPLIES, entry])
    run(w, "EXPENSE")


@pytest.mark.req("OFC-003")
@pytest.mark.req("OFC-010")
@pytest.mark.req("VEH-013")
def test_a_rent_invoice_or_a_bank_line_takes_the_place_of_the_assumption(cw):
    w = cw
    buy(w, "Birchgrove Properties", "2000.00", "2026-06-01", kind="BILL", number="RENT-6", gst=None, buyer="Sam Example", description="Rent for June 2026", service_from="2026-06-01", service_to="2026-06-30")
    run(w, "EXPENSE")
    d = uses(w)
    assert ("RENT", "2026-06") not in d and d[("RENT", "RENT-6")]["share"] == 20 and d[("RENT", "RENT-6")]["payment"] == "OWNER_PAID"
    # the company's own card paid the toll: no debt to the owner
    buy(w, "407 ETR", "30.00", "2026-04-20", kind="BILL", number="T-901", buyer="Sam Example", paid_by="COMPANY")
    run(w, "EXPENSE")
    assert uses(w)[("TOLL", "T-901")]["payment"] != "OWNER_PAID"


# ---------------------------------------------------------------- 4. what is shown
@pytest.mark.req("OFC-005")
@pytest.mark.req("OFC-007")
@pytest.mark.req("OFC-011")
@pytest.mark.req("OFC-012")
@pytest.mark.req("VEH-017")
def test_the_workpapers_show_each_document_its_basis_and_the_totals(cw):
    w = cw
    spec = lambda k: w["inst"].sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = %s ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, k])[0][0]
    rent, util, car = (spec(k) for k in ("OFFICE_RENT", "UTILITIES", "VEHICLE_COSTS"))
    sheet = lambda s, n: next(x for x in s["sheets"] if x["name"] == n)
    assert [r[0] for r in sheet(rent, "By month")["rows"]] == [f"2026-0{m}" for m in range(1, 8)]
    assert sheet(rent, "By month")["rows"][2] == ["2026-03", "Rent", 1, 200000, 0, 0, 55000, 145000]
    row = next(r for r in sheet(util, "Allocation")["rows"] if r[1] == "Electricity")
    assert row[:10] == ["2026-04", "Electricity", "Lakefront Hydro", "Area", "200", "1000", "SQFT", "25", 2825, 8475] and row[10] == "5610"
    assert next(r for r in sheet(util, "Allocation")["rows"] if r[1] == "Internet")[3] == "Share set for this kind of cost"
    for r in sheet(rent, "By month")["rows"] + sheet(util, "By month")["rows"]:
        assert r[6] + r[7] == r[3], r  # business and private part are the whole amount
    assert "For the CPA" in rent["notes"][0] and any("taxable benefit" in n for n in car["notes"]) and "deductible" not in str([rent, util, car])
    basis = sheet(util, "Allocation basis")["rows"]
    assert ["2026-01-01", "Den", "250", "SQFT", "SHARED", "50"] in basis and ["2026-04-01", "Share by area", None, "", "", "20"] in basis
    km = {r[0]: r for r in sheet(car, "Kilometres")["rows"]}
    assert km["2026-04"][1:9] == [1, "1500", "0", "0", "4100", "73", "67", 105900] and km["2026-07"][9] == "NOT_ENDED"
    assert len(sheet(car, "Trips")["rows"]) == 9 and sheet(car, "Mileage reports")["rows"][0][3] == 9
    r = web(w, "cost_list", fiscal_year=Y, trips=True)
    assert len(r["office"]) == 2 and r["vehicle"][0]["owner"] == "OWNER" and r["rates"][0]["source"].startswith("https://www.canada.ca/") and len(r["trips"]) == 9
    papers = dict(w["inst"].sql("SELECT id::text, jsonb_build_object('file_id', copy_file_id, 'name', original_filename) FROM tfai_source_record WHERE company_id = %s", [w["bk"].cid]))
    assert r["originals"] and all(papers[k] == v and v["file_id"] for k, v in r["originals"].items())  # R-043: the bills and the mileage reports open from the page
    assert {x["month"] for x in r["waiting"]} >= {"2026-01", "2026-02", "2026-04"} and all(x["month"] != "2026-03" for x in r["waiting"])


@pytest.mark.req("VEH-002")
def test_a_report_that_stays_open_is_one_question_and_a_later_one_wins(cw):
    w = cw
    text = triplog([("07/02/2026", "Home", "Barrie", "Business", "Acme", "100")], "07/01/2026", "07/15/2026", unit="").replace("Mileage ()", "Mileage")
    src = put_report(w, text, "july.csv")
    r = run(w, "EXPENSE")
    p = next(x for x in r["problems"] if x["code"] == "MILEAGE_NOT_READ")
    assert (p["party"], p["detail"], p["source_id"]) == ("july.csv", "UNIT_UNKNOWN", src)
    # a report on paper: the rows the user confirmed; the days it covers replace the older report
    r = web(w, "mileage_record", source_id=src, from_date="2026-06-01", to_date="2026-07-15", unit="KM", reason="Read from the printed report",
            rows=[{"date": "2026-06-16", "distance": "310", "from": "Home", "to": "Barrie", "activity": "Business", "purpose": "Acme fair"}])
    assert (r["state"], r["trips"]) == ("READY", 1)
    run(w, "EXPENSE")
    assert uses(w)[("ALLOWANCE", "2026-06")]["value"] == 20770
    bad = [{"date": "2026-08-16", "distance": "310"}]
    assert refused(w, "mileage_record", source_id=src, from_date="2026-06-01", to_date="2026-07-15", unit="KM", reason="Again", rows=bad) == ("E-INPUT", "rows")


# ---------------------------------------------------------------- 5. isolation and the way back
def test_only_the_functions_reach_the_tables(cw):
    i = cw["inst"]
    with psycopg.connect(i.app_dsn()) as c:
        for t in ("tfai_cost_setting", "tfai_mileage_report"):
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                c.execute(f"SELECT * FROM {t}")
            c.rollback()
    other = Books(i, "OTH")
    r = i.web_call(other.owner, "cost_list", company_id=cw["bk"].cid, fiscal_year=Y)
    assert r.get("ok") is False


# ---------------------------------------------------------------- 6. who pays, and the way over the AI host
@pytest.mark.req("OFC-006")
@pytest.mark.req("OFC-009")
@pytest.mark.req("VEH-011")
@pytest.mark.req("VEH-015")
def test_costs_the_company_pays_itself_are_not_owed_to_the_owner(cw):
    """A decision over the AI host takes effect with the confirmation; rent the company pays is no debt to the owner."""
    i = cw["inst"]
    co = Books(i, "OWNPAY")
    w = {"inst": i, "bk": co}
    lease = {**{k: v for k, v in HOME.items() if k not in ("accounts", "kinds")}, "payer": "COMPANY", "rent": {"amount": "1000.00", "day": 1, "landlord": "Birchgrove Properties"}}
    ask = i.call(co.owner, "office_set", company_id=co.cid, **lease)
    assert ask["outcome"] == "AWAITING_USER_CONFIRMATION" and web(w, "cost_list", fiscal_year=Y)["office"] == []
    i.dok(co.owner, "office_set", company_id=co.cid, **lease)
    i.dok(co.owner, "vehicle_set", company_id=co.cid, **{**{k: v for k, v in CAR.items() if k != "accounts"}, "payer": "COMPANY"})
    put_report(w, triplog(TRIPS[:3], "01/01/2026", "01/31/2026"), "january.csv")
    r = run(w, "EXPENSE")
    d = uses(w)
    # the company pays the rent; the allowance for the owner's own car is always owed to the owner
    assert {(k[0], x["payment"]) for k, x in d.items()} == {("RENT", "NOT_CHECKED"), ("ALLOWANCE", "OWNER_PAID")} and d[("ALLOWANCE", "2026-01")]["value"] == 87600
    assert problems(r) == []  # the days after the report are asked for when that part of the year has ended
    # 13/113 of the allowance is tax when at least 90 percent of the driving is in Ontario, else 5/105
    assert d[("ALLOWANCE", "2026-01")]["itc"] == round(87600 * 13 / 113)
    i.dok(co.owner, "vehicle_set", company_id=co.cid, **{**{k: v for k, v in CAR.items() if k != "accounts"}, "payer": "COMPANY", "ontario_90": False})
    run(w, "EXPENSE")
    assert uses(w)[("ALLOWANCE", "2026-01")]["itc"] == round(87600 * 5 / 105)
    at(i, datetime(2027, 1, 10, 15, 0, tzinfo=timezone.utc))
    missing = [p for p in run(w, "EXPENSE")["problems"] if p["code"] == "MILEAGE_MISSING"]
    assert [(p["date"], p["detail"].split(", ")[0]) for p in missing] == [("2026-02-01", "2026-02")]
    at(i, datetime(2026, 7, 20, 15, 0, tzinfo=timezone.utc))


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    """The agent's world: a company with an Inbox."""
    w = make(tmp_path_factory.mktemp("wp17-mileage"), "wp17a")
    clock(w, T0)
    co = w["cos"]["A"] = company(w["inst"], "A")
    co["home"] = fid("homeA")
    home(w, co)
    year(w, co, 2025)  # June 2025 to May 2026
    clock(w, datetime(2026, 7, 10, 15, 0, tzinfo=timezone.utc))
    yield w


@pytest.mark.req("VEH-001")
@pytest.mark.req("VEH-003")
def test_the_report_comes_through_the_inbox_as_a_file_or_in_a_zip(aw):
    """Folder 28 takes the report of the tracking app as it is downloaded: a CSV, or a ZIP with a CSV in it."""
    w, co, i = aw, aw["cos"]["A"], aw["inst"]
    here = "2026/28-Invoice-Expenses"
    kept = lambda: i.sql("SELECT source_id::text, basis, state, from_date::text, to_date::text, jsonb_array_length(trips) FROM tfai_mileage_report WHERE company_id = %s ORDER BY id", [co["cid"]])
    a = read(w, co, triplog(TRIPS[:3], "01/01/2026", "01/31/2026").encode(), "january.csv", here)
    assert kept() == [(a, "FILE", "READY", "2026-01-01", "2026-01-31", 3)]
    read(w, co, b"Date,Description,Amount\n2026-02-03,Paper,12.50\n", "list.csv", here)          # another CSV of the folder
    read(w, co, triplog(TRIPS[3:4], "02/01/2026", "02/28/2026").encode(), "february.csv", "2026/24-Other")  # the list in another folder
    assert len(kept()) == 1
    book, _ = drop(w, co, b"PK\x03\x04 synthetic archive", "triplog.zip", here, media="application/zip")
    data = triplog(TRIPS[4:6], "03/01/2026", "03/31/2026").encode()
    obs = file_obs(fid("member"), data, under(co["roots"]["PROCESSED"]), CSV)
    d = ok(ag(w, "agent_derived_register", {"company_id": co["cid"], "receipt_id": str(uuid.uuid4()), "parent_source_id": book, "method": "ZIP_MEMBER", "method_version": "k4-1", "path": "triplog.csv",
              "verifier_version": "k4-intake-1", "release_digest": "0" * 64, "m1_at": (w["now"] - timedelta(minutes=1)).isoformat(), "m2_at": (w["now"] - timedelta(seconds=30)).isoformat(),
              "root_versions": versions(w, co), "file": obs}, company=co["cid"], when=w["now"]))
    ok(ag(w, "agent_container_close", {"company_id": co["cid"], "source_id": book, "outcome": "EXPANDED", "members": 1}, company=co["cid"], when=w["now"]))
    ok(ag(w, "agent_parse_source", {"company_id": co["cid"], "source_id": d["source_id"], "copy_file_id": obs["file_id"], "copy_revision": obs["m1"]["head_revision"],
                                    "bytes_base64": base64.b64encode(data).decode()}, company=co["cid"], when=w["now"]))
    assert kept()[1:] == [(d["source_id"], "FILE", "READY", "2026-03-01", "2026-03-31", 2)]
    # it is a mileage report, not an invoice somebody has still to read
    r = i.web_call(co["owner"], "invoice_reconcile", company_id=co["cid"], fiscal_year=2025, side="EXPENSE")
    assert r["ok"], r
    out = r["sides"][0]
    assert not [p for p in out["problems"] if p.get("source_id") in (a, d["source_id"], book)], out["problems"]


# ---------------------------------------------------------------- 7. the way back
def test_the_migration_goes_back_and_forward_and_refuses_while_history_exists(cw):
    i = cw["inst"]
    here = _functions(i), i.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")
    i.forget_marks()
    res = i.manage("migrate", "--database", "operator", "banking", "0038_invoices", check=False)
    assert res.returncode != 0 and "E-COST-HISTORY" in res.stdout + res.stderr and _head(i) == 53
    with psycopg.connect(i.super_url(), autocommit=True) as c:  # test only: past the immutability triggers
        c.execute("SET session_replication_role = replica")
        for t in ("tfai_user_decision", "tfai_invoice_answer", "tfai_cost_setting", "tfai_mileage_report"):
            c.execute(f"DELETE FROM {t}")
    i.manage("migrate", "--database", "operator", "banking", "0038_invoices")
    assert _head(i) == 52 and i.sql("SELECT count(*) FROM pg_class WHERE relname IN ('tfai_cost_setting', 'tfai_mileage_report')") == [(0,)]
    assert i.sql("SELECT count(*) FROM tfai_tool WHERE name IN ('office_set', 'vehicle_set', 'vehicle_rate_set', 'mileage_record', 'cost_entry', 'cost_list')") == [(0,)]
    assert i.sql("SELECT proname FROM pg_proc WHERE proname ~ '^tfai_(cost|office|vehicle|mileage|trip)_'") == []
    assert run(cw, "EXPENSE")["counts"]["documents"] > 0  # the checks of WP-13 still run
    i.manage("migrate", "--database", "operator", "--noinput")
    assert _head(i) == 69 and (_functions(i), i.sql("SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t")) == here
