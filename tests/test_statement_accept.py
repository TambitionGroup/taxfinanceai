"""OD-109, UL-068, UL-069 (migration 0035; FSD 1.0 Part B FU-3, FU-17): a bank or card statement read twice alike, in
balance and continuing its account is used without the user's confirmation; everything else still waits for it. A statement
that begins on the day the one before ended continues it. Synthetic data only."""
import hashlib
import uuid

import pytest

from .b19_world import Books, Inst
from .conftest import super_sql, synth_email
from .mcp import ok
from .test_h1_sources import register
from .test_wp01_settings import account, users  # noqa: F401
from .test_wp03_dependency import val
from .test_wp04_coverage import world
from .test_wp05_chain import MARCH, READING, csv_import, new_account, open_codes, table
from .test_wp05_match import ledger_rows
from .test_wui_setup import _functions, _head

APRIL = [("period_start", "2026-04-01"), ("period_end", "2026-04-30"), ("opening_balance", "1150.00"),
         ("closing_balance", "1100.00"), ("line.1.date", "2026-04-09"), ("line.1.amount", "-50.00"),
         ("line.1.description", "Synthetic bank fee")]


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("accept")
    inst = Inst("accept", tmp).install().accept_lines()  # a line counts as confirmed; the confirmation has its own tests
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-accept"), "--password-file", str(pw))
    yield {"inst": inst, "bk": Books(inst, "AC")}


def edit(values, **by_key):
    """The values with some replaced (None: left out); keys written with __ for a dot."""
    new = {k.replace("__", "."): v for k, v in by_key.items()}
    out = [(k, new.get(k, v)) for k, v in values if new.get(k, v) is not None]
    return out + [(k, v) for k, v in new.items() if v is not None and k not in dict(values)]


def read(bk, values, last4, kind="BANK_STATEMENT", observed=True, **over):
    """A PDF statement registered and read once by the host; what the second reading needs beside its values."""
    data = f"%PDF-1.4 synthetic {uuid.uuid4().hex}".encode()
    sid = bk.i.register(bk.usr, bk.cid, data, f"st-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    copy = bk.i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
                    [sid])[0][0]
    proof = {"observed_sha256": hashlib.sha256(data).hexdigest()} if observed else {}
    four = {"account_last4": last4} if last4 else {}  # a paper has no account number
    rec = bk.i.ok(bk.owner, "extraction_submit", **{**dict(
        company_id=bk.cid, source_id=sid, copy_file_id=copy, host="claude", model="synthetic-model-1",
        classification={"kind": kind, "evidence": ["institution header", "statement period"]},
        values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)]), **four, **proof, **over})
    again = dict(company_id=bk.cid, record_id=rec["record_id"], copy_file_id=copy, host="claude", model="synthetic-model-1",
                 kind=kind, currency="CAD", observed_sha256=hashlib.sha256(data).hexdigest(), **four)
    return {"sid": sid, "rec": rec, "again": again}


def verify(bk, x, values, **over):
    return bk.i.call(bk.owner, "extraction_verify", **{**x["again"], "values": [{"key": k, "value": v} for k, v in values], **over})


def reasons(res):
    assert res["ok"] is True, res
    assert res["accepted"] is (not res["second_reading"]["reasons"]), res
    return res["second_reading"]["reasons"]


def take(bk, x, **kw):
    return bk.i.call(bk.usr, "statement_import", company_id=bk.cid, record_id=x["rec"]["record_id"], **kw)


def first(bk, ident, **kw):
    """An account whose statement of March 2026 is in: 1000.00 to 1150.00."""
    a = new_account(bk, ident, **kw)
    assert csv_import(bk, a, "2026-03-01", "2026-03-31", MARCH, "1000.00", "1150.00")[1]["ok"] is True
    return a


@pytest.mark.req("INT-015")
@pytest.mark.req("BNK-002")
def test_two_equal_readings_in_balance_are_used_without_the_users_confirmation(aw):
    bk, i = aw["bk"], aw["inst"]
    acct = first(bk, "7101")
    x = read(bk, APRIL, "7101")
    assert take(bk, x)["code"] == "E-VALUE-UNCONFIRMED"  # one reading is not enough
    # what to read again, without the values of the first reading
    ask = i.ok(bk.owner, "extraction_verify", company_id=bk.cid, record_id=x["rec"]["record_id"])
    assert (ask["needs"], ask["head_keys"], ask["line_fields"], ask["first_line"]) == (
        "SECOND_READING", ["period_start", "period_end", "opening_balance", "closing_balance"],
        ["amount", "date", "description"], "1")
    assert "1150" not in str(ask)
    # the same values, written a little differently
    res = verify(bk, x, edit(APRIL, opening_balance="1150.0", line__1__description="SYNTHETIC  bank-fee"))
    assert reasons(res) == [] and res["second_reading"]["basis"] == "PREVIOUS_STATEMENT"
    rec = i.ok(bk.owner, "extraction_get", company_id=bk.cid, record_id=x["rec"]["record_id"])["records"][0]
    assert {(v["state"], v["usable"]) for v in rec["values"]} == {("VALIDATED", True)}  # CONFIRMED stays the user's own act
    assert rec["second_reading"]["holds"] is True
    waits = i.ok(bk.owner, "extraction_get", company_id=bk.cid, review="NEEDS_CONFIRMATION")["records"]
    assert x["rec"]["record_id"] not in [r["record_id"] for r in waits]
    out = take(bk, x)
    assert out["ok"] is True, out
    assert (table(i, out["statement_id"])["closing"], open_codes(i, out["statement_id"])) == (110000, [])
    assert i.sql("SELECT account_id::text FROM tfai_statement WHERE id = %s", [out["statement_id"]]) == [(acct,)]
    # both the reading and the acceptance are in the audit trail
    acts = [r[0] for r in i.sql("SELECT action FROM tfai_audit_event WHERE subject_ref = %s ORDER BY id",
                                [f"extraction_record:{x['rec']['record_id']}"])]
    assert "EXTRACTION_VERIFY" in acts and "READING_ACCEPTED" in acts


@pytest.mark.req("INT-015")
def test_readings_that_differ_wait_for_the_user_and_a_third_try_does_not_settle_them(aw):
    bk, i = aw["bk"], aw["inst"]
    first(bk, "7202")
    for n, (second, over, keys) in enumerate((
            (edit(APRIL, line__1__amount="-60.00", closing_balance="1090.00"), {}, {"line.1.amount", "closing_balance"}),
            (edit(APRIL, line__1__date="2026-04-10"), {}, {"line.1.date"}),
            (edit(APRIL, line__1__description="Synthetic rent"), {}, {"line.1.description"}),
            (APRIL + [("line.2.date", "2026-04-11"), ("line.2.amount", "0.00")], {}, {"line.2.date", "line.2.amount"}),
            ([v for v in APRIL if not v[0].startswith("line.")], {}, {"line.1.date", "line.1.amount", "line.1.description"}),
            (APRIL, {"account_last4": "7299"}, {"account_last4"}),
            (APRIL, {"currency": "USD"}, {"currency"}),
            (APRIL, {"kind": "CARD_STATEMENT"}, {"kind"}))):
        x = read(bk, APRIL, "7202")
        res = verify(bk, x, second, **over)
        assert reasons(res) == ["READINGS_DIFFER"], n
        assert {d["key"] for d in res["second_reading"]["differences"]} == keys, n
        assert "60.00" not in str(res["second_reading"])  # keys only, never a value
        assert verify(bk, x, APRIL)["code"] == "E-STATE-TRANSITION"
        assert reasons(i.ok(bk.owner, "extraction_verify", company_id=bk.cid, record_id=x["rec"]["record_id"])) == ["READINGS_DIFFER"]
        r = take(bk, x)
        assert (r["code"], r["reason"]) == ("E-VALUE-UNCONFIRMED", "READINGS_DIFFER")
    # the user's own confirmation still settles it
    done = i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=x["rec"]["record_id"], decisions=[
        {"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"} for v in x["rec"]["values"]])
    assert done["ok"] is True and take(bk, x)["ok"] is True


@pytest.mark.req("BNK-002")
@pytest.mark.req("BNK-003")
def test_a_statement_that_does_not_hold_is_named_and_not_used(aw):
    bk, i = aw["bk"], aw["inst"]
    first(bk, "7303")
    first(bk, "7304", kind="CARD", name="Card 7304")
    new_account(bk, "7305", currency="USD", name="USD 7305")
    new_account(bk, "7306", institution="Synthetic Bank One")
    new_account(bk, "7306", institution="Synthetic Bank Two", name="Second 7306")
    new_account(bk, "7307")

    def why(values, last4="7303", **kw):
        x = read(bk, values, last4, **kw)
        got = reasons(verify(bk, x, values, **{k: v for k, v in kw.items() if k == "kind"}))
        r = take(bk, x)
        assert r["ok"] is False and got, (got, r)
        return got

    assert "CHECK_FAILED" in why(edit(APRIL, closing_balance="1100.01"))  # opening and lines do not give the closing
    assert "CHECK_FAILED" in why(edit(APRIL, line__1__date="2026-05-02"))  # a line outside the period
    assert why(APRIL + [("line.2.date", "2026-04-12"), ("line.2.description", "Amount not read")]) == ["LINE_INCOMPLETE"]
    assert why(edit(APRIL, opening_balance="1149.00", closing_balance="1099.00")) == ["OPENING_BALANCE_DIFFERS"]
    assert why(edit(APRIL, period_start="2026-05-01", period_end="2026-05-31", line__1__date="2026-05-09")) == [
        "PREVIOUS_STATEMENT_MISSING"]  # April is not in yet
    assert why(edit(APRIL, period_start="2026-03-20", opening_balance="1150.00")) == ["PERIOD_OVERLAPS"]
    assert why(APRIL, "7399") == ["ACCOUNT_UNKNOWN"]
    assert why(APRIL, "7306") == ["ACCOUNT_AMBIGUOUS"]
    assert why(APRIL, "7305") == ["ACCOUNT_CURRENCY_DIFFERS"]
    assert why(APRIL, "7304") == ["ACCOUNT_KIND_DIFFERS"]
    assert why(APRIL, "7307") == ["PREVIOUS_STATEMENT_MISSING"]  # a first statement without an opening balance in the settings


@pytest.mark.req("INT-015")
def test_only_a_proven_reading_of_a_bank_or_card_statement_by_a_host_is_read_twice(aw):
    bk, i = aw["bk"], aw["inst"]
    first(bk, "7404")
    x = read(bk, APRIL, "7404")
    n = "SELECT count(*) FROM tfai_second_reading WHERE record_id = %s"
    for over, code in (({"observed_sha256": "0" * 64}, "E-EXTRACT-COPY"), ({"observed_sha256": None}, "E-EXTRACT-COPY"),
                       ({"copy_file_id": "synthOther"}, "E-EXTRACT-COPY"), ({"host": None}, "E-INPUT-METHOD"),
                       ({"kind": None}, "E-INPUT-VALUES"), ({"account_last4": None}, "E-INPUT-VALUES")):
        args = {k: v for k, v in {**x["again"], **over}.items() if v is not None}
        assert i.code(bk.owner, "extraction_verify", **args, values=[{"key": k, "value": v} for k, v in APRIL]) == code, over
    for bad in ([], edit(APRIL, closing_balance=None), edit(APRIL, closing_balance="1,100.00"), edit(APRIL, period_end="April 30"),
                APRIL + APRIL[:1]):
        assert verify(bk, x, bad)["code"] == "E-INPUT-VALUES", bad
    assert i.sql(n, [x["rec"]["record_id"]]) == [(0,)]  # a mistake of the call is not a second reading
    # the method, the acceptance and the account are never the caller's to name
    for k, v in (("accepted", True), ("method", "PARSER"), ("binding", "BOUND"), ("basis", "PREVIOUS_STATEMENT")):
        res = verify(bk, x, edit(APRIL, line__1__amount="-49.00"), **{k: v})
        assert res["ok"] is False or res["accepted"] is False, k
    # an invoice, an OCR reading and an unproven copy keep the user's confirmation
    y = read(bk, APRIL, "7404", kind="INVOICE")
    assert verify(bk, y, APRIL)["code"] == "E-INPUT-KIND"
    y = read(bk, APRIL, "7404", observed=False)
    assert reasons(verify(bk, y, APRIL)) == ["COPY_NOT_PROVEN"]
    y = read(bk, APRIL, "7404", reader="OCR")
    assert verify(bk, y, APRIL)["code"] == "E-INPUT-KIND"
    # another company's owner reads and verifies nothing
    other = Books(i, "AD", owner=None)
    assert i.code(other.owner, "extraction_verify", company_id=other.cid, record_id=x["rec"]["record_id"]) == "E-NOT-FOUND"


@pytest.mark.req("BNK-003")
def test_a_later_statement_is_accepted_when_the_one_before_it_comes_in(aw):
    bk, i = aw["bk"], aw["inst"]
    first(bk, "7505")
    may = edit(APRIL, period_start="2026-05-01", period_end="2026-05-31", opening_balance="1100.00", closing_balance="1050.00",
               line__1__date="2026-05-09")
    m, a = read(bk, may, "7505"), read(bk, APRIL, "7505")
    assert reasons(verify(bk, m, may)) == ["PREVIOUS_STATEMENT_MISSING"]
    r = take(bk, m)
    assert (r["code"], r["reason"]) == ("E-VALUE-UNCONFIRMED", "PREVIOUS_STATEMENT_MISSING")
    assert reasons(verify(bk, a, APRIL)) == [] and take(bk, a)["ok"] is True
    out = take(bk, m)  # nothing more to read or to press
    assert out["ok"] is True and open_codes(i, out["statement_id"]) == []


@pytest.mark.req("INT-015")
def test_an_accepted_reading_stops_being_used_when_the_user_rejects_it_or_a_newer_one_replaces_it(aw):
    bk, i = aw["bk"], aw["inst"]
    acct = first(bk, "7606")
    other = first(bk, "7607")
    x = read(bk, APRIL, "7606")
    assert reasons(verify(bk, x, APRIL)) == []
    # accepted for its own account only
    r = take(bk, x, account_id=other)
    assert (r["code"], r["field"], r["reason"]) == ("E-VALUE-UNCONFIRMED", "account_id", "ACCEPTED_FOR_ANOTHER_ACCOUNT")
    v = x["rec"]["values"][3]
    assert i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=x["rec"]["record_id"], decisions=[
        {"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "REJECT", "reason": "Not on the page"}])["ok"]
    assert take(bk, x, account_id=acct)["code"] == "E-VALUE-UNCONFIRMED"
    y = read(bk, APRIL, "7606")
    assert reasons(verify(bk, y, APRIL)) == []
    new = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=y["sid"], copy_file_id=y["again"]["copy_file_id"],
               host="claude", model="synthetic-model-1", observed_sha256=y["again"]["observed_sha256"], account_last4="7606",
               supersedes_record_id=y["rec"]["record_id"],
               classification={"kind": "BANK_STATEMENT", "evidence": ["institution header", "statement period"]},
               values=[val(k, t, 10 + n) for n, (k, t) in enumerate(edit(APRIL, line__1__description="Corrected"))])
    assert i.code(bk.owner, "extraction_verify", company_id=bk.cid, record_id=y["rec"]["record_id"]) == "E-EXTRACT-SUPERSEDED"
    assert i.code(bk.usr, "statement_import", company_id=bk.cid, record_id=new["record_id"]) == "E-VALUE-UNCONFIRMED"
    # the record of the second reading is not changed or deleted
    for q in ("UPDATE tfai_second_reading SET compared = 9 WHERE record_id = %s", "DELETE FROM tfai_second_reading WHERE record_id = %s",
              "UPDATE tfai_second_reading SET reasons = '{X}' WHERE record_id = %s"):
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(q, [x["rec"]["record_id"]])


@pytest.mark.req("BNK-003")
@pytest.mark.req("BNK-004")
def test_a_statement_that_begins_on_the_last_day_of_the_one_before_continues_it(aw):
    bk, i = aw["bk"], aw["inst"]
    a = new_account(bk, "7707")

    def month(start, end, opening, closing, day):
        amount = f"{float(closing) - float(opening):.2f}"
        out = csv_import(bk, a, start, end, [(day, "Synthetic fee", amount)], opening, closing)[1]
        assert out["ok"] is True, out
        return out["statement_id"]

    # January, then March (February missing), then February: each shares its first day with the one before
    one = month("2026-01-01", "2026-01-30", "1000.00", "990.00", "2026-01-09")
    three = month("2026-02-27", "2026-03-31", "980.00", "970.00", "2026-03-09")
    assert "CONTINUITY_GAP" in open_codes(i, three)
    two = month("2026-01-30", "2026-02-27", "990.00", "980.00", "2026-02-09")
    assert [open_codes(i, s) for s in (one, two)] == [[], []]
    assert not {"CONTINUITY_GAP", "STATEMENT_OVERLAP", "COVERAGE_OVERLAP"} & set(open_codes(i, three))
    cov = i.ok(bk.owner, "statement_coverage", company_id=bk.cid, account_id=a)
    assert cov["overlaps"] == [], cov
    # a reading that shares its first day, and its last one with a statement already in, is accepted the same way
    five = month("2026-04-30", "2026-05-29", "920.00", "900.00", "2026-04-30")
    assert "CONTINUITY_GAP" in open_codes(i, five)
    apr = edit(APRIL, period_start="2026-03-31", opening_balance="970.00", closing_balance="920.00")
    x = read(bk, apr, "7707")
    assert reasons(verify(bk, x, apr)) == []
    four = take(bk, x)["statement_id"]
    assert open_codes(i, four) == []
    assert not {"CONTINUITY_GAP", "STATEMENT_OVERLAP", "COVERAGE_OVERLAP"} & set(open_codes(i, five))
    # the balance at the end of April, a day two statements share, is the later one's: with its lines of that day
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules={"ledger_accounts": {a: "1010"}}, reason="Synthetic rules")
    bk.snapshot(ledger_rows([("2026-01-01", "1000.00", "Opening")]))
    assert i.sql("SELECT tfai_recon_inputs_wp05(%s, %s, '2026-04-01') ->> 'statement_closing_minor'", [bk.cid, a]) == [("90000",)]
    # a shared day whose balances do not chain is reported as before: an overlap and a gap
    bad = csv_import(bk, a, "2026-05-29", "2026-06-30", [("2026-06-09", "Synthetic fee", "-10.00")], "899.00", "889.00")[1]["statement_id"]
    assert {"CONTINUITY_GAP", "STATEMENT_OVERLAP"} <= set(open_codes(i, bad))


@pytest.mark.req("BNK-002")
def test_an_earlier_statement_is_accepted_when_the_next_one_continues_it(aw):
    bk, i = aw["bk"], aw["inst"]
    a = new_account(bk, "7808")
    x = read(bk, READING, "7808")
    assert reasons(verify(bk, x, READING)) == ["PREVIOUS_STATEMENT_MISSING"]
    # the statement after it is in and chains: the reading joins it
    assert csv_import(bk, a, "2026-04-01", "2026-04-30", [("2026-04-09", "Synthetic fee", "-50.00")], "1150.00", "1100.00")[1]["ok"]
    res = i.ok(bk.owner, "extraction_verify", company_id=bk.cid, record_id=x["rec"]["record_id"])
    assert reasons(res) == [] and res["second_reading"]["basis"] == "NEXT_STATEMENT"
    y = edit(READING, closing_balance="1140.00", line__2__amount="-60.00")
    b = new_account(bk, "7809")
    assert csv_import(bk, b, "2026-04-01", "2026-04-30", [("2026-04-09", "Synthetic fee", "-50.00")], "1150.00", "1100.00")[1]["ok"]
    assert reasons(verify(bk, read(bk, y, "7809"), y)) == ["CLOSING_BALANCE_DIFFERS"]


@pytest.mark.req("BNK-002")
def test_a_first_statement_is_accepted_against_the_opening_balance_of_the_settings(users):
    own, bank = users["u"]["OWNER-A"], str(uuid.uuid4())
    cid = world(users, [account(bank, "7801")])["cid"]  # opening balance 10,000.00 on 2026-01-01
    for opening, closing, want in (("9999.00", "9899.00", ["OPENING_BALANCE_DIFFERS"]), ("10000.00", "9900.00", [])):
        values = [("period_start", "2026-01-01"), ("period_end", "2026-01-31"), ("opening_balance", opening),
                  ("closing_balance", closing), ("line.1.date", "2026-01-09"), ("line.1.amount", "-100.00")]
        data = f"%PDF-1.4 synthetic {uuid.uuid4().hex}".encode()
        sid = register(own, cid, data, "first.pdf", "application/pdf")["source_id"]
        copy = super_sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
                         [sid])[0][0]
        same = dict(company_id=cid, copy_file_id=copy, host="claude", model="synthetic-model-1", account_last4="7801",
                    observed_sha256=hashlib.sha256(data).hexdigest())
        rec = ok(own, "extraction_submit", source_id=sid, values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)],
                 classification={"kind": "BANK_STATEMENT", "evidence": ["institution header", "statement period"]}, **same)
        res = ok(own, "extraction_verify", record_id=rec["record_id"], kind="BANK_STATEMENT",
                 values=[{"key": k, "value": v} for k, v in values], **same)
        assert reasons({**res, "ok": True}) == want
    assert res["second_reading"]["basis"] == "SETTINGS_OPENING_BALANCE"
    assert ok(own, "statement_import", company_id=cid, record_id=rec["record_id"])["statement_id"]


# the papers with figures that are no bank or card statement; the words beside a figure may be written in another way
PAPERS = {
    "ASSESSMENT_NOTICE": [("tax_year_end", "2025-12-31"), ("notice_date", "2026-05-20"), ("line.300", "50000.00"), ("line.700", "1250.00"), ("line.700.label", "Part I tax")],
    "TAX_RETURN": [("period_end", "2025-12-31"), ("line.300", "50000.00"), ("line.700", "1250.00"), ("line.331", "-2000.00")],
    "CPA_FINAL_STATEMENTS": [("period_end", "2025-12-31"), ("line.1.account_code", "1000"), ("line.1.account_name", "Cash at bank"), ("line.1.amount", "10000.00"),
                             ("line.2.account_code", "3000"), ("line.2.account_name", "Retained earnings"), ("line.2.amount", "-10000.00")],
    "INVESTMENT_STATEMENT": [("period_start", "2026-04-01"), ("period_end", "2026-04-30"), ("opening_balance", "8000.00"), ("closing_balance", "8040.00"),
                             ("line.1.date", "2026-04-15"), ("line.1.amount", "40.00"), ("line.1.description", "Interest")],
}
WORDS = {"line.700.label": "Tax of Part I", "line.1.account_name": "Cash in the bank", "line.1.description": "Interest received"}


def choose(bk, x, who=None, **take):
    """The choice of a person beside the picture; keys written with __ for a dot."""
    return bk.i.web_call(who or bk.owner, "reading_choose", company_id=bk.cid, record_id=x["rec"]["record_id"],
                         choices=[{"key": k.replace("__", "."), "take": v} for k, v in take.items()])


def decide(bk, x, **choice):
    return bk.i.web_call(bk.owner, "reading_choose", company_id=bk.cid, record_id=x["rec"]["record_id"], choices=[choice])


def got(bk, record_id):
    return bk.i.ok(bk.owner, "extraction_get", company_id=bk.cid, record_id=record_id)["records"][0]


# before the tests of two readings: such a record stops the reverse, as it should
@pytest.mark.req("SRC-007")
def test_the_reverse_gives_every_function_and_tool_back(aw):
    bk, i = aw["bk"], aw["inst"]
    tools = "SELECT name, t::text FROM tfai_tool t ORDER BY name"
    here = _functions(i), i.sql(tools)
    first(bk, "7909")
    x = read(bk, APRIL, "7909")
    assert reasons(verify(bk, x, APRIL)) == []
    i.manage("migrate", "--database", "operator", "banking", "0034_inbox_private")
    old = i.sql(tools)
    assert _head(i) == 48 and i.sql("SELECT to_regclass('tfai_second_reading')") == [(None,)]
    assert i.sql("SELECT tfai_parser_current('CSV')") == [("CSV@4",)]
    assert not [r for r in _functions(i) if "second_reading" in str(r)] and "extraction_verify" not in str(old)
    assert take(bk, x)["code"] == "E-VALUE-UNCONFIRMED"  # the acceptance went with the table: the user confirms
    i.manage("migrate", "--database", "operator", "--noinput")
    assert _head(i) == 82 and (_functions(i), i.sql(tools)) == here


# R-242 (7.23)
def test_every_paper_with_figures_can_be_read_a_second_time(aw):
    bk, i = aw["bk"], aw["inst"]
    for kind, values in PAPERS.items():
        last4 = "8801" if kind == "INVESTMENT_STATEMENT" else None
        x = read(bk, values, last4, kind=kind)
        # by the document alone, without knowing its record; every key is named and no value of the first reading is shown
        ask = i.ok(bk.owner, "extraction_verify", company_id=bk.cid, source_id=x["sid"])
        assert (ask["needs"], ask["record_id"], sorted(ask["head_keys"])) == ("SECOND_READING", x["rec"]["record_id"], sorted(k for k, _ in values)), (kind, ask)
        assert not [v for k, v in values if len(v) > 4 and v in str(ask)], (kind, ask)
        waits = i.ok(bk.owner, "extraction_get", company_id=bk.cid, review="NEEDS_CONFIRMATION")["records"]
        assert x["rec"]["record_id"] in [r["record_id"] for r in waits], kind
        two = [(k, WORDS.get(k, v)) for k, v in values]
        res = verify(bk, x, two)
        assert reasons(res) == [] and (res["second_reading"]["basis"], res["second_reading"]["compared"] > 0) == ("TWO_READINGS", True), (kind, res)
        rec = got(bk, x["rec"]["record_id"])
        assert (rec["review"], rec["second_reading"]["holds"], {v["usable"] for v in rec["values"]}) == ("COMPLETE", True, {True}), (kind, rec)
        assert i.sql("SELECT count(*) FROM tfai_second_reading WHERE record_id = %s", [x["rec"]["record_id"]]) == [(1,)]
        acts = [r[0] for r in i.sql("SELECT action FROM tfai_audit_event WHERE subject_ref = %s ORDER BY id", [f"extraction_record:{x['rec']['record_id']}"])]
        assert "EXTRACTION_VERIFY" in acts and "READING_ACCEPTED" in acts, kind
        # both readings are there already: nothing is left to choose, and the paper is not read a third time
        assert choose(bk, x, line__300="FIRST")["code"] == "E-STATE-TRANSITION", kind
        assert verify(bk, x, two)["code"] == "E-STATE-TRANSITION", kind


# R-242 (7.24): one figure differs, so a person decides beside the picture
def test_a_figure_that_differs_waits_for_a_person_whose_choice_counts(aw):
    bk, i = aw["bk"], aw["inst"]
    one = PAPERS["ASSESSMENT_NOTICE"]
    two = edit(one, line__700="1205.00")
    for take, want in (("SECOND", "1205.00"), ("FIRST", "1250.00")):
        x = read(bk, one, None, kind="ASSESSMENT_NOTICE")
        res = verify(bk, x, two)
        assert reasons(res) == ["READINGS_DIFFER"]
        assert res["second_reading"]["differences"] == [{"key": "line.700", "difference": "DIFFERENT", "second": "1205.00"}]  # both values stand beside the picture
        rec = got(bk, x["rec"]["record_id"])
        assert rec["review"] == "NEEDS_CONFIRMATION" and {v["usable"] for v in rec["values"]} == {False}
        # an AI never chooses, a choice names each difference once, and what did not differ is no choice
        ask = dict(company_id=bk.cid, record_id=x["rec"]["record_id"], choices=[{"key": "line.700", "take": take}])
        assert i.call(bk.owner, "reading_choose", **ask)["ok"] is False
        for bad in ({}, {"line__700": "THIRD"}, {"line__300": "FIRST"}, {"line__700": take, "line__999": "FIRST"}):
            r = choose(bk, x, **bad)
            assert (r["code"], r["field"]) == ("E-INPUT-DECISIONS", "choices"), bad
        new = choose(bk, x, line__700=take)
        assert new["ok"] is True and (new["supersedes_record_id"], new["review"], new["second_reading"]["holds"]) == (x["rec"]["record_id"], "COMPLETE", True), new
        v = {q["key"]: (q["value"], q["state"], q["usable"]) for q in new["values"]}
        assert v["line.700"] == (want, "CONFIRMED", True) and v["line.300"] == ("50000.00", "VALIDATED", True)
        # both readings stay in the history, and the first record can be used no more
        assert got(bk, x["rec"]["record_id"])["state"] == "SUPERSEDED"
        assert i.sql("SELECT differences -> 0 ->> 'second' FROM tfai_second_reading WHERE record_id = %s", [x["rec"]["record_id"]]) == [("1205.00",)]
        assert i.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'READING_CHOSEN' AND subject_ref = %s", [f"extraction_record:{new['record_id']}"]) == [(1,)]
        assert choose(bk, x, line__700=take)["code"] == "E-EXTRACT-SUPERSEDED"


# finding 8 of the review of block 2 (the full pass): a value on a later page is chosen only with the page on which the person compared it
def test_a_choice_on_a_later_page_names_the_page(aw):
    bk, i = aw["bk"], aw["inst"]
    one = PAPERS["TAX_RETURN"]
    far = [{**val(k, v, 10 + n), **({"locator": {"page": 3, "line": 10}} if k == "line.700" else {})} for n, (k, v) in enumerate(one)]
    x = read(bk, one, None, kind="TAX_RETURN", values=far)
    assert reasons(verify(bk, x, edit(one, line__700="1205.00") + [("line.760", "10.00")])) == ["READINGS_DIFFER"]
    for seen in ({}, {"page_seen": 1}, {"page_seen": "3"}):
        r = decide(bk, x, key="line.700", take="SECOND", **seen)
        assert (r["code"], r["field"], r["key"], r["param"]) == ("E-PAGE-NOT-SEEN", "choices", "line.700", 3), seen
    for page in (0, "4", 1.5):
        assert decide(bk, x, key="line.760", take="SECOND", page=page)["code"] == "E-INPUT-DECISIONS", page
    half = decide(bk, x, key="line.700", take="SECOND", page_seen=3)
    assert half["ok"] is True, half
    done = decide(bk, {"rec": half}, key="line.760", take="SECOND", page=4)
    assert {v["key"]: (v["value"], v["locator"]["page"]) for v in done["values"] if v["key"] in ("line.700", "line.760")} == {"line.700": ("1205.00", 3), "line.760": ("10.00", 4)}
    assert done["review"] == "COMPLETE" and i.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'READING_CHOSEN' AND subject_ref = %s", [f"extraction_record:{done['record_id']}"]) == [(1,)]


# R-242 (7.24): what a difference is
def test_the_same_figure_in_another_form_agrees_and_a_sign_or_a_missing_line_does_not(aw):
    bk, i = aw["bk"], aw["inst"]
    one = PAPERS["TAX_RETURN"]

    def differ(values, **over):
        res = verify(bk, read(bk, one, None, kind="TAX_RETURN"), values, **over)
        return {(d["key"], d["difference"], d.get("second")) for d in res["second_reading"]["differences"]} if res["ok"] else (res["code"], res.get("field"))

    assert differ(edit(one, line__300="$50,000.00", line__331="(2,000.00)")) == set()
    assert differ(edit(one, line__331="2000.00")) == {("line.331", "DIFFERENT", "2000.00")}
    assert differ(edit(one, line__700="125000")) == {("line.700", "DIFFERENT", "125000")}
    assert differ(one + [("line.760", "10.00")]) == {("line.760", "ONLY_IN_SECOND", "10.00")}
    assert differ(edit(one, period_end="2025-12-30")) == {("period_end", "DIFFERENT", "2025-12-30")}
    assert differ(one, kind="ASSESSMENT_NOTICE") == {("kind", "DIFFERENT", "ASSESSMENT_NOTICE")}
    # a line that the second reader does not name is asked for; one that is not on the page is said so
    assert differ([v for v in one if v[0] != "line.331"])[0] == "E-INPUT-VALUES"
    x = read(bk, one, None, kind="TAX_RETURN")
    res = i.call(bk.owner, "extraction_verify", **x["again"], values=[{"key": k, "value": v} for k, v in one if k != "line.331"] + [{"key": "line.331", "absent": True}])
    assert reasons(res) == ["READINGS_DIFFER"] and res["second_reading"]["differences"] == [{"key": "line.331", "difference": "ONLY_IN_FIRST"}]
    # several differences may be settled one after the other; the paper waits until the last one
    x = read(bk, one, None, kind="TAX_RETURN")
    assert reasons(verify(bk, x, edit(one, line__300="51000.00", line__700="1255.00"))) == ["READINGS_DIFFER"]
    half = choose(bk, x, line__300="SECOND")
    assert half["ok"] is True and half["second_reading"]["reasons"] == ["READINGS_DIFFER"] and [d["key"] for d in half["second_reading"]["differences"]] == ["line.700"]
    done = choose(bk, {"rec": half}, line__700="FIRST")
    assert {q["key"]: (q["value"], q["usable"]) for q in done["values"]} == {"period_end": ("2025-12-31", True), "line.300": ("51000.00", True), "line.700": ("1250.00", True), "line.331": ("-2000.00", True)}
    # another company's owner chooses nothing here
    other = Books(i, "AE", owner=None)
    y = read(bk, one, None, kind="TAX_RETURN")
    assert reasons(verify(bk, y, edit(one, line__700="1.00"))) == ["READINGS_DIFFER"]
    assert i.web_call(other.owner, "reading_choose", company_id=other.cid, record_id=y["rec"]["record_id"], choices=[{"key": "line.700", "take": "FIRST"}])["code"] == "E-NOT-FOUND"
