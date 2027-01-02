# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 5 (TFAI-DEC-NEXT-004; TFAI-NVR-002 R-095, R-096, R-101, R-179; schema head 78): the draft of the T2 return. Eight invented
companies and each tax year the rates cover (2023 to 2027): profit; loss carried back; loss carried forward; short first year; associated
corporations; assets bought and sold; instalments; dividends paid; investment income. Every expected figure was worked out by hand from the lines of
the T2 guide (T4012) and the rates of the Income Tax Act and the Ontario rates, never taken from the program. Then the first return and the one
after it, the comparison with the filed return and its reasons, and a notice of assessment beside the filed return.

Step 7 (R-249, 12.30; schema head 82): every line that a draft prints stands in docs/design/TFAI_T2_Line_Table.csv with its form, the revision that was
read and the name on the form, and the table has no line that the program does not print. Capital losses stand in full on Schedule 4 and amortization
of tangible and intangible assets on two lines of Schedule 1."""
import csv
import re
from datetime import datetime, timezone
from pathlib import Path

import psycopg
import pytest

from .step5_world import COA as WORLD
from .step5_world import company, trial_balance
from .test_papers import CODES, c, no, press
from .test_statement_accept import read, reasons, verify
from .test_wp02_intake import at
from .test_wp13_invoices import refused, web
from .test_wp15_registers import paper, put
from .test_wp16_cpa import asks, calc, period, status

COA = [("1010", "Chequing", "Cash and Bank"), ("1740", "Equipment", "Asset"), ("1741", "Accumulated amortization", "Asset"), ("3500", "Common shares", "Equity"), ("3600", "Retained earnings", "Equity"),
       ("3700", "Dividends declared", "Equity"), ("4000", "Fees", "Income"), ("4200", "Interest income", "Income"), ("4210", "Dividend income", "Income"), ("4300", "Gain on disposal", "Income"),
       ("5200", "Office supplies", "Operating Expense"), ("5400", "Meals", "Operating Expense"), ("5600", "Amortization", "Operating Expense"), ("9990", "Income tax", "Operating Expense")]
GIFI = {"1010": "1001", "1740": "1774", "1741": "1775", "3500": "3500", "3600": "3600", "3700": "3700", "4000": "8000", "4200": "8094", "4210": "8096", "4300": "8210", "5200": "8810", "5400": "8523", "5600": "8670", "9990": "9990"}
YEARS = (2023, 2024, 2025, 2026, 2027)
EASY = {"ccpc": "YES", "associated": "NO", "psb": "NO", "establishments": "ONTARIO", "aaii": "0.00"}

# company: (trial balance without the chequing account, answers that differ, lines of every year, [lines 402, 760, 770 and the balance B] of the three
# rates of Ontario: small business deduction of 8.3% until 2025; in 2026, 181 days of 8.3% and 184 days of 9.3%, that is 3213.5/365%; from 2027, 9.3%)
CASES = {
    "PROFIT": ({"4000": "-150000", "5200": "28000", "5400": "4000"}, {},  # 118,000 and half of the meals: 120,000
               {"300": "120000", "360": "120000", "400": "120000", "410": "500000", "426": "500000", "430": "22800", "550": "45600", "604": "0", "608": "-12000", "638": "0", "700": "10800", "712": "0", "270": "13800", "784": "0", "840": "0"},
               [("-9960", "3840", "14640", "14640"), ("-10564.93", "3235.07", "14035.07", "14035.07"), ("-11160", "2640", "13440", "13440")]),
    "BACK": ({"4000": "-20000", "5200": "50000"}, {"loss_back_1": "12000.00", "loss_back_2": "5000.00"},
             {"300": "-30000", "331": "0", "360": "0", "400": "0", "430": "0", "550": "0", "608": "0", "638": "0", "700": "0", "270": "0"},
             [("0", "0", "0", "0")] * 3),
    "FORWARD": ({"4000": "-60000", "5200": "10000"}, {"loss_applied": "20000.00"},
                {"300": "50000", "331": "-20000", "360": "30000", "400": "50000", "430": "5700", "550": "11400", "608": "-3000", "638": "0", "700": "2700", "270": "3450"},
                [("-2490", "960", "3660", "3660"), ("-2641.23", "808.77", "3508.77", "3508.77"), ("-2790", "660", "3360", "3360")]),
    # 340,000 of fees less 40,000; the limit of 200,000 loses 20% for 70,000 of passive income; Ontario only 10% for 14 million of taxable capital
    "ASSOCIATED": ({"4000": "-340000", "5200": "40000"}, {"associated": "YES", "business_limit": "200000.00", "taxable_capital": "14000000.00", "aaii": "70000.00"},
                   {"300": "300000", "360": "300000", "400": "300000", "410": "200000", "426": "160000", "430": "30400", "550": "114000", "608": "-30000", "638": "-18200", "700": "35400", "270": "34500"},
                   [("-14940", "19560", "54960", "54960"), ("-15847.40", "18652.60", "54052.60", "54052.60"), ("-16740", "17760", "53160", "53160")]),
    # the tax of 20,000 in the books is added back; four instalments of 5,000 were paid
    "INSTALMENTS": ({"4000": "-250000", "5200": "50000", "9990": "20000"}, {"compliance": "YES"},
                    {"300": "200000", "360": "200000", "400": "200000", "430": "38000", "550": "76000", "608": "-20000", "638": "0", "700": "18000", "270": "23000", "840": "-20000"},
                    [("-16600", "6400", "24400", "4400"), ("-17608.22", "5391.78", "23391.78", "3391.78"), ("-18600", "4400", "22400", "2400")]),
    # 3,000 of eligible dividends give 500, all of the eligible balance (38 1/3% would be 1,150); 10,000 of others give 2,000, all of the other balance
    "DIVIDENDS": ({"4000": "-100000", "5200": "10000", "3700": "13000"}, {},
                  {"300": "90000", "360": "90000", "400": "90000", "430": "17100", "550": "34200", "608": "-9000", "638": "0", "700": "8100", "270": "10350", "784": "-2500"},
                  [("-7470", "2880", "10980", "8480"), ("-7923.70", "2426.30", "10526.30", "8026.30"), ("-8370", "1980", "10080", "7580")]),
    # 40,000 of interest carry the refundable tax of 10 2/3%, 6,000 of dividends the tax of Part IV of 38 1/3%
    "INVESTMENT": ({"4000": "-70000", "5200": "10000", "4200": "-40000", "4210": "-6000"}, {"aaii": "50000.00"},
                   {"300": "106000", "320": "-6000", "360": "100000", "400": "60000", "426": "500000", "430": "11400", "550": "38000", "604": "4266.67", "608": "-10000", "638": "0", "700": "20866.67", "712": "2300", "270": "11500", "784": "0"},
                   [("-4980", "6520", "29686.67", "29686.67"), ("-5282.47", "6217.53", "29384.20", "29384.20"), ("-5580", "5920", "29086.67", "29086.67")]),
}
# class 8 with 10,000 at the start, 4,000 bought and 600 received. 2024: 20% of 13,400. The other years: 20% of 13,400 and of half of the net 3,400, 3,020.
# 68,700 in the books, with 1,500 of amortization added and the gain of 200 taken away: 70,000 less the claim
ASSETS = {2023: ("66980", "12726.20", "25452.40", "-6698", "6028.20", "7702.70", "-5559.34", "2143.36", "8171.56"), 2024: ("67320", "12790.80", "25581.60", "-6732", "6058.80", "7741.80", "-5587.56", "2154.24", "8213.04"),
          2025: ("66980", "12726.20", "25452.40", "-6698", "6028.20", "7702.70", "-5559.34", "2143.36", "8171.56"), 2026: ("66980", "12726.20", "25452.40", "-6698", "6028.20", "7702.70", "-5896.99", "1805.71", "7833.91"),
          2027: ("66980", "12726.20", "25452.40", "-6698", "6028.20", "7702.70", "-6229.14", "1473.56", "7501.76")}
# the first year runs from 1 July to 31 December, 184 days: a limit of 500,000 x 184 / 365. In 2026 it lies after the change of the rate
SHORT = {"300": "300000", "360": "300000", "410": "252054.79", "426": "252054.79", "430": "47890.41", "550": "114000", "608": "-30000", "638": "-6232.88", "700": "29876.71", "270": "34500"}
SHORT_ON = {2023: ("-20920.55", "13579.45", "43456.16"), 2024: ("-20920.55", "13579.45", "43456.16"), 2025: ("-20920.55", "13579.45", "43456.16"), 2026: ("-23441.10", "11058.90", "40935.61"), 2027: ("-23441.10", "11058.90", "40935.61")}


def books(w, end, amounts):
    """The trial balance of the last day; 10,000.00 were paid in for the shares, and the chequing account takes the difference."""
    v = {k: float(a) for k, a in amounts.items()}
    trial_balance(w, [], coa=COA, end=end, extra={**{k: f"{a:.2f}" for k, a in v.items()}, "1010": f"{-sum(v.values()):.2f}"})


def incorporated(w, day):
    """The same company with another day of incorporation."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as q:
        q.execute("SET LOCAL session_replication_role = replica")
        q.execute("UPDATE tfai_settings_version v SET content = n.c, content_sha256 = encode(sha256(convert_to(n.c::text, 'UTF8')), 'hex') FROM (SELECT company_id, version_no, jsonb_set(content, '{profile,F-016}', to_jsonb(%s::text)) AS c "
                  "FROM tfai_settings_version) n WHERE n.company_id = v.company_id AND n.version_no = v.version_no AND v.company_id = %s AND v.state = 'ACCEPTED'", [day, w["bk"].cid])


def steps(w, year):
    """The lines of the tax by their number. A line stands once, whatever form it belongs to."""
    r = calc(w, year)
    assert (r["state"], r["missing"], r["unsupported"]) == ("CALCULATED", [], []), r
    out = {x["code"]: x["amount"] for x in r["tax"]}
    assert len(out) == len(r["tax"])
    return out


def draft(w, end):
    """The draft as it would be written for that year, with its sheets as lines by number."""
    s = w["inst"].sql("SELECT tfai_paper_t2(f.company_id, f, tfai_paper_base(f.company_id, f)) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = %s AND f.status <> 'WITHDRAWN'", [w["bk"].cid, end])[0][0]
    assert w["inst"].sql("SELECT tfai_output_totals(%s::jsonb) IS NOT NULL", [psycopg.types.json.Jsonb(s)]) == [(True,)]
    out = {}
    for x in s["sheets"]:
        out[x["name"]] = {r[0]: r[3] if r[3] is not None else r[2] for r in x["rows"] if r[0]} if [q["title"] for q in x["columns"]] == ["Line", "Description", "Entry", "Amount", "Source"] else x["rows"]
    return out


def lines(sheet, **wanted):
    assert {k: sheet.get(k[1:]) for k in wanted} == {k: c(v) for k, v in wanted.items()}


@pytest.fixture(scope="module")
def tax(tmp_path_factory, bootstrapped):
    """All companies stand in one installation; each has every year with the same books."""
    out, inst = {}, None
    for name in (*CASES, "ASSETS", "SHORT"):
        w = company(tmp_path_factory, "t2", (), None, None, coa=COA, codes=GIFI, inst=inst, name=name, **{"F-016": "2020-01-15"})
        inst, out[name] = w["inst"], w
        at(inst, datetime(2028, 3, 10, 15, tzinfo=timezone.utc))
        if name == "SHORT":
            status(w, "2026-12-31", "WITHDRAWN")
        for y in YEARS:
            if name == "SHORT":
                period(w, f"{y}-07-01", f"{y}-12-31")
            elif y != 2026:
                period(w, f"{y}-01-01", f"{y}-12-31")
    return out


# R-095 (12.23): each company, each year, each line to the cent
@pytest.mark.parametrize("name", list(CASES))
def test_the_return_of_an_invented_company_in_every_year_by_hand(tax, name):
    w = tax[name]
    amounts, answers, every, ontario = CASES[name]
    for y in YEARS:
        books(w, f"{y}-12-31", amounts)
        put(w, "TAX_YEAR", year_end=f"{y}-12-31", **{**EASY, **answers})
        before = f"{y - 1}-12-31"
        if name == "FORWARD":
            put(w, "TAX_BALANCE", type="NON_CAPITAL_LOSS", day=before, amount="35000.00", status="FROM_FILED_RETURN", origin=str(y - 1))
        if name == "INSTALMENTS":
            for month in ("03-31", "06-30", "09-30", "12-31"):
                put(w, "CRA", account="INCOME_TAX", what="INSTALMENT", day=f"{y}-{month}", period_end=f"{y}-12-31", amount="5000.00")
        if name == "DIVIDENDS":
            for kind, amount in (("GRIP", "5000.00"), ("ERDTOH", "500.00"), ("NERDTOH", "2000.00")):
                put(w, "TAX_BALANCE", type=kind, day=before, amount=amount, status="CONFIRMED_BY_CPA")
            for amount, what in (("3000.00", "ELIGIBLE"), ("10000.00", "NOT_ELIGIBLE")):
                put(w, "DIVIDEND", source=paper(w, f"resolution {y}.pdf"), declared=f"{y}-06-01", paid=f"{y}-06-15", recipient="Pat Example", amount=amount, shares="100 Common", designation=what)
        if name == "INVESTMENT":
            for kind, amount in (("ERDTOH", "100.00"), ("NERDTOH", "1000.00")):
                put(w, "TAX_BALANCE", type=kind, day=before, amount=amount, status="CONFIRMED_BY_CPA")
            put(w, "SLIP", source=paper(w, f"T5 {y}.pdf"), type="T5", issuer="Summit Securities", tax_year=str(y), currency="CAD", boxes={"24": "6000.00"})
    for y in YEARS:
        got = steps(w, y)
        want = {**every, **dict(zip(("402", "760", "770", "B"), ontario[0 if y < 2026 else y - 2025], strict=True))}
        assert {k: got[k] for k in want} == {k: c(v) for k, v in want.items()}, (name, y)


# R-095 (12.23), FA-006
def test_the_return_of_a_company_that_buys_and_sells_assets_by_hand(tax):
    w = tax["ASSETS"]
    for y in YEARS:
        end = f"{y}-12-31"
        books(w, end, {"4000": "-80000", "5200": "10000", "5600": "1500", "4300": "-200", "1740": "13000", "1741": "-1500"})
        put(w, "TAX_YEAR", year_end=end, **EASY)
        put(w, "CCA_CLASS", **{"class": "8", "year_end": end, "opening": "10000.00", "basis": "FILED_RETURN"})
        put(w, "ASSET", name=f"Cabinet {y}", category="OTHER", how="PURCHASE", acquired=f"{y}-03-01", in_service=f"{y}-03-01", cost="4000.00", tax_class="8")
        put(w, "ASSET", name=f"Old desk {y}", category="OTHER", how="PURCHASE", acquired="2021-03-01", in_service="2021-03-01", cost="1000.00", tax_class="8", disposed=f"{y}-06-01", disposal="SOLD", proceeds="600.00")
    for y in YEARS:
        got = steps(w, y)
        net, small, basic, abate, part1, on, less, prov, total = ASSETS[y]
        want = {"300": net, "360": net, "400": net, "430": small, "550": basic, "608": abate, "638": "0", "700": part1, "270": on, "402": less, "760": prov, "770": total, "B": total}
        assert {k: got[k] for k in want} == {k: c(v) for k, v in want.items()}, y
    d = draft(w, "2026-12-31")
    lines(d["Schedule 1"], _104="1500", _401="200", _403="3020", _500="1500", _510="3220", _300="66980")
    # column 205, the adjustments, stays empty: the CPA enters it when it applies
    assert d["Schedule 8"][0][1:11] == [c("10000"), c("4000"), c("4000"), None, c("600"), "20", 0, 0, c("3020"), c("10380")] and d["Schedule 8"][0][0].startswith("8,") and d["Schedule 8"][1][9] == c("3020")
    assert draft(w, "2024-12-31")["Schedule 8"][0][9:11] == [c("2680"), c("10720")]
    lines(d["Schedule 100"], _1774="13000", _1775="-1500", _2008="13000", _2009="-1500", _2599="78700", _3500="10000", _3680="68700", _3849="68700", _3640="78700")


# R-095 (12.11, 12.23)
def test_a_short_first_year_and_the_year_after_it(tax):
    w = tax["SHORT"]
    for y in YEARS:
        end = f"{y}-12-31"
        books(w, end, {"4000": "-340000", "5200": "40000"})
        put(w, "TAX_YEAR", year_end=end, **{k: v for k, v in EASY.items() if k != "aaii"})  # no passive income of a year before is asked
    for y in YEARS:
        incorporated(w, f"{y}-07-01")
        got = steps(w, y)
        want = {**SHORT, **dict(zip(("402", "760", "770"), SHORT_ON[y], strict=True))}
        assert {k: got[k] for k in want} == {k: c(v) for k, v in want.items()}, y
    # incorporated on 1 July 2025: the first return holds the schedules of a first return, the next one does not and starts with the balances of the last day before
    incorporated(w, "2025-07-01")
    status(w, "2026-12-31", "WITHDRAWN")
    period(w, "2026-01-01", "2026-12-31")
    books(w, "2026-12-31", {"4000": "-100000", "5200": "20000", "3600": "-300000"})
    first, second = draft(w, "2025-12-31"), draft(w, "2026-12-31")
    assert {"Schedule 24", "Schedule 101", "Schedule 524"} <= set(first) and not {"Schedule 24", "Schedule 101", "Schedule 524"} & set(second)
    assert first["Return pages 1 to 3"]["070"] == "Yes" and second["Return pages 1 to 3"]["070"] == "No"
    lines(first["Schedule 100"], _2599="310000", _3499="0", _3660="0", _3680="300000", _3849="300000", _3620="310000")
    lines(second["Schedule 100"], _3660="300000", _3680="80000", _3849="380000", _2599="390000")
    # the ledger of the first year is not on file, so the opening balance sheet is a question and no figure
    assert first["Schedule 101"]["2599"] == "" and any("opening" in x[0].lower() for x in first["Open points"]), first["Open points"]
    say = {x[0]: (x[2], x[3]) for x in second["Schedules"]}
    assert say["24"] == say["101"] == say["524"] == ("Not needed", "Not the first tax year after the incorporation.")


# R-095 (12.11): the opening balance sheet of a company whose ledger holds the whole first year
def test_the_opening_balance_sheet_of_the_first_year(tmp_path_factory, tax):
    rows = [("2026-04-10", "Fee", {"1010": "5000.00", "4000": "-5000.00"}), ("2026-08-03", "Pat pays in", {"1010": "700.00", "2400": "-700.00"})]
    w = company(tmp_path_factory, "t2", rows, None, None, codes=CODES, inst=tax["PROFIT"]["inst"], name="NEWCO", **{"F-016": "2026-01-01"})
    trial_balance(w, rows)
    d = draft(w, "2026-12-31")
    lines(d["Schedule 101"], _1001="10000", _1599="10000", _2599="10000", _3499="0", _3500="10000", _3620="10000", _3640="10000")
    assert "2780" not in d["Schedule 101"] and d["Schedule 100"]["2780"] == c("700") and not any("opening" in x[0].lower() for x in d["Open points"])


# R-095: the schedules of each company show the figures of its case
def test_the_schedules_of_the_draft_hold_the_figures_of_each_case(tax):
    end = "2026-12-31"
    d = draft(tax["PROFIT"], end)
    lines(d["Schedule 125"], _8000="150000", _8089="150000", _8299="150000", _8523="4000", _8810="28000", _9367="32000", _9368="32000", _9369="118000", _9970="118000", _9999="118000")
    lines(d["Schedule 1"], _121="2000", _500="2000", _510="0", _300="120000")
    lines(d["Return pages 4 to 9"], _400="120000", _405="120000", _428="500000", _430="22800", _550="45600", _608="12000", _700="10800", _760="3235.07", _770="14035.07")
    lines(d["T183"], _300="120000", _700="10800", _712="0", _760="3235.07")
    lines(d["Schedule 5"], _270="13800", _402="10564.93")
    assert [x for x in d if x.startswith("Schedule ")] == ["Schedule 100", "Schedule 125", "Schedule 141", "Schedule 1", "Schedule 5", "Schedule 50", "Schedule 500"]
    lines(draft(tax["BACK"], end)["Schedule 4"], _102="0", _110="30000", _130="0", _901="12000", _902="5000", _903="0", _180="13000")
    lines(draft(tax["FORWARD"], end)["Schedule 4"], _102="35000", _110="0", _130="20000", _901="0", _180="15000")
    d = draft(tax["ASSOCIATED"], end)
    lines(d["Return pages 4 to 9"], _410="200000", _426="160000", _428="160000", _430="30400", _638="18200")
    assert {x[0]: x[2] for x in d["Schedules"] if x[0] in ("9", "23", "5")} == {"9": "Needed, not calculated here", "23": "Needed, not calculated here", "5": "Needed"}
    # next year in four equal parts of this year's tax of 23,391.78; the last part takes the rounding, and 30 September is a holiday of the CRA
    d = draft(tax["INSTALMENTS"], end)
    assert [x[1:5] for x in d["Instalments"] if x[0].lower().startswith("quarter")] == [[1, "2027-03-31", None, c("5847.95")], [2, "2027-06-30", None, c("5847.95")], [3, "2027-10-01", None, c("5847.95")], [4, "2027-12-31", None, c("5847.93")]]
    lines(d["Return pages 4 to 9"], _840="20000")
    d = draft(tax["DIVIDENDS"], end)
    lines(d["Return pages 4 to 9"], _530="500", _545="2000", _784="2500")
    lines(d["Schedule 100"], _3660="0", _3680="90000", _3700="13000", _3849="77000")
    # the refundable part: 30 2/3% of 40,000 are 12,266.67, below the tax of Part I
    d = draft(tax["INVESTMENT"], end)
    lines(d["Schedule 7"], _002="0", _022="0", _032="46000", _062="6000", _092="40000")
    lines(d["Return pages 4 to 9"], _440="40000", _450="12266.67", _530="2400", _545="13266.67", _604="4266.67", _712="2300")


# ---- 12.30: the lines of the draft and the forms of the CRA (R-249)

TABLE = list(csv.DictReader((Path(__file__).resolve().parent.parent / "docs/design/TFAI_T2_Line_Table.csv").open(encoding="utf-8")))
KNOWN = {(r["Sheet"], r["Line"], r["Name_In_Draft"]) for r in TABLE}
CODES_OF = {"Schedule 100", "Schedule 101", "Schedule 125"}  # below the totals stands one line for each CRA code of the ledger, with the name of the account


def printed(spec):
    """Every line with a number that a draft prints: (sheet, line, name), and the rows of the accounts apart."""
    out, accounts = [], []
    for s in spec["sheets"]:
        titles = [q["title"] for q in s["columns"]]
        if s["name"] in ("Schedule 8", "Schedule 50"):
            out += [(s["name"], *t.split(" ", 1)) for t in titles if t != "Source"]
        at_line = next((titles.index(t) for t in ("Line", "GIFI") if t in titles), None)
        if at_line is None:
            continue
        says = next(titles.index(t) for t in ("Description", "Account") if t in titles)
        for r in s["rows"]:
            row = (s["name"], r[at_line], r[says])
            if not r[at_line] or not r[at_line][0].isdigit():
                continue  # a heading, a sum without a number, the balance B of page 9, or a schedule named on page 2
            (accounts if s["name"] in CODES_OF and row not in KNOWN else out).append(row)
    return out, accounts


# 12.30: each line of each draft, of every company and every year of this file, in the return and in the worksheets
def test_every_line_that_a_draft_prints_stands_in_the_table_of_the_forms(tax):
    w = tax["PROFIT"]
    specs = w["inst"].sql("SELECT x.spec FROM tfai_fiscal_period f CROSS JOIN LATERAL (SELECT tfai_paper_t2(f.company_id, f, tfai_paper_base(f.company_id, f)) UNION ALL SELECT tfai_report_t2_draft(f.company_id, extract(year FROM f.start_date)::int, f)) x (spec) "
                          "WHERE f.status <> 'WITHDRAWN'")
    assert len(specs) >= 2 * len(tax) * len(YEARS)
    seen, accounts = set(), set()
    for (spec,) in specs:
        a, b = printed(spec)
        seen |= set(a)
        accounts |= set(b)
    own = {r for r in seen if r[:2] in {("Schedule 1", "296"), ("Schedule 1", "396")}}  # an adjustment of the CPA carries the words of the CPA
    assert seen - own - KNOWN == set(), sorted(seen - own - KNOWN)
    # a code of the ledger stands under the name of its invented account, which the worksheets write with the number of the account
    charts = [(GIFI[a], a, n) for a, n, _ in COA] + [(CODES[a], a, n) for a, n, _ in WORLD]
    names = {(code, n) for code, _, n in charts} | {(code, f"{a} {n}") for code, a, n in charts}
    assert accounts and {(x[1], x[2]) for x in accounts} <= names, sorted({(x[1], x[2]) for x in accounts} - names)


# 12.30: the other direction, from the texts of the program: a line that no form has, and a line of the table that no draft prints, are both a fault
def test_the_program_and_the_table_of_the_forms_name_the_same_lines(tax):
    inst = tax["PROFIT"]["inst"]
    text = "\n".join(r[0] for r in inst.sql("SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname ~ '^tfai_form_' OR p.proname IN ('tfai_paper_t2', 'tfai_tax_calc', 'tfai_report_t2_draft'))"))
    rows = set(re.findall(r"tfai_form_(?:row|step)\((?:x, )?'[HST]?', (?:'(?:T2|S5)', )?'(\d[^']*)', '([^']*)'", text))
    rows |= {(code, name) for name in re.findall(r"tfai_form_step\(x, '[HST]?', 'T2', v_general, '([^']*)'\)", text) for code in ("638", "639")}
    rows |= set(re.findall(r"\('(\d{4})', '([^']*)', (?:s\.|p_net)", text)) - {("3660", "Retained earnings at the start of the year"), ("3849", "Retained earnings at the end of the year")}  # these two print the words of the block Retained earnings
    rows |= set(re.findall(r"\([\d.]+, '(?:Total|Equity)', '(\d{4})', '([^']*)'", text))
    rows |= set(re.findall(r"\([\d.]+, (?:'(?:T2|S5)', )?'(\d{3})', '([^']*)'", text)) | {("639", "General tax reduction")}
    rows |= {tuple(t.split(" ", 1)) for q in re.findall(r"'((?:\d{3} [^':|]*:[A-Z]+\|)+)Source:TEXT'", text) for t in re.findall(r"(\d{3} [^:|]*):", q)}
    table = {(r["Line"], r["Name_In_Draft"]) for r in TABLE if r["Name_In_Draft"] != "*"}
    assert len(rows) > 150 and (rows - table, table - rows) == (set(), set())
    # every line says where its name was read; the only form that was not read is the Ontario specialty types
    assert {r["Sheet"] for r in TABLE if not r["Name_On_Form"] or r["Source"] == "Not read"} == {"Schedule 524"}
    assert all(r["Form"] and r["Source"] and (r["Revision"] or r["Sheet"] == "Schedule 524") for r in TABLE) and len(KNOWN) == len(TABLE)


# 12.30: Schedule 4 states capital losses in full, the register and the return one half; Schedule 1 keeps the two kinds of amortization apart
def test_capital_losses_stand_in_full_and_amortization_on_two_lines(tax):
    inst = tax["PROFIT"]["inst"]
    coa = [*COA, ("1900", "Customer list", "Asset"), ("5650", "Amortization of the customer list", "Operating Expense")]
    w = company(None, "t2", (), None, None, coa=coa, codes={**GIFI, "1900": "2010", "5650": "8570"}, inst=inst, name="LOSSES", **{"F-016": "2020-01-15"})
    # fees 50,000 and a book gain of 8,000 less supplies 10,000 and amortization of 1,500 and 700: 45,800. The cabinet was sold 8,000 above its cost, so 4,000
    # are taxable. Class 8 still holds the shelves and keeps 10,000 less the cost of 1,000, of which 20 percent, 1,800, are deducted: 45,800 + 2,200 + 4,000 - 8,000 - 1,800 = 42,200
    v = {"4000": "-50000.00", "4300": "-8000.00", "5200": "10000.00", "5600": "1500.00", "5650": "700.00", "1010": "45800.00"}
    trial_balance(w, [], coa=coa, end="2026-12-31", extra=v)
    put(w, "TAX_YEAR", year_end="2026-12-31", **{**EASY, "capital_loss_applied": "3000.00"})
    put(w, "CCA_CLASS", **{"class": "8", "year_end": "2026-12-31", "opening": "10000.00", "basis": "FILED_RETURN"})
    put(w, "ASSET", name="Display cabinet", category="OTHER", how="PURCHASE", acquired="2021-03-01", in_service="2021-03-01", cost="1000.00", tax_class="8", disposed="2026-06-01", disposal="SOLD", proceeds="9000.00")
    put(w, "ASSET", name="Shelves", category="OTHER", how="PURCHASE", acquired="2021-03-01", in_service="2021-03-01", cost="9000.00", tax_class="8")
    put(w, "TAX_BALANCE", type="NET_CAPITAL_LOSS", day="2025-12-31", amount="5000.00", status="CONFIRMED_BY_CPA")
    d = draft(w, "2026-12-31")
    lines(d["Schedule 1"], _104="1500", _106="700", _113="4000", _300="42200")
    # the register holds one half, the schedule the full loss: 10,000 at the start; 3,000 used against the taxable gain are 6,000 in full; 4,000 are left
    lines(d["Schedule 4"], _200="10000", _210="0", _225="6000", _280="4000")
    assert "951 to 953" in d["Schedule 4"]
    lines(d["Return pages 1 to 3"], _300="42200", _332="3000", _360="39200")


# R-095 (12.14)
def test_a_year_the_rates_do_not_cover_is_refused(tax):
    w = tax["PROFIT"]
    period(w, "2022-01-01", "2022-12-31")
    books(w, "2022-12-31", {"4000": "-1000"})
    put(w, "TAX_YEAR", year_end="2022-12-31", **EASY)
    r = calc(w, 2022)
    assert (r["state"], [x["code"] for x in r["unsupported"]], r["tax"]) == ("UNSUPPORTED", ["DAYS_OUTSIDE"], [])
    said = {x["code"]: [q["code"] for q in x.get("waits", [])] for x in web(w, "paper_list", fiscal_year=2022)["papers"]}
    assert "TAX_YEAR_UNSUPPORTED" in said["T2_RETURN"] and "TAX_YEAR_UNSUPPORTED" in said["LETTER_T2"] and "TAX_YEAR_UNSUPPORTED" not in said["FINANCIAL_STATEMENTS"]
    x = press(w, "paper_make", fiscal_year=2022, codes=["T2_RETURN"])
    assert no(x) == ("E-PAPER-WAITS", "codes", None) and "TAX_YEAR_UNSUPPORTED" in [q["code"] for q in x["items"]]
    assert set(draft(w, "2022-12-31")["Schedule 5"].values()) == {""}


# R-096 (12.4, 12.24)
def test_each_difference_from_the_filed_return_gets_a_reason_of_the_list_with_its_paper(tax):
    w, y = tax["PROFIT"], 2026
    filed = lambda form, code, amount, basis="FILED": put(w, "TAX_LINE", year_end="2026-12-31", form=form, code=code, amount=amount, basis=basis)  # noqa: E731
    for form, code, amount in (("GIFI", "8299", "150000.00"), ("T2", "300", "120000.00"), ("T2", "700", "10800.00"), ("T2", "760", "3235.00"), ("T2", "360", "119000.00"), ("S1", "121", "1000.00")):
        filed(form, code, amount)
    r = web(w, "tax_compare", fiscal_year=y)
    k = r["compared"]["counts"]
    assert (k["equal"], k["rounding"], k["unexplained"], k["explained"], k["system"], k["not_calculated"], k["filed"], r["compared"]["ready"]) == (3, 1, 2, 0, 0, 0, 6, False)
    by = lambda q: {(x["form"], x["code"]): x for x in q["compared"]["lines"]}  # noqa: E731
    assert (by(r)[("T2", "360")]["stated_minor"], by(r)[("T2", "360")]["calculated_minor"], by(r)[("T2", "360")]["difference_minor"], by(r)[("T2", "360")]["state"]) == (c("119000"), c("120000"), c("-1000"), "DIFFERENT")
    assert by(r)[("T2", "760")]["state"] == "ROUNDING" and by(r)[("T2", "430")]["state"] == "NOT_FILED"
    proof = web(w, "output_request", report="T2_COMPARISON", fiscal_year=y)["output_id"]
    say = lambda *ln, reason="OTHER_ANSWER", output=proof: dict(fiscal_year=y, lines=list(ln), reason=reason, output_id=output)  # noqa: E731
    assert refused(w, "tax_difference_explain", **say("T2 360", reason="It is fine")) == ("E-INPUT", "reason")
    assert refused(w, "tax_difference_explain", **say("T2 360", output="")) == ("E-NOT-FOUND", "output_id") and refused(w, "tax_difference_explain", **say()) == ("E-INPUT", "lines")
    assert refused(w, "tax_difference_explain", **say("T2 999")) == ("E-NOT-FOUND", "lines") and refused(w, "tax_difference_explain", **say("T2 760")) == ("E-STATE-TRANSITION", "lines") and refused(w, "tax_difference_explain", **say("T2 360", reason="")) == ("E-STATE-TRANSITION", "lines")
    assert w["inst"].call(w["bk"].owner, "tax_difference_explain", company_id=w["bk"].cid, **say("T2 360"))["code"] == "E-CONFIRM-PERSON"
    a = web(w, "tax_difference_explain", **say("T2 360", "S1 121", reason="ERROR_SYSTEM"))
    assert (a["answered"], a["compared"]["counts"]["explained"], a["compared"]["counts"]["system"], a["compared"]["ready"]) == (2, 2, 2, False)  # an error of the system is corrected first
    a = web(w, "tax_difference_explain", **say("S1 121", "T2 360"))
    assert a["compared"]["ready"] is True
    r = by(web(w, "tax_compare", fiscal_year=y))
    assert (r[("S1", "121")]["reason"], r[("S1", "121")]["paper"]["report"], r[("S1", "121")]["stated_minor"]) == ("OTHER_ANSWER", "T2_COMPARISON", c("1000")) and r[("S1", "121")]["by"]
    # another figure asks again; a line that this program does not calculate keeps the comparison open
    books(w, "2026-12-31", {"4000": "-150000", "5200": "28000", "5400": "4400"})
    r = web(w, "tax_compare", fiscal_year=y)
    assert "reason" not in by(r)[("T2", "360")] and by(r)[("T2", "360")]["calculated_minor"] == c("119800") and r["compared"]["ready"] is False
    books(w, "2026-12-31", CASES["PROFIT"][0])
    assert web(w, "tax_compare", fiscal_year=y)["compared"]["ready"] is True
    filed("S6", "100", "1.00")
    r = web(w, "tax_compare", fiscal_year=y)["compared"]
    assert (r["counts"]["not_calculated"], r["ready"]) == (1, False)
    assert web(w, "tax_difference_explain", **{**say("T2 360", reason=""), "output_id": ""})["compared"]["counts"]["unexplained"] == 1


# R-241 (12.25, 12.26): the comparison says which figures a question can still change, and with which asset
def test_an_open_question_of_the_tax_stands_beside_the_figures_it_can_change(tax):
    w = company(None, "t2", (), None, None, coa=COA, codes=GIFI, inst=tax["PROFIT"]["inst"], name="NODAY", **{"F-016": "2020-01-15"})
    books(w, "2026-12-31", {**CASES["PROFIT"][0], "1740": "10000"})
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    cabinet = dict(name="Cabinet", category="OTHER", how="PURCHASE", acquired="2026-03-01", cost="10000.00", tax_class="8")
    item = put(w, "ASSET", **cabinet)
    # the return as filed holds the claim of the first year: 20% of 10,000 and of half of them
    for form, code, amount in (("S1", "403", "3000.00"), ("T2", "300", "117000.00"), ("T2", "360", "117000.00"), ("T2", "700", "10530.00"), ("GIFI", "8299", "150000.00")):
        put(w, "TAX_LINE", year_end="2026-12-31", form=form, code=code, amount=amount, basis="FILED")

    def seen():
        r = web(w, "tax_compare", fiscal_year=2026)
        return r, {(x["form"], x["code"]): (x["state"], x.get("open", False)) for x in r["compared"]["lines"]}

    r, by = seen()
    assert r["tax"]["state"] == "QUESTIONS_OPEN" and [(q["code"], q["name"], q["amount"]) for q in r["tax"]["questions"] if q["open"]] == [("ASSET_NO_USE_DAY", "Cabinet", c("10000"))], r["tax"]
    ask = next(q for q in r["tax"]["questions"] if q["open"])
    assert {"S1 403", "T2 300", "T2 360", "T2 700"} <= set(ask["lines"]) and "GIFI 8299" not in ask["lines"]
    assert {by[k][1] for k in (("S1", "403"), ("T2", "300"), ("T2", "360"), ("T2", "700"))} == {True} and by[("GIFI", "8299")] == ("EQUAL", False)
    assert by[("T2", "360")][0] == "DIFFERENT" and r["compared"]["ready"] is False
    put(w, "ASSET", item=item, reason="The day of first use", **cabinet, in_service="2026-03-01")
    r, by = seen()
    assert r["tax"]["state"] == "CALCULATED" and not [q for q in r["tax"]["questions"] if q["open"]]
    assert {by[k] for k in (("S1", "403"), ("T2", "300"), ("T2", "360"), ("T2", "700"), ("GIFI", "8299"))} == {("EQUAL", False)} and r["compared"]["ready"] is True


# R-242 (7.25): a return that was read once only waits in the comparison, by name; two equal readings end the wait
def test_the_comparison_waits_for_a_return_that_was_read_once(tax):
    w, i = tax["FORWARD"], tax["FORWARD"]["inst"]
    values = [("period_end", "2025-12-31"), ("line.300", "50000.00"), ("line.700", "2700.00")]
    x = read(w["bk"], values, None, kind="TAX_RETURN")
    r = web(w, "tax_compare", fiscal_year=2025)
    assert [(q["source_id"], q["kind"]) for q in r["waits"]] == [(x["sid"], "TAX_RETURN")] and r["waits"][0]["name"].endswith(".pdf") and r["compared"]["ready"] is False
    assert "waits" not in web(w, "tax_compare", fiscal_year=2024)  # only the year that the return is of
    assert reasons(verify(w["bk"], x, values)) == []
    assert "waits" not in web(w, "tax_compare", fiscal_year=2025)
    assert i.sql("SELECT count(*) FROM tfai_second_reading WHERE record_id = %s", [x["rec"]["record_id"]]) == [(1,)]


# R-245 (12.27, 12.28): a ledger that exports only its trial balances. The entries of the CPA name the accounts of the balance; a new account brings its group and its code
def test_the_cpa_corrects_the_books_of_a_ledger_without_a_chart(tax):
    w = company(None, "t2", (), None, None, coa=COA, link=False, charted=False, inst=tax["PROFIT"]["inst"], name="PLAIN", **{"F-016": "2020-01-15"})
    books(w, "2026-12-31", {"4000": "-60000", "5200": "10000"})
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    codes = [{"account_code": a, "gifi_code": GIFI[a]} for a in ("1010", "3500", "4000", "5200")]
    web(w, "coa_gifi_set", codes=codes, reason="Synthetic codes")
    cost = lambda: calc(w, 2026)["totals"]["expenses"]  # noqa: E731
    assert cost() == c("10000")
    pair = lambda a, b="500.00", **more: [{"account": a, "debit": b, **more}, {"account": "1010", "credit": b}]  # noqa: E731
    enter = lambda lines, no="AJE 1": w["inst"].web_call(w["bk"].owner, "cpa_adjustment_record", company_id=w["bk"].cid, action="ENTER", kind="BOOK", entry_date="2026-12-31", reference=no, description="Costs of December", lines=lines)  # noqa: E731
    r = enter(pair("5200"))
    assert (r["ok"], r["outcome"], r["state"], enter(pair("5200"))["outcome"]) == (True, "RECORDED", "IDENTIFIED", "UNCHANGED"), r
    assert cost() == c("10500")  # once
    # an account is known by its name too, in any case of its letters
    assert enter(pair("office SUPPLIES", "20.00"), "AJE 2")["outcome"] == "RECORDED" and cost() == c("10520")
    # a new account: the group and the code belong together, and neither may be missing
    known = lambda: [(a["account_code"], a["gifi_code"]) for a in w["inst"].ok(w["bk"].owner, "coa_map_get", company_id=w["bk"].cid)["accounts"]]  # noqa: E731
    was = known()
    for more, want in (({"group": "EXPENSE"}, ("E-INPUT-MISSING", "gifi_code", 1)), ({}, ("E-INPUT-MISSING", "gifi_code", 1)), ({"gifi_code": "8860"}, ("E-INPUT", "group", 1)), ({"group": "ASSET", "gifi_code": "8861"}, ("E-INPUT", "gifi_code", 1)),
                       ({"group": "EXPENSE", "gifi_code": "88"}, ("E-INPUT", "gifi_code", 1)), ({"group": "COSTS", "gifi_code": "8860"}, ("E-INPUT", "group", 1))):
        assert no(enter(pair("Professional fees", **more), "AJE 3")) == want, more
    assert (known(), cost(), len(w["inst"].ok(w["bk"].owner, "cpa_adjustment_list", company_id=w["bk"].cid)["adjustments"])) == (was, c("10520"), 2)  # nothing of a refused entry stays
    assert enter(pair("Professional fees", "300.00", group="EXPENSE", gifi_code="8860"), "AJE 3")["outcome"] == "RECORDED"
    assert (known(), cost()) == ([*was, ("Professional fees", "8860")], c("10820"))
    # from now on it is an account like the others: named again it needs neither, and in the draft each account stands under its code
    assert enter(pair("professional FEES", "30.00"), "AJE 4")["outcome"] == "RECORDED"
    x = calc(w, 2026)
    assert (x["state"], x["totals"]["expenses"], x["totals"]["net"], asks(x, "NO_GIFI", "NO_TYPE")) == ("CALCULATED", c("10850"), c("49150"), [])
    d = draft(w, "2026-12-31")["Schedule 125"]
    assert (d["8810"], d["8860"], d["9368"]) == (c("10520"), c("330"), c("10850"))
    assert w["inst"].sql("SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s AND kind = 'CHART_OF_ACCOUNTS'", [w["bk"].cid]) == [(0,)]



def empty_everywhere(w, unknown):
    """No total, no net income and no tax on any page or paper: the figures would rest on a part of the books."""
    x = calc(w, 2026)
    assert (x["state"], [q["code"] for q in x["missing"]], x["tax"], x.get("net_income")) == ("CPA_CONFIRMATION_REQUIRED", ["KIND_UNKNOWN"], [], None)
    assert x["totals"].pop("unknown") == c(unknown) and set(x["totals"].values()) == {None} and len(x["totals"]) == 9
    assert {q["code"]: q.get("amount") for q in x["schedule_1"] if q["code"] in ("A", "121", "300")} == {"A": None, "121": None, "300": None}
    asked = {q["code"] for q in x["questions"]}
    assert "NO_TYPE" in asked and not asked & {"LOSS_THIS_YEAR", "LOSS_ABOVE_INCOME", "LOSS_BACK_ABOVE", "DONATION_LIMIT"}
    assert {q["schedule"]: q["state"] for q in x["applies"] if q["schedule"] in ("4", "510")} == {"4": "UNCERTAIN", "510": "UNCERTAIN"}
    d = draft(w, "2026-12-31")
    for sheet, codes in (("Schedule 100", ("2599", "3499", "3600", "3620", "3640", "3849")), ("Schedule 125", ("8299", "9367", "9368", "9369", "9970", "9999")), ("Schedule 1", ("300", "500")), ("T183", ("300", "700", "760")), ("Return pages 4 to 9", ("400", "700", "770"))):
        assert {k: d[sheet].get(k, "no line") for k in codes} == dict.fromkeys(codes, ""), (sheet, d[sheet])
    s = w["inst"].sql("SELECT tfai_report_t2_draft(f.company_id, 2026, f) FROM tfai_fiscal_period f WHERE f.company_id = %s AND f.end_date = '2026-12-31' AND f.status <> 'WITHDRAWN'", [w["bk"].cid])[0][0]
    s = {q["name"]: q["rows"] for q in s["sheets"]}
    totals = [q for k in ("Schedule 100", "Schedule 125") for q in s[k] if q[0] in ("Total", "Check") or q[1] == "3680"]
    assert len(totals) == 9 and {q[3] for q in totals} == {None} and s["Tax"] == []
    assert {q[1]: q[3] for q in s["Schedule 1"] if q[1] in ("300", "121")} == {"300": None, "121": None}


# correction 2: while the kind of an account with a balance is not known, no total is shown, in place of a zero that looks like a figure
def test_an_account_of_unknown_kind_holds_the_totals_back(tax):
    inst = tax["PROFIT"]["inst"]
    w = company(None, "t2", (), None, None, coa=[(a, n, "Other" if a == "5200" else t) for a, n, t in COA], codes={k: v for k, v in GIFI.items() if k != "5200"}, inst=inst, name="UNK", **{"F-016": "2020-01-15"})
    books(w, "2026-12-31", CASES["PROFIT"][0])
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    for form, code, amount in (("GIFI", "8299", "150000.00"), ("T2", "300", "120000.00")):
        put(w, "TAX_LINE", year_end="2026-12-31", form=form, code=code, amount=amount, basis="FILED")
    r = web(w, "tax_compare", fiscal_year=2026)
    got = {(x["form"], x["code"]): x for x in r["compared"]["lines"]}
    assert {k: (x["state"], x.get("calculated_minor")) for k, x in got.items()} == {("GIFI", "8299"): ("NOT_CALCULATED", None), ("T2", "300"): ("NOT_CALCULATED", None)}
    empty_everywhere(w, "28000")
    assert r["trial_balance"]["day"] == "2026-12-31" and r["trial_balance"]["name"].startswith("trial balance")
    web(w, "coa_gifi_set", codes=[{"account_code": "5200", "gifi_code": "8810"}], reason="Synthetic code")
    got = {(x["form"], x["code"]): x["state"] for x in web(w, "tax_compare", fiscal_year=2026)["compared"]["lines"]}
    assert (got[("GIFI", "8299")], got[("T2", "300")]) == ("EQUAL", "EQUAL")
    assert (calc(w, 2026)["state"], calc(w, 2026)["net_income"]) == ("CALCULATED", c("120000"))


# correction 2: an account with a type and without a code counts in the totals of its kind; a total made of codes would leave it out and is empty
def test_a_total_of_the_codes_is_empty_while_an_account_it_can_hold_has_no_code(tax):
    w = company(None, "t2", (), None, None, coa=[(a, n, "Other" if a == "4000" else t) for a, n, t in COA], codes={k: v for k, v in GIFI.items() if k not in ("4000", "5400")}, inst=tax["PROFIT"]["inst"], name="NOCODE", **{"F-016": "2020-01-15"})
    books(w, "2026-12-31", CASES["PROFIT"][0])
    put(w, "TAX_YEAR", year_end="2026-12-31", **EASY)
    filed = {"8089": "150000.00", "8299": "150000.00", "9367": "32000.00", "9368": "32000.00", "9369": "118000.00", "9999": "118000.00", "2599": "128000.00"}
    for code, amount in filed.items():
        put(w, "TAX_LINE", year_end="2026-12-31", form="GIFI", code=code, amount=amount, basis="FILED")
    empty_everywhere(w, "-150000")  # only costs are known: this is no loss
    web(w, "coa_gifi_set", codes=[{"account_code": "4000", "gifi_code": "8000"}], reason="Synthetic code")
    x = calc(w, 2026)
    assert (x["state"], x["totals"]["expenses"], x["totals"]["net"]) == ("CALCULATED", c("32000"), c("118000"))
    got = {q["code"]: q["state"] for q in web(w, "tax_compare", fiscal_year=2026)["compared"]["lines"] if q["form"] == "GIFI" and q["code"] in filed}
    assert got == {"8089": "EQUAL", "8299": "EQUAL", "9367": "NOT_CALCULATED", "9368": "EQUAL", "9369": "NOT_CALCULATED", "9999": "EQUAL", "2599": "EQUAL"}
    d = draft(w, "2026-12-31")
    assert [d["Schedule 125"][k] for k in ("8299", "9367", "9368", "9369", "9970", "9999")] == [c("150000"), "", "", "", "", c("118000")]
    assert (d["Schedule 100"]["2599"], d["Schedule 100"]["3640"]) == (c("128000"), c("128000"))


# R-101 (13.6)
def test_a_notice_of_assessment_stands_beside_the_filed_return(tax):
    w = tax["FORWARD"]
    line = lambda code, amount, basis: put(w, "TAX_LINE", year_end="2026-12-31", form="T2", code=code, amount=amount, basis=basis)  # noqa: E731
    for code, amount in (("300", "50000.00"), ("360", "30000.00"), ("700", "2700.00")):
        line(code, amount, "FILED")
    assert web(w, "tax_compare", fiscal_year=2026)["notice"] == {"stated": 0, "equal": 0, "lines": []}
    for code, amount in (("300", "50000.00"), ("360", "32000.00"), ("700", "2880.00"), ("760", "862.00")):
        line(code, amount, "ASSESSED")
    n = web(w, "tax_compare", fiscal_year=2026)["notice"]
    assert (n["stated"], n["equal"]) == (4, 1) and [(x["code"], x.get("filed_minor"), x["assessed_minor"], x.get("difference_minor")) for x in n["lines"]] == [
        ("360", c("30000"), c("32000"), c("2000")), ("700", c("2700"), c("2880"), c("180")), ("760", None, c("862"), None)]
