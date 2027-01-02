"""Step 6 (R-137, R-219, R-220, R-225 to R-230; criteria 5.26 to 5.29, 5.32, 19.9, 4.42, 4.43, 19.4): the areas for papers and the overview, asked of the database.

One company with four accounts, statements with a gap, slips, and papers in the folders of the Inbox; then a CPA with companies of different
year-ends on the platform, and what the user of such a company gets of a result before and after its release. The pages stand in
worker/test/platform_parts.test.mjs and platform_people.test.mjs. Synthetic data only."""
import json
from datetime import datetime, timezone

import pytest

from .platform_world import platform
from .step5_world import AFTER, at, company, new_account, statement, web
from .test_r1c_clients import did, use
from .test_rights import ai, by, me, sign_in
from .test_wp15_registers import paper, put


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    w = company(tmp_path_factory, "area", bank=None, card=[("2026-01-10", "Synthetic paper shop", "-40.00")])
    bk = w["bk"]
    w["savings"] = new_account(bk, "7781", name="Savings")
    w["invest"] = new_account(bk, "7782", kind="OTHER_ASSET", name="Brokerage")
    statement(w, bk.acct, [("2026-01-05", "Synthetic customer", "100.00")], "10000.00", "2026-01-01", "2026-01-31")
    statement(w, bk.acct, [("2026-03-05", "Synthetic supplier", "-50.00")], "10100.00", "2026-03-01", "2026-03-31")
    at(w["inst"], AFTER)
    return w


# 5.28
def test_each_account_stands_with_its_statements_and_the_months_that_are_missing(aw):
    r = web(aw, "area_banking", fiscal_year=2026)
    by_name = {a["name"]: a for a in r["accounts"]}
    assert {a["kind"] for a in r["accounts"]} == {"BANK", "CARD", "OTHER_ASSET"} and by_name["Brokerage"]["kind"] == "OTHER_ASSET"
    main = next(a for a in r["accounts"] if a["account_id"] == aw["bk"].acct)
    assert [(s["from"], s["to"]) for s in main["statements"]] == [("2026-03-01", "2026-03-31"), ("2026-01-01", "2026-01-31")]
    assert [(m["from"], m["to"]) for m in main["missing"]] == [("2026-02-01", "2026-02-28"), ("2026-04-01", "2026-12-31")]
    assert main["statements"][0]["name"].startswith("st-") and main["statements"][0]["lines"] == 1
    assert by_name["Savings"]["statements"] == [] and "last" not in by_name["Savings"]
    assert r["files"] == []  # both files belong to an account


# 5.26, 5.27, 5.29, 5.32
def test_a_paper_stands_in_its_area_and_in_no_other(aw):
    t5 = put(aw, "SLIP", source=paper(aw, "T5 Harbour.pdf", "2026/25-Tax-Form"), type="T5", issuer="Harbour Bank", tax_year="2026", currency="CAD", boxes={"13": "150.00"})
    put(aw, "SLIP", type="T5", issuer="Lakeside Trust", tax_year="2025", currency="CAD", boxes={"13": "25.00"})
    folders = {k: f for k, f in aw["inst"].sql("SELECT kind, folder FROM tfai_inbox_kinds()")}
    for name, kind in (("Notice of assessment.pdf", "CRA_REPORT"), ("T2 return.pdf", "CPA_REPORT"), ("Working papers.pdf", "CPA_REPORT"), ("Articles.pdf", "CORPORATION")):
        paper(aw, name, f"2026/{folders[kind]}")
    paper(aw, "Older return.pdf", f"2025/{folders['CPA_REPORT']}")  # a paper of another year
    seen = {a: web(aw, "area_files", area=a, fiscal_year=2026) for a in ("CRA", "SLIPS", "COMPANY", "CPA")}
    names = {a: sorted(f["name"] for f in r["files"]) for a, r in seen.items()}
    assert names == {"CRA": ["Notice of assessment.pdf"], "SLIPS": ["T5 Harbour.pdf"], "COMPANY": ["Articles.pdf"], "CPA": ["Notice of assessment.pdf", "T2 return.pdf", "Working papers.pdf"]}
    slips = seen["SLIPS"]["slips"]
    assert [(s["issuer"], s["tax_year"], s["boxes"][0]["value"]) for s in slips] == [("Harbour Bank", 2026, 15000), ("Lakeside Trust", 2025, 2500)]
    assert (slips[0]["item_id"], slips[0]["file"]) == (t5, "T5 Harbour.pdf") and slips[0]["boxes"][0]["role"]
    older = next(f for f in web(aw, "area_files", area="CPA")["files"] if f["name"] == "Older return.pdf")  # all years together
    assert older["year"] == 2025
    assert aw["inst"].web_call(aw["bk"].owner, "area_files", company_id=aw["bk"].cid, area="CPA", fiscal_year=2025)["code"] == "E-OUTPUT-YEAR"  # before its first year
    # a company document gets its kind, its day and its end; the entry of another area is refused
    doc = seen["COMPANY"]["files"][0]["source_id"]
    web(aw, "company_document_set", source_id=doc, kind="ARTICLES", title="Articles of the company", day="2020-02-03", valid_to="2027-04-30")
    got = web(aw, "area_files", area="COMPANY")["files"][0]["document"]
    assert {k: got[k] for k in ("kind", "title", "day", "valid_to")} == {"kind": "ARTICLES", "title": "Articles of the company", "day": "2020-02-03", "valid_to": "2027-04-30"}
    bk = aw["bk"]
    no = lambda **p: aw["inst"].web_call(bk.owner, "company_document_set", company_id=bk.cid, **p)["code"]  # noqa: E731
    assert no(source_id=seen["CRA"]["files"][0]["source_id"], kind="ARTICLES") == "E-NOT-FOUND"
    assert no(source_id=doc, kind="ARTICLES", day="2020-02-03", valid_to="2019-01-01") == "E-INPUT-DATE"
    assert no(source_id=doc, kind="SOMETHING") == "E-INPUT"


# 19.4
def test_the_request_for_a_statement_ends_by_itself_when_it_is_there(aw):
    inst, bk = aw["inst"], aw["bk"]
    web(aw, "client_set", gmail="pat.example@gmail.com", month_limit="10", ask_days="7")
    asked = lambda: dict(inst.sql("SELECT ref, state FROM tfai_client_todo WHERE company_id = %s AND kind = 'PAPER'", [bk.cid]))  # noqa: E731
    february = f"STATEMENT:{bk.acct}:2026-02-01"
    inst.sql("SELECT tfai_paper_ask()")
    before = asked()
    assert before[february] == "OPEN" and f"STATEMENT:{bk.acct}:2026-01-01" not in before
    inst.sql("SELECT tfai_paper_ask()")
    assert asked() == before
    statement(aw, bk.acct, [("2026-02-05", "Synthetic customer", "20.00"), ("2026-02-06", "Synthetic supplier", "-20.00")], "10100.00", "2026-02-01", "2026-02-28")
    inst.sql("SELECT tfai_paper_ask()")
    assert asked() == {**before, february: "CLOSED"}


@pytest.fixture(scope="module")
def ow(tmp_path_factory, bootstrapped):
    w = platform(tmp_path_factory, "ovw")
    ada = w["s"]["ada"]
    for k, n, end, start in (("K4", "RGO", "06-30", "2025-07-01"), ("K5", "RGP", "03-31", "2025-04-01")):
        w[k] = did(use(w, ada, "company_create", legal_name=f"CO-{n} Synthetic", code=n))["company_id"]
        w["inst"].settle(me(w, "ada"), "profile_set", company_id=w[k], fiscal_year_end=end, fiscal_period_start=start, functional_currency="CAD")
    return w


# 19.9
def test_the_companies_stand_in_the_order_of_the_next_year_end(ow):
    at(ow["inst"], datetime(2027, 1, 15, 15, tzinfo=timezone.utc))
    try:
        sign_in(ow, "ada")
        r = did(by(ow, "ada", "work_overview"))
        assert [(c["legal_name"], c["next_end"]) for c in r["companies"]] == [("CO-RGP Synthetic", "2027-03-31"), ("CO-RGO Synthetic", "2027-06-30"), ("CO-RGK Synthetic", "2027-12-31"), ("CO-RGL Synthetic", "2027-12-31")]
        assert all(c.get("open_year") for c in r["companies"])  # each has a year that is over and not finished
        assert ow["O1"] not in json.dumps(r)
    finally:
        ow["inst"].sql("DELETE FROM tfai_clock_override")
        sign_in(ow, "ada")


# 4.42, 4.43
def test_a_user_gets_a_result_only_in_the_version_that_was_released(ow):
    inst = ow["inst"]
    sign_in(ow, "uma")
    # GST/HST and the reconciliation too, by whatever way they are asked for; her own invoices and pays are compared for her as before
    for tool, more in (("tax_worksheets", {}), ("tax_compare", {}), ("paper_list", {}), ("gst_list", {}), ("gst_list", {"details": True}), ("reconcile_list", {}), ("reconcile_list", {"interim": True}),
                       ("check_list", {}), ("check_list", {"what": "CRA"}), ("check_list", {"what": "LEDGER"})):
        r = did(by(ow, "uma", tool, "K1", fiscal_year=2026, **more))
        assert r["held"] is True and "amount" not in json.dumps(r) and "_minor" not in json.dumps(r), (tool, r)
        assert not {"periods", "account", "instalments", "problems", "items", "groups", "run", "check", "checks"} & set(r), (tool, r)
        assert tool == "tax_compare" or "held" not in by(ow, "ada", tool, "K1", fiscal_year=2026, **more), tool
    for what in ("INVOICES", "PAYROLL"):
        assert "held" not in did(by(ow, "uma", "check_list", "K1", fiscal_year=2026, what=what))

    def order():
        did(ai(ow, "ada", "output_request", "K1", report="MISSING_DOCUMENTS", fiscal_year=2026))
        # as the Worker leaves it after it wrote the files
        inst.sql("UPDATE tfai_output SET state = 'WRITTEN', closed_at = tfai_clock() WHERE company_id = %s AND state = 'REQUESTED'", [ow["K1"]])
        return inst.sql("SELECT id::text FROM tfai_output WHERE company_id = %s AND report = 'MISSING_DOCUMENTS' ORDER BY version_no DESC LIMIT 1", [ow["K1"]])[0][0]

    def shown():
        return {v["output_id"]: v["released"] for v in did(by(ow, "uma", "output_list", "K1"))["versions"]}
    first = order()
    assert shown() == {first: False}
    assert did(by(ow, "ada", "result_release", "K1", output_ids=[first]))["released"] == 1
    inst.sql("UPDATE tfai_output SET spec_sha256 = encode(sha256('synthetic earlier content'), 'hex') WHERE id = %s", [first])  # its figures have changed since
    second = order()
    assert first != second and shown() == {first: True, second: False}
    assert did(by(ow, "ada", "result_release", "K1", output_ids=[second]))["released"] == 1
    assert shown() == {first: True, second: True}
    for v in (first, second):
        assert by(ow, "uma", "result_release", "K1", output_ids=[v])["code"] == "E-AUTH-ROLE"


# 4.42
def test_an_adjusting_entry_of_the_cpa_does_not_stand_in_the_day_of_the_ledger_for_the_user(ow):
    text = ow["inst"].sql("SELECT pg_get_functiondef('public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)'::regprocedure)")[0][0]
    assert text.count("b.origin <> 'CPA' OR NOT public.tfai_held(p_company, p_user)") == 1
    assert did(by(ow, "uma", "ledger_papers", "K1", fiscal_year=2026, day="2026-05-20"))["entries"] == []
