"""TFAI-DEC-NEXT-003, step 4 of the next version, K3: exchange rates (banking 0053; TFAI-NVR-002 OD-160, R-124, R-187 to R-192, R-196).

The rates of the Bank of Canada come in by themselves; an own rate of the owner or the CPA counts first, then the amount on the statement, then the
Bank's rate of the day or of the latest business day before it. The Bank is played by a table of this file: no test asks the real service. Isolated
synthetic instances; every expected amount is worked out here by hand. Synthetic data only."""
import json
from datetime import date, datetime, timedelta, timezone

import psycopg
import pytest

from .b19_world import Books
from .test_wp02_intake import at
from .test_wp05_chain import csv_import, new_account
from .test_wp09a_backup import binding_of, bk_login
from .test_wp13_invoices import buy, refused, web
from .test_wp15_registers import made
from .test_year_identity import LOCK

UTC = timezone.utc
BANK = "Bank of Canada"


def day(text):
    return date.fromisoformat(text)


class Bank:
    """What the Bank of Canada publishes: 1.3900 (EUR 1.5000, GBP 1.7000, JPY 0.0095) on every business day, and what a test says otherwise."""
    USUAL = {"USD": "1.3900", "EUR": "1.5000", "GBP": "1.7000", "JPY": "0.0095", "CNY": "0.1950", "KRW": "0.0010"}

    def __init__(self, **own):
        self.last, self.own, self.asked = day("2026-07-09"), {k: dict(v) for k, v in own.items()}, []

    def answer(self, q, **change):
        self.asked.append(q)
        obs, d = [], day(q["from"])
        while d <= min(day(q["to"]), self.last):
            if d.isoweekday() < 6:
                row = {"d": str(d)}
                for c in q["currencies"]:
                    v = self.own.get(c, {}).get(str(d), self.USUAL[c])
                    if v:
                        row[f"FX{c}CAD"] = {"v": v}
                obs.append(row)
            d += timedelta(1)
        body = {"terms": {"url": "https://www.bankofcanada.ca/terms/"}, "seriesDetail": {f"FX{c}CAD": {"label": f"{c}/CAD"} for c in q["currencies"]}, "observations": obs}
        return json.dumps({**body, **change})


def step(inst, name, **p):
    with psycopg.connect(bk_login(inst), autocommit=True) as c:
        return c.execute("SELECT tfai_bk.fx_step(%s::jsonb, %s, %s::jsonb)", [json.dumps(binding_of(inst)), name, json.dumps(p)]).fetchone()[0]


def download(inst, bank):
    """One run of the timer, as worker/src/rates.js does it."""
    for _ in range(12):
        q = step(inst, "CLAIM")
        if q["state"] != "ASK":
            return q["state"]
        r = step(inst, "RECORD", request_id=q["request_id"], status=200, body=bank.answer(q))
        assert r["state"] == "RECORDED", r
    raise AssertionError("the downloads never end")


def look(w, cur, when, use="INVOICE", cid=None):
    return w["inst"].sql("SELECT tfai_fx_lookup(%s, %s, %s, %s)", [cid or w["bk"].cid, cur, when, use])[0][0]


def check(w, year=2026):
    return web(w, "invoice_reconcile", fiscal_year=year, side="EXPENSE")["sides"][0]


def docs(w, year=2026):
    """The invoices of the last check, by number."""
    r = web(w, "invoice_list", fiscal_year=year, side="EXPENSE", details=True)["sides"][0]
    return {d["number"]: d for d in r["documents"]}


def finds(d):
    return {f["code"] for f in d["findings"]}


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    """Friday 2026-07-10, 11:00 in Toronto: the rates of the day are not out yet."""
    w = made(tmp_path_factory, "fxr", ledger=False)
    at(w["inst"], datetime(2026, 7, 10, 15, tzinfo=UTC))
    w["bank"] = Bank(USD={"2026-03-04": "1.4000", "2026-03-13": "1.3900", "2026-03-16": "1.4100", "2026-07-09": "1.3950"}, EUR={"2025-09-10": "1.6200"})
    for number, when, cur, total in (("A-1", "2026-03-04", "USD", "1000.00"), ("B-1", "2026-03-14", "USD", "1000.00"), ("C-1", "2026-07-10", "USD", "1000.00"), ("H-1", "2026-03-05", "CAD", "50.00")):
        buy(w, f"Synthetic Supplier {number}", total, when, number=number, gst=None, currency=cur)
    return w


# R-187, R-191 (9.31, 9.34)
def test_an_invoice_waits_for_the_download_and_the_question_to_the_bank_holds_currencies_and_days_only(fx):
    w, inst, bank = fx, fx["inst"], fx["bank"]
    check(w)
    d = docs(w)
    assert "RATE_FETCHING" in finds(d["A-1"]) and d["A-1"].get("value") is None and d["A-1"]["rate"] == {"state": "FETCHING"}
    assert d["H-1"]["value"] == 5000 and not finds(d["H-1"]) & {"RATE_FETCHING", "RATE_MISSING"}  # the others go on
    assert download(inst, bank) == "NOTHING"
    # from seven days before the first invoice until today, in one question
    assert [{k: v for k, v in q.items() if k not in ("ok", "state", "request_id")} for q in bank.asked] == [{"currencies": ["USD"], "from": "2026-02-25", "to": "2026-07-10"}]
    # the first invoice in euros, ten months old
    buy(w, "Synthetic Supplier E-1", "100.00", "2025-09-10", number="E-1", gst=None, currency="EUR")
    check(w, 2025)
    assert "RATE_FETCHING" in finds(docs(w, 2025)["E-1"])
    bank.asked.clear()
    assert download(inst, bank) == "NOTHING"
    assert [(q["currencies"], q["from"], q["to"]) for q in bank.asked] == [(["EUR"], "2025-09-03", "2026-07-10")]
    e = docs(w, 2025)["E-1"]
    assert (e["value"], e["rate"]["rate"], e["rate"]["rate_date"], finds(e) & {"RATE_FETCHING", "RATE_MISSING"}) == (16200, "1.6200", "2025-09-10", set())


# R-187, R-189 (9.23, 9.24, 9.25)
def test_the_rate_of_the_day_counts_the_one_before_a_weekend_and_a_provisional_one_until_the_bank_publishes(fx):
    w, inst, bank = fx, fx["inst"], fx["bank"]
    d = docs(w)
    a, b, c = d["A-1"], d["B-1"], d["C-1"]
    assert (a["value"], a["rate"]["rate"], a["rate"]["source"], a["rate"]["rate_date"], "provisional" in a["rate"], "old" in a["rate"]) == (140000, "1.4000", BANK, "2026-03-04", False, False)
    assert a["rate"]["retrieved_at"].startswith("2026-07-10T15:00")
    assert (b["value"], b["rate"]["rate_date"], "provisional" in b["rate"]) == (139000, "2026-03-13", False)  # Friday's rate, with Friday's date
    assert (c["value"], c["rate"]["rate_date"], c["rate"]["provisional"]) == (139500, "2026-07-09", True)
    # a year with a provisional amount cannot be marked as reviewed, and the amount is named (13.9)
    points = web(w, "year_review", fiscal_year=2026)["missing"]
    assert [(x["day"], x["currency"], x["amount_minor"]) for x in points if x["code"] == "RATE_PROVISIONAL"] == [("2026-07-10", "USD", 100000)]
    # 16:30 in Toronto passes, half an hour is left for the Bank; then the timer asks for the new day and the week before it
    at(inst, datetime(2026, 7, 10, 20, 40, tzinfo=UTC))
    assert download(inst, bank) == "NOTHING"
    at(inst, datetime(2026, 7, 10, 22, tzinfo=UTC))
    bank.last, bank.own["USD"]["2026-07-10"] = day("2026-07-10"), "1.4000"
    bank.asked.clear()
    assert download(inst, bank) == "NOTHING"
    assert [(q["currencies"], q["from"], q["to"]) for q in bank.asked] == [(["EUR", "USD"], "2026-07-03", "2026-07-10")]
    c = docs(w)["C-1"]  # without anyone's doing
    assert (c["value"], c["rate"]["rate_date"], "provisional" in c["rate"]) == (140000, "2026-07-10", False)
    r = web(w, "fx_rate_list", fiscal_year=2026)
    assert [(x["kind"], x["day"], x["old"], x["new"], x["cause"]) for x in r["changes"]] == [("EXPENSE", "2026-07-10", "1395.00", "1400.00", "PUBLISHED")]
    assert [(x["day"], x["rate"]["rate"]) for x in r["used"]] == [("2026-07-10", "1.4000"), ("2026-03-14", "1.3900"), ("2026-03-04", "1.4000")]
    assert not [x for x in web(w, "year_review", fiscal_year=2026)["missing"] if x["code"].startswith("RATE_")]


# R-189, R-124 (9.13, 9.26, 9.33)
def test_an_old_rate_carries_its_mark_and_without_a_rate_nothing_is_guessed(fx):
    w, inst = fx, fx["inst"]
    inst.bank_rates(("GBP", "2026-02-02", "1.7100"), ("GBP", "2026-04-01", "1.7200"))
    assert (look(w, "GBP", "2026-02-09").get("old"), look(w, "GBP", "2026-02-10").get("old"), look(w, "GBP", "2026-02-10")["rate_date"]) == (None, True, "2026-02-02")
    assert look(w, "GBP", "2026-01-30") == {"state": "FETCHING"}  # before the days that are here: still to come, never the later one
    assert look(w, "USD", "2016-05-02") == {"state": "MISSING"}   # before the first day of the series
    buy(w, "Synthetic Supplier G-1", "100.00", "2026-02-10", number="G-1", gst=None, currency="GBP")
    check(w)
    g = docs(w)["G-1"]
    assert (g["value"], g["rate"]["old"], g["rate"]["rate_date"]) == (17100, True, "2026-02-02")
    # a rate from an AI is a proposal until a person confirms it
    r = inst.call(w["bk"].owner, "fx_rate_set", company_id=w["bk"].cid, currency="USD", day="2016-05-02", rate="1.2500", reason="Synthetic reason", source="Synthetic source")
    assert r.get("outcome") == "AWAITING_USER_CONFIRMATION", r
    assert look(w, "USD", "2016-05-02") == {"state": "MISSING"} and inst.sql("SELECT count(*) FROM tfai_fx_own") == [(0,)]


# R-188, R-190 (9.27, 9.28)
def test_an_own_rate_counts_first_for_its_day_and_its_company_and_the_statement_keeps_its_amount(fx):
    w, inst, bk = fx, fx["inst"], fx["bk"]
    csv_import(bk, w["card"], "2026-05-01", "2026-05-31", [("2026-05-05", "ONLINE STORE USD 1000.00", "-1415.00"), ("2026-05-06", "ONLINE STORE USD 1000.00", "-1420.00")], "0.00", "2835.00")
    buy(w, "Synthetic Supplier O-1", "1000.00", "2026-05-05", number="O-1", gst=None, currency="USD")
    check(w)
    assert docs(w)["O-1"]["value"] == 139000
    own = dict(currency="USD", day="2026-05-05", rate="1.4050", reason="Rate of the contract", source="Synthetic contract, page 2")
    assert refused(w, "fx_rate_set", **{**own, "reason": ""})[0] == "E-INPUT-TEXT" and refused(w, "fx_rate_set", **{**own, "source": ""})[0] == "E-INPUT-TEXT"
    assert refused(w, "fx_rate_set", **{**own, "currency": "CAD"}) == ("E-INPUT", "currency") and refused(w, "fx_rate_set", **{**own, "rate": "-1"}) == ("E-INPUT", "rate")
    assert refused(w, "fx_rate_set", **{**own, "day": "2026-07-11"}) == ("E-INPUT-DATE", "day")
    r = web(w, "fx_rate_set", **own)
    assert (r["outcome"], r["version_no"], r["rate"]["from"], r["before"]["rate"]) == ("RECORDED", 1, "OWN", "1.3900")
    assert web(w, "fx_rate_set", **own)["outcome"] == "UNCHANGED"
    o = docs(w)["O-1"]  # the check was made again by itself
    assert (o["value"], o["rate"]["source"], o["rate"]["reason"], o["rate"]["evidence"]) == (140500, "Own rate", "Rate of the contract", "Synthetic contract, page 2")
    lines = {str(d): x for d, x in inst.sql("SELECT t.posted_on, tfai_recon_fx(t.company_id, t.id, 'CAD', '[]') FROM tfai_txn_line t WHERE t.company_id = %s AND t.account_id = %s", [bk.cid, w["card"]])}
    # the card account keeps 1,415.00; the own rate stands beside it with a difference of 10.00; the next day is the statement's
    assert (lines["2026-05-05"]["value_minor"], lines["2026-05-05"]["own"]["value_minor"], lines["2026-05-05"]["own"]["difference_minor"]) == (141500, 140500, 1000)
    assert lines["2026-05-06"]["value_minor"] == 142000 and "own" not in lines["2026-05-06"]
    assert look(w, "USD", "2026-05-06")["from"] == "BANK"
    other = Books(inst, "FX2")
    assert look(w, "USD", "2026-05-05", cid=other.cid)["from"] == "BANK"
    assert inst.sql("SELECT client_use FROM tfai_tool WHERE name = 'fx_rate_set'") == [("NO",)]  # a client is refused by the call contract (tests/test_rights.py)
    # withdrawn: the Bank's rate counts again, and both versions stay readable
    assert web(w, "fx_rate_set", currency="USD", day="2026-05-05", withdraw=True, reason="Contract cancelled")["version_no"] == 2
    assert docs(w)["O-1"]["value"] == 139000
    s = web(w, "fx_rate_list", **{"from": "2026-05-01", "to": "2026-05-31"})
    assert [(x["version_no"], x["rate"], x["latest"]) for x in s["own"]] == [(2, None, True), (1, "1.4050", False)]


# R-191 (9.29, 9.30)
def test_a_failure_is_logged_the_third_gives_one_notice_and_a_wrong_answer_is_refused_as_a_whole(fx):
    w, inst, bank = fx, fx["inst"], fx["bank"]
    now = datetime(2026, 7, 13, 22, tzinfo=UTC)  # Monday evening
    bank.last = day("2026-07-13")
    stored = inst.sql("SELECT count(*) FROM tfai_fx_rate")

    def notices(state):
        return inst.sql("SELECT count(*) FROM tfai_event_log WHERE code = 'FX-RATES' AND state = %s", [state])[0][0]

    def bad(q, n):
        if n == 0:
            return {"error": "TIMEOUT"}, "TIMEOUT"
        if n == 1:
            return {"status": 200, "body": bank.answer(q, seriesDetail={"FXCHFCAD": {}})}, "OTHER_CURRENCY"
        if n == 2:
            return {"status": 200, "body": bank.answer(q)[:400]}, "NOT_READABLE"
        if n == 3:
            return {"status": 200, "body": bank.answer(q, observations=json.loads(bank.answer(q))["observations"][:1])}, "NOT_COMPLETE"
        rows = json.loads(bank.answer(q))["observations"]
        rows[-1][f"FX{q['currencies'][0]}CAD"]["v"] = "9.9000"  # more than twice the one before
        return {"status": 200, "body": bank.answer(q, observations=rows)}, "VALUE_JUMPS"

    # without a connection nothing more is asked in that run; an answer that is at fault itself is asked for again, one currency at a time
    alone = [["EUR"], ["GBP"], ["USD"]]
    questions = [[["EUR", "GBP", "USD"]], [["EUR", "GBP", "USD"], *alone], [["EUR"]], alone, alone]
    for n in range(5):
        at(inst, now + timedelta(hours=3 * n))
        asked, c = [], step(inst, "CLAIM")
        while c["state"] == "ASK":
            q = c
            asked.append(q["currencies"])
            assert step(inst, "CLAIM")["state"] == "BUSY"
            p, reason = bad(q, n)
            assert step(inst, "RECORD", request_id=q["request_id"], **p) == {"ok": True, "state": "FAILED", "reason": reason}
            c = step(inst, "CLAIM")
        assert (c["state"], asked, notices("OPEN")) == ("WAIT", questions[n], 1 if n >= 2 else 0)
    assert inst.sql("SELECT count(*) FROM tfai_fx_rate") == stored
    # other work went on meanwhile; then the service answers again, and the missing day comes with it
    assert web(w, "invoice_reconcile", fiscal_year=2026, side="EXPENSE")
    at(inst, now + timedelta(hours=15))
    assert download(inst, bank) == "NOTHING"
    assert notices("OPEN") == 0 and look(w, "USD", "2026-07-13")["rate_date"] == "2026-07-13"
    # an answer to a question that is no longer open changes nothing; the runtime login cannot reach the step
    assert step(inst, "RECORD", request_id=q["request_id"], status=200, body="{}")["code"] == "E-NOT-FOUND"
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c, pytest.raises(psycopg.errors.InsufficientPrivilege):
        c.execute("SELECT tfai_bk.fx_step('{}', 'CLAIM', '{}')")


# step 7, block 7.0 (R-247; 9.41)
def test_a_currency_that_the_bank_does_not_answer_for_is_named_and_stops_no_other_one(fx):
    w, inst, bank = fx, fx["inst"], fx["bank"]

    def run(when, *refused_for):
        """One run of the timer; the Bank refuses every question in which one of these currencies stands."""
        at(inst, when)
        bank.last, asked = when.date(), []
        while (q := step(inst, "CLAIM"))["state"] == "ASK":
            asked.append(q["currencies"])
            no = set(q["currencies"]) & set(refused_for)
            r = step(inst, "RECORD", request_id=q["request_id"], **({"status": 404, "body": ""} if no else {"status": 200, "body": bank.answer(q)}))
            assert (r["state"], r.get("reason")) == (("FAILED", "NO_SERIES") if no else ("RECORDED", None)), r
        return q["state"], asked

    def named():
        return [x for x, in inst.sql("SELECT source_ref FROM tfai_event_log WHERE code = 'FX-RATES' AND state = 'OPEN' ORDER BY 1")]

    buy(w, "Synthetic Supplier K-1", "100000", "2026-07-02", number="K-1", gst=None, currency="KRW")
    check(w)
    assert look(w, "KRW", "2026-07-02") == {"state": "FETCHING"}
    evening = datetime(2026, 7, 14, 22, tzinfo=UTC)
    assert run(evening, "GBP", "KRW") == ("NOTHING", [["KRW"], ["EUR", "GBP", "USD"], ["EUR"], ["GBP"], ["USD"]])
    assert [look(w, c, "2026-07-14")["rate_date"] for c in ("EUR", "USD", "GBP")] == ["2026-07-14", "2026-07-14", "2026-07-13"]
    assert look(w, "KRW", "2026-07-02") == {"state": "MISSING"}  # it does not say "is being fetched" for ever: an own rate can be entered
    assert named() == ["exchange-rates:GBP", "exchange-rates:KRW"]
    texts = [x for x, in inst.sql("SELECT text FROM tfai_event_log WHERE code = 'FX-RATES' AND state = 'OPEN' ORDER BY source_ref")]
    assert "GBP" in texts[0] and "KRW" in texts[1] and "three times" not in "".join(texts)
    assert [(x["currency"], x["reason"]) for x in web(w, "fx_rate_list", fiscal_year=2026)["service"]["silent"]] == [("GBP", "NO_SERIES"), ("KRW", "NO_SERIES")]
    # the next day the others come together and the two are asked for alone; nobody gets a second notice
    assert run(evening + timedelta(days=1), "GBP", "KRW") == ("WAIT", [["KRW"], ["EUR", "USD"], ["GBP"]])
    assert named() == ["exchange-rates:GBP", "exchange-rates:KRW"] and look(w, "USD", "2026-07-15")["rate_date"] == "2026-07-15"
    # the Bank answers again: the notices end by themselves
    assert run(evening + timedelta(days=2)) == ("NOTHING", [["KRW"], ["EUR", "KRW", "USD"], ["GBP"]])
    assert named() == [] and web(w, "fx_rate_list", fiscal_year=2026)["service"]["silent"] == []
    assert (look(w, "GBP", "2026-07-16")["rate_date"], look(w, "KRW", "2026-07-02")["rate"]) == ("2026-07-16", "0.0010")


# R-190, R-191 (9.32)
def test_a_corrected_rate_is_a_new_version_and_a_closed_year_keeps_its_amount(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "fxc", ledger=False)
    inst, bk, bank = w["inst"], w["bk"], Bank(USD={"2025-12-30": "1.3700", "2026-01-05": "1.3800"})
    bank.last = day("2026-01-05")
    at(inst, datetime(2026, 1, 5, 23, tzinfo=UTC))
    buy(w, "Synthetic Supplier Z-1", "1000.00", "2025-12-30", number="Z-1", gst=None, currency="USD")
    buy(w, "Synthetic Supplier Z-2", "1000.00", "2026-01-05", number="Z-2", gst=None, currency="USD")
    check(w, 2025), check(w, 2026)  # the check registers the invoices; until then no rate is needed
    download(inst, bank)
    check(w, 2025), check(w, 2026)
    assert (docs(w, 2025)["Z-1"]["value"], docs(w)["Z-2"]["value"]) == (137000, 138000)
    inst.sql(LOCK.replace("now()", "tfai_clock()"), [bk.cid, "2025-01-01", "2025-12-31", bk.owner["id"]])
    at(inst, datetime(2026, 1, 6, 23, tzinfo=UTC))
    bank.last = day("2026-01-06")
    bank.own["USD"].update({"2025-12-30": "1.3750", "2026-01-05": "1.3850"})
    download(inst, bank)
    assert inst.sql("SELECT day::text, version_no, rate::text FROM tfai_fx_rate WHERE currency = 'USD' AND day IN ('2025-12-30', '2026-01-05') ORDER BY 1, 2") == \
        [("2025-12-30", 1, "1.3700"), ("2025-12-30", 2, "1.3750"), ("2026-01-05", 1, "1.3800"), ("2026-01-05", 2, "1.3850")]
    assert docs(w)["Z-2"]["value"] == 138500
    assert web(w, "invoice_list", fiscal_year=2025, side="EXPENSE", details=True)["sides"][0]["documents"][0]["value"] == 137000
    closed = look(w, "USD", "2025-12-30")
    assert (closed["rate"], closed["newer"]) == ("1.3700", {"rate": "1.3750", "rate_date": "2025-12-30"})
    assert [(x["day"], x["old"], x["new"]) for x in web(w, "fx_rate_list", **{"from": "2025-12-01", "to": "2026-01-31"})["changes"]] == [("2026-01-05", "1380.00", "1385.00")]
    # no own rate for a day of a closed year
    assert refused(w, "fx_rate_set", currency="USD", day="2025-12-30", rate="1.4", reason="Too late", source="Synthetic")[0] == "E-YEAR-LOCKED"


# R-192 (9.35)
def test_rates_typed_in_before_stay_readable_and_only_the_closed_year_goes_on_using_them(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "fxt", ledger=False)
    inst, bk = w["inst"], w["bk"]
    at(inst, datetime(2026, 4, 6, 23, tzinfo=UTC))
    inst.manage("migrate", "--database", "operator", "banking", "0052_rights")
    typed = [{"currency": "USD", "rate": "1.2500", "rate_date": "2025-03-03", "source": "Typed"}, {"currency": "USD", "rate": "1.3000", "rate_date": "2026-03-02", "source": "Typed"}]
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules", rules={"tolerances": {}, "ledger_accounts": {}, "fx_rates": typed})
    buy(w, "Synthetic Supplier T-1", "1000.00", "2025-03-04", number="T-1", gst=None, currency="USD")
    buy(w, "Synthetic Supplier T-2", "1000.00", "2026-03-03", number="T-2", gst=None, currency="USD")
    check(w, 2025), check(w, 2026)
    assert (docs(w, 2025)["T-1"]["value"], docs(w)["T-2"]["value"]) == (125000, 130000)
    inst.sql(LOCK.replace("now()", "tfai_clock()"), [bk.cid, "2025-01-01", "2025-12-31", bk.owner["id"]])
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert look(w, "USD", "2026-03-03") == {"state": "FETCHING"}  # the typed rate no longer counts in the open year
    closed = look(w, "USD", "2025-03-04")
    assert (closed["rate"], closed["rate_date"], closed["from"]) == ("1.2500", "2025-03-03", "TYPED")
    at(inst, datetime(2026, 4, 7, 23, tzinfo=UTC))
    bank = Bank(USD={"2026-03-03": "1.4000"})
    bank.last = day("2026-04-07")
    download(inst, bank)
    assert (docs(w)["T-2"]["value"], look(w, "USD", "2025-03-04")["rate"]) == (140000, "1.2500")
    r = web(w, "fx_rate_list", **{"from": "2025-01-01", "to": "2026-12-31"})
    assert [(x["day"], x["old"], x["new"], x["cause"]) for x in r["changes"]] == [("2026-03-03", "1300.00", "1400.00", "VERSION")]
    assert r["own"] == [] and [(x["rate_date"], x["rate"]) for x in r["typed"]] == [("2026-03-02", "1.3000"), ("2025-03-03", "1.2500")]
    # a downloaded rate is history: the way back is closed
    res = inst.manage("migrate", "--database", "operator", "banking", "0052_rights", check=False)
    assert "E-FX-HISTORY" in res.stdout + res.stderr


# go-live 1, first correction: an invoice in renminbi was refused, though the Bank publishes the rate
def test_every_currency_with_a_rate_of_the_bank_is_known_and_its_invoices_are_converted(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "fxcn", ledger=False)
    inst = w["inst"]
    at(inst, datetime(2026, 7, 10, 15, tzinfo=UTC))
    known = {c: e for c, e in inst.sql("SELECT code, exponent FROM tfai_currency")}
    published = {c for c, in inst.sql("SELECT currency FROM tfai_fx_published()")}
    assert len(known) == 25 and set(known) == published | {"CAD"} and {c for c, e in known.items() if e == 0} == {"JPY", "KRW"}
    from core.money import CURRENCY_EXPONENTS
    assert CURRENCY_EXPONENTS == known
    buy(w, "Synthetic Supplier CN-1", "1000.00", "2026-03-04", number="CN-1", gst=None, currency="CNY")
    buy(w, "Synthetic Supplier KR-1", "50000", "2026-03-04", number="KR-1", gst=None, currency="KRW")
    check(w)
    assert docs(w)["CN-1"]["rate"] == {"state": "FETCHING"}
    bank = Bank()
    assert download(inst, bank) == "NOTHING" and [q["currencies"] for q in bank.asked] == [["CNY"], ["KRW"]]
    d = docs(w)
    assert (d["CN-1"]["value"], d["CN-1"]["rate"]["rate"]) == (19500, "0.1950")  # 1,000.00 at 0.1950
    assert d["KR-1"]["value"] == 5000                                           # 50,000 won, without decimals, at 0.0010
    # the Bank did not publish these from 2020 to April 2026: an own rate is needed there
    assert look(w, "THB", "2026-03-04") == {"state": "MISSING"} and look(w, "THB", "2026-06-04") == {"state": "FETCHING"}
    # the way back is closed as long as a record uses one of them
    res = inst.manage("migrate", "--database", "operator", "banking", "0064_papers", check=False)
    assert res.returncode != 0 and "E-CURRENCY-HISTORY" in res.stdout + res.stderr
