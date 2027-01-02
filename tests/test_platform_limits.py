"""Step 6 (OD-171 to OD-173; R-055 to R-058, R-143 to R-148, R-217, R-218; criteria 20.2, 20.3, 20.5, 20.7, 20.9, 20.12 to 20.15, 20.18, 20.19): the amounts of
the AI that the platform calls, asked of the database as the Worker asks it, with invented amounts and a clock that the test sets. No AI service takes part:
a call is the reservation before it and what is said of it afterwards. Amounts stand in millionths of a US dollar. Synthetic data only."""
import json
import threading
from datetime import datetime, timedelta, timezone

import psycopg
import pytest

from .platform_world import platform
from .test_r1c_clients import did, use
from .test_rights import GMAIL, NAME, admin, by, me, sign_in
from .test_wp02_intake import at
from .test_wp09a_backup import binding_of, bk_login

MODEL = "synthetic-model-1"
USD = 1_000_000
PRICE = {"model": MODEL, "input_usd": "1", "output_usd": "5", "cache_read_usd": "0.1", "cache_write_usd": "1", "source": "Synthetic price list"}


def month(d, n=1):
    """The first moment, by UTC, of the n-th month after the one of ``d``."""
    k = d.year * 12 + d.month - 1 + n
    return datetime(k // 12, k % 12 + 1, 1, tzinfo=timezone.utc)


M1 = month(datetime.now(timezone.utc), 1)  # the sign-ins of the world stand before it
M2, M3, M4 = month(M1), month(M1, 2), month(M1, 3)


def clock(w, when):
    at(w["inst"], when)
    sign_in(w, "ada")  # a session does not last over a month


def step(w, name, conn=None, **p):
    q, a = "SELECT tfai_bk.ai_step(%s::jsonb, %s, %s::jsonb)", [json.dumps(w["binding"]), name, json.dumps(p)]
    if conn is not None:
        return conn.execute(q, a).fetchone()[0]
    with psycopg.connect(bk_login(w["inst"]), autocommit=True) as c:
        return c.execute(q, a).fetchone()[0]


def start(w, co):
    """A run for this company: the work of the others is not due."""
    inst = w["inst"]
    inst.sql("UPDATE tfai_ai_run SET state = 'DONE', closed_at = made_at WHERE of_company = %s AND state = 'OPEN'", [w[co]])
    inst.sql("INSERT INTO tfai_ai_look (of_company, looked_at, next_at) SELECT s.company_id, tfai_clock(), tfai_clock() + interval '9 days' FROM tfai_store s "
             "ON CONFLICT (of_company) DO UPDATE SET looked_at = excluded.looked_at, next_at = excluded.next_at")
    inst.sql("UPDATE tfai_ai_look SET next_at = tfai_clock() WHERE of_company = %s", [w[co]])
    r = did(step(w, "NEXT"))["result"]
    assert r and r["company"] == inst.sql("SELECT legal_name FROM tfai_company WHERE id = %s", [w[co]])[0][0], (co, r)
    return {"run_id": r["run_id"], "token": r["token"]}


def cost(usd):
    """The numbers of a call whose highest cost is this amount."""
    return {"input_tokens": round(usd * USD) - 5, "output_tokens": 1}


def reserve(w, run, usd, conn=None, **more):
    return step(w, "RESERVE", conn, **run, **cost(usd), **more)


def spent(w, run, call, usd):
    return did(step(w, "SPENT", run_id=run["run_id"], call_id=call,
                    usage={"input_tokens": round(usd * USD), "output_tokens": 0, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0}))


def used(w, n, source="PLATFORM"):
    return w["inst"].sql("SELECT tfai_ai_used(%s, %s, tfai_ai_month())", [me(w, n)["id"], source])[0][0]


def calls(w):
    return w["inst"].sql("SELECT count(*) FROM tfai_ai_call")[0][0]


def allow(w, n, cents):
    did(admin(w, "ai_allowance_set", user_id=me(w, n)["id"], month_cents=cents))


def total(w, cents, on=True):
    did(admin(w, "platform_settings_set", platform_ai=on, ai_month_cents=cents, ai_model=MODEL))


@pytest.fixture(scope="module")
def lw(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "plm")
    inst = w["inst"]
    w["binding"] = binding_of(inst)
    w["K3"] = did(by(w, "ada", "company_create", legal_name="CO-RGM Synthetic", code="RGM"))["company_id"]
    did(by(w, "admin", "cpa_admit", gmail=GMAIL["ben"], name=NAME["ben"]))
    w["B1"] = did(use(w, sign_in(w, "ben"), "company_create", legal_name="CO-RGN Synthetic", code="RGN"))["company_id"]
    for n in ("ada", "ben"):
        inst.cred(me(w, n))
    # the platform's Drive as the Worker leaves it after the connection; no file is asked for here
    inst.sql("INSERT INTO tfai_platform_drive (purpose, sealed, key_mark, account_sha256, root_id, connected_by_id, connected_at) "
             "VALUES ('FILES', repeat('s', 40), repeat('a', 16), repeat('b', 64), 'synthetic-root', %s, tfai_clock())", [w["admin"]["id"]])
    inst.sql("SELECT tfai_store_open_all()")
    assert inst.sql("SELECT count(*) FROM tfai_store")[0][0] == 4
    clock(w, M1 + timedelta(days=4))
    did(admin(w, "ai_price_set", first_day=M1.date().isoformat(), **PRICE))
    return w


# 20.18, 20.15
def test_without_the_switch_the_allowance_or_a_price_nothing_is_asked_for(lw):
    assert did(step(lw, "NEXT"))["result"] is None  # the platform's AI is off
    assert did(use(lw, lw["s"]["ada"], "ai_costs"))["platform_on"] is False
    total(lw, 10_000)
    assert did(step(lw, "NEXT"))["result"] is None  # on, and the allowance of a new CPA is 0
    page = did(use(lw, lw["s"]["ada"], "ai_costs"))
    assert (page["platform_on"], page["allowance_cents"], page.get("source")) == (True, 0, None)
    allow(lw, "ada", 500)
    run = start(lw, "K1")
    assert did(reserve(lw, run, 1))["result"]["model"] == MODEL
    r = admin(lw, "platform_settings_set", ai_model="synthetic-model-2")
    assert (r["ok"], r["code"]) == (False, "E-AI-PRICE")
    assert calls(lw) == 1 and used(lw, "ada") == USD


# 20.3
def test_of_two_calls_at_the_same_moment_only_the_one_that_fits_is_made(lw):
    before, n = used(lw, "ada"), calls(lw)
    allow(lw, "ada", 250)  # 1.00 is reserved, 1.50 are free, each of the two may cost 1.00
    one, two = start(lw, "K2"), start(lw, "K3")
    said = {}
    with psycopg.connect(bk_login(lw["inst"])) as a:
        said["a"] = reserve(lw, one, 1, conn=a)
        t = threading.Thread(target=lambda: said.update(b=reserve(lw, two, 1)))
        t.start()
        t.join(1.5)
        assert t.is_alive() and "b" not in said  # it waits until the amount of the first one stands
        a.commit()
        t.join(30)
    assert said["a"]["ok"] is True and (said["b"]["ok"], said["b"]["code"]) == (False, "E-AI-ALLOWANCE")
    assert (used(lw, "ada") - before, calls(lw) - n) == (USD, 1)
    state, code = lw["inst"].sql("SELECT state, code FROM tfai_ai_run WHERE id = %s", [two["run_id"]])[0]
    assert (state, code) == ("WAITING", "E-AI-ALLOWANCE")


# 20.2, 20.5
def test_what_waited_for_the_amount_goes_on_in_the_order_of_arrival(lw):
    inst = lw["inst"]
    notices = did(use(lw, lw["s"]["ada"], "ai_costs"))["notices"]
    assert "REACHED" in notices
    assert "REACHED" in did(admin(lw, "platform_settings"))["ai"]["accounts"][str(me(lw, "ada")["id"])]["notices"]
    later = inst.sql("SELECT next_at FROM tfai_ai_look WHERE of_company = %s", [lw["K3"]])[0][0]
    assert later == M2  # without a higher amount the next month brings the work back
    names = [f"pf_{c * 32}" for c in "cab"]
    for k, f in enumerate(names):
        inst.sql("INSERT INTO tfai_store_file (company_id, id, role, path, name, media_type, made_at) VALUES (%s, %s, 'INBOX', '2026', %s, 'application/pdf', tfai_clock() + %s)",
                 [lw["K3"], f, f"Synthetic {k}.pdf", timedelta(minutes=k)])
    allow(lw, "ada", 1000)  # the CPA asked for more
    assert inst.sql("SELECT next_at <= tfai_clock() FROM tfai_ai_look WHERE of_company = %s", [lw["K3"]])[0][0]
    assert did(use(lw, lw["s"]["ada"], "ai_costs"))["notices"] == {}
    items = [{"year": 2026, "step": "INBOX", "what": "INBOX_CHECK", "id": f, "name": "Synthetic"} for f in sorted(names)]
    for f in names:
        run = start(lw, "K3")
        assert did(step(lw, "PICK", **run, items=items))["result"]["id"] == f
        items = [i for i in items if i["id"] != f]
        did(step(lw, "CLOSE", **run, state="DONE"))
    # what does not fit any more ends the run and is due again on the first day of the new month
    run = start(lw, "K3")
    assert [reserve(lw, run, 1.9).get("code") for _ in range(6)] == [None] * 4 + ["E-AI-ALLOWANCE", "E-AI-ENDED"]
    assert used(lw, "ada") <= 1000 * 10_000
    assert inst.sql("SELECT next_at FROM tfai_ai_look WHERE of_company = %s", [lw["K3"]])[0][0] == M2


# 20.13, 20.9, 20.14
def test_a_call_counts_in_the_month_of_its_start_with_the_price_of_that_day(lw):
    inst = lw["inst"]
    allow(lw, "ada", 5000)
    did(admin(lw, "ai_price_set", first_day=M2.date().isoformat(), **{**PRICE, "input_usd": "2", "cache_write_usd": "2"}))
    clock(lw, M2 - timedelta(seconds=10))
    before = used(lw, "ada")
    run = start(lw, "K1")
    call = did(reserve(lw, run, 1))["result"]["call_id"]
    clock(lw, M2 + timedelta(seconds=50))
    spent(lw, run, call, 0.5)
    old = M1.strftime("%Y-%m")
    month_, amount, day = inst.sql("SELECT month, spent, price_day FROM tfai_ai_call WHERE id = %s", [call])[0]
    assert (month_, amount, day) == (old, USD // 2, M1.date())  # the price of its start
    assert used(lw, "ada") == 0  # the new month begins with the full amount
    assert inst.sql("SELECT tfai_ai_used(%s, 'PLATFORM', %s)", [me(lw, "ada")["id"], old])[0][0] == before + USD // 2
    # the new price; three companies of one CPA in one amount
    for co, tokens in (("K1", 0.1), ("K2", 0.2), ("K3", 0.3)):
        r = start(lw, co)
        c = did(reserve(lw, r, tokens))["result"]["call_id"]
        assert inst.sql("SELECT reserved FROM tfai_ai_call WHERE id = %s", [c])[0][0] == 2 * (round(tokens * USD) - 5) + 5
        spent(lw, r, c, tokens)
    page = did(use(lw, lw["s"]["ada"], "ai_costs"))
    assert {c["name"]: c["used"] for c in page["companies"]} == {"CO-RGK Synthetic": 200_000, "CO-RGL Synthetic": 400_000, "CO-RGM Synthetic": 600_000}
    assert page["used"] == sum(c["used"] for c in page["companies"]) == 1_200_000
    # a price of a day that has calls stays, and with it every earlier amount
    r = admin(lw, "ai_price_set", first_day=(M2 - timedelta(days=1)).date().isoformat(), **{**PRICE, "input_usd": "9"})
    assert r["code"] == "E-AI-PRICE-USED"
    assert inst.sql("SELECT spent FROM tfai_ai_call WHERE id = %s", [call])[0][0] == USD // 2


# 20.7
def test_the_bill_of_a_month_stands_beside_the_own_figure(lw):
    old = M1.strftime("%Y-%m")
    assert admin(lw, "ai_bill_set", month=M2.strftime("%Y-%m"), cents=100)["code"] == "E-INPUT"  # it is not over
    mine = lw["inst"].sql("SELECT tfai_ai_used(NULL, 'PLATFORM', %s)", [old])[0][0]
    r = did(admin(lw, "ai_bill_set", month=old, cents=1234))
    assert (r["bill_cents"], r["used"]) == (1234, mine)
    row = next(m for m in did(admin(lw, "platform_settings"))["ai"]["months"] if m["month"] == old)
    assert (row["bill_cents"], row["used"]) == (1234, mine) and row["calls"] > 0
    assert use(lw, lw["s"]["ada"], "ai_bill_set", month=old, cents=1)["ok"] is False


# 20.12
def test_a_call_without_an_answer_counts_and_is_repeated_at_most_twice(lw):
    inst = lw["inst"]
    clock(lw, M3 + timedelta(days=2))
    run, last = start(lw, "K1"), {}
    ids = []
    for _ in range(3):
        c = did(reserve(lw, run, 0.4, **last))["result"]["call_id"]
        did(step(lw, "UNCLEAR", run_id=run["run_id"], call_id=c))
        ids.append(c)
        last = {"retry_of": str(c)}
    each = inst.sql("SELECT reserved FROM tfai_ai_call WHERE id = %s", [ids[0]])[0][0]
    assert used(lw, "ada") == 3 * each  # each repeat has its own reservation, and none is given free
    assert reserve(lw, run, 0.4, **last)["code"] == "E-AI-NO-ANSWER"
    assert inst.sql("SELECT array_agg(attempt ORDER BY id), count(retry_of) FROM tfai_ai_call WHERE id = ANY (%s)", [ids])[0] == ([1, 2, 3], 2)
    assert [u["call_id"] for u in did(admin(lw, "platform_settings"))["ai"]["unclear"]][:3] == ids[::-1]
    did(admin(lw, "ai_call_settle", call_id=ids[0], usd="0.25"))  # as the records of the service say
    did(admin(lw, "ai_call_settle", call_id=ids[1], usd="0"))
    assert used(lw, "ada") == each + USD // 4
    assert admin(lw, "ai_call_settle", call_id=ids[0], usd="0")["code"] == "E-NOT-FOUND"


# 20.15, 20.19
def test_the_amount_of_the_platform_stops_every_account(lw):
    clock(lw, M4 + timedelta(days=2))
    did(admin(lw, "ai_price_set", first_day=M4.date().isoformat(), **PRICE))
    total(lw, 300)
    for n in ("ada", "ben"):
        allow(lw, n, 500)
    codes = []
    for co in ("K1", "B1", "K2", "B1", "K3"):
        run = start(lw, co)
        r = reserve(lw, run, 1.2)
        codes.append(r.get("code"))
        if r["ok"]:
            spent(lw, run, r["result"]["call_id"], 1.1)
    assert codes == [None, None, "E-AI-TOTAL", "E-AI-TOTAL", "E-AI-TOTAL"]
    assert (used(lw, "ada"), used(lw, "ben")) == (1_100_000, 1_100_000)  # nothing stays reserved in either amount
    run = start(lw, "B1")
    assert reserve(lw, run, 0.8)["ok"]  # exactly the rest
    assert used(lw, "ada") + used(lw, "ben") == 3 * USD
    assert reserve(lw, start(lw, "K1"), 0.001)["code"] == "E-AI-TOTAL"
    total(lw, 400)
    assert reserve(lw, start(lw, "K1"), 0.001)["ok"]


# 20.4
def test_a_notice_comes_before_the_amount_is_used_up(lw):
    allow(lw, "ben", 250)  # 1.90 of 2.50 are used
    run = start(lw, "B1")
    c = did(reserve(lw, run, 0.2))["result"]["call_id"]
    assert "NEAR" not in did(admin(lw, "platform_settings"))["ai"]["accounts"][str(me(lw, "ben")["id"])]["notices"]
    spent(lw, run, c, 0.15)
    told = did(admin(lw, "platform_settings"))["ai"]["accounts"][str(me(lw, "ben")["id"])]["notices"]
    assert "NEAR" in told and "REACHED" not in told
    sign_in(lw, "ben")
    assert "NEAR" in did(use(lw, lw["s"]["ben"], "ai_costs"))["notices"]
