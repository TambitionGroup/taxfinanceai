"""WP-06 increment C, K3: comparison of two journal exports of the designated ledger (FSD 1.0 Part B FU-18 §21;
LED-005; TFAI-DEC-R1B-001). The LED-005 builder fixture: snapshot 1, then snapshot 2 with an entry that carries a
posting attestation, an unrequested amount change, a removed entry and an unknown entry. The attested entry is
explained, the rest are UNEXPECTED_LEDGER_CHANGE (MEDIUM); accepting one records it as a fact without a duplicate;
the same export again adds no difference; nothing of TaxFinanceAI is overwritten. The correction requests (memo token,
VERIFIED_IN_LEDGER) arrive with increment D. Synthetic data only."""
import hashlib
import json

import pytest

from .b19_world import KEY_NOMEMO, Books, Inst, today
from .test_wp05_match import world


def e(journal, day, debit_acct, amount, memo, credit_acct="1000 Bank", key=""):
    return [(key, journal, day, debit_acct, amount, "", memo), (key, journal, day, credit_acct, "", amount, "Contra")]


BASE = (e("J-1", "2026-03-02", "6200 Office", "50.00", "Supplies")
        + e("J-2", "2026-03-05", "6300 Rent", "1000.00", "March rent")
        + e("J-3", "2026-03-09", "6100 Fees", "30.00", "Bank fee"))


def exceptions(i, cid, code="UNEXPECTED_LEDGER_CHANGE"):
    return i.sql("SELECT id::text, risk, status, evidence_refs FROM tfai_exception WHERE company_id = %s AND code = %s "
                 "ORDER BY raised_at, id", [cid, code])


def fingerprint(i, cid):
    """every snapshot row, attestation, readback and proposal of the company"""
    rows = i.sql("SELECT (SELECT json_agg(r ORDER BY r.snapshot_id, r.row_no) FROM tfai_ledger_row r WHERE r.company_id = %s), "
                 "(SELECT json_agg(s ORDER BY s.id) FROM tfai_ledger_snapshot s WHERE s.company_id = %s), "
                 "(SELECT json_agg(a ORDER BY a.id) FROM tfai_posting_attestation a WHERE a.company_id = %s), "
                 "(SELECT json_agg(b ORDER BY b.id) FROM tfai_readback b WHERE b.company_id = %s), "
                 "(SELECT json_agg(p ORDER BY p.id) FROM tfai_proposal p WHERE p.company_id = %s)", [cid] * 5)[0]
    return hashlib.sha256(json.dumps(rows, sort_keys=True, default=str).encode()).hexdigest()


def by_key(res):
    return {d["entry_key"]: d for d in res["differences"]}


@pytest.fixture(scope="module")
def lw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6c")
    bk = Books(inst, "LC")
    yield {"inst": inst, "bk": bk}


# ---------------------------------------------------------------- LED-005
@pytest.mark.req("LED-005")
def test_the_comparison_explains_attested_entries_and_raises_the_rest(lw):
    i, bk = lw["inst"], lw["bk"]
    p = bk.posted()  # approved and attested: its entry in the ledger carries the reference token
    s1 = bk.snapshot(BASE)
    assert i.code(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s1["snapshot_id"]) == "E-INPUT-MISSING"
    rows2 = (e("J-1", "2026-03-02", "6200 Office", "50.00", "Supplies")
             + e("J-2", "2026-03-05", "6300 Rent", "1100.00", "March rent")       # unrequested amount change
             + bk.entry(p, group="J-P")                                           # the attested posting
             + e("J-4", "2026-03-20", "6400 Travel", "75.00", "Taxi"))            # an entry nobody asked for
    s2_src, s2_data = bk.snapshot_source(rows2)
    s2 = bk.snapshot(src=s2_src)
    before = fingerprint(i, bk.cid)
    res = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"])
    assert res["outcome"] == "CREATED" and res["old_snapshot"]["snapshot_id"] == s1["snapshot_id"]
    assert res["new_snapshot"]["snapshot_id"] == s2["snapshot_id"] and res["new_snapshot"]["age_days"] == 0
    assert res["counts"] == {"added": 2, "removed": 1, "changed": 1, "unchanged": 1, "attested": 1, "unexpected": 3,
                             "accepted": 0, "corrected": 0, "excluded": 0}, res["counts"]
    d = by_key(res)
    assert d["G:J-P"]["change"] == "ADDED" and d["G:J-P"]["explanation"] == "ATTESTATION"
    assert d["G:J-P"]["attestation_id"] == p["attestation_id"] and "exception_id" not in d["G:J-P"]
    ch = d["G:J-2"]
    assert ch["change"] == "CHANGED" and ch["fields"] == ["amount"] and ch["explanation"] == "UNEXPECTED"
    assert ch["amount"] == "100.00" and ch["currency"] == "CAD"
    assert ch["accounts"] == [{"account_code": "1000 Bank", "old_net": "-1000.00", "new_net": "-1100.00", "change": "-100.00"},
                              {"account_code": "6300 Rent", "old_net": "1000.00", "new_net": "1100.00", "change": "100.00"}]
    assert d["G:J-3"]["change"] == "REMOVED" and d["G:J-3"]["amount"] == "30.00" and d["G:J-3"]["new_rows"] == []
    assert d["G:J-4"]["change"] == "ADDED" and d["G:J-4"]["explanation"] == "UNEXPECTED" and d["G:J-4"]["amount"] == "75.00"
    exc = exceptions(i, bk.cid)
    assert [(x[1], x[2]) for x in exc] == [("MEDIUM", "OPEN")] * 3
    ref = next(x[3] for x in exc if x[0] == ch["exception_id"])
    assert ref == {"ledger_compare_id": res["compare_id"], "old_snapshot_id": s1["snapshot_id"],
                   "snapshot_id": s2["snapshot_id"], "entry_key": "G:J-2", "change": "CHANGED", "fields": ["amount"],
                   "accounts": ["1000 Bank", "6300 Rent"], "amount_minor": 10000, "currency": "CAD"}, ref
    # nothing of TaxFinanceAI is overwritten by the comparison (snapshots, attestation, readback, proposals)
    assert fingerprint(i, bk.cid) == before
    assert bk.status(p["proposal_id"]) == "VERIFIED_POSTED"  # by the R0 readback of the import, not the comparison

    # the same pair again: the same comparison, no new difference or exception
    again = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=s1["snapshot_id"],
                 new_snapshot_id=s2["snapshot_id"])
    assert again["outcome"] == "UNCHANGED" and again["compare_id"] == res["compare_id"]
    assert again["differences"] == res["differences"] and len(exceptions(i, bk.cid)) == 3

    # the user accepts the amount change: a fact of the newer export, nothing copied or rewritten
    i.ok(bk.owner, "exception_resolve", company_id=bk.cid, exception_id=ch["exception_id"],
         reason="Rent increase agreed with the landlord")
    acc = by_key(i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"]))["G:J-2"]
    assert acc["explanation"] == "ACCEPTED" and acc["accepted_reason"] == "Rent increase agreed with the landlord"
    assert fingerprint(i, bk.cid) == before

    # snapshot 2 imported again (the same export): no new difference against it ...
    s3 = bk.snapshot(src=i.register(bk.owner, bk.cid, s2_data, "ledger-again.csv", "text/csv", kind="LEDGER_SNAPSHOT"))
    same = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s3["snapshot_id"])
    assert same["old_snapshot"]["snapshot_id"] == s2["snapshot_id"] and same["differences"] == []
    assert same["counts"]["unchanged"] == 4
    # ... and against snapshot 1 the same changes keep their exceptions: no second exception, the accepted one stays
    longer = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=s1["snapshot_id"],
                  new_snapshot_id=s3["snapshot_id"])
    k = by_key(longer)
    assert k["G:J-2"]["explanation"] == "ACCEPTED" and k["G:J-2"]["exception_id"] == ch["exception_id"]
    assert k["G:J-4"]["exception_id"] == d["G:J-4"]["exception_id"] and k["G:J-3"]["exception_id"] == d["G:J-3"]["exception_id"]
    assert len(exceptions(i, bk.cid)) == 3
    assert [x[2] for x in exceptions(i, bk.cid)].count("RESOLVED") == 1


@pytest.mark.req("LED-005")
def test_refusals_and_immutability(lw):
    i, bk = lw["inst"], lw["bk"]
    snaps = [r[0] for r in i.sql("SELECT id::text FROM tfai_ledger_snapshot WHERE company_id = %s ORDER BY as_of, imported_at",
                                 [bk.cid])]
    first, last = snaps[0], snaps[-1]
    n = i.sql("SELECT count(*) FROM tfai_ledger_compare WHERE company_id = %s", [bk.cid])[0][0]

    def refused(**kw):
        res = i.call(bk.owner, "ledger_compare", company_id=bk.cid, **kw)
        assert res.get("ok") is False, res
        return res["code"], res.get("field"), res.get("rule")

    assert refused() == ("E-INPUT-MISSING", "new_snapshot_id", None)
    assert refused(new_snapshot_id="00000000-0000-4000-8000-000000000000")[0] == "E-NOT-FOUND"
    assert refused(old_snapshot_id=last, new_snapshot_id=first) == ("E-INPUT", "old_snapshot_id", "OLDER_SNAPSHOT")
    assert refused(old_snapshot_id=first, new_snapshot_id=first) == ("E-INPUT", "old_snapshot_id", "SAME_SNAPSHOT")
    # a snapshot of another ledger (a new designation) is not compared with this one
    bk.designate(bk.spec, identity="books-lc-2")
    other = bk.snapshot(BASE)
    assert refused(old_snapshot_id=first, new_snapshot_id=other["snapshot_id"]) == ("E-INPUT", "old_snapshot_id",
                                                                                    "SAME_LEDGER")
    assert refused(new_snapshot_id=other["snapshot_id"]) == ("E-INPUT-MISSING", "old_snapshot_id", "NO_EARLIER_SNAPSHOT")
    assert i.sql("SELECT count(*) FROM tfai_ledger_compare WHERE company_id = %s", [bk.cid])[0][0] == n
    for t in ("tfai_ledger_compare", "tfai_ledger_difference"):
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"UPDATE {t} SET company_id = company_id WHERE company_id = %s", [bk.cid])
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"DELETE FROM {t} WHERE company_id = %s", [bk.cid])


@pytest.mark.req("LED-005")
def test_an_external_key_ledger_matches_attestations_by_key_and_names_date_changes(lw):
    i = lw["inst"]
    bk = Books(i, "LK", spec=KEY_NOMEMO, readback_key="LEDGER_ENTRY_ID")
    p = bk.posted(key="JE-0077")
    rows1 = e("", "2026-03-02", "6200 Office", "50.00", "Supplies", key="JE-0001")
    s1 = bk.snapshot(rows1)
    rows2 = (e("", "2026-03-03", "6200 Office", "50.00", "Supplies", key="JE-0001")  # the date moved
             + bk.entry(p, key="JE-0077"))
    s2 = bk.snapshot(rows2)
    res = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=s1["snapshot_id"],
               new_snapshot_id=s2["snapshot_id"])
    d = by_key(res)
    assert d["K:JE-0077"]["explanation"] == "ATTESTATION" and d["K:JE-0077"]["attestation_id"] == p["attestation_id"]
    memo = d["K:JE-0001"]
    assert memo["change"] == "CHANGED" and memo["fields"] == ["entry_date"] and memo["explanation"] == "UNEXPECTED"
    # no net amount moved: the entry's accounts are named with no change, the amount is the entry's size
    assert memo["amount"] == "50.00"
    assert [(a["account_code"], a["change"]) for a in memo["accounts"]] == [("1000 Bank", "0.00"), ("6200 Office", "0.00")]


@pytest.mark.req("LED-005")
def test_only_the_common_coverage_of_two_exports_is_compared(lw):
    """R1B-REV-007: an entry outside the date range both exports cover is EXCLUDED, never REMOVED or ADDED, and raises
    no exception; the comparison states the coverage it used; exports without a common day are refused."""
    i = lw["inst"]
    bk = Books(i, "LY")
    jan = e("J-A", "2026-01-15", "6200 Office", "20.00", "January supplies")
    mar = e("J-1", "2026-03-02", "6200 Office", "50.00", "Supplies")
    year = bk.snapshot(src=bk.snapshot_source(jan + mar, start="2026-01-01")[0])  # to today
    month = bk.snapshot(src=bk.snapshot_source(mar, start="2026-03-01", end="2026-03-31")[0])
    n_exc = len(exceptions(i, bk.cid))
    res = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=year["snapshot_id"],
               new_snapshot_id=month["snapshot_id"])
    assert (res["counts"]["removed"], res["counts"]["added"], res["counts"]["unchanged"], res["counts"]["excluded"]) \
        == (0, 0, 1, 1), res["counts"]
    assert res["differences"] == [] and len(exceptions(i, bk.cid)) == n_exc
    cov = res["coverage"]
    assert (cov["from"], cov["to"], cov["equal"], cov["excluded_entries"]) == (
        "2026-03-01", "2026-03-31", False, ["G:J-A"]), cov
    assert cov["old_only"] == [{"from": "2026-01-01", "to": "2026-02-28"}, {"from": "2026-04-01", "to": str(today())}]
    assert cov["new_only"] == []
    # an export of February only shares no day with the March one: refused, nothing recorded
    feb = bk.snapshot(src=bk.snapshot_source(e("J-F", "2026-02-10", "6200 Office", "5.00", "Feb"),
                                             start="2026-02-01", end="2026-02-28")[0])
    n_cmp = i.sql("SELECT count(*) FROM tfai_ledger_compare WHERE company_id = %s", [bk.cid])
    res = i.call(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=month["snapshot_id"],
                 new_snapshot_id=feb["snapshot_id"])
    if res.get("code") == "E-INPUT" and res.get("rule") == "OLDER_SNAPSHOT":  # same upload second: compare the other way
        res = i.call(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=feb["snapshot_id"],
                     new_snapshot_id=month["snapshot_id"])
    assert (res["ok"], res["code"], res["field"], res["rule"]) == (False, "E-INPUT", "old_snapshot_id",
                                                                   "NO_COMMON_COVERAGE"), res
    assert i.sql("SELECT count(*) FROM tfai_ledger_compare WHERE company_id = %s", [bk.cid]) == n_cmp


@pytest.mark.req("OPS-015")
def test_the_compare_migration_is_reversible_until_a_comparison_exists(lw, tmp_path_factory, bootstrapped):
    t = Inst("wp06cr", tmp_path_factory.mktemp("wp06-compare-rev")).install()

    def state(inst):
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), to_regclass('public.tfai_ledger_difference') IS NOT NULL, "
                        "(SELECT count(*) FROM tfai_tool WHERE name = 'ledger_compare'), "
                        "(SELECT count(*) FROM tfai_exception_subject WHERE type = 'LEDGER_DIFFERENCE')")[0]

    head = state(t)
    assert head == ("45", True, 1, 1)
    res = t.manage("migrate", "--database", "operator", "banking", "0015_wp06_coa", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == ("29", False, 0, 0)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == head
    # with a comparison recorded the reverse is refused and nothing changes
    res = lw["inst"].manage("migrate", "--database", "operator", "banking", "0015_wp06_coa", check=False)
    assert res.returncode != 0 and "E-LEDGER-HISTORY" in res.stdout + res.stderr
    # increments E and D (none recorded in this world) were reversed first; the comparisons are untouched
    assert state(lw["inst"]) == ("30",) + head[1:]
    res = lw["inst"].manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(lw["inst"]) == head
