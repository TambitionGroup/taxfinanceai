"""WP-16, K3: the working papers for the CPA, the figures of the T2 draft, the comparison with the filed return, slips, instalments,
the CPA package and the archive of a closed year (FU-73 to FU-79; TFAI-DEC-R1B-002; schema head 57).
One synthetic company, seen on 2027-03-10: a first tax year of 200 days (2023), the years 2024 to 2027, and two years outside the
list of rates. Every expected figure is worked out here by hand. Synthetic data only."""
import hashlib
import json
from datetime import datetime, timezone
from decimal import Decimal as D

import psycopg
import pytest

from .test_wp01_settings import account
from .test_wp02_intake import ag, at, ok
from .test_wp05_chain import csv_import
from .test_wp05_match import world
from operations import bk_agent_client as sig

from .b19_world import Books
from .h2 import fid
from .step5_world import no_papers
from .test_wp06_cpa import activate_template, pdf_reading, record, workpaper
from .test_wp09a_backup import binding_of, register_agent
from .test_wp12_desk import _functions, _head, nxt_output, place
from .test_wp13_invoices import buy, export, run, web
from .test_wp15_registers import bad, made, paper, put

UTC = timezone.utc
TODAY = datetime(2027, 3, 10, 15, tzinfo=UTC)
Y = 2026
# code, name, type, GIFI, balance of 2026-12-31 (debit positive); chequing takes the difference
CHART = [("1010", "Chequing", "Cash and Bank", "1001", None), ("1200", "Accounts receivable", "Asset", "1060", "50000.00"), ("1400", "Shares held", "Asset", "2300", "20000.00"),
         ("1740", "Equipment", "Asset", "1774", "30000.00"), ("1741", "Accumulated amortization", "Asset", "1775", "-12000.00"), ("2000", "Accounts payable", "Liability", "2620", "-15000.00"),
         ("2400", "Due to shareholder Pat", "Liability", "2780", "-6000.00"), ("2410", "Due to Holding Example", "Liability", "2780", None), ("2680", "Income tax payable", "Liability", "2680", "-100000.00"), ("3500", "Common shares", "Equity", "3500", "-100.00"),
         ("3600", "Retained earnings", "Equity", "3600", "-40000.00"), ("3700", "Dividends declared", "Equity", "3700", "4500.00"), ("4000", "Consulting revenue", "Income", "8000", "-900000.00"),
         ("4200", "Interest income", "Income", "8094", "-10000.00"), ("4210", "Dividend income", "Income", "8096", "-4000.00"), ("4300", "Gain on disposal", "Income", "8210", "-2300.00"),
         ("5200", "Office supplies", "Operating Expense", "8810", "100000.00"), ("5400", "Meals", "Operating Expense", "8523", "2000.00"), ("5500", "Donations", "Operating Expense", "8522", "1500.00"),
         ("5600", "Amortization", "Operating Expense", "8670", "5000.00"), ("5900", "Sundry", "Operating Expense", "", "500.00"), ("9990", "Income tax", "Operating Expense", "9990", "100000.00")]
BOOK = [("aje_1.date", "2026-12-31"), ("aje_1.description", "Accrued interest"), ("aje_1.line.1.account_code", "1200"), ("aje_1.line.1.debit", "1000.00"),
        ("aje_1.line.2.account_code", "4200"), ("aje_1.line.2.credit", "1000.00"), ("aje_2.date", "2026-12-31"), ("aje_2.description", "Club dues"), ("aje_2.amount", "250.00")]

LEDGER = [("2026-03-09", "Aspen Design A-1", "", "1200.00"), ("2026-03-10", "Cedar Print C-1", "", "900.00"), ("2026-03-11", "Dogwood Labs D-1", "", "700.00"), ("2026-05-02", "Invoice 1", "9000.00", "")]


def m(v):
    return int(D(v) * 100)


def chart(w):
    export(w, "Chart of Accounts\nExported 2026-12-31\nAccount Number,Account Name,Type,Status,GIFI\n" + "".join(f"{c},{n},{t},Active,{g}\n" for c, n, t, g, _ in CHART), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"})


def tb(w, as_of, scale=D(1), extra=None):
    """The trial balance of a day; extra: {account: amount added}. Chequing takes the difference."""
    v = {c: D(b) * scale for c, _, _, _, b in CHART if b}
    for c, a in (extra or {}).items():
        v[c] += D(a)
    v["1010"] = -sum(v.values())
    names = {c: n for c, n, *_ in CHART}
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{x if x > 0 else ''},{-x if x < 0 else ''}\n" for c, x in sorted(v.items())) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), f"trial balance {as_of}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=as_of, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert r["ok"], r


def period(w, start, end, kind="REGULAR", status="OPEN"):
    """A fiscal year that Settings of this fixture do not hold."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) VALUES (%s, %s, %s, %s, %s, %s, 'REGULAR', 1, %s)",
                  [w["bk"].cid, f"FY{end}", start, end, kind, status, start[:4]])


def status(w, end, to):
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_fiscal_period SET status = %s, withdrawn_at = CASE WHEN %s = 'WITHDRAWN' THEN now() END WHERE company_id = %s AND end_date = %s", [to, to, w["bk"].cid, end])


def calc(w, year=Y, **p):
    return web(w, "tax_worksheets", fiscal_year=year, **p)


def line(r, code, part="tax", form=None):
    x = [s for s in r[part] if s["code"] == code and (form is None or s["form"] == form)]
    assert len(x) == 1, (code, x)
    return D(x[0]["amount"]) / 100


def asks(r, *names):
    return sorted((q["code"], q.get("name")) for q in r["questions"] if not names or q["code"] in names)


def spec(w, report, year=Y):
    r = web(w, "output_request", report=report, fiscal_year=year)
    assert r.get("state") != "NOT_APPLICABLE", (report, r)
    return w["inst"].sql("SELECT spec FROM tfai_output WHERE id = %s", [r["output_id"]])[0][0]


def sheets(w, report, year=Y):
    x = {s["name"]: s for s in spec(w, report, year)["sheets"]}
    assert all(len(r) == len(s["columns"]) for s in x.values() for r in s["rows"]), report
    return {n: s["rows"] for n, s in x.items()}


def cca(r):
    return {x["key"].split("/")[0]: x for x in r["cca"]["lines"]}


def full(tmp_path_factory, label):
    w = made(tmp_path_factory, label, **{"F-016": "2023-06-15"})
    inst, bk = w["inst"], w["bk"]
    at(inst, TODAY)
    chart(w)
    export(w, "Synthetic\nAccount Transactions (General Ledger)\nDate Range: 2026-01-01 to 2026-12-31\n\nAccount Number,Date,Description,Debit,Credit\n" + "".join(f"1010,{d},{t},{x},{y}\n" for d, t, x, y in LEDGER) + "".join(f"{'4000' if x else '5200'},{d},{t},{y},{x}\n" for d, t, x, y in LEDGER),
           "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})
    tb(w, "2026-12-31")
    _, st = csv_import(bk, bk.acct, "2026-01-01", "2026-12-31", [("2026-03-09", "ASPEN DESIGN", "-1200.00"), ("2026-03-10", "CEDAR PRINT", "-900.00"), ("2026-03-11", "DOGWOOD LABS", "-700.00"), ("2026-05-02", "INVOICE 1", "9000.00")], "0.00", "6200.00")
    assert st["balance_state"] == "BALANCED", st
    # what the CPA gave: one entry for the books, one for the tax only
    activate_template(bk)
    w["wp"] = workpaper(bk, "Synthetic 2026 tax")
    w["src"], w["rec"] = pdf_reading(bk, BOOK, kind="OTHER", label="cpa-report")
    assert record(w, locator="aje_1", kind="BOOK")["ok"]
    assert record(w, locator="aje_2", kind="TAX_ONLY", workpaper_id=w["wp"])["ok"]
    # the years come last: a confirmation of Settings withdraws a year it does not hold
    for p in (("2021-01-01", "2021-12-31"), ("2023-06-15", "2023-12-31"), ("2024-01-01", "2024-12-31"), ("2027-01-01", "2027-12-31"), ("2028-01-01", "2028-12-31")):
        period(w, *p)
    # assets
    a = lambda name, cls, day, cost, how="PURCHASE", used=True, **kw: put(w, "ASSET", name=name, category="OTHER", how=how, acquired=day, cost=cost, **({"tax_class": cls} if cls else {}), **({"in_service": day} if used else {}), **kw)
    w["desk"] = a("Desk", "8", "2023-07-01", "1000.00", disposed="2026-04-01", disposal="SOLD", proceeds="400.00")
    a("Chair", "8", "2024-03-01", "500.00")
    a("Shelf", "8", "2025-02-01", "600.00")
    w["laptop"] = a("Laptop", "50", "2024-05-10", "2000.00", disposed="2026-06-01", disposal="SOLD", proceeds="300.00")
    a("Monitor", "50", "2026-02-10", "3000.00")
    a("Drill", "12", "2024-06-01", "400.00", disposed="2026-08-01", disposal="SOLD", proceeds="50.00")
    a("Shed", "6", "2025-05-01", "1000.00", disposed="2026-09-01", disposal="SOLD", proceeds="100.00")
    a("Van", "10", "2022-03-01", "20000.00")
    a("Printer", "50", "2026-11-01", "700.00", used=False)
    a("Lamp", None, "2026-11-02", "80.00")
    a("Robot", "99", "2026-11-03", "90.00")
    w["class 10"] = put(w, "CCA_CLASS", **{"class": "10", "year_end": "2026-12-31", "opening": "8000.00", "claim": "1000.00", "basis": "CPA"})
    put(w, "INVESTMENT", source=paper(w, "broker.pdf"), type="SHARES", institution="Summit Securities", name="Example Corp", currency="CAD", bought="2025-05-05", quantity="10", cost="10000.00", sold="2026-10-10", proceeds="12000.00")
    put(w, "SLIP", source=paper(w, "T5.pdf"), type="T5", issuer="Summit Securities", tax_year="2026", currency="CAD", boxes={"24": "4000.00"})
    # shareholders and dividends
    put(w, "SHAREHOLDER", name="Pat Example", relation="SHAREHOLDER", account="2400", percent="100", shares="100 Common", opening="0.00", opening_day="2025-12-31")
    put(w, "SHAREHOLDER", name="Holding Example Inc", relation="RELATED_COMPANY", account="2410", percent="0", opening="0.00", opening_day="2025-12-31")
    res = paper(w, "resolution.pdf")
    d = lambda who, amount, what, src=res: put(w, "DIVIDEND", source=src, declared="2026-06-01", paid="2026-06-15", recipient=who, amount=amount, shares="100 Common", **({"designation": what} if what else {}))
    d("Pat Example", "3000.00", "ELIGIBLE")
    d("Pat Example", "1000.00", "NOT_ELIGIBLE")
    d("Holding Example Inc", "500.00", "NOT_ELIGIBLE")
    d("Sam Example", "400.00", "NOT_ELIGIBLE", None)
    # suppliers
    buy(w, "Aspen Design", "1200.00", "2026-03-09", number="A-1", gst=None, kind="BILL")
    buy(w, "Cedar Print", "900.00", "2026-03-10", number="C-1", gst=None, kind="BILL")
    buy(w, "Dogwood Labs", "700.00", "2026-03-11", number="D-1", gst=None, kind="BILL")
    run(w, "EXPENSE")
    put(w, "PAYEE", name="Aspen Design", t4a="YES")
    put(w, "PAYEE", name="Cedar Print", t4a="NO")
    # the tax account and the balances at the start
    put(w, "CRA", account="INCOME_TAX", what="INSTALMENT", day="2026-06-30", period_end="2026-12-31", amount="10000.00")
    b = lambda type_, amount, status, **kw: put(w, "TAX_BALANCE", type=type_, day="2025-12-31", amount=amount, status=status, **kw)
    b("GRIP", "2500.00", "CONFIRMED_BY_CPA")
    b("NON_CAPITAL_LOSS", "8000.00", "FROM_FILED_RETURN", origin="2024")
    b("NERDTOH", "200.00", "CONFIRMED_BY_CPA")
    b("ERDTOH", "900.00", "NOT_CONFIRMED")
    return w


ANSWERS = {"year_end": "2026-12-31", "ccpc": "YES", "associated": "NO", "psb": "NO", "establishments": "ONTARIO", "aaii": "70000.00", "loss_applied": "5000.00", "donations_claimed": "1500.00"}


@pytest.fixture(scope="module")
def tw(tmp_path_factory, bootstrapped):
    return full(tmp_path_factory, "tax")


# ---------------------------------------------------------------- the answers and what is missing
@pytest.mark.req("TAX-017")
@pytest.mark.req("TAX-016")
def test_without_the_answers_no_tax_is_shown_and_each_missing_answer_is_named(tw):
    r = calc(tw)
    assert (r["state"], r["tax"]) == ("CPA_CONFIRMATION_REQUIRED", [])
    assert [q["code"] for q in r["missing"]] == ["NEED_CCPC", "NEED_ASSOCIATED", "NEED_PSB", "NEED_ESTABLISHMENTS", "NEED_AAII"]
    assert r["net_income"] == m("810175.04")  # the worksheets up to net income do not depend on the answers
    first = put(tw, "TAX_YEAR", **{k: v for k, v in ANSWERS.items() if k != "associated"})
    r = calc(tw)
    assert [q["code"] for q in r["missing"]] == ["NEED_ASSOCIATED"] and r["tax"] == []
    # a second answer is a new version of the first, with its reason; what it leaves out stays
    assert put(tw, "TAX_YEAR", item=first, reason="The CPA answered", **ANSWERS) == first == put(tw, "TAX_YEAR", year_end="2026-12-31", ccpc="YES")
    assert tw["inst"].sql("SELECT version_no, reason FROM tfai_register_entry WHERE item_id = %s ORDER BY 1", [first]) == [(1, "Entered by the user"), (2, "The CPA answered")]  # the same answer again adds nothing
    assert calc(tw)["state"] == "CALCULATED"


# ---------------------------------------------------------------- capital cost allowance
@pytest.mark.req("FA-007")
def test_the_first_year_rule_follows_the_class_and_the_two_days(tw):
    def rule(cls, rate, got, used, how="PURCHASE"):
        k, f = tw["inst"].sql("SELECT kind, round(factor, 6) FROM tfai_cca_rule(%s, %s, %s, %s, %s)", [cls, rate, got, used, how])[0]
        return k, D(f)
    assert rule("8", D("0.2"), "2023-07-01", "2023-07-01") == ("AIIP", D("0.5"))
    assert rule("8", D("0.2"), "2024-03-01", "2024-03-01") == ("AIIP", 0)
    assert rule("8", D("0.2"), "2025-02-01", "2025-02-01") == ("RIIP", D("0.5"))
    assert rule("50", D("0.55"), "2026-11-01", "2026-12-31") == ("RIIP", D("0.818182"))  # one over 55% less one: the whole cost in the first year
    assert rule("50", D("0.55"), "2026-11-01", "2027-01-01") == ("RIIP", D("0.5"))
    assert rule("8", D("0.2"), "2018-11-20", "2018-11-20")[0] == rule("8", D("0.2"), "2025-02-01", "2025-02-01", "RELATED_PARTY")[0] == "PLAIN"


@pytest.mark.req("FA-006")
@pytest.mark.req("FA-009")
@pytest.mark.req("TAX-018")
def test_schedule_8_by_hand_from_the_short_first_year_to_the_year_of_the_disposals(tw):
    y = {n: cca(calc(tw, n)) for n in (2023, 2024, 2025, 2026)}
    # 2023: 200 days. Desk 1,000.00 plus half: 1,500.00 x 20% x 200 / 365
    assert (y[2023]["8"]["claim"], y[2023]["8"]["close"], y[2023]["8"]["open_basis"]) == (m("164.38"), m("835.62"), "NO_OLDER_ASSET")
    # 2024: (835.62 + 500.00) x 20%; the laptop and the drill are deducted in full
    assert (y[2024]["8"]["open"], y[2024]["8"]["claim"], y[2024]["8"]["close"]) == (m("835.62"), m("267.12"), m("1068.50"))
    assert (y[2024]["50"]["claim"], y[2024]["50"]["close"], y[2024]["12"]["claim"]) == (m("2000.00"), 0, m("400.00"))
    # 2025: (1,068.50 + 600.00 + 300.00) x 20%; the shed (1,000.00 + 500.00) x 10%
    assert (y[2025]["8"]["claim"], y[2025]["8"]["close"], y[2025]["6"]["claim"], y[2025]["6"]["close"]) == (m("393.70"), m("1274.80"), m("150.00"), m("850.00"))
    # 2026: the desk sold for 400.00; the laptop for 300.00 beside a monitor of 3,000.00; drill: recapture; shed: terminal loss; the van: the CPA's amounts
    z = y[2026]
    assert (z["8"]["open"], z["8"]["out"], z["8"]["c10"], z["8"]["claim"], z["8"]["close"], z["8"]["open_basis"], z["8"]["claim_basis"]) == (m("1274.80"), m("400.00"), m("874.80"), m("174.96"), m("699.84"), "YEAR_BEFORE_PROPOSED", "PROPOSAL")
    assert [z["50"][c] for c in ("add", "riip", "out", "c10", "c11", "c13", "c14", "c16", "claim", "close")] == [m(v) for v in ("3000.00", "3000.00", "300.00", "2700.00", "300.00", "300.00", "2700.00", "2209.09", "2700.00", "0")]
    assert (z["12"]["recapture"], z["12"]["claim"], z["12"]["close"]) == (m("50.00"), 0, 0) and (z["6"]["terminal"], z["6"]["claim"], z["6"]["close"]) == (m("750.00"), 0, 0)
    assert (z["10"]["open"], z["10"]["max"], z["10"]["claim"], z["10"]["close"], z["10"]["claim_basis"]) == (m("8000.00"), m("2400.00"), m("1000.00"), m("7000.00"), "CPA")
    # the van is older than the first year and nobody stated its UCC before 2026: an open question, not zero
    assert y[2025]["10"]["state"] == "OPEN" and "claim" not in y[2025]["10"] and ("CCA_OPENING", "Class 10") in asks(calc(tw, 2025))
    # what cannot be counted is named
    assert asks(calc(tw), "ASSET_NO_USE_DAY", "ASSET_NO_CLASS", "CLASS_UNKNOWN") == [("ASSET_NO_CLASS", "Lamp"), ("ASSET_NO_USE_DAY", "Printer"), ("CLASS_UNKNOWN", "Robot, class 99")]
    s = sheets(tw, "CCA_SCHEDULE")
    assert {r[0]: (r[2], r[20], r[22]) for r in s["Schedule 8"]}["8"] == (m("1274.80"), m("174.96"), m("699.84"))
    assert [r[1] for r in s["Assets of the year"] if r[0] == "50"] == ["Laptop", "Monitor"] and any("200 days" in n for n in spec(tw, "CCA_SCHEDULE", 2023)["notes"])


@pytest.mark.req("FA-003")
def test_the_method_of_the_books_leaves_the_capital_cost_allowance_as_it_was(tw):
    before = cca(calc(tw, 2027))["8"]
    chair = tw["inst"].sql("SELECT item_id::text FROM tfai_register_now(%s, 'ASSET') WHERE content ->> 'name' = 'Chair'", [tw["bk"].cid])[0][0]
    put(tw, "ASSET", item=chair, reason="Book method", method="STRAIGHT_LINE", life_months="60")
    assert cca(calc(tw, 2027))["8"] == before and before["open"] == m("699.84")
    book = {r[0]: r for r in sheets(tw, "FIXED_ASSETS")["Assets"]} if "Assets" in sheets(tw, "FIXED_ASSETS") else sheets(tw, "FIXED_ASSETS")
    assert book  # the books have a figure of their own


# ---------------------------------------------------------------- the tax
@pytest.mark.req("TAX-001")
@pytest.mark.req("SHL-007")
@pytest.mark.req("TAX-019")
def test_the_tax_of_a_year_with_two_ontario_rates_by_hand(tw):
    r = calc(tw)
    assert [(x["code"], D(x["amount"]) / 100) for x in r["schedule_1"] if x["amount"]] == [(c, D(v)) for c, v in (
        ("A", "708300"), ("101", "100000"), ("104", "5000"), ("112", "1500"), ("121", "1000"), ("107", "50"), ("113", "1000"), ("401", "-2300"), ("403", "-3874.96"), ("404", "-750"), ("296", "250"), ("300", "810175.04"))]
    want = {"311": "-1500", "320": "-4000", "331": "-5000", "360": "799675.04", "400": "794175.04", "410": "500000", "426": "400000", "430": "76000",
            "550": "303876.52",  # 38% of 799,675.04
            "604": "1280",  # 10 2/3% of 12,000.00: interest 11,000.00 and the taxable gain 1,000.00
            "608": "-79967.50", "638": "-50397.76",  # 13% of 799,675.04 - 400,000.00 - 12,000.00
            "700": "98791.26", "712": "1533.33", "270": "91962.63",
            "402": "-44020.55",  # 500,000.00 x (11.5% - (181 x 3.2% + 184 x 2.2%) / 365)
            "760": "47942.08", "770": "148266.67",
            "784": "-1725",  # 38 1/3% of the 4,500.00 paid: the RDTOH at the end of the year holds the refundable tax of this year (ITA 129(1), 129(4))
            "840": "-10000", "B": "136541.67"}
    assert {c: line(r, c) for c in want} == {c: D(v) for c, v in want.items()}
    assert all(x["rule"] for x in r["tax"] + r["schedule_1"])
    assert {("BALANCE_NOT_CONFIRMED", "Eligible RDTOH"), ("EXCESS_DIVIDEND", None), ("DIVIDEND_OPEN", None)} <= set(asks(r))
    assert next(q["amount"] for q in r["questions"] if q["code"] == "EXCESS_DIVIDEND") == m("500.00")  # 3,000.00 paid, GRIP 2,500.00
    s = sheets(tw, "T2_DRAFT")
    assert {x[1]: x[3] for x in s["Tax"]}["770"] == m("148266.67") and ["Tax of the year", "CALCULATED"] in s["Tax status"]
    assert {x[1]: x[3] for x in s["Schedule 1"]}["300"] == m("810175.04") and [x[3] for x in s["Schedule 100"] if x[0] == "Check"] == [0]
    assert [x[4:6] for x in s["Balances carried"] if x[0] == "Eligible RDTOH"] == [["Not confirmed", "No, an estimate"]]
    assert {(x[0], x[1]): x[3] for x in s["Rates"]}[("ON_SMALL", "2026-07-01")] == "0.022" and all(x[4].startswith("https://") for x in s["Rates"])


@pytest.mark.req("TAX-001")
@pytest.mark.req("TAX-011")
def test_a_year_outside_the_list_and_an_establishment_outside_ontario_have_no_tax(tw):
    for y in (2021, 2028):
        end = f"{y}-12-31"
        if y == 2021:
            tb(tw, end)
        put(tw, "TAX_YEAR", **{**ANSWERS, "year_end": end})
        r = calc(tw, y)
        assert (r["state"], r["tax"]) == ("UNSUPPORTED" if y == 2021 else "NO_TRIAL_BALANCE", []) and [q["code"] for q in r["unsupported"]] == ["DAYS_OUTSIDE"], y
    s = sheets(tw, "T2_DRAFT", 2021)
    assert s["Tax"] == [] and s["Schedule 125"] and ["Tax of the year", "UNSUPPORTED"] in s["Tax status"] and any("does not cover every day" in x[0] for x in s["Tax status"])
    tb(tw, "2024-12-31")
    put(tw, "TAX_YEAR", **{**ANSWERS, "year_end": "2024-12-31", "establishments": "OTHER"})
    r = calc(tw, 2024)
    assert (r["state"], r["tax"], [q["code"] for q in r["unsupported"]]) == ("UNSUPPORTED", [], ["OTHER_PROVINCE"]) and r["net_income"]


@pytest.mark.req("TAX-018")
def test_the_business_limit_of_a_short_year_is_counted_by_days(tw):
    tb(tw, "2023-12-31")
    put(tw, "TAX_YEAR", year_end="2023-12-31", ccpc="YES", associated="NO", psb="NO", establishments="ONTARIO")
    r = calc(tw, 2023)  # the company was incorporated on the first day of this year: no passive income of a year before is asked
    assert r["state"] == "CALCULATED" and line(r, "410") == D("273972.60")  # 500,000.00 x 200 / 365
    assert "200 days" in next(x["rule"] for x in r["tax"] if x["code"] == "410")
    assert line(calc(tw), "410") == 500000
    # the first year the system knows is not the first tax year: the question stays and no instalment is waved through
    put(tw, "TAX_YEAR", year_end="2024-12-31", ccpc="YES", associated="NO", psb="NO", establishments="ONTARIO", aaii="")
    tb(tw, "2024-12-31")
    for end in ("2021-12-31", "2023-12-31"):
        status(tw, end, "WITHDRAWN")
    r = calc(tw, 2024)
    for end in ("2021-12-31", "2023-12-31"):
        status(tw, end, "OPEN")
    assert [q["code"] for q in r["missing"]] == ["NEED_AAII"] and r["instalments"]["this"]["required"] != "NO"


@pytest.fixture(scope="module")
def plain(tmp_path_factory, bootstrapped):
    """A company with nothing but the trial balance a test gives it."""
    w = made(tmp_path_factory, "cpaplain", **{"F-016": "2020-01-15"})
    at(w["inst"], TODAY)
    chart(w)
    return w


EASY = {"ccpc": "YES", "associated": "NO", "psb": "NO", "establishments": "ONTARIO", "aaii": "0.00"}


@pytest.mark.req("TAX-001")
@pytest.mark.req("TAX-018")
def test_investment_income_never_becomes_active_income(plain):
    w = plain
    # 70,000.00 of fees and 30,000.00 of dividends without a slip: the dividends are taxed as investment income
    tb(w, "2026-12-31", D(0), {"4000": "-70000", "4210": "-30000"})
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    r = calc(w)
    assert {c: line(r, c) for c in ("300", "320", "360", "400", "430", "604", "638", "700")} == {"300": 100000, "320": 0, "360": 100000, "400": 70000, "430": 13300, "604": 3200, "638": 0, "700": 17900}
    # 70,000.00 of fees, 10,000.00 of interest, a gain of 40,000.00 and a capital loss of 20,000.00 of another year against its taxable half
    tb(w, "2025-12-31", D(0), {"4000": "-70000", "4200": "-10000", "4300": "-40000"})
    put(w, "INVESTMENT", source=paper(w, "broker.pdf"), type="SHARES", institution="Summit Securities", name="Example Corp", currency="CAD", bought="2024-05-05", quantity="10", cost="10000.00", sold="2025-10-10", proceeds="50000.00")
    put(w, "TAX_BALANCE", type="NET_CAPITAL_LOSS", day="2024-12-31", amount="20000.00", status="CONFIRMED_BY_CPA", origin="2023")
    put(w, "TAX_YEAR", year_end="2025-12-31", capital_loss_applied="20000.00", **EASY)
    r = calc(w, 2025)
    assert {c: line(r, c) for c in ("300", "332", "360", "400", "430", "700")} == {"300": 100000, "332": -20000, "360": 80000, "400": 70000, "430": 13300, "700": D("10166.67")}
    assert line(r, "604") == D("1066.67")  # 10 2/3% of the interest: the loss takes the gain away and leaves the active income as it is


@pytest.mark.req("TAX-001")
@pytest.mark.req("FA-006")
def test_losses_stop_at_the_income_and_an_estimated_claim_is_not_used(plain):
    w = plain
    tb(w, "2026-12-31", D(0), {"4000": "-100000"})
    for kind, amount in (("NON_CAPITAL_LOSS", "150000.00"), ("DONATIONS", "90000.00")):
        put(w, "TAX_BALANCE", type=kind, day="2025-12-31", amount=amount, status="CONFIRMED_BY_CPA", origin="2024")
    put(w, "TAX_YEAR", year_end="2026-12-31", loss_applied="150000.00", donations_claimed="90000.00", **EASY)
    r = calc(w)
    assert [line(r, c) for c in ("300", "311", "331", "360")] == [100000, -75000, -25000, 0]
    assert {q["code"]: q["amount"] for q in r["questions"] if q["code"] in ("DONATION_LIMIT", "LOSS_ABOVE_INCOME")} == {"DONATION_LIMIT": m("90000"), "LOSS_ABOVE_INCOME": m("125000")}
    for cls in ("8", "13"):
        put(w, "CCA_CLASS", **{"class": cls, "year_end": "2026-12-31", "claim": "500.00", "basis": "ESTIMATE"})
    r = calc(w)
    assert line(r, "300") == 100000 and [x[0] for x in asks(r, "CCA_CLAIM_ESTIMATE")] == ["CCA_CLAIM_ESTIMATE"] * 2 and cca(r)["13"]["claim"] is None
    assert w["inst"].sql("SELECT tfai_cca_ceiling('2026-12-31'), tfai_cca_ceiling('2027-01-01')") == [(3900000, None)]  # no ceiling is published for 2027


@pytest.mark.req("AR-010")
@pytest.mark.req("CLS-003")
def test_the_trial_balance_the_ledger_and_the_entries_of_the_cpa(tw):
    r = calc(tw)
    assert (r["trial_balance"]["state"], r["trial_balance"]["debit"]) == ("OK", r["trial_balance"]["credit"])
    s = sheets(tw, "TRIAL_BALANCE")
    row = {x[0]: x for x in s["Trial balance"]}
    assert row["4200"][3:9] == ["8094", "Export", 0, m("10000.00"), m("-1000.00"), m("-11000.00")] and row["5900"][3:5] == ["", "No code"]
    assert [x[:3] for x in s["Open points"]] == [["The account has no GIFI code.", "5900 Sundry", m("500.00")]]
    assert len(sheets(tw, "GL_DETAIL")["General ledger"]) == 8
    s = sheets(tw, "ADJUSTMENTS")
    assert [x[1:6] for x in s["CPA entries"]] == [["Accrued interest", "1200", m("1000.00"), 0, "Not in the ledger yet"], ["Accrued interest", "4200", 0, m("1000.00"), "Not in the ledger yet"]]
    assert [x[1:3] for x in s["CPA tax only"]] == [["Club dues", m("250.00")]]
    # the settlement in the next year is a fact of the next year
    export(tw, "Synthetic\nAccount Transactions (General Ledger)\nDate Range: 2027-01-01 to 2027-01-31\n\nAccount Number,Date,Description,Debit,Credit\n1010,2027-01-05,Interest received,1000.00,\n1200,2027-01-05,Interest received,,1000.00\n",
           "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})
    assert sheets(tw, "ADJUSTMENTS")["CPA entries"] == s["CPA entries"] and [x[3] for x in sheets(tw, "GL_DETAIL", 2027)["General ledger"]] == ["Interest received"] * 2
    # once the ledger shows the entry it is not counted a second time: a newer trial balance that moved by exactly the entry, found with its reference by the comparison of two exports. The older trial balance
    # does not hold it whatever the comparison found, so there it is still added: 708,300.00 both times
    with psycopg.connect(tw["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_ledger_change_state SET state = 'VERIFIED_IN_LEDGER', compare_id = gen_random_uuid(), difference_id = gen_random_uuid() WHERE request_id IN (SELECT change_request_id FROM tfai_cpa_adjustment WHERE kind = 'BOOK')")
        ask = "SELECT tfai_tax_totals(tfai_tax_tb(f.company_id, f)) FROM tfai_fiscal_period f WHERE f.end_date = '2026-12-31'"
        t = [c.execute(ask).fetchone()[0]]
        old = c.execute("SELECT id FROM tfai_ledger_report WHERE kind = 'TRIAL_BALANCE' AND as_of = '2026-12-31' ORDER BY seq DESC LIMIT 1").fetchone()[0]
        new = c.execute("INSERT INTO tfai_ledger_report SELECT (jsonb_populate_record(x, jsonb_build_object('id', gen_random_uuid(), 'seq', (SELECT max(seq) + 1 FROM tfai_ledger_report), 'source_id', gen_random_uuid(), 'imported_at', now()))).* "
                        "FROM tfai_ledger_report x WHERE x.id = %s RETURNING id", [old]).fetchone()[0]
        c.execute("INSERT INTO tfai_ledger_report_line (company_id, report_id, line_no, source_row, account_code, account_name, debit_minor, credit_minor) SELECT company_id, %s, line_no, source_row, account_code, account_name, "
                  "debit_minor + CASE account_code WHEN '1200' THEN 100000 ELSE 0 END, credit_minor + CASE account_code WHEN '4200' THEN 100000 ELSE 0 END FROM tfai_ledger_report_line WHERE report_id = %s", [new, old])
        t.append(c.execute(ask).fetchone()[0])
        c.rollback()
    assert [(x["net"], x["difference"]) for x in t] == [(m("708300.00"), 0)] * 2 and r["totals"]["net"] == m("708300.00")


# ---------------------------------------------------------------- the filed return
@pytest.mark.req("YIN-011")
@pytest.mark.req("TAX-003")
@pytest.mark.req("TAX-005")
@pytest.mark.req("TAX-010")
@pytest.mark.req("TAX-025")
def test_filed_and_assessed_lines_stand_beside_the_figure_and_are_never_changed(tw):
    filed = lambda form, code, amount, end="2026-12-31", basis="FILED": put(tw, "TAX_LINE", year_end=end, form=form, code=code, amount=amount, basis=basis)
    filed("GIFI", "8000", "900000.00")
    filed("GIFI", "8810", "100000.60")
    item = filed("T2", "360", "799725.04")
    filed("S4", "100", "1.00")
    c = {(x["basis"], x["form"], x["code"]): (x["stated"], x["calculated"], x["difference"], x["state"]) for x in calc(tw)["compared"]}
    assert c[("FILED", "GIFI", "8000")] == (m("900000"), m("900000"), 0, "EQUAL") and c[("FILED", "GIFI", "8810")] == (m("100000.60"), m("100000"), 60, "ROUNDING")
    assert c[("FILED", "T2", "360")] == (m("799725.04"), m("799675.04"), m("50"), "DIFFERENT") and c[("FILED", "S4", "100")] == (100, None, None, "NOT_CALCULATED")
    assert c[("FILED", "T2", "700")] == (None, m("98791.26"), None, "NOT_FILED")
    # what a change in a filed year puts beside its answer: the filed lines that differ from today's figures (13.7)
    d = tw["inst"].sql("SELECT tfai_filed_differs(f.company_id, f) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = '2026-12-31'", [tw["bk"].cid])[0][0]
    assert (d["fiscal_year"], d["period_end"], d["lines_recorded"]) == (2026, "2026-12-31", True)
    assert {(x["form"], x["line"]): (x["stated"], x["calculated"], x["difference"]) for x in d["lines"]} == {("T2", "360"): (m("799725.04"), m("799675.04"), m("50"))}
    filed("T2", "700", "98000.00", basis="ASSESSED")
    r = calc(tw)
    c = {(x["basis"], x["form"], x["code"]): (x["stated"], x["difference"], x["state"]) for x in r["compared"]}
    assert c[("ASSESSED", "T2", "700")] == (m("98000"), m("-791.26"), "DIFFERENT") and c[("FILED", "T2", "700")] == (None, None, "NOT_FILED")
    assert tw["inst"].sql("SELECT count(*), max(content ->> 'amount') FROM tfai_register_entry WHERE item_id = %s", [item]) == [(1, str(m("799725.04")))]
    s = sheets(tw, "T2_COMPARISON")
    assert {(x[0], x[1]): x[6] for x in s["Filed return"]}[("T2", "360")] == "DIFFERENT" and [x[2] for x in s["Open points"] if "360" in x[1]] == [m("50.00")]
    # a notice names its own year; a day that ends no year is refused
    filed("T2", "700", "5000.00", "2025-12-31", "ASSESSED")
    filed("T2", "760", "2000.00", "2025-12-31", "ASSESSED")
    filed("T2", "700", "4000.00", "2024-12-31")
    filed("T2", "760", "3500.00", "2024-12-31")
    assert {(x["code"], x["state"]) for x in calc(tw, 2025)["compared"]} == {("700", "NOT_CALCULATED"), ("760", "NOT_CALCULATED")}
    assert bad(tw, "TAX_LINE", year_end="2026-06-30", form="T2", code="700", amount="1.00", basis="FILED") == ("E-REGISTER-RULE", "year_end", "NOT_A_YEAR_END")


def test_the_check_of_the_letters_of_the_cra_says_which_year_and_which_form(tw):
    """TFAI-DEC-R1C-001: what the CRA assessed against the figures here."""
    r = web(tw, "year_check", what="CRA", fiscal_year=Y)
    assert [(x["code"], x["year"], x["form"], x["line"], x["stated"], x["calculated"], x["amount"]) for x in r["items"]] == [
        ("TAX_ASSESSED_DIFFERS", 2026, "T2", "700", m("98000"), m("98791.26"), m("-791.26")), ("TAX_FILED_DIFFERS", 2026, "T2", "360", m("799725.04"), m("799675.04"), m("50"))]
    # a line that is not calculated here, or that is calculated and not recorded from the return, is named and never counted as compared
    gaps = {(x["code"], x["form"], x["line"]) for x in r["gaps"]}
    assert ("TAX_LINE_NOT_CALCULATED", "S4", "100") in gaps and ("TAX_LINE_NOT_STATED", "T2", "760") in gaps and r["compared"] == 4 and len(gaps) == len(r["gaps"]), r["gaps"]
    none = web(tw, "year_check", what="CRA", fiscal_year=2025)
    assert (none["compared"], none["items"]) == (0, []) and [(x["code"], x.get("line")) for x in none["gaps"]] == [("TAX_LINE_NOT_CALCULATED", "700"), ("TAX_LINE_NOT_CALCULATED", "760"), ("NO_FILED_RETURN", None)], none["gaps"]
    # a letter nobody read is named and goes to the AI of the CPA as one task; a year without an assessment is said
    letter = tw["inst"].register(tw["bk"].usr, tw["bk"].cid, b"%PDF-1.4 synthetic notice", "Notice of Assessment 2024.pdf", "application/pdf")
    with psycopg.connect(tw["inst"].super_url()) as c:  # the file lay in the folder 29-CRA-Notices of the Inbox
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, outcome, source_id, updated_at, folder)"
                  " VALUES (%s, gen_random_uuid(), 'letter-1', 'r1', 'x.pdf', 'FILE', 'REGISTERED', 'DONE', 'REGISTERED', %s, now(), '2024/29-CRA-Notices')", [tw["bk"].cid, letter])
    r = web(tw, "year_check", what="CRA", fiscal_year=2024)
    assert ("LETTER_NOT_READ", str(letter)) in [(x["code"], x.get("source_id")) for x in r["gaps"]] and {"code": "NO_ASSESSMENT", "year": 2024} in r["gaps"], r["gaps"]
    tasks = tw["inst"].sql("SELECT count(*) FROM tfai_work_task WHERE pins::text LIKE %s", [f"%{letter}%"])[0][0]
    assert tasks == (0 if any(x["code"].startswith("E-") for x in r["gaps"]) else 1), r["gaps"]
    web(tw, "year_check", what="CRA", fiscal_year=2024)
    assert tw["inst"].sql("SELECT count(*) FROM tfai_work_task WHERE pins::text LIKE %s", [f"%{letter}%"])[0][0] == tasks
    tw["inst"].sql("DELETE FROM tfai_year_check")  # the test of the reverse migration below is about the records of the CPA


# ---------------------------------------------------------------- instalments
def schedule(w, start, end, first=False, own=None, t1=None, t2=None, quarterly="NO", total=None):
    b = lambda t: None if t is None else json.dumps({"basis": "FILED", "federal": m(t[0]), "provincial": m(t[1]), "days": t[2]})
    return w["inst"].sql("SELECT tfai_tax_schedule(%s, %s, %s, %s::jsonb, %s::jsonb, %s::jsonb, %s)", [start, end, first, json.dumps({"total": total}) if total else b(own), b(t1), b(t2), quarterly])[0][0]


@pytest.mark.req("TAX-021")
def test_the_three_bases_of_the_instalments_and_when_none_is_required(tw):
    s = sheets(tw, "INSTALMENTS")
    this, nxt_ = s["Required"]
    assert this[:3] == ["2026-01-01", "2026-12-31", "Required"] and this[4:] == [m("98791.26"), m("5000"), m("4000")]  # the provincial tax of 2025, 2,000.00, is left out in both years
    assert nxt_[:3] == ["2027-01-01", "2027-12-31", "Required"] and nxt_[4:] == [None, m("146733.34"), m("7000")]
    rows = s["This year"]
    assert len(rows) == 12 and rows[0] == ["Monthly", 1, "2026-02-02", m("8232.61"), m("416.67"), m("333.33")]  # January 31, 2026 is a Saturday
    assert rows[2][5] == m("433.33") and rows[11][3:] == [m("8232.55"), m("416.63"), m("433.37")]
    assert [sum(r[i] for r in rows) for i in (3, 4, 5)] == [m("98791.26"), m("5000"), m("5000")]
    assert ["Taxable income with associated corporations of $500,000 or less", "No"] in s["Quarterly conditions"]
    assert any(r[0] >= "2027-01-01" for r in s["Calendar of the next year"])
    # none required: the first tax year; tax of 3,000.00 or less; an expected tax of 3,000.00 or less
    assert schedule(tw, "2023-06-15", "2023-12-31", first=True)["required"] == "NO"
    assert schedule(tw, "2026-01-01", "2026-12-31", t1=("3000", "3000", 365))["required"] == schedule(tw, "2026-01-01", "2026-12-31", total=m("3000"), t1=("9000", "9000", 365))["required"] == "NO"
    assert schedule(tw, "2026-01-01", "2026-12-31")["required"] == "UNKNOWN"
    # each part is tested by itself in this year and in the year before; a part that is left out counts in none of the three bases
    q = schedule(tw, "2026-01-01", "2026-12-31", own=("5000", "2900", 365), t1=("9000", "8000", 365), t2=("4000", "3500", 365))
    assert (q["required"], q["own"], q["before"], q["two_before"]) == ("YES", m("5000"), m("9000"), m("4000")) and "The provincial tax is not, in this year or the year before" in q["why"]
    q = schedule(tw, "2026-01-01", "2026-12-31", own=("2900", "5000", 365), t1=("9000", "8000", 365))
    assert (q["required"], q["own"], q["before"]) == ("YES", m("5000"), m("8000"))
    assert schedule(tw, "2026-01-01", "2026-12-31", own=("2900", "2900", 365), t1=("9000", "8000", 365))["required"] == "NO"  # 5,800.00 together, each part below
    assert schedule(tw, "2026-01-01", "2026-12-31", own=("2900", "9000", 365), t1=("9000", "2900", 365))["required"] == "NO"  # each part is below in one of the two years
    # a short year before counts for 365 days: 7,100.00 x 365 / 200; four parts when the conditions are met
    q = schedule(tw, "2024-01-01", "2024-12-31", t1=("4000", "3100", 200), quarterly="YES")
    assert q["before"] == m("12957.50") and [(r["no"], r["day"], r["two"]) for r in q["rows"] if r["every"] == "QUARTERLY"] == [
        (1, "2024-04-02", m("3239.38")), (2, "2024-07-02", m("3239.38")), (3, "2024-10-01", m("3239.38")), (4, "2024-12-31", m("3239.36"))]
    assert schedule(tw, "2024-01-01", "2024-12-31", t1=("4000", "3100", 100), t2=("30000", "4000", 365))["before"] == m("34000")  # under 183 days: the year before it, when it gives more


# ---------------------------------------------------------------- slips and returns
@pytest.mark.req("SHL-006")
def test_the_t5_drafts_by_hand_and_a_dividend_that_is_not_final_has_no_slip(tw):
    s = sheets(tw, "T5_DRAFTS")
    slips = {x[0]: x for x in s["T5 slips"]}
    assert set(slips) == {"Pat Example", "Holding Example Inc"}
    # 1,000.00 x 115%, x 9.0301%; 3,000.00 x 138%, x 15.0198%
    assert slips["Pat Example"][1] == "1 Individual" and slips["Pat Example"][4:10] == [m("1000"), m("1150"), m("103.85"), m("3000"), m("4140"), m("621.82")]
    assert slips["Holding Example Inc"][1] == "3 Corporation" and slips["Holding Example Inc"][4:10] == [m("500"), None, None, None, None, None]
    assert {x[0]: x[2] for x in s["T5 Summary"] if x[0]} == {"10": m("1500"), "11": m("1150"), "12": m("103.85"), "24": m("3000"), "25": m("4140"), "26": m("621.82")}
    assert [x[0] for x in s["Open points"] if x[1] == "Sam Example"] == ["The dividend is not final and has no slip. Missing: the resolution."]


@pytest.mark.req("TAX-020")
@pytest.mark.req("TAX-009")
def test_the_t4a_drafts_and_the_register_of_returns(tw):
    s = sheets(tw, "T4A_DRAFTS")
    assert [x[0:1] + x[2:] for x in s["T4A slips"]] == [["Aspen Design", m("1200"), 1]]
    assert ("Dogwood Labs", m("700")) in [(x[1], x[2]) for x in s["Open points"]] and "Cedar Print" not in json.dumps(s)
    r = {x["type"]: x for x in calc(tw)["returns"]}
    assert (r["T2"]["applies"], r["T2"]["due"], r["T2"]["outcome"]) == ("YES", "2027-06-30", None)
    assert (r["T4"]["applies"], r["T4A"]["applies"], r["T4A"]["due"], r["T4A"]["open"], r["T4A_NR"]["applies"], r["T5"]["applies"], r["NR4"]["applies"], r["NR4"]["open"]) == ("NO", "YES", "2027-03-01", True, "UNCERTAIN", "YES", "UNCERTAIN", False)
    rows = {x[0]: x for x in sheets(tw, "INFORMATION_RETURNS")["Returns"]}
    assert rows["T4A"][6] == "Not recorded" and rows["T2"][6] == "Not recorded"
    # only the entry of the user says filed
    put(tw, "RETURN", type="T4A", year="2026", state="FILED_BY_CPA", filed="2027-02-20", confirmation="SYN-1")
    rows = {x[0]: x for x in sheets(tw, "INFORMATION_RETURNS")["Returns"]}
    assert rows["T4A"][6:] == ["Filed by the CPA", "2027-02-20", "SYN-1"] and not {x["type"]: x for x in calc(tw)["returns"]}["T4A"]["open"]


@pytest.mark.req("TAX-023")
def test_every_schedule_has_a_state_with_its_reason(tw):
    a = {x["schedule"]: (x["state"], x["why"]) for x in calc(tw, 2025)["applies"]}
    assert list(a) == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "11", "23", "24", "50", "53", "55", "100", "101", "125", "141", "500", "510", "524"] and all(why for _, why in a.values())
    assert (a["50"][0], a["55"][0], a["9"][0], a["23"][0]) == ("APPLICABLE", "NOT_APPLICABLE", "UNCERTAIN", "UNCERTAIN")
    b = {x["schedule"]: x["state"] for x in calc(tw)["applies"]}
    assert (b["9"], b["23"], b["53"], b["55"], b["510"]) == ("NOT_APPLICABLE", "NOT_APPLICABLE", "APPLICABLE", "APPLICABLE", "NOT_APPLICABLE")


@pytest.mark.req("TAX-004")
def test_expense_payable_instalment_and_carryforward_are_four_figures(tw):
    r = calc(tw)
    s = sheets(tw, "T2_DRAFT")
    assert [x[3] for x in s["Schedule 125"] if x[1] == "9990"] == [m("100000")] and [x[3] for x in s["Schedule 100"] if x[1] == "2680"] == [m("100000")]
    assert line(r, "840") == -10000 and [x[3:6] for x in s["Balances carried"] if x[0] == "Non-capital loss"] == [[m("8000"), "From filed return", "Yes"]]


@pytest.mark.req("TAX-009")
def test_every_paper_says_draft_and_none_says_filed(tw):
    kinds = tw["inst"].sql("SELECT report, basis FROM tfai_output_kinds() WHERE folder LIKE '40-CPA-Worksheets%%' AND basis NOT IN ('EVENT', 'PAPER') AND report <> 'T4_DRAFTS' ORDER BY no")
    assert len(kinds) == 11
    for report, _ in kinds:
        x = spec(tw, report)
        assert "DRAFT - prepared for CPA review - not filed" in x["lines"], report
        assert x["trace"] and all(t["figure"] and t["sources"] and t["rule"] for t in x["trace"]), report


# ---------------------------------------------------------------- the entries
def test_the_six_new_kinds_refuse_what_cannot_be(tw):
    w = tw
    assert bad(w, "CCA_CLASS", **{"class": "8", "year_end": "2026-12-31", "basis": "CPA"}) == ("E-REGISTER-RULE", "opening", "CCA_NEEDS")
    assert bad(w, "TAX_YEAR", year_end="2027-12-31", business_limit="500000.01") == ("E-REGISTER-RULE", "business_limit", "ABOVE_LIMIT")
    assert bad(w, "ASSOCIATE", name="Other Example Inc", relation="ASSOCIATED", limit="500000.01") == ("E-REGISTER-RULE", "limit", "ABOVE_LIMIT")
    assert bad(w, "TAX_LINE", year_end="2026-12-31", form="GIFI", code="800", amount="1.00", basis="FILED") == ("E-REGISTER-RULE", "code", "CODE_FORM")
    assert bad(w, "RETURN", type="T5", year="2026", state="FILED_BY_CPA") == bad(w, "RETURN", type="T5", year="2026", state="PREPARED", filed="2027-02-01") == ("E-REGISTER-RULE", "filed", "PAIR")
    a, b = (put(w, "TAX_LINE", year_end="2025-12-31", form="S8", code=c, amount="1.00", basis="FILED") for c in ("201", "203"))
    r = w["inst"].web_call(w["bk"].owner, "register_set", company_id=w["bk"].cid, entries=[{"kind": "TAX_LINE", "item_id": b, "reason": "Wrong line", "values": {"year_end": "2025-12-31", "form": "S8", "code": "201", "amount": "1.00", "basis": "FILED"}}])
    assert a != b and (r["code"], r["field"], r["rule"]) == ("E-REGISTER-RULE", "code", "ALREADY_THERE")
    assert bad(w, "ASSOCIATE", name="Other Example Inc", relation="ASSOCIATED", number="12345")[1] == "number"


# ---------------------------------------------------------------- the package and the archive
@pytest.fixture
def desk(tw, monkeypatch):
    """The agent of this installation: it finds the folders and writes what waits."""
    from . import test_wp12_desk as desk
    monkeypatch.setattr(desk, "call", lambda w, method, body: ag(w, method, body, when=TODAY))
    if "cred" not in tw:
        tw.update(cred=sig.parse_code(register_agent(tw["inst"], "k4-wp16", authority=False)), binding=binding_of(tw["inst"]), main=fid("main"), drive={})
        place(tw, {"cid": tw["bk"].cid, "owner": tw["bk"].owner, "home": fid("home"), "roots": {}})
    no_papers(tw["inst"])
    yield tw
    no_papers(tw["inst"], False)


def drive(w, fail=None):
    """The agent writes every order that waits. fail: {kind: code} of a file that cannot be written. Returns the orders by name."""
    done = {}
    while True:
        try:
            o = nxt_output(w)
        except AssertionError:
            return done
        o["report"] = w["inst"].sql("SELECT report FROM tfai_output WHERE id = %s", [o["output_id"]])[0][0]
        o["spec"] = json.loads(o["spec"])
        done[o["name"]] = o
        if fail and o["report"] in fail:
            ok(ag(w, "agent_desk_ack", {"output": {"output_id": o["output_id"], "code": fail[o["report"]]}}, when=TODAY))
            continue
        files = []
        for f in o["formats"]:
            data = f"synthetic {o['output_id']} {f}".encode()
            if f == "ZIP":  # what goes in is compared with its checksum first
                for m_ in o["spec"]["members"]:
                    assert m_["file_id"] not in w["drive"] or hashlib.sha256(w["drive"][m_["file_id"]]).hexdigest() == m_["sha256"], m_
            files.append({"format": f, "file_id": fid(f.lower()), "name": f"{o['name']}.{f.lower()}", "size_bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(), "folder_id": o["folder_id"]})
            w["drive"][files[-1]["file_id"]] = data
        res = ok(ag(w, "agent_desk_ack", {"output": {"output_id": o["output_id"], "spec_sha256": o["spec_sha256"], "totals": o["totals"], "archived": [{"file_id": x["file_id"], "state": "MOVED"} for x in (o["archive"] or {}).get("files", [])], "files": files}}, when=TODAY))
        assert res["state"] == "WRITTEN", (o["name"], res)


@pytest.mark.req("CLS-003")
def test_one_order_leads_to_the_papers_the_index_and_the_zip_files(desk):
    w = desk
    drive(w)
    r = web(w, "cpa_package", fiscal_year=Y)
    assert (r["type"], r["stage"], r["running"], r.get("blocked")) == ("PACKAGE", "COLLECT", False, None)
    assert web(w, "cpa_package", fiscal_year=Y)["package_id"] == r["package_id"]  # one at a time: the running one is shown
    done = drive(w)
    r = calc(w)["packages"][0]
    assert (r["stage"], r["complete"], r["missing"]) == ("DONE", True, []), r
    order = [o["report"] for o in done.values()]
    assert order.index("CPA_INDEX") == len(order) - 3 and order[-2:] == ["CPA_ZIP", "CPA_ZIP"]
    # the index: every file with its checksum, every absent paper with its reason
    index = next(o for o in done.values() if o["report"] == "CPA_INDEX")["spec"]
    contents = {x["name"]: x["rows"] for x in index["sheets"]}["Contents"]
    assert "Every paper that the year needs is here. Papers left out are listed with the reason." in index["lines"]
    assert all(hashlib.sha256(b"").hexdigest() != x[4] and len(x[4]) == 64 and not x[5] for x in contents if x[2]) and all(x[5] for x in contents if not x[2])
    assert {x[2].rsplit(".", 1)[1] for x in contents if x[2] and "Trial balance" in x[1]} == {"csv", "pdf", "xlsx"}
    assert {("Loans and leases 2026", "No data of this kind for the year"), ("GST-HST return", "Not prepared yet for this year")} <= {(x[1], x[5]) for x in contents}
    # the ZIP of the papers holds the index first and each written file once; the documents go in byte for byte
    papers, docs = [m_["path"] for m_ in done["00 CPA package 2026-12-31 v1"]["spec"]["members"]], done["00 CPA package 2026-12-31 documents 1 v1"]["spec"]["members"]
    assert papers[0].startswith("A Index/") and len(papers) == len(set(papers)) == 2 + sum(1 for x in contents if x[2])
    kept = dict(w["inst"].sql("SELECT coalesce(b.copy_file_id, y.copy_file_id), coalesce(b.copy_sha256, y.blob_sha256) FROM tfai_source_record y LEFT JOIN tfai_custody_binding b ON b.source_id = y.id WHERE y.company_id = %s", [w["bk"].cid]))
    assert all(kept[d["file_id"]] == d["sha256"] for d in docs) and "Registers and slips/2027-03-10 resolution.pdf" in [d["path"] for d in docs]
    assert {d["path"].split("/")[0] for d in docs} == {"Bank and card statements", "Ledger exports", "Supplier invoices", "Registers and slips", "CPA documents and references"}
    assert all(d["sha256"] and d["size"] for d in docs)
    assert not [p_ for p_ in papers + [d["path"] for d in docs] if "SIN" in p_ or "70-Employee" in p_]


@pytest.mark.req("CLS-003")
def test_a_changed_document_stops_the_zip_and_an_early_order_says_what_is_missing(desk):
    w = desk
    drive(w)
    n = w["inst"].sql("SELECT count(*) FROM tfai_output")[0][0]
    web(w, "cpa_package", fiscal_year=Y)
    assert drive(w) == {} and calc(w)["packages"][0]["stage"] == "DONE" and w["inst"].sql("SELECT count(*) FROM tfai_output")[0][0] == n  # nothing changed: nothing is written again
    put(w, "TAX_YEAR", **{**ANSWERS, "donations_claimed": "1400.00"})
    web(w, "cpa_package", fiscal_year=Y)
    for _ in range(3):  # the agent compared a member with its checksum: they differ
        drive(w, fail={"CPA_ZIP": "E-PACKAGE-FILE"})
        w["inst"].sql("UPDATE tfai_output SET tried_at = tried_at - interval '11 minutes' WHERE state = 'REQUESTED'")
    r = calc(w)["packages"][0]
    assert (r["stage"], r["code"]) == ("FAILED", "E-PACKAGE-FILE") and "complete" not in r
    # the next order writes the papers of that package anew, once: one of them can be the changed file
    old = w["inst"].sql("SELECT count(*) FROM tfai_output WHERE report = 'CCA_SCHEDULE' AND fiscal_year = %s", [Y])[0][0]
    web(w, "cpa_package", fiscal_year=Y)
    done = drive(w)
    r = calc(w)["packages"][0]
    assert r["stage"] == "DONE" and "CCA_SCHEDULE" in [o["report"] for o in done.values()]
    web(w, "cpa_package", fiscal_year=Y)
    assert drive(w) == {} and w["inst"].sql("SELECT count(*) FROM tfai_output WHERE report = 'CCA_SCHEDULE' AND fiscal_year = %s", [Y])[0][0] == old + 1
    web(w, "cpa_package", fiscal_year=2027)
    drive(w)
    r = calc(w, 2027)["packages"][0]
    assert r["stage"] == "DONE" and r["complete"] is False and "TRIAL_BALANCE" in [x["report"] for x in r["missing"]]
    assert any(x.startswith("NOT COMPLETE. Missing: ") for x in w["inst"].sql("SELECT spec FROM tfai_output WHERE report = 'CPA_INDEX' AND fiscal_year = 2027")[0][0]["lines"])


@pytest.mark.req("CLS-002")
@pytest.mark.req("FA-008")
def test_a_closed_year_keeps_its_papers_and_its_archive(desk):
    w = desk
    r = w["inst"].web_call(w["bk"].owner, "cpa_package", company_id=w["bk"].cid, fiscal_year=Y, type="ARCHIVE")
    assert (r["ok"], r["code"]) == (False, "E-PACKAGE-YEAR")  # an open year has no archive
    r = w["inst"].web_call(w["bk"].owner, "cpa_package", company_id=w["bk"].cid, fiscal_year=2025, type="ARCHIVE")
    assert (r["ok"], r["code"]) == (False, "E-PACKAGE-EMPTY")
    web(w, "output_request", report="FIXED_ASSETS", fiscal_year=2025)
    web(w, "output_request", report="CCA_SCHEDULE", fiscal_year=2025)
    drive(w)
    r = web(w, "cpa_package", fiscal_year=2025, type="ARCHIVE")
    done = drive(w)
    assert calc(w, 2025)["packages"][0]["stage"] == "DONE" and [o["report"] for o in done.values()] == ["ARCHIVE_INDEX", "ARCHIVE_ZIP"]
    index, zip_ = (o["spec"] for o in done.values())
    assert any("Keep until 2031-12-31" in x for x in index["lines"]) and all(o["path"] == "90-Archive/2025" for o in done.values())
    first = {m_["path"]: m_["sha256"] for m_ in zip_["members"]}
    assert len(first) == 6 and sum(p_.startswith("40-CPA-Worksheets/2025/") for p_ in first) == 2
    # a finding after the close: version 2 of the paper; version 1 goes to 90-Archive and the archive keeps it
    shed = w["inst"].sql("SELECT item_id::text FROM tfai_register_now(%s, 'ASSET') WHERE content ->> 'name' = 'Shelf'", [w["bk"].cid])[0][0]
    put(w, "ASSET", item=shed, reason="Invoice found", cost="650.00")
    web(w, "output_request", report="CCA_SCHEDULE", fiscal_year=2025)
    done = drive(w)
    v = w["inst"].sql("SELECT version_no, state, files -> 0 ->> 'archived' FROM tfai_output WHERE report = 'CCA_SCHEDULE' AND fiscal_year = 2025 ORDER BY 1")
    assert v == [(1, "SUPERSEDED", "MOVED"), (2, "WRITTEN", None)] and [o["archive"]["path"] for o in done.values()] == ["90-Archive/2025"]
    assert w["inst"].sql("SELECT count(*) FROM tfai_output WHERE report = 'ARCHIVE_ZIP' AND state = 'WRITTEN' AND spec -> 'members' = %s::jsonb", [json.dumps(zip_["members"])]) == [(1,)]
    assert calc(w, 2025)["year_state"] == "FINALIZED"


def test_the_tools_stay_inside_their_company_and_the_log_names_each_package(desk):
    w = desk
    other = Books(w["inst"], "OTH")
    r = w["inst"].web_call(other.owner, "tax_worksheets", company_id=other.cid)
    assert r["ok"] and not r.get("packages") and "Aspen" not in json.dumps(r)
    r = w["inst"].web_call(other.owner, "tax_worksheets", company_id=w["bk"].cid, fiscal_year=Y)
    assert not r["ok"], r
    for a in ({"fiscal_year": 1999}, {"fiscal_year": "x"}, {"fiscal_year": Y, "period_end": "2026-06-30"}):
        assert w["inst"].web_call(w["bk"].owner, "cpa_package", company_id=w["bk"].cid, **a)["code"] in ("E-OUTPUT-YEAR", "E-INPUT")
    assert w["inst"].web_call(w["bk"].owner, "cpa_package", company_id=w["bk"].cid, fiscal_year=Y, type="FILE")["code"] in ("E-PACKAGE-TYPE", "E-INPUT")
    log = {c for c, in w["inst"].sql("SELECT DISTINCT code FROM tfai_event_log WHERE company_id = %s AND code LIKE 'CPA_%%'", [w["bk"].cid])}
    assert {"CPA_PACKAGE_DONE", "CPA_ARCHIVE_DONE"} <= log, log
    fault = w["inst"].sql("SELECT kind, text FROM tfai_event_log WHERE company_id = %s AND text LIKE '%%E-PACKAGE-FILE%%' ORDER BY id", [w["bk"].cid])
    assert fault and {k for k, _ in fault} == {"FAULT"}, fault


def test_the_migration_is_reversible_and_history_stops_it(tw, tmp_path_factory, bootstrapped):
    tw["inst"].forget_marks()
    with pytest.raises(AssertionError, match="E-CPA-HISTORY|E-REGISTER-HISTORY"):
        tw["inst"].manage("migrate", "--database", "operator", "banking", "0042_corp_reports")
    inst = world(tmp_path_factory, "cparev")
    now, functions = _head(inst), _functions(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0042_corp_reports")
    assert _head(inst) == 56
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now == 82 and _functions(inst) == functions
