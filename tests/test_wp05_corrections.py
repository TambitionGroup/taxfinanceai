"""WP-05 corrections of phase review TFAI-RR-R1B-PHASE-001 (FSD 1.0 Part B FU-17, Annex B §20; BNK-006, BNK-008,
BNK-009, BNK-010, BNK-013, BNK-014).

R1B-REV-002  amounts are compared only in one established currency: equal minor-unit integers in CAD and USD, or in
             CAD and JPY, never match; a settlement record makes a line comparable, with its trace; tolerance and
             materiality are those of the comparison currency.
R1B-REV-003  a decision is bound to the material content of its item: a changed foreign-currency record or tolerance
             is proposed again, a decision on a run whose inputs changed is refused; unchanged items keep theirs.
R1B-REV-004  unmatched lines and rows of a month stay outstanding in later months with their origin month until they
             are matched, paired or dispositioned; a ledger row is never confirmed against a second bank line; the
             user pairs items the passes cannot match (PAIR).
R1B-REV-001  the report is never COMPLETE with a defective or missing statement, open or dispositioned statement
             exceptions, unconfirmed matches or open items; a clean, fully resolved run is COMPLETE.

Decisions reserved to the user are proposed over MCP and confirmed in the web app (R1B-REV-012, ``Inst.dok``).
Synthetic data only."""
import uuid

import pytest

from .b19_world import MEMO_GROUP, Books, today
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import cents, confirm_all, world

CUR = dict(MEMO_GROUP, currency_column="currency")
HEADER = "entry_id,journal,date,account,debit,credit,memo,currency"
OTHER = "6200 Office"


def ledger(bk, items, start="2026-01-01"):
    """A journal export with a currency column: items of (date, account, signed amount, currency, memo), each
    balanced on OTHER in the same currency."""
    lines = [f"From,{start}", f"To,{today()}", HEADER]
    for n, (day, code, amt, cur, memo) in enumerate(items):
        neg = amt.startswith("-")
        a = amt.lstrip("-")
        dr, cr = ("", a) if neg else (a, "")
        lines.append(f"E-{n},J-{n},{day},{code},{dr},{cr},{memo},{cur}")
        lines.append(f"E-{n},J-{n},{day},{OTHER},{cr},{dr},Contra,{cur}")
    data = ("\n".join(lines) + "\n").encode()
    src = bk.i.register(bk.owner, bk.cid, data, f"ledger-{uuid.uuid4().hex[:8]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    return bk.i.ok(bk.owner, "snapshot_import", company_id=bk.cid, source_id=src, coverage_basis="EXPORT_HEADER",
                   as_of=bk.i.uploaded_at(src))


def line_id(i, st, text):
    return str(i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s AND description = %s",
                     [st["statement_id"], text])[0][0])


def run(bk, acct, month):
    return bk.i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=acct, month=month)


def report(bk, acct, month):
    return bk.i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=acct, month=month)


def item(r, line):
    return next(x for x in r["items"] if any(ln["line_id"] == line for ln in x["lines"]))


def row_items(i, r, memo):
    return [x for x in r["items"] if x["ledger_rows"] and i.sql(
        "SELECT memo FROM tfai_ledger_row WHERE id = %s", [x["ledger_rows"][0]["row_id"]])[0][0] == memo]


# ----------------------------------------------------------------------------------------------- R1B-REV-002, 003
@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "x2")
    bk = Books(inst, "RX", spec=CUR)
    usd = new_account(bk, "6631", currency="USD", name="USD account")
    jpy = new_account(bk, "6632", currency="JPY", name="JPY account")
    jcad = new_account(bk, "6633", currency="JPY", name="JPY account booked in CAD")
    _, us = csv_import(bk, usd, "2026-03-01", "2026-03-31",
                       [("2026-03-06", "US VENDOR A", "-100.00"), ("2026-03-09", "US VENDOR B", "-50.00")],
                       "1000.00", "850.00")
    _, jp = csv_import(bk, jpy, "2026-03-01", "2026-03-31",
                       [("2026-03-05", "TOKYO SUPPLIER", "-10000"), ("2026-03-12", "OSAKA SUPPLIER", "-10030")],
                       "500000", "479970")
    _, jc = csv_import(bk, jcad, "2026-03-01", "2026-03-31", [("2026-03-05", "KYOTO SUPPLIER", "-10000")],
                       "500000", "490000")
    assert us["balance_state"] == jp["balance_state"] == jc["balance_state"] == "BALANCED", (us, jp, jc)
    snap = ledger(bk, [("2026-03-06", "1030 USD Bank", "-100.00", "CAD", "Vendor A at face value"),
                       ("2026-03-09", "1030 USD Bank", "-68.56", "CAD", "Vendor B settled"),
                       ("2026-03-05", "1040 JPY Bank", "-10000", "JPY", "Tokyo supplier"),
                       ("2026-03-12", "1040 JPY Bank", "-10000", "JPY", "Osaka supplier"),
                       ("2026-03-05", "1050 JPY in CAD", "-100.00", "CAD", "Kyoto supplier at face value")])
    rules = {"tolerances": {"CAD": "2.50", "JPY": "50"}, "materiality": "100.00", "fx_rates": [],
             "ledger_accounts": {usd: "1030 USD Bank", jpy: "1040 JPY Bank", jcad: "1050 JPY in CAD"}}
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules, reason="Synthetic rules")
    ids = {"a": line_id(inst, us, "US VENDOR A"), "b": line_id(inst, us, "US VENDOR B"),
           "tokyo": line_id(inst, jp, "TOKYO SUPPLIER"), "osaka": line_id(inst, jp, "OSAKA SUPPLIER"),
           "kyoto": line_id(inst, jc, "KYOTO SUPPLIER")}
    yield {"inst": inst, "bk": bk, "usd": usd, "jpy": jpy, "jcad": jcad, "ids": ids, "rules": rules, "snap": snap}


@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-013")
def test_equal_integers_in_different_currencies_never_match(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    r = run(bk, cw["usd"], "2026-03")
    a, b = item(r, ids["a"]), item(r, ids["b"])
    # USD 100.00 and a CAD row of 100.00: 10000 minor units each, never compared without a settlement record
    assert (a["class"], a["currency"], a["evidence"].get("not_comparable")) == ("BANK_ONLY", "USD", True)
    assert (b["class"], b["currency"]) == ("BANK_ONLY", "USD")
    assert {x["class"] for x in r["items"] if not x["lines"]} == {"LEDGER_ONLY"}
    rep = report(bk, cw["usd"], "2026-03")
    assert rep["comparison_currency"] == "CAD" and rep["state"] == "INCOMPLETE"
    assert "FX_UNVALUED_LINES" in rep["reasons"] and {u["currency"] for u in rep["fx"]["unvalued"]} == {"USD"}
    # JPY 10000 (exponent 0) and a CAD row of 100.00 (10000 minor units): never matched
    k = run(bk, cw["jcad"], "2026-03")
    assert (item(k, ids["kyoto"])["class"], item(k, ids["kyoto"])["currency"]) == ("BANK_ONLY", "JPY")
    assert "FX_UNVALUED_LINES" in report(bk, cw["jcad"], "2026-03")["reasons"]


@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-013")
def test_a_settlement_record_makes_a_line_comparable_with_its_trace(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    i.dok(bk.usr, "line_fx_record", company_id=bk.cid, line_id=ids["b"], functional_amount="68.56",
          reason="Bank advice of the CAD settlement", evidence="Synthetic bank advice 2026-03-09")
    r = run(bk, cw["usd"], "2026-03")
    b = item(r, ids["b"])
    assert (b["class"], b["currency"], b["difference_minor"]) == ("MATCHED_EXACT", "CAD", 0)
    fx = b["evidence"]["fx"][0]
    assert (fx["basis"], fx["txn_currency"], fx["txn_minor"], fx["value_minor"], fx["line_id"]) == \
        ("SETTLEMENT_EVIDENCE", "USD", 5000, 6856, ids["b"])
    assert item(r, ids["a"])["class"] == "BANK_ONLY"  # still no value: never matched at face value


@pytest.mark.req("BNK-006")
def test_the_account_currency_is_compared_in_its_own_units_and_tolerance(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    r = run(bk, cw["jpy"], "2026-03")
    t, o = item(r, ids["tokyo"]), item(r, ids["osaka"])
    assert (t["class"], t["currency"], t["bank"], t["ledger"]) == ("MATCHED_EXACT", "JPY", "-10000", "-10000")
    # JPY tolerance 50 in yen; materiality (CAD) does not apply to a JPY comparison
    assert (o["class"], o["currency"], o["difference"], o["evidence"]) == \
        ("MATCHED_TOLERANCE", "JPY", "-30", {"tolerance_minor": 50})
    rep = report(bk, cw["jpy"], "2026-03")
    assert (rep["comparison_currency"], rep["ledger"]["currency"], rep["statement"]["currency"]) == ("JPY", "JPY", "JPY")
    assert "FX_UNVALUED_LINES" not in rep["reasons"] and "LEDGER_CURRENCY_MIXED" not in rep["reasons"]


@pytest.mark.req("BNK-009")
@pytest.mark.req("BNK-013")
def test_a_decision_is_bound_to_the_material_content_it_confirmed(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    r = run(bk, cw["usd"], "2026-03")
    b = item(r, ids["b"])
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=b["item_id"], decision="CONFIRM")
    jp = run(bk, cw["jpy"], "2026-03")
    for x in (item(jp, ids["tokyo"]), item(jp, ids["osaka"])):
        i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=x["item_id"], decision="CONFIRM")
    # a new version of the settlement record, same amount, other evidence: the line and row keep their identity
    i.dok(bk.usr, "line_fx_record", company_id=bk.cid, line_id=ids["b"], functional_amount="68.56",
          reason="Corrected advice reference", evidence="Synthetic bank advice 2026-03-09, page 2")
    # a decision on the run whose inputs changed is refused before any rerun
    a = item(r, ids["a"])
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=a["item_id"], decision="DISPOSITION",
                  reason="USD line without settlement advice") == "E-RECON-STALE"
    r2 = run(bk, cw["usd"], "2026-03")
    b2 = item(r2, ids["b"])
    assert (b2["class"], b2["state"], b2["carried_from"]) == ("MATCHED_EXACT", "PROPOSED", None)
    assert b2["material_sha256"] != b["material_sha256"]
    # a material matching rule: the JPY tolerance changes; the tolerance match is proposed again, the exact match keeps
    # its decision
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules, JPY tolerance 40",
          rules=dict(cw["rules"], tolerances={"CAD": "2.50", "JPY": "40"}))
    jp2 = run(bk, cw["jpy"], "2026-03")
    t2, o2 = item(jp2, ids["tokyo"]), item(jp2, ids["osaka"])
    assert (t2["state"], t2["carried_from"]) == ("CONFIRMED", item(jp, ids["tokyo"])["item_id"])
    assert (o2["class"], o2["state"], o2["carried_from"], o2["evidence"]["tolerance_minor"]) == \
        ("MATCHED_TOLERANCE", "PROPOSED", None, 40)
    # unchanged inputs: the same run
    assert run(bk, cw["jpy"], "2026-03")["unchanged"] is True


# ----------------------------------------------------------------------------------------------- R1B-REV-004
@pytest.fixture(scope="module")
def ow(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "x4")
    bk = Books(inst, "RY")
    months = {"01": [("2026-01-10", "WIRE IN 7781", "250.00")],
              "02": [("2026-02-05", "SERVICE FEE", "-5.00")],
              "03": [("2026-03-20", "MISC CREDIT", "12.00")],
              "04": [("2026-04-02", "WIRE IN 7781 AGAIN", "250.00")]}
    ends = {"01": "31", "02": "28", "03": "31", "04": "30"}
    bal, sts = 0, {}
    for m, lines in months.items():
        close = bal + sum(cents(a) for _, _, a in lines)
        _, st = csv_import(bk, bk.acct, f"2026-{m}-01", f"2026-{m}-{ends[m]}", lines, f"{bal / 100:.2f}",
                           f"{close / 100:.2f}")
        assert st["balance_state"] == "BALANCED", st
        sts[m], bal = st, close
    code = "1010 Chequing"
    from .test_wp05_match import ledger_rows
    bk.snapshot(ledger_rows([("2026-01-15", "-40.00", "Cheque 301"), ("2026-02-05", "-5.00", "Bank fee"),
                             ("2026-03-04", "250.00", "Wire received"), ("2026-03-26", "12.00", "Misc")], code=code))
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules",
             rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: code}, "fx_rates": []})
    ids = {"wire": line_id(inst, sts["01"], "WIRE IN 7781"), "fee": line_id(inst, sts["02"], "SERVICE FEE"),
           "misc": line_id(inst, sts["03"], "MISC CREDIT"), "again": line_id(inst, sts["04"], "WIRE IN 7781 AGAIN")}
    yield {"inst": inst, "bk": bk, "ids": ids}


@pytest.mark.req("BNK-008")
@pytest.mark.req("BNK-009")
@pytest.mark.req("BNK-014")
def test_outstanding_items_stay_until_matched_and_a_row_is_matched_once(ow):
    i, bk, ids = ow["inst"], ow["bk"], ow["ids"]
    jan = run(bk, bk.acct, "2026-01")
    # the wire's ledger row is dated March 4, within 45 days: a timing difference, still open
    assert (item(jan, ids["wire"])["class"], item(jan, ids["wire"])["state"]) == ("TIMING_DIFFERENCE", "OPEN")
    assert [x["class"] for x in row_items(i, jan, "Cheque 301")] == ["LEDGER_ONLY"]
    # February: both stay, outstanding from January, apart from February's own items
    feb = run(bk, bk.acct, "2026-02")
    w = item(feb, ids["wire"])
    assert (w["class"], w["state"], w["evidence"]["outstanding"]["origin_month"]) == \
        ("TIMING_DIFFERENCE", "OPEN", "2026-01")
    chq = row_items(i, feb, "Cheque 301")
    assert [(x["class"], x["evidence"]["outstanding"]["origin_month"]) for x in chq] == [("LEDGER_ONLY", "2026-01")]
    rep = report(bk, bk.acct, "2026-02")
    assert rep["state"] == "INCOMPLETE" and "OPEN_ITEMS" in rep["reasons"]
    assert {x["item_id"] for x in rep["outstanding_prior"]} == {w["item_id"], chq[0]["item_id"]}
    # March: the wire is booked in the ledger and matched to the January line; the cheque stays outstanding
    mar = run(bk, bk.acct, "2026-03")
    w3 = item(mar, ids["wire"])
    assert (w3["class"], w3["evidence"]["outstanding"]["origin_month"]) == ("MATCHED_EXACT", "2026-01")
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=w3["item_id"], decision="CONFIRM")
    chq3 = row_items(i, mar, "Cheque 301")
    assert [(x["class"], x["state"], x["evidence"]["outstanding"]["origin_month"]) for x in chq3] == \
        [("LEDGER_ONLY", "OPEN", "2026-01")]
    rep3 = report(bk, bk.acct, "2026-03")
    assert "OPEN_ITEMS" in rep3["reasons"] and chq3[0]["item_id"] in rep3["gates"]["open_items"]
    # January: the wire is now resolved later, with its month; the cheque is still open there
    assert report(bk, bk.acct, "2026-01")["state"] == "STALE"
    jan2 = run(bk, bk.acct, "2026-01")
    wl = item(jan2, ids["wire"])
    assert (wl["class"], wl["state"], wl["evidence"]["resolved_later"]) == ("BANK_ONLY", "OPEN", {"month": "2026-03"})
    rj = report(bk, bk.acct, "2026-01")
    assert wl["item_id"] not in rj["gates"]["open_items"] and [x["item_id"] for x in rj["resolved_later"]] == \
        [wl["item_id"]]
    assert "OPEN_ITEMS" in rj["reasons"]  # the cheque
    # the line resolved in March takes no decision in January
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=wl["item_id"], decision="DISPOSITION",
                  reason="Already matched in March") == "E-STATE-TRANSITION"
    # April: a second line of 250.00 never takes the ledger row confirmed in March
    apr = run(bk, bk.acct, "2026-04")
    assert item(apr, ids["again"])["class"] == "BANK_ONLY"
    assert not row_items(i, apr, "Wire received")


@pytest.mark.req("BNK-008")
@pytest.mark.req("BNK-009")
def test_the_user_pairs_items_the_passes_cannot_match(ow):
    i, bk, ids = ow["inst"], ow["bk"], ow["ids"]
    mar = run(bk, bk.acct, "2026-03")
    misc = item(mar, ids["misc"])
    row = row_items(i, mar, "Misc")[0]
    chq = row_items(i, mar, "Cheque 301")[0]
    assert (misc["class"], row["class"]) == ("BANK_ONLY", "LEDGER_ONLY")
    # unequal totals, one side only, no reason, a single item: refused
    res = i.decide(bk.owner, "match_resolve", company_id=bk.cid, items=[misc["item_id"], chq["item_id"]],
                   decision="PAIR", reason="Not the same")
    assert (res["code"], res.get("reason")) == ("E-INPUT", "PAIR_NOT_BALANCED")
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, items=[misc["item_id"], row["item_id"]],
                  decision="PAIR") == "E-INPUT-REASON"
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=misc["item_id"], decision="PAIR",
                  reason="One item") == "E-INPUT"
    out = i.dok(bk.owner, "match_resolve", company_id=bk.cid, items=[misc["item_id"], row["item_id"]], decision="PAIR",
                reason="Same credit, booked six days later", evidence="Synthetic deposit slip 2026-03-20")
    assert [x["state"] for x in out["items"]] == ["PAIRED", "PAIRED"] and out["pair_group"]
    # the cheque is dispositioned; March is then complete
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=chq["item_id"], decision="DISPOSITION",
          reason="Cheque 301 voided; the ledger reversal follows", evidence="Synthetic void register")
    rep = report(bk, bk.acct, "2026-03")
    assert (rep["state"], rep["reasons"], rep["unexplained"]) == ("COMPLETE", [], "0.00"), rep["gates"]
    # a rerun keeps the pair as a whole
    i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=ids["misc"], reason="Customer credit",
          **{"class": "REVENUE_RECEIPT"})
    mar2 = run(bk, bk.acct, "2026-03")
    m2, r2 = item(mar2, ids["misc"]), row_items(i, mar2, "Misc")[0]
    assert (m2["state"], r2["state"]) == ("PAIRED", "PAIRED")
    assert m2["decisions"][0]["pair_group"] == r2["decisions"][0]["pair_group"] == out["pair_group"]


# ----------------------------------------------------------------------------------------------- R1B-REV-001
@pytest.fixture(scope="module")
def gw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "x1")
    bk = Books(inst, "RZ")
    accts = {k: new_account(bk, f"77{n}1", name=f"Gate {k}") for n, k in enumerate(
        ("declared", "partial", "chain", "offset", "changed"))}
    codes = {k: f"10{n}5 {k}" for n, k in enumerate(accts)}
    a = accts
    # the declared closing 1,100.00 differs from opening and lines (1,080.00); the ledger agrees with the lines
    _, decl = csv_import(bk, a["declared"], "2026-05-01", "2026-05-31", [("2026-05-04", "DEPOSIT", "80.00")],
                         "1000.00", "1100.00")
    # one statement covers May 1 to 20 only
    _, part = csv_import(bk, a["partial"], "2026-05-01", "2026-05-20", [("2026-05-04", "DEPOSIT", "80.00")],
                         "1000.00", "1080.00")
    # April closes at 1,000.00 and May opens at 1,050.00
    _, ch1 = csv_import(bk, a["chain"], "2026-04-01", "2026-04-30", [], "1000.00", "1000.00")
    _, ch2 = csv_import(bk, a["chain"], "2026-05-01", "2026-05-31", [("2026-05-04", "DEPOSIT", "80.00")],
                        "1050.00", "1130.00")
    # +100.00 and -100.00 bank-only lines and one matched deposit
    _, off = csv_import(bk, a["offset"], "2026-05-01", "2026-05-31",
                        [("2026-05-04", "DEPOSIT", "80.00"), ("2026-05-10", "UNKNOWN CREDIT", "100.00"),
                         ("2026-05-12", "UNKNOWN DEBIT", "-100.00")], "1000.00", "1080.00")
    # the same period imported twice with other content: STATEMENT_CHANGED on the newer
    _, c1 = csv_import(bk, a["changed"], "2026-05-01", "2026-05-31", [("2026-05-04", "DEPOSIT", "80.00")],
                       "1000.00", "1080.00")
    _, c2 = csv_import(bk, a["changed"], "2026-05-01", "2026-05-31", [("2026-05-04", "DEPOSIT REF 2", "80.00")],
                       "1000.00", "1080.00")
    assert decl["balance_state"] == "BALANCE_FAILED", decl
    rows = []
    for k, code in codes.items():
        rows += [("2026-04-01", "1000.00", f"Opening {k}"), ("2026-05-04", "80.00", f"Deposit {k}")]
    from .test_wp05_match import ledger_rows
    out = []
    for k, code in codes.items():
        out += ledger_rows([("2026-04-01", "1000.00" if k != "chain" else "1050.00", f"Opening {k}"),
                            ("2026-05-04", "80.00", f"Deposit {k}")], code=code)
    # entry ids must be unique across accounts
    out = [(f"{r[0]}-{n // 4}", f"{r[1]}-{n // 4}") + r[2:] for n, r in enumerate(out)]
    bk.snapshot(out)
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules",
             rules={"tolerances": {}, "materiality": "100.00", "fx_rates": [],
                    "ledger_accounts": {a[k]: codes[k] for k in a}})
    yield {"inst": inst, "bk": bk, "a": a, "decl": decl, "part": part, "c2": c2}


# ----------------------------------------------------------------------------------------------- R1B-REV-012
@pytest.mark.req("BNK-009")
@pytest.mark.req("BNK-011")
@pytest.mark.req("BNK-013")
def test_an_ai_host_only_proposes_the_users_reconciliation_decisions(gw):
    """R1B-REV-012: the reconciliation rules, a line's class, a foreign-currency record and a match decision are the
    user's. Over MCP each answers AWAITING_USER_CONFIRMATION after a dry run and changes nothing; the user confirms or
    declines it in the web app, and MCP cannot. Applying the classification rules to a line (no class given) and
    running the reconciliation stay available to the AI host."""
    i, bk, a = gw["inst"], gw["bk"], gw["a"]
    cid = bk.cid
    line = str(i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [gw["part"]["statement_id"]])[0][0])

    def pending(res, tool):
        assert (res.get("ok"), res.get("outcome"), res.get("tool"), res.get("state")) == \
            (True, "AWAITING_USER_CONFIRMATION", tool, "PENDING"), res
        return res

    def count(table, where="company_id = %s", args=None):
        return i.sql(f"SELECT count(*) FROM {table} WHERE {where}", args or [cid])[0][0]

    def web(tool, res):
        return i.web_call(bk.owner, tool, company_id=cid, decision_id=res["decision_id"],
                          **({"decision_sha256": res["decision_sha256"]} if tool == "decision_confirm" else {}))

    rules0, class0, fx0 = count("tfai_recon_rules"), count("tfai_line_class"), count("tfai_line_fx")
    rs = pending(i.call(bk.owner, "reconciliation_rules_set", company_id=cid, reason="A proposed tolerance",
                        rules={"tolerances": {"CAD": "0.01"}, "materiality": "100.00", "fx_rates": [],
                               "ledger_accounts": {}}), "reconciliation_rules_set")
    lc = pending(i.call(bk.owner, "line_classify", company_id=cid, line_id=line, reason="A proposed class",
                        **{"class": "REVENUE_RECEIPT"}), "line_classify")
    fx = pending(i.call(bk.owner, "line_fx_record", company_id=cid, line_id=line, txn_currency="USD",
                        txn_amount="60.00", reason="A proposed record", evidence="Synthetic deposit slip"),
                 "line_fx_record")
    assert (count("tfai_recon_rules"), count("tfai_line_class"), count("tfai_line_fx")) == (rules0, class0, fx0)
    # the rules applied to one line and the run are not the user's decisions: they run at once
    assert i.ok(bk.owner, "line_classify", company_id=cid, line_id=line).get("outcome") is None
    class0 = count("tfai_line_class")  # the rules' version of the line's class, if any
    assert count("tfai_line_class", "company_id = %s AND basis = 'CONFIRMATION'", [cid]) == 0
    r = run(bk, a["partial"], "2026-05")
    prop = next(x for x in r["items"] if x["state"] == "PROPOSED")
    mr = pending(i.call(bk.owner, "match_resolve", company_id=cid, item_id=prop["item_id"], decision="CONFIRM"),
                 "match_resolve")
    assert item(i.ok(bk.usr, "reconciliation_run", company_id=cid, account_id=a["partial"], month="2026-05"),
                line)["state"] == "PROPOSED"
    # MCP cannot decide; the web app confirms or declines
    assert i.code(bk.owner, "decision_confirm", company_id=cid, decision_id=mr["decision_id"],
                  decision_sha256=mr["decision_sha256"]) == "E-USER-ACTION-REQUIRED"
    assert web("decision_confirm", mr)["ok"] is True
    assert item(run(bk, a["partial"], "2026-05"), line)["state"] == "CONFIRMED"
    for res in (rs, lc, fx):
        assert web("decision_decline", res)["ok"] is True
    assert (count("tfai_recon_rules"), count("tfai_line_class"), count("tfai_line_fx")) == (rules0, class0, fx0)


@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-003")
def test_a_declared_closing_mismatch_is_never_complete_even_dispositioned(gw):
    i, bk, a = gw["inst"], gw["bk"], gw["a"]
    r = run(bk, a["declared"], "2026-05")
    # since OD-161 a statement that does not add up counts nowhere: none of its lines, and no closing balance of it
    assert not [x for x in r["items"] if x["lines"]], r["items"]
    rep = report(bk, a["declared"], "2026-05")
    assert rep["unexplained"] is None
    assert rep["state"] == "INCOMPLETE"
    assert {"STATEMENT_BALANCE_MISMATCH", "STATEMENT_EXCEPTIONS"} <= set(rep["reasons"])
    exc = rep["gates"]["statement_exceptions"]
    assert [e["code"] for e in exc] == ["BALANCE_MISMATCH"] and exc[0]["exception_id"]
    # the user's disposition (a defective source statement) is not a passing correction: still not complete
    i.ok(bk.owner, "exception_disposition", company_id=bk.cid, exception_id=exc[0]["exception_id"],
         disposition="SOURCE_STATEMENT_DEFECTIVE", note="Synthetic: the bank will reissue the statement")
    rep = report(bk, a["declared"], "2026-05")
    assert rep["state"] == "INCOMPLETE" and "STATEMENT_EXCEPTIONS" in rep["reasons"]
    assert rep["gates"]["statement_exceptions"][0]["status"] == "DISPOSITIONED"


@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-004")
def test_a_partial_or_discontinuous_statement_is_never_complete(gw):
    bk, a = gw["bk"], gw["a"]
    confirm_all(bk, run(bk, a["partial"], "2026-05"))
    rep = report(bk, a["partial"], "2026-05")
    assert rep["state"] == "INCOMPLETE" and "STATEMENT_COVERAGE_GAP" in rep["reasons"]
    assert rep["gates"]["coverage_gap_days"][0] == "2026-05-21" and len(rep["gates"]["coverage_gap_days"]) == 11
    confirm_all(bk, run(bk, a["chain"], "2026-05"))
    rep = report(bk, a["chain"], "2026-05")
    assert rep["state"] == "INCOMPLETE" and "STATEMENT_CONTINUITY" in rep["reasons"]
    assert "STATEMENT_EXCEPTIONS" in rep["reasons"]
    assert "CONTINUITY_GAP" in {e["code"] for e in rep["gates"]["statement_exceptions"]}


@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-014")
def test_offsetting_open_items_and_unconfirmed_matches_are_never_complete(gw):
    i, bk, a = gw["inst"], gw["bk"], gw["a"]
    r = run(bk, a["offset"], "2026-05")
    rep = report(bk, a["offset"], "2026-05")
    assert rep["unexplained"] == "0.00"  # +100.00 and -100.00 net to nothing
    assert rep["state"] == "INCOMPLETE" and {"UNCONFIRMED_MATCHES", "OPEN_ITEMS"} <= set(rep["reasons"])
    assert len(rep["gates"]["open_items"]) == 2 and len(rep["gates"]["unconfirmed_matches"]) == 1
    confirm_all(bk, r)
    rep = report(bk, a["offset"], "2026-05")
    assert rep["reasons"] == ["OPEN_ITEMS"]
    for x in r["items"]:
        if x["class"] == "BANK_ONLY":
            i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=x["item_id"], decision="DISPOSITION",
                  reason="Bank error and its reversal", evidence="Synthetic bank letter")
    rep = report(bk, a["offset"], "2026-05")
    assert (rep["state"], rep["reasons"], rep["exportable_as_final"]) == ("COMPLETE", [], True)


@pytest.mark.req("BNK-010")
@pytest.mark.req("BNK-003")
def test_a_changed_statement_blocks_until_its_exception_is_resolved(gw):
    i, bk, a = gw["inst"], gw["bk"], gw["a"]
    r = run(bk, a["changed"], "2026-05")
    assert r["statement_ids"] == [gw["c2"]["statement_id"]]  # the newer statement of the period
    confirm_all(bk, r)
    rep = report(bk, a["changed"], "2026-05")
    assert rep["state"] == "INCOMPLETE" and rep["reasons"] == ["STATEMENT_EXCEPTIONS"]
    exc = rep["gates"]["statement_exceptions"]
    assert [e["code"] for e in exc] == ["STATEMENT_CHANGED"] and exc[0]["statement_id"] == gw["c2"]["statement_id"]
    i.ok(bk.owner, "exception_resolve", company_id=bk.cid, exception_id=exc[0]["exception_id"],
         reason="The newer statement is the bank's corrected issue", evidence="Synthetic bank notice")
    rep = report(bk, a["changed"], "2026-05")
    assert (rep["state"], rep["reasons"]) == ("COMPLETE", [])
