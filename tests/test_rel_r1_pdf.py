"""REL-R1-USE-002 and -003 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 8): the user's documents are PDFs. A
bank statement and the ledger's reports are read by the AI host from the Processed copy through its own Drive connector
(file id and revision; no attachment, no CSV), confirmed by the user and imported (FSD 1.0 Part B FU-3 items 2 and 4,
FU-17, FU-18; INT-001, YIN-007, LED-002, LED-010).

Every PDF is registered from the Inbox by the automation agent; K3 never sees its text. Synthetic data only."""
import csv
import io
import uuid

import pytest

from .test_rel_r1_use import MARCH, arrive, designate, drive_world, first_use, journal, snap_args
from .test_wp02_intake import PDF
from .test_wp03_dependency import val
from .test_wp03_formats import source, start
from .test_wp05_match import CHQ

# The general ledger report as printed: account sections with a starting balance, the entries with the running balance, a
# totals line and a balance change; the host writes the account of the section on every row.
GL_ROWS = [[
    ["date", "account", "description", "debit", "credit", "balance"],
    ["", CHQ, "Starting Balance", "", "", "10000.00"],
    ["2026-03-03", CHQ, "OFFICE DEPOT", "", "84.10", "9915.90"],
    ["2026-03-12", CHQ, "DEPOSIT INV-2001", "2500.00", "", "12415.90"],
], [
    ["2026-03-25", CHQ, "MONTHLY FEE", "", "20.00", "12395.90"],
    ["", CHQ, "Totals and Ending Balance", "2500.00", "104.10", "12395.90"],
    ["", CHQ, "Balance Change", "", "", "2395.90"],
    ["", "5010", "Starting Balance", "", "", "0.00"],
    ["2026-03-03", "5010", "Office supplies, paper", "84.10", "", "84.10"],
    ["", "5010", "Totals and Ending Balance", "84.10", "0.00", "84.10"],
    ["", "5010", "Balance Change", "", "", "84.10"],
]]
GL_HEAD = [("as_of", "2026-03-31"), ("period_start", "2026-01-01")]
TB_ROWS = [[["account", "name", "debit", "credit"], ["1010", "Chequing", "5000.00", ""],
            ["2000", "Accounts payable", "", "800.00"], ["3000", "Equity", "", "4200.00"],
            ["Total", "", "5000.00", "5000.00"]]]
COA_ROWS = [[["code", "name", "type", "active"], ["1010", "Chequing", "Asset", "yes"],
             ["4000", "Sales, services", "Income", "yes"]]]
AGING_ROWS = [[["party", "current", "days_1_30", "total"], ["Synthetic Client A", "100.00", "50.00", "150.00"],
               ["Synthetic Client B", "0.00", "25.00", "25.00"], ["Total", "100.00", "75.00", "175.00"]]]


def line(cells):
    out = io.StringIO()
    csv.writer(out, lineterminator="").writerow(cells)
    return out.getvalue()


def table(pages, **kw):
    return {"pages": [{"page": n, "rows": [line(r) for r in rows]} for n, rows in enumerate(pages, 1)],
            "page_count": len(pages), **(kw or {"confidence": 0.98})}


def put(pages, page, row, col, value):
    """The pages with one cell read differently."""
    out = [[list(r) for r in p] for p in pages]
    out[page][row][col] = value
    return out


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "pdf")


@pytest.fixture
def pw(fw):
    return first_use(fw)


def pdf(fw, co, name):
    """A PDF as in real use: registered from the Inbox by the agent; no text of it reaches K3."""
    start(fw, co)
    return source(fw, co, f"%PDF-1.4 synthetic {name} {uuid.uuid4().hex}".encode(), media=PDF, name=name)


def read(w, doc, kind, values, **kw):
    """The AI host read the Processed copy through its own Drive connector: file id and revision, no attachment."""
    sid, copy = doc
    return w["i"].ok(w["own"], "extraction_submit", company_id=w["cid"], source_id=sid, copy_file_id=copy["file_id"],
                     host="claude", model="synthetic-model-1", observed_revision=copy["m1"]["head_revision"],
                     classification={"kind": kind, "evidence": ["heading"]},
                     values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)], **kw)


def confirm(w, rec):
    res = w["i"].web_call(w["own"], "extraction_confirm", company_id=w["cid"], record_id=rec["record_id"],
                          decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM",
                                      "page_seen": v["locator"]["page"]} for v in rec["values"] if v["present"]])
    assert res.get("ok") is True, res


def refused(w, tool, **args):
    out = w["i"].call(w["own"], tool, company_id=w["cid"], **args)
    assert out.get("ok") is not True, out
    return out["code"], out.get("field")


def report(w, doc, pages, head, kind, **kw):
    rec = read(w, doc, "LEDGER_EXPORT", head, table=table(pages), **kw)
    confirm(w, rec)
    return rec, w["i"].ok(w["own"], "ledger_report_import", company_id=w["cid"], record_id=rec["record_id"], kind=kind)


def statement(w, fw, doc=None):
    """The March statement read by the AI host from ``doc`` (a PDF unless given), confirmed and imported."""
    vals = [("period_start", "2026-03-01"), ("period_end", "2026-03-31"), ("opening_balance", "10000.00"),
            ("closing_balance", "12395.90")]
    for n, (d, t, a) in enumerate(MARCH, 1):
        vals += [(f"line.{n}.date", d), (f"line.{n}.amount", a), (f"line.{n}.description", t)]
    rec = read(w, doc or pdf(fw, w["co"], "statement.pdf"), "BANK_STATEMENT", vals, account_last4="4321")
    assert rec["binding"] == "BOUND", rec
    args = dict(company_id=w["cid"], record_id=rec["record_id"])
    assert w["i"].code(w["own"], "statement_import", **args) == "E-VALUE-UNCONFIRMED"
    confirm(w, rec)
    st = w["i"].ok(w["own"], "statement_import", **args)
    assert st["balance_state"] == "BALANCED", st


def reconcile(w):
    i, args = w["i"], dict(company_id=w["cid"], account_id=w["acct"], month="2026-03")
    run = i.ok(w["own"], "reconciliation_run", **args)
    for (item,) in i.sql("SELECT id FROM tfai_recon_item WHERE run_id = %s AND "
                         "tfai_recon_item_state(company_id, id, class) = 'PROPOSED'", [run["run_id"]]):
        i.dok(w["own"], "match_resolve", company_id=w["cid"], item_id=str(item), decision="CONFIRM")
    return run, i.ok(w["own"], "reconciliation_report", **args)


def counts(w):
    return w["i"].sql("SELECT (SELECT count(*) FROM tfai_ledger_report WHERE company_id = %s), "
                      "(SELECT count(*) FROM tfai_ledger_snapshot WHERE company_id = %s)", [w["cid"], w["cid"]])[0]


@pytest.mark.req("INT-001")
@pytest.mark.req("BNK-006")
@pytest.mark.req("LED-002")
def test_a_month_is_reconciled_from_two_pdfs_read_from_drive(fw, pw):
    """The statement and the general ledger are PDFs: no CSV, no attachment, one complete reconciliation."""
    i, own, cid = pw["i"], pw["own"], pw["cid"]
    statement(pw, fw)
    rec = read(pw, pdf(fw, pw["co"], "ledger.pdf"), "LEDGER_EXPORT", GL_HEAD, table=table(GL_ROWS))
    assert rec["binding"] == "BOUND", rec
    rows = [v for v in rec["values"] if v["key"].startswith("row.")]
    assert len(rows) == 11 and {(v["key"], v["locator"]["page"]) for v in rows} >= {("row.1", 1), ("row.5", 2)}, rows
    args = dict(company_id=cid, record_id=rec["record_id"], kind="GL_DETAIL")
    assert i.code(own, "ledger_report_import", **args) == "E-VALUE-UNCONFIRMED"
    assert counts(pw) == (0, 0)
    confirm(pw, rec)
    gl = i.ok(own, "ledger_report_import", **args)
    assert (gl["outcome"], gl["row_count"], gl["record_id"]) == ("RECORDED", 4, rec["record_id"]), gl
    again = i.ok(own, "ledger_report_import", **args)
    assert (again["outcome"], again["snapshot_id"]) == ("UNCHANGED", gl["snapshot_id"]), again
    run, rep = reconcile(pw)
    assert run["snapshot_id"] == gl["snapshot_id"], run
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"]) == ("COMPLETE", True, []), rep


@pytest.mark.req("INT-001")
@pytest.mark.req("LED-010")
def test_the_other_ledger_reports_are_imported_from_a_pdf(fw, pw):
    i, own, cid, co = pw["i"], pw["own"], pw["cid"], pw["co"]
    _, coa = report(pw, pdf(fw, co, "coa.pdf"), COA_ROWS, [("as_of", "2026-03-31")], "CHART_OF_ACCOUNTS")
    assert (coa["outcome"], coa["row_count"]) == ("RECORDED", 2), coa
    one = [[[c for n, c in enumerate(r) if n != 1] for r in GL_ROWS[0] + GL_ROWS[1][:3]]]  # a report of one account
    _, gl = report(pw, pdf(fw, co, "gl.pdf"), one, [*GL_HEAD, ("account_code", CHQ)], "GL_DETAIL")
    assert (gl["outcome"], gl["row_count"], gl["account_code"]) == ("RECORDED", 3, CHQ), gl
    _, ag = report(pw, pdf(fw, co, "aged.pdf"), AGING_ROWS, [("as_of", "2026-03-31")], "AR_AGING")
    assert (ag["outcome"], ag["row_count"]) == ("RECORDED", 2), ag
    rec = read(pw, pdf(fw, co, "tb.pdf"), "LEDGER_EXPORT", [("as_of", "2026-03-31")], table=table(TB_ROWS))
    args = dict(company_id=cid, record_id=rec["record_id"])
    assert i.code(own, "trial_balance_import", **args) == "E-VALUE-UNCONFIRMED"
    confirm(pw, rec)
    tb = i.ok(own, "trial_balance_import", **args)
    assert i.sql("SELECT row_count, record_id::text, as_of::text FROM tfai_ledger_report WHERE company_id = %s "
                 "AND kind = 'TRIAL_BALANCE'", [cid]) == [(3, rec["record_id"], "2026-03-31")], tb


@pytest.mark.req("INT-001")
@pytest.mark.parametrize("change, answer", [
    ((0, 2, 4, "94.10"), ("E-LEDGER-BALANCE", "row 3")),   # a figure misread
    ((1, 3, 2, "Something else"), None),                   # an undated row that is no balance line
    ((0, 1, 2, "Totals and Ending Balance"), None),        # no opening balance
], ids=["figure", "undated", "opening"])
def test_a_misread_ledger_page_is_refused_before_anything_is_confirmed(fw, pw, change, answer):
    rec = read(pw, pdf(fw, pw["co"], "gl.pdf"), "LEDGER_EXPORT", GL_HEAD, table=table(put(GL_ROWS, *change)))
    got = refused(pw, "ledger_report_import", record_id=rec["record_id"], kind="GL_DETAIL")
    assert got[0] != "E-VALUE-UNCONFIRMED" and (answer is None or got == answer), got
    assert counts(pw) == (0, 0)


@pytest.mark.req("INT-001")
def test_a_page_left_out_of_the_reading_is_refused(fw, pw):
    rec = read(pw, pdf(fw, pw["co"], "gl.pdf"), "LEDGER_EXPORT", GL_HEAD, table=table(GL_ROWS[:1]))
    assert refused(pw, "ledger_report_import", record_id=rec["record_id"], kind="GL_DETAIL") == (
        "E-LEDGER-BALANCE", f"account {CHQ}")
    short = [[r for n, r in enumerate(TB_ROWS[0]) if n != 3]]  # an account left out, the printed total kept
    rec = read(pw, pdf(fw, pw["co"], "tb.pdf"), "LEDGER_EXPORT", [("as_of", "2026-03-31")], table=table(short))
    assert refused(pw, "trial_balance_import", record_id=rec["record_id"]) == ("E-LEDGER-BALANCE", "row 4")
    aged = put(AGING_ROWS, 0, 3, 3, "185.00")
    rec = read(pw, pdf(fw, pw["co"], "aged.pdf"), "LEDGER_EXPORT", [("as_of", "2026-03-31")], table=table(aged))
    assert refused(pw, "ledger_report_import", record_id=rec["record_id"], kind="AR_AGING") == ("E-LEDGER-BALANCE", "row 4")
    assert counts(pw) == (0, 0)


@pytest.mark.req("INT-001")
def test_the_reading_alone_says_what_the_report_is(fw, pw):
    i, own, cid = pw["i"], pw["own"], pw["cid"]
    doc = pdf(fw, pw["co"], "gl.pdf")
    rec = read(pw, doc, "LEDGER_EXPORT", GL_HEAD, table=table(GL_ROWS))
    for extra in ({"source_id": doc[0]}, {"as_of": "2026-03-31"}, {"columns": {}}, {"currency": "CAD"}):
        assert refused(pw, "ledger_report_import", record_id=rec["record_id"], kind="GL_DETAIL", **extra) == (
            "E-INPUT", next(iter(extra)))
    other = first_use(fw)  # another company's reading is not found
    assert refused(other, "ledger_report_import", record_id=rec["record_id"], kind="GL_DETAIL")[0] == "E-NOT-FOUND"
    st = read(pw, pdf(fw, pw["co"], "x.pdf"), "BANK_STATEMENT", [("period_start", "2026-03-01")])
    assert refused(pw, "ledger_report_import", record_id=st["record_id"], kind="GL_DETAIL")[0] == "E-INPUT-KIND"
    late = read(pw, pdf(fw, pw["co"], "y.pdf"), "LEDGER_EXPORT", GL_HEAD[:1], table=table(GL_ROWS))
    assert refused(pw, "ledger_report_import", record_id=late["record_id"], kind="GL_DETAIL") == (
        "E-SNAPSHOT-PERIOD", "period_start")
    sid, copy = pdf(fw, pw["co"], "z.pdf")
    base = dict(company_id=cid, source_id=sid, copy_file_id=copy["file_id"], host="claude", model="m",
                observed_revision=copy["m1"]["head_revision"], classification={"kind": "LEDGER_EXPORT", "evidence": ["h"]})
    for bad in ([], {"pages": "x"}, {"pages": [{"page": 1}]}, {"pages": [{"page": 1, "rows": ["a"], "more": 1}]}):
        assert i.code(own, "extraction_submit", **base, values=[val("as_of", "2026-03-31")], table=bad) == "E-INPUT-VALUES"
    assert i.code(own, "extraction_submit", **base, values=[val("row.1", "a")], table=table(TB_ROWS)) == "E-INPUT-VALUES"


@pytest.mark.req("INT-001")
def test_a_corrected_reading_gives_the_newer_report(fw, pw):
    i, cid = pw["i"], pw["cid"]
    doc = pdf(fw, pw["co"], "gl.pdf")
    wrong, first = report(pw, doc, put(GL_ROWS, 0, 2, 2, "OFICE DEPOT"), GL_HEAD, "GL_DETAIL")
    right, second = report(pw, doc, GL_ROWS, GL_HEAD, "GL_DETAIL", supersedes_record_id=wrong["record_id"])
    assert second["report_id"] != first["report_id"] and second["current"] is True, second
    assert refused(pw, "ledger_report_import", record_id=wrong["record_id"], kind="GL_DETAIL")[0] == "E-EXTRACT-SUPERSEDED"
    assert counts(pw) == (2, 2)
    statement(pw, fw)
    run, rep = reconcile(pw)
    assert (run["snapshot_id"], rep["state"]) == (second["snapshot_id"], "COMPLETE"), rep
    assert i.sql("SELECT count(*) FROM tfai_ledger_row WHERE company_id = %s AND snapshot_id = %s",
                 [cid, second["snapshot_id"]]) == [(4,)]


@pytest.mark.req("LED-002")
def test_a_general_ledger_csv_is_reconciled_against_too(fw):
    """REL-R1-USE-003: the same report as CSV; imported before a ledger is designated, it is recorded for it afterwards."""
    w = first_use(fw, ledger=False)
    statement(w, fw)
    text = "\n".join(["From,2026-01-01", "To,2026-03-31"] + [line(r) for p in GL_ROWS for r in p]) + "\n"
    args = dict(company_id=w["cid"], source_id=arrive(fw, w["co"], text, "gl.csv"), kind="GL_DETAIL",
                columns={c: c for c in GL_ROWS[0][0]})
    first = w["i"].ok(w["own"], "ledger_report_import", **args)
    assert "snapshot_id" not in first and counts(w) == (1, 0), first
    designate(w)
    again = w["i"].ok(w["own"], "ledger_report_import", **args)
    run, rep = reconcile(w)
    assert (run["snapshot_id"], rep["state"], rep["reasons"]) == (again["snapshot_id"], "COMPLETE", []), rep


@pytest.mark.req("BNK-006")
def test_an_account_stays_on_one_form_of_ledger_export(fw, pw):
    """A row of a journal export and the same row of a report cannot be told to be one row: the forms are not mixed."""
    i, own, cid = pw["i"], pw["own"], pw["cid"]
    statement(pw, fw)
    i.ok(own, "snapshot_import", **snap_args(pw, arrive(fw, pw["co"], journal(), "journal.csv")))
    run, rep = reconcile(pw)
    assert rep["state"] == "COMPLETE", rep
    head = [("as_of", "2026-04-30"), ("period_start", "2026-04-01")]
    april = [[GL_ROWS[0][0], ["", CHQ, "Starting Balance", "", "", "12395.90"],
              ["2026-04-02", CHQ, "FEE", "", "5.00", "12390.90"], ["", CHQ, "Ending Balance", "", "", "12390.90"]]]
    report(pw, pdf(fw, pw["co"], "gl-04.pdf"), april, head, "GL_DETAIL")
    out = i.call(own, "reconciliation_run", company_id=cid, account_id=pw["acct"], month="2026-04")
    assert (out["code"], out.get("reason")) == ("E-SNAPSHOT-NONE", "LEDGER_FORM"), out


@pytest.mark.req("SRC-007")
def test_the_new_functions_are_internal(pw):
    for f in ("tfai_extract_table(jsonb)", "tfai_ledger_reading_do(uuid,jsonb)",
              "tfai_ledger_account_snapshot_do(uuid,bigint,uuid)", "tfai_csv_line(text[])",
              "tfai_ledger_csv_layout(uuid,text,text,jsonb,text,boolean)", "tfai_ledger_section_account(uuid,text)",
              "tfai_recon_snapshot_has(tfai_ledger_snapshot,text)"):
        assert pw["i"].sql("SELECT has_function_privilege('tfai_app', %s, 'EXECUTE')", ["public." + f]) == [(False,)], f
