"""WP-06 increment F, K3: the as-of, age and coverage of every ledger figure (FSD 1.0 Part B FU-18 §21; LED-006,
NFR-021; TFAI-DEC-R1B-001).

One synthetic company with a March reconciliation, an attested posting read back from the next journal export, a
comparison of the two exports and an AR aging export. Every output that shows a ledger figure carries the ledger
basis of its export (snapshot or report id, as-of, age in days, coverage), and each readback result names its
snapshot. Negative: with the basis made to omit the as-of, the reconciliation report and the snapshot are refused with
E-TRACE-MISSING; the check refuses a basis without the export, the age or the coverage. Synthetic data only."""
import json

import pytest

from .b19_world import Books, Inst
from .test_wp05_chain import csv_import
from .test_wp05_match import CHQ, ledger_rows, world
from .test_wp05_report import LEDGER, MARCH, close_item
from .test_wp06_reports import AGING_COLS, AR

KEYS = {"source", "as_of", "age_days", "coverage"}


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6f")
    bk = Books(inst, "LF")
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", MARCH, "4480.00", "5000.00")
    assert mar["balance_state"] == "BALANCED", mar
    s1 = bk.snapshot(ledger_rows(LEDGER))
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
            rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    yield {"inst": inst, "bk": bk, "s1": s1}


def age(i, day):
    return i.sql("SELECT tfai_today() - %s::date", [day])[0][0]


def snapshot_basis(i, b, snap_id):
    """the basis of a journal export: its id, form, as-of, age and coverage as stored"""
    row = i.sql("SELECT as_of, (as_of AT TIME ZONE 'America/Toronto')::date::text, period_start::text, "
                "period_end::text, coverage_basis, form FROM tfai_ledger_snapshot WHERE id = %s", [snap_id])[0]
    assert KEYS <= set(b), b
    assert (b["source"], b["snapshot_id"], b["form"]) == ("LEDGER_EXPORT", snap_id, row[5]), b
    assert b["age_days"] == age(i, row[1]) and isinstance(b["age_days"], int), b
    assert b["coverage"] == {"from": row[2], "to": row[3], "basis": row[4]}, b
    return b


# ---------------------------------------------------------------- LED-006
@pytest.mark.req("LED-006")
def test_every_ledger_figure_shows_the_as_of_age_and_coverage_of_its_export(fw):
    i, bk, s1 = fw["inst"], fw["bk"], fw["s1"]
    sid = s1["snapshot_id"]
    # the reconciliation run and report: the ledger balance with its export
    run = i.ok(bk.usr, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    snapshot_basis(i, run["ledger_basis"], sid)
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    # R1B-REV-010: the close checklist's month of reconciliation names the export its ledger balance came from
    item = close_item(fw)
    snapshot_basis(i, item["evidence"]["months"][0]["ledger_basis"], sid)
    led = rep["ledger"]
    assert led["balance"] == "5020.00" and led["snapshot_id"] == sid
    b = snapshot_basis(i, led["ledger_basis"], sid)
    assert (led["as_of"], led["age_days"]) == (b["as_of"], b["age_days"])
    # the snapshot as the tools show it
    got = i.ok(bk.owner, "snapshot_get", company_id=bk.cid, snapshot_id=sid)
    snapshot_basis(i, got["ledger_basis"], sid)
    assert (got["age_days"], got["coverage"]) == (got["ledger_basis"]["age_days"], got["ledger_basis"]["coverage"])
    # a posting read back from the next export: each result names the snapshot it was evaluated against
    p = bk.posted()
    s2 = bk.snapshot(ledger_rows(LEDGER) + bk.entry(p, group="J-P"))
    assert s2["readbacks"], s2
    for r in s2["readbacks"]:
        assert r["snapshot_id"] == s2["snapshot_id"], r
        snapshot_basis(i, r["ledger_basis"], s2["snapshot_id"])
    listed = i.ok(bk.owner, "readback_list", company_id=bk.cid, proposal_id=p["proposal_id"])["readbacks"]
    assert [r["snapshot_id"] for r in listed] == [s2["snapshot_id"]]
    snapshot_basis(i, listed[0]["snapshot"]["ledger_basis"], s2["snapshot_id"])
    # the comparison of the two exports: both with their basis
    cmp = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"])
    for k, s in (("old_snapshot", sid), ("new_snapshot", s2["snapshot_id"])):
        b = snapshot_basis(i, cmp[k]["ledger_basis"], s)
        assert (cmp[k]["as_of"], cmp[k]["age_days"]) == (b["as_of"], b["age_days"]), k
    # a report export at one date: its coverage is that date
    src = i.register(bk.usr, bk.cid, AR.encode(), "ar-f.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    ar = i.ok(bk.owner, "ledger_report_import", company_id=bk.cid, source_id=src, kind="AR_AGING", columns=AGING_COLS)
    b = ar["ledger_basis"]
    assert (b["source"], b["report_id"], b["kind"], b["as_of"]) == ("LEDGER_REPORT", ar["report_id"], "AR_AGING",
                                                                    "2025-12-31"), b
    assert b["age_days"] == ar["age_days"] == age(i, "2025-12-31")
    assert b["coverage"] == {"to": "2025-12-31", "basis": "POINT_IN_TIME"} and "account_code" not in b, b
    st = i.ok(bk.owner, "ledger_snapshot_status", company_id=bk.cid)
    cur = next(k["current"] for k in st["kinds"] if k["kind"] == "AR_AGING")
    assert cur["ledger_basis"] == b and cur["age_days"] == b["age_days"]


@pytest.mark.req("LED-006")
@pytest.mark.req("NFR-021")
def test_an_output_without_the_as_of_of_its_ledger_figure_is_refused(fw):
    i, bk = fw["inst"], fw["bk"]
    good = i.sql("SELECT tfai_ledger_basis_snapshot(s) FROM tfai_ledger_snapshot s WHERE id = %s",
                 [fw["s1"]["snapshot_id"]])[0][0]
    assert i.sql("SELECT tfai_ledger_basis_check(%s::jsonb, 'probe')", [json.dumps(good)])[0][0] == good
    for drop in ("snapshot_id", "as_of", "age_days", "coverage"):
        bad = {k: v for k, v in good.items() if k != drop}
        with pytest.raises(Exception, match="E-TRACE-MISSING"):
            i.sql("SELECT tfai_ledger_basis_check(%s::jsonb, 'probe')", [json.dumps(bad)])
    with pytest.raises(Exception, match="E-TRACE-MISSING"):
        i.sql("SELECT tfai_ledger_basis_check(%s::jsonb, 'probe')",
              [json.dumps(dict(good, coverage={"from": None, "to": None, "basis": None}))])
    with pytest.raises(Exception, match="E-TRACE-MISSING"):
        i.sql("SELECT tfai_ledger_basis_check(NULL, 'probe')")
    # R1B-REV-010: a period export without its start date is refused; only a point-in-time report has none
    with pytest.raises(Exception, match="E-TRACE-MISSING"):
        i.sql("SELECT tfai_ledger_basis_check(%s::jsonb, 'probe')",
              [json.dumps(dict(good, coverage=dict(good["coverage"], **{"from": None})))])
    pit = dict(good, coverage={"to": good["coverage"]["to"], "basis": "POINT_IN_TIME"})
    assert i.sql("SELECT tfai_ledger_basis_check(%s::jsonb, 'probe')", [json.dumps(pit)])[0][0] == pit
    # an opening-baseline amount whose trial balance is not named: no basis, refused
    with pytest.raises(Exception, match="E-TRACE-MISSING"):
        i.sql("SELECT tfai_ledger_basis_check(tfai_ledger_basis_of_report(%s, NULL), 'probe')", [bk.cid])
    # the basis of every journal export made to omit the as-of: each output that shows a ledger figure is refused
    fn = "public.tfai_ledger_basis_snapshot(public.tfai_ledger_snapshot)"
    saved = i.sql("SELECT pg_get_functiondef(%s::regprocedure)", [fn])[0][0]
    broken = saved.replace("'as_of', s.as_of, ", "")
    assert broken != saved
    try:
        i.sql(broken)
        res = i.call(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")
        assert (res["ok"], res["code"], res["field"], res["rule"]) == (
            False, "E-TRACE-MISSING", "reconciliation_report.ledger", "LED-006"), res
        res = i.call(bk.owner, "snapshot_get", company_id=bk.cid, snapshot_id=fw["s1"]["snapshot_id"])
        assert (res["ok"], res["code"], res["field"]) == (False, "E-TRACE-MISSING", "snapshot"), res
    finally:
        i.sql(saved)
    rep = i.ok(bk.usr, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert rep["ledger"]["ledger_basis"]["as_of"]


@pytest.mark.req("OPS-015")
def test_the_basis_migration_is_reversible(tmp_path_factory, bootstrapped):
    t = Inst("wp06fr", tmp_path_factory.mktemp("wp06-basis-rev")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "to_regprocedure('public.tfai_ledger_basis_check(jsonb, text)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_snapshot_json_r0(public.tfai_ledger_snapshot)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_recon_report_of_wp05(uuid, uuid, boolean)') IS NOT NULL, "
                     "to_regprocedure('public.tfai_snapshot_json(public.tfai_ledger_snapshot)') IS NOT NULL, "
                     "has_function_privilege('tfai_app', 'public.tfai_snapshot_json(public.tfai_ledger_snapshot)', "
                     "'EXECUTE')")[0]

    head = state()
    assert head == ("64", True, True, True, True, True)
    res = t.manage("migrate", "--database", "operator", "banking", "0018_wp06_cpa", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("32", False, False, False, True, True)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == head
