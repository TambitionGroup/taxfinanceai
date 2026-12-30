"""WP-10: the whole of release R1 in one synthetic company, from its registration to its recovery (R1 work-packet plan, WP-10; AT-074;
TFAI-DEC-R1B-002). No new function: every step uses the tools of the earlier packets, one after the other on the same records.

An Ontario company with the fiscal year June to May: FY2025-05-31 is filed, FY2026-05-31 is open and holds two calendar years. The bank
statement of February 2026 is missing at first; the filed figures and the ledger's opening differ by 50.00; December 2025 has an exact
match, a cheque that clears in January, a deposit the ledger does not know and a payment in USD. The tests of this file run in their
order and hand their results on. Builder evidence only: the acceptance scenarios are run by the Owner's QA. Synthetic data only."""
import json
import uuid

import psycopg
import pytest

from operations.bk_local_agent import Agent
from tools.trace_recompute import check
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_b19_release import quarantine, release
from .test_wp01_settings import TAX_NONE, account, fiscal, profile
from .test_wp03_dependency import activate_template
from .test_wp05_chain import csv_import, new_account, pdf_reading
from .test_wp05_fx import USD_BANK
from .test_wp05_match import CHQ, by_line, confirm_all
from .test_wp05_supplier import doc, reading
from .test_wp07_handoff import NOTES, Host
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent
from .test_wp09a_recover import target_url
from .test_wp09b_recovery import CHANNEL

FY25 = {"F-052": "2024-06-01", "F-053": "2025-05-31", "F-054": "REGULAR", "F-056": "FINALIZED"}
FY26 = {"F-052": "2025-06-01", "F-053": "2026-05-31", "F-054": "REGULAR", "F-056": "OPEN"}
REV, OFFICE, RENT, EQUITY, PAYABLE = "4000 Revenue", "6200 Office", "6300 Rent", "3600 Retained earnings", "2100 Payable"
CHART = [("1010", "Chequing", "Cash and Bank"), ("1030", "USD Bank", "Cash and Bank"), ("1200", "Receivables", "Asset"), ("2100", "Payable", "Liability"),
         ("3600", "Retained earnings", "Equity"), ("4000", "Revenue", "Income"), ("6200", "Office", "Expense"), ("6300", "Rent", "Expense")]
MONTHS = [("2025-06", 30), ("2025-07", 31), ("2025-08", 31), ("2025-09", 30), ("2025-10", 31), ("2025-11", 30), ("2025-12", 31), ("2026-01", 31),
          ("2026-02", 28), ("2026-03", 31), ("2026-04", 30), ("2026-05", 31)]
# the bank: the rent and one client every month; more in December and January
MORE = {"2025-12": [("2025-12-04", "OFFICE DEPOT 0042", "-84.10"), ("2025-12-18", "DEPOSIT INV-4200", "800.00")],
        "2026-01": [("2026-01-05", "CHQ 104", "-250.00")]}


def bank(month):
    return [(f"{month}-02", f"RENT {month}", "-1500.00")] + MORE.get(month, []) + [(f"{month}-20", f"CLIENT ALDER {month}", "2600.00")]


def cents(x):
    return round(float(x) * 100)


def entry(journal, day, memo, *lines):
    """Rows of one journal entry: (account, signed amount, debit positive); the entry balances."""
    assert sum(cents(a) for _, a in lines) == 0, memo
    return [(f"E-{journal}", journal, day, acct, a if cents(a) > 0 else "", a[1:] if cents(a) < 0 else "", memo if n == 0 else "Contra")
            for n, (acct, a) in enumerate(lines)]


def ledger(*more):
    """The journal export of the year: what the bookkeeper recorded, without the deposit INV-4200; more: later entries."""
    rows = entry("J-0", "2025-06-01", "Opening balance", (CHQ, "10000.00"), (EQUITY, "-10000.00"))
    for month, _ in MONTHS:
        rows += entry(f"J-R{month}", f"{month}-02", f"Rent {month}", (RENT, "1500.00"), (CHQ, "-1500.00"))
        rows += entry(f"J-C{month}", f"{month}-20", f"Alder {month}", (CHQ, "2600.00"), (REV, "-2600.00"))
    rows += entry("J-O", "2025-12-05", "Office supplies", (OFFICE, "84.10"), (CHQ, "-84.10"))
    rows += entry("J-104", "2025-12-29", "Cheque 104", (OFFICE, "250.00"), (CHQ, "-250.00"))
    rows += entry("J-U", "2025-12-10", "US vendor", (OFFICE, "137.00"), (USD_BANK, "-137.00"))
    for e in more:
        rows += e
    return rows


class World(dict):
    """The records of the scenario; i and ok always reach the installation that is live."""

    def web(self, tool, co="A", **p):
        bk = self[co]
        r = bk.i.web_call(bk.owner, tool, company_id=bk.cid, **p)
        assert r.get("ok") is True, (tool, r)
        return r

    def ok(self, tool, co="A", **p):
        return self[co].i.ok(self[co].owner, tool, company_id=self[co].cid, **p)

    def dok(self, tool, co="A", **p):
        return self[co].i.dok(self[co].owner, tool, company_id=self[co].cid, **p)

    def sql(self, q, *p):
        return self["A"].i.sql(q, list(p))

    def month(self, month, days):
        """The chequing statement of one month, going on from the months before it."""
        opening = 1_000_000 + sum(cents(a) for m, _ in MONTHS if m < month for _, _, a in bank(m))
        closing = opening + sum(cents(a) for _, _, a in bank(month))
        src, st = csv_import(self["A"], self["A"].acct, f"{month}-01", f"{month}-{days}", bank(month), f"{opening / 100:.2f}", f"{closing / 100:.2f}")
        assert st.get("ok") and st["balance_state"] == "BALANCED", st
        return src, st

    def line(self, text):
        rows = self.sql("SELECT id::text FROM tfai_txn_line WHERE company_id = %s AND description = %s", self["A"].cid, text)
        assert len(rows) == 1, (text, rows)
        return rows[0][0]

    def snapshot(self, *more, end="2026-05-31"):
        bk = self["A"]
        s = bk.snapshot(src=bk.snapshot_source(ledger(*more), start="2025-06-01", end=end)[0])
        return s["snapshot_id"]

    def intake(self, mode):
        r = self.ok("intake_run_start", mode=mode, period_date="2026-01-15")
        return self.ok("intake_run_close", run_id=r["run_id"])

    def reconcile(self, acct=None):
        acct = acct or self["A"].acct
        run = self.ok("reconciliation_run", account_id=acct, month="2025-12")
        return run, lambda: self.ok("reconciliation_report", account_id=acct, month="2025-12")

    def counts(self):
        """What a second intake must not change."""
        return self.sql("SELECT (SELECT count(*) FROM tfai_source_record WHERE company_id = c.id AND identity_state <> 'EXACT_DUPLICATE'), "
                        "(SELECT count(*) FROM tfai_statement WHERE company_id = c.id), (SELECT count(*) FROM tfai_txn_line WHERE company_id = c.id), "
                        "(SELECT count(*) FROM tfai_proposal WHERE company_id = c.id), (SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = c.id) "
                        "FROM tfai_company c WHERE c.id = %s", self["A"].cid)[0]


@pytest.fixture(scope="module")
def e(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp10")
    inst = Inst("e2e", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-e2e"), "--password-file", str(pw))
    inst.accept_invoices().accept_lines()
    w = World(tmp=tmp, A=Books(inst, "E2A"), B=Books(inst, "E2B"), inst=inst, done=[])
    yield w
    if "key" in w:
        w["key"].close()


def after(e, *steps):
    """The steps this one builds on; without them the test says so and does not guess."""
    missing = [s for s in steps if s not in e["done"]]
    if missing:
        pytest.fail(f"this step needs: {', '.join(missing)}")


# ---------------------------------------------------------------- registration
@pytest.mark.req("TAX-002")
@pytest.mark.req("LED-009")
def test_01_the_company_is_registered_with_a_fiscal_year_over_two_calendar_years(e):
    bk, i = e["A"], e["A"].i
    e["usd"] = new_account(bk, "6622", currency="USD", name="USD account")
    st = e.ok("settings_get")
    lmap = e.sql("SELECT snapshot_mapping_id::text FROM tfai_ledger_designation WHERE company_id = %s AND superseded_at IS NULL", bk.cid)[0][0]
    accounts = [{**account(bk.acct), "F-065": "2025-06-01", "F-066": "10000.00"},
                {**account(e["usd"], "6622", "USD account"), "F-063": "USD", "F-065": "2025-12-01", "F-066": "1000.00"}]
    v = e.ok("settings_submit", base_version_no=st["current_version_no"] or 0, unresolved=[], content={
        "profile": profile(), "tax": dict(TAX_NONE), "fiscal": fiscal((FY25, FY26), fye=(5, 31), first=2025), "accounts": accounts,
        "ledger": {"F-090": "Synthetic Books", "F-096": bk.identity, "F-097": bk.readback_key, "F-098": lmap}})["settings"]
    r = i.web_call(bk.owner, "settings_confirm", company_id=bk.cid, version_no=v["version_no"], content_sha256=v["content_sha256"])
    assert r["ok"], r
    for day, label in (("2025-05-31", "FY2025-05-31"), ("2025-12-31", "FY2026-05-31"), ("2026-01-01", "FY2026-05-31")):
        assert e.ok("fiscal_period_list", date=day)["period_of_date"]["label"] == label
    text = "Chart of Accounts\nExported 2026-05-31\nAccount Number,Account Name,Type,Status,GIFI\n" + "".join(f"{c},{n},{t},Active,\n" for c, n, t in CHART)
    src = i.register(bk.usr, bk.cid, text.encode(), "chart.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    e.ok("ledger_report_import", source_id=src, kind="CHART_OF_ACCOUNTS",
         columns={"code": "Account Number", "name": "Account Name", "type": "Type", "active": "Status", "gifi": "GIFI"})
    assert e.ok("coa_map_get")["coverage"]["accounts"] == len(CHART)
    e.dok("reconciliation_rules_set", reason="Synthetic rules", rules={"tolerances": {}, "materiality": "100.00", "ledger_accounts": {bk.acct: CHQ, e["usd"]: USD_BANK},
                                                                       "fx_rates": []})
    e["done"].append("registration")


# ---------------------------------------------------------------- coverage
@pytest.mark.req("YIN-010")
@pytest.mark.req("YIN-003")
def test_02_the_missing_month_is_one_gap_and_a_repeat_of_the_intake_creates_nothing(e):
    after(e, "registration")
    for month, days in MONTHS:
        if month != "2026-02":
            e.month(month, days)
    usd = 100_000
    for month, days in MONTHS[6:]:
        items = [("2025-12-08", "US VENDOR", "-100.00")] if month == "2025-12" else [(f"{month}-27", f"USD FEE {month}", "-5.00")]
        _, st = csv_import(e["A"], e["usd"], f"{month}-01", f"{month}-{days}", items, f"{usd / 100:.2f}", f"{(usd + cents(items[0][2])) / 100:.2f}")
        assert st["balance_state"] == "BALANCED", st
        usd += cents(items[0][2])

    def missing():
        return [(s["account_id"], s["slot_start"]) for s in e.ok("coverage_report", period_date="2026-01-15")["slots"] if s["kind"] == "STATEMENT" and s["state"] == "MISSING"]

    def gaps(status="OPEN"):
        return [r[0]["period_from"] for r in e.sql("SELECT evidence_refs FROM tfai_exception WHERE company_id = %s AND code = 'DOCUMENT_MISSING' AND status = %s "
                                                   "AND evidence_refs->>'expected_kind' = 'STATEMENT'", e["A"].cid, status)]

    assert missing() == [(e["A"].acct, "2026-02-01")]
    e.intake("CURRENT_YEAR")
    assert gaps() == ["2026-02-01"]
    e["february"], _ = e.month("2026-02", 28)
    e.intake("RE_INTAKE")
    assert missing() == [] and gaps() == [] and gaps("RESOLVED") == ["2026-02-01"]
    was = e.counts()
    again = e.intake("RE_INTAKE")
    assert again["against_run"]["no_new_facts"] is True and again["against_run"]["new_documents"] == []
    # the February file once more, under another name: the same file and no second statement
    body = "date,description,amount,ref\n" + "".join(f"{d},{t},{a},\n" for d, t, a in bank("2026-02"))
    src = e["A"].i.register(e["A"].usr, e["A"].cid, body.encode(), "february again.csv", "text/csv")
    assert e.sql("SELECT identity_state FROM tfai_source_record WHERE id = %s", src) == [("EXACT_DUPLICATE",)]
    assert e.counts() == was
    e["done"].append("coverage")


# ---------------------------------------------------------------- opening balances
@pytest.mark.req("SET-011")
@pytest.mark.req("LED-003")
def test_03_the_ledger_opening_is_compared_with_the_filed_year_until_it_agrees(e):
    after(e, "registration")
    bk = e["A"]
    filed = [("1010", "Chequing", "10000.00"), ("1200", "Receivables", "2500.00"), ("3600", "Retained earnings", "-12500.00")]
    values = [("period_end", "2025-05-31")] + [x for n, (c, name, a) in enumerate(filed, 1) for x in
                                               ((f"line.{n}.account_code", c), (f"line.{n}.account_name", name), (f"line.{n}.amount", a))]
    _, rec = pdf_reading(bk, values, kind="CPA_FINAL_STATEMENTS", label="cpa-final")
    ref = e.ok("reference_register", record_id=rec["record_id"], document_type="CPA_FINAL_STATEMENTS")
    assert ref["period"] == "FY2025-05-31"

    def trial_balance(receivables):
        rows = [("1010", "Chequing", "10000.00", ""), ("1200", "Receivables", receivables, ""), ("3600", "Retained earnings", "", f"{10000 + float(receivables):.2f}")]
        text = "Account Code,Account,Debit,Credit\n" + "".join(",".join(r) + "\n" for r in rows)
        src = bk.i.register(bk.usr, bk.cid, text.encode(), f"tb-{receivables}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
        e.ok("trial_balance_import", source_id=src, as_of="2025-05-31", columns={"account": "Account Code", "name": "Account", "debit": "Debit", "credit": "Credit"})
        ev = e.ok("opening_baseline_evaluate", period_date="2026-01-15")
        return {r["account_code"]: (r["state"], r["difference_minor"]) for r in e.ok("opening_baseline_get", period_date="2026-01-15")["rows"]}, ev

    rows, ev = trial_balance("2450.00")
    assert rows["1010"] == ("AGREED", None) and rows["1200"] == ("DIFFERENCE", 5000) and len(ev["difference_exceptions"]) == 2, (rows, ev)
    rows, ev = trial_balance("2500.00")
    assert set(rows.values()) == {("AGREED", None)} and ev["difference_exceptions"] == [], (rows, ev)
    assert e.sql("SELECT count(*) FROM tfai_exception WHERE company_id = %s AND code = 'OPENING_DIFFERENCE' AND status = 'OPEN'", bk.cid) == [(0,)]
    e["done"].append("opening")


# ---------------------------------------------------------------- the bank against the ledger
@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-013")
@pytest.mark.req("LED-008")
def test_04_december_agrees_after_the_unrecorded_deposit_is_in_the_ledger(e):
    after(e, "coverage")
    e["s1"] = e.snapshot()
    run, report = e.reconcile()
    items = by_line(run)
    assert items[e.line("OFFICE DEPOT 0042")]["class"].startswith("MATCHED")
    deposit = items[e.line("DEPOSIT INV-4200")]
    assert (deposit["class"], deposit["bank"]) == ("BANK_ONLY", "800.00")
    cheque = [x for x in run["items"] if not x["lines"]]
    assert [(x["class"], x["ledger"]) for x in cheque] == [("TIMING_DIFFERENCE", "-250.00")]
    confirm_all(e["A"], run)
    assert report()["state"] == "INCOMPLETE"

    req = e.ok("ledger_change_request", action="CREATE", origin_item_id=deposit["item_id"], entry_date="2025-12-18", reason="The deposit of INV-4200 is not in the ledger",
               lines=[{"account": CHQ, "side": "DEBIT", "amount": "800.00"}, {"account": REV, "side": "CREDIT", "amount": "800.00"}])
    assert req["state"] == "INSTRUCTED" and "CORRECTION_REQUEST_OPEN" in report()["reasons"]
    e["fix"] = entry("J-4200", "2025-12-18", f"INV-4200 {req['token']}", (CHQ, "800.00"), (REV, "-800.00"))
    s2 = e.snapshot(e["fix"])
    cmp = e.ok("ledger_compare", new_snapshot_id=s2)
    assert [(d["entry_key"], d["explanation"], d["correction"]["state"]) for d in cmp["differences"]] == [("G:J-4200", "CORRECTION_REQUEST", "VERIFIED_IN_LEDGER")]
    assert report()["state"] == "STALE"
    run, report = e.reconcile()
    confirm_all(e["A"], run)
    rep = report()
    assert (rep["state"], rep["unexplained"], rep["reasons"]) == ("COMPLETE", "0.00", []), [rep["reasons"], rep["statement"], rep["ledger"], [(x["class"], x["bank"], x["ledger"], x["state"], x["difference"]) for x in rep["items"]]]
    e["done"].append("reconciliation")


@pytest.mark.req("BNK-013")
def test_05_a_payment_in_us_dollars_needs_its_canadian_amount(e):
    after(e, "reconciliation")
    line = e.line("US VENDOR")
    run, report = e.reconcile(e["usd"])
    assert by_line(run)[line]["class"] == "BANK_ONLY" and "FX_UNVALUED_LINES" in report()["reasons"]
    e.dok("line_fx_record", line_id=line, functional_amount="137.00", reason="The bank's settlement in CAD", evidence="Synthetic settlement advice, CAD 137.00")
    run, report = e.reconcile(e["usd"])
    it = by_line(run)[line]
    assert (it["class"], it["bank"], it["evidence"]["fx"][0]["basis"]) == ("MATCHED_EXACT", "-137.00", "SETTLEMENT_EVIDENCE")
    confirm_all(e["A"], run)
    assert report()["state"] == "COMPLETE", report()["reasons"]
    e["done"].append("fx")


# ---------------------------------------------------------------- what the CPA adjusts
@pytest.mark.req("LED-004")
def test_06_a_book_adjustment_goes_to_the_ledger_and_a_tax_only_one_to_the_working_paper(e):
    after(e, "reconciliation")
    bk = e["A"]
    activate_template(bk)
    e["wp"] = e.ok("workpaper_create", template_id="GENERIC_DRAFT_V1", title="Synthetic FY2026", period_start="2025-06-01", period_end="2026-05-31")["workpaper_id"]
    _, rec = pdf_reading(bk, [("aje_1.date", "2026-05-31"), ("aje_1.description", "Accrued supplies"), ("aje_1.line.1.account_code", OFFICE), ("aje_1.line.1.debit", "300.00"),
                              ("aje_1.line.2.account_code", PAYABLE), ("aje_1.line.2.credit", "300.00"), ("aje_2.date", "2026-05-31"),
                              ("aje_2.description", "Half of meals"), ("aje_2.amount", "120.00")], kind="OTHER", label="cpa-report")
    book = e.dok("cpa_adjustment_record", record_id=rec["record_id"], locator="aje_1", kind="BOOK")
    tax = e.dok("cpa_adjustment_record", record_id=rec["record_id"], locator="aje_2", kind="TAX_ONLY", workpaper_id=e["wp"])
    assert (book["state"], tax["state"], "correction" in tax) == ("IDENTIFIED", "IN_TAX_WORKPAPER", False)
    e["aje"] = entry("J-AJE1", "2026-05-31", f"CPA 1 {book['correction']['token']}", (OFFICE, "300.00"), (PAYABLE, "-300.00"))
    cmp = e.ok("ledger_compare", new_snapshot_id=e.snapshot(e["fix"], e["aje"]))
    assert [(d["entry_key"], d["explanation"]) for d in cmp["differences"]] == [("G:J-AJE1", "CORRECTION_REQUEST")]
    states = {a["locator"]: a["state"] for a in e.ok("cpa_adjustment_list", period_date="2026-01-15")["adjustments"]}
    assert states == {"aje_1": "VERIFIED_IN_LEDGER", "aje_2": "IN_TAX_WORKPAPER"}
    e["done"].append("adjustments")


# ---------------------------------------------------------------- one bill twice
@pytest.mark.req("AP-002")
def test_07_the_same_bill_in_two_files_is_found(e):
    after(e, "registration")
    out = []
    for _ in range(2):
        src, rid = reading(e["A"], doc("Northwind Office Supply", "95.03", "2025-12-04", "R-1001", "84.10", "10.93"))
        out.append((src, e.ok("supplier_document_register", record_id=rid)))
    assert out[0][1]["duplicates"] == [] and {d["basis"] for d in out[1][1]["duplicates"]} == {"SAME_NUMBER", "SAME_AMOUNT_DATE"}, out[1][1]["duplicates"]
    assert e.sql("SELECT count(*) FROM tfai_exception WHERE subject_id = %s AND code = 'SUSPECTED_DUPLICATE' AND status = 'OPEN'", out[1][0]) == [(2,)]  # one for each reason
    r = e["A"].i.call(e["A"].owner, "supplier_document_propose", company_id=e["A"].cid, document_id=out[1][1]["document_id"], debit_account=OFFICE)
    assert r["code"] == "E-EXC-OPEN", r
    e["done"].append("duplicate")


# ---------------------------------------------------------------- one AI host after the other
@pytest.mark.req("SKL-005")
@pytest.mark.req("SKL-008")
def test_08_a_month_begun_with_claude_is_ended_with_chatgpt(e):
    after(e, "reconciliation")
    e.web("skill_release_activate")
    claude, gpt = Host(e, "Claude"), Host(e, "ChatGPT")
    t = claude.start(claude("task_create", purpose="Reconcile January 2026", skill_key="RECONCILE_MONTH_V1"))
    claude("task_checkpoint", task_id=t["task_id"], task_version=t["task_version"], checkpoint=NOTES)
    seen = gpt("task_get", task_id=t["task_id"])
    s = gpt("task_switch_provider", task_id=t["task_id"], task_version=seen["task_version"], host_label="ChatGPT")
    assert s["host_label"] == "ChatGPT" and s["checkpoint"] == NOTES
    call = dict(account_id=e["A"].acct, month="2026-01")
    assert claude.no("reconciliation_run", task_id=t["task_id"], task_version=t["task_version"], idempotency_key="late-write-1", **call) == ("E-TASK-STALE", "VERSION")
    v = {"task_id": s["task_id"], "task_version": s["task_version"]}
    run = gpt.write(v, "reconciliation_run", **call)
    # the cheque of December clears in January: the outstanding ledger entry meets its bank line
    assert by_line(run)[e.line("CHQ 104")]["class"].startswith("MATCHED"), run["items"]
    confirm_all(e["A"], run)
    rep = e.ok("reconciliation_report", **call)
    assert rep["state"] == "COMPLETE", rep["reasons"]
    d = gpt("task_checkpoint", **v, checkpoint=NOTES, state="DONE", outcome="January is reconciled",
            output={"months": [{**call, "state": "COMPLETE", "unexplained": "0.00"}], "problems": []})
    assert d["state"] == "DONE"
    e["done"].append("handoff")


# ---------------------------------------------------------------- reports and their trace
@pytest.mark.req("NFR-021")
@pytest.mark.req("TAX-024")
def test_09_the_report_shows_the_months_and_twenty_figures_are_computed_again(e):
    after(e, "adjustments", "handoff", "fx")
    bk = e["A"]
    r = e.web("output_request", report="RECONCILIATION_SUMMARY", fiscal_year=2025)  # June 1, 2025 to May 31, 2026 (OD-150)
    assert r.get("state") != "NOT_APPLICABLE", r
    e["report"] = summary(e)
    assert {x[0] for x in e["report"]["By account"]} == {"Chequing", "USD account"}
    e["lines"] = e.sql("SELECT id::text, amount_minor, effect FROM tfai_txn_line WHERE company_id = %s AND currency = 'CAD' ORDER BY posted_on, id LIMIT 24", bk.cid)
    for line, amount, effect in e["lines"]:
        e.ok("workpaper_line_add", workpaper_id=e["wp"], category="Bank", description="Copied from the statement", currency="CAD", source_type="TXN_LINE", source_id=line,
             amount=f"{(amount if effect == 'INCREASE' else -amount) / 100:.2f}")
    # the adjustment of the CPA was typed from a paper: it cannot be computed from a record, and the user stands for it
    tax = e.sql("SELECT l.id::text, t.id::text, t.value_minor, t.currency FROM tfai_workpaper_line l JOIN tfai_figure_trace t ON t.company_id = l.company_id AND t.output_id = l.id "
                "WHERE l.company_id = %s AND t.formula = 'ENTERED@1'", bk.cid)
    assert len(tax) == 1 and tax[0][2] == 12000
    assert [m["problem"] for m in check(bk.i.super_url(), bk.cid, 25)["mismatches"]] == ["UNATTESTED"]
    e.web("figure_attest", line_id=tax[0][0], trace_id=tax[0][1], value_minor=tax[0][2], currency=tax[0][3], reason="Read from the letter of the CPA")
    assert check(bk.i.super_url(), bk.cid, 25) == FIGURES
    e["done"].append("report")


FIGURES = {"checked": 25, "recomputed": 24, "entered": 1, "superseded_entered": 0, "mismatches": []}


def summary(e):
    row = e.sql("SELECT spec FROM tfai_output WHERE company_id = %s AND report = 'RECONCILIATION_SUMMARY' ORDER BY version_no DESC LIMIT 1", e["A"].cid)[0][0]
    return {s["name"]: s["rows"] for s in row["sheets"]}


# ---------------------------------------------------------------- two companies
@pytest.mark.req("CORE-001")
def test_10_nothing_of_one_company_is_reached_from_the_other(e):
    after(e, "handoff", "report")
    a, b = e["A"], e["B"]
    ids = {"source": e["february"], "snapshot": e["s1"], "task": e.sql("SELECT id::text FROM tfai_work_task WHERE company_id = %s", a.cid)[0][0],
           "statement": e.sql("SELECT id::text FROM tfai_statement WHERE company_id = %s LIMIT 1", a.cid)[0][0]}
    # the owner of the other company, in their own company with the ids of this one, and in this company
    for tool, p in (("source_get", {"source_id": ids["source"]}), ("statement_get", {"statement_id": ids["statement"]}), ("snapshot_get", {"snapshot_id": ids["snapshot"]}),
                    ("workpaper_get", {"workpaper_id": e["wp"]}), ("task_get", {"task_id": ids["task"]}),
                    ("reconciliation_run", {"account_id": a.acct, "month": "2025-12"}), ("ledger_compare", {"new_snapshot_id": ids["snapshot"]})):
        for cid in (b.cid, a.cid):
            r = b.i.call(b.owner, tool, company_id=cid, **p)
            assert r.get("ok") is False and r["code"].startswith("E-"), (tool, cid == a.cid, r)
            assert a.cid not in json.dumps({k: v for k, v in r.items() if k != "company_id"}) or cid == a.cid, r
    for table in ("tfai_source_record", "tfai_txn_line", "tfai_recon_run", "tfai_work_task", "tfai_cpa_adjustment"):
        assert b.i.sql(f"SELECT count(*) FROM {table} WHERE company_id = %s", [b.cid]) == [(0,)], table
    e["done"].append("isolation")


# ---------------------------------------------------------------- the loss and the recovery from Google Drive alone
@pytest.mark.req("OPS-003")
@pytest.mark.req("NFR-006")
def test_11_after_the_loss_the_same_company_stands_again_and_a_second_intake_creates_nothing(e):
    after(e, "coverage", "opening", "reconciliation", "fx", "adjustments", "duplicate", "handoff", "report", "isolation")
    src, tmp, a, b = e["inst"], e["tmp"], e["A"], e["B"]
    e.intake("RE_INTAKE")  # everything of the steps before is known to a run
    for x in (a, b):
        src.web_session(x.owner)
    src.manage("tfai_channel_key", TFAI_CHANNEL_KEY=CHANNEL)
    key = e["key"] = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    src.as_delivered()
    root, before, drill = tmp / "drive", tmp / "before.json", tmp / "drill.json"
    made = Agent(bk_login(src), register_agent(src, "k4-before"), root, binding_of(src), batch=50).run_cycle()
    assert made["outcome"] == "MATERIALIZED"
    src.manage("tfai_recovery_run", "before", "--out", str(before))
    was, months, periods = e.counts(), {m: e.ok("reconciliation_report", account_id=a.acct, month=m) for m in ("2025-12", "2026-01")}, e.ok("fiscal_period_list")
    t = Inst("e2r", tmp).install()
    t.drive.fake, t._subs = src.drive.fake, dict(src._subs)  # the same Google Drive and the same Google accounts
    with psycopg.connect(src.super_url("postgres"), autocommit=True) as c:
        c.execute(f'DROP DATABASE "{src.db}" WITH (FORCE)')  # the synthetic database this file made

    def step(*args):
        res = t.manage("tfai_recovery_run", *[str(x) for x in args], "--drill", drill, check=False, TFAI_RECOVER_TARGET_URL=target_url(t))
        assert res.returncode == 0, res.stdout + res.stderr
        return out_json(res)

    assert step("choose", "--folder", root, "--by", "Synthetic Operator")["set_id"] == made["set_id"]
    step("restore", "--folder", root, "--key-file", key.secret)
    for x in (a, b):
        x.i = t
        t.manage("tfai_identity_bind", "--email", x.owner["email"], "--sub", t._subs[x.owner["id"]])
    t.manage("tfai_channel_key", TFAI_CHANNEL_KEY=CHANNEL)
    register_agent(t, "k4-after")
    t.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    step("config", *[x for s in ("BACKUP_DATABASE_URL", "DATABASE_URL", "GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET", "TFAI_CHANNEL_KEY") for x in ("--secret", s)])
    for x in (a, b):
        assert t.drive.sweep(x.cid, restore=True)["complete"]
    step("references")
    got = step("compute", "--before", before)
    assert got["compared_with_the_record_before"] and got["open"] == []
    line = got["companies"][a.cid]["lineage"]
    assert line["sampled"] == 20 and line["different"] == []
    step("open")
    boxes = [tmp / "inbox-a", tmp / "inbox-b"]
    for d in boxes:
        d.mkdir()
    (boxes[0] / "february.csv").write_bytes(("date,description,amount,ref\n" + "".join(f"{d},{x},{m},\n" for d, x, m in bank("2026-02"))).encode())
    got = step("intake", "--inbox", f"{a.cid}={boxes[0]}", "--inbox", f"{b.cid}={boxes[1]}")
    assert (got["companies"][a.cid]["already_registered"], got["companies"][a.cid]["new"]) == (1, 0)

    # nothing is written before the company is released; the ledger export of that day releases it
    assert quarantine(a) == "QUARANTINED"
    r = release(a, snapshot_id=e.snapshot(e["fix"], e["aje"], end=None))  # an export up to today
    assert r["ok"] and quarantine(a) == "RELEASED", r
    r = release(b, snapshot_id=b.snapshot([])["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED", r
    step("companies")
    assert step("finish", "--folder", root)["result"] == "PASSED"
    t.accept_invoices().accept_lines()

    # the same results, and no second record from the same files
    assert e.ok("fiscal_period_list")["periods"] == periods["periods"]
    for m, rep in months.items():
        now = e.ok("reconciliation_report", account_id=a.acct, month=m)
        assert (now["statement"], now["unexplained"], [x["class"] for x in now["items"]]) == (rep["statement"], rep["unexplained"], [x["class"] for x in rep["items"]])
    assert check(t.super_url(), a.cid, 25) == FIGURES
    again = e.intake("RE_INTAKE")["against_run"]
    assert again["no_new_facts"] is True and again["new_documents"] == [], again
    body = (boxes[0] / "february.csv").read_bytes()
    src2 = t.register(a.usr, a.cid, body, "february once more.csv", "text/csv")
    assert e.sql("SELECT identity_state FROM tfai_source_record WHERE id = %s", src2) == [("EXACT_DUPLICATE",)]
    assert e.counts()[1:] == was[1:]
    e["done"].append("recovery")


@pytest.mark.req("REL-005")
def test_12_the_correction_of_the_reconciliation_is_reversible(tmp_path, bootstrapped):
    inst = Inst("e2v", tmp_path).install()
    pw = tmp_path / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-e2v"), "--password-file", str(pw))
    text = ("SELECT (SELECT schema_head FROM tfai_instance), (SELECT md5(pg_get_functiondef(oid)) FROM pg_proc WHERE proname = 'tfai_recon_run_do'), "
            "(SELECT description FROM tfai_tool WHERE name = 'settings_change_list')")
    now = inst.sql(text)[0]
    inst.manage("migrate", "--database", "operator", "banking", "0045_recovery")
    was = inst.sql(text)[0]
    assert (now[0], was[0]) == (82, 59) and was[1] != now[1]
    assert was[2] == "Earlier settings change proposals of the company, read only." and "settings_get" in now[2]  # UL-048
    inst.manage("migrate", "--database", "operator", "banking")
    assert inst.sql(text)[0] == now
