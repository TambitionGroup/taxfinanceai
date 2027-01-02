"""TFAI-DEC-NEXT-007, step 7 of the next version, block 7.0a: "Match invoices" (banking 0068, press_run.sql; TFAI-NVR-002 R-281 to R-286; criteria 16.48 to
16.54, 16.56, 16.58 to 16.62 and 16.65). One press reads what waits in the Inbox, puts every invoice beside its line on the bank or card statement and
gives one list; a person confirms it, and only what was confirmed counts, has a number and a file name. The books of all these companies are kept in
Wave; what is booked in own books (16.55 to 16.57) joins with the ledger of block 7.4. Isolated synthetic instances in which nothing is accepted
beforehand; every expected number and amount is worked out here by hand. Synthetic data only. The page has its own tests in worker/test/match.test.mjs."""
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal as D

import psycopg
import pytest

from .platform_world import platform
from .test_inbox_change import BANK, BILLS, end, entry
from .test_invoice_review import JUNE, NAME, ai, another, counted, numbers, press, put_in, sold, state, years
from .test_r1c_clients import ag, client, cpa, cpa_no, cw, did, look, progress, use  # noqa: F401 (cw is the installation with the agent, client its signed-in client)
from .test_rights import by
from .test_wp02_intake import files, ok
from .test_wp05_chain import csv_import, new_account
from .test_wp13_invoices import GST, buy, export, refused, web
from .test_wp15_registers import CHART, gl, made, sheets

HALF = ("2025-06-10", "2025-12-31")  # the first statement of a company; the second goes on from there
SPRING = ("2026-01-01", "2026-03-31")


def company(w, name, card=False):
    """A company of its own for one group of tests, with the chart of accounts of the synthetic books, so that no line and no invoice of another group fits."""
    n = another(w, name, f"CO-{name} Synthetic", *JUNE)
    bk = n["bk"]
    n["name"] = f"CO-{name} Synthetic"
    n["card"] = new_account(bk, "5511", kind="CARD", name="Corporate card") if card else None
    if card:
        years(n, *JUNE)  # a new account confirms the settings once more, and the years follow them
    export(n, "Chart of Accounts\nExported 2026-06-30\nAccount Number,Account Name,Type,Status\n" + "".join(f"{c},{a},{t},Active\n" for c, a, t in CHART), "CHART_OF_ACCOUNTS",
           {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status"})
    n["inst"].dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
                  rules={"tolerances": {}, "ledger_accounts": {bk.acct: "1010", **({n["card"]: "2100"} if card else {})}, "fx_rates": []})
    assert web(n, "invoice_series_set", expense="T", income="Tam")["outcome"] == "RECORDED"
    return n


def bank(w, days, lines, opening="10000.00", acct=None):
    """One statement that is read and in balance; its closing balance, which the next one starts from. What is spent is negative; a card shows what is owed."""
    moved = sum(D(a) for _, _, a in lines)
    closing = str(D(opening) + (-moved if acct else moved))
    _, r = csv_import(w["bk"], acct or w["bk"].acct, *days, lines, opening, closing)
    assert (r["ok"], r["balance_state"]) == (True, "BALANCED"), r
    return closing


def paper(w, party, total, day, number=None, look="OK", account="5200", points=None, **kw):
    """An expense invoice of the Inbox that was read and looked at by the AI: (source, reading)."""
    src, rid = buy(w, party, total, day, confirm=False, **{"gst": GST if kw.get("tax") else None, "buyer": w.get("name", NAME), "number": number, **kw})
    ai(w, rid, look, **{k: v for k, v in (("account", account), ("points", points)) if v})
    return src, rid


def lst(w, year=2025, **p):
    return web(w, "invoice_press", fiscal_year=year, **p)


def rows(r, code=None):
    """The rows of one group, or of all of them, by the party."""
    return {x["party"]: x for g in r["groups"] if code in (None, g["code"]) and g["code"] != "READ" for x in g["rows"]}


def pick(x, **over):
    """What the page sends for a row that the person leaves as it stands."""
    line = x["key"].startswith("LINE:")
    r = {"key": x["key"], "record_id": x.get("record_id"), "account": x.get("account"), "payment": None if line else x.get("payment"), "person": x.get("person"),
         "lines": [y["token"] for y in x.get("lines", [])] if line or x.get("payment") == "BANK" else None, "seen": x["asks"], **over}
    return {k: v for k, v in r.items() if v is not None}


def confirm(w, *chosen, year=2025, who=None):
    r = w["inst"].web_call(who or w["bk"].owner, "invoice_press_confirm", company_id=w["bk"].cid, fiscal_year=year, rows=list(chosen))
    assert r.get("ok") is True, r
    return r


def left(r):
    return {x["key"]: x["code"] for x in r["left"]}


def names(w):
    """The names that the copies in the Processed folder get, by their invoice number."""
    return dict(w["inst"].sql("SELECT n.number, c.name FROM tfai_invoice_number n JOIN tfai_copy_name c ON c.company_id = n.company_id AND c.source_id = n.source_id WHERE n.company_id = %s AND n.state = 'GIVEN'", [w["bk"].cid]))


def lines_that_count(w):
    return w["inst"].sql("SELECT count(*) FILTER (WHERE tfai_line_counts(company_id, id)), count(*) FROM tfai_txn_line WHERE company_id = %s", [w["bk"].cid])[0]


def token(w, line):
    """A line as it stands now, the way the page names it: its id, its version and the version of its kind."""
    return w["inst"].sql("SELECT l.id || '.' || l.version_no || '.' || coalesce((SELECT max(c.version_no) FROM tfai_line_class c WHERE c.line_id = l.id), 0) FROM tfai_txn_line l WHERE l.id = %s", [line])[0][0]


def lock(w, on=True):
    if on:
        w["inst"].sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2025-06-10', '2026-05-31', 'LOCK', '{}', %s, now())", [w["bk"].cid, w["bk"].owner["id"]])
    else:
        w["inst"].sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [w["bk"].cid])


@pytest.fixture(scope="module")
def mw(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "prs", accept=False)
    w["inst"].as_delivered()  # a line of a statement counts only once a person confirmed it
    years(w, *JUNE)
    assert web(w, "invoice_series_set", expense="T", income="Tam")["outcome"] == "RECORDED"
    return w


# ---------------------------------------------------------------- 1. fifteen files, one list
FOUND = [("Acorn Tools", "41.10"), ("Birch Paper", "42.20"), ("Cedar Print", "43.30"), ("Dahlia Florist", "44.40"), ("Elm Hardware", "45.50"),
         ("Fir Lighting", "46.60"), ("Ginkgo Books", "47.70"), ("Hazel Office", "48.80"), ("Iris Cleaning", "49.90"), ("Juniper Signs", "51.00")]
OPEN = [("Kite Courier", "61.10"), ("Larch Mapping", "62.20"), ("Maple Posters", "63.30")]


@pytest.fixture(scope="module")
def fifteen(mw):
    w = company(mw, "MTA")
    for n, (party, total) in enumerate(FOUND, 1):
        paper(w, party, total, f"2025-07-{n:02d}", f"{party[0]}-{n}")
    for n, (party, total) in enumerate(OPEN, 1):
        paper(w, party, total, f"2025-10-{n:02d}", f"{party[0]}-{n}", kind="BILL")
    paper(w, "Nettle Crafts", "71.70", "2025-10-20", "N-1")
    src = w["inst"].register(w["bk"].usr, w["bk"].cid, b"%PDF-1.4 synthetic, not read yet", "not read yet.pdf", media="application/pdf")
    put_in(w, src, "21-Invoice-Expense/2025")
    w["closing"] = bank(w, HALF, [(f"2025-07-{n + 1:02d}", f"{party.split()[0].upper()} 0411", f"-{total}") for n, (party, total) in enumerate(FOUND, 1)] + [("2025-10-22", "POS PURCHASE 8841", "-71.70")])
    return w


# R-281 (16.48)
def test_fifteen_files_stand_in_four_groups_and_thirteen_are_ticked(fifteen):
    w = fifteen
    r = lst(w)
    assert r["counts"] == {"files": 15, "payment": 10, "open": 3, "question": 1, "read": 1, "booked": 0, "lines": 0}
    assert [(g["code"], g["count"], len(g["rows"]), g["more"]) for g in r["groups"]] == [("MATCHED", 10, 10, False), ("OPEN", 3, 3, False), ("QUESTION", 1, 1, False), ("READ", 1, 1, False), ("LINE", 0, 0, False)]
    assert (r["books"], r["locked"], r["can_confirm"], r["no_invoice"], r["persons"]) == ("WAVE", False, True, {"count": 0, "sums": []}, [{"key": "OWNER", "name": "The owner"}])
    found = rows(r, "MATCHED")
    assert {k: (x["total"], x["payment"], x["how"], [y["amount"] for y in x["lines"]], x["tick"]) for k, x in found.items()} == {k: (v, "BANK", "NAME", [v], True) for k, v in FOUND}
    assert len({x["lines"][0]["id"] for x in found.values()}) == 10  # no line stands for two of them
    assert {k: (x["total"], x["payment"], x["tick"], x["asks"]) for k, x in rows(r, "OPEN").items()} == {k: (v, "OPEN", True, []) for k, v in OPEN}
    q = rows(r, "QUESTION")["Nettle Crafts"]
    assert (q["asks"], q["tick"], q["payment"], q["lines"][0]["text"]) == (["AMOUNT_ONLY"], False, "BANK", "POS PURCHASE 8841")
    (u,) = r["groups"][3]["rows"]
    assert (u["name"], u["state"], u["key"][:6], "tick" in u) == ("not read yet.pdf", "READ", "PAPER:", False)
    # the list only shows: nothing has a number, no line counts, nothing is booked
    assert numbers(w) == [] and lines_that_count(w) == (0, 11)
    # one group alone, from its second row on
    only = lst(w, group="MATCHED", offset=8)["groups"]
    assert [(g["code"], g["count"], [x["party"] for x in g["rows"]], g["more"]) for g in only] == [("MATCHED", 10, ["Iris Cleaning", "Juniper Signs"], False)]


# R-281 (16.48), F-516, F-517: what is typed wrong is refused as a whole, with its field
def test_a_wrong_call_changes_nothing_and_names_its_field(fifteen):
    w = fifteen
    x = pick(rows(lst(w), "MATCHED")["Acorn Tools"])
    for bad, field in (({"rows": []}, "rows"), ({"rows": [x] * 51}, "rows"), ({"rows": [x, x]}, "rows"), ({"rows": [{**x, "amount": "41.10"}]}, "rows"), ({"rows": [{**x, "key": "SRC:1"}]}, "rows"),
                       ({"rows": [{**x, "payment": "CHEQUE"}]}, "payment"), ({"rows": [{k: v for k, v in x.items() if k != "payment"}]}, "payment"), ({"rows": [{**x, "lines": ["1.1.1"]}]}, "lines"),
                       ({"rows": [{**x, "lines": x["lines"] * 2}]}, "lines"), ({"rows": [{**x, "seen": "none"}]}, "rows")):
        code, got = refused(w, "invoice_press_confirm", fiscal_year=2025, **bad)
        assert (code.startswith("E-INPUT"), got) == (True, field), (bad, code, got)
    for bad, field in (({"group": "ALL"}, "group"), ({"view": "PRINT"}, "view"), ({"offset": -1}, "offset"), ({"view": "CHOOSE", "key": "SRC:1", "side": "EXPENSE"}, "key"), ({"view": "CHOOSE", "key": x["key"]}, "side")):
        assert refused(w, "invoice_press", fiscal_year=2025, **bad)[1] == field, bad
    # one row by one row: what does not fit stays on the list with its reason, and nothing is written
    other = "0" * 8 + "-0000-4000-8000-" + "0" * 12
    line = x["lines"][0].split(".")
    for bad, code in (({"key": "SRC:" + other}, "E-NOT-FOUND"), ({"lines": [f"{line[0]}.{int(line[1]) + 1}.{line[2]}"]}, "E-LINE-CHANGED"), ({"record_id": other}, "E-PRESS-CHANGED"), ({"account": ""}, "E-PRESS-ACCOUNT"),
                      ({"lines": []}, "E-PRESS-LINE")):
        r = confirm(w, {**x, **bad})
        assert (r["outcome"], [y["code"] for y in r["left"]]) == ("UNCHANGED", [code]), (bad, r)
    q = rows(lst(w), "QUESTION")["Nettle Crafts"]
    assert list(left(confirm(w, pick(q, seen=[]))).values()) == ["E-PRESS-CHANGED"]  # the question was not on the page of the person
    assert numbers(w) == [] and lines_that_count(w) == (0, 11)


# R-282 (16.50)
def test_twelve_of_thirteen_are_confirmed_and_the_row_without_a_tick_stays(fifteen):
    w = fifteen
    ticked = [x for x in rows(lst(w)).values() if x["tick"] and x["party"] != "Maple Posters"]
    r = confirm(w, *[pick(x) for x in ticked])
    assert (r["outcome"], r["confirmed"], r["counts"], r["left"], r["entries"], r["entries_left"]) == ("RECORDED", 12, {"invoices": 12, "payments": 0, "no_invoice": 0, "undone": 0, "lines": 10}, [], 0, [])
    totals = [v for _, v in FOUND] + [v for _, v in OPEN[:2]]
    assert [(x["number"], x["name"]) for x in r["numbers"]] == [(f"T-Y25-{n:04d}", f"T-Y25-{n:04d}_${v}.pdf") for n, v in enumerate(totals, 1)]
    assert names(w) == {x["number"]: x["name"] for x in r["numbers"]} and lines_that_count(w) == (10, 11)
    after = lst(w)
    assert after["counts"] == {"files": 3, "payment": 0, "open": 1, "question": 1, "read": 1, "booked": 0, "lines": 0}
    assert list(rows(after, "OPEN")) == ["Maple Posters"] and rows(after, "OPEN")["Maple Posters"]["tick"] is True
    got, waits = counted(w)
    assert (len(got), waits) == (12, 2) and {got[f"{p[0]}-{n}"]["payment"] for n, (p, _) in enumerate(FOUND, 1)} == {"PAID"}
    assert w["inst"].sql("SELECT rows, counts ->> 'invoices', confirmed_by_id FROM (SELECT jsonb_array_length(rows) AS rows, counts, confirmed_by_id FROM tfai_invoice_press WHERE company_id = %s) q", [w["bk"].cid]) == [(12, "12", w["bk"].owner["id"])]
    assert w["inst"].sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'PRESS_CONFIRMED'", [w["bk"].cid]) == [(1,)]


# R-284 (16.51)
def test_the_next_press_holds_only_what_nobody_decided_on(fifteen):
    w = fifteen
    before = names(w)
    paper(w, "Oak Frames", "81.10", "2026-01-12", "O-1", kind="BILL")
    paper(w, "Pine Stationery", "82.20", "2026-01-13", "P-1", kind="BILL")
    w["closing"] = bank(w, SPRING, [("2026-01-15", "OAK 0411", "-81.10")], opening=w["closing"])
    r = lst(w)
    assert r["counts"] == {"files": 5, "payment": 1, "open": 2, "question": 1, "read": 1, "booked": 0, "lines": 0}
    assert sorted(rows(r)) == ["Maple Posters", "Nettle Crafts", "Oak Frames", "Pine Stationery"]
    assert names(w) == before


# R-282 (16.52)
def test_two_devices_give_one_acceptance_and_the_second_hears_it(fifteen):
    w = fifteen
    x = pick(rows(lst(w))["Oak Frames"])
    for who in (w["bk"].owner, w["bk"].cpa):  # both are signed in before the race
        assert w["inst"].web_call(who, "invoice_press", company_id=w["bk"].cid, fiscal_year=2025)["ok"]
    with ThreadPoolExecutor(2) as pool:
        got = list(pool.map(lambda who: confirm(w, x, who=who), (w["bk"].owner, w["bk"].cpa)))
    one, two = sorted(got, key=lambda r: r["outcome"])
    assert (one["outcome"], one["confirmed"], [y["number"] for y in one["numbers"]]) == ("RECORDED", 1, ["T-Y25-0013"])
    assert (two["outcome"], two["numbers"], [(y["code"], y["number"]) for y in two["left"]]) == ("UNCHANGED", [], [("E-STATE-TRANSITION", "T-Y25-0013")])
    assert [n for n, _ in numbers(w)] == [f"T-Y25-{n:04d}" for n in range(1, 14)]


# R-283 (16.60)
def test_the_copies_of_an_earlier_version_are_renamed_only_by_the_press(fifteen):
    w, inst = fifteen, fifteen["inst"]
    new = names(w)
    assert len(new) == 13 and web(w, "processed_list")["to_rename"] == 0
    # as an earlier version left them: the number alone
    inst.sql("UPDATE tfai_copy_name c SET name = n.number || '.pdf', named_at = now() FROM tfai_invoice_number n WHERE n.company_id = c.company_id AND n.source_id = c.source_id AND c.company_id = %s", [w["bk"].cid])
    # three of the invoices came out of one archive: it holds several numbers and keeps its name
    box = inst.register(w["bk"].usr, w["bk"].cid, b"synthetic archive with three invoices", "three in one.txt")
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_derivation (company_id, id, parent_source_id, container_source_id, method, method_version, path, depth, outcome, source_id, file_id, sha256, size_bytes, receipt_id, agent_id, recorded_at) "
                  "SELECT n.company_id, gen_random_uuid(), %s, %s, 'ZIP_MEMBER', 'synthetic', n.number || '.pdf', 1, 'REGISTERED', n.source_id, 'SYN' || n.no, repeat('0', 64), 1, gen_random_uuid(), gen_random_uuid(), now() "
                  "FROM tfai_invoice_number n WHERE n.company_id = %s AND n.no <= 3", [box, box, w["bk"].cid])
    assert web(w, "processed_list")["to_rename"] == 13
    r = web(w, "processed_list", view="RENAME")
    assert (r["count"], r["can_rename"], {x["number"]: (x["name"], x["new_name"]) for x in r["files"]}) == (13, True, {k: (f"{k}.pdf", v) for k, v in new.items()})
    assert [(x["name"], x["numbers"]) for x in r["kept"]] == [("three in one.txt", ["T-Y25-0001", "T-Y25-0002", "T-Y25-0003"])]
    assert set(names(w).values()) == {f"{k}.pdf" for k in new}  # to look at the names renames nothing
    ids = [x["source_id"] for x in r["files"]]
    assert refused(w, "copy_rename", source_ids=[])[1] == refused(w, "copy_rename", source_ids=["1"])[1] == "source_ids"
    for some, files, rest in ((ids[:10], 10, 3), (ids, 3, 0)):
        r = web(w, "copy_rename", source_ids=some)
        assert (r["outcome"], r["files"], r["left"]) == ("RECORDED", files, rest)
    assert web(w, "copy_rename", source_ids=ids)["outcome"] == "UNCHANGED" and names(w) == new
    assert inst.sql("SELECT count(*) FROM tfai_copy_name WHERE company_id = %s AND named_at IS NULL", [w["bk"].cid]) == [(13,)]  # the Drive agent has them to do


# ---------------------------------------------------------------- 2. one line for several invoices, several lines for one, a payment that comes later
# R-281 (16.49)
def test_one_line_pays_three_invoices_and_two_lines_pay_one(mw):
    w = company(mw, "MTB")
    for n, day in enumerate(("2025-08-01", "2025-08-11", "2025-08-21"), 1):
        paper(w, "Rowan Printing", "113.00", day, f"R-{n}", subtotal="100.00", tax="13.00")
    paper(w, "Sorrel Repairs", "226.00", "2025-09-01", "S-1", subtotal="200.00", tax="26.00")
    bank(w, HALF, [("2025-08-25", "ROWAN PRINTING", "-339.00"), ("2025-09-05", "SORREL REPAIRS", "-100.00"), ("2025-09-12", "SORREL REPAIRS", "-126.00")])
    r = lst(w)
    assert (r["counts"]["payment"], r["counts"]["files"], r["counts"]["lines"]) == (4, 4, 0)
    all_rows = [x for g in r["groups"] for x in g["rows"]]
    three, one = [x for x in all_rows if x["how"] == "TOGETHER"], [x for x in all_rows if x["how"] == "PARTS"]
    assert (len(three), len(one), len({x["lines"][0]["id"] for x in three}), [y["amount"] for y in one[0]["lines"]]) == (3, 1, 1, ["100.00", "126.00"])
    assert all(sorted(x["with"]) == sorted(y["key"] for y in three if y is not x) for x in three)
    # two of the three alone: the line would pay more than they come to
    r = confirm(w, *[pick(x) for x in three[:2]])
    assert (r["outcome"], left(r)) == ("UNCHANGED", {x["key"]: "E-PRESS-TOGETHER" for x in three[:2]}) and numbers(w) == []
    r = confirm(w, *[pick(x) for x in three + one])
    assert (r["confirmed"], r["counts"]["lines"], r["left"]) == (4, 3, []) and lines_that_count(w) == (3, 3)
    assert lst(w)["counts"] == {"files": 0, "payment": 0, "open": 0, "question": 0, "read": 0, "booked": 0, "lines": 0}
    got, _ = counted(w)
    assert {k: (x["payment"], x["itc"]) for k, x in got.items()} == {"R-1": ("PAID", 1300), "R-2": ("PAID", 1300), "R-3": ("PAID", 1300), "S-1": ("PAID", 2600)}


# R-284 (16.56, the part without own books): a bill that was confirmed as not paid, and its payment on a later statement
def test_the_payment_of_an_earlier_bill_comes_without_a_second_number(mw):
    w = company(mw, "MTC")
    paper(w, "Quarry Stone", "90.40", "2025-12-05", "Q-77", kind="BILL")
    closing = bank(w, HALF, [("2025-12-31", "MONTHLY ACCOUNT FEE", "-12.00")])
    x = rows(lst(w), "OPEN")["Quarry Stone"]
    assert confirm(w, pick(x))["counts"] == {"invoices": 1, "payments": 0, "no_invoice": 0, "undone": 0, "lines": 0}
    assert lst(w)["counts"]["files"] == 0
    bank(w, SPRING, [("2026-01-10", "QUARRY STONE Q-77", "-90.40")], opening=closing)
    r = lst(w)
    assert (r["counts"]["booked"], r["counts"]["files"], r["counts"]["lines"]) == (1, 0, 0)
    d = rows(r, "MATCHED")["Quarry Stone"]
    assert (d["key"][:4], d["booked"], d["given"], d["payment"], d["tick"], d["lines"][0]["confirmed"]) == ("DOC:", True, "T-Y25-0001", "BANK", True, False)
    r = confirm(w, pick(d))
    assert (r["counts"], r["numbers"]) == ({"invoices": 0, "payments": 1, "no_invoice": 0, "undone": 0, "lines": 1}, [])
    got, _ = counted(w)
    assert (len(got), got["Q-77"]["payment"], numbers(w), lst(w)["counts"]["booked"]) == (1, "PAID", [("T-Y25-0001", "GIVEN")], 0)


# R-281: an invoice to a customer, and what the customer paid
def test_an_income_invoice_finds_the_money_that_came_in(mw):
    w = mw
    sold(w, "Acme Industrial", "113.00", "2025-08-01", "3001", tax="13.00", subtotal="100.00")
    bank(w, HALF, [("2025-08-20", "ACME INDUSTRIAL 3001", "113.00")])
    x = rows(lst(w), "MATCHED")["Acme Industrial"]
    assert (x["side"], x["number"], x["account"], x["account_by"], x["payment"], x["tick"]) == ("INCOME", "3001", "4000", "ONLY", "BANK", True)
    r = confirm(w, pick(x))
    assert [(y["number"], y["name"]) for y in r["numbers"]] == [("Tam-Y25-0001", "Tam-Y25-0001_$113.00.pdf")]
    assert w["inst"].sql("SELECT class FROM tfai_line_class WHERE company_id = %s AND line_id = %s ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, x["lines"][0]["id"]]) == [("REVENUE_RECEIPT",)]
    assert counted(w, side="INCOME")[0]["3001"]["payment"] == "PAID"


# ---------------------------------------------------------------- 3. the names of the copies
# R-283 (16.53, 16.54)
def test_the_name_is_number_sign_and_amount_and_follows_a_correction(mw):
    w, inst = company(mw, "MTD"), mw["inst"]
    inst.bank_rates(("USD", "2025-08-05", "1.4000"), ("CNY", "2025-08-05", "0.1900"), ("EUR", "2025-08-05", "1.6000"))
    src = {}
    for party, total, currency, kind in (("Aspen Labels", "113.00", "CAD", "RECEIPT"), ("Banyan Parts", "800.00", "CNY", "RECEIPT"), ("Clover Media", "45.20", "USD", "RECEIPT"), ("Dogwood Design", "20.00", "EUR", "RECEIPT"),
                                         ("Aspen Labels", "-20.00", "CAD", "BILL")):
        src[currency if D(total) > 0 else "CREDIT"] = paper(w, party, total, "2025-08-05", f"X-{len(src) + 1}", currency=currency, kind=kind)[0]
    at = {x["source_id"]: x for g in lst(w)["groups"] for x in g["rows"]}
    assert [at[y]["total"] for y in src.values()] == ["113.00", "800.00", "45.20", "20.00", "-20.00"]
    r = confirm(w, *[pick(at[y], payment="OPEN", lines=None) for y in src.values()])
    assert (r["confirmed"], r["left"]) == (5, []), r
    want = {"CAD": "T-Y25-0001_$113.00.pdf", "CNY": "T-Y25-0002-CNY_Y800.00.pdf", "USD": "T-Y25-0003-USD_U45.20.pdf", "EUR": "T-Y25-0004-EUR_EUR20.00.pdf", "CREDIT": "T-Y25-0005_$-20.00.pdf"}

    def copy(k):
        return inst.sql("SELECT c.name, s.original_filename FROM tfai_source_record s LEFT JOIN tfai_copy_name c ON c.source_id = s.id WHERE s.id = %s", [src[k]])[0]

    was = {k: copy(k)[1] for k in src}
    assert {k: copy(k)[0] for k in src} == want and web(w, "processed_list")["to_rename"] == 0
    # a corrected total: the same number, the new amount
    assert press(w, src["CAD"], values={"total": "118.00"}, reason="The total was misread")["number"] == "T-Y25-0001"
    assert copy("CAD")[0] == "T-Y25-0001_$118.00.pdf"
    # rejected: the former name, and the number is void for good
    press(w, src["USD"], "REJECTED", reason="Not for this company")
    assert copy("USD")[0] == was["USD"] and dict(numbers(w))["T-Y25-0003-USD"] == "VOID"
    assert {k: copy(k)[1] for k in src} == was  # the name it came with stays, whatever the copy is called


# ---------------------------------------------------------------- 4. the books are kept in Wave
# R-282 (16.58)
def test_what_wave_lacks_goes_to_the_entries_to_make_there_and_nothing_is_booked_here(mw):
    w, inst = company(mw, "MTE"), mw["inst"]
    gl(w, [("2025-07-02", "Umber Tiles U-1", {"5200": "84.10", "1010": "-84.10"}), ("2025-12-31", "Office supplies", {"5200": "9.00", "1010": "-9.00"})], *HALF)
    for party, total, day, number in (("Umber Tiles", "84.10", "2025-07-01", "U-1"), ("Violet Rentals", "85.20", "2025-07-05", "V-1"), ("Willow Garden", "86.30", "2025-07-09", "W-1")):
        paper(w, party, total, day, number, kind="BILL")
    bank(w, HALF, [("2025-07-02", "UMBER U-1", "-84.10"), ("2025-07-06", "VIOLET V-1", "-85.20"), ("2025-12-31", "STAPLES 9", "-9.00")])
    web(w, "invoice_reconcile", fiscal_year=2025, side="EXPENSE")
    r = lst(w)
    assert (r["books"], r["counts"]["payment"], r["counts"]["open"]) == ("WAVE", 2, 1)
    r = confirm(w, *[pick(x) for x in rows(r).values() if x["key"].startswith("SRC:")])
    assert (r["counts"]["invoices"], r["counts"]["lines"], r["entries"], r["entries_left"]) == (3, 2, 2, [])
    def todo():
        return inst.ok(w["bk"].owner, "ledger_change_list", company_id=w["bk"].cid)["requests"]
    assert len(todo()) == 2 and inst.sql("SELECT count(*) FROM tfai_entry WHERE company_id = %s", [w["bk"].cid]) == [(0,)]
    got, _ = counted(w)
    assert {k: x["ledger"] for k, x in got.items()} == {"U-1": "MATCHED", "V-1": "INSTRUCTED", "W-1": "INSTRUCTED"}
    # the same list once more asks for no second entry
    assert lst(w)["counts"]["files"] == 0 and len(todo()) == 2


# ---------------------------------------------------------------- 5. who may
# R-282 (16.59)
def test_an_ai_only_looks_and_a_person_confirms(mw):
    w, inst = company(mw, "MTF"), mw["inst"]
    paper(w, "Yarrow Supplies", "33.10", "2025-07-03", "Y-1")
    see = inst.call(w["bk"].owner, "invoice_press", company_id=w["bk"].cid, fiscal_year=2025)
    assert see["ok"] and see["counts"]["open"] == 1
    x = pick(rows(see)["Yarrow Supplies"])
    for tool, p in (("invoice_press_confirm", {"fiscal_year": 2025, "rows": [x]}), ("invoice_collect", {"fiscal_year": 2025}), ("copy_rename", {"source_ids": [x["key"][4:]]})):
        r = inst.call(w["bk"].owner, tool, company_id=w["bk"].cid, **p)
        assert (r["ok"], r["code"]) == (False, "E-CONFIRM-PERSON"), (tool, r)
    assert numbers(w) == [] and confirm(w, x, who=w["bk"].cpa)["confirmed"] == 1


# R-282 (16.59): on the platform the CPA confirms and the user of the CPA looks
def test_a_user_of_a_cpa_sees_the_list_and_the_server_refuses_the_press(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "prsplat")
    r = did(by(w, "uma", "invoice_press", "K1", fiscal_year=2026))
    assert r["can_confirm"] is False
    x = {"key": "SRC:00000000-0000-4000-8000-000000000000", "payment": "OPEN"}
    for tool, p in (("invoice_press_confirm", {"fiscal_year": 2026, "rows": [x]}), ("invoice_collect", {"fiscal_year": 2026}), ("copy_rename", {"source_ids": [x["key"][4:]]})):
        r = by(w, "uma", tool, "K1", **p)
        assert (r["ok"], r["code"]) == (False, "E-AUTH-ROLE"), (tool, r)
    assert did(by(w, "ada", "invoice_press", "K1", fiscal_year=2026))["can_confirm"] is True
    r = did(by(w, "ada", "invoice_press_confirm", "K1", fiscal_year=2026, rows=[x]))
    assert (r["outcome"], left(r)) == ("UNCHANGED", {x["key"]: "E-NOT-FOUND"})
    assert by(w, "uri", "invoice_press", "K1", fiscal_year=2026)["code"] == "E-NOT-FOUND"  # another company of the same CPA


# ---------------------------------------------------------------- 6. purchases without an invoice
@pytest.fixture(scope="module")
def none(mw):
    w = company(mw, "MTG", card=True)
    w["owed"] = bank(w, HALF, [("2025-07-14", "TOOLSHED 22", "-56.50"), ("2025-07-20", "PAPERIE", "-20.00"), ("2025-08-01", "PAYMENT RECEIVED", "300.00")], opening="400.00", acct=w["card"])
    bank(w, HALF, [("2025-08-01", "CARD PAYMENT", "-300.00"), ("2025-08-29", "MONTHLY ACCOUNT FEE", "-12.00"), ("2025-09-15", "RECEIVER GENERAL", "-400.00")])
    return w


def missing(w):
    return {str(r) for r, in w["inst"].sql("SELECT ref FROM tfai_paper_missing(%s) WHERE ref LIKE 'LINE:%%'", [w["bk"].cid])}


# R-285 (16.61)
def test_a_purchase_without_an_invoice_is_recorded_as_paid_and_its_paper_is_not_asked_any_more(none):
    w = none
    r = lst(w)
    assert r["counts"] == {"files": 0, "payment": 0, "open": 0, "question": 0, "read": 0, "booked": 0, "lines": 2}
    a, b = rows(r, "LINE")["TOOLSHED 22"], rows(r, "LINE")["PAPERIE"]
    assert [(x["total"], x["needs"], x["tick"]) for x in (a, b)] == [("56.50", ["account"], False), ("20.00", ["account"], False)]
    # without an account it stays on the list; an account the company does not have is named
    assert left(confirm(w, pick(a), pick(b, account="9999"))) == {a["key"]: "E-PRESS-ACCOUNT", b["key"]: "E-ACCOUNT-UNMAPPED"}
    r = confirm(w, pick(a, account="5200", note="Cash register without a receipt"))
    assert (r["counts"], r["numbers"], r["left"]) == ({"invoices": 0, "payments": 0, "no_invoice": 1, "undone": 0, "lines": 1}, [], [])
    after = lst(w, view="NO_INVOICE")
    assert after["no_invoice"] == {"count": 1, "sums": [{"currency": "CAD", "total": "56.50"}]}
    assert [(x["key"], x["text"], x["amount"], x["account"], x["note"], x["bank_account"]) for x in after["rows"]] == [(a["key"], "TOOLSHED 22", "56.50", "5200", "Cash register without a receipt", "Corporate card")]
    # no document stands for it: no tax is claimed, and the paper is not asked for
    assert w["inst"].sql("SELECT count(*) FROM tfai_supplier_document WHERE company_id = %s", [w["bk"].cid]) == [(0,)] and missing(w) == set()
    assert left(confirm(w, pick(a, account="5200"))) == {a["key"]: "E-STATE-TRANSITION"}
    s = sheets(w, "MISSING_DOCUMENTS", 2025)["Purchases without an invoice"]
    assert [(str(x[0]), x[1], x[5]) for x in s[:1]] == [("2025-07-14", "TOOLSHED 22", "5200")] and any("56.50" in str(v) or v == 5650 for v in s[0])
    # taken back with a reason: the paper is asked for again; marked once more, and with it the second line
    assert left(confirm(w, {"key": a["key"], "undo": True})) == {a["key"]: "E-INPUT-REASON"}
    r = confirm(w, {"key": a["key"], "undo": True, "reason": "The receipt is expected"})
    assert (r["counts"]["undone"], lst(w)["no_invoice"]["count"], missing(w)) == (1, 0, {a["key"]})
    again = rows(lst(w), "LINE")
    assert confirm(w, pick(again["TOOLSHED 22"], account="5200"), pick(again["PAPERIE"], account="5300"))["counts"]["no_invoice"] == 2
    assert lst(w)["no_invoice"] == {"count": 2, "sums": [{"currency": "CAD", "total": "76.50"}]} and lst(w)["counts"]["lines"] == 0


# R-285: the account a person gave for this text comes by itself with the next line
def test_the_next_line_of_the_same_shop_brings_its_account(none):
    w = none
    w["owed"] = bank(w, SPRING, [("2026-01-20", "PAPERIE", "-21.00")], opening=w["owed"], acct=w["card"])
    x = rows(lst(w), "LINE")["PAPERIE"]
    assert (x["account"], x["account_by"], x["needs"], x["tick"]) == ("5300", "PARTY", [], False)  # a purchase without an invoice is never ticked by the program
    assert confirm(w, pick(x))["counts"]["no_invoice"] == 1


# R-286 (16.62)
def test_the_receipt_that_arrives_later_replaces_the_mark_and_the_cost_counts_once(none):
    w = none
    paper(w, "Toolshed Supply", "56.50", "2025-07-14", "TS-1", subtotal="50.00", tax="6.50")
    x = rows(lst(w), "MATCHED")["Toolshed Supply"]
    assert (x["how"], x["lines"][0]["text"], x["lines"][0]["marked"], x["tick"]) == ("NAME", "TOOLSHED 22", True, True)
    r = confirm(w, pick(x))
    assert (r["counts"], [y["name"] for y in r["numbers"]]) == ({"invoices": 1, "payments": 0, "no_invoice": 0, "undone": 0, "lines": 1}, ["T-Y25-0001_$56.50.pdf"])
    assert lst(w)["no_invoice"] == {"count": 2, "sums": [{"currency": "CAD", "total": "41.00"}]}
    got, _ = counted(w)
    assert [(k, d["payment"], d["itc"]) for k, d in got.items()] == [("TS-1", "PAID", 650)]
    src = x["source_id"]
    assert w["inst"].sql("SELECT state, source_id::text FROM tfai_line_no_invoice WHERE company_id = %s AND line_id = %s ORDER BY version_no DESC LIMIT 1", [w["bk"].cid, x["lines"][0]["id"]]) == [("ENDED", src)]
    # the line is used: another paper cannot take it as well
    paper(w, "Ulex Ropes", "56.50", "2025-07-30", "UX-1", kind="BILL")
    y = rows(lst(w), "OPEN")["Ulex Ropes"]
    assert left(confirm(w, pick(y, payment="BANK", lines=[token(w, x["lines"][0]["id"])]))) == {y["key"]: "E-PRESS-LINE-USED"}
    assert "TOOLSHED 22" not in {z["text"] for z in lst(w, view="CHOOSE", key=y["key"], side="EXPENSE")["rows"]}


# R-286 (16.65)
def test_a_paper_with_another_party_name_is_added_to_its_purchase(none):
    w = none
    paper(w, "Sagebrush Retail", "20.00", "2025-07-20", "SB-1", subtotal="17.70", tax="2.30")
    mark = {x["amount"]: x for x in lst(w, view="NO_INVOICE")["rows"]}
    c = lst(w, view="CHOOSE", key=mark["20.00"]["key"])
    assert (c["line"]["text"], c["line"]["marked"], c["rows"][0]["party"]) == ("PAPERIE", True, "Sagebrush Retail")
    x = c["rows"][0]
    assert x["asks"] == ["AMOUNT_ONLY"]
    # a closed year: refused with the reason, for the paper and for the mark
    lock(w)
    try:
        shut = lst(w, view="CHOOSE", key=mark["20.00"]["key"])["rows"][0]
        r = confirm(w, pick(shut, payment="BANK", lines=[c["line"]["token"]]))
        assert (r["outcome"], [z["code"] for z in r["left"]]) == ("UNCHANGED", ["E-YEAR-LOCKED"])
        assert left(confirm(w, {"key": mark["21.00"]["key"], "undo": True, "reason": "Synthetic"})) == {mark["21.00"]["key"]: "E-YEAR-LOCKED"}
        assert lst(w)["locked"] is True and refused(w, "invoice_collect", fiscal_year=2025)[0] == "E-YEAR-LOCKED"
    finally:
        lock(w, False)
    r = confirm(w, pick(x, payment="BANK", lines=[c["line"]["token"]]))
    assert (r["confirmed"], [y["name"] for y in r["numbers"]]) == (1, ["T-Y25-0002_$20.00.pdf"])
    assert lst(w)["no_invoice"] == {"count": 1, "sums": [{"currency": "CAD", "total": "21.00"}]}
    got, _ = counted(w)
    assert (got["SB-1"]["payment"], got["SB-1"]["itc"]) == ("PAID", 230)
    # a paper of another amount: joined only with a reason, and the difference is named
    paper(w, "Thistle Goods", "23.00", "2026-01-20", "TG-1")
    y = rows(lst(w), "OPEN")["Thistle Goods"]
    now = lst(w, view="CHOOSE", key=mark["21.00"]["key"])["line"]["token"]
    r = confirm(w, pick(y, payment="BANK", lines=[now]))
    assert [(z["code"], z["field"], z["paid"], z["open"], z["currency"]) for z in r["left"]] == [("E-PRESS-AMOUNT", "reason", "21.00", "23.00", "CAD")]
    assert state(w, y["source_id"]) == "WAITING" and lst(w)["no_invoice"]["count"] == 1
    assert confirm(w, pick(y, payment="BANK", lines=[now], reason="A discount at the till"))["confirmed"] == 1
    assert lst(w)["no_invoice"] == {"count": 0, "sums": []}


# R-282, F-517: paid in cash, paid by a person
def test_cash_and_a_person_are_payments_without_a_line(mw):
    w = company(mw, "MTH")
    paper(w, "Teasel Stationery", "35.00", "2025-07-02", "TE-1")
    paper(w, "Vetch Market", "36.00", "2025-07-03", "VE-1")
    r = rows(lst(w), "OPEN")
    assert left(confirm(w, pick(r["Teasel Stationery"], payment="PERSON", person="EMPLOYEE:1"))) == {r["Teasel Stationery"]["key"]: "E-PRESS-PERSON"}
    assert confirm(w, pick(r["Teasel Stationery"], payment="PERSON", person="OWNER"), pick(r["Vetch Market"], payment="CASH"))["confirmed"] == 2
    got, _ = counted(w)
    assert got["TE-1"]["payment"] == "OWNER_PAID"
    said = w["inst"].sql("SELECT question, answer, value ->> 'name' FROM tfai_invoice_answer WHERE company_id = %s AND question = 'PAYMENT' ORDER BY answer", [w["bk"].cid])
    assert said == [("PAYMENT", "CASH", None), ("PAYMENT", "PERSON", "The owner")]
    # nothing that a person decided on is asked again, and no payment is offered for them later
    bank(w, HALF, [("2025-07-05", "TEASEL TE-1", "-35.00")])
    assert (lst(w)["counts"]["booked"], lst(w)["counts"]["files"]) == (0, 0)


# ---------------------------------------------------------------- 7. the press takes in what is new in the Inbox
# R-281, R-284 (16.48, 16.51): the agent finds a file while the request of the press is open
def test_the_press_takes_in_new_invoice_files_that_nothing_speaks_against(cw, client):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    assert inst.call(a["owner"], "invoice_collect", company_id=a["cid"], fiscal_year=2026)["code"] == "E-CONFIRM-PERSON"
    assert use(cw, client, "invoice_collect", a, fiscal_year=2026)["code"] == use(cw, client, "invoice_press_confirm", a, fiscal_year=2026, rows=[{}])["code"] == "E-AUTH-ROLE"
    assert did(use(cw, client, "invoice_press", a, fiscal_year=2026))["can_confirm"] is False
    f1, f2, f3, f4 = (files(cw, a, x)[0] for x in (b"%PDF-1.4 synthetic bill one", b"%PDF-1.4 synthetic statement", b"%PDF-1.4 synthetic bill one", b"%PDF-1.4 synthetic bill later"))
    bill, other, twice, later = entry(f1, "bill one.pdf", BILLS), entry(f2, "statement.pdf", BANK), entry(f3, "bill one again.pdf", BILLS), entry(f4, "bill later.pdf", BILLS)
    r = cpa(cw, a, "invoice_collect", fiscal_year=2026)
    assert (r["fiscal_year"], r["accepted"], r["requested"]) == (2026, 0, True), r
    rid = r["request_id"]
    ok(ag(cw, "agent_run_requests", {}, when=cw["now"]))
    seen = {i["file_id"]: i["state"] for i in ok(progress(cw, a, rid, [bill, other]))["items"]}
    assert seen == {bill["file_id"]: "PENDING", other["file_id"]: "HELD"}  # a statement is accepted by a person on the page Inbox
    seen = {i["file_id"]: i["state"] for i in ok(progress(cw, a, rid, [bill, other, twice]))["items"]}
    assert seen[twice["file_id"]] == "HELD"  # the same content as the first file: that speaks against it
    now = dict(inst.sql("SELECT name, state || ' ' || coalesce(decided_by_id::text, '') FROM tfai_inbox_file WHERE company_id = %s AND name IN ('bill one.pdf', 'statement.pdf', 'bill one again.pdf')", [a["cid"]]))
    assert now == {"bill one.pdf": f"ACCEPTED {a['owner']['id']}", "statement.pdf": "WAITING ", "bill one again.pdf": "WAITING "}
    end(cw, a, rid, [bill, other, twice])
    # the press is over: what comes with an ordinary look waits for a person
    rid, seen = look(cw, a, later)
    assert seen[later["file_id"]]["state"] == "HELD"
    end(cw, a, rid, [later])
    # the next press accepts it at once, and leaves the doubled file to a person
    r = cpa(cw, a, "invoice_collect", fiscal_year=2026)
    assert r["accepted"] == 1 and inst.sql("SELECT name FROM tfai_inbox_file WHERE company_id = %s AND state = 'WAITING' AND folder = %s", [a["cid"], BILLS]) == [("bill one again.pdf",)]
    end(cw, a, r["request_id"])
    # the list counts what is accepted and not copied yet
    assert did(inst.web_call(a["owner"], "invoice_press", company_id=a["cid"], fiscal_year=2026))["counts"]["read"] >= 2
    assert cpa_no(cw, a, "invoice_collect", fiscal_year=1999) in ("E-OUTPUT-YEAR", "E-NOT-FOUND")
