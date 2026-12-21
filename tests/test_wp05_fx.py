"""WP-05 increment D, K3: foreign currency in the reconciliation run (FSD 1.0 Part B FU-17, Annex B §20; BNK-013;
TFAI-DEC-R1B-001).

A card statement in the functional currency with a USD purchase settled in CAD uses the CAD amount from the
statement; a line of a USD account has no value until settlement evidence or a confirmed rate rule gives one: the rate
rule marks it FX_RATE_APPLIED with its rate, date and source, and its exchange difference is a tolerance item of class
FX_ROUNDING, never netted into a match; without either it stays FX_UNSUPPORTED and bank-only in its own currency.
Synthetic data only."""
import pytest

from .b19_world import Books
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import OTHER, cents, confirm_all, world

CARD, USD_BANK = "2100 Card", "1030 USD Bank"
RATE = {"currency": "USD", "rate": "1.3712", "rate_date": "2026-03-01", "source": "Synthetic central bank daily rate"}


def rows(code, prefix, items):
    """Journal export rows on ``code``, each balanced on OTHER; amounts signed as debits (+) and credits (-)."""
    out = []
    for n, (day, amt, memo) in enumerate(items):
        v = cents(amt)
        dr, cr = (f"{v / 100:.2f}", "") if v > 0 else ("", f"{-v / 100:.2f}")
        out.append((f"{prefix}-{n}", f"{prefix}J-{n}", day, code, dr, cr, memo))
        out.append((f"{prefix}-{n}", f"{prefix}J-{n}", day, OTHER, cr, dr, "Contra"))
    return out


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "d")
    bk = Books(inst, "RD")
    card = new_account(bk, "5511", kind="CARD", institution="Synthetic Card Co", name="Visa")
    usd = new_account(bk, "6622", currency="USD", name="USD account")
    _, cs = csv_import(bk, card, "2026-03-01", "2026-03-31",
                       [("2026-03-04", "ONLINE STORE USD 100.00", "-137.12"), ("2026-03-09", "LOCAL CAFE", "-12.40")],
                       "0.00", "149.52")
    _, us = csv_import(bk, usd, "2026-03-01", "2026-03-31", [("2026-03-06", "US VENDOR", "-100.00")],
                       "1000.00", "900.00")
    assert cs["balance_state"] == us["balance_state"] == "BALANCED", (cs, us)
    snap = bk.snapshot(rows(CARD, "C", [("2026-03-04", "-137.12", "Online store"), ("2026-03-09", "-12.40", "Cafe")])
                       + rows(USD_BANK, "U", [("2026-03-06", "-137.00", "US vendor")]))
    # R1B-REV-002: the USD account is compared in CAD, the ledger's currency, so the CAD tolerance applies
    rules = {"tolerances": {"USD": "0.50", "CAD": "0.50"}, "materiality": "100.00", "fx_rates": [],
             "ledger_accounts": {card: CARD, usd: USD_BANK}}
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules, reason="Synthetic reconciliation rules")

    def line(st, text):
        return str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s AND description = %s",
                            [st["statement_id"], text])[0][0])

    ids = {"store": line(cs, "ONLINE STORE USD 100.00"), "cafe": line(cs, "LOCAL CAFE"), "usd": line(us, "US VENDOR")}
    yield {"inst": inst, "bk": bk, "card": card, "usd": usd, "rules": rules, "ids": ids, "snap": snap}


def item_of(run, line_id):
    return next(it for it in run["items"] if any(ln["line_id"] == line_id for ln in it["lines"]))


def exceptions(i, line_id, code):
    return i.sql("SELECT risk, status, evidence_refs FROM tfai_exception WHERE subject_type = 'TXN_LINE' "
                 "AND subject_id = %s AND code = %s ORDER BY raised_at", [line_id, code])


@pytest.mark.req("BNK-013")
def test_a_card_purchase_in_usd_uses_the_cad_settlement_on_the_statement(fw):
    i, bk, ids = fw["inst"], fw["bk"], fw["ids"]
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=fw["card"], month="2026-03")
    store = item_of(run, ids["store"])
    assert (store["class"], store["currency"], store["difference_minor"]) == ("MATCHED_EXACT", "CAD", 0)
    assert store["evidence"]["fx"] == [{"basis": "STATEMENT_SETTLEMENT", "value_minor": 13712, "txn_currency": "USD",
                                        "txn_minor": 10000, "source": "STATEMENT_TEXT", "line_id": ids["store"]}]
    cafe = item_of(run, ids["cafe"])  # a line with no foreign amount carries no FX evidence
    assert cafe["class"] == "MATCHED_EXACT" and "fx" not in cafe["evidence"]
    assert not exceptions(i, ids["store"], "FX_UNSUPPORTED") and not exceptions(i, ids["store"], "FX_RATE_APPLIED")


@pytest.mark.req("BNK-013")
def test_a_usd_line_needs_settlement_evidence_or_a_confirmed_rate_rule(fw):
    i, bk, ids, usd = fw["inst"], fw["bk"], fw["ids"], fw["usd"]
    # negative: no rate rule -> no value; bank-only in USD, FX_UNSUPPORTED open, the ledger row left over
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    it = item_of(run, ids["usd"])
    assert (it["class"], it["currency"], it["bank"], it["ledger"]) == ("BANK_ONLY", "USD", "-100.00", "0.00")
    assert it["evidence"]["fx"] == [{"basis": "NONE", "value_minor": None, "txn_currency": "USD", "txn_minor": 10000,
                                     "line_id": ids["usd"]}]
    assert [x["class"] for x in run["items"] if not x["lines"]] == ["LEDGER_ONLY"]
    assert [(r, s) for r, s, _ in exceptions(i, ids["usd"], "FX_UNSUPPORTED")] == [("MEDIUM", "OPEN")]
    # BNK-013 negative, BNK-010: the reconciliation cannot be COMPLETE while a line has no value
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=usd, month="2026-03")
    assert (rep["state"], rep["fx"]["unvalued"][0]["amount"], rep["fx"]["unvalued"][0]["currency"]) == \
        ("INCOMPLETE", "-100.00", "USD")
    assert "FX_UNVALUED_LINES" in rep["reasons"] and rep["exportable_as_final"] is False
    # a rule dated after the line is not used
    later = dict(RATE, rate_date="2026-03-10")
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=dict(fw["rules"], fx_rates=[later]),
         reason="Synthetic later rate")
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    assert item_of(run, ids["usd"])["evidence"]["fx"][0]["basis"] == "NONE"
    # the confirmed rule on or before the line's date: valued at 137.12 CAD, FX_RATE_APPLIED with rate, date and source;
    # the 0.12 exchange difference is a tolerance item (FX_ROUNDING), never netted into a match
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=dict(fw["rules"], fx_rates=[RATE, later]),
         reason="Synthetic confirmed rate")
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    it = item_of(run, ids["usd"])
    assert (it["class"], it["currency"], it["bank"], it["ledger"], it["difference_minor"], it["reason_class"]) == \
        ("MATCHED_TOLERANCE", "CAD", "-137.12", "-137.00", -12, "FX_ROUNDING")
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=usd, month="2026-03")
    assert [(x["difference"], x["state"]) for x in rep["fx"]["exchange_differences"]] == [("-0.12", "PROPOSED")]
    assert (rep["state"], rep["unexplained"]) == ("INCOMPLETE", "-0.12")  # an unconfirmed tolerance difference
    fx = it["evidence"]["fx"][0]
    assert (fx["basis"], fx["value_minor"], fx["rate"], fx["rate_date"], fx["source"]) == \
        ("RATE_RULE", 13712, "1.3712", "2026-03-01", RATE["source"])
    assert [(r, s, e) for r, s, e in exceptions(i, ids["usd"], "FX_RATE_APPLIED")] == \
        [("INFO", "OPEN", {"currency": "USD", "rate": "1.3712", "rate_date": "2026-03-01",
                           "rate_source": RATE["source"]})]
    assert all(x["class"] != "LEDGER_ONLY" for x in run["items"])
    # settlement evidence wins over the rule: the bank's CAD debit of 137.00
    rec = i.dok(bk.usr, "line_fx_record", company_id=bk.cid, line_id=ids["usd"], functional_amount="137.00",
               reason="CAD settlement of the USD payment", evidence="Chequing statement March, CAD debit 137.00")
    assert (rec["version_no"], rec["line_currency"], rec["fx"]["basis"]) == (1, "USD", "SETTLEMENT_EVIDENCE")
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    it = item_of(run, ids["usd"])
    assert (it["class"], it["bank"], it["difference_minor"]) == ("MATCHED_EXACT", "-137.00", 0)
    assert (it["evidence"]["fx"][0]["basis"], it["evidence"]["fx"][0]["source"]) == ("SETTLEMENT_EVIDENCE", "RECORDED")
    # the same inputs give the same run
    again = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=usd, month="2026-03")
    assert again["unchanged"] is True and again["run_id"] == run["run_id"]
    confirm_all(bk, run)  # R1B-REV-001: the match is confirmed before the report can be COMPLETE
    # the report: compared item by item (the statement balance is in USD), every line valued; the FX section lists
    # the line's basis and translates the closing at the month-end rule
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=usd, month="2026-03")
    assert (rep["state"], rep["unexplained"], rep["statement"]["closing"], rep["statement"]["currency"]) == \
        ("COMPLETE", "0.00", "900.00", "USD")
    assert [(f["basis"], f["line_id"]) for f in rep["fx"]["lines"]] == [("SETTLEMENT_EVIDENCE", ids["usd"])]
    assert rep["fx"]["statement_translation"] == {"rate": "1.3712", "rate_date": "2026-03-10",  # the latest rule
                                                  "source": RATE["source"], "closing": "1234.08"}


@pytest.mark.req("BNK-013")
def test_line_fx_record_refusals_and_versions(fw):
    i, bk, ids = fw["inst"], fw["bk"], fw["ids"]
    base = dict(company_id=bk.cid, reason="Read from the card statement", evidence="Card statement March, line 1")

    def refused(**kw):
        res = i.call(bk.usr, "line_fx_record", **dict(base, **kw))
        assert res.get("ok") is False, res
        return res["code"], res.get("field")

    assert refused(line_id=ids["store"], txn_currency="USD", txn_amount="100.00", functional_amount="1.00") == \
        ("E-INPUT", "functional_amount")
    assert refused(line_id=ids["store"], txn_currency="CAD", txn_amount="100.00") == ("E-INPUT", "txn_currency")
    assert refused(line_id=ids["store"], txn_currency="ZZZ", txn_amount="100.00") == ("E-INPUT", "txn_currency")
    assert refused(line_id=ids["store"], txn_currency="USD", txn_amount="0.00") == ("E-INPUT", "txn_amount")
    assert refused(line_id=ids["store"], txn_currency="USD", txn_amount="100.00", reason="") == ("E-INPUT-REASON", None)
    assert refused(line_id=ids["store"], txn_currency="USD", txn_amount="100.00", evidence=" ") == ("E-INPUT", "evidence")
    assert refused(line_id=ids["usd"], txn_currency="EUR", txn_amount="1.00") == ("E-INPUT", "txn_currency")
    assert refused(line_id=ids["usd"], functional_amount="-1.00") == ("E-INPUT", "functional_amount")
    assert refused(line_id=ids["store"], txn_currency="USD", txn_amount="100.00", colour="red")[0] == "E-PARAM-UNKNOWN"
    n = i.sql("SELECT count(*) FROM tfai_line_fx")[0][0]
    r1 = i.dok(bk.usr, "line_fx_record", **dict(base, line_id=ids["cafe"], txn_currency="EUR", txn_amount="8.50"))
    r2 = i.dok(bk.usr, "line_fx_record", **dict(base, line_id=ids["cafe"], txn_currency="EUR", txn_amount="8.45"))
    assert (r1["version_no"], r2["version_no"]) == (1, 2)
    assert r2["fx"] == {"basis": "STATEMENT_SETTLEMENT", "value_minor": 1240, "txn_currency": "EUR", "txn_minor": 845,
                        "source": "RECORDED", "version_no": 2}
    assert i.sql("SELECT count(*) FROM tfai_line_fx")[0][0] == n + 2
    assert i.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'LINE_FX_RECORDED' AND subject_ref = %s",
                 [f"txn_line:{ids['cafe']}"])[0][0] == 2
    # append-only: the service role has no UPDATE or DELETE on the record
    assert i.sql("SELECT has_table_privilege('tfai_svc', 'public.tfai_line_fx', 'UPDATE'), "
                 "has_table_privilege('tfai_svc', 'public.tfai_line_fx', 'DELETE')")[0] == (False, False)
