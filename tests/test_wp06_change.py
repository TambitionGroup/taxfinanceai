"""WP-06 increment D, K3: ledger correction requests verified in the next ledger export (FSD 1.0 Part B FU-18 §21;
LED-008, LED-005, BNK-014; TFAI-DEC-R1B-001).

LED-008 builder fixture: one March with a deposit of 1,040.00 on the statement that the ledger recorded as 1,160.00, a
discrepancy of 120.00 (MATCH_DIFFERENCE). The user asks for the exact correction (entry G:J-1 at 1,040.00) and gets a
memo token. The next export carries the token on an entry of 1,050.00: MISMATCH (CORRECTION_MISMATCH). The export
after it carries the requested entry exactly, and also a change nobody asked for: the request is VERIFIED_IN_LEDGER,
the reconciliation item is dispositioned with the comparison as its evidence, the other change stays an
UNEXPECTED_LEDGER_CHANGE that names its accounts, amount and both snapshots. The report is not COMPLETE while the
request is live; after the rerun it is COMPLETE and lists the verified request. Synthetic data only."""
import re

import pytest

from .b19_world import Books, Inst
from .test_wp05_chain import csv_import
from .test_wp05_match import CHQ, OTHER, confirm_all, ledger_rows, world

MARCH = [("2026-03-05", "DEPOSIT INV-4100", "1040.00"), ("2026-03-12", "RENT MARCH", "-500.00")]


def ledger(receipt="1160.00", memo="Receipt INV-4100"):
    return ledger_rows([("2026-01-01", "4480.00", "Opening balance"), ("2026-03-05", receipt, memo),
                        ("2026-03-12", "-500.00", "Rent")])


EXTRA = [("E-9", "J-9", "2026-03-20", "6400 Travel", "75.00", "", "Taxi"),
         ("E-9", "J-9", "2026-03-20", "2100 Payable", "", "75.00", "Contra")]

FIX = [{"account": CHQ, "side": "DEBIT", "amount": "1040.00"}, {"account": OTHER, "side": "CREDIT", "amount": "1040.00"}]


@pytest.fixture(scope="module")
def dw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "6d")
    bk = Books(inst, "LD")
    _, mar = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", MARCH, "4480.00", "5020.00")
    assert mar["balance_state"] == "BALANCED", mar
    s1 = bk.snapshot(ledger())
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
            rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ}, "fx_rates": []})
    yield {"inst": inst, "bk": bk, "s1": s1}


def report(w):
    bk = w["bk"]
    return w["inst"].ok(bk.owner, "reconciliation_report", company_id=bk.cid, account_id=bk.acct, month="2026-03")


def request(w, **kw):
    bk = w["bk"]
    return w["inst"].call(bk.owner, "ledger_change_request", company_id=bk.cid, **kw)


def states(w, rid):
    bk = w["bk"]
    req = next(r for r in w["inst"].ok(bk.owner, "ledger_change_list", company_id=bk.cid)["requests"]
               if r["request_id"] == rid)
    return req, [h["state"] for h in req["history"]]


def exceptions(w, code):
    bk = w["bk"]
    return w["inst"].sql("SELECT id::text, risk, status, evidence_refs FROM tfai_exception WHERE company_id = %s "
                         "AND code = %s ORDER BY raised_at, id", [bk.cid, code])


# ---------------------------------------------------------------- LED-008, BNK-014
@pytest.mark.req("LED-008")
@pytest.mark.req("BNK-014")
def test_a_correction_request_is_verified_only_by_the_exact_entry_in_the_next_export(dw):
    i, bk = dw["inst"], dw["bk"]
    run = i.ok(bk.owner, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    rep = report(dw)
    item = next(x for x in rep["items"] if x["class"] == "MATCH_DIFFERENCE")
    assert (item["bank"], item["ledger"], item["difference"]) == ("1040.00", "1160.00", "-120.00")
    assert (rep["state"], rep["unexplained"], rep["correction_requests"]) == ("INCOMPLETE", "-120.00", [])
    # WP-05 (R1B-REV-001/004): the proposed matches await the user's confirmation and the difference is an open item
    assert rep["reasons"] == ["UNCONFIRMED_MATCHES", "OPEN_ITEMS", "UNEXPLAINED_DIFFERENCE"], rep["reasons"]
    assert "correction_requests_delivered_by" not in rep

    # the request: the exact change, a token of letters, the instructions
    res = request(dw, action="CREATE", origin_item_id=item["item_id"], target_entry_key="G:J-1",
                  entry_date="2026-03-05", lines=FIX, reason="The deposit of INV-4100 was 1,040.00")
    assert res["ok"] is True, res
    rid, token = res["request_id"], res["token"]
    assert re.fullmatch(r"TFAI-[A-Z]{8}", token)
    assert (res["state"], res["origin"]) == ("INSTRUCTED", {"kind": "RECONCILIATION_ITEM", "item_id": item["item_id"]})
    assert res["instructions"] == {
        "action": "CHANGE_ENTRY", "target_entry_key": "G:J-1", "entry_date": "2026-03-05", "currency": "CAD",
        "lines": [{"account": CHQ, "side": "DEBIT", "amount": "1040.00"},
                  {"account": OTHER, "side": "CREDIT", "amount": "1040.00"}],
        "memo": f"Put {token} in the memo of the entry; the next ledger export is compared with this request."}
    assert [h["state"] for h in res["history"]] == ["OPEN", "INSTRUCTED"]
    # one live request per item
    again = request(dw, action="CREATE", origin_item_id=item["item_id"], entry_date="2026-03-05", lines=FIX,
                    reason="A second request")
    assert again["code"] == "E-STATE-TRANSITION"
    rep = report(dw)
    assert rep["reasons"][-2:] == ["UNEXPLAINED_DIFFERENCE", "CORRECTION_REQUEST_OPEN"], rep["reasons"]
    assert [(c["request_id"], c["token"], c["item_id"], c["state"]) for c in rep["correction_requests"]] == \
        [(rid, token, item["item_id"], "INSTRUCTED")]

    # the next export carries the token on an entry of 1,050.00: MISMATCH, an exception on the difference
    s2 = bk.snapshot(ledger("1050.00", f"Receipt INV-4100 {token}"))
    cmp2 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s2["snapshot_id"])
    d2 = {d["entry_key"]: d for d in cmp2["differences"]}
    assert list(d2) == ["G:J-1"]
    assert d2["G:J-1"]["explanation"] == "UNEXPECTED"
    assert d2["G:J-1"]["correction"] == {"request_id": rid, "token": token, "state": "MISMATCH", "entry": "MISMATCH"}
    assert cmp2["counts"]["corrected"] == 0
    mis = exceptions(dw, "CORRECTION_MISMATCH")
    assert [(x[0], x[1], x[2]) for x in mis] == [(d2["G:J-1"]["exception_id"], "MEDIUM", "OPEN")]
    assert mis[0][3]["request_id"] == rid and mis[0][3]["snapshot_id"] == s2["snapshot_id"]
    assert states(dw, rid)[1] == ["OPEN", "INSTRUCTED", "OBSERVED", "MISMATCH"]
    assert "CORRECTION_REQUEST_OPEN" in report(dw)["reasons"]

    # the export after it: the requested entry exactly, and a change nobody asked for
    s3 = bk.snapshot(ledger("1040.00", f"Receipt INV-4100 {token}") + EXTRA)
    cmp3 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, new_snapshot_id=s3["snapshot_id"])
    assert cmp3["old_snapshot"]["snapshot_id"] == s2["snapshot_id"]
    d3 = {d["entry_key"]: d for d in cmp3["differences"]}
    fix = d3["G:J-1"]
    assert (fix["change"], fix["explanation"], fix["correction"]) == \
        ("CHANGED", "CORRECTION_REQUEST", {"request_id": rid, "token": token, "state": "VERIFIED_IN_LEDGER",
                                          "entry": "EXACT"})
    assert fix.get("exception_id") is None
    extra = d3["G:J-9"]
    assert (extra["change"], extra["explanation"], extra["amount"]) == ("ADDED", "UNEXPECTED", "75.00")
    assert "correction" not in extra
    unexp = next(x for x in exceptions(dw, "UNEXPECTED_LEDGER_CHANGE") if x[0] == extra["exception_id"])
    assert unexp[3] == {"ledger_compare_id": cmp3["compare_id"], "old_snapshot_id": s2["snapshot_id"],
                        "snapshot_id": s3["snapshot_id"], "entry_key": "G:J-9", "change": "ADDED", "fields": [],
                        "accounts": ["2100 Payable", "6400 Travel"], "amount_minor": 7500, "currency": "CAD"}, unexp[3]
    assert (cmp3["counts"]["corrected"], cmp3["counts"]["unexpected"]) == (1, 1)
    req, hist = states(dw, rid)
    assert hist == ["OPEN", "INSTRUCTED", "OBSERVED", "MISMATCH", "OBSERVED", "VERIFIED_IN_LEDGER"]
    assert req["history"][-1]["compare_id"] == cmp3["compare_id"]
    # LED-006 (WP-06 F): each state observed in a comparison names the export it was observed in
    assert req["history"][-1]["ledger_basis"]["snapshot_id"] == s3["snapshot_id"]
    assert {"as_of", "age_days", "coverage"} <= set(req["history"][-1]["ledger_basis"])
    assert all(("ledger_basis" in h) == ("compare_id" in h) for h in req["history"]), req["history"]
    assert req["history"][-1]["difference_id"] == fix["difference_id"]

    # the discrepancy is closed by the verified correction: the item is dispositioned with the comparison as evidence
    dec = i.sql("SELECT decision, reason, evidence FROM tfai_recon_decision WHERE company_id = %s AND item_id = %s "
                "ORDER BY decision_no", [bk.cid, item["item_id"]])
    assert dec == [("DISPOSITION", f"Corrected in the ledger: {token}",
                    f"ledger_compare {cmp3['compare_id']} difference {fix['difference_id']}")]
    # the same pair again changes nothing; a verified request is neither observed nor cancelled again
    same = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=s2["snapshot_id"],
                new_snapshot_id=s3["snapshot_id"])
    assert same["outcome"] == "UNCHANGED" and states(dw, rid)[1] == hist
    assert request(dw, action="CANCEL", request_id=rid, reason="Too late")["code"] == "E-STATE-TRANSITION"
    assert request(dw, action="CREATE", origin_item_id=item["item_id"], entry_date="2026-03-05", lines=FIX,
                   reason="The item is closed")["code"] == "E-STATE-TRANSITION"

    # BNK-014: the run is out of date after the corrected export; the rerun is COMPLETE and lists the request
    assert report(dw)["state"] == "STALE"
    run2 = i.ok(bk.owner, "reconciliation_run", company_id=bk.cid, account_id=bk.acct, month="2026-03")
    assert run2["run_id"] != run["run_id"]
    confirm_all(bk, run2)  # FSD Annex B §20: the user confirms the proposed matches (R1B-REV-001)
    rep = report(dw)
    assert (rep["state"], rep["unexplained"], rep["reasons"]) == ("COMPLETE", "0.00", []), rep
    assert rep["correction_requests"] == [{"request_id": rid, "token": token, "item_id": item["item_id"],
                                           "state": "VERIFIED_IN_LEDGER",
                                           "evidence": {"compare_id": cmp3["compare_id"],
                                                        "difference_id": fix["difference_id"]}}]


@pytest.mark.req("LED-008")
def test_requests_are_validated_cancelled_and_kept(dw):
    i, bk = dw["inst"], dw["bk"]

    def refused(**kw):
        res = request(dw, **kw)
        assert res.get("ok") is False, res
        return res["code"], res.get("field"), res.get("rule")

    ok = dict(action="CREATE", entry_date="2026-03-31", reason="Accrue the March bank charge",
              lines=[{"account": "6100 Fees", "side": "DEBIT", "amount": "20.00"},
                     {"account": CHQ, "side": "CREDIT", "amount": "20.00"}])
    assert refused(**{**ok, "action": "POST"}) == ("E-INPUT", "action", None)
    assert refused(**{**ok, "reason": "x"}) == ("E-INPUT", "reason", None)
    assert refused(**{**ok, "entry_date": "2026-02-30"}) == ("E-INPUT", "entry_date", None)
    assert refused(**{**ok, "currency": "XXX"}) == ("E-INPUT", "currency", None)
    assert refused(**{**ok, "target_entry_key": "J-1"}) == ("E-INPUT", "target_entry_key", None)
    assert refused(**{**ok, "lines": []}) == ("E-INPUT", "lines", None)
    assert refused(**{**ok, "lines": [{"account": CHQ, "side": "LEFT", "amount": "1.00"}]}) == ("E-INPUT", "lines", None)
    assert refused(**{**ok, "lines": [{"account": CHQ, "side": "DEBIT", "amount": "-1.00"},
                                      {"account": OTHER, "side": "CREDIT", "amount": "-1.00"}]}) == \
        ("E-INPUT", "lines", None)
    assert refused(**{**ok, "lines": [{"account": CHQ, "side": "DEBIT", "amount": "20.00"},
                                      {"account": OTHER, "side": "CREDIT", "amount": "19.99"}]}) == \
        ("E-INPUT", "lines", "BALANCED")
    assert refused(**ok, request_id="00000000-0000-4000-8000-000000000000") == ("E-INPUT", "request_id", None)
    assert refused(**ok, origin_item_id="00000000-0000-4000-8000-000000000000")[0] == "E-NOT-FOUND"
    assert refused(**ok, unknown=1)[0] == "E-PARAM-UNKNOWN"
    assert refused(action="CANCEL", request_id="00000000-0000-4000-8000-000000000000",
                   reason="Nothing to cancel")[0] == "E-NOT-FOUND"
    # a request of the user's own (no reconciliation item): ADD_ENTRY; cancelled with a reason
    res = i.ok(bk.owner, "ledger_change_request", company_id=bk.cid, **ok)
    assert (res["origin"], res["instructions"]["action"], res["instructions"]["currency"]) == \
        ({"kind": "USER"}, "ADD_ENTRY", "CAD")
    assert "target_entry_key" not in res["instructions"]
    # R1B-REV-012: the cancellation is the user's decision: over MCP it only awaits the user's confirmation
    pend = i.ok(bk.owner, "ledger_change_request", company_id=bk.cid, action="CANCEL", request_id=res["request_id"],
                reason="The bank refunded the charge")
    assert (pend["outcome"], pend["state"], pend["tool"]) == ("AWAITING_USER_CONFIRMATION", "PENDING",
                                                              "ledger_change_request"), pend
    assert states(dw, res["request_id"])[0]["state"] == "INSTRUCTED"
    gone = i.dok(bk.owner, "ledger_change_request", company_id=bk.cid, action="CANCEL", request_id=res["request_id"],
                reason="The bank refunded the charge")
    assert gone["state"] == "CANCELLED" and gone["history"][-1]["note"] == "The bank refunded the charge"
    assert request(dw, action="CANCEL", request_id=res["request_id"], reason="Again")["code"] == "E-STATE-TRANSITION"
    listed = i.ok(bk.owner, "ledger_change_list", company_id=bk.cid, state="CANCELLED")["requests"]
    assert [r["request_id"] for r in listed] == [res["request_id"]]
    assert i.code(bk.owner, "ledger_change_list", company_id=bk.cid, state="DONE") == "E-INPUT"
    # a cancelled request's token in a later export is an ordinary unexpected change
    snaps = i.sql("SELECT id::text FROM tfai_ledger_snapshot WHERE company_id = %s ORDER BY as_of, imported_at",
                  [bk.cid])
    s4 = bk.snapshot(ledger("1040.00", "Receipt INV-4100") + EXTRA
                     + [("E-8", "J-8", "2026-03-31", "6100 Fees", "20.00", "", f"Charge {res['token']}"),
                        ("E-8", "J-8", "2026-03-31", CHQ, "", "20.00", "Contra")])
    cmp4 = i.ok(bk.owner, "ledger_compare", company_id=bk.cid, old_snapshot_id=snaps[-1][0],
                new_snapshot_id=s4["snapshot_id"])
    d4 = {d["entry_key"]: d for d in cmp4["differences"]}
    assert d4["G:J-8"]["explanation"] == "UNEXPECTED" and "correction" not in d4["G:J-8"]
    assert states(dw, res["request_id"])[1] == ["OPEN", "INSTRUCTED", "CANCELLED"]
    # history is kept: no update or delete
    for t in ("tfai_ledger_change_request", "tfai_ledger_change_state"):
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"UPDATE {t} SET company_id = company_id WHERE company_id = %s", [bk.cid])
        with pytest.raises(Exception, match="E-IMMUTABLE"):
            i.sql(f"DELETE FROM {t} WHERE company_id = %s", [bk.cid])


def fix_entry(group, token, debit=CHQ, amount="1040.00", day="2026-03-20", entry_id=""):
    return [(entry_id, group, day, debit, amount, "", f"Correction {token}"),
            (entry_id, group, day, OTHER, "", amount, "Contra")]


@pytest.mark.req("LED-008")
def test_a_request_is_verified_only_by_one_exact_entry_of_its_ledger_imported_after_it(dw):
    """R1B-REV-006: the evidence is one entry of an export of the request's ledger imported after the request was
    issued. Another company's token, a second entry carrying the token, a wrong amount, account or date, and an export
    imported before the request never verify it; after verification only the verified entry is recognized again."""
    i = dw["inst"]
    bk, other = Books(i, "LX"), Books(i, "LZ")
    w, wo = {"inst": i, "bk": bk}, {"inst": i, "bk": other}

    def compare(snap):
        return {d["entry_key"]: d for d in i.ok(bk.owner, "ledger_compare", company_id=bk.cid,
                                               new_snapshot_id=snap["snapshot_id"])["differences"]}

    base = [("", "J-0", "2026-03-01", CHQ, "10.00", "", "Opening"), ("", "J-0", "2026-03-01", OTHER, "", "10.00", "C")]
    bk.snapshot(base)
    req = request(w, action="CREATE", entry_date="2026-03-20", lines=FIX, reason="Synthetic correction")
    assert req["ok"] is True, req
    rid, token = req["request_id"], req["token"]
    assert req["ledger_identity"] == bk.identity
    foreign = request(wo, action="CREATE", entry_date="2026-03-20", lines=FIX, reason="Another company's request")
    assert foreign["ok"] is True, foreign

    # another company's token is no evidence for anything here
    d = compare(bk.snapshot(base + fix_entry("J-1", foreign["token"])))
    assert d["G:J-1"]["explanation"] == "UNEXPECTED" and "correction" not in d["G:J-1"]
    assert states(wo, foreign["request_id"])[1] == ["OPEN", "INSTRUCTED"]
    # two entries carrying the token: MISMATCH, even though each is the requested entry
    d = compare(bk.snapshot(base + fix_entry("J-2", token) + fix_entry("J-3", token)))
    assert {d[k]["correction"]["state"] for k in ("G:J-2", "G:J-3")} == {"MISMATCH"}
    # one entry, but a wrong amount, account or date: MISMATCH each time
    for wrong in (fix_entry("J-4", token, amount="1050.00"), fix_entry("J-4", token, debit="1020 Savings"),
                  fix_entry("J-4", token, day="2026-03-21")):
        d = compare(bk.snapshot(base + wrong))
        assert d["G:J-4"]["correction"]["state"] == "MISMATCH", d
    assert states(w, rid)[0]["state"] == "MISMATCH"
    # the exact entry in an export imported before the request was issued (backdated here): no evidence
    early = bk.snapshot(base + fix_entry("J-5", token))
    i.sql("ALTER TABLE tfai_ledger_snapshot DISABLE TRIGGER USER")
    try:
        i.sql("UPDATE tfai_ledger_snapshot SET imported_at = %s::timestamptz - interval '1 day' WHERE id = %s",
              [i.sql("SELECT issued_at FROM tfai_ledger_change_request WHERE id = %s", [rid])[0][0],
               early["snapshot_id"]])
    finally:
        i.sql("ALTER TABLE tfai_ledger_snapshot ENABLE TRIGGER USER")
    d = compare(early)
    assert "correction" not in d["G:J-5"] and states(w, rid)[0]["state"] == "MISMATCH"
    # the exact entry, once, in a later export: VERIFIED_IN_LEDGER
    d = compare(bk.snapshot(base + fix_entry("J-6", token)))
    assert d["G:J-6"]["correction"]["state"] == "VERIFIED_IN_LEDGER" and d["G:J-6"]["explanation"] == \
        "CORRECTION_REQUEST"
    # after verification another entry carrying the token is a mismatch; the request and its history stay
    hist = states(w, rid)[1]
    d = compare(bk.snapshot(base + fix_entry("J-6", token) + fix_entry("J-7", token)))
    assert (d["G:J-7"]["explanation"], d["G:J-7"]["correction"]["entry"]) == ("UNEXPECTED", "MISMATCH"), d
    assert states(w, rid)[1] == hist and states(w, rid)[0]["state"] == "VERIFIED_IN_LEDGER"


@pytest.mark.req("OPS-015")
def test_the_change_migration_is_reversible_until_a_request_exists(dw, tmp_path_factory, bootstrapped):
    t = Inst("wp06dr", tmp_path_factory.mktemp("wp06-change-rev")).install()

    def state(inst):
        return inst.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                        "AND column_name = 'schema_head'), to_regclass('public.tfai_ledger_change_request') IS NOT NULL, "
                        "(SELECT count(*) FROM tfai_tool WHERE name IN ('ledger_change_request', 'ledger_change_list')), "
                        "(SELECT count(*) FROM information_schema.columns WHERE table_name = 'tfai_ledger_difference' "
                        "AND column_name = 'change_request_id'), "
                        "position('tfai_ledger_change_match' IN pg_get_functiondef("
                        "'tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure)) > 0, "
                        "position('correction_requests_delivered_by' IN pg_get_functiondef("
                        "'tfai_recon_report_of(uuid, uuid, boolean)'::regprocedure)) > 0")[0]

    head = state(t)
    assert head == ("41", True, 2, 1, True, False)
    res = t.manage("migrate", "--database", "operator", "banking", "0016_wp06_compare", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == ("30", False, 0, 0, False, True)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(t) == head
    # with a request recorded the reverse is refused and nothing changes
    res = dw["inst"].manage("migrate", "--database", "operator", "banking", "0016_wp06_compare", check=False)
    assert res.returncode != 0 and "E-LEDGER-HISTORY" in res.stdout + res.stderr
    # increment E (no CPA adjustment in this world) was reversed first; the requests are untouched and E comes back
    assert state(dw["inst"]) == ("31",) + head[1:]
    res = dw["inst"].manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state(dw["inst"]) == head
