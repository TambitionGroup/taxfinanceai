"""WP-05 increment C, K3: the reconciliation run (FSD 1.0 Part B FU-17, Annex B §20; BNK-006, BNK-008, BNK-009;
TFAI-DEC-R1B-001).

One account and one month against the rows of its ledger account in the newest journal export: exact, reference,
one-to-many, transfer and tolerance matches, a near match with a shared reference as MATCH_DIFFERENCE, timing
differences, bank-only and ledger-only items. A ledger row is matched once; the user confirms, rejects (with a reason)
or gives a disposition (with a reason); the same inputs give the same run, and a rerun keeps confirmed items.
Synthetic data only."""
import uuid

import pytest

from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp05_chain import csv_import, new_account

CHQ, SAV, OTHER = "1010 Chequing", "1020 Savings", "6200 Office"

MARCH = [  # chequing, March 2026 (date, description, signed amount)
    ("2026-03-02", "OFFICE DEPOT 0042", "-84.10"),
    ("2026-03-05", "DEPOSIT INV-2001", "2500.00"),
    ("2026-03-10", "DEPOSIT ACME INV-3001 INV-3002 INV-3003", "3000.00"),
    ("2026-03-12", "TO SAVINGS", "-1500.00"),
    ("2026-03-15", "SUPPLIER SERVICE", "-402.50"),
    ("2026-03-18", "CONTRACTOR", "-1300.00"),
    ("2026-03-22", "SUPPLIES NORTH", "-60.00"),
    ("2026-03-22", "SUPPLIES SOUTH", "-60.00"),
    ("2026-03-25", "MONTHLY FEE", "-20.00"),
]
LEDGER = [  # rows on the chequing ledger account (date, signed amount, memo); each entry balanced on OTHER
    ("2026-01-01", "10000.00", "Opening balance"),
    ("2026-03-03", "-84.10", "Office supplies"),
    ("2026-03-12", "2500.00", "Receipt INV-2001"),
    ("2026-03-10", "1000.00", "Receipt INV-3001"),
    ("2026-03-10", "1200.00", "Receipt INV-3002"),
    ("2026-03-10", "800.00", "Receipt INV-3003"),
    ("2026-03-13", "-1500.00", "Transfer to savings"),
    ("2026-03-15", "-400.00", "Service"),
    ("2026-03-18", "-1000.00", "Contractor"),
    ("2026-03-22", "-60.00", "Supplies"),
    ("2026-03-28", "-100.00", "Cheque 104"),
    ("2026-03-29", "75.00", "Misc receipt"),
]


def cents(s):
    return round(float(s) * 100)


def ledger_rows(rows, code=CHQ):
    """Journal export rows (entry_id, journal, date, account, debit, credit, memo): each row on ``code`` with its
    balancing row on OTHER."""
    out = []
    for n, (day, amt, memo) in enumerate(rows):
        v = cents(amt)
        dr, cr = (f"{v / 100:.2f}", "") if v > 0 else ("", f"{-v / 100:.2f}")
        out.append((f"E-{n}", f"J-{n}", day, code, dr, cr, memo))
        out.append((f"E-{n}", f"J-{n}", day, OTHER, cr, dr, "Contra"))
    return out


def world(tmp_path_factory, label, accept=True, lines=True):
    tmp = tmp_path_factory.mktemp(f"wp05-{label}")
    inst = Inst(f"wp05{label}", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email(f"first-wp05{label}"), "--password-file", str(pw))
    if lines:
        inst.accept_lines()
    return inst.accept_invoices() if accept else inst


@pytest.fixture(scope="module")
def mw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "c")
    bk = Books(inst, "RC")
    save = new_account(bk, "7788", name="Savings")
    close = 1_000_000 + sum(cents(a) for _, _, a in MARCH)
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", MARCH, "10000.00", f"{close / 100:.2f}")
    _, apr = csv_import(bk, bk.acct, "2026-04-01", "2026-04-30", [("2026-04-03", "CHQ 104", "-100.00")],
                        f"{close / 100:.2f}", f"{(close - 10000) / 100:.2f}")
    _, sv = csv_import(bk, save, "2026-03-01", "2026-03-31", [("2026-03-12", "FROM CHEQUING", "1500.00")],
                       "0.00", "1500.00")
    assert mar["balance_state"] == apr["balance_state"] == sv["balance_state"] == "BALANCED", (mar, apr, sv)
    snap = bk.snapshot(ledger_rows(LEDGER))
    rules = {"tolerances": {"CAD": "2.50"}, "materiality": "100.00",
             "ledger_accounts": {bk.acct: CHQ, save: SAV}, "fx_rates": []}
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules, reason="Synthetic reconciliation rules")

    def line(st, text):
        return str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s AND description = %s",
                            [st["statement_id"], text])[0][0])

    ids = {t: line(mar, t) for _, t, _ in MARCH}
    ids["CHQ 104"] = line(apr, "CHQ 104")
    ids["FROM CHEQUING"] = line(sv, "FROM CHEQUING")
    yield {"inst": inst, "bk": bk, "ids": ids, "snap": snap, "save": save}


def by_line(run):
    """item of each bank line, by line id"""
    return {ln["line_id"]: it for it in run["items"] for ln in it["lines"]}


def confirm_all(bk, r):
    """Confirm every proposed match of run ``r`` (FSD Annex B §20: every match is confirmed by the user before the
    report can be COMPLETE; R1B-REV-001)."""
    for (item_id,) in bk.i.sql("SELECT id FROM tfai_recon_item WHERE run_id = %s AND "
                               "tfai_recon_item_state(company_id, id, class) = 'PROPOSED' ORDER BY item_no",
                               [r["run_id"]]):
        bk.i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=str(item_id), decision="CONFIRM")


def memo_of(i, row_id):
    return i.sql("SELECT memo FROM tfai_ledger_row WHERE id = %s", [row_id])[0][0]


@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-008")
def test_the_passes_class_every_line_and_row_with_its_difference(mw):
    i, bk, ids = mw["inst"], mw["bk"], mw["ids"]
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert run["run_no"] == 1 and run["unchanged"] is False and run["ledger_account_code"] == CHQ
    assert run["snapshot_id"] == mw["snap"]["snapshot_id"] and run["snapshot_as_of"]
    it = by_line(run)
    exact = it[ids["OFFICE DEPOT 0042"]]
    assert (exact["class"], exact["pass"], exact["state"], exact["difference_minor"]) == ("MATCHED_EXACT", 1, "PROPOSED", 0)
    ref = it[ids["DEPOSIT INV-2001"]]
    assert (ref["class"], ref["pass"], ref["evidence"]["references"]) == ("MATCHED_REFERENCE", 2, ["INV-2001"])
    split = it[ids["DEPOSIT ACME INV-3001 INV-3002 INV-3003"]]
    assert (split["class"], split["pass"], len(split["ledger_rows"]), split["difference_minor"]) == \
        ("MATCHED_SPLIT", 3, 3, 0)
    xfer = it[ids["TO SAVINGS"]]
    assert (xfer["class"], xfer["pass"], xfer["evidence"]["counterpart_line_id"]) == \
        ("MATCHED_TRANSFER", 4, ids["FROM CHEQUING"])
    tol = it[ids["SUPPLIER SERVICE"]]
    assert (tol["class"], tol["pass"], tol["difference_minor"], tol["difference"], tol["reason_class"]) == \
        ("MATCHED_TOLERANCE", 5, -250, "-2.50", "BANK_FEE")
    # above the materiality threshold of 100.00 and the tolerance: never matched by tolerance
    assert it[ids["CONTRACTOR"]]["class"] == "BANK_ONLY"
    assert it[ids["MONTHLY FEE"]]["class"] == "BANK_ONLY"
    # BNK-008: one ledger row of 60.00 and two bank lines of 60.00: the row is matched once
    sup = sorted((it[ids["SUPPLIES NORTH"]]["class"], it[ids["SUPPLIES SOUTH"]]["class"]))
    assert sup == ["BANK_ONLY", "MATCHED_EXACT"]
    rows = [r["row_id"] for x in run["items"] for r in x["ledger_rows"]]
    assert len(rows) == len(set(rows))
    led = {memo_of(i, x["ledger_rows"][0]["row_id"]): x for x in run["items"] if not x["lines"]}
    assert led["Cheque 104"]["class"] == "TIMING_DIFFERENCE" and \
        led["Cheque 104"]["evidence"]["next_line_id"] == ids["CHQ 104"]
    assert led["Misc receipt"]["class"] == "LEDGER_ONLY" and led["Contractor"]["class"] == "LEDGER_ONLY"
    assert "Opening balance" not in led  # rows outside the month are not listed
    assert run["classes"] == {"MATCHED_EXACT": 2, "MATCHED_REFERENCE": 1, "MATCHED_SPLIT": 1, "MATCHED_TRANSFER": 1,
                              "MATCHED_TOLERANCE": 1, "BANK_ONLY": 3, "TIMING_DIFFERENCE": 1, "LEDGER_ONLY": 2}
    # every line of the month is in exactly one item
    assert set(it) == {ids[t] for _, t, _ in MARCH}
    # each item keeps its evidence: the run names its inputs
    assert i.sql("SELECT ledger_balance_state, statement_closing_minor FROM tfai_recon_run WHERE id = %s",
                 [run["run_id"]]) == [("AVAILABLE", 1_000_000 + sum(cents(a) for _, _, a in MARCH))]


@pytest.mark.req("BNK-009")
def test_decisions_and_reruns_keep_the_list(mw):
    i, bk, ids = mw["inst"], mw["bk"], mw["ids"]
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert run["unchanged"] is True and run["run_no"] == 1  # same inputs, same run
    it = by_line(run)
    batch = [it[ids[t]]["item_id"] for t in ("OFFICE DEPOT 0042", "DEPOSIT INV-2001", "TO SAVINGS")]
    split, tol = it[ids["DEPOSIT ACME INV-3001 INV-3002 INV-3003"]], it[ids["SUPPLIER SERVICE"]]
    fee = it[ids["MONTHLY FEE"]]
    # passes 3 and 5 are confirmed one by one, never in a batch
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, items=batch + [split["item_id"]],
                  decision="CONFIRM") == "E-INPUT"
    out = i.dok(bk.owner, "match_resolve", company_id=bk.cid, items=batch, decision="CONFIRM")
    assert [x["state"] for x in out["items"]] == ["CONFIRMED"] * 3
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=split["item_id"], decision="CONFIRM")
    # an unmatched item is not confirmed; it leaves the list only by a disposition with a reason
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=fee["item_id"], decision="CONFIRM") == \
        "E-STATE-TRANSITION"
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=fee["item_id"], decision="DISPOSITION") == \
        "E-INPUT-REASON"
    d = i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=fee["item_id"], decision="DISPOSITION",
             reason="Bank fee to be booked in the ledger", evidence="Synthetic statement page 2")["items"][0]
    assert d["state"] == "DISPOSITIONED" and d["decisions"][0]["reason"] == "Bank fee to be booked in the ledger"
    # the user rejects the tolerance match: a reason is required; the pair is not proposed again
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=tol["item_id"], decision="REJECT") == \
        "E-INPUT-REASON"
    i.dok(bk.owner, "match_resolve", company_id=bk.cid, item_id=tol["item_id"], decision="REJECT",
         reason="Different invoice: the 400.00 row is another supplier")
    # decisions do not change the run, a rejection changes its inputs: the rerun is run 2
    run2 = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert (run2["run_no"], run2["unchanged"]) == (2, False)
    it2 = by_line(run2)
    for t in ("OFFICE DEPOT 0042", "DEPOSIT INV-2001", "TO SAVINGS", "DEPOSIT ACME INV-3001 INV-3002 INV-3003"):
        x = it2[ids[t]]
        assert x["state"] == "CONFIRMED" and x["carried_from"] == it[ids[t]]["item_id"], t
        assert x["decisions"][0]["carried"] is True
    assert it2[ids["MONTHLY FEE"]]["state"] == "DISPOSITIONED"
    assert it2[ids["SUPPLIER SERVICE"]]["class"] == "BANK_ONLY"
    led = {memo_of(i, x["ledger_rows"][0]["row_id"]): x["class"] for x in run2["items"] if not x["lines"]}
    assert led["Service"] == "LEDGER_ONLY"
    # the open list is unchanged otherwise: same timing, bank-only and ledger-only items
    for t in ("CONTRACTOR",):
        assert it2[ids[t]]["class"] == "BANK_ONLY"
    assert led["Cheque 104"] == "TIMING_DIFFERENCE" and led["Misc receipt"] == "LEDGER_ONLY"
    # an item of the replaced run takes no decision
    assert i.code(bk.owner, "match_resolve", company_id=bk.cid, item_id=it[ids["CONTRACTOR"]]["item_id"],
                  decision="DISPOSITION", reason="Late decision") == "E-RECON-STALE"
    # a reclassification changes the inputs (BNK-011: dependants are stale): the next run is run 3, same items
    i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=ids["MONTHLY FEE"], reason="Bank service charge",
         **{"class": "OPERATING_EXPENSE"})
    run3 = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert run3["run_no"] == 3 and run3["classes"] == run2["classes"]
    assert i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")["unchanged"]


@pytest.mark.req("BNK-006")
def test_tolerance_zero_and_materiality_refuse_a_difference(tmp_path_factory, bootstrapped):
    i = world(tmp_path_factory, "cn")
    bk = Books(i, "RN")
    lines = [("2026-05-04", "SUPPLY CO", "-50.01"), ("2026-05-06", "BUILDER", "-1300.00")]
    _, st = csv_import(bk, bk.acct, "2026-05-01", "2026-05-31", lines, "5000.00", "3649.99")
    assert st["balance_state"] == "BALANCED", st
    # no ledger account for the account, then no journal export covering the month: refused
    assert i.code(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-05") == \
        "E-ACCOUNT-UNMAPPED"
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules, default tolerance",
         rules={"tolerances": {}, "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    assert i.code(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-05") == \
        "E-SNAPSHOT-NONE"
    assert i.code(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-13") == "E-INPUT"
    bk.snapshot(ledger_rows([("2026-01-01", "5000.00", "Opening"), ("2026-05-04", "-50.00", "Supply Co"),
                             ("2026-05-06", "-1000.00", "Builder")]))
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-05")
    assert run["classes"] == {"BANK_ONLY": 2, "LEDGER_ONLY": 2}  # tolerance 0: a 0.01 difference is not matched
    # tolerance 500.00 but materiality 100.00: 0.01 matched with its difference, 300.00 never
    i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic rules, wide tolerance",
         rules={"tolerances": {"CAD": "500.00"}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ},
                "fx_rates": []})
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-05")
    assert run["run_no"] == 2 and run["classes"] == {"MATCHED_TOLERANCE": 1, "BANK_ONLY": 1, "LEDGER_ONLY": 1}
    tol = next(x for x in run["items"] if x["class"] == "MATCHED_TOLERANCE")
    assert (tol["difference"], tol["evidence"]) == ("-0.01", {"tolerance_minor": 50000, "materiality_minor": 10000})


@pytest.mark.req("OPS-015")
def test_the_matching_migration_is_reversible(tmp_path_factory, bootstrapped):
    t = Inst("wp05cr", tmp_path_factory.mktemp("wp05-match-rev")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regclass('public.tfai_recon_item') IS NOT NULL, "
                     "position('WP-05 C' IN pg_get_functiondef('public.tfai_tool_match_resolve(jsonb)'::regprocedure)) > 0,"
                     " (SELECT count(*) FROM tfai_tool WHERE name = 'reconciliation_run'), "
                     "(SELECT description FROM tfai_tool WHERE name = 'match_resolve')")[0]

    head = state()
    assert head[:4] == ("73", True, True, 1) and "Reconciliation items" in head[4]
    res = t.manage("migrate", "--database", "operator", "banking", "0010_wp05_classify", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("24", False, False, 0, "Owner: resolve a match difference with reason and evidence (never MATCHED).")
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == head
