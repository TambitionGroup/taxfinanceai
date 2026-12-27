"""WP-05 increment B, K3: classification of statement lines (FSD 1.0 Part B FU-17, Annex B §20; BNK-005, BNK-011;
TFAI-DEC-R1B-001).

Each statement line is classed by the user's confirmation, by a transfer or card settlement pairing, by exactly one
class among the company's description rules, or stays UNRESOLVED (no rule, or rules that disagree) and is listed in
the worklist. Every change is a new version with its basis, rule, reason, user and time; the user's reclassification
needs a reason. Synthetic data only."""
import uuid

import pytest

from .b19_world import Books, Inst
from .conftest import super_sql, synth_email
from .test_wp05_chain import csv_import, new_account

RULES = [
    {"contains": "office depot", "direction": "OUT", "class": "OPERATING_EXPENSE"},
    {"contains": "CLIENT DEPOSIT", "direction": "IN", "class": "REVENUE_RECEIPT"},
    {"contains": "LOAN PRINCIPAL", "direction": "OUT", "account_kind": "BANK", "class": "LOAN_PRINCIPAL"},
    {"contains": "EQUIPMENT", "direction": "OUT", "class": "CAPITAL_EXPENDITURE"},
    {"contains": "BROKERAGE", "direction": "OUT", "class": "INVESTMENT_PURCHASE"},
    {"contains": "CRA INSTALMENT", "class": "TAX_INSTALMENT"},
]


@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp05-classify")
    inst = Inst("wp05b", tmp).install().accept_lines()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp05b"), "--password-file", str(pw))
    bk = Books(inst, "RB")
    save = new_account(bk, "7788", name="Savings")
    card = new_account(bk, "5544", kind="CARD", institution="Synthetic Card Co", name="Visa")
    _, chq = csv_import(bk, bk.acct, "2026-02-01", "2026-02-28", [
        ("2026-02-02", "OFFICE DEPOT 0042", "-84.10"),
        ("2026-02-03", "CLIENT DEPOSIT INV-2001", "2500.00"),
        ("2026-02-05", "LOAN PRINCIPAL FEB", "-400.00"),
        ("2026-02-06", "EQUIPMENT LATHE", "-1800.00"),
        ("2026-02-07", "BROKERAGE TFR", "-1000.00"),
        ("2026-02-09", "CRA INSTALMENT Q1", "-750.00"),
        ("2026-02-10", "VISA SETTLEMENT", "-500.00"),
        ("2026-02-11", "TO SAVINGS", "-300.00"),
        ("2026-02-12", "MISC 7781", "-45.00"),
        ("2026-02-13", "OFFICE DEPOT EQUIPMENT DESK", "-210.00"),
        ("2026-02-14", "CLIENT DEPOSIT REVERSAL", "-90.00"),
    ], "10000.00", "7320.90")
    assert chq["ok"] is True and chq["balance_state"] == "BALANCED", chq
    _, sv = csv_import(bk, save, "2026-02-01", "2026-02-28", [("2026-02-11", "FROM CHEQUING", "300.00")],
                       "0.00", "300.00")
    _, cd = csv_import(bk, card, "2026-02-01", "2026-02-28", [("2026-02-10", "SETTLEMENT RECEIVED", "500.00")],
                       "500.00", "0.00")
    assert sv["ok"] and cd["ok"], (sv, cd)

    def line(st, text):
        return str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s AND description = %s",
                            [st["statement_id"], text])[0][0])

    ids = {t: line(chq, t) for t in ("OFFICE DEPOT 0042", "CLIENT DEPOSIT INV-2001", "LOAN PRINCIPAL FEB",
                                     "EQUIPMENT LATHE", "BROKERAGE TFR", "CRA INSTALMENT Q1", "VISA SETTLEMENT",
                                     "TO SAVINGS", "MISC 7781", "OFFICE DEPOT EQUIPMENT DESK",
                                     "CLIENT DEPOSIT REVERSAL")}
    ids["FROM CHEQUING"] = line(sv, "FROM CHEQUING")
    ids["SETTLEMENT RECEIVED"] = line(cd, "SETTLEMENT RECEIVED")
    yield {"inst": inst, "bk": bk, "ids": ids, "stmt": chq["statement_id"], "save": save, "card": card}


def current(i, line_id):
    return i.sql("SELECT class, basis, rule_id, version_no FROM tfai_line_class WHERE line_id = %s "
                 "ORDER BY version_no DESC LIMIT 1", [line_id])[0]


@pytest.mark.req("BNK-005")
def test_each_line_is_classed_by_a_rule_a_pairing_or_stays_unresolved(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    # the rules: refused without a reason or with an unknown class; then version 1
    assert i.code(bk.owner, "classification_rule_set", company_id=bk.cid, rules=RULES, reason="") == "E-INPUT-REASON"
    bad = RULES + [{"contains": "PAYROLL", "class": "WAGES"}]
    res = i.call(bk.owner, "classification_rule_set", company_id=bk.cid, rules=bad, reason="Synthetic rules")
    assert (res["code"], res["field"], res["row"]) == ("E-INPUT", "class", 7), res
    r = i.dok(bk.owner, "classification_rule_set", company_id=bk.cid, rules=RULES, reason="Synthetic first rules")
    assert (r["version_no"], r["unchanged"]) == (1, False)
    got = i.ok(bk.owner, "classification_rules_get", company_id=bk.cid)
    assert got["version_no"] == 1 and [x["rule_id"] for x in got["rules"]] == ["R1", "R2", "R3", "R4", "R5", "R6"]
    assert got["rules"][0] == {"rule_id": "R1", "contains": "office depot", "direction": "OUT", "account_kind": "ANY",
                               "class": "OPERATING_EXPENSE"}
    # the transfer and the card settlement are paired (R0 transfer_pair)
    i.ok(bk.usr, "transfer_pair", company_id=bk.cid, line_a=ids["TO SAVINGS"], line_b=ids["FROM CHEQUING"])
    i.ok(bk.usr, "transfer_pair", company_id=bk.cid, line_a=ids["VISA SETTLEMENT"], line_b=ids["SETTLEMENT RECEIVED"])
    out = i.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=cw["stmt"])
    assert out["rules_version"] == 1 and len(out["lines"]) == 11 and all(x["changed"] for x in out["lines"])
    for acct in (cw["save"], cw["card"]):
        i.ok(bk.usr, "line_classify", company_id=bk.cid, account_id=acct, month="2026-02")
    expect = {
        "OFFICE DEPOT 0042": ("OPERATING_EXPENSE", "RULE", "R1"),
        "CLIENT DEPOSIT INV-2001": ("REVENUE_RECEIPT", "RULE", "R2"),
        "LOAN PRINCIPAL FEB": ("LOAN_PRINCIPAL", "RULE", "R3"),
        "EQUIPMENT LATHE": ("CAPITAL_EXPENDITURE", "RULE", "R4"),
        "BROKERAGE TFR": ("INVESTMENT_PURCHASE", "RULE", "R5"),
        "CRA INSTALMENT Q1": ("TAX_INSTALMENT", "RULE", "R6"),
        "VISA SETTLEMENT": ("CARD_SETTLEMENT", "PAIRING", None),
        "SETTLEMENT RECEIVED": ("CARD_SETTLEMENT", "PAIRING", None),
        "TO SAVINGS": ("TRANSFER", "PAIRING", None),
        "FROM CHEQUING": ("TRANSFER", "PAIRING", None),
        "MISC 7781": ("UNRESOLVED", "NONE", None),  # no rule matches
        "OFFICE DEPOT EQUIPMENT DESK": ("UNRESOLVED", "NONE", None),  # R1 and R4 disagree
        "CLIENT DEPOSIT REVERSAL": ("UNRESOLVED", "NONE", None),  # R2 is for money in only
    }
    for text, (cls, basis, rule) in expect.items():
        assert current(i, ids[text])[:3] == (cls, basis, rule), text
    assert i.sql("SELECT reason FROM tfai_line_class WHERE line_id = %s", [ids["OFFICE DEPOT EQUIPMENT DESK"]]) == \
        [("classification rules version 1 disagree: R1, R4",)]
    # the pairing names its R0 event
    assert i.sql("SELECT c.event_id = l.economic_event_id FROM tfai_line_class c JOIN tfai_txn_line l ON l.id = c.line_id "
                 "WHERE c.line_id = %s", [ids["TO SAVINGS"]]) == [(True,)]
    # the uncertain lines stay UNRESOLVED in the worklist
    wl = i.ok(bk.usr, "worklist", company_id=bk.cid)["classification"]
    assert wl["unresolved"] == 3 and wl["unclassified"] == 0
    assert {x["line_id"] for x in wl["lines"]} == {ids["MISC 7781"], ids["OFFICE DEPOT EQUIPMENT DESK"],
                                                   ids["CLIENT DEPOSIT REVERSAL"]}
    # applying the rules again changes nothing (idempotent)
    again = i.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=cw["stmt"])
    assert not any(x["changed"] for x in again["lines"])
    assert i.sql("SELECT count(*) FROM tfai_line_class WHERE company_id = %s", [bk.cid]) == [(13,)]


@pytest.mark.req("BNK-011")
def test_a_reclassification_is_a_new_version_with_reason_user_and_time(cw):
    i, bk, ids = cw["inst"], cw["bk"], cw["ids"]
    misc = ids["MISC 7781"]
    # no reason, a reason too short, or UNRESOLVED as a class: refused, nothing written
    assert i.code(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, class_="x") == "E-PARAM-UNKNOWN"
    assert i.code(bk.owner, "line_classify", company_id=bk.cid, line_id=misc,
                  **{"class": "OPERATING_EXPENSE"}) == "E-INPUT-REASON"
    assert i.code(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, reason="ok",
                  **{"class": "OPERATING_EXPENSE"}) == "E-INPUT-REASON"
    assert i.code(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, reason="Not sure",
                  **{"class": "UNRESOLVED"}) == "E-INPUT"
    assert current(i, misc) == ("UNRESOLVED", "NONE", None, 1)
    r = i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, reason="Courier charge, receipt on file",
             **{"class": "OPERATING_EXPENSE"})
    assert r["lines"][0]["changed"] and r["lines"][0]["version_no"] == 2
    # the user reclassifies again: version 3; every version stays readable
    i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, reason="Courier for the lathe: part of its cost",
         **{"class": "CAPITAL_EXPENDITURE"})
    h = i.ok(bk.owner, "line_class_history", company_id=bk.cid, line_id=misc)["versions"]
    assert [(v["version_no"], v["class"], v["basis"]) for v in h] == [
        (1, "UNRESOLVED", "NONE"), (2, "OPERATING_EXPENSE", "CONFIRMATION"), (3, "CAPITAL_EXPENDITURE", "CONFIRMATION")]
    assert h[2]["reason"] == "Courier for the lathe: part of its cost" and h[2]["set_by_id"] == bk.owner["id"]
    assert h[1]["set_at"] <= h[2]["set_at"]
    # the same confirmation again writes nothing
    same = i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=misc, reason="Again",
                **{"class": "CAPITAL_EXPENDITURE"})
    assert same["lines"][0]["changed"] is False
    # a confirmation wins over a later rule; a rule change reclassifies the lines it now decides (new versions)
    rules2 = RULES + [{"contains": "MISC", "class": "OPERATING_EXPENSE"},
                      {"contains": "DEPOT EQUIPMENT", "class": "CAPITAL_EXPENDITURE"}]
    rules2[0] = {"contains": "OFFICE DEPOT 00", "direction": "OUT", "class": "OPERATING_EXPENSE"}
    assert i.dok(bk.owner, "classification_rule_set", company_id=bk.cid, rules=rules2,
                reason="Synthetic: desks are equipment")["version_no"] == 2
    out = i.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=cw["stmt"])
    changed = {x["line_id"]: (x["class"], x["rule_id"]) for x in out["lines"] if x["changed"]}
    desk = ids["OFFICE DEPOT EQUIPMENT DESK"]
    assert changed[desk] == ("CAPITAL_EXPENDITURE", "R4"), changed  # R4 and R8 agree
    assert misc not in changed and current(i, misc)[:2] == ("CAPITAL_EXPENDITURE", "CONFIRMATION")
    assert ids["OFFICE DEPOT 0042"] in changed  # same class, now by rules version 2
    assert current(i, ids["OFFICE DEPOT 0042"]) == ("OPERATING_EXPENSE", "RULE", "R1", 2)
    # the worklist no longer lists the confirmed line; the history is in the audit trail
    wl = i.ok(bk.usr, "worklist", company_id=bk.cid)["classification"]
    assert misc not in {x["line_id"] for x in wl["lines"]}
    assert i.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'LINE_CLASS_CONFIRMED'",
                 [bk.cid]) == [(2,)]
    # nothing changes a class in place
    assert super_sql("SELECT has_table_privilege('tfai_svc', 'tfai_line_class', 'UPDATE'), "
                     "has_table_privilege('tfai_app', 'tfai_line_class', 'SELECT')") == [(False, False)]


@pytest.mark.req("OPS-015")
def test_the_classification_migration_is_reversible(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp05-classify-rev")
    t = Inst("wp05br", tmp).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regclass('public.tfai_line_class') IS NOT NULL, "
                     "position('WP-05 B' IN pg_get_functiondef('public.tfai_tool_worklist(jsonb)'::regprocedure)) > 0, "
                     "(SELECT count(*) FROM tfai_tool WHERE name IN ('classification_rule_set', "
                     "'classification_rules_get', 'line_classify', 'line_class_history'))")[0]

    assert state() == ("71", True, True, 4)
    res = t.manage("migrate", "--database", "operator", "banking", "0009_wp05_chain", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("23", False, False, 0)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("71", True, True, 4)
