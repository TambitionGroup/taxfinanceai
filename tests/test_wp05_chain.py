"""WP-05 increment A, K3: reconciliation rules and the statement chain (FSD 1.0 Part B FU-17, Annex B §20; BNK-002,
BNK-004; TFAI-DEC-R1B-001).

The company's reconciliation rules are versioned and set with a reason. A statement keeps its period, opening, every
line with its sign and description, and its closing, whether it came from a CSV export or from the confirmed reading
of a PDF; an import without a closing balance is held (INCOMPLETE_STATEMENT) and records nothing. Against the
account's other statements: the same period from other bytes is STATEMENT_CHANGED (both kept), an overlapping period
STATEMENT_OVERLAP; neither clears without the user's disposition. Synthetic data only."""
import hashlib
import uuid

import pytest

from .b19_world import Books, Inst
from .conftest import super_sql, synth_email
from .mcp import code, ok
from .test_h1_sources import register
from .test_wp01_settings import account, users  # noqa: F401
from .test_wp03_dependency import val
from .test_wp04_coverage import card, report, slots, world


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp05-chain")
    inst = Inst("wp05a", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp05a"), "--password-file", str(pw))
    yield {"inst": inst, "bk": Books(inst, "RA")}


def new_account(bk, ident, kind="BANK", currency="CAD", institution="Synthetic Bank", name=None):
    return bk.i.settle(bk.owner, "account_register", company_id=bk.cid, kind=kind, currency=currency,
                       institution=institution, display_name=name or f"Acct {ident}", identifier=ident)["account_id"]


def csv_import(bk, acct, start, end, lines, opening, closing, **kw):
    """A CSV statement: lines of (date, description, signed amount); returns the tool's answer (ok or refusal)."""
    body = "date,description,amount,ref\n" + "".join(f"{d},{t},{a},\n" for d, t, a in lines)
    src = bk.i.register(bk.usr, bk.cid, body.encode(), f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    args = dict(company_id=bk.cid, source_id=src, account_id=acct, mapping_id=bk.smap, period_start=start,
                period_end=end, opening=opening, **kw)
    if closing is not None:
        args["closing"] = closing
    return src, bk.i.call(bk.usr, "statement_import", **args)


def pdf_reading(bk, values, kind="BANK_STATEMENT", last4="4321", confirm=True, label="statement"):
    """A PDF statement and the host's reading of it, every present value confirmed by the user unless told not to."""
    i = bk.i
    data = f"%PDF-1.4 synthetic {label} {uuid.uuid4().hex}".encode()
    sid = i.register(bk.usr, bk.cid, data, f"{label}-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp = i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
               [sid])[0][0]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=sid, copy_file_id=cp, host="claude",
               model="synthetic-model-1", observed_sha256=hashlib.sha256(data).hexdigest(), account_last4=last4,
               classification={"kind": kind, "evidence": ["institution header", "statement period"]},
               values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)])
    if confirm:
        res = i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                         decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                                    for v in rec["values"] if v["present"]])
        assert res.get("ok") is True, res
    return sid, rec


def table(i, statement_id):
    """The statement as the fixture's expected table: period, opening, lines (date, signed amount, text), closing."""
    s = i.sql("SELECT period_start::text, period_end::text, opening_minor, closing_minor, balance_state "
              "FROM tfai_statement WHERE id = %s", [statement_id])[0]
    lines = i.sql("SELECT posted_on::text, CASE effect WHEN 'INCREASE' THEN amount_minor ELSE -amount_minor END, "
                  "description FROM tfai_txn_line WHERE statement_id = %s ORDER BY line_no", [statement_id])
    return {"period": (s[0], s[1]), "opening": s[2], "lines": [tuple(r) for r in lines], "closing": s[3],
            "state": s[4]}


def open_codes(i, subject):
    return sorted(r[0] for r in i.sql("SELECT code FROM tfai_exception WHERE subject_id = %s AND status = 'OPEN'",
                                      [subject]))


MARCH = [("2026-03-05", "Synthetic deposit INV-1001", "200.00"), ("2026-03-20", "Synthetic bank fee", "-50.00")]
EXPECTED = {"period": ("2026-03-01", "2026-03-31"), "opening": 100000,
            "lines": [("2026-03-05", 20000, "Synthetic deposit INV-1001"), ("2026-03-20", -5000, "Synthetic bank fee")],
            "closing": 115000, "state": "BALANCED"}
READING = [("period_start", "2026-03-01"), ("period_end", "2026-03-31"), ("opening_balance", "1000.00"),
           ("closing_balance", "1150.00"), ("line.1.date", "2026-03-05"), ("line.1.amount", "200.00"),
           ("line.1.description", "Synthetic deposit INV-1001"), ("line.2.date", "2026-03-20"),
           ("line.2.amount", "-50.00"), ("line.2.description", "Synthetic bank fee")]


# ---------------------------------------------------------------- reconciliation rules
@pytest.mark.req("BNK-006")
@pytest.mark.req("BNK-013")
def test_reconciliation_rules_are_versioned_validated_and_set_with_a_reason(rw):
    bk, i = rw["bk"], rw["inst"]
    usd = new_account(bk, "9911", currency="USD", name="USD account")
    assert i.ok(bk.owner, "reconciliation_rules_get", company_id=bk.cid)["version_no"] in (0, 1, 2, 3)
    rules = {"tolerances": {"CAD": "0.00", "USD": "0.05"}, "materiality": "100.00",
             "fx_rates": [{"currency": "USD", "rate": "1.3650", "rate_date": "2026-03-31",
                           "source": "Synthetic central bank daily rate"}],
             "ledger_accounts": {bk.acct: "1010", usd: "1020"}}
    before = i.ok(bk.owner, "reconciliation_rules_get", company_id=bk.cid)["version_no"]
    assert i.code(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules) == "E-INPUT-REASON"
    for bad in ({"tolerances": {"CAD": "-1.00"}}, {"tolerances": {"XXX": "1.00"}}, {"materiality": "abc"},
                {"fx_rates": [{"currency": "CAD", "rate": "1", "rate_date": "2026-03-31", "source": "Own currency"}]},
                {"fx_rates": [{"currency": "USD", "rate": "0", "rate_date": "2026-03-31", "source": "Zero rate"}]},
                {"ledger_accounts": {str(uuid.uuid4()): "1010"}}, {"unknown": 1}):
        assert i.code(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=bad,
                      reason="Synthetic rules") == "E-INPUT", bad
    v1 = i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=rules, reason="Synthetic rules")
    assert v1["version_no"] == before + 1
    assert (v1["tolerances"], v1["materiality"], v1["ledger_accounts"]) == (
        {"CAD": "0.00", "USD": "0.05"}, "100.00", {bk.acct: "1010", usd: "1020"})
    assert v1["fx_rates"] == [{"currency": "USD", "rate": "1.3650", "rate_date": "2026-03-31",
                               "source": "Synthetic central bank daily rate"}]
    v2 = i.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, rules=dict(rules, materiality="50.00"),
              reason="Lower materiality")
    assert (v2["version_no"], v2["materiality"]) == (before + 2, "50.00")
    # the earlier version stays as it was
    assert i.sql("SELECT materiality_minor, reason FROM tfai_recon_rules WHERE company_id = %s AND version_no = %s",
                 [bk.cid, v1["version_no"]]) == [(10000, "Synthetic rules")]
    assert i.ok(bk.owner, "reconciliation_rules_get", company_id=bk.cid)["rules_sha256"] == v2["rules_sha256"]


# ---------------------------------------------------------------- BNK-002
@pytest.mark.req("BNK-002")
def test_a_statement_keeps_period_opening_lines_and_closing_from_csv_and_from_pdf_readings(rw):
    bk, i = rw["bk"], rw["inst"]
    a1 = new_account(bk, "1101", institution="Synthetic Institution One")
    a2 = new_account(bk, "2202", institution="Synthetic Institution Two")
    a3 = new_account(bk, "3303", institution="Synthetic Institution Three")
    # institution one: a CSV export
    _, res = csv_import(bk, a1, "2026-03-01", "2026-03-31", MARCH, "1000.00", "1150.00")
    assert res["ok"] is True, res
    assert table(i, res["statement_id"]) == EXPECTED
    # institution two: a text PDF, read by the host and confirmed; institution three: a scanned PDF, the same
    for acct, last4, label in ((a2, "2202", "text-pdf"), (a3, "3303", "scanned-pdf")):
        sid, rec = pdf_reading(bk, READING, last4=last4, label=label)
        res = i.ok(bk.usr, "statement_import", company_id=bk.cid, record_id=rec["record_id"])
        assert table(i, res["statement_id"]) == EXPECTED
        assert i.sql("SELECT account_id::text, record_id::text, mapping_id FROM tfai_statement WHERE id = %s",
                     [res["statement_id"]]) == [(acct, rec["record_id"], None)]
        # the reading imports once
        assert i.code(bk.usr, "statement_import", company_id=bk.cid, record_id=rec["record_id"]) == \
            "E-STATE-TRANSITION"


@pytest.mark.req("BNK-002")
def test_a_statement_without_a_closing_balance_is_held_incomplete_and_records_nothing(rw):
    bk, i = rw["bk"], rw["inst"]
    a = new_account(bk, "4404")
    n = i.sql("SELECT count(*) FROM tfai_statement WHERE company_id = %s", [bk.cid])[0][0]
    src, res = csv_import(bk, a, "2026-03-01", "2026-03-31", MARCH, "1000.00", None)
    assert (res["ok"], res["held"], res["statement_id"]) == (True, "INCOMPLETE_STATEMENT", None)
    assert open_codes(i, src) == ["INCOMPLETE_STATEMENT"]
    _, again = csv_import(bk, a, "2026-03-01", "2026-03-31", MARCH, "1000.00", "")
    assert again["held"] == "INCOMPLETE_STATEMENT"
    # a PDF reading without a closing balance: held the same way
    sid, rec = pdf_reading(bk, [kv for kv in READING if kv[0] != "closing_balance"], last4="4404", label="no-closing")
    res = i.ok(bk.usr, "statement_import", company_id=bk.cid, record_id=rec["record_id"])
    assert (res["held"], res["statement_id"]) == ("INCOMPLETE_STATEMENT", None)
    assert "INCOMPLETE_STATEMENT" in open_codes(i, sid)
    assert i.sql("SELECT count(*) FROM tfai_statement WHERE company_id = %s", [bk.cid])[0][0] == n
    # a reading the user has not confirmed is never imported
    _, raw = pdf_reading(bk, READING, last4="4404", confirm=False, label="unconfirmed")
    assert i.code(bk.usr, "statement_import", company_id=bk.cid, record_id=raw["record_id"]) == "E-VALUE-UNCONFIRMED"
    # a card statement's reading is not a bank account's statement
    _, cr = pdf_reading(bk, READING, kind="CARD_STATEMENT", last4="4404", label="card")
    assert i.code(bk.usr, "statement_import", company_id=bk.cid, record_id=cr["record_id"]) == "E-INPUT-KIND"


# ---------------------------------------------------------------- BNK-004
def stmt(fx, w, acct, start, end, opening, spend=12000, text="Synthetic purchase"):
    u = fx["u"]
    body = f"date,description,amount,ref\n{start},{text} {uuid.uuid4().hex[:6]},-{spend / 100:.2f},\n".encode()
    res = register(u["USER-A"], w["cid"], body, f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    out = ok(u["USER-A"], "statement_import", company_id=w["cid"], source_id=res["source_id"], account_id=acct,
             mapping_id=w["map"], period_start=start, period_end=end, opening=f"{opening / 100:.2f}",
             closing=f"{(opening - spend) / 100:.2f}")
    return res, out["statement_id"], body


@pytest.mark.req("BNK-004")
def test_missing_changed_overlap_duplicate_and_continuity_and_nothing_clears_without_a_disposition(users):
    u = users["u"]
    a, b, c = str(uuid.uuid4()), str(uuid.uuid4()), str(uuid.uuid4())
    w = world(users, [account(a, "1212", "Monthly A"), dict(account(b, "3434", "Quarterly B"), **{"F-067": "QUARTERLY"}),
                      card(c, "5656")])
    cid = w["cid"]
    # A monthly: January, February, April (March missing); January uploaded again with other content
    _, jan, _ = stmt(users, w, a, "2026-01-01", "2026-01-31", 1_000_000)
    stmt(users, w, a, "2026-02-01", "2026-02-28", 988_000)
    _, apr, _ = stmt(users, w, a, "2026-04-01", "2026-04-30", 970_000)  # March missing: 976,000 expected
    _, jan2, _ = stmt(users, w, a, "2026-01-01", "2026-01-31", 1_000_000, spend=13000)
    # B quarterly: the first quarter, then a statement overlapping it
    stmt(users, w, b, "2026-01-01", "2026-03-31", 500_000)
    _, bo, _ = stmt(users, w, b, "2026-03-15", "2026-06-15", 488_000)
    # C as issued: one statement; the same file verified a second time is the same file, not a new statement
    res, _, body = stmt(users, w, c, "2026-01-01", "2026-01-31", 50_000)
    again = register(u["USER-A"], cid, body, "card-copy.csv", "text/csv")
    assert super_sql("SELECT identity_state, related_source_id::text FROM tfai_source_record WHERE id = %s",
                     [again["source_id"]]) == [("EXACT_DUPLICATE", res["source_id"])]
    # the exceptions, each on the newer statement
    def codes(subject):  # R0 coverage also raises COVERAGE_OVERLAP and COVERAGE_GAP (FC-03.02)
        return {r[0] for r in super_sql("SELECT code FROM tfai_exception WHERE subject_id = %s AND status = 'OPEN'",
                                        [subject])} - {"COVERAGE_OVERLAP", "COVERAGE_GAP"}

    assert codes(jan2) == {"STATEMENT_CHANGED"}
    assert codes(bo) == {"STATEMENT_OVERLAP"}
    assert super_sql("SELECT evidence_refs->>'other_statement_id' FROM tfai_exception WHERE subject_id = %s "
                     "AND code = 'STATEMENT_CHANGED'", [jan2]) == [(jan,)]
    assert codes(apr) == {"CONTINUITY_GAP"}  # BNK-003: April opens at 9,700.00 after February closed at 9,760.00
    # both January versions are kept, unchanged
    assert super_sql("SELECT count(*) FROM tfai_statement WHERE account_id = %s AND period_start = '2026-01-01'",
                     [a]) == [(2,)]
    # coverage: A March MISSING; B not missing inside its quarter
    rep = report(users, cid, period_date="2026-03-15")
    sa = {s["slot_start"]: s["state"] for s in slots(rep, acct=a)}
    assert sa["2026-03-01"] == "MISSING"
    sb = {s["slot_start"]: s["state"] for s in slots(rep, acct=b)}
    assert sb["2026-01-01"] != "MISSING"
    # nothing clears without the user's recorded disposition
    ex = super_sql("SELECT id::text FROM tfai_exception WHERE subject_id = %s AND code = 'STATEMENT_CHANGED'", [jan2])[0][0]
    assert super_sql("SELECT risk FROM tfai_exception WHERE id = %s", [ex]) == [("MEDIUM",)]
    assert code(u["OWNER-A"], "exception_resolve", company_id=cid, exception_id=ex, reason="") == "E-INPUT-REASON"
    stmt(users, w, a, "2026-03-01", "2026-03-31", 976_000)  # March arrives: the changed January stays open
    assert super_sql("SELECT status FROM tfai_exception WHERE id = %s", [ex]) == [("OPEN",)]
    r = ok(u["OWNER-A"], "exception_resolve", company_id=cid, exception_id=ex,
           reason="The bank reissued January; the second file is the corrected statement",
           evidence="Synthetic bank letter of 2026-02-10")
    assert r["status"] == "RESOLVED"


@pytest.mark.req("OPS-015")
def test_the_chain_migration_is_reversible(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp05-chain-rev")
    t = Inst("wp05ar", tmp).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regclass('public.tfai_recon_rules') IS NOT NULL, "
                     "position('WP-05 A' IN pg_get_functiondef('public.tfai_tool_statement_import(jsonb)'::regprocedure))"
                     " > 0, (SELECT count(*) FROM tfai_tool WHERE name LIKE 'reconciliation_rules_%')")[0]

    assert state() == ("64", True, True, 2)  # increment B (0010) on top
    res = t.manage("migrate", "--database", "operator", "banking", "0008_wp04_source_version", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("22", False, False, 0)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("64", True, True, 2)
