"""B-13 workpapers through the H-1 tools (FSD 0.3 FC-07.01–07.05; T06-01…T06-06, T10-03). Synthetic data only."""
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user
from .mcp import attest_figure, code, ok, settle
from .test_b03_membership import create_self, grant
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_h1_sources import register


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b13")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-AB", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    out = {"u": u}
    for key, owner, name in (("A", "OWNER-A", "CO-A Workpaper Synthetic"), ("B", "OWNER-B", "CO-B Workpaper Synthetic")):
        cid = create_self(u[owner], name)
        add_member(cid, u["CPA-AB"])
        settle(u[owner], "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
           functional_currency="CAD")
        tpl = ok(u[owner], "workpaper_template_list", company_id=cid)["templates"]
        gen = [t for t in tpl if t["template_id"] == "GENERIC_DRAFT_V1"][0]
        ok(u[owner], "workpaper_template_activate", company_id=cid, template_id="GENERIC_DRAFT_V1",
           template_sha256=gen["sha256"])
        out[key] = cid
    add_member(out["A"], u["USER-A"])
    out["src"] = register(u["USER-A"], out["A"], b"Synthetic receipt OFFICE 40.00 CANARY-WPA\n",
                          f"r-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    acct = settle(u["USER-A"], "account_register", company_id=out["A"], kind="BANK", currency="CAD", institution="Synthetic",
              display_name="Chq", identifier="1111")["account_id"]
    m = ok(u["USER-A"], "mapping_create", company_id=out["A"], kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    s = register(u["USER-A"], out["A"], csv_bytes(("date", "description", "amount", "ref"), [("2026-05-03", "Synthetic rent", "-900.00", "")]),
                 f"s-{uuid.uuid4().hex[:6]}.csv", "text/csv")["source_id"]
    st = ok(u["USER-A"], "statement_import", company_id=out["A"], source_id=s, account_id=acct, mapping_id=m,
            period_start="2026-05-01", period_end="2026-05-31", opening="900.00", closing="0.00")["statement_id"]
    out["line"] = str(super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    return out


def workpaper(fx, cid="A", who="USER-A"):
    return ok(fx["u"][who], "workpaper_create", company_id=fx[cid], template_id="GENERIC_DRAFT_V1",
              title="Synthetic 2026 expense summary", period_start="2026-01-01", period_end="2026-12-31")


def line(fx, wp, who="USER-A", cid="A", **kw):
    return ok(fx["u"][who], "workpaper_line_add", company_id=fx[cid], workpaper_id=wp["workpaper_id"], **kw)


@pytest.mark.tid("T06-01")
def test_generic_workpaper_from_sources_and_one_assumption(fx):
    wp = workpaper(fx)
    assert wp["label"] == "DRAFT" and wp["template_id"] == "GENERIC_DRAFT_V1" and wp["profile_version_no"] == 1
    line(fx, wp, category="Office", description="Receipt", amount="40.00", currency="CAD", source_type="SOURCE",
         source_id=fx["src"])
    line(fx, wp, category="Rent", description="May rent", amount="900.00", currency="CAD", source_type="TXN_LINE",
         source_id=fx["line"], tax_status="CPA_CONFIRMATION_REQUIRED")
    line(fx, wp, category="Home office", description="Estimated share", amount="250.00", currency="CAD",
         assumption_text="Synthetic 10% of floor area, owner estimate")
    got = ok(fx["u"]["CPA-AB"], "workpaper_get", company_id=fx["A"], workpaper_id=wp["workpaper_id"])
    assert got["label"] == "DRAFT" and got["template_sha256"] and got["stale"] is False
    rows = {r["category"]: r for r in got["lines"]}
    assert (rows["Office"]["amount_minor"], rows["Rent"]["amount_minor"], rows["Home office"]["amount_minor"]) == (4000, 90000, 25000)
    assert rows["Home office"]["is_assumption"] is True and rows["Office"]["source_type"] == "SOURCE"
    assert rows["Rent"]["tax_status"] == "CPA_CONFIRMATION_REQUIRED" and rows["Office"]["tax_status"] == "DRAFT"


@pytest.mark.tid("T06-02")
def test_a_line_with_neither_source_nor_assumption_is_refused(fx):
    wp = workpaper(fx)
    assert code(fx["u"]["USER-A"], "workpaper_line_add", company_id=fx["A"], workpaper_id=wp["workpaper_id"],
                category="X", description="Y", amount="1.00", currency="CAD") == "E-WP-UNSOURCED"
    assert code(fx["u"]["USER-A"], "workpaper_line_add", company_id=fx["A"], workpaper_id=wp["workpaper_id"],
                category="X", description="Y", amount="1.00", currency="CAD", source_type="SOURCE",
                source_id=str(uuid.uuid4())) == "E-NOT-FOUND"
    with app_tx(user=fx["u"]["USER-A"], company=fx["A"]) as conn:  # the database refuses it too
        with pytest.raises(psycopg.Error):
            conn.execute("INSERT INTO tfai_workpaper_line (company_id, workpaper_id, line_no, category, description, "
                         "amount_minor, currency, is_assumption, created_by) VALUES (%s, %s, 99, 'X', 'Y', 1, 'CAD', false, %s)",
                         [fx["A"], wp["workpaper_id"], fx["u"]["USER-A"].pk])


@pytest.mark.tid("T06-03", "T06-04")
def test_the_one_user_records_the_cpa_conclusion_and_it_confirms_nothing_else(fx):
    """FU-35: RECORD_CPA_CONCLUSION belongs to the one role (the single user, Owner or CPA); the R0 refusal of Owners
    and Users (T06-04) is retired. A conclusion still confirms nothing but the line."""
    wp = workpaper(fx)
    ln = line(fx, wp, category="Rent", description="May rent", amount="900.00", currency="CAD", source_type="TXN_LINE",
              source_id=fx["line"], tax_status="CPA_CONFIRMATION_REQUIRED")
    assert super_sql("SELECT tax_status FROM tfai_workpaper_line WHERE id = %s", [ln["line_id"]])[0][0] == \
        "CPA_CONFIRMATION_REQUIRED"
    assert code(fx["u"]["CPA-AB"], "workpaper_conclude", company_id=fx["A"], line_id=ln["line_id"], note="") == "E-INPUT-NOTE"
    c = ok(fx["u"]["CPA-AB"], "workpaper_conclude", company_id=fx["A"], line_id=ln["line_id"],
           note="Synthetic: rent supported by lease and bank line")
    assert c["tax_status"] == "CPA_CONFIRMED"
    got = ok(fx["u"]["OWNER-A"], "workpaper_get", company_id=fx["A"], workpaper_id=wp["workpaper_id"])
    assert got["lines"][0]["conclusions"][0]["note"].startswith("Synthetic: rent")
    assert super_sql("SELECT count(*) FROM tfai_confirmation WHERE company_id = %s AND actor_id = %s",
                     [fx["A"], fx["u"]["CPA-AB"].pk]) == [(0,)]  # the conclusion confirmed nothing else
    ln2 = line(fx, wp, category="Misc", description="z", amount="1.00", currency="CAD", assumption_text="synthetic")
    with app_tx(user=fx["u"]["USER-A"], company=fx["A"]) as conn:  # status changes only through a conclusion
        with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
            conn.execute("UPDATE tfai_workpaper_line SET tax_status = 'CPA_CONFIRMED' WHERE id = %s", [ln2["line_id"]])


def test_an_edit_supersedes_the_line_and_resets_its_status(fx):
    wp = workpaper(fx)
    ln = line(fx, wp, category="Rent", description="May rent", amount="900.00", currency="CAD", source_type="TXN_LINE",
              source_id=fx["line"])
    ok(fx["u"]["CPA-AB"], "workpaper_conclude", company_id=fx["A"], line_id=ln["line_id"], note="Synthetic ok")
    # R1A2-REV-007 (WP-03 D-46): a line citing a statement line carries its amount (here the -900.00 outflow itself)
    ed = line(fx, wp, category="Rent", description="May rent corrected", amount="-900.00", currency="CAD",
              source_type="TXN_LINE", source_id=fx["line"], supersedes_line_id=ln["line_id"])
    got = ok(fx["u"]["USER-A"], "workpaper_get", company_id=fx["A"], workpaper_id=wp["workpaper_id"])
    assert [(r["line_id"], r["tax_status"]) for r in got["lines"]] == [(ed["line_id"], "DRAFT")]
    assert code(fx["u"]["USER-A"], "workpaper_line_add", company_id=fx["A"], workpaper_id=wp["workpaper_id"], category="Rent",
                description="fork", amount="1.00", currency="CAD", assumption_text="x",
                supersedes_line_id=ln["line_id"]) == "E-WP-SUPERSEDED"
    assert code(fx["u"]["CPA-AB"], "workpaper_conclude", company_id=fx["A"], line_id=ln["line_id"],
                note="late") == "E-WP-SUPERSEDED"


@pytest.mark.tid("T06-05", "T10-03")
def test_draft_export_is_labelled_complete_and_single_company(fx):
    wpb = workpaper(fx, cid="B", who="OWNER-B")
    line(fx, wpb, who="OWNER-B", cid="B", category="CANARY-COB", description="B only", amount="5.00", currency="CAD",
         assumption_text="synthetic")
    wp = workpaper(fx)
    office = line(fx, wp, category="Office", description="Receipt", amount="40.00", currency="CAD", source_type="SOURCE",
                  source_id=fx["src"])
    home = line(fx, wp, category="Home office", description="Estimated share", amount="250.00", currency="CAD",
                assumption_text="Synthetic 10% of floor area", tax_status="CPA_CONFIRMATION_REQUIRED")
    # R1A2-REV-007 (WP-03 D-46): figures entered against a source or as an assumption are exported only once the user
    # has attested them in the web app
    assert code(fx["u"]["USER-A"], "workpaper_export", company_id=fx["A"], workpaper_id=wp["workpaper_id"]) == \
        "E-TRACE-MISSING"
    for ln in (office, home):
        attest_figure(fx["u"]["USER-A"], fx["A"], ln["line_id"])
    ex = ok(fx["u"]["USER-A"], "workpaper_export", company_id=fx["A"], workpaper_id=wp["workpaper_id"])
    md, csv_text = ex["markdown"], ex["csv"]
    assert md.startswith("# DRAFT") and "DRAFT — NOT FILED — NOT TAX ADVICE" in md
    assert "GENERIC_DRAFT_V1" in md and "Profile version: 1" in md and str(fx["src"]) in md
    assert "Assumptions" in md and "Synthetic 10% of floor area" in md and "Unresolved" in md
    assert csv_text.splitlines()[0].startswith("label,line_no,category") and "DRAFT" in csv_text.splitlines()[1]
    for text in (md, csv_text):  # T10-03
        assert "CANARY-COB" not in text and str(fx["B"]) not in text and "CO-B" not in text
    assert code(fx["u"]["OWNER-B"], "workpaper_export", company_id=fx["B"], workpaper_id=wp["workpaper_id"]) == "E-NOT-FOUND"
    settle(fx["u"]["OWNER-A"], "profile_set", company_id=fx["A"], fiscal_year_end="12-31", fiscal_period_start="2026-02-01",
       functional_currency="CAD")
    assert ok(fx["u"]["USER-A"], "workpaper_export", company_id=fx["A"], workpaper_id=wp["workpaper_id"])["stale"] is True


@pytest.mark.tid("T06-06")
def test_domain_templates_cannot_be_activated(fx):
    tpl = ok(fx["u"]["OWNER-A"], "workpaper_template_list", company_id=fx["A"])["templates"]
    domain = [t for t in tpl if t["template_id"] != "GENERIC_DRAFT_V1"]
    assert domain and all(t["enabled"] is False for t in domain)
    for t in domain:
        assert code(fx["u"]["OWNER-A"], "workpaper_template_activate", company_id=fx["A"], template_id=t["template_id"],
                    template_sha256=t["sha256"]) == "E-TEMPLATE-DISABLED"
    gen = [t for t in tpl if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    assert code(fx["u"]["OWNER-A"], "workpaper_template_activate", company_id=fx["A"], template_id="GENERIC_DRAFT_V1",
                template_sha256="0" * 64) == "E-VER-STALE"
    assert gen["enabled"] is True
