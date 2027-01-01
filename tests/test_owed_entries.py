# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7: each event gets its entry in the same step and only once; an approved pay run and a filed GST/HST return book themselves, and the bank lines
that pay them are found, offered and booked against what is owed (banking 0068: owed_run.sql, with settle_run.sql, settle_act.sql and post_run.sql; R-265 and R-266;
criteria 14.14 to 14.18). The pages have their tests in worker/test/entry.test.mjs, payroll.test.mjs and gst.test.mjs. Every name, number and amount is made up; every
expected value is worked out here by hand. The deductions of a pay slip have their own tests against the tables of the CRA; here they are taken from the pay slip, and
the entry and the sums are worked out from them."""
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from datetime import date, timedelta
from decimal import Decimal as D

import pytest

from .b19_world import Books
from .test_bill_papers import OWED, WAIT, acc, firm, hand, read, share
from .test_invoice_review import press, pressed_no
from .test_ledger_book import bank
from .test_payroll_fiscal import STAFF
from .test_sale_papers import (
    NOW,
    count,
    customer,
    entry,
    invoice,
    leave,
    own_year,
    ready,
    row,
)
from .test_sale_papers import act as sale_act
from .test_sale_papers import seen as sale_seen
from .test_settle_papers import (
    OFF,
    balance,
    confirm,
    given,
    last,
    line,
    money,
    offers,
    settle,
    stand,
    tell,
    waiting,
)
from .test_trade_records import add, call
from .test_transactions import STAFF_OWNER, act, did, enter, missing, no, part, rec, use
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp14_payroll import approval, approve, do, host, remit
from .test_wp14_payroll import no as refused
from .test_wp14_payroll import one as run
from .test_wp15_registers import made, put
from .test_wp18_gst import QUICK, lines

JUNE = {"frequency": "MONTHLY", "start_date": "2026-06-01", "end_date": "2026-06-30", "pay_date": "2026-06-30"}
CRA = "RECEIVER GENERAL PAYROLL"
HELD, EMPLOYER = ("cpp", "cpp2", "ei", "tax"), ("employer_cpp", "employer_cpp2", "employer_ei")
DEDUCTIONS, WAGES = "Payroll deductions owed", "Wages owed"


@pytest.fixture(scope="module")
def owe(tmp_path_factory, bootstrapped):
    """A company registered for the GST/HST whose books of 2026 are kept here; every test works in a company of its own, because an offer looks at everything a company owes."""
    w = made(tmp_path_factory, "owe", ledger=False, accept=False)
    w["inst"].as_delivered()
    at(w["inst"], NOW)
    web(w, "invoice_series_set", expense="P", income="Tam")
    own_year(w)
    w["name"] = "CO-INV Synthetic"
    return w


def staff(w, *people):
    """Employees with a monthly salary of 4,000.00 from 1 June and the vacation pay in every pay, unless something else is said; the company as the payroll tests name it."""
    w["co"] = co = {"owner": w["bk"].owner, "cid": w["bk"].cid}
    for name, more in zip(("Synthetic One", "Synthetic Two"), people, strict=False):
        do(w, co, "employee_set", **{**STAFF, "name": name, "start_date": "2026-06-01", "effective_from": "2026-06-01", **more})
    do(w, co, "payroll_rates_confirm", pack="T4127-122")
    return co


def drafted(w, p=JUNE):
    """A pay run with eight hours for every working day, calculated and not yet approved."""
    period = do(w, w["co"], "payroll_period_open", **p)["period_id"]
    a, b = (date.fromisoformat(p[k]) for k in ("start_date", "end_date"))
    days = [a + timedelta(days=i) for i in range((b - a).days + 1)]
    for t in run(w, w["co"], period)["timesheets"]:
        do(w, w["co"], "timesheet_record", timesheet_id=t["timesheet_id"], rows=[{"date": d.isoformat(), **({"regular": "8.00"} if d.weekday() < 5 else {})} for d in days], reason="Read from the signed paper")
    do(w, w["co"], "payroll_calculate", period_id=period)
    return period


def paid(w, p=JUNE):
    """The same, approved by a person; the id of the period and the number of its entry."""
    period = drafted(w, p)
    return period, approve(w, w["co"], period).get("entry_no")


def cents(x):
    return int(D(x or "0") * 100)


def text(minor):
    return f"{D(minor) / 100:.2f}"


def nets(w, period):
    return [cents(x["figures"]["net"]) for x in sorted(run(w, w["co"], period)["lines"], key=lambda x: x["employee_code"])]


def wages(w, period, more=0):
    """The lines of the entry of a pay run, worked out from its pay slips; more: the vacation pay that is owed and not paid yet."""
    f = {k: sum(cents(x["figures"].get(k)) for x in run(w, w["co"], period)["lines"]) for k in ("gross", "net", *HELD, *EMPLOYER)}
    held, own = (sum(f[k] for k in z) for z in (HELD, EMPLOYER))
    assert f["gross"] - held == f["net"] and held > 0 and own > 0
    return f["gross"], [("Wages", f["gross"] + more, 0, None), ("Benefits", own, 0, None), *([("Vacation pay owed", 0, more, None)] if more else []), (DEDUCTIONS, 0, held + own, None), (WAGES, 0, f["net"], None)]


def july(w, *rows, opening="20000.00"):
    """The statement of the first days of July: (day, text, cents)."""
    return bank(w, "2026-07-01", "2026-07-09", [(f"2026-07-{d:02d}", says, text(x)) for d, says, x in rows], opening)


def filed(w, period="2026-06-30", **more):
    """A return as a person records it: what was filed, and when."""
    return web(w, "gst_record", entries=[{"kind": "FILED", "period_end": period, "day": "2026-07-08", **more}])["entries"][0]


def quick(w):
    """10,000.00 and 1,300.00 HST in the second quarter under the Quick Method. Services of Ontario: 8.8 percent of 11,300.00 are 994.40, less one percent of the first 30,000.00 of the year, 113.00."""
    web(w, "gst_method_set", **{**QUICK, "category": "SERVICES"})
    leave(w, invoice(w, customer(w, "Eighteen Works Ltd."), row("Design", "10000.00"), date="2026-05-04"))
    g = web(w, "gst_prepare", period_end="2026-06-30")
    assert lines(g, "101", "109") == (1130000, 88140)
    return g


def events(w, kind):
    return [(e.get("period_end"), e["day"], e["amount_minor"], e.get("line_id"), e.get("entry_no")) for e in web(w, "gst_list", fiscal_year=2026)["events"] if e["kind"] == kind]


@contextmanager
def refusing(w):
    """The books refuse every entry, whatever asks for it: a fault that no page can see before."""
    w["inst"].sql("CREATE FUNCTION public.tfai_test_stop() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'E-ENTRY-UNBALANCED' USING ERRCODE = 'TFA01', DETAIL = '{\"reason\": \"LINES\"}'; END $$; "
                  "CREATE TRIGGER tfai_test_stop BEFORE INSERT ON public.tfai_entry FOR EACH ROW EXECUTE FUNCTION public.tfai_test_stop()")
    try:
        yield
    finally:
        w["inst"].sql("DROP TRIGGER tfai_test_stop ON public.tfai_entry; DROP FUNCTION public.tfai_test_stop()")


# ---------------------------------------------------------------- 1. the event and its entry are one step (R-265)
# 14.14, the events of sales, purchases and the bank
def test_each_event_writes_exactly_its_lines_with_its_source_and_its_person(owe):
    w = firm(owe, "OWA")
    c, s = customer(w, "Fourteen Works Ltd."), add(w, "SUPPLIER", "Fourteen Prints")
    who = "SHAREHOLDER:" + put(w, "SHAREHOLDER", name="Pat Birch", relation="SHAREHOLDER", account=STAFF_OWNER)
    done = []

    def holds(number, what, *want):
        """Exactly one new entry, and it has these lines, its source and the person."""
        assert number == max([0, *done]) + 1 and w["inst"].sql("SELECT count(*), max(entry_no) FROM tfai_entry WHERE company_id = %s", [w["bk"].cid]) == [(number, number)]
        assert sorted(entry(w, number), key=str) == sorted(want, key=str)
        z = rec(w, number)
        assert z["by"] and (z.get("owner", {}).get("what"), bool(z["proofs"])) == what, z
        done.append(number)

    def sold(**more):
        r = leave(w, invoice(w, c, row("Work", "1000.00"), date="2026-04-15", **more))
        return r, sale_seen(w, r)["entry_no"]

    def received(r, amount, part_of=None):
        return settle(w, "PAYMENT", {"customer": c["id"], "day": "2026-05-10", "account": money(w), "amount": amount, "shares": given((r, part_of or amount))})["entry_no"]

    a, n = sold()
    holds(n, ("SALE", False), ("Customers owe us", 113000, 0, None), ("Sales and services", 0, 100000, None), ("HST", 0, 13000, "HST_ON"))
    b, n = sold(discount="10")
    holds(n, ("SALE", False), ("Customers owe us", 101700, 0, None), ("Sales and services", 0, 100000, None), ("Discounts given", 10000, 0, None), ("HST", 0, 11700, "HST_ON"))
    holds(received(a, "565.00"), ("PAYMENT", False), ("Chequing", 56500, 0, None), ("Customers owe us", 0, 56500, None))
    holds(received(a, "600.00", "565.00"), ("PAYMENT", False), ("Chequing", 60000, 0, None), ("Customers owe us", 0, 56500, None), ("Customer deposits and credits", 0, 3500, None))
    d, n = sold()
    holds(n, ("SALE", False), ("Customers owe us", 113000, 0, None), ("Sales and services", 0, 100000, None), ("HST", 0, 13000, "HST_ON"))
    k = sale_act(w, d, "CREDIT", amount="1130.00", reason="All of it came back", new_id=str(uuid.uuid4()))["record"]
    holds(sale_seen(w, k)["entry_no"], ("SALE", False), ("Sales and services", 100000, 0, None), ("HST", 13000, 0, "HST_ON"), ("Customers owe us", 0, 113000, None))
    e, n = sold()
    holds(n, ("SALE", False), ("Customers owe us", 113000, 0, None), ("Sales and services", 0, 100000, None), ("HST", 0, 13000, "HST_ON"))
    o = settle(w, "WRITE_OFF", {"invoice": e["id"], "day": "2026-06-30", **OFF}, seen="CAD 1,130.00")
    holds(o["entry_no"], ("PAYMENT", False), ("Bad debts", 100000, 0, None), ("HST", 13000, 0, "BAD_DEBT"), ("Customers owe us", 0, 113000, None))
    src, _ = read(w, "Fourteen Prints", "226.00", "2026-06-05", "FP-1", net="200.00", tax="26.00")
    x = press(w, src)["bill"]
    holds(x["entry_no"], ("BILL", False), ("Office", 20000, 0, None), ("HST", 2600, 0, "ITC"), (OWED, 0, 22600, None))
    p = settle(w, "PAYMENT", {"customer": s["id"], "day": "2026-06-20", "account": money(w), "amount": "226.00", "shares": share(x, "226.00")}, side="EXPENSE")
    holds(p["entry_no"], ("PAYMENT", False), (OWED, 22600, 0, None), ("Chequing", 0, 22600, None))
    q = enter(w, "PRIVATE", {"day": "2026-06-18", "person": who, "amount": "226.00", "what": "Paper for the printer", "parts": [part(w, "Repairs", tax="13")]}, separate="YES")
    holds(q["no"], ("BOOKING", False), ("Repairs", 20000, 0, None), ("HST", 2600, 0, "ITC_WAITS"), (STAFF_OWNER, 0, 22600, None))  # the tax counts when the invoice is there
    st = july(w, (6, "KIOSK FOURTEEN", -4000))
    assert offers(w, st) == {}
    confirm(w, st)
    holds(waiting(w, side="EXPENSE")["KIOSK FOURTEEN"]["booked"], (None, True), (WAIT, 4000, 0, None), ("Chequing", 0, 4000, None))
    assert (stand(w, a), stand(w, b), stand(w, d), stand(w, e)) == (("PAID", "0.00"), ("OVERDUE", "1,017.00"), ("CREDITED", "0.00"), ("WRITTEN_OFF", "0.00"))


# 14.14, the pay run; 14.16, pressed again later
def test_an_approved_pay_run_is_booked_with_its_lines_and_a_second_press_changes_nothing(owe):
    w = firm(owe, "OWB")
    staff(w, {}, {"rate": "3000.00", "vacation_method": "ACCRUED"})
    period = drafted(w)
    assert run(w, w["co"], period)["own"] is True and count(w, "tfai_entry") == 0  # a calculated run is no event yet
    r = approve(w, w["co"], period)
    # 4,000.00 with 4 percent vacation pay in the pay are 4,160.00; the 120.00 of the second employee are owed, not paid
    gross, want = wages(w, period, more=12000)
    assert gross == 716000 and want[0] == ("Wages", 728000, 0, None)
    assert (r["entry_no"], last(w, r["entry_no"]), count(w, "tfai_entry")) == (1, (1, "POSTED", want), 1)
    z = rec(w, 1)
    assert (z["kind"], z["state"], z["day"], z["says"], z["origin"], z["paper"], z["owner"]) == ("PAYROLL", "POSTED", "2026-06-30", "Payroll 2026-06-01 to 2026-06-30", "PROGRAM", "NOT_NEEDED",
                                                                                               {"what": "ACT", "kind": "PAYROLL", "number": period, "live": True})
    assert w["inst"].sql("SELECT event, source_kind, source_id FROM tfai_entry_source WHERE company_id = %s", [w["bk"].cid]) == [("PAYROLL", "PAY_PERIOD", period)]
    assert w["inst"].sql("SELECT DISTINCT recorded_by_id FROM tfai_entry WHERE company_id = %s", [w["bk"].cid]) == [(w["bk"].owner["id"],)]
    assert run(w, w["co"], period)["entry_no"] == 1
    again = do(w, w["co"], "payroll_approve", **approval(w, w["co"], period))
    assert (again["state"], again["entry_no"], count(w, "tfai_entry")) == ("UNCHANGED", 1, 1)
    # the entry belongs to the pay run: nobody changes it beside it
    assert no(call(w, "entry_do", action="VOID", id=str(uuid.uuid4()), reason="By hand"))[0] == "E-NOT-FOUND"


def test_a_company_that_keeps_its_books_elsewhere_approves_pay_runs_without_an_entry(owe):
    w = {"inst": owe["inst"], "bk": Books(owe["inst"], "OWW")}
    staff(w, {})
    period, number = paid(w)
    r = run(w, w["co"], period)
    assert (number, r["own"], r.get("entry_no"), r["state"], count(w, "tfai_entry"), count(w, "tfai_book_act")) == (None, False, None, "FINAL", 0, 0)


def test_no_ai_causes_an_entry_of_an_act(owe):
    w = firm(owe, "OWC")
    co = staff(w, {})
    period = drafted(w)
    assert host(w, co, "payroll_approve", **approval(w, co, period))["code"] == "E-CONFIRM-PERSON" and count(w, "tfai_entry") == 0
    approve(w, co, period)
    due = cents(remit(w, co, "2026-06-01")["due_amount"])
    confirm(w, july(w, (6, CRA, -due)))
    there = [count(w, t) for t in ("tfai_entry", "tfai_payroll_payment")]
    for tool, p in (("payroll_remittance_match", {"period_from": "2026-06-01", "line_id": line(w, CRA)}), ("entry_do", {"action": "OWED", "line": line(w, CRA), "owed": "R20260601"})):
        assert host(w, co, tool, **p)["code"] == "E-USER-ACTION-REQUIRED", tool
    assert [count(w, t) for t in ("tfai_entry", "tfai_payroll_payment")] == there == [2, 0]
    # a return that an AI proposes as filed is booked when a person confirms it, and not before
    quick(w)
    before = count(w, "tfai_entry")
    x = host(w, co, "gst_record", entries=[{"kind": "FILED", "period_end": "2026-06-30", "day": "2026-07-08", "amount": "880.00"}])
    assert x["outcome"] == "AWAITING_USER_CONFIRMATION" and (count(w, "tfai_entry"), events(w, "FILED")) == (before, [])
    web(w, "decision_confirm", decision_id=x["decision_id"], decision_sha256=x["decision_sha256"])
    (_, _, amount, _, number), = events(w, "FILED")
    assert (amount, count(w, "tfai_entry"), last(w, number)[2]) == (88000, before + 1, [("HST", 42000, 0, "QUICK_METHOD"), ("Other income", 0, 42000, None)])


# 14.15
def test_an_act_whose_entry_the_books_refuse_is_not_stored_either(owe):
    w = firm(owe, "OWD")
    co = staff(w, {})
    c, s = customer(w, "Fifteen Works Ltd."), add(w, "SUPPLIER", "Fifteen Prints")
    open_one = leave(w, invoice(w, c, row("Work", "100.00"), date="2026-05-04"))
    draft = invoice(w, c, row("Work", "200.00"), date="2026-06-04")
    src, _ = read(w, "Fifteen Papers", "226.00", "2026-06-05", "FP-2", net="200.00", tax="26.00")
    period = drafted(w)
    pay = {"customer": c["id"], "day": "2026-06-20", "account": money(w), "amount": "113.00", "shares": given((open_one, "113.00"))}

    def stored():
        """Everything that one of these acts would leave behind."""
        q = w["inst"].sql("SELECT (SELECT count(*) FROM tfai_invoice_mark m WHERE m.company_id = c.id AND m.mark = 'ACCEPTED'), (SELECT count(*) FROM tfai_pay_line l WHERE l.company_id = c.id AND l.state = 'FINAL') FROM tfai_company c WHERE c.id = %s", [w["bk"].cid])[0]
        return [count(w, t) for t in ("tfai_entry", "tfai_book_act", "tfai_bill", "tfai_payment", "tfai_sale_version", "tfai_invoice_number")] + list(q)

    before, issue, sign = stored(), ready(w, draft), approval(w, co, period)
    with refusing(w):
        for r in (call(w, "sale_do", **issue), pressed_no(w, src), hand(w, s, "113.00", "2026-06-06"), tell(w, "PAYMENT", pay), refused(w, co, "payroll_approve", **sign)):
            assert (r["code"], r["reason"]) == ("E-ENTRY-UNBALANCED", "LINES"), r
    assert stored() == before and (sale_seen(w, draft)["record"]["state"], stand(w, open_one), run(w, co, period)["state"]) == ("DRAFT", ("OVERDUE", "113.00"), "DRAFT")
    # the fault is gone: the same presses do it
    assert call(w, "sale_do", **issue)["outcome"] == "RECORDED" and press(w, src)["bill"]["outcome"] == "RECORDED" and hand(w, s, "113.00", "2026-06-06")["outcome"] == "RECORDED"
    settle(w, "PAYMENT", pay)
    assert do(w, co, "payroll_approve", **sign)["state"] == "APPROVED" and count(w, "tfai_entry") == before[0] + 5


# 14.16
def test_an_event_sent_twice_at_the_same_moment_is_booked_once(owe):
    w = firm(owe, "OWE")
    co = staff(w, {})
    c, s = customer(w, "Sixteen Works Ltd."), add(w, "SUPPLIER", "Sixteen Prints")
    first = leave(w, invoice(w, c, row("Work", "100.00"), date="2026-05-04"))
    draft = ready(w, invoice(w, c, row("Work", "200.00"), date="2026-06-04"))
    sign = approval(w, co, drafted(w))
    a, b = str(uuid.uuid4()), str(uuid.uuid4())
    bill = {"supplier": s["id"], "day": "2026-06-06", "amount": "113.00", "account": acc(w, "Office")}
    payment = {"customer": c["id"], "day": "2026-06-20", "account": money(w), "amount": "113.00", "shares": given((first, "113.00"))}

    def twice(step, *want):
        before = count(w, "tfai_entry")
        with ThreadPoolExecutor(2) as pool:
            two = list(pool.map(lambda _: step(), range(2)))
        assert sorted(x.get("outcome") or x.get("state") or x["code"] for x in two) == sorted(want), two
        assert count(w, "tfai_entry") == before + 1

    twice(lambda: call(w, "sale_do", **draft), "RECORDED", "UNCHANGED")
    twice(lambda: call(w, "bill_do", action="RECORD", new_id=a, values=bill), "RECORDED", "UNCHANGED")
    twice(lambda: tell(w, "PAYMENT", payment, new_id=b), "RECORDED", "UNCHANGED")
    # the approval names the figures that the person saw; once it is given they stand as final, and the second press is told so
    twice(lambda: call(w, "payroll_approve", **sign), "APPROVED", "E-VALUE-CHANGED")
    confirm(w, july(w, (6, CRA, -cents(remit(w, co, "2026-06-01")["due_amount"]))))
    twice(lambda: call(w, "entry_do", action="OWED", line=line(w, CRA), owed="R20260601"), "RECORDED", "UNCHANGED")
    assert count(w, "tfai_payroll_payment") == 1
    web(w, "gst_method_set", **{**QUICK, "category": "SERVICES"})
    web(w, "gst_prepare", period_end="2026-06-30")
    before = count(w, "tfai_entry")
    with ThreadPoolExecutor(2) as pool:
        two = list(pool.map(lambda _: filed(w), range(2)))
    assert two[0]["event_id"] == two[1]["event_id"] and two[0]["entry_no"] == two[1]["entry_no"] and count(w, "tfai_entry") == before + 1


# ---------------------------------------------------------------- 2. what the bank pays of a pay run (R-266)
# 14.17
def test_a_pay_run_opened_again_keeps_its_entry_and_the_bank_lines_settle_it(owe):
    w = firm(owe, "OWF")
    co = staff(w, {}, {"rate": "3000.00", "vacation_method": "ACCRUED"})
    period, number = paid(w)
    do(w, co, "payroll_reopen", period_id=period, reason="A bonus was forgotten")
    assert last(w, number)[:2] == (1, "POSTED") and run(w, co, period)["entry_no"] == number  # open again, the run keeps its entry until it is approved again
    do(w, co, "payroll_amount_set", period_id=period, employee_code="E001", kind="BONUS", amount="500.00", reason="Agreed in May")
    do(w, co, "payroll_calculate", period_id=period)
    assert approve(w, co, period)["entry_no"] == number
    gross, want = wages(w, period, more=12000)
    assert gross >= 766000 and (last(w, number), count(w, "tfai_entry")) == ((2, "POSTED", want), 2)
    assert [(h["version_no"], h.get("reason")) for h in rec(w, number)["history"]] == [(2, "The pay run was approved."), (1, None)]
    # the bank pays the two employees and the CRA
    one, two = nets(w, period)
    due = remit(w, co, "2026-06-01")
    assert cents(due["due_amount"]) == -want[3][1] + want[3][2]
    st = july(w, (2, "SALARY ONE", -one), (2, "SALARY TWO", -two), (6, CRA, -cents(due["due_amount"])))
    o = offers(w, st)
    assert {k: (x["kind"], x["code"], x["number"]) for k, x in o.items()} == {"SALARY ONE": ("WAGES", f"W{number}", "2026-06-01 – 2026-06-30"), "SALARY TWO": ("WAGES", f"W{number}", "2026-06-01 – 2026-06-30"), CRA: ("REMITTANCE", "R20260601", "2026-06-01 – 2026-06-30")}
    confirm(w, st, *o)
    assert (balance(w, WAGES), balance(w, DEDUCTIONS), balance(w, WAIT), balance(w, "Wages"), balance(w, "Chequing")) == (0, 0, 0, want[0][1], -one - two - cents(due["due_amount"]))
    x = rec(w, line(w, "SALARY ONE"))
    assert (x["owner"]["what"], x["paper"], last(w, x["no"])) == ("BOOKING", "NOT_NEEDED", (1, "POSTED", [("Chequing", 0, one, None), (WAGES, one, 0, None)])) and missing(w) == set() and waiting(w, side="EXPENSE") == {}
    r = remit(w, co, "2026-06-01")
    assert (r["paid"], r["difference"], [p["line_id"] for p in r["payments"]]) == (r["due_amount"], "0.00", [line(w, CRA)])
    # opened and approved again without a change: nothing is booked
    do(w, co, "payroll_reopen", period_id=period, reason="Only looked at")
    do(w, co, "payroll_calculate", period_id=period)
    assert approve(w, co, period)["entry_no"] == number and last(w, number)[0] == 2 and (balance(w, WAGES), balance(w, DEDUCTIONS)) == (0, 0)


def test_the_payment_to_the_cra_is_the_same_on_the_page_of_the_bank_line_and_on_the_page_of_the_payroll(owe):
    w = firm(owe, "OWG")
    co = staff(w, {})
    paid(w)
    due = cents(remit(w, co, "2026-06-01")["due_amount"])
    confirm(w, july(w, (3, "RECEIVER GENERAL PART", -10000), (6, CRA, -due)))  # confirmed without the offer
    bank_line = line(w, CRA)

    def state():
        return remit(w, co, "2026-06-01")["paid"], balance(w, DEDUCTIONS), balance(w, WAIT)

    open_, closed = ("0.00", -due, due + 10000), (text(due), 0, 10000)
    assert state() == open_ and rec(w, bank_line)["kind"] == "CLARIFY" and [(x["kind"], x["code"]) for x in rec(w, bank_line)["offers"]] == [("REMITTANCE", "R20260601")]
    # said on the page of the payroll
    do(w, co, "payroll_remittance_match", period_from="2026-06-01", line_id=bank_line)
    number = rec(w, bank_line)["no"]
    assert state() == closed and last(w, number) == (2, "POSTED", [("Chequing", 0, due, None), (DEDUCTIONS, due, 0, None)])
    do(w, co, "payroll_remittance_match", period_from="2026-06-01", line_id=bank_line, withdraw=True)
    assert state() == open_ and (rec(w, bank_line)["no"], last(w, number)[0]) == (number, 3)
    # said on the page of the bank line
    for bad in ("R20260501", "W1"):
        assert no(call(w, "entry_do", action="OWED", line=bank_line, owed=bad)) == ("E-SETTLE-LINE", "GONE"), bad
    assert no(call(w, "entry_do", action="OWED", line=line(w, "RECEIVER GENERAL PART"), owed="R20260601")) == ("E-SETTLE-LINE", "GONE")  # another amount
    assert no(call(w, "entry_do", action="OWED", line=bank_line, owed="X1")) == ("E-INPUT", "owed")
    b = did(call(w, "entry_do", action="OWED", line=bank_line, owed="R20260601"))
    assert state() == closed and b["no"] == number and call(w, "entry_do", action="OWED", line=bank_line, owed="R20260601")["outcome"] == "UNCHANGED"
    assert refused(w, co, "payroll_remittance_match", period_from="2026-06-01", line_id=bank_line)["code"] == "E-CONFLICT"
    did(act(w, b, "BACK"))
    assert state() == open_
    # a person who chooses the account says the same
    b = use(w, CRA, part(w, DEDUCTIONS))
    assert state() == closed and b["no"] == number
    n = did(act(w, b, "CHANGE", version_no=b["version_no"], values={"parts": [part(w, "Office")]}, reason="It was something else"))
    assert state() == ("0.00", -due, 10000) and last(w, n["no"])[2] == [("Chequing", 0, due, None), ("Office", due, 0, None)]
    kept = w["inst"].sql("SELECT count(*), count(withdrawn_at) FROM tfai_payroll_payment WHERE company_id = %s", [w["bk"].cid])
    assert kept == [(3, 3)]  # every payment that was taken back is kept as taken back


def test_two_wages_of_the_same_amount_are_offered_and_a_third_line_makes_it_a_question(owe):
    w = firm(owe, "OWH")
    staff(w, {}, {})
    period, number = paid(w)
    net, same = nets(w, period)
    assert net == same
    st = july(w, (2, "SALARY ONE", -net), (2, "SALARY TWO", -net))
    assert {k: x["code"] for k, x in offers(w, st).items()} == {"SALARY ONE": f"W{number}", "SALARY TWO": f"W{number}"}
    w = firm(owe, "OWI")
    staff(w, {}, {})
    period, number = paid(w)
    st = july(w, (2, "SALARY ONE", -net), (3, "SALARY TWO", -net), (6, "SALARY AGAIN", -net), (7, "SALARIES OF JUNE", -2 * net))
    o = offers(w, st)
    assert o.pop("SALARIES OF JUNE")["code"] == f"W{number}" and o == {says: {"several": 1, "owed": True} for says in ("SALARY ONE", "SALARY TWO", "SALARY AGAIN")}
    confirm(w, st)
    assert balance(w, WAGES) == -2 * net and balance(w, WAIT) == 5 * net
    for says in ("SALARY ONE", "SALARY TWO"):
        did(call(w, "entry_do", action="OWED", line=line(w, says), owed=f"W{number}"))
    for says in ("SALARY AGAIN", "SALARIES OF JUNE"):  # both employees have their pay: nothing is owed any more
        assert no(call(w, "entry_do", action="OWED", line=line(w, says), owed=f"W{number}")) == ("E-SETTLE-LINE", "GONE")
    assert balance(w, WAGES) == 0 and balance(w, WAIT) == 3 * net and {x.get("offer") is None for x in waiting(w, side="EXPENSE").values()} <= {True}


# ---------------------------------------------------------------- 3. GST/HST: the part that the company keeps, and the payment (R-266)
# 14.18
def test_the_part_kept_under_the_quick_method_is_income_and_the_payment_closes_the_account(owe):
    w = firm(owe, "OWJ")
    quick(w)
    r = filed(w, amount="880.00")
    want = [("HST", 42000, 0, "QUICK_METHOD"), ("Other income", 0, 42000, None)]  # 1,300.00 collected, 880.00 due
    number = r["entry_no"]
    assert (r["amount_minor"], r["draft_minor"], last(w, number)) == (88000, 88140, (1, "POSTED", want)) and balance(w, "HST") == -88000
    z = rec(w, number)
    assert (z["kind"], z["day"], z["says"], z["owner"]) == ("JOURNAL", "2026-06-30", "Quick Method: part of the HST that the company keeps, 2026-04-01 to 2026-06-30", {"what": "ACT", "kind": "GST", "number": "2026-06-30", "live": True})
    assert events(w, "FILED") == [("2026-06-30", "2026-07-08", 88000, None, number)]
    # the filing is taken back and recorded again: the same entry
    web(w, "gst_record", entries=[{"kind": "VOID", "event_id": r["event_id"], "reason": "Typed for the wrong period"}])
    assert (last(w, number)[:2], balance(w, "HST"), events(w, "FILED")) == ((2, "VOID"), -130000, [])
    assert filed(w, amount="880.00")["entry_no"] == number and last(w, number) == (3, "POSTED", want)
    assert [h.get("reason") for h in rec(w, number)["history"]] == ["Filed, as stated by the user", "Typed for the wrong period", None]
    st = july(w, (9, "RECEIVER GENERAL GST34", -88000))
    assert [(x["kind"], x["code"], x["number"]) for x in offers(w, st).values()] == [("GST", "G20260630", "2026-04-01 – 2026-06-30")]
    confirm(w, st, "RECEIVER GENERAL GST34")
    assert (balance(w, "HST"), balance(w, "Other income"), waiting(w)) == (0, -42000, {})
    assert events(w, "PAID") == [("2026-06-30", "2026-07-09", 88000, line(w, "RECEIVER GENERAL GST34"), None)]
    p = next(x for x in web(w, "gst_list", fiscal_year=2026)["periods"] if x["to"] == "2026-06-30")
    assert (p["state"], p["open"]) == ("SETTLED", 0)


# 14.14, the return with the regular method
def test_a_return_with_the_regular_method_needs_no_entry_and_its_payment_goes_both_ways(owe):
    w = firm(owe, "OWK")
    leave(w, invoice(w, customer(w, "Regular Works Ltd."), row("Work", "1000.00"), date="2026-05-04"))
    web(w, "gst_prepare", period_end="2026-06-30")
    before = count(w, "tfai_entry")
    assert "entry_no" not in filed(w) and (count(w, "tfai_entry"), balance(w, "HST")) == (before, -13000)
    # a refund of the first quarter, filed before the company came here
    filed(w, "2026-03-31", day="2026-04-28", amount="-130.00", outside=True)
    st = july(w, (2, "CANADA GST/HST REFUND", 13000), (6, "RECEIVER GENERAL GST34", -13000), (7, "STAMPS AND PAPER", -13000))
    assert {k: (x["kind"], x["code"]) for k, x in offers(w, st).items()} == {"CANADA GST/HST REFUND": ("GST", "G20260331"), "RECEIVER GENERAL GST34": ("GST", "G20260630")}  # the same amount under another text is no payment of tax
    confirm(w, st, "CANADA GST/HST REFUND")
    assert last(w, rec(w, line(w, "CANADA GST/HST REFUND"))["no"])[2] == [("Chequing", 13000, 0, None), ("HST", 0, 13000, None)]
    assert events(w, "REFUND") == [("2026-03-31", "2026-07-02", 13000, line(w, "CANADA GST/HST REFUND"), None)] and balance(w, "HST") == -26000
    # the payment is recorded on the page GST/HST first: the bank line gets its entry, and waits again when it is taken back
    bank_line = line(w, "RECEIVER GENERAL GST34")
    e = web(w, "gst_record", entries=[{"kind": "PAID", "period_end": "2026-06-30", "line_id": bank_line}])["entries"][0]
    number = rec(w, bank_line)["no"]
    assert (last(w, number)[2], balance(w, "HST")) == ([("Chequing", 0, 13000, None), ("HST", 13000, 0, None)], -13000)
    web(w, "gst_record", entries=[{"kind": "VOID", "event_id": e["event_id"], "reason": "Matched too early"}])
    assert (rec(w, bank_line)["kind"], balance(w, "HST"), events(w, "PAID")) == ("CLARIFY", -26000, [])
    # and the other way: what is said on the page of the bank line stands on the page GST/HST
    b = did(call(w, "entry_do", action="OWED", line=bank_line, owed="G20260630"))
    assert (b["no"], [x[2:4] for x in events(w, "PAID")]) == (number, [(13000, bank_line)])
    did(act(w, b, "BACK"))
    assert events(w, "PAID") == [] and rec(w, bank_line)["kind"] == "CLARIFY"
