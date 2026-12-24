"""WP-04 increment E, K3: the year status of a fiscal period and its close checklist (FSD 1.0 Part B FU-16 §19;
CLS-001; TFAI-DEC-R1B-001).

A period moves OPEN -> INTAKE_COMPLETE -> RECONCILED -> CPA_PACKAGE_READY -> FINALIZED, one step at a time, on the
checklist the user was shown; a step is refused while an item it needs is unsatisfied, and the refusal names each
item (an account by its id). A step back needs a reason; FINALIZED locks the period. Items that later packets deliver
(each account's reconciliation: WP-05; AR and AP aging and the CPA adjustments: WP-06, increment E; the CPA package:
R2) read NOT_YET_AVAILABLE until then and keep the transitions that need them refused. Synthetic data only."""
import uuid

import pytest

from .b19_world import Inst
from .conftest import super_sql, synth_email
from .mcp import call, code, decide, ok
from .test_h1_sources import register
from .test_wp01_settings import account, full, new_company, users  # noqa: F401
from .test_wp04_coverage import MONTHS, card, monthly, run_and_close, statement, world
from .test_wp04_periods import accept, sql_error

YEAR_ITEMS = ["COVERAGE", "RECONCILIATION", "RECONCILIATION", "OPENING_BASELINE", "YEAR_END_TRIAL_BALANCE", "AR_AGING",
              "AP_AGING", "CPA_ADJUSTMENTS", "CPA_PACKAGE", "HIGH_CRITICAL_EXCEPTIONS"]


def checklist(fx, cid, **kw):
    kw.setdefault("period_date", "2026-06-15")
    return ok(fx["u"]["OWNER-A"], "close_checklist", company_id=cid, **kw)


def items(chk, item):
    return [i for i in chk["items"] if i["item"] == item]


def step(fx, cid, to_state, sha=None, **kw):
    """One transition of FY2026 with the hash of the checklist just read (unless one is given)."""
    if sha is None:
        sha = checklist(fx, cid)["checklist_sha256"]
    return decide(fx["u"]["OWNER-A"], "year_status_transition", company_id=cid, period_date="2026-06-15",
                to_state=to_state, checklist_sha256=sha, **kw)


def record(fx, cid, path, label="FY2026-12-31"):
    """Year status transitions recorded directly (the K3 record helper, as the step tool records them once a later
    packet delivers the items that keep them refused in WP-04): ``path`` is the list of states to pass through."""
    uid = fx["u"]["OWNER-A"].pk
    for frm, to in zip(path, path[1:]):
        super_sql("SELECT tfai_year_status_record(%s, f, %s, %s, %s, NULL, '[]'::jsonb) FROM tfai_fiscal_period f "
                  "WHERE f.company_id = %s AND f.label = %s", [cid, uid, frm, to, cid, label])


def mismatch(fx, w, acct, start, end):
    """A statement whose closing balance does not agree with its line: BALANCE_MISMATCH (HIGH) on the statement."""
    u = fx["u"]
    csv = f"date,description,amount,ref\n{start},Synthetic purchase {uuid.uuid4().hex[:6]},-120.00,\n"
    src = register(u["USER-A"], w["cid"], csv.encode(), f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    ok(u["USER-A"], "statement_import", company_id=w["cid"], source_id=src, account_id=acct, mapping_id=w["map"],
       period_start=start, period_end=end, opening="10000.00", closing="9000.00")
    return super_sql("SELECT e.id::text FROM tfai_exception e JOIN tfai_statement s ON s.id = e.subject_id "
                     "WHERE s.source_id = %s AND e.code = 'BALANCE_MISMATCH'", [src])[0][0]


# ---------------------------------------------------------------- CLS-001 the month and year checklists
@pytest.mark.req("CLS-001")
def test_the_month_and_year_checklists_name_each_item_with_its_state_and_evidence(users):
    bank, visa = str(uuid.uuid4()), str(uuid.uuid4())
    w = world(users, [account(bank), card(visa)])
    cid = w["cid"]
    monthly(users, w, bank, MONTHS[:3])
    # the month: its coverage of each account, each account's reconciliation, its open HIGH and CRITICAL exceptions
    feb = checklist(users, cid, month="2026-02")
    assert (feb["scope"], feb["from"], feb["to"], feb["year_status"], feb["transitions"]) == (
        "MONTH", "2026-02-01", "2026-02-28", "OPEN", [])
    assert [i["item"] for i in feb["items"]] == ["COVERAGE", "RECONCILIATION", "RECONCILIATION",
                                                 "HIGH_CRITICAL_EXCEPTIONS"]
    cov = feb["items"][0]
    assert (cov["state"], cov["detail"], cov["required_for"]) == ("UNSATISFIED", "GAPS", "INTAKE_COMPLETE")
    assert (cov["evidence"]["expected"], cov["evidence"]["received"]) == (2, 1)
    assert [(g["kind"], g["account_id"], g["slot_start"], g["state"]) for g in cov["evidence"]["gaps"]] == [
        ("STATEMENT", visa, "2026-02-01", "MISSING")]
    assert cov["evidence"]["gaps"][0]["exception_id"] is None  # no intake run closed yet: no gap exception
    rec = {i["account_id"]: i for i in items(feb, "RECONCILIATION")}
    assert set(rec) == {bank, visa}
    # WP-05 E: each month of the dates from the account's reconciliation report; none run yet
    assert all((i["state"], i["detail"], i["delivered_by"], i["required_for"]) == (
        "UNSATISFIED", "NOT_RECONCILED", None, "RECONCILED") for i in rec.values())
    assert all(i["evidence"]["months"] == [{"month": "2026-02", "state": "NO_RUN", "run_id": None, "unexplained": None}]
               for i in rec.values())
    assert (rec[visa]["label"], rec[visa]["evidence"]["account_kind"]) == ("Synthetic Visa", "CREDIT_CARD")
    assert items(feb, "HIGH_CRITICAL_EXCEPTIONS")[0]["state"] == "SATISFIED"
    # the run raises the gap exceptions; the month's coverage then names its exception
    run_and_close(users, cid)
    feb2 = checklist(users, cid, month="2026-02")
    assert feb2["items"][0]["evidence"]["gaps"][0]["exception_id"] is not None
    assert feb2["checklist_sha256"] != feb["checklist_sha256"]
    assert checklist(users, cid, month="2026-02")["checklist_sha256"] == feb2["checklist_sha256"]  # deterministic
    # a month the bank account covers and the card does not
    jan = checklist(users, cid, month="2026-01")
    assert jan["items"][0]["evidence"]["received"] == 1
    # the year: every expected document, the baseline, the year-end trial balance and the later packets' items
    yr = checklist(users, cid)
    assert (yr["scope"], yr["from"], yr["to"], yr["period"]["label"]) == ("YEAR", "2026-01-01", "2026-12-31",
                                                                          "FY2026-12-31")
    assert [i["item"] for i in yr["items"]] == YEAR_ITEMS
    by = {i["item"]: i for i in yr["items"]}
    assert (by["COVERAGE"]["state"], by["COVERAGE"]["detail"]) == ("UNSATISFIED", "GAPS")
    # since WP-06 A the ledger exports are delivered kinds: missing ones are gaps, not "not delivered"
    assert not {k["kind"] for k in by["COVERAGE"]["evidence"]["not_delivered"]} & {"GL_DETAIL", "AR_AGING", "AP_AGING"}
    assert {g["kind"] for g in by["COVERAGE"]["evidence"]["gaps"]} >= {"GL_DETAIL", "AR_AGING", "AP_AGING",
                                                                       "CHART_OF_ACCOUNTS", "TRIAL_BALANCE"}
    ob = by["OPENING_BASELINE"]
    assert (ob["state"], ob["detail"], ob["evidence"]["prior_period"], ob["evidence"]["missing"]) == (
        "UNSATISFIED", "NOT_EVALUATED", "FY2025-12-31", "BOTH")
    tb = by["YEAR_END_TRIAL_BALANCE"]
    assert (tb["state"], tb["detail"], tb["required_for"], tb["evidence"]["as_of"]) == (
        "UNSATISFIED", "MISSING", "CPA_PACKAGE_READY", "2026-12-31")
    # since WP-06 E the year-end aging exports and the CPA adjustments are delivered items, since WP-16 the CPA package too
    for k, detail in (("AR_AGING", "MISSING"), ("AP_AGING", "MISSING"), ("CPA_ADJUSTMENTS", "NONE_RECORDED")):
        assert (by[k]["state"], by[k]["detail"], by[k]["delivered_by"], by[k]["required_for"]) == (
            "UNSATISFIED", detail, None, "CPA_PACKAGE_READY"), k
    assert by["AR_AGING"]["evidence"] == {"as_of": "2026-12-31", "documents": []}
    assert by["CPA_ADJUSTMENTS"]["evidence"] == {"adjustments": [], "none_declared": None}
    assert (by["CPA_PACKAGE"]["state"], by["CPA_PACKAGE"]["detail"], by["CPA_PACKAGE"]["delivered_by"],
            by["CPA_PACKAGE"]["required_for"]) == ("UNSATISFIED", "NOT_PREPARED", None, "CPA_PACKAGE_READY")
    assert (by["HIGH_CRITICAL_EXCEPTIONS"]["state"], by["HIGH_CRITICAL_EXCEPTIONS"]["required_for"]) == (
        "SATISFIED", "FINALIZED")
    # the next transitions, each with the items that block it; none is allowed
    assert [(t["to_state"], t["allowed"]) for t in yr["transitions"]] == [
        ("INTAKE_COMPLETE", False), ("RECONCILED", False), ("CPA_PACKAGE_READY", False), ("FINALIZED", False)]
    assert [b["item"] for b in yr["transitions"][0]["blocking"]] == ["COVERAGE"]
    assert [b["item"] for b in yr["transitions"][1]["blocking"]] == ["COVERAGE", "RECONCILIATION", "RECONCILIATION",
                                                                     "OPENING_BASELINE"]
    assert yr["history"] == []
    # the input: a month of the period, as YYYY-MM
    u = users["u"]
    for bad in ("2026-13", "2026-2", 202602, "2027-01", "2025-12"):
        res = call(u["OWNER-A"], "close_checklist", company_id=cid, period_date="2026-06-15", month=bad)
        assert (res["ok"], res["code"], res.get("field")) == (False, "E-INPUT", "month"), (bad, res)
    assert code(u["OWNER-A"], "close_checklist", company_id=cid, period_date="2031-06-15") == "E-PERIOD-NONE"
    assert code(u["OWNER-B"], "close_checklist", company_id=cid, period_date="2026-06-15") != "OK"


# ---------------------------------------------------------------- CLS-001 refusal naming the account; RB-REV-006
@pytest.mark.req("CLS-001")
def test_a_step_is_refused_while_an_item_it_needs_is_not_satisfied_and_the_refusal_names_each_account(users):
    bank, visa = str(uuid.uuid4()), str(uuid.uuid4())
    w = world(users, [account(bank), card(visa)])
    cid = w["cid"]
    # one step at a time, on the checklist just shown
    assert code(users["u"]["OWNER-A"], "year_status_transition", company_id=cid, period_date="2026-06-15",
                to_state="RECONCILED", checklist_sha256=checklist(users, cid)["checklist_sha256"]) == "E-STATE-TRANSITION"
    res = step(users, cid, "INTAKE_COMPLETE", sha="0" * 64)
    assert (res["ok"], res["code"], res.get("field")) == (False, "E-CHECKLIST-CHANGED", "checklist_sha256")
    res = decide(users["u"]["OWNER-A"], "year_status_transition", company_id=cid, period_date="2026-06-15",
               to_state="INTAKE_COMPLETE")
    assert (res["ok"], res["code"]) == (False, "E-CHECKLIST-CHANGED")
    res = step(users, cid, "INTAKE_COMPLETE")
    assert (res["ok"], res["code"]) == (False, "E-CLOSE-CHECKLIST")
    assert res["items"] == [{"item": "COVERAGE", "state": "UNSATISFIED", "detail": "GAPS"}]
    for bad in ("CLOSED", "", None):
        res = step(users, cid, bad)
        assert (res["ok"], res["code"], res.get("field")) == (False, "E-INPUT", "to_state"), bad
    # INTAKE_COMPLETE (recorded once a later packet delivers the ledger kinds); RECONCILED with no account reconciled
    record(users, cid, ["OPEN", "INTAKE_COMPLETE"])
    res = step(users, cid, "RECONCILED")
    assert (res["ok"], res["code"]) == (False, "E-CLOSE-CHECKLIST")
    named = [(i["item"], i.get("account_id"), i["state"]) for i in res["items"]]
    assert ("RECONCILIATION", bank, "UNSATISFIED") in named and ("RECONCILIATION", visa, "UNSATISFIED") in named
    assert [n[0] for n in named] == ["COVERAGE", "RECONCILIATION", "RECONCILIATION", "OPENING_BASELINE"]
    # RB-REV-006: an open balance exception of one account's statement makes that account BLOCKED, with its evidence
    exc = mismatch(users, w, bank, "2026-03-01", "2026-03-31")
    yr = checklist(users, cid)
    rec = {i["account_id"]: i for i in items(yr, "RECONCILIATION")}
    assert (rec[bank]["state"], rec[bank]["detail"]) == ("BLOCKED", "STATEMENT_CHECK_OPEN")
    assert [(e["exception_id"], e["code"], e["status"]) for e in rec[bank]["evidence"]["exceptions"]] == [
        (exc, "BALANCE_MISMATCH", "OPEN")]
    assert rec[visa]["state"] == "UNSATISFIED" and len(rec[visa]["evidence"]["months"]) == 12
    hc = items(yr, "HIGH_CRITICAL_EXCEPTIONS")[0]
    assert (hc["state"], [(e["exception_id"], e["risk"], e["basis"]) for e in hc["evidence"]["exceptions"]]) == (
        "UNSATISFIED", [(exc, "HIGH", "STATEMENT")])
    # attributed by the statement's own dates: March shows it, February does not
    assert items(checklist(users, cid, month="2026-03"), "HIGH_CRITICAL_EXCEPTIONS")[0]["state"] == "UNSATISFIED"
    assert items(checklist(users, cid, month="2026-02"), "HIGH_CRITICAL_EXCEPTIONS")[0]["state"] == "SATISFIED"
    feb_rec = {i["account_id"]: i["state"] for i in items(checklist(users, cid, month="2026-02"), "RECONCILIATION")}
    assert feb_rec[bank] == "UNSATISFIED"
    res = step(users, cid, "RECONCILED")
    assert ("RECONCILIATION", bank, "BLOCKED") in [(i["item"], i.get("account_id"), i["state"]) for i in res["items"]]
    # nothing was recorded by a refused step
    assert super_sql("SELECT count(*) FROM tfai_year_status WHERE company_id = %s", [cid]) == [(1,)]
    assert checklist(users, cid)["year_status"] == "INTAKE_COMPLETE"


# ---------------------------------------------------------------- CLS-001 step back, history, immutability
@pytest.mark.req("CLS-001")
def test_a_step_back_needs_a_reason_and_the_history_keeps_every_transition_unchanged(users):
    w = world(users, [account(str(uuid.uuid4()))])
    cid = w["cid"]
    record(users, cid, ["OPEN", "INTAKE_COMPLETE", "RECONCILED"])
    assert step(users, cid, "RECONCILED") == {"ok": True, "period": "FY2026-12-31", "year_status": "RECONCILED",
                                              "outcome": "UNCHANGED"}
    for reason in (None, "", "no", "x" * 401, 12):
        kw = {} if reason is None else {"reason": reason}
        res = step(users, cid, "INTAKE_COMPLETE", **kw)
        assert (res["ok"], res["code"], res.get("field")) == (False, "E-INPUT-REASON", "reason"), reason
    back = step(users, cid, "INTAKE_COMPLETE", reason="Synthetic: a March statement was replaced")
    assert (back["ok"], back["outcome"], back["from_state"], back["to_state"], back["direction"]) == (
        True, "RECORDED", "RECONCILED", "INTAKE_COMPLETE", "BACK")
    back2 = step(users, cid, "OPEN", reason="Synthetic: the year is read again")
    assert (back2["direction"], back2["year_status"]) == ("BACK", "OPEN")
    # a reason goes with a step back only
    res = step(users, cid, "INTAKE_COMPLETE", reason="Synthetic: forward")
    assert (res["ok"], res["code"], res.get("field")) == (False, "E-INPUT", "reason")
    hist = checklist(users, cid)["history"]
    assert [(h["from_state"], h["to_state"], h["direction"], h["reason"]) for h in hist] == [
        ("OPEN", "INTAKE_COMPLETE", "FORWARD", None), ("INTAKE_COMPLETE", "RECONCILED", "FORWARD", None),
        ("RECONCILED", "INTAKE_COMPLETE", "BACK", "Synthetic: a March statement was replaced"),
        ("INTAKE_COMPLETE", "OPEN", "BACK", "Synthetic: the year is read again")]
    assert hist[2]["checklist_sha256"] == back["checklist_sha256"]
    # the checklist of a step back is the one in force, kept with it
    kept = super_sql("SELECT checklist, checklist_sha256 FROM tfai_year_status WHERE id = %s", [back["transition_id"]])[0]
    assert [i["item"] for i in kept[0]] == YEAR_ITEMS[:2] + YEAR_ITEMS[3:]
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'YEAR_STATUS_CHANGED'",
                     [cid]) == [(4,)]
    # every transition stays as recorded
    for sql in ("UPDATE tfai_year_status SET reason = 'Synthetic: other' WHERE company_id = %s",
                "DELETE FROM tfai_year_status WHERE company_id = %s"):
        e = sql_error(sql, [cid])
        assert str(e.diag.message_primary) == "E-IMMUTABLE", sql
    # a step back without a reason, a forward step with one or a step out of FINALIZED cannot be stored at all
    per = super_sql("SELECT id FROM tfai_fiscal_period WHERE company_id = %s AND label = 'FY2026-12-31'", [cid])[0][0]
    uid = users["u"]["OWNER-A"].pk
    for frm, to, dirn, reason in (("RECONCILED", "OPEN", "BACK", None), ("OPEN", "INTAKE_COMPLETE", "FORWARD", "x" * 5),
                                  ("FINALIZED", "OPEN", "BACK", "Synthetic: undo"), ("OPEN", "OPEN", "FORWARD", None)):
        e = sql_error("INSERT INTO tfai_year_status (company_id, period_id, from_state, to_state, direction, reason, "
                      "checklist, checklist_sha256, recorded_by_id, recorded_at) "
                      "VALUES (%s, %s, %s, %s, %s, %s, '[]', %s, %s, now())",
                      [cid, per, frm, to, dirn, reason, "0" * 64, uid])
        assert e.sqlstate == "23514", (frm, to)


# ---------------------------------------------------------------- CLS-001 FINALIZED locks the period
@pytest.mark.req("CLS-001")
@pytest.mark.req("TAX-002")
def test_finalized_locks_the_period_and_is_never_left(users):
    w = world(users, [account(str(uuid.uuid4()))])
    cid = w["cid"]
    record(users, cid, ["OPEN", "INTAKE_COMPLETE", "RECONCILED", "CPA_PACKAGE_READY", "FINALIZED"])
    per = super_sql("SELECT status, finalized_at IS NOT NULL FROM tfai_fiscal_period WHERE company_id = %s "
                    "AND label = 'FY2026-12-31'", [cid])
    assert per == [("FINALIZED", True)]
    e = sql_error("SELECT tfai_fiscal_period_writable(%s, '2026-07-01')", [cid])
    assert str(e.diag.message_primary) == "E-PERIOD-FINALIZED"
    for to in ("OPEN", "CPA_PACKAGE_READY", "FINALIZED"):
        res = step(users, cid, to, reason="Synthetic: reopen the year")
        assert (res["ok"], res["code"]) == (False, "E-PERIOD-FINALIZED"), to
    yr = checklist(users, cid)
    assert (yr["year_status"], yr["transitions"], len(yr["history"])) == ("FINALIZED", [], 4)
    # a year filed before the product (FINALIZED in the settings) reads FINALIZED too, with no transition of its own
    y25 = checklist(users, cid, period_date="2025-06-15")
    assert (y25["year_status"], y25["history"], y25["transitions"]) == ("FINALIZED", [], [])
    # accepting the same settings again keeps the period FINALIZED and says so
    acc = super_sql("SELECT content FROM tfai_settings_version WHERE company_id = %s AND state = 'ACCEPTED'", [cid])[0][0]
    accept(users["u"]["OWNER-A"], cid, dict(acc, profile=dict(acc["profile"], **{"F-011": "Synthetic Operating Name"})))
    assert super_sql("SELECT status FROM tfai_fiscal_period WHERE company_id = %s AND label = 'FY2026-12-31'",
                     [cid]) == [("FINALIZED",)]


# ---------------------------------------------------------------- OPS-015 reversible while no history
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_transition_exists(tmp_path_factory, bootstrapped):
    t = Inst("wp04e", tmp_path_factory.mktemp("wp04e-reverse")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname = 'tfai_year_status'), "
                     "(SELECT count(*) FROM tfai_tool WHERE name IN ('close_checklist', 'year_status_transition')), "
                     "(SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text = 'tfai_year_status') "
                     "+ (SELECT count(*) FROM pg_class WHERE relname IN ('tfai_user_decision', "
                     "'tfai_user_decision_tool')), "
                     "position('''items''' IN pg_get_functiondef('public.tfai_refusal_detail(text)'::regprocedure)) > 0")[0]

    assert state() == ("58", 1, 2, 3, True)
    res = t.manage("migrate", "--database", "operator", "banking", "0006_wp04_reference", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("20", 0, 0, 0, False)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("58", 1, 2, 3, True)
    # with a transition kept, the reverse is refused and nothing changes
    pw = tmp_path_factory.mktemp("wp04e-pw") / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    t.manage("tfai_bootstrap", "--email", synth_email("first-wp04e"), "--password-file", str(pw))
    owner = t.user("owner-e")
    t.manage("tfai_entitlement", "--email", owner["email"], "--grant", "COMPANY_CREATE")
    cid = t.ok(owner, "company_create", legal_name="CO-E Synthetic")["company_id"]
    uuid.UUID(cid)  # a synthetic row of history (foreign keys off): the reverse only asks whether one exists
    t.sql("BEGIN; SET LOCAL session_replication_role = replica; "
          "INSERT INTO tfai_year_status (company_id, period_id, from_state, to_state, direction, checklist, "
          f"checklist_sha256, recorded_by_id, recorded_at) VALUES ('{cid}', '{uuid.uuid4()}', 'OPEN', "
          f"'INTAKE_COMPLETE', 'FORWARD', '[]', '{'0' * 64}', (SELECT min(id) FROM auth_user), now()); COMMIT")
    res = t.manage("migrate", "--database", "operator", "banking", "0006_wp04_reference", check=False)
    assert res.returncode != 0 and "E-YEAR-STATUS-HISTORY" in res.stdout + res.stderr
    assert state() == ("21", 1, 2, 3, True)  # the later increment G migration (no history of its own) was reversed first
    assert t.sql("SELECT count(*) FROM tfai_year_status") == [(1,)]
