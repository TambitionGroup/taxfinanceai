"""B-05 banking (FSD 0.3 FC-02.04, FC-03.01–03.03, 03.05–03.09; §3.2 banking tables; §4.5).

Synthetic CSV statements generated here. Services run inside one transaction with the same
validated context a request carries (tests.test_b04_sources.as_request)."""
import hashlib
import uuid

import psycopg
import pytest

from core.money import AMOUNT_BOUND
from tenancy.context import TenantContext
from tenancy.errors import DomainError

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .test_b03_membership import accept, create_self, error_code, grant, http, invite
from .test_b04_sources import as_request, upload

BANK_MAP = {"date_column": "date", "date_format": "%Y-%m-%d", "description_column": "description",
            "amount_column": "amount", "positive_is": "CREDIT", "external_ref_column": "ref"}
CARD_MAP = {"date_column": "date", "date_format": "%Y-%m-%d", "description_column": "description",
            "credit_column": "credit", "debit_column": "debit"}


def tenant(user, cid):
    role, state = super_sql("SELECT m.role, c.workspace_state FROM tfai_membership m JOIN tfai_company c "
                            "ON c.id = m.company_id WHERE m.company_id = %s AND m.user_id = %s AND m.status = 'ACTIVE'",
                            [cid, user.pk])[0]
    return TenantContext(company_id=cid, company_name="x", workspace_state=state, role=role, membership_id=1)


def svc(user, cid, name, *args, **kw):
    from banking import services

    return as_request(user, cid, lambda: getattr(services, name)(user.pk, tenant(user, cid), *args, **kw))


def refused(user, cid, name, *args, **kw):
    with pytest.raises(DomainError) as e:
        svc(user, cid, name, *args, **kw)
    return e.value.code


def csv_bytes(header, rows):
    return ("\n".join([",".join(header)] + [",".join(r) for r in rows]) + "\n").encode()


def statement_row(sid):
    return super_sql("SELECT balance_state, computed_closing_minor, opening_minor, closing_minor, currency "
                     "FROM tfai_statement WHERE id = %s", [sid])[0]


def lines(stmt):
    return super_sql("SELECT line_no, effect, amount_minor, currency, description, match_state, economic_event_id, "
                     "duplicate_of_id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [stmt])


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
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    usr = u["USER-A"]
    bank = svc(usr, a, "register_account", "BANK", "CAD", "Synthetic Bank", "Chequing", "000123456789")
    card = svc(usr, a, "register_account", "CARD", "CAD", "Synthetic Card Co", "Visa", "4111111111111111")
    usd_card = svc(usr, a, "register_account", "CARD", "USD", "Synthetic Card Co", "USD Visa", "5555")
    bank_map = svc(usr, a, "create_mapping", "STATEMENT", BANK_MAP)
    card_map = svc(usr, a, "create_mapping", "STATEMENT", CARD_MAP)
    return {"u": u, "A": a, "B": b, "bank": bank, "card": card, "usd_card": usd_card, "bank_map": bank_map,
            "card_map": card_map}


def import_bank(fx, rows, opening="1000.00", closing="1150.00", name=None, start="2026-01-01", end="2026-01-31"):
    u, a = fx["u"], fx["A"]
    src = upload(u["USER-A"], a, name or f"bank-{uuid.uuid4().hex[:8]}.csv",
                 csv_bytes(("date", "description", "amount", "ref"), rows))
    return svc(u["USER-A"], a, "import_statement", src, fx["bank"], fx["bank_map"], start, end, opening, closing), src


# ---------------------------------------------------------------- FC-03.01 accounts and masking (T03-12)
@pytest.mark.tid("T03-12")
def test_only_masked_identifiers_are_stored_or_shown(fx):
    u, a = fx["u"], fx["A"]
    acct = super_sql("SELECT masked_identifier FROM tfai_account WHERE id = %s", [fx["bank"]])[0][0]
    assert acct == "********6789"
    stmt, src = import_bank(fx, [("2026-01-05", "Transfer from 000123456789", "250.00", "R1"),
                                 ("2026-01-06", "Fee", "-100.00", "R2")], name="stmt-000123456789.csv")
    descs = [r[4] for r in lines(stmt)]
    assert "000123456789" not in " ".join(descs) and "********6789" in descs[0]
    fname = super_sql("SELECT original_filename FROM tfai_source_record WHERE id = %s", [src])[0][0]
    assert "000123456789" not in fname
    dump = " ".join(str(r) for t in ("tfai_account", "tfai_txn_line", "tfai_statement", "tfai_audit_event",
                                     "tfai_exception", "tfai_source_record")
                    for r in super_sql(f"SELECT * FROM {t} WHERE company_id = %s", [a]))
    assert "000123456789" not in dump and "4111111111111111" not in dump
    page = http(u["USER-A"]).get(f"/c/{a}/accounts/").content.decode()
    assert "000123456789" not in page and "********6789" in page
    assert refused(u["USER-A"], a, "register_account", "BANK", "CAD", "X", "X", "12-34") == "E-ID-UNMASKED"


# ---------------------------------------------------------------- FC-03.02/03.03 import and balance (T03-01..05, T03-13)
@pytest.mark.tid("T03-01")
def test_bank_statement_balances(fx):
    stmt, src = import_bank(fx, [("2026-01-05", "Synthetic deposit", "250.00", "B1"),
                                 ("2026-01-06", "Synthetic withdrawal", "-100.00", "B2")])
    assert statement_row(stmt)[:2] == ("BALANCED", 115000)
    assert [(r[1], r[2]) for r in lines(stmt)] == [("INCREASE", 25000), ("DECREASE", 10000)]
    assert super_sql("SELECT processing_state FROM tfai_source_record WHERE id = %s", [src])[0][0] == "PROCESSED"


@pytest.mark.tid("T03-02")
def test_unbalanced_statement_fails_with_high_exception(fx):
    stmt, _ = import_bank(fx, [("2026-02-05", "Synthetic deposit", "250.00", "C1"),
                               ("2026-02-06", "Synthetic withdrawal", "-100.00", "C2")], closing="1151.00",
                          start="2026-02-01", end="2026-02-28")
    assert statement_row(stmt)[0] == "BALANCE_FAILED"
    assert super_sql("SELECT code, risk, status FROM tfai_exception WHERE subject_id = %s", [stmt]) == \
        [("BALANCE_FAILED", "HIGH", "OPEN")]


@pytest.mark.tid("T03-03", "T03-04")
def test_card_statement_uses_the_liability_convention_from_the_account_kind(fx):
    from banking import services

    u, a = fx["u"], fx["A"]
    src = upload(u["USER-A"], a, "card-jan.csv", csv_bytes(("date", "description", "debit", "credit"), [
        ("2026-01-10", "Synthetic purchase", "200.00", ""), ("2026-01-20", "Synthetic payment", "", "300.00")]))
    stmt = svc(u["USER-A"], a, "import_statement", src, fx["card"], fx["card_map"], "2026-01-01", "2026-01-31",
               "500.00", "400.00")
    assert statement_row(stmt)[:2] == ("BALANCED", 40000)
    eff = [(r[1], r[2]) for r in lines(stmt)]
    assert eff == [("INCREASE", 20000), ("DECREASE", 30000)]  # owed goes up with a purchase
    # T03-04 test hook: the asset convention applied to the same card lines fails the check
    asset_lines = [(services.effect_for("BANK", "DEBIT"), 20000), (services.effect_for("BANK", "CREDIT"), 30000)]
    assert services.compute_closing(50000, asset_lines) != 40000
    assert services.effect_for("CARD", "DEBIT") == "INCREASE"  # production path: convention from account kind


@pytest.mark.tid("T03-05")
def test_minor_unit_sums_are_exact_and_extra_precision_is_rejected(fx):
    u, a = fx["u"], fx["A"]
    stmt, _ = import_bank(fx, [("2026-03-02", "Synthetic a", "0.10", "D1"), ("2026-03-03", "Synthetic b", "0.20", "D2")],
                          opening="0.00", closing="0.30", start="2026-03-01", end="2026-03-31")
    assert statement_row(stmt)[:2] == ("BALANCED", 30)
    src = upload(u["USER-A"], a, "precision.csv", csv_bytes(("date", "description", "amount", "ref"),
                                                             [("2026-03-04", "Synthetic", "1.005", "D3")]))
    before = super_sql("SELECT count(*) FROM tfai_statement")[0][0]
    assert refused(u["USER-A"], a, "import_statement", src, fx["bank"], fx["bank_map"], "2026-03-01", "2026-03-31",
                   "0.00", "1.01") == "E-AMT-PRECISION"
    assert super_sql("SELECT count(*) FROM tfai_statement")[0][0] == before


@pytest.mark.tid("T03-13")
def test_range_mix_and_currency_errors_store_nothing(fx):
    from core import money

    u, a = fx["u"], fx["A"]
    before = (super_sql("SELECT count(*) FROM tfai_statement")[0][0], super_sql("SELECT count(*) FROM tfai_txn_line")[0][0])
    huge = upload(u["USER-A"], a, "huge.csv", csv_bytes(("date", "description", "amount", "ref"),
                                                        [("2026-04-01", "Synthetic", "15000000000000.00", "E1")]))
    assert refused(u["USER-A"], a, "import_statement", huge, fx["bank"], fx["bank_map"], "2026-04-01", "2026-04-30",
                   "0.00", "0.00") == "E-AMT-RANGE"
    big = f"{(AMOUNT_BOUND // 2) // 100}.00"
    over = upload(u["USER-A"], a, "overflow.csv", csv_bytes(("date", "description", "amount", "ref"),
                                                            [("2026-04-01", "Synthetic", big, "E2")] * 3))
    assert refused(u["USER-A"], a, "import_statement", over, fx["bank"], fx["bank_map"], "2026-04-01", "2026-04-30",
                   "0.00", "0.00") == "E-AMT-RANGE"
    with pytest.raises(DomainError) as e:
        money.add_minor("USD", 100, "CAD", 100)
    assert e.value.code == "E-CURRENCY-MIX"
    assert refused(u["USER-A"], a, "register_account", "BANK", "XYZ", "X", "X", "1234") == "E-CURRENCY"
    assert (super_sql("SELECT count(*) FROM tfai_statement")[0][0],
            super_sql("SELECT count(*) FROM tfai_txn_line")[0][0]) == before


@pytest.mark.tid("T03-06")
def test_foreign_currency_line_raises_fx_unsupported_without_cad_value(fx):
    u, a = fx["u"], fx["A"]
    src = upload(u["USER-A"], a, "usd-card.csv", csv_bytes(("date", "description", "debit", "credit"),
                                                           [("2026-01-12", "Synthetic USD purchase", "42.00", "")]))
    stmt = svc(u["USER-A"], a, "import_statement", src, fx["usd_card"], fx["card_map"], "2026-01-01", "2026-01-31",
               "0.00", "42.00")
    (line,) = lines(stmt)
    assert (line[2], line[3]) == (4200, "USD")
    cols = {r[0] for r in super_sql("SELECT column_name FROM information_schema.columns WHERE table_name = 'tfai_txn_line'")}
    assert not any("cad" in c or "functional" in c for c in cols)  # no converted value exists anywhere
    lid = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [stmt])[0][0]
    assert exc_codes(lid) == ["FX_UNSUPPORTED"]


def test_statement_reimport_links_duplicate_lines_and_does_not_double_count(fx):
    rows = [("2026-05-02", "Synthetic coffee", "-4.50", ""), ("2026-05-02", "Synthetic coffee", "-4.50", ""),
            ("2026-05-03", "Synthetic salary", "100.00", "P1")]
    first, _ = import_bank(fx, rows, opening="0.00", closing="91.00", start="2026-05-01", end="2026-05-31",
                           name="may.csv")
    again, _ = import_bank(fx, rows, opening="0.00", closing="91.00", start="2026-05-01", end="2026-05-31",
                           name="may-copy.csv")
    orig = {r[0]: r for r in super_sql("SELECT line_no, id FROM tfai_txn_line WHERE statement_id = %s", [first])}
    dup = lines(again)
    assert [r[7] for r in dup] == [orig[1][1], orig[2][1], orig[3][1]]  # each linked to its own original
    assert statement_row(again)[0] == "BALANCED"


def test_statement_validation_errors(fx):
    u, a = fx["u"], fx["A"]
    src = upload(u["USER-A"], a, "bad-cols.csv", b"when,what\n2026-01-01,x\n")
    assert refused(u["USER-A"], a, "import_statement", src, fx["bank"], fx["bank_map"], "2026-01-01", "2026-01-31",
                   "0", "0") == "E-MAP-INVALID"
    ok = upload(u["USER-A"], a, "period.csv", csv_bytes(("date", "description", "amount", "ref"), [("2026-01-01", "x", "1.00", "")]))
    assert refused(u["USER-A"], a, "import_statement", ok, fx["bank"], fx["bank_map"], "2026-02-01", "2026-01-01",
                   "0", "1.00") == "E-INPUT-PERIOD"
    assert refused(u["USER-A"], a, "create_mapping", "STATEMENT", {"date_column": "d"}) == "E-MAP-INVALID"
    assert refused(u["USER-A"], a, "create_mapping", "STATEMENT", dict(BANK_MAP, evil="x")) == "E-MAP-INVALID"


# ---------------------------------------------------------------- FC-02.04 manual record, FC-03.05 events (T03-07)
@pytest.mark.tid("T03-07")
def test_one_purchase_from_three_sources_is_one_event_and_a_second_purchase_stays_distinct(fx):
    u, a = fx["u"], fx["A"]
    usr = u["USER-A"]
    receipt = upload(usr, a, "receipt.txt", b"Synthetic receipt: office chair 120.00 CAD, 2026-06-10\n")
    src = upload(usr, a, "card-jun.csv", csv_bytes(("date", "description", "debit", "credit"),
                                                   [("2026-06-10", "Synthetic office store", "120.00", ""),
                                                    ("2026-06-20", "Synthetic office store", "120.00", "")]))
    stmt = svc(usr, a, "import_statement", src, fx["card"], fx["card_map"], "2026-06-01", "2026-06-30", "0.00", "240.00")
    first, second = [r[0] for r in super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [stmt])]
    manual = svc(usr, a, "create_manual_record", receipt, "2026-06-10", "120.00", "CAD", "Office chair (receipt)")
    cands = svc(usr, a, "candidates", "TXN_LINE", first)
    assert ("MANUAL_RECORD", manual) in cands and ("TXN_LINE", second) not in cands  # 10 days apart
    event = svc(usr, a, "confirm_event", "EXPENSE", [("TXN_LINE", first), ("MANUAL_RECORD", manual), ("SOURCE", receipt)])
    members = super_sql("SELECT member_type, member_id FROM tfai_event_member WHERE event_id = %s ORDER BY 1", [event])
    assert {m[0] for m in members} == {"TXN_LINE", "MANUAL_RECORD", "SOURCE"}
    assert super_sql("SELECT economic_event_id FROM tfai_txn_line WHERE id = %s", [second])[0][0] is None
    assert refused(usr, a, "confirm_event", "EXPENSE", [("TXN_LINE", first)]) == "E-CONFLICT"  # one event per member
    other = svc(usr, a, "confirm_event", "EXPENSE", [("TXN_LINE", second)])
    assert other != event


def test_manual_record_correction_supersedes(fx):
    u, a = fx["u"], fx["A"]
    att = upload(u["USER-A"], a, "cash-note.txt", b"Synthetic cash note 12.00\n")
    m1 = svc(u["USER-A"], a, "create_manual_record", att, "2026-06-11", "12.00", "CAD", "Taxi")
    m2 = svc(u["USER-A"], a, "create_manual_record", att, "2026-06-11", "13.00", "CAD", "Taxi corrected", supersedes=m1)
    assert super_sql("SELECT supersedes_id, amount_minor, evidence_state FROM tfai_manual_record WHERE id = %s", [m2])[0] \
        == (m1, 1300, "UNREVIEWED")
    assert refused(u["USER-A"], a, "create_manual_record", att, "2026-06-11", "14.00", "CAD", "again", supersedes=m1) \
        == "E-CONFLICT"  # a record is superseded at most once


# ---------------------------------------------------------------- FC-03.06 transfers (T03-08)
@pytest.mark.tid("T03-08")
def test_transfer_and_card_payment_are_classified_not_expense(fx):
    u, a = fx["u"], fx["A"]
    usr = u["USER-A"]
    bstmt, _ = import_bank(fx, [("2026-07-15", "Synthetic card payment", "-300.00", "T1")], opening="1000.00",
                           closing="700.00", start="2026-07-01", end="2026-07-31")
    csrc = upload(usr, a, "card-jul.csv", csv_bytes(("date", "description", "debit", "credit"),
                                                    [("2026-07-15", "Synthetic payment received", "", "300.00")]))
    cstmt = svc(usr, a, "import_statement", csrc, fx["card"], fx["card_map"], "2026-07-01", "2026-07-31", "300.00", "0.00")
    bl = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [bstmt])[0][0]
    cl = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [cstmt])[0][0]
    ev = svc(usr, a, "pair_transfer", bl, cl)
    assert super_sql("SELECT kind, amount_minor, currency FROM tfai_economic_event WHERE id = %s", [ev])[0] == \
        ("CARD_SETTLEMENT", 30000, "CAD")
    s1 = upload(usr, a, "sav.csv", csv_bytes(("date", "description", "amount", "ref"), [("2026-07-16", "Synthetic in", "50.00", "")]))
    sav = svc(usr, a, "register_account", "BANK", "CAD", "Synthetic Bank", "Savings", "9876")
    st = svc(usr, a, "import_statement", s1, sav, fx["bank_map"], "2026-07-01", "2026-07-31", "0.00", "50.00")
    s2 = upload(usr, a, "chq.csv", csv_bytes(("date", "description", "amount", "ref"), [("2026-07-16", "Synthetic out", "-50.00", "")]))
    st2 = svc(usr, a, "import_statement", s2, fx["bank"], fx["bank_map"], "2026-07-01", "2026-07-31", "50.00", "0.00")
    l_in = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0]
    l_out = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st2])[0][0]
    tr = svc(usr, a, "pair_transfer", l_out, l_in)
    assert super_sql("SELECT kind FROM tfai_economic_event WHERE id = %s", [tr])[0][0] == "TRANSFER"
    assert refused(usr, a, "pair_transfer", l_out, l_out) == "E-INPUT-TRANSFER"


# ---------------------------------------------------------------- FC-03.07/03.09 manual match (T03-09, T03-10)
@pytest.mark.tid("T03-09", "T03-10")
def test_manual_match_records_difference_and_stays_unresolved_until_owner_resolves(fx):
    u, a = fx["u"], fx["A"]
    usr, owner = u["USER-A"], u["OWNER-A"]
    s1, _ = import_bank(fx, [("2026-08-01", "Synthetic left", "100.00", "M1"), ("2026-08-02", "Synthetic right", "-99.50", "M2"),
                             ("2026-08-03", "Synthetic unmatched", "1.00", "M3")],
                        opening="0.00", closing="1.50", start="2026-08-01", end="2026-08-31")
    left, right, lone = [r[0] for r in super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [s1])]
    match = svc(usr, a, "manual_match", ("TXN_LINE", left), ("TXN_LINE", right))
    assert super_sql("SELECT difference_minor, state FROM tfai_manual_match WHERE id = %s", [match])[0] == (50, "UNRESOLVED")
    assert {r[0] for r in super_sql("SELECT match_state FROM tfai_txn_line WHERE id IN (%s, %s)", [left, right])} == {"UNRESOLVED"}
    assert exc_codes(match) == ["MATCH_DIFFERENCE"]
    page = http(usr).get(f"/c/{a}/transactions/?state=UNMATCHED").content.decode()  # T03-10 visible as unresolved
    assert "Synthetic unmatched" in page
    assert refused(usr, a, "resolve_difference", match, "rounding", "bank letter") == "E-AUTH-ROLE"
    assert refused(owner, a, "resolve_difference", match, "", "bank letter") == "E-INPUT-REASON"
    svc(owner, a, "resolve_difference", match, "rounding agreed with bank", "bank letter ref SYN-1")
    assert super_sql("SELECT state FROM tfai_manual_match WHERE id = %s", [match])[0][0] == "RESOLVED_DIFFERENCE"
    assert {r[0] for r in super_sql("SELECT match_state FROM tfai_txn_line WHERE id IN (%s, %s)", [left, right])} == \
        {"RESOLVED_DIFFERENCE"}
    assert super_sql("SELECT status FROM tfai_exception WHERE subject_id = %s", [match])[0][0] == "RESOLVED"
    with app_tx(user=owner, company=a) as conn:  # never MATCHED with a non-zero difference
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE tfai_manual_match SET state = 'MATCHED' WHERE id = %s", [match])
    exact = svc(usr, a, "manual_match", ("TXN_LINE", lone), ("MANUAL_RECORD", svc(
        usr, a, "create_manual_record", upload(usr, a, "slip.txt", b"Synthetic slip 1.00\n"), "2026-08-03", "1.00", "CAD", "slip")))
    assert super_sql("SELECT state FROM tfai_manual_match WHERE id = %s", [exact])[0][0] == "MATCHED"


# ---------------------------------------------------------------- isolation and immutability
def test_banking_rows_are_company_isolated_and_content_immutable(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    stmt, _ = import_bank(fx, [("2026-09-01", "Synthetic iso", "1.00", "")], opening="0", closing="1.00",
                          start="2026-09-01", end="2026-09-30")
    lid = super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [stmt])[0][0]
    with app_tx(user=u["OWNER-B"], company=b) as conn:
        for t in ("tfai_account", "tfai_statement", "tfai_txn_line", "tfai_csv_mapping", "tfai_manual_record",
                  "tfai_economic_event", "tfai_event_member", "tfai_manual_match"):
            assert conn.execute(f"SELECT count(*) FROM {t} WHERE company_id = %s", [a]).fetchone()[0] == 0, t
    assert refused(u["OWNER-B"], b, "manual_match", ("TXN_LINE", lid), ("TXN_LINE", lid)) == "E-NOT-FOUND"
    for sql in ("UPDATE tfai_txn_line SET amount_minor = 1 WHERE id = %s", "DELETE FROM tfai_txn_line WHERE id = %s",
                "UPDATE tfai_statement SET closing_minor = 0 WHERE id = (SELECT statement_id FROM tfai_txn_line WHERE id = %s)"):
        with app_tx(user=u["OWNER-A"], company=a) as conn:
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql, [lid])
    assert http(u["OWNER-B"]).get(f"/c/{a}/statements/{stmt}/").status_code == 404
