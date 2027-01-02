"""WP-06 increment A, K3: the ledger's report exports as dated snapshots (FSD 1.0 Part B FU-18, Annex B §21; LED-002,
LED-010, YIN-007; TFAI-DEC-R1B-001). GL detail, AR and AP aging and the chart of accounts are read from registered
ledger CSV exports with the columns the call names; the as-of date comes from the export's heading or the call; an
older as-of never replaces a newer one; the same export again loads nothing; ledger_snapshot_status shows the current
snapshot of each kind with its age and coverage and warns of an old or missing year-end one. Synthetic data only."""
import uuid

import pytest

from .b19_world import Inst
from .conftest import super_sql
from .mcp import call, code, ok
from .test_h1_sources import register
from .test_wp01_settings import account, users  # noqa: F401
from .test_wp04_coverage import kind_row, report, slots, trial_balance, world
from .test_wp04_periods import sql_error

GL_COLS = {"account": "Account Number", "date": "Date", "description": "Description", "debit": "Debit",
           "credit": "Credit", "balance": "Balance"}
# a multi-account general ledger export in the shape of a cloud ledger's "account transactions" report: a heading
# with the date range, per account a starting balance, dated rows and an ending balance; a cash account (debit-normal)
# and a payable (credit-normal)
GL = ("Synthetic Co Ltd\nAccount Transactions (General Ledger)\nDate Range: 2026-01-01 to 2026-03-31\n"
      "Report Type: Accrual\n\n"
      "Account Number,Account Name,Date,Description,Debit,Credit,Balance\n"
      "1010,Chequing,,Starting Balance,,,5000.00\n"
      "1010,Chequing,2026-01-05,Deposit 4412,1200.00,,6200.00\n"
      "1010,Chequing,2026-02-10,Rent February,,1500.00,4700.00\n"
      "1010,Chequing,,Totals and Ending Balance,1200.00,1500.00,4700.00\n"
      "2000,Accounts payable,,Starting Balance,,,800.00\n"
      "2000,Accounts payable,2026-01-20,Bill B-17,,300.00,1100.00\n"
      "2000,Accounts payable,2026-03-02,Payment B-17,300.00,,800.00\n"
      "2000,Accounts payable,,Totals and Ending Balance,300.00,300.00,800.00\n")
AGING_COLS = {"party": "Customer", "total": "Total", "current": "Current", "days_1_30": "1-30 Days",
              "days_31_60": "31-60 Days", "days_61_90": "61-90 Days", "days_over_90": "Over 90 Days"}
AR = ("Accounts Receivable Aging\nAs of 2025-12-31\n\n"
      "Customer,Current,1-30 Days,31-60 Days,61-90 Days,Over 90 Days,Total\n"
      "Synthetic Client A,1000.00,500.00,0.00,0.00,0.00,1500.00\n"
      "Synthetic Client B,0.00,0.00,250.00,0.00,100.00,350.00\n"
      "Total,1000.00,500.00,250.00,0.00,100.00,1850.00\n")
COA_COLS = {"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"}
COA = ("Chart of Accounts\nExported 2026-03-31\n"
       "Account Number,Account Name,Type,Status,GIFI\n"
       "1010,Chequing,Cash and Bank,Active,1001\n2000,Accounts payable,Liability,Active,2620\n"
       "5200,Office supplies,Expense,Archived,8810\n2400,Due to shareholder,Liability,Active,\n")


def source(fx, cid, text, name="ledger"):
    return register(fx["u"]["USER-A"], cid, text.encode(), f"{name}-{uuid.uuid4().hex[:8]}.csv", "text/csv",
                    kind="LEDGER_SNAPSHOT")["source_id"]


def imp(fx, cid, src, kind, columns, **kw):
    return call(fx["u"]["OWNER-A"], "ledger_report_import", company_id=cid, source_id=src, kind=kind, columns=columns,
                **kw)


def status(fx, cid, **kw):
    return ok(fx["u"]["OWNER-A"], "ledger_snapshot_status", company_id=cid, **kw)


def company(fx):
    return world(fx, [account(str(uuid.uuid4()))])["cid"]


# ---------------------------------------------------------------- LED-010, LED-002
@pytest.mark.req("LED-010")
@pytest.mark.req("LED-002")
def test_a_general_ledger_export_is_read_with_its_running_balances_and_coverage(users):
    cid = company(users)
    src = source(users, cid, GL, "gl")
    gl = imp(users, cid, src, "GL_DETAIL", GL_COLS)
    assert gl["ok"] is True, gl
    # the as-of and coverage come from the export's heading: no as_of was given
    assert (gl["outcome"], gl["kind"], gl["as_of"], gl["asof_basis"], gl["coverage"], gl["row_count"]) == (
        "RECORDED", "GL_DETAIL", "2026-03-31", "EXPORT_HEADER", {"from": "2026-01-01", "to": "2026-03-31"}, 4), gl
    assert gl["current"] is True and gl["columns"] == GL_COLS and "account_code" not in gl
    # the age counts Ontario calendar days (FU-18 §21), not UTC ones: they differ from 19:00 or 20:00 to midnight
    assert gl["age_days"] == super_sql(
        "SELECT (tfai_clock() AT TIME ZONE 'America/Toronto')::date - date '2026-03-31'")[0][0]
    rows = super_sql("SELECT line_no, source_row, entry_date::text, account_code, description, debit_minor, "
                     "credit_minor, balance_minor FROM tfai_ledger_detail_line WHERE report_id = %s ORDER BY line_no",
                     [gl["report_id"]])
    assert [r[:4] + r[5:] for r in rows] == [
        (1, 8, "2026-01-05", "1010", 120_000, 0, 620_000), (2, 9, "2026-02-10", "1010", 0, 150_000, 470_000),
        (3, 12, "2026-01-20", "2000", 0, 30_000, 110_000), (4, 13, "2026-03-02", "2000", 30_000, 0, 80_000)]
    # the same export again: the same report, nothing loaded; another reading of it is refused
    again = imp(users, cid, src, "GL_DETAIL", GL_COLS)
    assert (again["outcome"], again["report_id"], again["lines_sha256"]) == ("UNCHANGED", gl["report_id"],
                                                                             gl["lines_sha256"])
    assert imp(users, cid, src, "GL_DETAIL", GL_COLS, as_of="2026-02-28")["code"] == "E-STATE-TRANSITION"
    assert super_sql("SELECT count(*) FROM tfai_ledger_detail_line WHERE company_id = %s", [cid]) == [(4,)]
    # a one-account export with a signed amount: the account comes from the call, the closing from the last balance
    one = source(users, cid, "Chequing\n2026-04-01 to 2026-04-30\nDate,Memo,Amount,Balance\n"
                             ",Opening balance,,4700.00\n2026-04-03,Fee,-10.00,4690.00\n2026-04-09,Deposit,310.00,5000.00\n",
                 "gl1")
    gl1 = imp(users, cid, one, "GL_DETAIL", {"date": "Date", "description": "Memo", "amount": "Amount",
                                             "balance": "Balance"}, account_code="1010")
    assert (gl1["account_code"], gl1["opening"], gl1["closing"], gl1["balance_side"], gl1["coverage"]) == (
        "1010", "4700.00", "5000.00", "DEBIT", {"from": "2026-04-01", "to": "2026-04-30"}), gl1
    # a running balance that does not follow its rows names the row; nothing is loaded
    bad = source(users, cid, GL.replace("1200.00,,6200.00", "1200.00,,6300.00"), "gl-bad")
    res = imp(users, cid, bad, "GL_DETAIL", GL_COLS)
    assert (res["code"], res["field"]) == ("E-LEDGER-BALANCE", "row 8"), res
    # an ending balance that is not where the rows end
    bad = source(users, cid, GL.replace("1200.00,1500.00,4700.00", "1200.00,1500.00,4800.00"), "gl-end")
    res = imp(users, cid, bad, "GL_DETAIL", GL_COLS)
    assert (res["code"], res["field"]) == ("E-LEDGER-BALANCE", "row 10"), res
    bad = source(users, cid, "Chequing\n2026-05-01 to 2026-05-31\nDate,Memo,Amount\n,Opening balance,5000.00\n"
                             "2026-05-03,Fee,-10.00\n,Closing balance,4900.00\n", "gl-close")
    res = imp(users, cid, bad, "GL_DETAIL", {"date": "Date", "description": "Memo", "amount": "Amount"},
              account_code="1010")
    # migration 0025: the refusal names the row that prints the closing balance (it said only "closing" before)
    assert (res["code"], res["field"], res["account"], res["rule"]) == (
        "E-LEDGER-BALANCE", "row 6", "1010", "OPENING_PLUS_MOVEMENTS"), res
    assert super_sql("SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s", [cid]) == [(2,)]
    for sql in ("UPDATE tfai_ledger_detail_line SET debit_minor = 1 WHERE company_id = %s",
                "DELETE FROM tfai_ledger_detail_line WHERE company_id = %s"):
        assert "E-IMMUTABLE" in str(sql_error(sql, [cid]))


@pytest.mark.req("LED-010")
@pytest.mark.req("YIN-007")
def test_an_export_without_a_date_or_a_named_column_is_refused_and_names_what_is_missing(users):
    cid = company(users)
    # no date in the heading and none in the call: E-SNAPSHOT-ASOF, nothing loaded
    nodate = source(users, cid, AR.replace("As of 2025-12-31\n", ""), "ar-nodate")
    res = imp(users, cid, nodate, "AR_AGING", AGING_COLS)
    assert (res["code"], res["field"]) == ("E-SNAPSHOT-ASOF", "as_of"), res
    # the as-of of the call is used, and kept as declared
    ar = imp(users, cid, nodate, "AR_AGING", AGING_COLS, as_of="2025-12-31")
    assert (ar["outcome"], ar["as_of"], ar["asof_basis"], ar["row_count"]) == ("RECORDED", "2025-12-31", "DECLARED", 2)
    # a column the export lacks is named
    src = source(users, cid, AR, "ar")
    res = imp(users, cid, src, "AR_AGING", dict(AGING_COLS, document="Invoice", due="Due Date"))
    assert (res["code"], res["fields"]) == ("E-MAP-INVALID", ["Invoice", "Due Date"]), res
    # buckets that do not add up to the total name the row
    bad = source(users, cid, AR.replace("Synthetic Client B,0.00,0.00,250.00", "Synthetic Client B,0.00,0.00,260.00"),
                 "ar-bad")
    res = imp(users, cid, bad, "AR_AGING", AGING_COLS)
    assert (res["code"], res["field"]) == ("E-LEDGER-BALANCE", "row 6"), res
    # the call's own refusals
    for kw, err in ((dict(kind="TRIAL_BALANCE", columns=AGING_COLS), "E-INPUT"),
                    (dict(kind="AR_AGING", columns=dict(AGING_COLS, account="Customer")), "E-INPUT"),
                    (dict(kind="AR_AGING", columns={"party": "Customer"}), "E-INPUT"),
                    (dict(kind="AR_AGING", columns=AGING_COLS, account_code="1010"), "E-INPUT"),
                    (dict(kind="GL_DETAIL", columns={"date": "Date", "amount": "Total"}), "E-INPUT"),
                    (dict(kind="GL_DETAIL", columns={"date": "Date", "amount": "A", "debit": "D", "credit": "C"},
                          account_code="1010"), "E-INPUT"),
                    (dict(kind="AR_AGING", columns=AGING_COLS, currency="XXX"), "E-INPUT"),
                    (dict(kind="AR_AGING", columns=AGING_COLS, as_of="2025-02-30"), "E-INPUT"),
                    (dict(kind="AR_AGING", columns=AGING_COLS, color="red"), "E-PARAM-UNKNOWN")):
        res = imp(users, cid, src, **kw)
        assert res["ok"] is False and res["code"] == err, (kw, res)
    stmt = register(users["u"]["USER-A"], cid, b"date,description,amount\n", "st.csv", "text/csv")["source_id"]
    assert imp(users, cid, stmt, "AR_AGING", AGING_COLS)["code"] == "E-INPUT-KIND"
    assert super_sql("SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s", [cid]) == [(1,)]
    lines = super_sql("SELECT party, total_minor, buckets FROM tfai_ledger_aging_line WHERE report_id = %s "
                      "ORDER BY line_no", [ar["report_id"]])
    assert lines == [("Synthetic Client A", 150_000, {"current": 100_000, "days_1_30": 50_000, "days_31_60": 0,
                                                      "days_61_90": 0, "days_over_90": 0}),
                     ("Synthetic Client B", 35_000, {"current": 0, "days_1_30": 0, "days_31_60": 25_000,
                                                     "days_61_90": 0, "days_over_90": 10_000})]
    assert "E-IMMUTABLE" in str(sql_error("UPDATE tfai_ledger_aging_line SET total_minor = 1 WHERE company_id = %s",
                                          [cid]))


@pytest.mark.req("LED-010")
def test_the_chart_of_accounts_keeps_codes_status_and_gifi(users):
    cid = company(users)
    coa = imp(users, cid, source(users, cid, COA, "coa"), "CHART_OF_ACCOUNTS", COA_COLS)
    assert (coa["outcome"], coa["as_of"], coa["row_count"]) == ("RECORDED", "2026-03-31", 4), coa
    assert super_sql("SELECT account_code, account_name, account_type, active, gifi_code FROM tfai_coa_line "
                     "WHERE report_id = %s ORDER BY line_no", [coa["report_id"]]) == [
        ("1010", "Chequing", "Cash and Bank", True, "1001"), ("2000", "Accounts payable", "Liability", True, "2620"),
        ("5200", "Office supplies", "Expense", False, "8810"), ("2400", "Due to shareholder", "Liability", True, None)]
    for text, row in ((COA + "1010,Chequing again,Cash and Bank,Active,1001\n", "row 8"),
                      (COA.replace(",Active,2620", ",Active,26200"), "row 5"),
                      (COA.replace(",Archived,", ",Maybe,"), "row 6")):
        res = imp(users, cid, source(users, cid, text, "coa-bad"), "CHART_OF_ACCOUNTS", COA_COLS)
        assert res["ok"] is False and res["field"] == row, res
    # rows never change, not even for the database owner; only the Owner's reset clears them
    for sql in ("UPDATE tfai_coa_line SET active = true WHERE company_id = %s",
                "DELETE FROM tfai_coa_line WHERE company_id = %s"):
        assert "E-IMMUTABLE" in str(sql_error(sql, [cid]))
    assert "permission denied" in str(sql_error("UPDATE tfai_coa_line SET active = true WHERE company_id = %s", [cid],
                                                role="tfai_svc"))


# ---------------------------------------------------------------- LED-002, YIN-007
@pytest.mark.req("LED-002")
@pytest.mark.req("YIN-007")
def test_an_older_snapshot_never_replaces_a_newer_one_and_status_warns(users):
    cid = company(users)
    newer = imp(users, cid, source(users, cid, AR.replace("2025-12-31", "2026-03-31"), "ar-mar"), "AR_AGING",
                AGING_COLS)
    older = imp(users, cid, source(users, cid, AR, "ar-dec"), "AR_AGING", AGING_COLS)
    assert (newer["current"], older["current"], older["as_of"]) == (True, False, "2025-12-31")
    st = status(users, cid)
    ar = next(k for k in st["kinds"] if k["kind"] == "AR_AGING")
    assert ar["current"]["report_id"] == newer["report_id"] and ar["current"]["as_of"] == "2026-03-31"
    assert [(r["report_id"], r["current"]) for r in ar["reports"]] == [(newer["report_id"], True),
                                                                      (older["report_id"], False)]
    # both kept; the newest is older than the limit; FY2025 ended without a year-end trial balance or AP aging
    warn = {(w["warning"], w["kind"], w.get("period")) for w in st["warnings"]}
    assert ("SNAPSHOT_OLD", "AR_AGING", None) in warn
    assert {("YEAR_END_SNAPSHOT_MISSING", "TRIAL_BALANCE", "FY2025-12-31"),
            ("YEAR_END_SNAPSHOT_MISSING", "AP_AGING", "FY2025-12-31")} <= warn
    assert ("YEAR_END_SNAPSHOT_MISSING", "AR_AGING", "FY2025-12-31") not in warn  # the older one is the year end
    # a limit large enough: no age warning
    st = status(users, cid, max_age_days=3660)
    assert not [w for w in st["warnings"] if w["warning"] == "SNAPSHOT_OLD"] and st["max_age_days"] == 3660
    for bad in (0, 3661, "31", 1.5):
        assert code(users["u"]["OWNER-A"], "ledger_snapshot_status", company_id=cid, max_age_days=bad) == "E-INPUT"
    # the year-end trial balance arrives: its warning goes
    trial_balance(users, cid, [("1000", "Cash", "10.00", "")], "2025-12-31")
    # (only the one of that year: since 2027-01-01 the year 2026 has ended without one, and that is rightly reported)
    warn = {(w["warning"], w["kind"], w.get("period")) for w in status(users, cid)["warnings"]}
    assert ("YEAR_END_SNAPSHOT_MISSING", "TRIAL_BALANCE", "FY2025-12-31") not in warn


# ---------------------------------------------------------------- REL-R1-KI-001
@pytest.mark.req("LED-006")
@pytest.mark.req("YIN-007")
def test_the_status_counts_ontario_days_in_the_evening_too(users):
    cid = company(users)
    imp(users, cid, source(users, cid, AR.replace("2025-12-31", "2025-11-30"), "ar-nov"), "AR_AGING", AGING_COLS)
    try:
        # 21:00 and 23:59 on December 31 and 00:00 on January 1 in Ontario (the UTC day is January 1 in all three)
        for clock, today, age in (("2026-01-01T02:00:00Z", "2025-12-31", 31), ("2026-01-01T04:59:59Z", "2025-12-31", 31),
                                  ("2026-01-01T05:00:00Z", "2026-01-01", 32)):
            super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE "
                      "SET at = EXCLUDED.at", [clock])
            st = super_sql("SELECT tfai_ledger_snapshot_status_do(%s, '{}')", [cid])[0][0]
            cur = next(k for k in st["kinds"] if k["kind"] == "AR_AGING")["current"]
            old = [w["age_days"] for w in st["warnings"] if w["warning"] == "SNAPSHOT_OLD"]
            missing = {w["period"] for w in st["warnings"] if w["warning"] == "YEAR_END_SNAPSHOT_MISSING"}
            assert (st["today"], cur["age_days"], old, missing) == \
                (today, age, [32] if age > 31 else [], {"FY2025-12-31"} if age > 31 else set()), clock
    finally:
        super_sql("DELETE FROM tfai_clock_override")


@pytest.mark.req("YIN-007")
def test_the_ledger_exports_are_received_slots_of_the_year(users):
    cid = company(users)
    rep = report(users, cid, period_date="2026-06-15")
    for k in ("GL_DETAIL", "AR_AGING", "AP_AGING", "CHART_OF_ACCOUNTS"):
        row = kind_row(rep, k)
        assert (row["expected"], row["missing"], row["delivered"]) == (1, 1, True), row
    # per-account GL exports for the year: one slot, received only when every required account is covered for every
    # day of the year (R1B-REV-011)
    def gl_year(acct, frm="2026-01-01", to="2026-12-31", bal="5.00"):
        text = f"Ledger\n{frm} to {to}\nDate,Memo,Amount,Balance\n{frm},Synthetic,1.00,{bal}\n"
        assert imp(users, cid, source(users, cid, text, "gl-y"), "GL_DETAIL",
                   {"date": "Date", "description": "Memo", "amount": "Amount", "balance": "Balance"},
                   account_code=acct)["ok"] is True

    for acct in ("1010", "2000"):
        gl_year(acct)
    imp(users, cid, source(users, cid, AR.replace("2025-12-31", "2026-12-31"), "ar-y"), "AR_AGING", AGING_COLS)
    imp(users, cid, source(users, cid, COA.replace("2026-03-31", "2026-12-31"), "coa-y"), "CHART_OF_ACCOUNTS",
        COA_COLS)
    rep = report(users, cid, period_date="2026-06-15")
    got = {k: slots(rep, k)[0]["state"] for k in ("GL_DETAIL", "AR_AGING", "AP_AGING", "CHART_OF_ACCOUNTS")}
    # the chart's active account 2400 has no GL export: the GL slot is not received, and says what is missing
    assert got == {"GL_DETAIL": "MISSING", "AR_AGING": "RECEIVED", "AP_AGING": "MISSING",
                   "CHART_OF_ACCOUNTS": "RECEIVED"}, got
    gaps = slots(rep, "GL_DETAIL")[0]["documents"][-1]
    assert gaps == {"kind": "COVERAGE_GAPS", "required_accounts_basis": "CHART_OF_ACCOUNTS",
                    "gaps": [{"account_code": "2400", "ranges": [{"from": "2026-01-01", "to": "2026-12-31"}]}]}, gaps
    # a part of the year only: the rest of the year is the gap
    gl_year("2400", to="2026-06-30")
    gaps = slots(report(users, cid, period_date="2026-06-15"), "GL_DETAIL")[0]
    assert gaps["state"] == "MISSING" and gaps["documents"][-1]["gaps"] == [
        {"account_code": "2400", "ranges": [{"from": "2026-07-01", "to": "2026-12-31"}]}], gaps
    gl_year("2400", frm="2026-07-01")
    gl = slots(report(users, cid, period_date="2026-06-15"), "GL_DETAIL")[0]
    assert gl["state"] == "RECEIVED" and len(gl["documents"]) == 4, gl
    assert all(d.get("kind") != "COVERAGE_GAPS" for d in gl["documents"])


@pytest.mark.req("YIN-007")
def test_the_gl_slot_follows_the_year_end_trial_balance_or_an_all_account_export(users):
    """R1B-REV-011: the trial balance names the accounts the year must cover; with neither a trial balance nor a chart
    only an all-account export covers the year."""
    cid = company(users)
    one = ("Ledger\n2026-01-01 to 2026-12-31\nDate,Memo,Amount,Balance\n2026-02-01,Synthetic,1.00,5.00\n")
    cols = {"date": "Date", "description": "Memo", "amount": "Amount", "balance": "Balance"}
    imp(users, cid, source(users, cid, one, "gl-1"), "GL_DETAIL", cols, account_code="1010")
    gl = slots(report(users, cid, period_date="2026-06-15"), "GL_DETAIL")[0]
    assert gl["state"] == "MISSING" and gl["documents"][-1]["required_accounts_basis"] == "UNKNOWN", gl
    assert gl["documents"][-1]["gaps"] == [{"account_code": None,
                                            "ranges": [{"from": "2026-01-01", "to": "2026-12-31"}]}]
    # the year-end trial balance: 1010 and 1200 carry amounts, 3000 is zero and not required
    trial_balance(users, cid, [("1010", "Cash", "10.00", ""), ("1200", "Receivable", "5.00", ""),
                               ("3000", "Capital", "", "15.00"), ("3100", "Retained", "0.00", "0.00")], "2026-12-31")
    gl = slots(report(users, cid, period_date="2026-06-15"), "GL_DETAIL")[0]
    assert gl["state"] == "MISSING" and gl["documents"][-1]["required_accounts_basis"] == "TRIAL_BALANCE", gl
    assert [g["account_code"] for g in gl["documents"][-1]["gaps"]] == ["1200", "3000"]
    # one export of all accounts for the whole year covers them all
    imp(users, cid, source(users, cid, GL.replace("2026-03-31", "2026-12-31"), "gl-all"), "GL_DETAIL", GL_COLS)
    gl = slots(report(users, cid, period_date="2026-06-15"), "GL_DETAIL")[0]
    assert gl["state"] == "RECEIVED", gl


@pytest.mark.req("LED-010")
def test_an_unreadable_or_undated_amount_row_is_refused_with_its_row(users):
    """R1B-REV-011: a GL row is never silently skipped: a date cell that is not a date, or an amount without a date on
    a row that is not a balance or total line, is refused naming the row."""
    cid = company(users)
    bad_date = GL.replace("1010,Chequing,2026-02-10,Rent February", "1010,Chequing,10/Feb/2026x,Rent February")
    r = imp(users, cid, source(users, cid, bad_date, "gl-bd"), "GL_DETAIL", GL_COLS)
    assert (r["ok"], r["code"], r["rule"], r["field"]) == (False, "E-INPUT", "INVALID_DATE", "row 9"), r
    undated = GL.replace("1010,Chequing,2026-02-10,Rent February", "1010,Chequing,,Rent February")
    r = imp(users, cid, source(users, cid, undated, "gl-ud"), "GL_DETAIL", GL_COLS)
    assert (r["ok"], r["code"], r["rule"], r["field"]) == (False, "E-INPUT", "UNDATED_AMOUNT", "row 9"), r
    # a heading row without an amount is still a heading
    heading = GL.replace("2000,Accounts payable,,Starting Balance", "2000,Accounts payable,,Section: liabilities,,,\n"
                         "2000,Accounts payable,,Starting Balance")
    assert imp(users, cid, source(users, cid, heading, "gl-h"), "GL_DETAIL", GL_COLS)["ok"] is True


@pytest.mark.req("OPS-015")
def test_the_report_migration_is_reversible(tmp_path_factory, bootstrapped):
    t = Inst("wp06ar", tmp_path_factory.mktemp("wp06-reports-rev")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regclass('public.tfai_coa_line') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_tool WHERE name IN ('ledger_report_import', 'ledger_snapshot_status')), "
                     "(SELECT count(*) FROM information_schema.columns WHERE table_name = 'tfai_ledger_report' "
                     "AND column_name = 'coverage_from'), "
                     "(SELECT count(*) FROM tfai_expected_kinds() WHERE delivered), "
                     "md5(pg_get_functiondef('tfai_expected_slot_year(uuid,uuid,text,date)'::regprocedure))")[0]

    head = state()
    assert head[:5] == ("81", True, 2, 1, 8)
    res = t.manage("migrate", "--database", "operator", "banking", "0013_wp05_supplier", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    back = state()
    assert back[:5] == ("27", False, 0, 0, 4) and back[5] != head[5]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == head
