"""B-05 banking through the H-1 tools (FSD 0.3 FC-02.04, FC-03.01–03.03, 03.05–03.09; §4.5).
Synthetic CSV statements generated here."""
import uuid

import psycopg
import pytest

from core.money import AMOUNT_BOUND

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user
from .mcp import call, code, ok, settle
from .test_b03_membership import create_self, grant
from .test_h1_sources import register

BANK_MAP = {"date_column": "date", "date_format": "%Y-%m-%d", "description_column": "description",
            "amount_column": "amount", "positive_is": "CREDIT", "external_ref_column": "ref"}
CARD_MAP = {"date_column": "date", "date_format": "%Y-%m-%d", "description_column": "description",
            "credit_column": "credit", "debit_column": "debit"}


def csv_bytes(header, rows):
    return ("\n".join([",".join(header)] + [",".join(r) for r in rows]) + "\n").encode()


def lines(stmt):
    return super_sql("SELECT line_no, effect, amount_minor, currency, description, match_state, economic_event_id, "
                     "duplicate_of_id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [stmt])


def line_ids(stmt):
    return [str(r[0]) for r in super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [stmt])]


def exc_codes(subject_id):
    return sorted(r[0] for r in super_sql("SELECT code FROM tfai_exception WHERE subject_id = %s", [subject_id]))


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b05")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Banking Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Banking Synthetic")
    add_member(a, u["USER-A"])
    # S03R-04: an import needs the company profile (its functional currency)
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    usr = u["USER-A"]

    def acct(kind, cur, name, ident):
        return settle(usr, "account_register", company_id=a, kind=kind, currency=cur, institution="Synthetic Bank",
                  display_name=name, identifier=ident)["account_id"]

    return {"u": u, "A": a, "B": b, "bank": acct("BANK", "CAD", "Chequing", "6789"),  # WP-01 F-064: last four only
            "card": acct("CARD", "CAD", "Visa", "1111"), "usd_card": acct("CARD", "USD", "USD Visa", "5555"),
            "bank_map": ok(usr, "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"],
            "card_map": ok(usr, "mapping_create", company_id=a, kind="STATEMENT", spec=CARD_MAP)["mapping_id"]}


def src(fx, data, name):
    return register(fx["u"]["USER-A"], fx["A"], data, name, "text/csv")["source_id"]


def stmt_import(fx, source, account, mapping, start, end, opening, closing, user=None):
    return call(user or fx["u"]["USER-A"], "statement_import", company_id=fx["A"], source_id=source, account_id=account,
                mapping_id=mapping, period_start=start, period_end=end, opening=opening, closing=closing)


def import_bank(fx, rows, opening="1000.00", closing="1150.00", name=None, start="2026-01-01", end="2026-01-31"):
    s = src(fx, csv_bytes(("date", "description", "amount", "ref"), rows), name or f"bank-{uuid.uuid4().hex[:8]}.csv")
    res = stmt_import(fx, s, fx["bank"], fx["bank_map"], start, end, opening, closing)
    assert res["ok"], res
    return res["statement_id"], s


# ---------------------------------------------------------------- FC-03.01 accounts and masking (T03-12)
@pytest.mark.tid("T03-12")
def test_only_masked_identifiers_are_stored_or_shown(fx):
    u, a = fx["u"], fx["A"]
    listed = ok(u["USER-A"], "account_list", company_id=a)["accounts"]
    assert {x["masked_identifier"] for x in listed} >= {"****6789", "****1111"}
    stmt, s = import_bank(fx, [("2026-01-05", "Transfer from 000123456789", "250.00", "R1"),
                               ("2026-01-06", "Fee", "-100.00", "R2")], name="stmt-000123456789.csv")
    descs = [r[4] for r in lines(stmt)]
    assert "000123456789" not in " ".join(descs) and "****6789" in descs[0]  # FU-3 item 5 masking (WP-01)
    dump = " ".join(str(r) for t in ("tfai_account", "tfai_txn_line", "tfai_statement", "tfai_audit_event",
                                     "tfai_exception", "tfai_source_record")
                    for r in super_sql(f"SELECT * FROM {t} WHERE company_id = %s", [a]))
    assert "000123456789" not in dump and "4111111111111111" not in dump
    assert "000123456789" not in str(ok(u["USER-A"], "transaction_list", company_id=a))
    # WP-01 F-064 (NFR-020): the last four digits only; a full number is refused, never truncated or stored
    for ident in ("!!", "000123456789", "4111111111111111", "123"):
        res = call(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="X",
                   display_name="X", identifier=ident)
        assert (res["ok"], res["code"], res["rule"], res["field"]) == (False, "E-FIELD-RULE", "F-064", "identifier")
    dump = " ".join(str(r) for t in ("tfai_settings_version", "tfai_audit_event")
                    for r in super_sql(f"SELECT * FROM {t}"))
    assert "000123456789" not in dump and "4111111111111111" not in dump


# ---------------------------------------------------------------- FC-03.02/03.03 import and balance
@pytest.mark.tid("T03-01")
def test_bank_statement_balances(fx):
    stmt, s = import_bank(fx, [("2026-01-05", "Synthetic deposit", "250.00", "B1"),
                               ("2026-01-06", "Synthetic withdrawal", "-100.00", "B2")])
    got = ok(fx["u"]["USER-A"], "statement_get", company_id=fx["A"], statement_id=stmt)
    assert (got["balance_state"], got["computed_closing_minor"]) == ("BALANCED", 115000)
    assert [(r[1], r[2]) for r in lines(stmt)] == [("INCREASE", 25000), ("DECREASE", 10000)]
    assert super_sql("SELECT processing_state FROM tfai_source_record WHERE id = %s", [s])[0][0] == "PROCESSED"
    again = stmt_import(fx, s, fx["bank"], fx["bank_map"], "2026-01-01", "2026-01-31", "1000.00", "1150.00")
    assert again == {"ok": False, "code": "E-STATE-TRANSITION"}  # a source is imported once


@pytest.mark.tid("T03-02")
def test_unbalanced_statement_fails_with_high_exception(fx):
    stmt, _ = import_bank(fx, [("2026-02-05", "Synthetic deposit", "250.00", "C1"),
                               ("2026-02-06", "Synthetic withdrawal", "-100.00", "C2")], opening="1150.00", closing="1301.00",
                          start="2026-02-01", end="2026-02-28")
    assert super_sql("SELECT balance_state FROM tfai_statement WHERE id = %s", [stmt])[0][0] == "BALANCE_FAILED"
    assert super_sql("SELECT code, risk, status FROM tfai_exception WHERE subject_id = %s", [stmt]) == \
        [("BALANCE_MISMATCH", "HIGH", "OPEN")]  # WP-03 FU-25 item 5 (build note D-9): renamed from BALANCE_FAILED


@pytest.mark.tid("T03-03", "T03-04")
def test_card_statement_uses_the_liability_convention_from_the_account_kind(fx):
    s = src(fx, csv_bytes(("date", "description", "debit", "credit"), [
        ("2026-01-10", "Synthetic purchase", "200.00", ""), ("2026-01-20", "Synthetic payment", "", "300.00")]), "card-jan.csv")
    res = stmt_import(fx, s, fx["card"], fx["card_map"], "2026-01-01", "2026-01-31", "500.00", "400.00")
    assert (res["balance_state"], res["computed_closing_minor"]) == ("BALANCED", 40000)
    assert [(r[1], r[2]) for r in lines(res["statement_id"])] == [("INCREASE", 20000), ("DECREASE", 30000)]
    # T03-04 hook: the asset convention applied to the same card lines fails the check
    asset = super_sql("SELECT 50000 + CASE tfai_effect_for('BANK','DEBIT') WHEN 'INCREASE' THEN 20000 ELSE -20000 END "
                      "+ CASE tfai_effect_for('BANK','CREDIT') WHEN 'INCREASE' THEN 30000 ELSE -30000 END")[0][0]
    assert asset != 40000
    assert super_sql("SELECT tfai_effect_for('CARD', 'DEBIT')")[0][0] == "INCREASE"


@pytest.mark.tid("T03-05")
def test_minor_unit_sums_are_exact_and_extra_precision_is_rejected(fx):
    stmt, _ = import_bank(fx, [("2026-03-02", "Synthetic a", "0.10", "D1"), ("2026-03-03", "Synthetic b", "0.20", "D2")],
                          opening="0.00", closing="0.30", start="2026-03-01", end="2026-03-31")
    assert super_sql("SELECT balance_state, computed_closing_minor FROM tfai_statement WHERE id = %s", [stmt])[0] == ("BALANCED", 30)
    s = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-03-04", "Synthetic", "1.005", "D3")]), "precision.csv")
    before = super_sql("SELECT count(*) FROM tfai_statement")[0][0]
    assert stmt_import(fx, s, fx["bank"], fx["bank_map"], "2026-03-01", "2026-03-31", "0.00", "1.01")["code"] == "E-AMT-PRECISION"
    assert super_sql("SELECT count(*) FROM tfai_statement")[0][0] == before


@pytest.mark.tid("T03-13")
def test_range_mix_and_currency_errors_store_nothing(fx):
    u, a = fx["u"], fx["A"]
    before = super_sql("SELECT (SELECT count(*) FROM tfai_statement), (SELECT count(*) FROM tfai_txn_line)")[0]
    huge = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-04-01", "Synthetic", "15000000000000.00", "E1")]),
               "huge.csv")
    # WP-03 (build note D-7): the stored text is masked, so a line amount of 8 or more integer digits reaches the parser
    # as ****dddd and is refused as masked before any range check; its range is checked on the full-bytes path
    res = stmt_import(fx, huge, fx["bank"], fx["bank_map"], "2026-04-01", "2026-04-30", "0.00", "0.00")
    assert (res["code"], res["reason"], res["row"], res["column"]) == ("E-PARSER-FORMAT", "MASKED", 2, "amount")
    big = f"{(AMOUNT_BOUND // 2) // 100}.00"
    over = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-04-01", "Synthetic", big, "E2")] * 3), "overflow.csv")
    assert stmt_import(fx, over, fx["bank"], fx["bank_map"], "2026-04-01", "2026-04-30", "0.00", "0.00")["code"] == \
        "E-PARSER-FORMAT"
    small = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-04-01", "Synthetic", "1.00", "E3")]), "range.csv")
    assert stmt_import(fx, small, fx["bank"], fx["bank_map"], "2026-04-01", "2026-04-30", "0.00",
                       "15000000000000.00")["code"] == "E-AMT-RANGE"  # a balance out of range
    cm = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=dict(BANK_MAP, currency_column="cur"))
    mix = src(fx, csv_bytes(("date", "description", "amount", "ref", "cur"), [("2026-04-02", "Synthetic", "1.00", "", "USD")]),
              "mix.csv")
    assert stmt_import(fx, mix, fx["bank"], cm["mapping_id"], "2026-04-01", "2026-04-30", "0", "1.00")["code"] == "E-CURRENCY-MIX"
    bad = src(fx, csv_bytes(("date", "description", "amount", "ref", "cur"), [("2026-04-03", "Synthetic", "1.00", "", "XYZ")]),
              "badcur.csv")
    assert stmt_import(fx, bad, fx["bank"], cm["mapping_id"], "2026-04-01", "2026-04-30", "0", "1.00")["code"] == "E-CURRENCY"
    res = call(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="XYZ", institution="X",
               display_name="X", identifier="1234")
    assert (res["code"], res["rule"], res["field"]) == ("E-FIELD-RULE", "F-063", "currency")  # WP-01 field rule
    assert super_sql("SELECT (SELECT count(*) FROM tfai_statement), (SELECT count(*) FROM tfai_txn_line)")[0] == before


@pytest.mark.tid("T03-06")
def test_foreign_currency_line_raises_fx_unsupported_without_cad_value(fx):
    s = src(fx, csv_bytes(("date", "description", "debit", "credit"), [("2026-01-12", "Synthetic USD purchase", "42.00", "")]),
            "usd-card.csv")
    res = stmt_import(fx, s, fx["usd_card"], fx["card_map"], "2026-01-01", "2026-01-31", "0.00", "42.00")
    (line,) = lines(res["statement_id"])
    assert (line[2], line[3]) == (4200, "USD")
    cols = {r[0] for r in super_sql("SELECT column_name FROM information_schema.columns WHERE table_name = 'tfai_txn_line'")}
    assert not any("cad" in c or "functional" in c for c in cols)
    assert exc_codes(line_ids(res["statement_id"])[0]) == ["FX_UNSUPPORTED"]


def test_statement_reimport_links_duplicate_lines_and_does_not_double_count(fx):
    rows = [("2026-05-02", "Synthetic coffee", "-4.50", ""), ("2026-05-02", "Synthetic coffee", "-4.50", ""),
            ("2026-05-03", "Synthetic salary", "100.00", "P1")]
    first, _ = import_bank(fx, rows, opening="0.00", closing="91.00", start="2026-05-01", end="2026-05-31", name="may.csv")
    again, _ = import_bank(fx, rows, opening="0.00", closing="91.00", start="2026-05-01", end="2026-05-31",
                           name="may-copy.csv")
    assert [str(r[7]) for r in lines(again)] == line_ids(first)  # each linked to its own original occurrence
    listed = {x["line_id"] for x in ok(fx["u"]["USER-A"], "transaction_list", company_id=fx["A"])["lines"]}
    assert not listed & set(line_ids(again)) and set(line_ids(first)) <= listed


def test_statement_and_mapping_validation(fx):
    u, a = fx["u"], fx["A"]
    s = src(fx, b"when,what\n2026-01-01,x\n", "bad-cols.csv")
    assert stmt_import(fx, s, fx["bank"], fx["bank_map"], "2026-01-01", "2026-01-31", "0", "0")["code"] == "E-MAP-INVALID"
    s2 = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-01-01", "x", "1.00", "")]), "period.csv")
    assert stmt_import(fx, s2, fx["bank"], fx["bank_map"], "2026-02-01", "2026-01-01", "0", "1.00")["code"] == "E-INPUT-PERIOD"
    s3 = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-02-30", "x", "1.00", "")]), "baddate.csv")
    assert stmt_import(fx, s3, fx["bank"], fx["bank_map"], "2026-02-01", "2026-02-28", "0", "1.00")["code"] == "E-INPUT-DATE"
    for spec in ({"date_column": "d"}, dict(BANK_MAP, evil="x"), dict(BANK_MAP, credit_column="c"),
                 dict(BANK_MAP, positive_is="UP")):
        assert code(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=spec) == "E-MAP-INVALID"
    quoted = src(fx, b'date,description,amount,ref\n2026-01-09,"Synthetic, quoted ""shop""",-1.00,\n', "quoted.csv")
    res = stmt_import(fx, quoted, fx["bank"], fx["bank_map"], "2026-01-01", "2026-01-31", "1.00", "0.00")
    assert lines(res["statement_id"])[0][4] == 'Synthetic, quoted "shop"'


# ---------------------------------------------------------------- FC-02.04 manual record, FC-03.05 events (T03-07)
@pytest.mark.tid("T03-07")
def test_one_purchase_from_three_sources_is_one_event_and_a_second_purchase_stays_distinct(fx):
    u, a = fx["u"], fx["A"]
    usr = u["USER-A"]
    receipt = register(usr, a, b"Synthetic receipt: office chair 120.00 CAD, 2026-06-10\n", "receipt.txt")["source_id"]
    s = src(fx, csv_bytes(("date", "description", "debit", "credit"), [("2026-06-10", "Synthetic office store", "120.00", ""),
                                                                       ("2026-06-20", "Synthetic office store", "120.00", "")]),
            "card-jun.csv")
    st = stmt_import(fx, s, fx["card"], fx["card_map"], "2026-06-01", "2026-06-30", "0.00", "240.00")["statement_id"]
    first, second = line_ids(st)
    manual = ok(usr, "manual_record_create", company_id=a, source_id=receipt, date="2026-06-10", amount="120.00",
                currency="CAD", description="Office chair (receipt)")["manual_record_id"]
    cands = ok(usr, "event_candidates", company_id=a, member_type="TXN_LINE", member_id=first)["candidates"]
    assert ["MANUAL_RECORD", manual] in cands and ["TXN_LINE", second] not in cands  # 10 days apart
    event = ok(usr, "event_confirm", company_id=a, kind="EXPENSE",
               members=[["TXN_LINE", first], ["MANUAL_RECORD", manual], ["SOURCE", receipt]])["event_id"]
    assert {m[0] for m in super_sql("SELECT member_type FROM tfai_event_member WHERE event_id = %s", [event])} == \
        {"TXN_LINE", "MANUAL_RECORD", "SOURCE"}
    assert super_sql("SELECT economic_event_id FROM tfai_txn_line WHERE id = %s", [second])[0][0] is None
    assert code(usr, "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", first]]) == "E-CONFLICT"
    assert code(usr, "event_confirm", company_id=a, kind="TRANSFER", members=[["TXN_LINE", second]]) == "E-INPUT-KIND"
    assert ok(usr, "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", second]])["event_id"] != event


def test_manual_record_correction_supersedes_once(fx):
    u, a = fx["u"], fx["A"]
    att = register(u["USER-A"], a, b"Synthetic cash note 12.00\n", "cash-note.txt")["source_id"]
    m1 = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=att, date="2026-06-11", amount="12.00",
            currency="CAD", description="Taxi")["manual_record_id"]
    m2 = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=att, date="2026-06-11", amount="13.00",
            currency="CAD", description="Taxi corrected", supersedes_id=m1)["manual_record_id"]
    assert super_sql("SELECT supersedes_id::text, amount_minor, evidence_state FROM tfai_manual_record WHERE id = %s", [m2])[0] \
        == (m1, 1300, "UNREVIEWED")
    assert code(u["USER-A"], "manual_record_create", company_id=a, source_id=att, date="2026-06-11", amount="14.00",
                currency="CAD", description="again", supersedes_id=m1) == "E-CONFLICT"


# ---------------------------------------------------------------- FC-03.06 transfers (T03-08)
@pytest.mark.tid("T03-08")
def test_transfer_and_card_payment_are_classified_not_expense(fx):
    u, a = fx["u"], fx["A"]
    usr = u["USER-A"]
    bstmt, _ = import_bank(fx, [("2026-07-15", "Synthetic card payment", "-300.00", "T1")], opening="1000.00",
                           closing="700.00", start="2026-07-01", end="2026-07-31")
    cs = src(fx, csv_bytes(("date", "description", "debit", "credit"), [("2026-07-15", "Synthetic payment received", "", "300.00")]),
             "card-jul.csv")
    cstmt = stmt_import(fx, cs, fx["card"], fx["card_map"], "2026-07-01", "2026-07-31", "300.00", "0.00")["statement_id"]
    ev = ok(usr, "transfer_pair", company_id=a, line_a=line_ids(bstmt)[0], line_b=line_ids(cstmt)[0])["event_id"]
    assert super_sql("SELECT kind, amount_minor, currency FROM tfai_economic_event WHERE id = %s", [ev])[0] == \
        ("CARD_SETTLEMENT", 30000, "CAD")
    sav = settle(usr, "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
             display_name="Savings", identifier="9876")["account_id"]
    s1 = src(fx, csv_bytes(("date", "description", "amount", "ref"), [("2026-07-16", "Synthetic in", "50.00", "")]), "sav.csv")
    st1 = stmt_import(fx, s1, sav, fx["bank_map"], "2026-07-01", "2026-07-31", "0.00", "50.00")["statement_id"]
    out_, _ = import_bank(fx, [("2026-07-16", "Synthetic out", "-50.00", "")], opening="50.00", closing="0.00",
                          start="2026-07-01", end="2026-07-31")
    tr = ok(usr, "transfer_pair", company_id=a, line_a=line_ids(out_)[0], line_b=line_ids(st1)[0])["event_id"]
    assert super_sql("SELECT kind FROM tfai_economic_event WHERE id = %s", [tr])[0][0] == "TRANSFER"
    assert code(usr, "transfer_pair", company_id=a, line_a=line_ids(out_)[0], line_b=line_ids(out_)[0]) == "E-INPUT-TRANSFER"


# ---------------------------------------------------------------- FC-03.07/03.09 manual match (T03-09, T03-10)
@pytest.mark.tid("T03-09", "T03-10")
def test_manual_match_records_difference_and_stays_unresolved_until_owner_resolves(fx):
    u, a = fx["u"], fx["A"]
    usr, owner = u["USER-A"], u["OWNER-A"]
    s1, _ = import_bank(fx, [("2026-08-01", "Synthetic left", "100.00", "M1"), ("2026-08-02", "Synthetic right", "-99.50", "M2"),
                             ("2026-08-03", "Synthetic unmatched", "1.00", "M3")],
                        opening="0.00", closing="1.50", start="2026-08-01", end="2026-08-31")
    left, right, lone = line_ids(s1)
    m = ok(usr, "match_create", company_id=a, left_type="TXN_LINE", left_id=left, right_type="TXN_LINE", right_id=right)
    assert (m["difference_minor"], m["state"]) == (50, "UNRESOLVED")
    assert {r[0] for r in super_sql("SELECT match_state FROM tfai_txn_line WHERE id IN (%s, %s)", [left, right])} == {"UNRESOLVED"}
    assert exc_codes(m["match_id"]) == ["MATCH_DIFFERENCE"]
    unmatched = ok(usr, "transaction_list", company_id=a, state="UNMATCHED")["lines"]  # T03-10
    assert any(x["description"] == "Synthetic unmatched" for x in unmatched)
    eid = super_sql("SELECT id FROM tfai_exception WHERE subject_id = %s", [m["match_id"]])[0][0]
    assert code(owner, "exception_resolve", company_id=a, exception_id=eid, reason="x") == "E-INPUT-CODE"  # only 03.09
    assert code(owner, "match_resolve", company_id=a, match_id=m["match_id"], reason="", evidence="letter") == "E-INPUT-REASON"
    ok(owner, "match_resolve", company_id=a, match_id=m["match_id"], reason="rounding agreed", evidence="bank letter SYN-1")
    assert super_sql("SELECT state FROM tfai_manual_match WHERE id = %s", [m["match_id"]])[0][0] == "RESOLVED_DIFFERENCE"
    assert {r[0] for r in super_sql("SELECT match_state FROM tfai_txn_line WHERE id IN (%s, %s)", [left, right])} == \
        {"RESOLVED_DIFFERENCE"}
    assert super_sql("SELECT status FROM tfai_exception WHERE id = %s", [eid])[0][0] == "RESOLVED"
    with app_tx(user=owner, company=a) as conn:  # never MATCHED with a non-zero difference
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE tfai_manual_match SET state = 'MATCHED' WHERE id = %s", [m["match_id"]])
    slip = register(usr, a, b"Synthetic slip 1.00\n", "slip.txt")["source_id"]
    mr = ok(usr, "manual_record_create", company_id=a, source_id=slip, date="2026-08-03", amount="1.00", currency="CAD",
            description="slip")["manual_record_id"]
    exact = ok(usr, "match_create", company_id=a, left_type="TXN_LINE", left_id=lone, right_type="MANUAL_RECORD", right_id=mr)
    assert exact["state"] == "MATCHED"


# ---------------------------------------------------------------- isolation and immutability
def test_banking_rows_are_company_isolated_and_content_immutable(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    stmt, _ = import_bank(fx, [("2026-09-01", "Synthetic iso", "1.00", "")], opening="0", closing="1.00",
                          start="2026-09-01", end="2026-09-30")
    lid = line_ids(stmt)[0]
    with app_tx(user=u["OWNER-B"], company=b) as conn:
        for t in ("tfai_account", "tfai_statement", "tfai_txn_line", "tfai_csv_mapping", "tfai_manual_record",
                  "tfai_economic_event", "tfai_event_member", "tfai_manual_match"):
            assert conn.execute(f"SELECT count(*) FROM {t} WHERE company_id = %s", [a]).fetchone()[0] == 0, t
    assert code(u["OWNER-B"], "match_create", company_id=b, left_type="TXN_LINE", left_id=lid, right_type="TXN_LINE",
                right_id=line_ids(stmt)[0]) == "E-INPUT-MEMBERS"
    assert code(u["OWNER-B"], "statement_get", company_id=b, statement_id=stmt) == "E-NOT-FOUND"
    assert code(u["OWNER-B"], "transfer_pair", company_id=b, line_a=lid, line_b=uuid.uuid4()) == "E-NOT-FOUND"
    for sql in ("UPDATE tfai_txn_line SET amount_minor = 1 WHERE id = %s", "DELETE FROM tfai_txn_line WHERE id = %s",
                "UPDATE tfai_statement SET closing_minor = 0 WHERE id = (SELECT statement_id FROM tfai_txn_line WHERE id = %s)"):
        with app_tx(user=u["OWNER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql, [lid])
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # event link is set once; match state machine holds
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE tfai_txn_line SET match_state = 'RESOLVED_DIFFERENCE' WHERE id = %s", [lid])
