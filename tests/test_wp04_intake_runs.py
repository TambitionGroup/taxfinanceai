"""WP-04 increment B, K3: Yearly-Intake runs (FSD 1.0 Part B FU-5, FU-16; YIN-001, YIN-003, YIN-010;
TFAI-DEC-R1B-001).

A run covers one fiscal period of a company, in one of four modes, over a retrieval window that may start before the
period. Each document in the window is attributed by its own date (increment A); the run reports the counts YIN-001
names and the domains R1 does not deliver. A second reading of a source is a no-op with the same values and
E-FACT-CONFLICT with different ones. Synthetic data only."""
import hashlib
import uuid

import pytest

from .b19_world import BANK_MAP
from .conftest import super_sql
from .mcp import call, code, ok, settle
from .test_h1_sources import register
from .test_wp01_settings import Y2025, Y2026, fiscal, full, new_company, users  # noqa: F401
from .test_wp04_periods import accept, sql_error


def company_with_account(fx):
    """A company with 2025 (FINALIZED) and 2026 (OPEN) periods, one bank account and its statement mapping."""
    u = fx["u"]
    a = new_company(fx)
    accept(u["OWNER-A"], a, full(fx, a))
    acct = settle(u["OWNER-A"], "account_register", company_id=a, kind="BANK", currency="CAD",
                  institution="Synthetic Bank", display_name="Chequing", identifier="4321")["account_id"]
    smap = ok(u["OWNER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"cid": a, "acct": acct, "map": smap, "balance": 1_000_000}


def statement(fx, co, start, end, day):
    """One monthly statement whose balances chain with the previous one (no CONTINUITY_GAP)."""
    u = fx["u"]
    csv = f"date,description,amount,ref\n{day},Synthetic purchase {uuid.uuid4().hex[:6]},-120.00,\n".encode()
    src = register(u["USER-A"], co["cid"], csv, f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    opening = co["balance"]
    co["balance"] = opening - 12000
    ok(u["USER-A"], "statement_import", company_id=co["cid"], source_id=src, account_id=co["acct"],
       mapping_id=co["map"], period_start=start, period_end=end, opening=f"{opening / 100:.2f}",
       closing=f"{co['balance'] / 100:.2f}")
    return src


MONTHS_2025 = [("2025-09-01", "2025-09-30"), ("2025-10-01", "2025-10-31"), ("2025-11-01", "2025-11-30"),
               ("2025-12-01", "2025-12-31")]
MONTHS_2026 = [("2026-01-01", "2026-01-31"), ("2026-02-01", "2026-02-28")]


def start(who, cid, **kw):
    return ok(who, "intake_run_start", company_id=cid, **kw)


# ---------------------------------------------------------------- YIN-001
@pytest.mark.req("YIN-001")
def test_a_run_needs_a_designated_fiscal_period_and_a_mode_that_fits_it(users):
    u = users["u"]
    a = new_company(users)
    # no accepted settings, so no period: refused
    res = call(u["OWNER-A"], "intake_run_start", company_id=a, mode="CURRENT_YEAR", period_date="2026-03-01")
    assert (res["ok"], res["code"]) == (False, "E-PERIOD-NONE"), res
    accept(u["OWNER-A"], a, full(users, a))
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="CURRENT_YEAR") == "E-PERIOD-NONE"
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="YEARLY", period_date="2026-03-01") == "E-INPUT"
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="CURRENT_YEAR",
                period_date="2026-02-30") == "E-INPUT"
    # CURRENT_YEAR and INCREMENTAL need an OPEN period; HISTORICAL_FILED a period that has ended
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="CURRENT_YEAR",
                period_date="2025-06-01") == "E-PERIOD-FINALIZED"
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="HISTORICAL_FILED",
                period_date="2099-06-01") == "E-PERIOD-NONE"
    res = call(u["OWNER-A"], "intake_run_start", company_id=a, mode="RE_INTAKE", period_date="2025-06-01")
    assert res["code"] == "E-INTAKE-MODE", res  # nothing to repeat yet
    # a window that does not meet the period is refused
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="CURRENT_YEAR", period_date="2026-03-01",
                retrieve_from="2027-02-01", retrieve_to="2027-03-01") == "E-INPUT-WINDOW"
    hist = start(u["OWNER-A"], a, mode="HISTORICAL_FILED", period_date="2025-06-01")
    assert (hist["period"], hist["mode"], hist["state"], hist["coalesced"]) == ("FY2025-12-31", "HISTORICAL_FILED",
                                                                                "OPEN", False)
    assert hist["request_id"] is None  # no agent bound: the run reads what is registered
    # the same start again joins the open run; another mode while it is open is refused
    again = start(u["OWNER-A"], a, mode="HISTORICAL_FILED", period_date="2025-01-01")
    assert (again["run_id"], again["coalesced"]) == (hist["run_id"], True)
    assert code(u["OWNER-A"], "intake_run_start", company_id=a, mode="RE_INTAKE",
                period_date="2025-01-01") == "E-INTAKE-RUN-OPEN"
    # domains outside R1 are never complete; payroll is delivered with WP-14
    caps = hist["capabilities"]
    assert caps["GST_HST_RETURNS"] == caps["T2_COMPUTATION"] == "INCOMPLETE_CAPABILITY_NOT_DELIVERED" and caps["PAYROLL"] == "DELIVERED"
    assert caps["BANK_AND_CARD_STATEMENTS"] == "DELIVERED" and hist["complete"] is False
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'INTAKE_RUN_STARTED'",
                     [a]) == [(1,)]


# ---------------------------------------------------------------- REL-R1-KI-001
@pytest.mark.req("YIN-001")
def test_a_historical_run_waits_until_the_year_has_ended_in_ontario(users):
    u = users["u"]
    a = new_company(users)
    accept(u["OWNER-A"], a, full(users, a))
    begin = "SELECT tfai_intake_run_start_do(%s, %s, '{\"mode\": \"HISTORICAL_FILED\", \"period_date\": \"2025-06-01\"}')"
    try:
        # 21:00 and 23:59 on December 31 in Ontario, already January 1 in UTC: FY2025 has not ended
        for clock in ("2026-01-01T02:00:00Z", "2026-01-01T04:59:59Z"):
            super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE "
                      "SET at = EXCLUDED.at", [clock])
            err = sql_error(begin, [a, u["OWNER-A"].pk])
            assert "E-INTAKE-MODE" in str(err) and "PERIOD_NOT_ENDED" in str(err.diag.message_detail), clock
        super_sql("UPDATE tfai_clock_override SET at = '2026-01-01T05:00:00Z'")
        run = super_sql(begin, [a, u["OWNER-A"].pk])[0][0]
        assert (run["period"], run["mode"], run["state"]) == ("FY2025-12-31", "HISTORICAL_FILED", "OPEN")
    finally:
        super_sql("DELETE FROM tfai_clock_override")


@pytest.mark.req("YIN-001")
@pytest.mark.req("YIN-009")
def test_a_historical_run_of_a_june_year_end_waits_for_ontario_midnight_in_daylight_time(users):
    """REL-R1-CHK-001: the same boundary in summer, when Ontario midnight is 04:00 UTC."""
    u = users["u"]
    a = new_company(users)
    fy2025 = {"F-052": "2024-07-01", "F-053": "2025-06-30", "F-054": "REGULAR", "F-056": "FINALIZED"}
    fy2026 = {"F-052": "2025-07-01", "F-053": "2026-06-30", "F-054": "REGULAR", "F-056": "OPEN"}
    accept(u["OWNER-A"], a, full(users, a, fiscal=fiscal(periods=(fy2025, fy2026), fye=(6, 30))))
    begin = "SELECT tfai_intake_run_start_do(%s, %s, '{\"mode\": \"HISTORICAL_FILED\", \"period_date\": \"2025-06-01\"}')"
    try:
        # 22:00 and 23:59:59 on June 30 in Ontario, already July 1 in UTC: FY2025 has not ended
        for clock in ("2025-07-01T02:00:00Z", "2025-07-01T03:59:59Z"):
            super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE "
                      "SET at = EXCLUDED.at", [clock])
            err = sql_error(begin, [a, u["OWNER-A"].pk])
            assert "E-INTAKE-MODE" in str(err) and "PERIOD_NOT_ENDED" in str(err.diag.message_detail), clock
        super_sql("UPDATE tfai_clock_override SET at = '2025-07-01T04:00:00Z'")
        run = super_sql(begin, [a, u["OWNER-A"].pk])[0][0]
        assert (run["period"], run["mode"], run["state"]) == ("FY2025-06-30", "HISTORICAL_FILED", "OPEN")
    finally:
        super_sql("DELETE FROM tfai_clock_override")


# ---------------------------------------------------------------- YIN-010, YIN-001 counts
@pytest.mark.req("YIN-010")
@pytest.mark.req("YIN-001")
def test_a_window_four_months_early_registers_prior_items_and_attributes_them_to_the_prior_year(users):
    u = users["u"]
    co = company_with_account(users)
    early = [statement(users, co, s, e, s[:8] + "15") for s, e in MONTHS_2025]
    current = [statement(users, co, s, e, s[:8] + "15") for s, e in MONTHS_2026]
    run = start(u["OWNER-A"], co["cid"], mode="CURRENT_YEAR", period_date="2026-01-15", retrieve_from="2025-09-01")
    assert (run["retrieve_from"], run["retrieve_to"], run["period"]) == ("2025-09-01", "2026-12-31", "FY2026-12-31")
    by_src = {d["source_id"]: d for d in run["documents"]}
    assert set(by_src) == set(early + current)
    for s in early:  # registered, attributed to the prior year by the statement's own period, never to 2026
        assert (by_src[s]["attribution"], by_src[s]["period"], by_src[s]["basis"]) == ("EARLIER_PERIOD",
                                                                                      "FY2025-12-31",
                                                                                      "STATEMENT_PERIOD")
    for s in current:
        assert (by_src[s]["attribution"], by_src[s]["period"]) == ("THIS_PERIOD", "FY2026-12-31")
    c = run["counts"]
    assert (c["registered"], c["this_period"], c["earlier_period"], c["extracted"], c["exceptions_open"]) == (6, 2, 4, 6,
                                                                                                         0)
    # the default window is the period itself: the 2025 statements are not in it
    other = company_with_account(users)
    statement(users, other, "2025-12-01", "2025-12-31", "2025-12-15")
    mine = statement(users, other, "2026-01-01", "2026-01-31", "2026-01-15")
    plain = start(u["OWNER-A"], other["cid"], mode="CURRENT_YEAR", period_date="2026-01-15")
    assert [d["source_id"] for d in plain["documents"]] == [mine]
    # status reads the run by id or by a date of its period; another company's run is not found
    st = ok(u["OWNER-A"], "intake_run_status", company_id=co["cid"], period_date="2026-06-01")
    assert st["run_id"] == run["run_id"] and st["counts"] == c
    b = new_company(users, "OWNER-B")
    assert code(u["OWNER-B"], "intake_run_status", company_id=b, run_id=run["run_id"]) == "E-NOT-FOUND"


# ---------------------------------------------------------------- YIN-003
@pytest.mark.req("YIN-003")
def test_a_second_run_of_the_same_year_adds_nothing_and_says_so(users):
    u = users["u"]
    co = company_with_account(users)
    for s, e in MONTHS_2026:
        statement(users, co, s, e, s[:8] + "15")
    run = start(u["OWNER-A"], co["cid"], mode="CURRENT_YEAR", period_date="2026-01-15")
    before = super_sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = %s), "
                       "(SELECT count(*) FROM tfai_txn_line WHERE company_id = %s), "
                       "(SELECT count(*) FROM tfai_proposal WHERE company_id = %s)", [co["cid"]] * 3)
    first = ok(u["OWNER-A"], "intake_run_close", company_id=co["cid"], run_id=run["run_id"])
    assert first["state"] == "CLOSED" and first["counts"]["registered"] == 2 and "against_run" not in first
    assert code(u["OWNER-A"], "intake_run_close", company_id=co["cid"], run_id=run["run_id"]) == "E-STATE-TRANSITION"
    # the closed run keeps its summary; status shows it with the counts as they stand now
    st = ok(u["OWNER-A"], "intake_run_status", company_id=co["cid"], run_id=run["run_id"])
    assert st["counts"] == first["counts"] == st["now"]
    rerun = start(u["OWNER-A"], co["cid"], mode="RE_INTAKE", period_date="2026-01-15")
    assert rerun["repeats_run_id"] == run["run_id"]
    second = ok(u["OWNER-A"], "intake_run_close", company_id=co["cid"], run_id=rerun["run_id"])
    assert second["against_run"]["no_new_facts"] is True and second["against_run"]["new_documents"] == []
    assert second["counts"] == first["counts"]
    after = super_sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = %s), "
                      "(SELECT count(*) FROM tfai_txn_line WHERE company_id = %s), "
                      "(SELECT count(*) FROM tfai_proposal WHERE company_id = %s)", [co["cid"]] * 3)
    assert before == after  # no new source, fact or proposal
    # a run's identity and summary never change once closed
    e = None
    try:
        super_sql("UPDATE tfai_intake_run SET summary = '{}' WHERE id = %s", [run["run_id"]])
    except Exception as exc:  # noqa: BLE001
        e = exc
    assert e is not None and "E-IMMUTABLE" in str(e)


# ---------------------------------------------------------------- FU-5 reruns of a reading
def pdf_source(fx, cid):
    data = f"%PDF-1.4 synthetic receipt {uuid.uuid4().hex}".encode()
    res = register(fx["u"]["USER-A"], cid, data, f"r-{uuid.uuid4().hex[:6]}.pdf", "application/pdf",
                   text="Synthetic receipt")
    copy = super_sql("SELECT copy_file_id FROM tfai_source_record WHERE id = %s", [res["source_id"]])[0][0]
    return {"source_id": res["source_id"], "copy_file_id": copy, "sha256": hashlib.sha256(data).hexdigest()}


def reading(fx, cid, src, total, **over):
    body = {"company_id": cid, "source_id": src["source_id"], "copy_file_id": src["copy_file_id"], "host": "claude",
            "model": "synthetic-model-1", "observed_sha256": src["sha256"],
            "classification": {"kind": "RECEIPT", "evidence": ["merchant header", "total line"]},
            "values": [{"key": "issue_date", "value": "2026-04-03", "locator": {"page": 1, "line": 2},
                        "confidence": 0.95},
                       {"key": "total", "value": total, "locator": {"page": 1, "line": 9}, "confidence": 0.95}]}
    body.update(over)
    return call(fx["u"]["OWNER-A"], "extraction_submit", **body)


@pytest.mark.req("YIN-003")
def test_the_same_reading_again_is_a_no_op_and_a_different_one_is_a_fact_conflict(users):
    a = new_company(users)
    accept(users["u"]["OWNER-A"], a, full(users, a))
    src = pdf_source(users, a)
    first = reading(users, a, src, "45.20")
    assert first["ok"] is True and first.get("outcome") == "RECORDED", first
    same = reading(users, a, src, "45.20")
    assert (same["ok"], same["outcome"], same["record_id"]) == (True, "UNCHANGED", first["record_id"])
    other = reading(users, a, src, "54.20")
    assert (other["ok"], other.get("outcome"), other["code"], other["record_id"]) == (True, "CONFLICT", "E-FACT-CONFLICT",
                                                                                  first["record_id"])
    assert super_sql("SELECT count(*) FROM tfai_extraction_record WHERE source_id = %s", [src["source_id"]]) == [(1,)]
    exc = super_sql("SELECT code, risk, status, evidence_refs FROM tfai_exception WHERE subject_id = %s "
                    "AND code = 'FACT_CONFLICT'", [src["source_id"]])
    assert len(exc) == 1 and exc[0][:3] == ("FACT_CONFLICT", "HIGH", "OPEN")
    assert other["existing_values_sha256"] != other["new_values_sha256"]
    assert exc[0][3] == {"record_id": first["record_id"], "existing_values_sha256": other["existing_values_sha256"],
                         "new_values_sha256": other["new_values_sha256"]}
    # the same conflict again raises no second exception
    reading(users, a, src, "54.20")
    assert super_sql("SELECT count(*) FROM tfai_exception WHERE subject_id = %s AND code = 'FACT_CONFLICT'",
                     [src["source_id"]]) == [(1,)]
    # a reading not proven to be of the source's SHA-256 (UNBOUND) is not keyed: recorded as in WP-03, never usable
    unbound = reading(users, a, src, "99.99", observed_sha256="1" * 64)
    assert (unbound["ok"], unbound["outcome"], unbound["binding"]) == (True, "RECORDED", "UNBOUND"), unbound
    # a correction names the reading it supersedes and is recorded
    fixed = reading(users, a, src, "54.20", supersedes_record_id=first["record_id"])
    assert (fixed["ok"], fixed["outcome"]) == (True, "RECORDED") and fixed["record_id"] != first["record_id"]
    # the receipt is dated by its own issue date
    assert super_sql("SELECT tfai_source_document_date(%s, %s)", [a, src["source_id"]])[0][0] == {
        "date": "2026-04-03", "start": None, "basis": "EXTRACTED_ISSUE_DATE"}


# ---------------------------------------------------------------- YIN-010, OD-038 (R1B-REV-008)
@pytest.mark.req("YIN-010")
def test_a_retrieval_window_has_no_fixed_lookback_limit_and_a_repeat_start_adds_nothing(users):
    """R1B-REV-008: OD-038 says "no fixed lookback limit". A window four years before the period is accepted, the old
    document in it is registered but attributed to no period of the company (never to 2026), and the same start again joins the open run
    without adding anything."""
    u = users["u"]
    co = company_with_account(users)
    old = statement(users, co, "2022-03-01", "2022-03-31", "2022-03-15")
    mine = statement(users, co, "2026-01-01", "2026-01-31", "2026-01-15")
    run = start(u["OWNER-A"], co["cid"], mode="CURRENT_YEAR", period_date="2026-01-15", retrieve_from="2022-01-01")
    assert (run["retrieve_from"], run["retrieve_to"]) == ("2022-01-01", "2026-12-31")  # 1,825 days: no 1,100-day cap
    by_src = {d["source_id"]: d for d in run["documents"]}
    assert set(by_src) == {old, mine}
    assert by_src[old]["attribution"] == "NO_PERIOD" and by_src[mine]["attribution"] == "THIS_PERIOD"  # 2022: no period
    again = start(u["OWNER-A"], co["cid"], mode="CURRENT_YEAR", period_date="2026-06-01", retrieve_from="2022-01-01")
    assert (again["run_id"], again["coalesced"], again["counts"]) == (run["run_id"], True, run["counts"])
    assert super_sql("SELECT count(*) FROM tfai_intake_run WHERE company_id = %s", [co["cid"]]) == [(1,)]
