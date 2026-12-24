"""Release check TFAI-RR-REL-R1-001 corrections to WP-05 and WP-06 (FSD 1.0 Part B FU-17, FU-18; BNK-002, BNK-009,
BNK-010, BNK-014, LED-005; decision TFAI-DEC-REL-R1-001).

REL-R1-REV-001: a balanced, fully decided month stays INCOMPLETE while an open INCOMPLETE_STATEMENT hold may belong to
it (HELD_IMPORT, or HELD_IMPORT_UNATTRIBUTED when nothing shows its account), names the hold and its source, and becomes
COMPLETE once the hold is resolved; a hold proven to belong to another account or period does not block, and an
unconfirmed period never proves anything. REL-R1-REV-002: an outstanding February ledger row that the March and April
exports omit stays visible with its February origin, is never matched or paired, blocks March, and closes once by the
user's disposition. REL-R1-REV-003: a full-year and a month-only export of the same entry spanning the month boundary
give no CHANGED, while a genuine change in the same coverage is still found. Synthetic data only."""
import hashlib
import uuid

import pytest

from .b19_world import Books
from .test_wp03_dependency import val
from .test_wp05_chain import READING, csv_import, new_account, pdf_reading
from .test_wp05_match import CHQ, confirm_all, ledger_rows, world
from .test_wp06_compare import e, exceptions


@pytest.fixture(scope="module")
def inst(tmp_path_factory, bootstrapped):
    yield world(tmp_path_factory, "rel1")


def rules(bk):
    bk.i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
             rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})


def report(bk, month):
    return bk.i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month=month)


def run(bk, month):
    return bk.i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month=month)


def resolve(bk, exception_id):
    bk.i.dok(bk.owner, "exception_resolve", company_id=bk.cid, exception_id=exception_id,
             reason="The held statement was replaced by the complete one", evidence="Synthetic complete statement")


def reading(start, end):
    """the WP-05 A reading without its closing balance, for the period"""
    return [(k, {"period_start": start, "period_end": end}.get(k, v)) for k, v in READING if k != "closing_balance"]


def held(bk, last4, start, end, label, confirm=True, digits_value=False):
    """a PDF statement read without a closing balance and imported: held; its source and the hold"""
    values = reading(start, end) + ([("account_last4", last4)] if digits_value else [])
    sid, rec = pdf_reading(bk, values, last4=last4, label=label, confirm=confirm)
    res = bk.i.ok(bk.usr, "statement_import", company_id=bk.cid, record_id=rec["record_id"])
    assert (res["held"], res["statement_id"]) == ("INCOMPLETE_STATEMENT", None), res
    return sid, res["exception_id"]


# ---------------------------------------------------------------- REL-R1-REV-001
@pytest.mark.req("BNK-002")
@pytest.mark.req("BNK-010")
def test_a_held_import_keeps_its_month_incomplete_until_resolved(inst):
    bk = Books(inst, "RH")  # the account ends in 4321
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", [("2026-03-12", "RENT MARCH", "-500.00")],
                        "1000.00", "500.00")
    assert mar["balance_state"] == "BALANCED", mar
    bk.snapshot(ledger_rows([("2026-01-01", "1000.00", "Opening balance"), ("2026-03-12", "-500.00", "Rent")]))
    rules(bk)
    confirm_all(bk, run(bk, "2026-03"))
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"], rep["gates"]["held_imports"]) == \
        ("COMPLETE", True, [], [])
    # holds proven to belong elsewhere: another account's digits, read as a value the user confirmed (REL-R1-VER-001:
    # the record-level claim alone proves nothing); this account's digits but a confirmed February period
    other, _ = held(bk, "8801", "2026-03-01", "2026-03-31", "other-account", digits_value=True)
    feb, _ = held(bk, "4321", "2026-02-01", "2026-02-28", "february")
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["reasons"]) == ("COMPLETE", [])
    assert [(h["source_id"], h["attribution"], h["blocks"]) for h in rep["gates"]["held_imports"]] == \
        [(other, "OTHER_ACCOUNT", False), (feb, "OTHER_PERIOD", False)]
    # a held CSV import names no account: it blocks every account's month, shown as unattributed (fail closed)
    csv_src, res = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", [("2026-03-20", "FEE", "-5.00")],
                              "1000.00", None)
    assert res["held"] == "INCOMPLETE_STATEMENT"
    # this account's digits and an unconfirmed February period: the period proves nothing, the hold is this account's
    unconf, hold = held(bk, "4321", "2026-02-01", "2026-02-28", "unconfirmed", confirm=False)
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"]) == \
        ("INCOMPLETE", False, ["HELD_IMPORT", "HELD_IMPORT_UNATTRIBUTED"])
    by_src = {h["source_id"]: h for h in rep["gates"]["held_imports"]}
    assert (by_src[csv_src]["attribution"], by_src[csv_src]["blocks"], by_src[csv_src]["record_id"]) == \
        ("UNATTRIBUTED", True, None)
    assert (by_src[unconf]["attribution"], by_src[unconf]["blocks"], by_src[unconf]["exception_id"],
            by_src[unconf]["account_last4"], by_src[unconf]["period_start"]) == ("THIS_ACCOUNT", True, hold, "4321", None)
    month = inst.sql("SELECT tfai_recon_month_state(%s, %s, '2026-03-01')", [bk.cid, bk.acct])[0][0]
    assert month["state"] == "INCOMPLETE"
    # resolved one by one: COMPLETE only once neither blocks
    resolve(bk, by_src[csv_src]["exception_id"])
    assert report(bk, "2026-03")["reasons"] == ["HELD_IMPORT"]
    resolve(bk, hold)
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"]) == ("COMPLETE", True, [])
    assert [h["attribution"] for h in rep["gates"]["held_imports"]] == ["OTHER_ACCOUNT", "OTHER_PERIOD"]


def held_claim(bk, values, label, confirm=True, kind="BANK_STATEMENT", unconfirmed=(), **claims):
    """a held PDF statement whose reading carries only the record-level claims given (account_last4, currency: the
    host's, without provenance; currency CAD when omitted) and the values given, confirmed unless told not to (none
    with confirm=False, the keys in unconfirmed otherwise)"""
    i = bk.i
    data = f"%PDF-1.4 synthetic {label} {uuid.uuid4().hex}".encode()
    sid = i.register(bk.usr, bk.cid, data, f"{label}-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp = i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
               [sid])[0][0]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=sid, copy_file_id=cp, host="claude",
               model="synthetic-model-1", observed_sha256=hashlib.sha256(data).hexdigest(),
               classification={"kind": kind, "evidence": ["institution header", "statement period"]},
               values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)], **claims)
    if confirm:
        res = i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                         decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                                    for v in rec["values"] if v["present"] and v["key"] not in unconfirmed])
        assert res.get("ok") is True, res
    res = i.ok(bk.usr, "statement_import", company_id=bk.cid, record_id=rec["record_id"])
    assert (res["held"], res["statement_id"]) == ("INCOMPLETE_STATEMENT", None), res
    return sid, res["exception_id"]


def attribution(bk, hold, account, month):
    return bk.i.sql("SELECT tfai_recon_hold_attribution(%s, %s, %s, %s)", [bk.cid, hold, account, month])[0][0]


# ---------------------------------------------------------------- REL-R1-VER-001
@pytest.mark.req("BNK-002")
@pytest.mark.req("BNK-010")
def test_a_hold_is_set_aside_only_on_established_account_evidence(inst):
    bk = Books(inst, "RV")  # the account ends in 4321, CAD
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", [("2026-03-12", "RENT MARCH", "-500.00")],
                        "1000.00", "500.00")
    assert mar["balance_state"] == "BALANCED", mar
    bk.snapshot(ledger_rows([("2026-01-01", "1000.00", "Opening balance"), ("2026-03-12", "-500.00", "Rent")]))
    rules(bk)
    confirm_all(bk, run(bk, "2026-03"))
    assert report(bk, "2026-03")["state"] == "COMPLETE"
    march = reading("2026-03-01", "2026-03-31")

    def gate(src):
        rep = report(bk, "2026-03")
        h = {x["source_id"]: x for x in rep["gates"]["held_imports"]}[src]
        return rep["state"], rep["reasons"], h["attribution"], h["blocks"], h["basis"]["account"]

    # host claims without provenance never set a hold aside: a USD claim with no digits, wrong digits with the
    # currency omitted (CAD by default), a card kind with this account's digits
    cases = [(dict(currency="USD"), "BANK_STATEMENT", ("INCOMPLETE", ["HELD_IMPORT_UNATTRIBUTED"], "UNATTRIBUTED",
                                                        True, "NONE")),
             (dict(account_last4="8801"), "BANK_STATEMENT", ("INCOMPLETE", ["HELD_IMPORT_UNATTRIBUTED"],
                                                             "UNATTRIBUTED", True, "CLAIMED")),
             (dict(account_last4="4321", currency="USD"), "CARD_STATEMENT", ("INCOMPLETE", ["HELD_IMPORT"],
                                                                           "THIS_ACCOUNT", True, "CLAIMED"))]
    for n, (claims, kind, want) in enumerate(cases):
        src, hold = held_claim(bk, march, f"claim-{n}", kind=kind, **claims)
        assert gate(src) == want, claims
        resolve(bk, hold)
    # a currency value the reading shows but the user has not confirmed proves nothing
    src, hold = held_claim(bk, march + [("currency", "USD")], "unconfirmed-currency", confirm=False, currency="USD")
    assert gate(src) == ("INCOMPLETE", ["HELD_IMPORT_UNATTRIBUTED"], "UNATTRIBUTED", True, "NONE")
    resolve(bk, hold)
    # a confirmed currency of another account, nothing pointing here: proven unrelated, it does not block
    usd, _ = held_claim(bk, march + [("currency", "USD")], "confirmed-usd", currency="USD")
    assert gate(usd) == ("COMPLETE", [], "OTHER_ACCOUNT", False, "ESTABLISHED")
    # a contradiction blocks: a confirmed foreign currency, but the host's digits are this account's
    src, hold = held_claim(bk, march + [("currency", "USD")], "contradiction", currency="USD", account_last4="4321")
    assert gate(src) == ("INCOMPLETE", ["HELD_IMPORT"], "THIS_ACCOUNT", True, "ESTABLISHED")
    resolve(bk, hold)
    # confirmed digits of another account and a confirmed currency of this one: still another account
    od, _ = held_claim(bk, march + [("currency", "CAD"), ("account_last4", "8801")], "other-digits",
                       account_last4="8801")
    assert gate(od) == ("COMPLETE", [], "OTHER_ACCOUNT", False, "ESTABLISHED")
    # a USD account: a hold whose currency was omitted (CAD by default) is not proven to be another account's
    usd_acct = new_account(bk, "7734", currency="USD", name="USD account")
    src, hold = held_claim(bk, march, "usd-account-omitted")
    a = attribution(bk, hold, usd_acct, "2026-03-01")
    assert (a["currency"], a["attribution"], a["blocks"], a["basis"]) == \
        ("CAD", "UNATTRIBUTED", True, {"account": "NONE", "period": "ESTABLISHED"})
    resolve(bk, hold)
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["reasons"]) == ("COMPLETE", [])
    assert [(h["source_id"], h["attribution"]) for h in rep["gates"]["held_imports"]] == \
        [(usd, "OTHER_ACCOUNT"), (od, "OTHER_ACCOUNT")]


# ---------------------------------------------------------------- REL-R1-DLT-001
@pytest.mark.req("BNK-002")
@pytest.mark.req("BNK-010")
def test_an_invalid_or_contradicted_identifier_never_sets_a_hold_aside(inst):
    bk = Books(inst, "RD")  # the account ends in 4321, CAD
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", [("2026-03-12", "RENT MARCH", "-500.00")],
                        "1000.00", "500.00")
    assert mar["balance_state"] == "BALANCED", mar
    bk.snapshot(ledger_rows([("2026-01-01", "1000.00", "Opening balance"), ("2026-03-12", "-500.00", "Rent")]))
    rules(bk)
    confirm_all(bk, run(bk, "2026-03"))
    assert report(bk, "2026-03")["state"] == "COMPLETE"
    march = reading("2026-03-01", "2026-03-31")
    assert inst.sql("SELECT count(*) FROM tfai_currency WHERE code IN ('CDN', 'ZZZ')")[0][0] == 0
    this, none = ("HELD_IMPORT", "THIS_ACCOUNT"), ("HELD_IMPORT_UNATTRIBUTED", "UNATTRIBUTED")
    blocking = [
        # a confirmed three-letter text that is no currency of the catalogue: 'CDN' is how many statements print CAD
        ("cdn", march + [("currency", "CDN")], (), {}, none),
        ("zzz", march + [("currency", "zzz")], (), {}, none),
        # a confirmed foreign currency, but the reading shows this account's digits, not confirmed, and the host left
        # its own claim out: plain, or masked as the statement prints them
        ("digits", march + [("currency", "USD"), ("account_last4", "4321")], ("account_last4",),
         dict(currency="USD"), this),
        ("masked", march + [("currency", "USD"), ("account_last4", "****4321")], ("account_last4",),
         dict(currency="USD"), this),
        # confirmed digits of another account, but the host's claim names this one
        ("claim", march + [("account_last4", "8801")], (), dict(account_last4="4321"), this),
        # a confirmed period that ends before it starts is no period: it proves nothing about the month
        ("period", reading("2026-04-01", "2026-02-28"), (), {}, none),
    ]
    got = {}
    for label, values, unconfirmed, claims, _ in blocking:
        src, hold = held_claim(bk, values, label, unconfirmed=unconfirmed, **claims)
        rep = report(bk, "2026-03")
        h = {x["source_id"]: x for x in rep["gates"]["held_imports"]}[src]
        got[label] = (rep["state"], rep["exportable_as_final"], rep["reasons"], h["attribution"], h["blocks"])
        resolve(bk, hold)
    assert got == {label: ("INCOMPLETE", False, [want[0]], want[1], True) for label, _, _, _, want in blocking}
    # separate valid evidence still proves exclusion, with an invalid currency beside it or without
    for label, values in (("usd", march + [("currency", "usd")]),
                          ("cdn-digits", march + [("currency", "CDN"), ("account_last4", "8801")])):
        src, _ = held_claim(bk, values, label)
        rep = report(bk, "2026-03")
        h = {x["source_id"]: x for x in rep["gates"]["held_imports"]}[src]
        assert (rep["state"], rep["exportable_as_final"], rep["reasons"], h["attribution"], h["blocks"]) == \
            ("COMPLETE", True, [], "OTHER_ACCOUNT", False), label


# ---------------------------------------------------------------- REL-R1-KI-001
@pytest.mark.req("LED-006")
def test_a_journal_exports_age_in_the_status_is_the_age_of_its_basis_at_any_hour(inst):
    bk = Books(inst, "RK")
    sid = bk.snapshot(ledger_rows([("2026-01-01", "1000.00", "Opening balance")]))["snapshot_id"]
    try:
        # exported at 22:30 on May 31 in Ontario, already June 1 in UTC; seen at 21:00 and 23:59 on July 1 and at 00:00
        # on July 2 in Ontario
        inst.sql("BEGIN; SET LOCAL session_replication_role = replica; "
                 "UPDATE tfai_ledger_snapshot SET as_of = '2026-06-01T02:30:00Z', period_end = '2026-05-31' "
                 f"WHERE id = '{sid}'; COMMIT")
        for clock, today, age in (("2026-07-02T01:00:00Z", "2026-07-01", 31), ("2026-07-02T03:59:59Z", "2026-07-01", 31),
                                  ("2026-07-02T04:00:00Z", "2026-07-02", 32)):
            inst.sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE "
                     "SET at = EXCLUDED.at", [clock])
            st, basis = inst.sql("SELECT tfai_ledger_snapshot_status_do(%s, '{}'), "
                                 "tfai_ledger_basis_of_snapshot(%s, %s)", [bk.cid, bk.cid, sid])[0]
            cur = next(k for k in st["kinds"] if k["kind"] == "JOURNAL_LINES")["current"]
            old = [w["age_days"] for w in st["warnings"] if w["warning"] == "SNAPSHOT_OLD"]
            assert (st["today"], cur["as_of"], cur["age_days"], basis["age_days"], old) == \
                (today, "2026-05-31", age, age, [32] if age > 31 else []), clock
    finally:
        inst.sql("DELETE FROM tfai_clock_override")


# ---------------------------------------------------------------- REL-R1-REV-002
@pytest.mark.req("BNK-009")
@pytest.mark.req("BNK-010")
def test_an_outstanding_row_the_later_export_omits_is_kept_until_dispositioned(inst):
    bk = Books(inst, "RN")
    stmts = [("2026-02-01", "2026-02-28", [("2026-02-10", "RENT FEB", "-500.00")], "5000.00", "4500.00"),
             ("2026-03-01", "2026-03-31", [("2026-03-10", "MYSTERY DEBIT", "-75.00")], "4500.00", "4425.00"),
             ("2026-04-01", "2026-04-30", [("2026-04-10", "RENT APR", "-500.00")], "4425.00", "3925.00")]
    for start, end, lines, opening, closing in stmts:
        assert csv_import(bk, bk.acct, start, end, lines, opening, closing)[1]["balance_state"] == "BALANCED"
    base = [("2026-01-01", "5000.00", "Opening balance"), ("2026-02-10", "-500.00", "Rent February")]
    s1 = bk.snapshot(ledger_rows(base + [("2026-02-20", "-75.00", "Accrual reversal")]))
    rules(bk)
    feb = run(bk, "2026-02")
    # the February row is open: a timing difference with the March debit of the same amount, still to be decided
    assert [(x["class"], x["state"]) for x in feb["items"] if x["ledger"] == "-75.00"] == [("TIMING_DIFFERENCE", "OPEN")]
    # the corrected export no longer has the February row, nobody dispositioned it
    s2 = bk.snapshot(ledger_rows(base + [("2026-04-10", "-500.00", "Rent April")]))
    mar = run(bk, "2026-03")
    kept = [x for x in mar["items"] if x["class"] == "LEDGER_ONLY"]
    assert len(kept) == 1 and kept[0]["ledger"] == "-75.00", mar["items"]
    ev = inst.sql("SELECT evidence FROM tfai_recon_item WHERE id = %s", [kept[0]["item_id"]])[0][0]
    assert ev["outstanding"]["origin_month"] == "2026-02"
    assert (ev["not_observed"]["last_seen_snapshot_id"], ev["not_observed"]["snapshot_id"]) == \
        (s1["snapshot_id"], s2["snapshot_id"])
    # never matched: the March debit of the same amount stays bank-only, and the two are never paired
    bank = [x for x in mar["items"] if x["class"] == "BANK_ONLY"]
    assert [x["bank"] for x in bank] == ["-75.00"]
    assert inst.code(bk.owner, "match_resolve", company_id=bk.cid, decision="PAIR", reason="Same amount",
                     items=[bank[0]["item_id"], kept[0]["item_id"]]) == "E-STATE-TRANSITION"
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["reasons"], rep["unexplained"]) == ("INCOMPLETE", ["OPEN_ITEMS"], "0.00")
    assert [x["item_id"] for x in rep["outstanding_prior"]] == [kept[0]["item_id"]]
    # the user's disposition closes it; the bank debit is dispositioned on its own; April no longer carries it
    for x, why in ((kept[0], "Reversed in the ledger by the operator"), (bank[0], "Bank debit to be booked")):
        inst.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=x["item_id"], decision="DISPOSITION",
                 reason=why, evidence="Synthetic evidence")
    rep = report(bk, "2026-03")
    assert (rep["state"], rep["reasons"], rep["unexplained"]) == ("COMPLETE", [], "0.00")
    apr = run(bk, "2026-04")
    assert not [x for x in apr["items"] if x["class"] == "LEDGER_ONLY"], apr["items"]
    confirm_all(bk, apr)
    rep = report(bk, "2026-04")  # only the March bank debit the ledger never booked remains, as the balance difference
    assert (rep["state"], rep["reasons"], rep["unexplained"], rep["outstanding_prior"]) == \
        ("INCOMPLETE", ["UNEXPLAINED_DIFFERENCE"], "-75.00", [])


# ---------------------------------------------------------------- REL-R1-REV-003
@pytest.mark.req("LED-005")
def test_an_entry_seen_in_part_by_one_export_is_excluded_not_changed(inst):
    bk = Books(inst, "RX")
    split = [("", "J-S", "2026-02-27", "6200 Office", "40.00", "", "Split part 1"),
             ("", "J-S", "2026-02-27", "1000 Bank", "", "40.00", "Contra"),
             ("", "J-S", "2026-03-02", "6200 Office", "60.00", "", "Split part 2"),
             ("", "J-S", "2026-03-02", "1000 Bank", "", "60.00", "Contra")]
    mar = e("J-1", "2026-03-05", "6200 Office", "50.00", "Supplies")
    year = bk.snapshot(src=bk.snapshot_source(split + mar, start="2026-01-01")[0])
    month = bk.snapshot(src=bk.snapshot_source(split[2:] + mar, start="2026-03-01", end="2026-03-31")[0])
    n_exc = len(exceptions(inst, bk.cid))

    def compare(old, new):
        res = inst.call(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=old["snapshot_id"],
                        new_snapshot_id=new["snapshot_id"])
        if res.get("code") == "E-INPUT" and res.get("rule") == "OLDER_SNAPSHOT":  # same upload second
            res = inst.call(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=new["snapshot_id"],
                            new_snapshot_id=old["snapshot_id"])
        assert res["ok"] is True, res
        return res

    res = compare(year, month)
    assert (res["counts"]["changed"], res["counts"]["removed"], res["counts"]["added"], res["counts"]["unchanged"],
            res["counts"]["excluded"]) == (0, 0, 0, 1, 1), res["counts"]
    assert res["differences"] == [] and res["coverage"]["excluded_entries"] == ["G:J-S"]
    assert len(exceptions(inst, bk.cid)) == n_exc
    # the same coverage: a genuine change is still found
    month2 = bk.snapshot(src=bk.snapshot_source(split[2:] + e("J-1", "2026-03-05", "6200 Office", "55.00", "Supplies"),
                                                start="2026-03-01", end="2026-03-31")[0])
    res = compare(month, month2)
    assert (res["counts"]["changed"], res["counts"]["unchanged"], res["counts"]["excluded"]) == (1, 1, 0), res["counts"]
    assert [d["entry_key"] for d in res["differences"]] == ["G:J-1"]
    assert len(exceptions(inst, bk.cid)) == n_exc + 1


# ---------------------------------------------------------------- reversibility
@pytest.mark.req("OPS-015")
def test_the_correction_migration_is_reversible(inst):
    def state():
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), "
                        "to_regprocedure('public.tfai_recon_hold_attribution(uuid, uuid, uuid, date)') IS NOT NULL, "
                        "to_regprocedure('public.tfai_recon_report_of_wp06f(uuid, uuid, boolean)') IS NOT NULL, "
                        "to_regprocedure('public.tfai_recon_inputs_wp05(uuid, uuid, date)') IS NOT NULL, "
                        "position('not_observed' IN pg_get_functiondef('public.tfai_recon_run_do(uuid, bigint, jsonb)'"
                        "::regprocedure)) > 0, "
                        "position('not_observed' IN pg_get_functiondef('public.tfai_recon_resolve_do(uuid, bigint, jsonb)'"
                        "::regprocedure)) > 0, "
                        "position('''[]''::jsonb) || coalesce(n.dates' IN pg_get_functiondef("
                        "'public.tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure)) > 0")[0]

    defs = ("SELECT md5(string_agg(pg_get_functiondef(p.oid), '' ORDER BY p.oid::regprocedure::text)) "
            "FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ "
            "'^tfai_(recon_|ledger_entry_change|ledger_compare_do)'")
    assert state() == ("51", True, True, True, True, True, True)
    res = inst.manage("migrate", "--database", "operator", "banking", "0019_wp06_basis", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("33", False, False, False, False, False, False)
    before = inst.sql(defs)
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("51", True, True, True, True, True, True)
    res = inst.manage("migrate", "--database", "operator", "banking", "0019_wp06_basis", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert inst.sql(defs) == before
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr


def test_the_verification_migration_is_reversible(inst):
    def state():
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), position('raised_by_kind' IN pg_get_functiondef("
                        "'public.tfai_recon_hold_attribution(uuid, uuid, uuid, date)'::regprocedure)) > 0")[0]

    assert state() == ("51", True)
    res = inst.manage("migrate", "--database", "operator", "banking", "0020_rel_r1_review", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("34", False)
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("51", True)


def test_the_delta_migration_is_reversible(inst):
    fns = ("SELECT md5(string_agg(pg_get_functiondef(f::regprocedure), '' ORDER BY f)) FROM unnest(ARRAY["
           "'public.tfai_recon_hold_attribution(uuid, uuid, uuid, date)', "
           "'public.tfai_ledger_snapshot_status_do(uuid, jsonb)', "
           "'public.tfai_intake_run_start_do(uuid, bigint, jsonb)']) f")

    def state():
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), position('tfai_currency' IN pg_get_functiondef("
                        "'public.tfai_recon_hold_attribution(uuid, uuid, uuid, date)'::regprocedure)) > 0, "
                        "position('tfai_today()' IN pg_get_functiondef("
                        "'public.tfai_ledger_snapshot_status_do(uuid, jsonb)'::regprocedure)) > 0, "
                        "position('tfai_today()' IN pg_get_functiondef("
                        "'public.tfai_intake_run_start_do(uuid, bigint, jsonb)'::regprocedure)) > 0")[0]

    assert state() == ("51", True, True, True)
    at36 = inst.sql(fns)
    for _ in range(2):
        res = inst.manage("migrate", "--database", "operator", "banking", "0021_rel_r1_verify", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        assert state() == ("35", False, False, False)
        res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        assert state() == ("51", True, True, True) and inst.sql(fns) == at36
