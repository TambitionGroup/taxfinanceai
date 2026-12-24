"""WP-04 increment G: AT-057 in builder form, and a corrected statement as a new source version (FSD 1.0 Part B FU-5,
FU-16; YIN-001, YIN-002, YIN-003, YIN-005, YIN-009, YIN-010, SET-011, LED-003, CLS-001, TAX-002; TFAI-DEC-R1B-001).

AT-057 (Yearly-Intake coverage, opening comparison and year close across a non-calendar fiscal year) in builder
form: one user with two client companies of different year ends. Company JM has a June-to-May year with a short first
year (2025-09-15 to 2026-05-31), two bank accounts and a card: a missing month, a duplicate statement, an overlap,
months marked NOT_APPLICABLE with a reason, a rerun that finds no new facts, statements attributed to the year of
their own dates. Company DEC has a calendar year, a filed 2025 and an opening difference that keeps 2026 from being
finalized. Each company's knowledge is its own. The full scenario is executed for acceptance only at the end of R1b
part 1 (WP-05 and WP-06 deliver the reconciliation and ledger items that keep the year open here); this module is
builder evidence, not the scenario passing.

The corrected statement (YIN-003, YIN-001): a year processed once, one approved result on a value read from a PDF
statement; the user replaces the statement with a corrected file of the same name. The corrected file is one new
version of the source (identity CHANGED); its reading supersedes the earlier one; only the results that rest on the
replaced values become STALE; the approved result is not changed (its version stays, it needs the user's confirmation
again); a second rerun adds no source, fact or proposal. Synthetic data only."""
import hashlib
import json
import uuid

import pytest

from . import coa_seed
from .b19_world import BANK_MAP, Books, Inst
from .conftest import super_sql, synth_email
from .mcp import call, code, dok, ok
from .test_h1_sources import register
from .test_wp01_settings import account, fiscal, full, new_company, users  # noqa: F401
from .test_wp03_dependency import activate_template, decide, draft, state, val
from .test_wp04_coverage import card, gap_exceptions, kind_row, report, run_and_close, slots, statement
from .test_wp04_periods import JM_2027, JM_FIRST, accept
from .test_wp04_reference import set011
from .test_wp04_year_status import checklist, items, record, step

JM_MONTHS = [("2025-09-15", "2025-09-30"), ("2025-10-01", "2025-10-31"), ("2025-11-01", "2025-11-30"),
             ("2025-12-01", "2025-12-31"), ("2026-01-01", "2026-01-31"), ("2026-02-01", "2026-02-28"),
             ("2026-03-01", "2026-03-31"), ("2026-04-01", "2026-04-30"), ("2026-05-01", "2026-05-31")]


def jm_company(fx, accounts):
    """A June-to-May company: the short first year 2025-09-15 to 2026-05-31 and the year to 2027-05-31."""
    u = fx["u"]
    cid = new_company(fx)
    accept(u["OWNER-A"], cid, full(fx, cid, fiscal=fiscal((JM_FIRST, JM_2027), fye=(5, 31), first=2026),
                                   accounts=accounts))
    smap = ok(u["OWNER-A"], "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"cid": cid, "map": smap, "bal": {}}


def chained(fx, w, acct, start, end):
    """A statement whose opening balance is the closing balance of the account's previous one."""
    opening = w["bal"].get(acct, 1_000_000)
    src = statement(fx, w, acct, start, end, opening=opening)
    w["bal"][acct] = opening - 12000
    return src


def card_statement(fx, w, acct, start, end):
    """A card statement: a purchase of 120.00 raises the balance owed; balances chain."""
    u = fx["u"]
    opening = w["bal"].get(acct, 50_000)
    csv = f"date,description,amount,ref\n{start},Synthetic card purchase {uuid.uuid4().hex[:6]},-120.00,\n"
    src = register(u["USER-A"], w["cid"], csv.encode(), f"cc-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    ok(u["USER-A"], "statement_import", company_id=w["cid"], source_id=src, account_id=acct, mapping_id=w["map"],
       period_start=start, period_end=end, opening=f"{opening / 100:.2f}", closing=f"{(opening + 12000) / 100:.2f}")
    w["bal"][acct] = opening + 12000
    return src


# ---------------------------------------------------------------- AT-057 builder form
@pytest.mark.req("YIN-002")
@pytest.mark.req("YIN-009")
@pytest.mark.req("YIN-010")
@pytest.mark.req("YIN-005")
@pytest.mark.req("TAX-002")
@pytest.mark.req("CLS-001")
def test_at057_a_june_to_may_company_with_a_short_first_year_two_bank_accounts_and_a_card(users):
    u = users["u"]
    bank1, bank2, visa = str(uuid.uuid4()), str(uuid.uuid4()), str(uuid.uuid4())
    w = jm_company(users, [dict(account(bank1), **{"F-065": "2025-09-15", "F-066": "10000.00"}),
                           dict(account(bank2, "5555", "Savings"), **{"F-065": "2025-09-15", "F-066": "10000.00"}),
                           dict(card(visa), **{"F-065": "2025-10-01", "F-066": "500.00"})])
    cid = w["cid"]
    periods = ok(u["OWNER-A"], "fiscal_period_list", company_id=cid)["periods"]
    assert [(p["label"], p["start"], p["end"], p["kind"]) for p in periods] == [
        ("FY2026-05-31", "2025-09-15", "2026-05-31", "SHORT"), ("FY2027-05-31", "2026-06-01", "2027-05-31", "REGULAR")]
    # bank 1: January is missing, November arrives twice (a second file of the same statement)
    for s, e in JM_MONTHS:
        if s == "2026-01-01":
            continue
        chained(users, w, bank1, s, e)
        if s == "2025-11-01":
            statement(users, w, bank1, s, e, opening=w["bal"][bank1] + 12000)
    # bank 2: February in two statements that overlap; the account closed at the end of March
    for s, e in JM_MONTHS[:7]:
        if s == "2026-02-01":
            chained(users, w, bank2, s, "2026-02-20")
            chained(users, w, bank2, "2026-02-15", e)
        else:
            chained(users, w, bank2, s, e)
    # the card: from its first month (October) to May
    for s, e in JM_MONTHS[1:]:
        card_statement(users, w, visa, s, e)
    # the user marks bank 2's April and May NOT_APPLICABLE, with the reason
    for s in ("2026-04-01", "2026-05-01"):
        mark = {"company_id": cid, "period_date": "2026-03-15", "kind": "STATEMENT", "account_id": bank2,
                "slot_start": s}
        assert code(u["OWNER-A"], "expected_document_mark", **mark) == "E-INPUT"  # no reason, no mark
        m = dok(u["OWNER-A"], "expected_document_mark", **mark, reason="Savings account closed on 2026-03-31")
        assert (m["slot"]["state"], m["slot"]["mark"]["reason"]) == ("NOT_APPLICABLE",
                                                                     "Savings account closed on 2026-03-31")
    rep = report(users, cid, period_date="2026-03-15")
    assert (rep["period"]["label"], rep["period"]["status"]) == ("FY2026-05-31", "OPEN")
    s1 = {s["slot_start"]: s for s in slots(rep, acct=bank1)}
    assert [(s["slot_start"], s["slot_end"]) for s in slots(rep, acct=bank1)] == JM_MONTHS  # from the baseline date
    assert (s1["2026-01-01"]["state"], s1["2025-11-01"]["state"], len(s1["2025-11-01"]["documents"])) == (
        "MISSING", "DUPLICATE", 2)
    assert all(s1[d]["state"] == "RECEIVED" for d in s1 if d not in ("2026-01-01", "2025-11-01"))
    s2 = {s["slot_start"]: s["state"] for s in slots(rep, acct=bank2)}
    assert (s2["2026-02-01"], s2["2026-04-01"], s2["2026-05-01"]) == ("OVERLAP", "NOT_APPLICABLE", "NOT_APPLICABLE")
    assert [s["slot_start"] for s in slots(rep, acct=visa)] == [s for s, _ in JM_MONTHS[1:]]
    assert {s["state"] for s in slots(rep, acct=visa)} == {"RECEIVED"}
    # YIN-005: the pipeline counts of the short year
    pipe = rep["pipeline"]
    assert (pipe["documents_received"], pipe["statements_expected"], pipe["statements_complete"],
            pipe["extractions_confirmed"]) == (25, 26, 23, 24)  # the second February statement is not validated:
    # an overlap breaks the chain of balances (its opening is not January's closing), a HIGH CONTINUITY_GAP
    cg = super_sql("SELECT s.period_start::text FROM tfai_exception e JOIN tfai_statement s ON s.id = e.subject_id "
                   "WHERE e.company_id = %s AND e.code = 'CONTINUITY_GAP' AND e.status = 'OPEN'", [cid])
    assert cg == [("2026-02-15",)]
    # the run: one gap exception per gap, the five ledger exports of the designated ledger included (the trial
    # balance; GL detail, aging and chart of accounts since WP-06 A); the marked months none
    first = run_and_close(users, cid, date="2026-03-15")
    gaps = sorted((g[1], g[2].get("account_id", ""), g[2]["period_from"]) for g in gap_exceptions(cid))
    assert gaps == sorted([("DOCUMENT_MISSING", bank1, "2026-01-01"), ("DOCUMENT_DUPLICATE", bank1, "2025-11-01"),
                           ("DOCUMENT_OVERLAP", bank2, "2026-02-01")] + [("DOCUMENT_MISSING", "", "2025-09-15")] * 5)
    assert first["coverage"]["gaps"] == 8
    # YIN-010: the rerun finds no new facts and raises nothing again
    before = super_sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = %s), "
                       "(SELECT count(*) FROM tfai_txn_line WHERE company_id = %s), "
                       "(SELECT count(*) FROM tfai_exception WHERE company_id = %s)", [cid] * 3)
    rerun = ok(u["OWNER-A"], "intake_run_start", company_id=cid, mode="RE_INTAKE", period_date="2026-03-15")
    again = ok(u["OWNER-A"], "intake_run_close", company_id=cid, run_id=rerun["run_id"])
    assert again["against_run"]["no_new_facts"] is True and again["against_run"]["new_documents"] == []
    assert again["counts"] == first["counts"]
    assert super_sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = %s), "
                     "(SELECT count(*) FROM tfai_txn_line WHERE company_id = %s), "
                     "(SELECT count(*) FROM tfai_exception WHERE company_id = %s)", [cid] * 3) == before
    # CLS-001: the short year's checklist; the first year has no opening baseline to compare
    yr = checklist(users, cid, period_date="2026-03-15")
    assert (yr["period"]["label"], yr["from"], yr["to"]) == ("FY2026-05-31", "2025-09-15", "2026-05-31")
    by = {i["item"]: i for i in yr["items"] if i["item"] != "RECONCILIATION"}
    assert (by["OPENING_BASELINE"]["state"], by["OPENING_BASELINE"]["detail"]) == ("NOT_APPLICABLE", "FIRST_PERIOD")
    assert (by["COVERAGE"]["state"], by["COVERAGE"]["detail"]) == ("UNSATISFIED", "GAPS")
    assert sorted((g["account_id"], g["slot_start"], g["state"]) for g in by["COVERAGE"]["evidence"]["gaps"]
                  if g["kind"] == "STATEMENT") == sorted([(bank1, "2025-11-01", "DUPLICATE"),
                                                          (bank1, "2026-01-01", "MISSING"),
                                                          (bank2, "2026-02-01", "OVERLAP")])
    assert sorted(i["account_id"] for i in items(yr, "RECONCILIATION")) == sorted([bank1, bank2, visa])
    assert [t["allowed"] for t in yr["transitions"]] == [False, False, False, False]
    jan = checklist(users, cid, period_date="2026-03-15", month="2026-01")
    assert [(g["account_id"], g["state"]) for g in jan["items"][0]["evidence"]["gaps"]] == [(bank1, "MISSING")]
    # TAX-002: a run of the next year with an earlier window registers the spring statements and attributes them to
    # the short year by their own dates; June belongs to the year to 2027-05-31
    june = chained(users, w, bank1, "2026-06-01", "2026-06-30")
    nxt = ok(u["OWNER-A"], "intake_run_start", company_id=cid, mode="CURRENT_YEAR", period_date="2026-06-15",
             retrieve_from="2026-05-01")
    att = {d["source_id"]: (d["attribution"], d["period"]) for d in nxt["documents"]}
    assert att[june] == ("THIS_PERIOD", "FY2027-05-31")
    assert sorted(set(att.values())) == [("EARLIER_PERIOD", "FY2026-05-31"), ("THIS_PERIOD", "FY2027-05-31")]
    assert sum(1 for a in att.values() if a[0] == "EARLIER_PERIOD") == 2  # May of bank 1 and of the card; bank 2 closed in March
    # the next year's opening baseline compares with the short year, which is not filed
    nyr = checklist(users, cid, period_date="2026-06-15")
    ob = items(nyr, "OPENING_BASELINE")[0]
    assert (ob["state"], ob["evidence"]["prior_period"]) == ("UNSATISFIED", "FY2026-05-31")


@pytest.mark.req("SET-011")
@pytest.mark.req("LED-003")
@pytest.mark.req("CLS-001")
@pytest.mark.req("YIN-005")
def test_at057_a_december_company_with_an_opening_difference_is_not_finalized_and_knowledge_stays_per_company(users):
    u = users["u"]
    bank_d, bank_j = str(uuid.uuid4()), str(uuid.uuid4())
    d = set011(users, accounts=[account(bank_d, "0099", "Operating D")])  # calendar year; 2025 filed
    cid = d["cid"]
    ev = ok(u["OWNER-A"], "opening_baseline_evaluate", company_id=cid, period_date="2026-03-01")
    assert ev["summary"]["difference"] == 1 and len(ev["difference_exceptions"]) == 1
    diff = ev["difference_exceptions"][0]
    yr = checklist(users, cid)
    ob = items(yr, "OPENING_BASELINE")[0]
    assert (ob["state"], ob["detail"], ob["evidence"]["prior_period"]) == ("UNSATISFIED", "UNRESOLVED_ACCOUNTS",
                                                                          "FY2025-12-31")
    assert [(r["account_code"], r["state"], r["exception_id"]) for r in ob["evidence"]["unresolved"]
            if r["state"] == "DIFFERENCE"] == [("1200", "DIFFERENCE", diff)]
    hc = items(yr, "HIGH_CRITICAL_EXCEPTIONS")[0]
    assert hc["state"] == "UNSATISFIED" and diff in [x["exception_id"] for x in hc["evidence"]["exceptions"]]
    # the year is brought to CPA_PACKAGE_READY by the K3 record helper (WP-04 cannot reach it through the tool: the
    # items of WP-05, WP-06 and R2 are not yet available); FINALIZED is refused, naming the difference
    record(users, cid, ["OPEN", "INTAKE_COMPLETE", "RECONCILED", "CPA_PACKAGE_READY"])
    res = step(users, cid, "FINALIZED")
    assert res["ok"] is False and res["code"] == "E-CLOSE-CHECKLIST"
    named = {(i["item"], i["state"], i.get("detail")) for i in res["items"]}
    assert {("OPENING_BASELINE", "UNSATISFIED", "UNRESOLVED_ACCOUNTS"),
            ("HIGH_CRITICAL_EXCEPTIONS", "UNSATISFIED", "OPEN_EXCEPTIONS")} <= named
    assert super_sql("SELECT status FROM tfai_fiscal_period WHERE company_id = %s AND label = 'FY2026-12-31'",
                     [cid]) == [("OPEN",)]
    assert checklist(users, cid)["year_status"] == "CPA_PACKAGE_READY"
    # the filed year keeps its trial balance and is never re-evaluated
    assert code(u["OWNER-A"], "opening_baseline_evaluate", company_id=cid, period_date="2025-06-01") == \
        "E-PERIOD-FINALIZED"
    assert kind_row(report(users, cid, period_date="2025-06-01"), "TRIAL_BALANCE")["received"] == 1
    # the same user's June-to-May company: each company's knowledge is its own
    j = jm_company(users, [dict(account(bank_j, "1111", "Operating J"), **{"F-065": "2025-09-15", "F-066": "10000.00"})])
    kd = ok(u["OWNER-A"], "knowledge_regenerate", company_id=cid)
    kj = ok(u["OWNER-A"], "knowledge_regenerate", company_id=j["cid"])
    assert [a["account_id"] for a in kd["content"]["accounts"]] == [bank_d]
    assert [a["account_id"] for a in kj["content"]["accounts"]] == [bank_j]
    assert [p["label"] for p in kj["content"]["periods"]] == ["FY2026-05-31", "FY2027-05-31"]
    assert [p["label"] for p in kd["content"]["periods"]] == ["FY2025-12-31", "FY2026-12-31"]
    assert kj["content"]["expected_profile"]["FY2026-05-31"]["STATEMENT"] == 9
    assert bank_d not in json.dumps(kj) and str(cid) not in json.dumps(kj)
    assert bank_j not in json.dumps(kd) and str(j["cid"]) not in json.dumps(kd)
    # another user sees neither company
    assert call(u["OWNER-B"], "knowledge_get", company_id=cid)["ok"] is False
    assert call(u["OWNER-B"], "close_checklist", company_id=j["cid"], period_date="2026-03-15")["ok"] is False


# ---------------------------------------------------------------- YIN-003, YIN-001: a corrected statement
@pytest.fixture(scope="module")
def cw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp04-corrected")
    inst = Inst("wp04g", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp04g"), "--password-file", str(pw))
    bk = Books(inst, "GA")
    activate_template(bk)
    yield {"inst": inst, "bk": bk}


STATEMENT = [("period_start", "2026-03-01"), ("period_end", "2026-03-31"), ("opening_balance", "1000.00"),
             ("closing_balance", "1150.00"), ("line.1.date", "2026-03-05"), ("line.1.amount", "200.00"),
             ("line.1.description", "Synthetic deposit"), ("line.2.date", "2026-03-20"), ("line.2.amount", "-50.00"),
             ("line.2.description", "Synthetic fee")]


def pdf(bk, name, body):
    data = f"%PDF-1.4 synthetic statement {body}".encode()
    sid = bk.i.register(bk.usr, bk.cid, data, name, media="application/pdf")
    cp = bk.i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
                  [sid])[0][0]
    return {"source_id": sid, "copy_file_id": cp, "sha256": hashlib.sha256(data).hexdigest()}


def read(bk, src, values, supersedes=None, confirm=True):
    """A host reading of the statement; every present value confirmed by the user unless told not to."""
    i = bk.i
    body = {"company_id": bk.cid, "source_id": src["source_id"], "copy_file_id": src["copy_file_id"], "host": "claude",
            "model": "synthetic-model-1", "observed_sha256": src["sha256"], "account_last4": "4321",
            "classification": {"kind": "BANK_STATEMENT", "evidence": ["institution header", "statement period"]},
            "values": [val(k, v, 10 + n) for n, (k, v) in enumerate(values)]}
    if supersedes:
        body["supersedes_record_id"] = supersedes
    rec = i.call(bk.owner, "extraction_submit", **body)
    if rec.get("ok") is not True or not confirm:
        return rec
    res = i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                     decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                                for v in rec["values"] if v["present"]])
    assert res.get("ok") is True, res
    return rec


def ids(rec):
    return {v["key"]: v["value_id"] for v in rec["values"]}


def counts(bk):
    return bk.i.sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = %s), "
                    "(SELECT count(*) FROM tfai_extraction_record WHERE company_id = %s), "
                    "(SELECT count(*) FROM tfai_extracted_value WHERE company_id = %s), "
                    "(SELECT count(*) FROM tfai_proposal WHERE company_id = %s), "
                    "(SELECT count(*) FROM tfai_proposal_version WHERE company_id = %s)", [bk.cid] * 5)[0]


@pytest.mark.req("YIN-003")
@pytest.mark.req("YIN-001")
def test_a_corrected_statement_is_a_new_source_version_and_only_its_dependents_become_stale(cw):
    bk, i = cw["bk"], cw["inst"]
    name = f"stmt-2026-03-{uuid.uuid4().hex[:6]}.pdf"
    v1 = pdf(bk, name, "first issue " + uuid.uuid4().hex)
    r1 = read(bk, v1, STATEMENT)
    other = read(bk, pdf(bk, f"stmt-other-{uuid.uuid4().hex[:6]}.pdf", uuid.uuid4().hex), STATEMENT)
    # one approved result on the statement and one on another document; the year is processed once
    p1 = draft(bk, ids(r1)["line.1.amount"])
    a1 = i.ok(bk.owner, "proposal_decide", company_id=bk.cid, proposal_id=p1["proposal_id"],
              lock_version=p1["lock_version"], version_no=p1["version_no"], content_sha256=p1["content_sha256"],
              decision="APPROVE")
    p2 = draft(bk, ids(other)["line.1.amount"])
    assert decide(bk, p2)["status"] == "APPROVED_PENDING_POSTING"
    run = i.ok(bk.owner, "intake_run_start", company_id=bk.cid, mode="CURRENT_YEAR", period_date="2026-03-15")
    i.ok(bk.owner, "intake_run_close", company_id=bk.cid, run_id=run["run_id"])
    # the corrected file, under the same name: one new version of the source; the first file is kept unchanged
    before = counts(bk)
    v2 = pdf(bk, name, "corrected issue " + uuid.uuid4().hex)
    assert i.sql("SELECT identity_state, related_source_id::text FROM tfai_source_record WHERE id = %s",
                 [v2["source_id"]]) == [("CHANGED", v1["source_id"])]
    assert counts(bk)[0] == before[0] + 1
    rerun = i.ok(bk.owner, "intake_run_start", company_id=bk.cid, mode="RE_INTAKE", period_date="2026-03-15")
    corrected = [(k, {"line.1.amount": "210.00", "closing_balance": "1160.00"}.get(k, v)) for k, v in STATEMENT]
    # a reading of a source that is not a version of the first is not a correction of it
    stray = pdf(bk, f"stmt-stray-{uuid.uuid4().hex[:6]}.pdf", uuid.uuid4().hex)
    assert read(bk, stray, corrected, supersedes=r1["record_id"])["code"] == "E-NOT-FOUND"
    r2 = read(bk, v2, corrected, supersedes=r1["record_id"])
    assert r2["outcome"] == "RECORDED"
    closed = i.ok(bk.owner, "intake_run_close", company_id=bk.cid, run_id=rerun["run_id"])
    assert closed["against_run"]["no_new_facts"] is False
    assert [x["source_id"] if isinstance(x, dict) else x for x in closed["against_run"]["new_documents"]] == [
        v2["source_id"]]
    # the first reading and its values are SUPERSEDED and kept as read
    assert i.sql("SELECT state FROM tfai_extraction_record WHERE id = %s", [r1["record_id"]]) == [("SUPERSEDED",)]
    assert i.sql("SELECT value, state FROM tfai_extracted_value WHERE id = %s", [ids(r1)["line.1.amount"]]) == [
        ("200.00", "SUPERSEDED")]
    assert i.sql("SELECT supersedes_id::text FROM tfai_extraction_record WHERE id = %s", [r2["record_id"]]) == [
        (r1["record_id"],)]
    # only the result that rests on the replaced value is STALE; the approved version is not changed: it needs the
    # user's confirmation again, its content and hash as they were
    assert state(bk, "PROPOSAL", p1["proposal_id"]) == "STALE"
    assert state(bk, "PROPOSAL", p2["proposal_id"]) == "CURRENT"
    assert i.sql("SELECT status, current_version_no FROM tfai_proposal WHERE id = %s", [p1["proposal_id"]]) == [
        ("PENDING_APPROVAL", a1["version_no"])]
    assert i.sql("SELECT content_sha256 FROM tfai_proposal_version WHERE proposal_id = %s AND version_no = %s",
                 [p1["proposal_id"], a1["version_no"]]) == [(p1["content_sha256"],)]
    assert i.sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s AND decision = 'APPROVE'",
                 [p1["proposal_id"]]) == [("DEPENDENCY_CHANGED",)]
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [p2["proposal_id"]]) == [("APPROVED_PENDING_POSTING",)]
    # a reading already superseded cannot be superseded again
    assert read(bk, v2, STATEMENT, supersedes=r1["record_id"])["code"] == "E-EXTRACT-SUPERSEDED"
    # a second rerun of the same year: no new source, fact or proposal
    mid = counts(bk)
    again = i.ok(bk.owner, "intake_run_start", company_id=bk.cid, mode="RE_INTAKE", period_date="2026-03-15")
    res = i.ok(bk.owner, "intake_run_close", company_id=bk.cid, run_id=again["run_id"])
    assert res["against_run"]["no_new_facts"] is True and res["against_run"]["new_documents"] == []
    assert counts(bk) == mid


@pytest.mark.req("YIN-003")
def test_a_corrected_version_that_passes_resolves_the_balance_mismatch_of_the_version_it_replaces(cw):
    bk, i = cw["bk"], cw["inst"]
    name = f"stmt-2026-04-{uuid.uuid4().hex[:6]}.pdf"
    v1 = pdf(bk, name, "misprinted " + uuid.uuid4().hex)
    wrong = [(k, {"closing_balance": "1100.00"}.get(k, v)) for k, v in STATEMENT]
    r1 = read(bk, v1, wrong, confirm=False)
    exc = i.sql("SELECT id::text, status FROM tfai_exception WHERE company_id = %s AND code = 'BALANCE_MISMATCH' "
                "AND subject_id = %s", [bk.cid, v1["source_id"]])
    assert [e[1] for e in exc] == ["OPEN"]
    v2 = pdf(bk, name, "reissued " + uuid.uuid4().hex)
    read(bk, v2, STATEMENT, supersedes=r1["record_id"], confirm=False)
    assert i.sql("SELECT status, resolution_reason FROM tfai_exception WHERE id = %s", [exc[0][0]]) == [
        ("RESOLVED", "SUPERSEDED_BY_PASSING_EXTRACTION")]
    # the first file and its reading stay, the reading SUPERSEDED
    assert i.sql("SELECT state FROM tfai_extraction_record WHERE id = %s", [r1["record_id"]]) == [("SUPERSEDED",)]
    assert i.sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [v1["source_id"]]) == [("VERIFIED",)]


@pytest.mark.req("OPS-015")
def test_the_source_version_migration_is_reversible(cw):
    t = cw["inst"]

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "position('WP-04 G' IN pg_get_functiondef('public.tfai_extraction_submit_do(uuid,bigint,jsonb)'"
                     "::regprocedure)) > 0, "
                     "position('WP-04 G' IN pg_get_functiondef('public.tfai_extraction_statement_check()'"
                     "::regprocedure)) > 0")[0]

    assert state() == ("57", True, True)
    coa_seed.remove_seeded(t.super_url())  # test only: the harness's charts, so the reverse reaches WP-04
    res = t.manage("migrate", "--database", "operator", "banking", "0007_wp04_year_status", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("21", False, False)
    # the recorded supersessions are kept
    assert t.sql("SELECT count(*) FROM tfai_extraction_record WHERE state = 'SUPERSEDED'")[0][0] >= 2
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("57", True, True)
