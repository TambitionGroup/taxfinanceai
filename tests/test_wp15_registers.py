"""WP-15, K3: the registers of the company and the reports made from them (FU-64 to FU-72; TFAI-DEC-R1B-002; schema head 56).
One synthetic company with calendar fiscal years 2025 and 2026, seen on 2026-07-10. Every expected figure is worked out here by hand.
Synthetic data only."""
import json
import uuid
from datetime import date, datetime, timezone
from decimal import Decimal as D

import pytest

from .b19_world import Books
from .test_wp01_settings import TAX, account, fiscal, profile
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world
from .test_wp11_calendar import step
from .test_wp12_desk import _functions, _head
from .test_wp13_invoices import Y, buy, export, full, refused, run, sell, web
from .test_wp18_gst import newest

UTC = timezone.utc
TODAY = datetime(2026, 7, 10, 15, tzinfo=UTC)
CHART = [("1010", "Chequing", "Cash and Bank"), ("2100", "Corporate card", "Credit Card"), ("1200", "Accounts receivable", "Asset"), ("1400", "Term deposits", "Asset"), ("1500", "Computer equipment", "Asset"),
         ("2000", "Accounts payable", "Liability"), ("2210", "GST/HST", "Liability"), ("2400", "Due to shareholder Pat", "Liability"), ("2410", "Due to shareholder Sam", "Liability"), ("2600", "Equipment loan", "Liability"),
         ("3500", "Dividends declared", "Equity"), ("4000", "Consulting revenue", "Income"), ("4200", "Interest income", "Income"), ("5200", "Office supplies", "Operating Expense"), ("5300", "Professional services", "Operating Expense"),
         ("5400", "Meals", "Operating Expense"), ("6000", "Salaries", "Operating Expense")]
# (date, description, {account: signed amount, debit positive}); every entry balances
Y2025 = [
    ("2025-03-01", "Term deposit Harbour Bank", {"1400": "5000.00", "1010": "-5000.00"}),
    ("2025-03-10", "Expenses paid by Pat", {"5200": "200.00", "2400": "-200.00"}),
    ("2025-06-01", "Withdrawal Pat", {"2400": "1700.00", "1010": "-1700.00"}),
    ("2025-12-15", "Interest and dividend received", {"1010": "190.00", "4200": "-190.00"}),
]
Q1 = [
    ("2026-01-01", "Term deposit Harbour Bank", {"1400": "10000.00", "1010": "-10000.00"}),
    ("2026-02-15", "Loan to Pat", {"2400": "600.00", "1010": "-600.00"}),
    ("2026-03-01", "Term deposit matured", {"1010": "5200.00", "1400": "-5000.00", "4200": "-200.00"}),
    ("2026-03-09", "Lakeside Cafe", {"5400": "42.60", "2210": "2.60", "2410": "-45.20"}),
    ("2026-03-15", "Granite Legal INV-77", {"5300": "500.00", "2210": "65.00", "1010": "-565.00"}),
    ("2026-03-20", "Repayment by Pat", {"1010": "800.00", "2400": "-800.00"}),
    ("2026-03-30", "Loan advance Pat", {"2400": "500.00", "1010": "-500.00"}),
]
Q2 = [
    ("2026-04-10", "Birchwood Advisory A-9", {"5300": "500.01", "2210": "65.00", "1010": "-565.01"}),
    ("2026-05-02", "Maple Computers", {"1500": "1000.00", "2210": "130.00", "1010": "-1130.00"}),
    ("2026-05-20", "Dividend June Sam", {"3500": "900.00", "1010": "-900.00"}),
    ("2026-06-20", "Invoice 3001 Acme Industrial", {"1200": "11300.00", "4000": "-10000.00", "2210": "-1300.00"}),
    ("2026-06-30", "Payroll June Pat", {"6000": "300.00", "2400": "-300.00"}),
]


def books(rows, start, end):
    out = [f"Synthetic\nAccount Transactions (General Ledger)\nDate Range: {start} to {end}\n", "Account Number,Date,Description,Debit,Credit"]
    for day, text, amounts in rows:
        assert sum(D(v) for v in amounts.values()) == 0, text
    for code, _, _ in CHART:
        for day, text, amounts in rows:
            if code in amounts:
                v = D(amounts[code])
                out.append(f"{code},{day},{text},{v if v > 0 else ''},{-v if v < 0 else ''}")
    return "\n".join(out) + "\n"


def gl(w, rows, start, end):
    return export(w, books(rows, start, end), "GL_DETAIL", {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})


def tb(w, rows, as_of):
    """The ledger's trial balance: the sum of the postings, and 500.00 that the company owed Pat before the first of them."""
    total = {"2400": D("-500.00"), "1010": D("500.00")}
    for _, _, amounts in rows:
        for code, v in amounts.items():
            total[code] = total.get(code, D(0)) + D(v)
    names = {c: n for c, n, _ in CHART}
    text = "Account Code,Account,Debit,Credit\n" + "".join(f"{c},{names[c]},{v if v > 0 else ''},{-v if v < 0 else ''}\n" for c, v in sorted(total.items())) + ",Total,,\n"
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, text.encode(), "trial balance.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    r = w["inst"].call(w["bk"].owner, "trial_balance_import", company_id=w["bk"].cid, source_id=src, as_of=as_of, columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
    assert r["ok"], r


def made(tmp_path_factory, label, ledger=True, accept=True, **settled):
    """A company with accepted settings, its chart of accounts and the account roles; settled: answers of the profile that differ;
    ledger=False: nothing of an outside ledger is on file yet; accept=False: an invoice waits for the person who reviews it."""
    inst = world(tmp_path_factory, label, accept)
    bk = Books(inst, "INV")
    w = {"inst": inst, "bk": bk, "card": new_account(bk, "5511", kind="CARD", name="Corporate card")}
    now = web(w, "settings_get")["accepted"]
    p = profile(**{"F-010": "CO-INV Synthetic", **settled})
    w["gst"] = p["F-013"] + "RT0001"
    accounts = [{**account(a["account_id"], last4="4321" if a["account_id"] == bk.acct else "5511"), **a} for a in now["content"]["accounts"]]
    v = inst.ok(bk.owner, "settings_submit", company_id=bk.cid, base_version_no=now["version_no"], content=dict(now["content"], profile=p, fiscal=fiscal(), tax={**TAX, "F-038": max(TAX["F-038"], p["F-016"])}, accounts=accounts), unresolved=[])["settings"]
    inst.ok(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    if not ledger:
        return w
    export(w, "Chart of Accounts\nExported 2026-06-30\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{n},{t},Active\n" for c, n, t in CHART), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules", rules={"tolerances": {}, "ledger_accounts": {bk.acct: "1010", w["card"]: "2100"}, "fx_rates": []})
    return w


def put(w, kind, source=None, item=None, reason=None, **values):
    """One entry; returns its id."""
    e = {k: v for k, v in (("kind", kind), ("item_id", item), ("source_id", source), ("reason", reason)) if v}
    return web(w, "register_set", entries=[{**e, "values": values}])["entries"][0]["item_id"]


def bad(w, kind, **values):
    r = w["inst"].web_call(w["bk"].owner, "register_set", company_id=w["bk"].cid, entries=[{"kind": kind, "values": values}])
    assert r.get("ok") is False, r
    return r["code"], r.get("field"), r.get("rule")


def paper(w, name, folder=None):
    """A file on record; with a folder it stands as the Inbox run left it."""
    i, bk = w["inst"], w["bk"]
    src = i.register(bk.usr, bk.cid, f"%PDF-1.4 synthetic {name} {uuid.uuid4().hex}".encode(), name, media="application/pdf")
    if folder:
        rid = i.sql("INSERT INTO tfai_intake_request (id, company_id, scope, scope_hash, mode, entry_point, state, requested_by_id, requested_at, wake_attempts, run_count, files_seen, files_done, files_failed, closed_at) "
                    "SELECT gen_random_uuid(), %s, 'INBOX', encode(sha256('INBOX'), 'hex'), 'INCREMENTAL', 'PROCESS_INBOX', 'DONE', (SELECT min(id) FROM auth_user), now(), 0, 1, 1, 1, 0, now() RETURNING id", [bk.cid])[0][0]
        i.sql("INSERT INTO tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, outcome, source_id, attempts, updated_at, folder) VALUES (%s, %s, %s, '1', %s, 'FILE', 'REGISTERED', 'DONE', 'REGISTERED', %s, 1, now(), %s)",
              [bk.cid, rid, "synthetic-" + uuid.uuid4().hex, name, src, folder])
    return src


def reg(w, year=Y):
    return web(w, "register_list", fiscal_year=year)


def entry(r, item):
    return next(e for e in r["entries"] if e["item_id"] == item)


def codes(r, *names):
    return sorted((p["code"], p.get("name")) for p in r["problems"] if not names or p["code"] in names)


def sheets(w, report, year=Y):
    r = web(w, "output_request", report=report, fiscal_year=year)
    assert r.get("state") != "NOT_APPLICABLE", r
    return newest(w, report, output=r["output_id"])[3]


def half_year(tmp_path_factory, label):
    """The company of these tests with its ledger, statements, invoices and registers, on 2026-07-10."""
    w = made(tmp_path_factory, label)
    inst, bk = w["inst"], w["bk"]
    at(inst, datetime(2026, 4, 5, 15, tzinfo=UTC))
    gl(w, Y2025, "2025-01-01", "2025-12-31")
    gl(w, Q1, "2026-01-01", "2026-03-31")
    w["pat"] = put(w, "SHAREHOLDER", name="Pat Example", relation="SHAREHOLDER", account="2400", percent="60", shares="100 Common", opening="500.00", opening_day="2024-12-31")
    w["sam"] = put(w, "SHAREHOLDER", name="Sam Example", relation="SPOUSE", account="2410", percent="40", opening="0.00", opening_day="2024-12-31")
    w["early"] = reg(w), web(w, "calendar_list")
    at(inst, TODAY)
    gl(w, Q1 + Q2, "2026-01-01", "2026-06-30")
    tb(w, Y2025 + Q1 + Q2, "2026-06-30")
    # statements: chequing 2025 and the first half of 2026, the card for the same half
    old = [("2025-03-01", "TERM DEPOSIT HARBOUR", "-5000.00"), ("2025-06-01", "WITHDRAWAL", "-1700.00"), ("2025-12-15", "HARBOUR BANK INTEREST", "150.00"), ("2025-12-20", "SUMMIT SECURITIES DIVIDEND", "40.00")]
    _, st = csv_import(bk, bk.acct, "2025-01-01", "2025-12-31", old, "20000.00", "13490.00")
    assert st["balance_state"] == "BALANCED", st
    hosting = [(f"2026-{m:02d}-05", "NIMBUS HOSTING", "-22.00" if m == 6 else "-20.00") for m in range(1, 7)]
    gym = [(f"2026-{m:02d}-12", "OAKLINE FITNESS CLUB", "-50.00") for m in (1, 2, 3)]
    new = [("2026-01-02", "TERM DEPOSIT HARBOUR", "-10000.00"), ("2026-02-15", "LOAN", "-600.00"), ("2026-03-01", "TERM DEPOSIT MATURED", "5200.00"), ("2026-03-16", "GRANITE LEGAL LLP", "-565.00"), ("2026-03-20", "DEPOSIT", "800.00"),
           ("2026-03-30", "TRANSFER", "-500.00"), ("2026-04-10", "BIRCHWOOD ADVISORY", "-565.01"), ("2026-05-02", "MAPLE COMPUTERS 0091", "-1130.00"), ("2026-05-20", "DIVIDEND SAM", "-900.00")] + hosting + gym
    w["chequing"] = D("13490.00") + sum(D(a) for _, _, a in new)
    _, st = csv_import(bk, bk.acct, "2026-01-01", "2026-06-30", sorted(new), "13490.00", str(w["chequing"]))
    assert st["balance_state"] == "BALANCED", st
    csv_import(bk, w["card"], "2026-01-01", "2026-06-30", [("2026-06-20", "OFFICE DEPOT 0042", "-75.00")], "0.00", "75.00")
    # invoices
    buy(w, "Lakeside Cafe", "45.20", "2026-03-09", number="C-88", subtotal="40.00", tax="5.20", paid_by="OWNER")
    buy(w, "Birch Studio", "60.00", "2026-05-11", number="B-1", gst=None, paid_by="OWNER")
    buy(w, "Granite Legal LLP", "565.00", "2026-03-15", kind="BILL", number="INV-77", subtotal="500.00", tax="65.00")
    buy(w, "Birchwood Advisory", "565.01", "2026-04-10", kind="BILL", number="A-9", subtotal="500.01", tax="65.00")
    w["laptop_bill"], _ = buy(w, "Maple Computers", "1130.00", "2026-05-02", number="M-300", subtotal="1000.00", tax="130.00", lines=[("Laptop", "1000.00")])
    buy(w, "Elm Print", "226.00", "2026-06-25", kind="BILL", number="E-5", subtotal="200.00", tax="26.00", due_date="2026-07-25")
    sell(w, "Acme Industrial", "11300.00", "2026-06-20", "3001", tax="1300.00", subtotal="10000.00", due_date="2026-07-20")
    run(w, "EXPENSE")
    run(w, "INCOME")
    # the registers
    w["scan"] = paper(w, "computer invoice.pdf")
    w["laptop"] = put(w, "ASSET", source=w["scan"], name="Laptop", category="COMPUTER", how="PURCHASE", acquired="2025-10-15", cost="2400.00", supplier="Northwind", location="Home office", serial="SN-00123456789", tax_class="50", method="STRAIGHT_LINE", life_months="36", residual="240.00")
    w["desk"] = put(w, "ASSET", name="Desk", category="FURNITURE", how="CONTRIBUTION", acquired="2025-07-10", cost="1000.00", tax_class="8", method="DECLINING", rate="20")
    w["printer"] = put(w, "ASSET", name="Printer", category="COMPUTER", how="OWNER_PAID", acquired="2026-01-05", cost="600.00", method="STRAIGHT_LINE", life_months="12")
    put(w, "ASSET", item=w["printer"], reason="Sold to a neighbour", disposed="2026-05-20", disposal="SOLD", proceeds="350.00")
    w["insurance"] = put(w, "DEFERRAL", type="PREPAID", party="Shield Insurance", amount="1200.00", **{"from": "2026-07-01", "to": "2027-06-30", "account": "5200"})
    w["accrual"] = put(w, "DEFERRAL", type="ACCRUED_COST", party="Hydro", amount="620.00", **{"from": "2026-12-01", "to": "2027-01-31"})
    w["gic"] = put(w, "INVESTMENT", source=paper(w, "deposit 1.pdf"), type="GIC", institution="Harbour Bank", name="One year deposit", currency="CAD", bought="2026-01-01", cost="10000.00", rate="3.65", interest="AT_MATURITY", matures="2027-01-01", account="1400")
    w["old gic"] = put(w, "INVESTMENT", source=paper(w, "deposit 2.pdf"), type="GIC", institution="Harbour Bank", name="Deposit of 2025", currency="CAD", bought="2025-03-01", cost="5000.00", rate="4", interest="AT_MATURITY", matures="2026-03-01", sold="2026-03-01", proceeds="5200.00", account="1400")
    w["shares"] = put(w, "INVESTMENT", source=paper(w, "broker 1.pdf"), type="SHARES", institution="Summit Securities", name="Example Corp", holding="Account ending 0042", currency="USD", bought="2025-05-05", quantity="10", cost="1500.00", cost_cad="2040.00", tax_cost="1510.00", value="1800.00", value_day="2026-04-10")
    w["bare shares"] = put(w, "INVESTMENT", type="SHARES", institution="Summit Securities", name="Second Corp", currency="USD", bought="2025-06-05", quantity="2.5", cost="500.00")
    w["on cash"] = put(w, "INVESTMENT", source=paper(w, "deposit 3.pdf"), type="GIC", institution="Lakeside Trust", name="Cashable", currency="CAD", bought="2026-06-01", cost="300.00", account="1010")
    w["loan"] = put(w, "LOAN", source=paper(w, "loan.pdf"), type="LOAN", party="Harbour Bank", currency="CAD", principal="12000.00", start="2026-01-01", rate="6", payment="1000.00", every="MONTH", first_payment="2026-02-01", account="2600")
    w["resolution"] = paper(w, "resolution.pdf")
    w["dividend"] = put(w, "DIVIDEND", source=w["resolution"], declared="2026-05-15", recipient="Sam Example", amount="900.00", shares="100 Common", paid="2026-05-20", designation="NOT_ELIGIBLE")
    w["open dividend"] = put(w, "DIVIDEND", declared="2026-06-15", recipient="Pat Example", amount="400.00")
    w["t5"] = put(w, "SLIP", source=paper(w, "T5 Harbour.pdf", "2025/25-Tax-Form"), type="T5", issuer="Harbour Bank", tax_year="2025", currency="CAD", boxes={"13": "150.00"})
    put(w, "SLIP", type="T5", issuer="Lakeside Trust", tax_year="2025", currency="CAD", boxes={"13": "25.00"})
    paper(w, "T3 unread.pdf", "2025/25-Tax-Form")
    letter = paper(w, "Notice of assessment.pdf", "2026/29-CRA-Notices")
    paper(w, "Letter unread.pdf", "2026/29-CRA-Notices")
    put(w, "CRA", account="INCOME_TAX", what="INSTALMENT", day="2026-03-31", amount="1000.00")
    put(w, "CRA", source=letter, account="INCOME_TAX", what="ASSESSMENT", day="2026-05-15", period_end="2025-12-31", amount="2500.00")
    put(w, "CRA", account="INCOME_TAX", what="PAYMENT", day="2026-06-01", amount="1200.00")
    put(w, "CRA", account="INCOME_TAX", what="BALANCE", day="2026-06-10", amount="350.00")
    put(w, "CRA", account="INCOME_TAX", what="REASSESSMENT", day="2026-06-20", period_end="2025-12-31", amount="2600.00")
    return w


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    return half_year(tmp_path_factory, "reg")


@pytest.mark.req("SHL-001")
@pytest.mark.req("SHL-003")
@pytest.mark.req("SHL-004")
@pytest.mark.req("SHL-011")
def test_what_a_shareholder_owes_has_its_days_to_repay_and_the_oldest_is_repaid_first(rw):
    w = rw
    r = reg(w)
    # 500.00 + 200.00 - 1,700.00 = -1,000.00 (2025-06-01); - 600.00; + 800.00; - 500.00; + 300.00 = -1,000.00
    pat, sam = entry(r, w["pat"])["worked"], entry(r, w["sam"])["worked"]
    assert (pat["opening"], pat["basis"], pat["balance"]) == (50000, "STATED", -100000) and (sam["balance"], sam["owed"]) == (4520, [])
    assert pat["owed"] == [
        {"advanced": "2025-06-01", "amount": 100000, "open": 0, "due": "2026-12-31", "repaid": "2026-06-30"},
        {"advanced": "2026-02-15", "amount": 60000, "open": 50000, "due": "2027-12-31"},
        {"advanced": "2026-03-30", "amount": 50000, "open": 50000, "due": "2027-12-31"}]
    ask = [(p["code"], p["name"], p.get("day"), p.get("due"), p.get("amount"), p.get("since")) for p in r["problems"] if p["code"] in ("LOAN_DUE", "LOAN_LATE", "LOAN_SERIES", "DEEMED_INTEREST")]
    assert ask == [("LOAN_DUE", "Pat Example", "2026-02-15", "2027-12-31", 50000, None), ("LOAN_DUE", "Pat Example", "2026-03-30", "2027-12-31", 50000, "2026-03-20"),
                   ("LOAN_SERIES", "Pat Example", "2026-03-30", "2027-12-31", 50000, "2026-03-20"), ("DEEMED_INTEREST", "Pat Example", None, None, None, None)]
    s = sheets(w, "SHAREHOLDER_ACCOUNTS")
    assert [x[:10] for x in s["Continuity"]] == [["Pat Example", "Shareholder", "2400", "60", -100000, 110000, -110000, -100000, -100000, 0], ["Sam Example", "Spouse", "2410", "40", 0, 4520, 0, 4520, 4520, 0]]
    assert [(x[1], x[2], x[3], x[4], x[5]) for x in s["Owed to the company"]] == [("2025-06-01", 100000, 0, "2026-12-31", "2026-06-30"), ("2026-02-15", 60000, 50000, "2027-12-31", None), ("2026-03-30", 50000, 50000, "2027-12-31", None)]
    text = json.dumps(newest(w, "SHAREHOLDER_ACCOUNTS")[2]).lower()
    assert "is income" not in text and "this report concludes nothing" in text
    assert bad(w, "SHAREHOLDER", name="Third", relation="SHAREHOLDER", account="2400") == ("E-REGISTER-RULE", "account", "ACCOUNT_USED")
    assert bad(w, "SHAREHOLDER", name="Third", relation="SHAREHOLDER", account="2000", percent="1") == ("E-REGISTER-RULE", "percent", "ABOVE_100")


@pytest.mark.req("SHL-011")
def test_the_calendar_shows_the_day_to_repay_and_closes_it_when_the_money_is_back(rw):
    w = rw
    first, calendar = w["early"]
    # on 2026-04-05 200.00 of the first amount were still open
    assert [(x["advanced"], x["open"]) for x in entry(first, w["pat"])["worked"]["owed"]] == [("2025-06-01", 20000), ("2026-02-15", 60000), ("2026-03-30", 50000)]
    d = [x for x in calendar["deadlines"] if x["rule"] == "SHAREHOLDER-LOAN"]
    assert [(x["due"], x["state"]) for x in d] == [("2026-12-31", "OPEN")] and "Pat" not in json.dumps(d) and "200.00" not in json.dumps(d)
    assert d[0]["title"] == "Shareholder loan repayment, advance of 2025-06-01"
    web(w, "calendar_update")
    now = [x for x in web(w, "calendar_list", all=True)["deadlines"] if x["rule"] == "SHAREHOLDER-LOAN"]
    assert [(x["state"], x.get("why")) for x in now] == [("NOT_APPLICABLE", "LOAN_REPAID")]


@pytest.mark.req("SHL-011")
def test_a_loan_that_stays_open_is_reminded_at_90_30_and_7_days(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "loanrem")
    inst = w["inst"]
    at(inst, datetime(2026, 1, 10, 15, tzinfo=UTC))
    gl(w, [Y2025[2]], "2025-01-01", "2025-12-31")
    pat = put(w, "SHAREHOLDER", name="Pat Example", relation="SHAREHOLDER", account="2400", opening="0.00", opening_day="2024-12-31")

    def said(state="OPEN"):
        return [x[0] for x in inst.sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND kind = 'REMINDER' AND code = 'DEADLINE_DUE' AND state = %s AND text LIKE 'Shareholder%%' ORDER BY id", [w["bk"].cid, state])]

    name = "Shareholder loan repayment, advance of 2025-06-01"
    for month, day, text in ((10, 1, None), (10, 2, "in 90 day(s)"), (10, 20, "in 90 day(s)"), (12, 1, "in 30 day(s)"), (12, 24, "in 7 day(s)")):
        at(inst, datetime(2026, month, day, 15, tzinfo=UTC))
        step(inst, "TICK")
        assert said() == ([f"{name} is due on 2026-12-31, {text}."] if text else []), (month, day)
    put(w, "SHAREHOLDER", item=pat, reason="Earlier warning", lead_days=[120, 60])
    assert entry(reg(w), pat)["values"]["lead_days"] == [120, 60]
    at(inst, datetime(2027, 1, 2, 15, tzinfo=UTC))
    assert [(p["code"], p["due"]) for p in reg(w)["problems"] if p["code"].startswith("LOAN")] == [("LOAN_LATE", "2026-12-31")]


@pytest.mark.req("SHL-002")
def test_the_words_of_a_posting_are_a_proposal_and_the_answer_of_the_user_counts(rw):
    w = rw
    m = {x["text"]: x for x in reg(w)["movements"]}
    assert (m["Payroll June Pat"]["hint"], m["Payroll June Pat"]["class"]) == ("SALARY", "UNRESOLVED") and m["Loan to Pat"]["hint"] == "LOAN_ADVANCE" and m["Repayment by Pat"]["hint"] == "LOAN_REPAYMENT"
    assert codes(reg(w), "MOVEMENT_OPEN") == [("MOVEMENT_OPEN", "Pat Example"), ("MOVEMENT_OPEN", "Sam Example")]
    put(w, "MOVEMENT", key=m["Payroll June Pat"]["key"], **{"class": "EXPENSE_REIMBURSEMENT"})
    r = web(w, "register_set", entries=[{"kind": "MOVEMENT", "values": {"key": m["Payroll June Pat"]["key"], "class": "SALARY"}}])["entries"][0]
    assert (r["what"], r["version_no"]) == ("CHANGED", 2)  # a second answer is a new version of the first
    assert next(x for x in reg(w)["movements"] if x["key"] == m["Payroll June Pat"]["key"])["class"] == "SALARY"
    assert next(p["n"] for p in reg(w)["problems"] if p["code"] == "MOVEMENT_OPEN" and p["name"] == "Pat Example") == 3
    assert bad(w, "MOVEMENT", key="0" * 24, **{"class": "SALARY"})[:2] == ("E-NOT-FOUND", "key")
    s = sheets(w, "SHAREHOLDER_ACCOUNTS")
    assert ["Pat Example", "2026-06-30", "Payroll June Pat", 30000, -100000, "Salary", ""] in s["Movements"] and ["Pat Example", "2026-03-20", "Repayment by Pat", 80000, -80000, "Unresolved", "Loan repayment"] in s["Movements"]


@pytest.mark.req("SHL-005")
@pytest.mark.req("SHL-007")
@pytest.mark.req("SHL-009")
def test_a_dividend_is_final_only_with_its_resolution_class_and_designation(rw):
    w = rw
    s = sheets(w, "DIVIDENDS")
    assert s["Dividends"] == [["Sam Example", "2026-05-15", "2026-05-20", "100 Common", 90000, "Not eligible", "Final", "", "resolution.pdf"],
                              ["Pat Example", "2026-06-15", None, None, 40000, "Open", "Not final", "Resolution, Class of shares, Designation", "No document"]]
    assert [x[1] for x in s["Compared"]] == [130000, 90000, 90000, 90000]
    assert codes(reg(w), "DIVIDEND_RESOLUTION", "DIVIDEND_CLASS", "DIVIDEND_DESIGNATION") == [(f"DIVIDEND_{x}", "Pat Example") for x in ("CLASS", "DESIGNATION", "RESOLUTION")]
    assert bad(w, "DIVIDEND", recipient="Pat Example", amount="10.00")[:2] == ("E-REGISTER-FIELD", "declared")
    assert bad(w, "DIVIDEND", recipient="Pat Example", amount="10.00", declared="2026-05-01", paid="2026-04-01") == ("E-REGISTER-RULE", "paid", "END_BEFORE_START")


@pytest.mark.req("SHL-008")
def test_receipts_paid_by_the_owner_are_in_the_account_only_when_posted(rw):
    s = sheets(rw, "OWNER_PAID")
    assert [(x[1], x[3], x[6]) for x in s["Receipts"]] == [("Lakeside Cafe", 4520, "Yes"), ("Birch Studio", 6000, "No")]
    assert entry(reg(rw), rw["sam"])["worked"]["balance"] == 4520


@pytest.mark.req("FA-001")
@pytest.mark.req("FA-002")
@pytest.mark.req("FA-003")
@pytest.mark.req("FA-006")
def test_book_depreciation_by_two_methods_agrees_with_the_hand_calculation(rw):
    w = rw
    s = sheets(w, "FIXED_ASSETS")
    # laptop (2,400.00 - 240.00) / 36 = 60.00 a month: 3 months in 2025, 12 in 2026; printer 600.00 / 12 = 50.00 for January to April
    # desk 20%: 1,000.00 x 20% x 6/12 = 100.00 in 2025, 900.00 x 20% = 180.00 in 2026
    assert s["Continuity"] == [["Computer", 240000, 60000, 60000, 240000, 18000, 92000, 20000, 90000, 150000], ["Furniture", 100000, 0, 0, 100000, 10000, 18000, 0, 28000, 72000]]
    row = next(x for x in s["Register"] if x[0] == "Laptop")
    assert row == ["Laptop", "Computer", "Purchase", "2025-10-15", None, "Northwind", "Home office", "SN-00123456789", "50", None, "Straight line, 36 months", 240000, 72000, 90000, 150000, "computer invoice.pdf"]
    assert s["Disposals"] == [["Printer", "2026-05-20", "Sold", 60000, 20000, 40000, 35000, -5000]]
    assert [(x[1], x[2], x[3], x[4], x[5]) for x in s["Proposed entry"]] == [("Computer", "Depreciation expense", "Accumulated depreciation", 92000, "Proposal for the CPA, not posted"), ("Furniture", "Depreciation expense", "Accumulated depreciation", 18000, "Proposal for the CPA, not posted")]
    # every month of the life added up is the cost less the residual value, and never more
    life = w["inst"].sql("SELECT tfai_register_taken(%s, content, d::date) FROM tfai_register_entry, unnest('{2025-12-31,2026-12-31,2027-12-31,2028-09-30,2030-12-31}'::date[]) d WHERE item_id = %s ORDER BY d", [w["bk"].cid, w["laptop"]])
    assert [x[0] for x in life] == [18000, 90000, 162000, 216000, 216000]
    assert bad(w, "ASSET", name="Chair", category="FURNITURE", acquired="2026-01-01", cost="100.00")[:2] == ("E-REGISTER-FIELD", "how")
    assert bad(w, "ASSET", name="Chair", category="FURNITURE", how="PURCHASE", acquired="2026-01-01", cost="100.00", method="STRAIGHT_LINE") == ("E-REGISTER-RULE", "life_months", "METHOD_NEEDS")


@pytest.mark.req("FA-004")
@pytest.mark.req("FA-008")
def test_a_change_is_a_new_version_with_its_reason_and_nothing_is_overwritten(rw):
    w = rw
    assert bad(w, "ASSET", name="Lamp", category="FURNITURE", how="PURCHASE", acquired="2026-03-01", cost="80.00", disposed="2026-02-01", disposal="LOST") == ("E-REGISTER-RULE", "disposed", "BEFORE_ACQUIRED")
    lamp = put(w, "ASSET", name="Lamp", category="FURNITURE", how="PURCHASE", acquired="2025-03-01", cost="80.00", method="NONE", disposed="2025-12-01", disposal="LOST")
    assert refused(w, "register_set", entries=[{"item_id": lamp, "values": {"cost": "90.00"}}]) == ("E-INPUT-TEXT", "reason")
    put(w, "ASSET", item=lamp, reason="The invoice says 90", cost="90.00")
    again = web(w, "register_set", entries=[{"item_id": lamp, "values": {"cost": "90.00"}, "reason": "again"}])
    assert (again["recorded"], again["entries"][0]["what"], again["entries"][0]["version_no"]) == (0, "UNCHANGED", 2)
    assert refused(w, "register_set", entries=[{"item_id": lamp, "withdraw": True}]) == ("E-INPUT-TEXT", "reason")
    web(w, "register_set", entries=[{"item_id": lamp, "withdraw": True, "reason": "Entered twice"}])
    assert all(e["item_id"] != lamp for e in reg(w)["entries"])
    rows = w["inst"].sql("SELECT version_no, state, content ->> 'cost', reason FROM tfai_register_entry WHERE item_id = %s ORDER BY 1", [lamp])
    assert rows == [(1, "ACTIVE", "8000", "Entered by the user"), (2, "ACTIVE", "9000", "The invoice says 90"), (3, "WITHDRAWN", "9000", "Entered twice")]


@pytest.mark.req("FA-005")
def test_a_purchase_on_an_asset_account_without_an_entry_is_listed(rw):
    w = rw
    assert [(p["name"], p["amount"], p["day"]) for p in reg(w)["problems"] if p["code"] == "ASSET_NOT_REGISTERED"] == [("Maple Computers", 100000, "2026-05-02")]
    assert [x[:4] for x in sheets(w, "FIXED_ASSETS")["Not in the register"]] == [["2026-05-02", "Maple Computers", "M-300", 100000]]
    item = put(w, "ASSET", source=w["laptop_bill"], name="Second laptop", category="COMPUTER", how="PURCHASE", acquired="2026-05-02", cost="950.00", account="1500", method="NONE")
    r = reg(w)
    assert codes(r, "ASSET_NOT_REGISTERED") == [] and [(p["name"], p["amount"], p["other"]) for p in r["problems"] if p["code"] == "ACCOUNT_DIFFERS" and p["kind"] == "ASSET"] == [("1500", 95000, 100000)]
    put(w, "ASSET", item=item, reason="Cost as on the invoice", cost="1000.00")
    assert [p for p in reg(w)["problems"] if p["code"] == "ACCOUNT_DIFFERS" and p["kind"] == "ASSET"] == []
    web(w, "register_set", entries=[{"item_id": item, "withdraw": True, "reason": "Back to the start"}])


@pytest.mark.req("FA-003")
def test_prepaid_and_accrued_amounts_are_split_by_days(rw):
    s = sheets(rw, "DEFERRALS")
    # 184 of 365 days: 1,200.00 x 184 / 365 = 604.93; 31 of 62 days: 310.00
    assert {x[1]: x[6:10] for x in s["Split"]} == {"Shield Insurance": [120000, 0, 60493, 59507], "Hydro": [62000, 0, 31000, 31000]}
    assert sorted(x[1:5] for x in s["Proposed entries"]) == [["Hydro", "The cost account", "Accrued liabilities", 31000], ["Shield Insurance", "Prepaid expenses", "5200", 59507]]


@pytest.mark.req("INV-001")
@pytest.mark.req("INV-002")
@pytest.mark.req("INV-003")
@pytest.mark.req("INV-005")
@pytest.mark.req("INV-006")
@pytest.mark.req("INV-008")
@pytest.mark.req("INV-010")
@pytest.mark.req("INV-011")
@pytest.mark.req("INV-012")
def test_investments_keep_cost_tax_cost_and_value_apart(rw):
    w = rw
    s = sheets(w, "INVESTMENTS")
    h = {x[1]: x for x in s["Holdings"]}
    assert set(h) == {"One year deposit", "Example Corp", "Second Corp", "Cashable"}
    assert h["Example Corp"][6:14] == ["10", 150000, 204000, 151000, 180000, "2026-04-10", 30000, None] and h["Example Corp"][16] == "Old value"
    assert h["Second Corp"][8] is None and h["Second Corp"][16] == "No value in CAD, not in the total; No value stated" and h["Second Corp"][17] == "No document"
    assert [(x[0], x[2], x[3], x[4]) for x in s["By currency"]] == [("CAD", 2, 1030000, 1030000), ("USD", 2, 200000, 204000)]
    assert s["Sold or matured"] == [["Harbour Bank", "Deposit of 2025", "CAD", "2026-03-01", 520000, 500000, 20000, 20000, ""]]
    # 10,000.00 x 3.65% x 190 / 365 = 190.00
    assert s["Interest not yet received"] == [["Harbour Bank", "One year deposit", "CAD", "2026-01-01", 190, 19000, "For the CPA: does this interest belong to the year"]]
    assert next(x for x in s["Ledger compared"] if x[0] == "1400")[1:4] == [1000000, 1000000, 0]
    want = {("INVESTMENT_ACCRUED", "Harbour Bank, One year deposit"), ("INVESTMENT_OLD_VALUE", "Summit Securities, Example Corp"), ("INVESTMENT_NO_CAD", "Summit Securities, Second Corp"),
            ("INVESTMENT_NO_EVIDENCE", "Summit Securities, Second Corp"), ("INVESTMENT_ON_CASH", "Lakeside Trust, Cashable")}
    assert {c for c in codes(reg(w)) if c[0].startswith("INVESTMENT_")} == want
    assert bad(w, "INVESTMENT", type="GIC", institution="Harbour Bank", name="X", currency="CAD", bought="2026-01-01", cost="1.00", proceeds="2.00") == ("E-REGISTER-RULE", "sold", "PAIR")
    # a full account number is masked, never kept
    item = put(w, "INVESTMENT", type="SAVINGS", institution="Harbour Bank", name="Savings", holding="Account 123456789012", currency="CAD", bought="2026-01-01", cost="1.00")
    assert "123456789012" not in json.dumps(entry(reg(w), item))
    web(w, "register_set", entries=[{"item_id": item, "withdraw": True, "reason": "Only a test"}])


@pytest.mark.req("INV-003")
@pytest.mark.req("TAX-012")
def test_slips_bank_and_ledger_stand_side_by_side_and_files_without_an_entry_are_listed(rw):
    w = rw
    r = reg(w, 2025)
    assert codes(r, "INCOME_NO_SLIP", "SLIP_NO_INCOME") == [("INCOME_NO_SLIP", "Summit Securities"), ("SLIP_NO_INCOME", "Lakeside Trust")]
    assert [(p["amount"], p["other"]) for p in r["problems"] if p["code"] == "INCOME_DIFFERS"] == [(17500, 19000)]
    assert codes(r, "SLIP_FILE", "CRA_FILE") == [("CRA_FILE", "Letter unread.pdf"), ("SLIP_FILE", "T3 unread.pdf")]
    s = sheets(w, "INVESTMENTS", 2025)
    assert [x[4] for x in s["Income compared"] if x[1] == "Total"] == [17500, 19000, 19000]
    assert bad(w, "SLIP", type="T5", issuer="X", tax_year="2025", currency="CAD", boxes={"99": "1.00"})[:2] == ("E-INPUT", "boxes")
    assert bad(w, "SLIP", type="T5", issuer="X", tax_year="2027", currency="CAD", boxes={"13": "1.00"}) == ("E-REGISTER-RULE", "tax_year", "YEAR_NOT_ENDED")


@pytest.mark.req("INV-002")
def test_a_loan_is_split_into_interest_and_principal_and_the_balance_of_the_lender_wins(rw):
    w = rw
    s = sheets(w, "LOANS")
    first = [x[2:8] for x in s["Schedule"]][:6]
    assert first == [[1, "2026-02-01", 100000, 6000, 94000, 1106000], [2, "2026-03-01", 100000, 5530, 94470, 1011530], [3, "2026-04-01", 100000, 5058, 94942, 916588],
                     [4, "2026-05-01", 100000, 4583, 95417, 821171], [5, "2026-06-01", 100000, 4106, 95894, 725277], [6, "2026-07-01", 100000, 3626, 96374, 628903]]
    assert s["Schedule"][-1][7] == 0
    put(w, "LOAN", item=w["loan"], reason="Statement of the lender", balance="7250.00", balance_day="2026-06-15")
    assert [x for x in sheets(w, "LOANS")["Schedule"] if x[2] == 6][0][3:8] == ["2026-07-01", 100000, 3625, 96375, 628625]
    assert bad(w, "LOAN", type="LOAN", party="X", currency="CAD", principal="1000000.00", start="2026-01-01", rate="12", payment="100.00", every="MONTH", first_payment="2026-02-01") == ("E-REGISTER-RULE", "payment", "PAYMENT_TOO_SMALL")


@pytest.mark.req("TAX-004")
@pytest.mark.req("TAX-024")
def test_the_three_accounts_with_the_cra_are_in_one_report(rw):
    s = sheets(rw, "CRA_ACCOUNTS")
    rows = {x[0]: x[1:] for x in s["Summary"]}
    # -1,000.00 + 2,500.00 - 1,200.00 = 300.00 on 2026-06-10, stated 350.00; the reassessment adds 100.00
    assert rows["Corporate income tax"] == [0, 260000, -220000, 40000, 35000, "2026-06-10", -5000, "Differs"]
    assert rows["Payroll deductions"][-1] == "No data"
    assert [(x[1], x[2], x[4], x[5], x[6]) for x in s["Movements"] if x[0] == "Corporate income tax"] == [("2026-03-31", "Instalment", -100000, -100000, None), ("2026-05-15", "Assessment", 250000, 150000, None),
        ("2026-06-01", "Payment", -120000, 30000, None), ("2026-06-10", "Balance", 0, 30000, 35000), ("2026-06-20", "Reassessment", 10000, 40000, None)]
    assert [x[1] for x in s["Letters without an entry"]] == ["Letter unread.pdf"]
    assert [(p["kind"], p["amount"], p["other"]) for p in reg(rw)["problems"] if p["code"] == "CRA_DIFFERS"] == [("INCOME_TAX", 30000, 35000)]
    assert bad(rw, "CRA", account="PAYROLL", what="INSTALMENT", day="2026-01-01", amount="1.00") == ("E-REGISTER-RULE", "what", "REMITTANCE_ELSEWHERE")


@pytest.mark.req("TAX-020")
def test_a_supplier_paid_more_than_500_is_asked_once_and_an_answer_closes_it(rw):
    w = rw
    assert [(p["name"], p["year"], p["amount"]) for p in reg(w)["problems"] if p["code"] == "PAYEE_OPEN"] == [("Birchwood Advisory", 2026, 50001)]
    put(w, "PAYEE", name="Birchwood Advisory", t4a="NO")
    assert codes(reg(w), "PAYEE_OPEN") == []
    s = sheets(w, "PARTIES")
    assert s["T4A question"] == [["2026", "Birchwood Advisory", 1, 50001, "No"]] and s["Customers"] == [["Acme Industrial", 1, 1000000, 130000, 1130000, 1130000, "100", "More than a quarter of the total"]]


@pytest.mark.req("PAY-008")
def test_recurring_payments_change_and_stop(rw):
    rows = sheets(rw, "RECURRING_PAYMENTS")["Recurring payments"]
    assert rows == [["NIMBUS HOSTING", "Every month", "Chequing", 6, 12200, "2026-06-05", 2200, 2000, 200, "2026-07-05", "The amount changed"],
                    ["OAKLINE FITNESS", "Every month", "Chequing", 3, 15000, "2026-03-12", 5000, 5000, 0, None, "Stopped: expected on 2026-04-12 and not found"]]


@pytest.mark.req("TAX-024")
def test_the_results_by_month_and_the_reconciliation_say_what_is_not_known(rw):
    w = rw
    s = sheets(w, "MONTHLY_RESULTS")
    m = {x[0]: x[1:] for x in s["By month"]}
    assert m["2026-03"][:3] == [20000, 54260, -34260] and m["2026-06"][:3] == [1000000, 30000, 970000] and m["2026-06"][6] == int(w["chequing"] * 100)
    assert m["2026-08"][0] is None  # no export: nothing is filled in
    s = sheets(w, "RECONCILIATION_SUMMARY")
    assert [x[0] for x in s["By account"]] == ["Chequing", "Corporate card"] and {x[8] for x in s["By month"]} == {"No statement", "Not reconciled"}


@pytest.mark.req("TAX-024")
def test_the_cash_of_13_weeks_is_added_up_by_hand(rw):
    w = rw
    web(w, "output_request", report="CASH_FORECAST", fiscal_year=Y)
    s = newest(w, "CASH_FORECAST")[3]
    assert len(s["By week"]) == 13 and s["By week"][0][1:3] == ["2026-07-10", "2026-07-16"] and s["By week"][-1][2] == "2026-10-08"
    # the statement ends on 2026-06-30: what was due from 2026-07-01 to 2026-07-09 is not in its balance and stands in the first week
    loan, host = ("Loan or lease", "Harbour Bank", None, 100000), ("Recurring payment", "NIMBUS HOSTING", None, 2200)
    since = "Due since the last statement; not seen on one yet"
    assert [tuple(x[1:]) for x in s["What is in it"]] == [
        ("2026-07-10", *loan, since), ("2026-07-10", *host, since), ("2026-07-17", "Corporate income tax", None, None, 40000, ""), ("2026-07-20", "Invoice you issued", "Acme Industrial", 1130000, None, ""),
        ("2026-07-24", "Balance of the card", "Corporate card", None, 7500, ""), ("2026-07-25", "Bill to pay", "Elm Print", None, 22600, ""), ("2026-08-01", *loan, ""), ("2026-08-05", *host, ""),
        ("2026-09-01", *loan, ""), ("2026-09-05", *host, ""), ("2026-10-01", *loan, ""), ("2026-10-05", *host, "")]
    # 4,957.99 at the start; out 1,022.00 at once, 400.00, 301.00 and three times 1,022.00; in 11,300.00
    assert (w["chequing"], s["Start"]) == (D("4957.99"), [["Chequing", "2026-06-30", 495799]])
    assert [x[5] for x in s["By week"]] == [393599, 1483599, 1453499, 1351299, 1351299, 1351299, 1351299, 1251299, 1249099, 1249099, 1249099, 1149099, 1146899]
    assert {x[0][:22]: x[1] for x in s["Assumptions"]} == {"The balance of a card ": 1, "Payments due between t": 2, "The balance of the cor": 1}


@pytest.mark.req("TAX-024")
def test_the_forecast_counts_nothing_twice_and_loses_nothing(tmp_path_factory, bootstrapped):
    """An old account, a card paid since its statement, a loan at a bank that also takes a fee, a bill for one of many rents, a disputed invoice."""
    w = made(tmp_path_factory, "regcash")
    inst, bk = w["inst"], w["bk"]
    at(inst, TODAY)
    savings = new_account(bk, "3344", kind="BANK", name="Savings")
    csv_import(bk, savings, "2025-12-01", "2025-12-31", [("2025-12-31", "INTEREST", "1.00")], "99.00", "100.00")
    months = [(f"2026-{m:02d}-01", "HARBOUR BANK LOAN", "-500.00") for m in range(2, 7)] + [(f"2026-{m:02d}-15", "HARBOUR BANK FEE", "-12.00") for m in range(1, 7)] + [(f"2026-{m:02d}-01", "GREENFIELD PROPERTIES", "-2000.00") for m in range(1, 7)] + [(f"2026-{m:02d}-20", "SUMMIT EQUIPMENT", "-565.00") for m in range(1, 7)]
    lines = sorted(months + [("2026-06-28", "ONLINE PAYMENT CREDIT CARD", "-1850.00")])
    end = D("30000.00") + sum(D(a) for _, _, a in lines)
    csv_import(bk, bk.acct, "2026-01-01", "2026-06-30", lines, "30000.00", str(end))
    csv_import(bk, w["card"], "2026-05-16", "2026-06-15", [("2026-06-02", "OFFICE DEPOT 0042", "-1850.00")], "0.00", "1850.00")
    buy(w, "Greenfield Properties", "2000.00", "2026-07-01", kind="BILL", number="GP-7", gst=None, due_date="2026-07-31")
    buy(w, "Greenfield Properties", "50.00", "2026-07-02", kind="BILL", number="GP-8", gst=None, due_date="2026-07-30")  # a repair: it stands for no rent
    sell(w, "Acme Industrial", "11300.00", "2026-05-20", "3001", tax="1300.00", subtotal="10000.00", due_date="2026-07-20")
    run(w, "EXPENSE")
    run(w, "INCOME")
    doc = full(w, "INCOME")["documents"][0]["id"]
    web(w, "invoice_answer", side="INCOME", fiscal_year=Y, answers=[{"subject": "DOC:" + doc, "question": "STATUS", "answer": "DISPUTED", "reason": "Hours not agreed"}])
    put(w, "LOAN", type="LOAN", party="Harbour Bank", currency="CAD", principal="20000.00", start="2026-01-01", rate="6", payment="500.00", every="MONTH", first_payment="2026-02-01")
    put(w, "LOAN", type="CREDIT_LINE", party="Greenfield Credit", currency="CAD", principal="5000.00", start="2026-01-01")
    put(w, "LOAN", type="LEASE", party="Summit Leasing", currency="USD", principal="40000.00", start="2026-01-01", payment="500.00", every="MONTH", first_payment="2026-01-31")
    put(w, "LOAN", type="LEASE", party="Summit Equipment", currency="CAD", principal="12000.00", start="2026-01-01", payment="500.00", every="MONTH", first_payment="2026-01-20")  # the bank takes 565.00, with HST
    s = sheets(w, "CASH_FORECAST")
    assert [(x[1], x[2], x[3], x[5]) for x in s["What is in it"]] == [
        ("2026-07-10", "Loan or lease", "Harbour Bank", 50000), ("2026-07-15", "Recurring payment", "HARBOUR BANK", 1200), ("2026-07-20", "Loan or lease", "Summit Equipment", 50000), ("2026-07-30", "Bill to pay", "Greenfield Properties", 5000), ("2026-07-31", "Bill to pay", "Greenfield Properties", 200000),
        ("2026-08-01", "Loan or lease", "Harbour Bank", 50000), ("2026-08-01", "Recurring payment", "GREENFIELD PROPERTIES", 200000), ("2026-08-15", "Recurring payment", "HARBOUR BANK", 1200), ("2026-08-20", "Loan or lease", "Summit Equipment", 50000),
        ("2026-09-01", "Loan or lease", "Harbour Bank", 50000), ("2026-09-01", "Recurring payment", "GREENFIELD PROPERTIES", 200000), ("2026-09-15", "Recurring payment", "HARBOUR BANK", 1200), ("2026-09-20", "Loan or lease", "Summit Equipment", 50000),
        ("2026-10-01", "Loan or lease", "Harbour Bank", 50000), ("2026-10-01", "Recurring payment", "GREENFIELD PROPERTIES", 200000)]
    # 10,188.00 + 100.00 at the start; out four times 500.00 and 2,000.00, three times 12.00 and 500.00, and 50.00
    assert end == D("10188.00") and s["By week"][-1][5] == 1028800 - 4 * 250000 - 3 * 51200 - 5000
    assert {x[0][:22]: x[1] for x in s["Assumptions"]} == {"The last statement of ": 1, "Loans in another curre": 1, "Payments due between t": 1, "Disputed invoices are ": 1, "A payment to a card af": 1, "A lease without a rate": 1}
    # a disputed invoice is still open; a lease without a rate shows its payments and no split of them
    assert [x[5] for x in sheets(w, "PARTIES")["Customers"]] == [1130000]
    lease = next(x for x in sheets(w, "LOANS")["Loans"] if x[1] == "Summit Leasing")
    assert lease[6:12] == [0, None, None, 600000, None, 600000]
    over = {"type": "LEASE", "principal": 1200000, "payment": 100000, "every": "MONTH", "first_payment": "2024-01-01"}  # it ends with a balance of zero or with its number of payments
    ends = [inst.sql("SELECT max(day)::text FROM tfai_register_schedule(%s::jsonb, '2026-12-31')", [json.dumps({**over, **x})])[0][0] for x in ({}, {"balance": 0, "balance_day": "2026-06-15"}, {"payments": 12})]
    assert ends == ["2026-12-01", "2026-06-01", "2024-12-01"]


@pytest.mark.req("TAX-004")
def test_foreign_amounts_have_a_rate_with_its_day_and_a_missing_rate_is_listed(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "regfx")
    inst, bk = w["inst"], w["bk"]
    at(inst, TODAY)
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Accounts", rules={"tolerances": {}, "ledger_accounts": {bk.acct: "1010", w["card"]: "2100"}, "fx_rates": []})
    inst.bank_rates(("USD", "2026-04-10", "1.3600"))
    usd = new_account(bk, "7788", kind="BANK", name="US account", currency="USD")
    csv_import(bk, usd, "2026-01-01", "2026-06-30", [("2026-04-11", "SATURDAY FEE", "-10.00"), ("2026-05-12", "WIRE FEE", "-15.00"),
                                                                 ("2026-04-12", "TIDEWATER STUDIO", "-500.00"), ("2026-04-13", "TIDEWATER STUDIO", "-500.00"), ("2026-04-13", "FJORD FJ-2001", "-100.00")], "2000.00", "875.00")
    csv_import(bk, w["card"], "2026-01-01", "2026-06-30", [("2026-04-12", "CLOUDLINE.EXAMPLE", "-137.50")], "0.00", "137.50")
    buy(w, "Cloudline Inc", "100.00", "2026-04-11", number="CL-9", gst=None, currency="USD")
    buy(w, "Tidewater Studio", "1000.00", "2026-04-10", kind="BILL", number="TS-4400", gst=None, currency="USD")
    buy(w, "Fjord Services", "1000.00", "2026-04-10", kind="BILL", number="FJ-2001", gst=None, currency="USD")
    buy(w, "Rheinland GmbH", "80.00", "2026-05-11", number="RH-1", gst=None, currency="EUR")
    run(w, "EXPENSE")
    s = sheets(w, "FOREIGN_CURRENCY")
    # Saturday takes the rate of Friday 2026-04-10: 10.00 x 1.36 = 13.60; the card settled 137.50 for 136.00
    lines = {x[2]: x for x in s["Statement lines"]}
    assert lines["SATURDAY FEE"] == ["2026-04-11", "US account", "SATURDAY FEE", "Out", "USD", "10.00", "1.36", "2026-04-10", "Bank of Canada", 1360]
    assert lines["WIRE FEE"] == ["2026-05-12", "US account", "WIRE FEE", "Out", "USD", "15.00", "1.36", "2026-04-10", "Bank of Canada. Old rate: more than seven days before this day", 2040] and len(s["Statement lines"]) == 5
    # two payments of 500.00 settle 1,000.00 once: 1,360.00, no difference; an invoice paid in part has no difference yet
    assert {x[3]: x[4:10] for x in s["Invoices"]} == {"CL-9": ["USD", "100.00", "1.36", 13600, 13750, 150], "TS-4400": ["USD", "1000.00", "1.36", 136000, 136000, 0], "FJ-2001": ["USD", "1000.00", "1.36", 136000, None, None],
                                                      "RH-1": ["EUR", "80.00", None, None, None, None]}
    # the question about a T4A takes what was paid: 1,360.00 to the one, 136.00 to the other
    assert [(p["name"], p["amount"]) for p in reg(w)["problems"] if p["code"] == "PAYEE_OPEN"] == [("Tidewater Studio", 136000)]
    assert s["Without a rate"] == [["2026-05-11", "Rheinland GmbH RH-1", "EUR", "80.00"]]


def test_the_tools_stay_inside_their_company_and_the_user_confirms_a_batch_of_the_host(rw):
    w = rw
    r = w["inst"].call(w["bk"].owner, "register_set", company_id=w["bk"].cid, entries=[{"kind": "PAYEE", "values": {"name": "Host Ltd", "t4a": "YES"}}])
    assert r["ok"] and r.get("decision_id") and w["inst"].sql("SELECT count(*) FROM tfai_register_entry WHERE content ->> 'name' = 'Host Ltd'") == [(0,)]
    other = Books(w["inst"], "OTH")
    mine = w["inst"].web_call(other.owner, "register_list", company_id=other.cid)
    assert mine["ok"] and mine["entries"] == [] and mine["files"] == []
    for args in ({"entries": []}, {"entries": [{"kind": "NOTE", "values": {}}]}, {"entries": [{"kind": "PAYEE", "values": {"name": "X", "t4a": "YES", "extra": 1}}]}, {"entries": [{"kind": "PAYEE", "values": "x"}]}, {"entries": [1]}):
        assert refused(w, "register_set", **args)[0] == "E-INPUT", args
    assert refused(w, "register_set", entries=[{"kind": "PAYEE", "values": {"name": "SIN 046 454 286", "t4a": "YES"}}]) == ("E-INPUT-PRIVATE", "name")
    assert refused(w, "register_set", entries=[{"item_id": str(uuid.uuid4()), "values": {"cost": "1.00"}, "reason": "none"}]) == ("E-NOT-FOUND", "item_id")
    log = [x[0] for x in w["inst"].sql("SELECT text FROM tfai_event_log WHERE company_id = %s AND code = 'REGISTERS_SET' ORDER BY id LIMIT 1", [w["bk"].cid])]
    assert log == ["Registers: 1 entries recorded (shareholder 1)."]


def test_the_migration_is_reversible_and_history_stops_it(rw, tmp_path_factory, bootstrapped):
    rw["inst"].forget_marks()
    with pytest.raises(AssertionError, match="E-REGISTER-HISTORY"):
        rw["inst"].manage("migrate", "--database", "operator", "banking", "0041_calendar")
    inst = world(tmp_path_factory, "regrev")
    now, functions = _head(inst), _functions(inst)
    inst.manage("migrate", "--database", "operator", "banking", "0041_calendar")
    assert _head(inst) == 55
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert _head(inst) == now == 78 and _functions(inst) == functions
