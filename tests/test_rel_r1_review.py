"""Release check TFAI-RR-REL-R1-001 corrections to WP-05 and WP-06 (FSD 1.0 Part B FU-17, FU-18; BNK-002, BNK-009,
BNK-010, BNK-014, LED-005; decision TFAI-DEC-REL-R1-001).

REL-R1-REV-001: a balanced, fully decided month stays INCOMPLETE while an open INCOMPLETE_STATEMENT hold may belong to
it (HELD_IMPORT, or HELD_IMPORT_UNATTRIBUTED when nothing shows its account), names the hold and its source, and becomes
COMPLETE once the hold is resolved; a hold proven to belong to another account or period does not block, and an
unconfirmed period never proves anything. REL-R1-REV-002: an outstanding February ledger row that the March and April
exports omit stays visible with its February origin, is never matched or paired, blocks March, and closes once by the
user's disposition. REL-R1-REV-003: a full-year and a month-only export of the same entry spanning the month boundary
give no CHANGED, while a genuine change in the same coverage is still found. Synthetic data only."""
import pytest

from .b19_world import Books
from .test_wp05_chain import READING, csv_import, pdf_reading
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


def held(bk, last4, start, end, label, confirm=True):
    """a PDF statement read without a closing balance and imported: held; its source and the hold"""
    sid, rec = pdf_reading(bk, reading(start, end), last4=last4, label=label, confirm=confirm)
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
    # holds proven to belong elsewhere: another account's digits; this account's digits but a confirmed February period
    other, _ = held(bk, "8801", "2026-03-01", "2026-03-31", "other-account")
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
    assert state() == ("34", True, True, True, True, True, True)
    res = inst.manage("migrate", "--database", "operator", "banking", "0019_wp06_basis", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("33", False, False, False, False, False, False)
    before = inst.sql(defs)
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("34", True, True, True, True, True, True)
    res = inst.manage("migrate", "--database", "operator", "banking", "0019_wp06_basis", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert inst.sql(defs) == before
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
