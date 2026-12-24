"""WP-03 increment B, K3: the masked text stream, the CSV parser registry, PARSER records written by the statement and
ledger imports, and the BNK-003 statement checks (FSD 1.0 Part B FU-3 item 4, FU-25 item 5; Annex B §4 "PARSER path";
closes WP01-REV-001; TFAI-DEC-R1A-002).

One isolated synthetic instance with synthetic companies (tests/b19_world.Books). Sources are proven by the Owner-run
verifier against the synthetic Drive (tests/h2.py). The tools are called as the runtime calls them (tfai_api_call).
Synthetic data only: the account numbers below are invented test values."""
import hashlib
import uuid

import psycopg
import pytest

from . import coa_seed
from .b19_world import KEY_NOMEMO, MEMO_GROUP, Books, Inst
from .conftest import synth_email
from .test_b05_banking import BANK_MAP

ACCT12 = "004512345678"     # synthetic 12-digit bank account number
LONG_KEY = "202603150001"   # a synthetic 12-digit ledger entry id (masking changes it)


@pytest.fixture(scope="module")
def pw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-parser")
    inst = Inst("wp03p", tmp).install()
    pwf = tmp / "first.pw"
    pwf.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03p"), "--password-file", str(pwf))
    yield {"inst": inst, "bk": Books(inst, "P1")}


def ok(res):
    assert res.get("ok") is True, res
    return res


def csv_source(bk, body, name=None):
    return bk.i.register(bk.usr, bk.cid, body.encode(), name or f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")


def account(bk, ident):
    return bk.i.settle(bk.owner, "account_register", company_id=bk.cid, kind="BANK", currency="CAD",
                       institution="Synthetic Bank", display_name=f"Chequing {ident}", identifier=ident)["account_id"]


def stmt(bk, acct, lines, start, end, opening, closing, mapping=None):
    body = "date,description,amount,ref\n" + "".join(f"{d},{desc},{amt},\n" for d, desc, amt in lines)
    src = csv_source(bk, body)
    return bk.i.call(bk.usr, "statement_import", company_id=bk.cid, source_id=src, account_id=acct,
                     mapping_id=mapping or bk.smap, period_start=start, period_end=end, opening=opening,
                     closing=closing), src


def record(inst, rid):
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        r = c.execute("SELECT method, method_version, processor, binding, kind, statement_id, snapshot_id, state, "
                      "validation FROM tfai_extraction_record WHERE id = %s", [rid]).fetchone()
        vals = c.execute("SELECT key, value, locator, state, id FROM tfai_extracted_value WHERE record_id = %s "
                         "ORDER BY ord", [rid]).fetchall()
    return r, vals


def exceptions(inst, subject):
    return inst.sql("SELECT code, risk, status, evidence_refs FROM tfai_exception WHERE subject_id = %s "
                    "ORDER BY raised_at, code", [subject])


# ---------------------------------------------------------------- the stored text (WP01-REV-001)
@pytest.mark.req("NFR-020")
@pytest.mark.req("INT-002")
def test_a_text_original_is_stored_masked_never_verbatim(pw):
    inst, bk = pw["inst"], pw["bk"]
    body = f"date,description,amount,ref\n2026-01-05,Transfer from {ACCT12},25.00,\n"
    src = csv_source(bk, body)
    basis, text_sha, blob_sha, stored = inst.sql(
        "SELECT s.text_basis, s.extracted_text_sha256, s.blob_sha256, t.body FROM tfai_source_record s "
        "JOIN tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256 "
        "WHERE s.id = %s", [src])[0]
    assert basis == "ORIGINAL_MASKED" and text_sha != blob_sha
    assert ACCT12 not in stored and "****5678" in stored and "2026-01-05" in stored and "25.00" in stored
    assert inst.sql("SELECT count(*) FROM tfai_source_text WHERE position(%s IN body) > 0", [ACCT12]) == [(0,)]
    # S03R-04: the line masking changed keeps only a hash of its unmasked form (line 2), for the line identity
    line = f"2026-01-05,Transfer from {ACCT12},25.00,"
    cid = inst.sql("SELECT company_id::text FROM tfai_source_record WHERE id = %s", [src])[0][0]
    assert inst.sql("SELECT line_digests FROM tfai_source_record WHERE id = %s", [src])[0][0] == \
        {"2": hashlib.sha256(f"tfai-row-v1|{cid}|{line}".encode()).hexdigest()}
    # a text original that masking does not change is stored as it is (it hashes to the receipt)
    src2 = csv_source(bk, "date,description,amount,ref\n2026-01-06,Synthetic fee,-1.00,\n")
    assert inst.sql("SELECT text_basis, extracted_text_sha256 = blob_sha256, line_digests FROM tfai_source_record "
                    "WHERE id = %s", [src2]) == [("ORIGINAL_MASKED", True, None)]


@pytest.mark.req("NFR-020")
def test_text_basis_is_written_only_by_the_verification(pw):
    inst, bk = pw["inst"], pw["bk"]
    src = csv_source(bk, "date,description,amount,ref\n2026-01-07,Synthetic,1.00,\n")
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        # an otherwise valid change (evidence UNREVIEWED -> UNSUPPORTED) that also clears the basis
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_source_record SET text_basis = NULL, evidence_state = 'UNSUPPORTED', "
                      "state_version = state_version + 1 WHERE id = %s", [src])
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_source_record SET line_digests = '{}', evidence_state = 'UNSUPPORTED', "
                      "state_version = state_version + 1 WHERE id = %s", [src])
        with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
            c.execute("INSERT INTO tfai_source_record (id, company_id, original_filename, media_type, uploaded_by_id, "
                      "kind, text_basis) SELECT gen_random_uuid(), company_id, 'x.csv', 'text/csv', uploaded_by_id, "
                      "'STATEMENT_CSV', 'ORIGINAL_MASKED' FROM tfai_source_record WHERE id = %s", [src])


# ---------------------------------------------------------------- the statement import and its PARSER record
@pytest.mark.req("INT-002")
@pytest.mark.req("INT-015")
@pytest.mark.req("BNK-003")
def test_the_statement_import_parses_the_masked_text_and_writes_a_bound_parser_record(pw):
    inst, bk = pw["inst"], pw["bk"]
    acct = account(bk, "7001")
    res, src = stmt(bk, acct, [("2026-03-05", f"Transfer from {ACCT12}", "200.00"),
                               ("2026-03-09", "Synthetic zero", "0.00"),
                               ("2026-03-20", "Synthetic fee", "-50.00")],
                    "2026-03-01", "2026-03-31", "1000.00", "1150.00")
    ok(res)
    assert res["balance_state"] == "BALANCED" and res["lines"] == 2
    assert res["checks"]["failed"] == [] and res["checks"]["passed"] == ["TOTALS", "PERIOD", "CONTINUITY"]
    lines = inst.sql("SELECT line_no, source_row, description FROM tfai_txn_line WHERE statement_id = %s "
                     "ORDER BY line_no", [res["statement_id"]])
    assert [(n, r) for n, r, _ in lines] == [(1, 2), (2, 4)]  # the zero line (CSV row 3) is not a line
    assert ACCT12 not in lines[0][2] and "****5678" in lines[0][2]
    (method, version, proc, binding, kind, sid, snap, state, valid), vals = record(inst, res["record_id"])
    assert (method, version, proc, binding, kind, sid, snap, state) == (
        "PARSER", "CSV@5", "parser:CSV@5", "BOUND", "BANK_STATEMENT", uuid.UUID(res["statement_id"]), None, "ACTIVE")
    assert valid["inputs"] == {"opening": "1000.00", "closing": "1150.00", "period_start": "2026-03-01",
                               "period_end": "2026-03-31"}
    assert [(k, v, loc, s) for k, v, loc, s, _ in vals] == [
        ("line.1.date", "2026-03-05", {"row": 2}, "VALIDATED"), ("line.1.amount", "200.00", {"row": 2}, "VALIDATED"),
        ("line.2.date", "2026-03-20", {"row": 4}, "VALIDATED"), ("line.2.amount", "-50.00", {"row": 4}, "VALIDATED")]
    # VALIDATED + BOUND + PARSER: usable without confirmation (OD-043)
    assert all(inst.sql("SELECT tfai_value_usable(%s)", [v[4]])[0][0] for v in vals)
    # the record is K3's: the host never obtains PARSER, and the import is not repeated
    assert inst.code(bk.usr, "statement_import", company_id=bk.cid, source_id=src, account_id=acct,
                     mapping_id=bk.smap, period_start="2026-03-01", period_end="2026-03-31", opening="1000.00",
                     closing="1150.00") == "E-STATE-TRANSITION"


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-020")
def test_a_cell_the_parse_needs_that_masking_changed_is_refused_never_parsed(pw):
    inst, bk = pw["inst"], pw["bk"]
    acct = account(bk, "7002")
    dmy = inst.ok(bk.owner, "mapping_create", company_id=bk.cid, kind="STATEMENT",
                  spec=dict(BANK_MAP, date_format="%d-%m-%Y"))["mapping_id"]
    res, src = stmt(bk, acct, [("05-03-2026", "Synthetic", "10.00")], "2026-03-01", "2026-03-31", "0.00", "10.00",
                    mapping=dmy)
    assert (res["ok"], res["code"], res["reason"], res["row"], res["column"]) == (
        False, "E-PARSER-FORMAT", "MASKED", 2, "date")
    # an integer amount of 8 or more digits
    res, _ = stmt(bk, acct, [("2026-03-05", "Synthetic", "12345678")], "2026-03-01", "2026-03-31", "0.00",
                  "12345678.00")
    assert (res["code"], res["row"], res["column"]) == ("E-PARSER-FORMAT", 2, "amount")
    # nothing was imported; a masked description is not a parsed cell and does not refuse
    assert inst.sql("SELECT count(*) FROM tfai_statement WHERE account_id = %s", [acct]) == [(0,)]
    assert inst.sql("SELECT processing_state FROM tfai_source_record WHERE id = %s", [src]) == [("EXTRACTED",)]
    res, _ = stmt(bk, acct, [("2026-03-05", f"Card {ACCT12}", "10.00")], "2026-03-01", "2026-03-31", "0.00", "10.00")
    ok(res)


# ---------------------------------------------------------------- BNK-003
@pytest.mark.req("BNK-003")
@pytest.mark.req("INT-015")
def test_every_statement_is_checked_for_totals_period_and_continuity(pw):
    inst, bk = pw["inst"], pw["bk"]
    acct = account(bk, "7003")
    mar, _ = stmt(bk, acct, [("2026-03-05", "Synthetic in", "200.00")], "2026-03-01", "2026-03-31", "1000.00",
                  "1200.00")
    assert ok(mar)["checks"]["failed"] == []
    # April opens with 1100.00, March closed with 1200.00: CONTINUITY_GAP on April, its values stay EXTRACTED
    apr, _ = stmt(bk, acct, [("2026-04-05", "Synthetic in", "50.00")], "2026-04-01", "2026-04-30", "1100.00",
                  "1150.00")
    assert [f["check"] for f in ok(apr)["checks"]["failed"]] == ["CONTINUITY"]
    (code, risk, status, ev), = exceptions(inst, apr["statement_id"])
    assert (code, risk, status) == ("CONTINUITY_GAP", "HIGH", "OPEN")
    assert (ev["other_statement_id"], ev["opening_minor"], ev["other_closing_minor"], ev["difference_minor"]) == (
        mar["statement_id"], 110000, 120000, -10000)
    _, vals = record(inst, apr["record_id"])
    assert {v[3] for v in vals} == {"EXTRACTED"} and not any(
        inst.sql("SELECT tfai_value_usable(%s)", [v[4]])[0][0] for v in vals)
    # a February statement imported later whose closing is not March's opening: the gap is raised on March, and
    # March's validated values stop being usable while it is open
    _, mvals = record(inst, mar["record_id"])
    assert inst.sql("SELECT tfai_value_usable(%s)", [mvals[0][4]])[0][0] is True
    feb, _ = stmt(bk, acct, [("2026-02-05", "Synthetic in", "10.00")], "2026-02-01", "2026-02-28", "980.00", "990.00")
    assert ok(feb)["checks"]["failed"] == []
    assert [e[0] for e in exceptions(inst, mar["statement_id"])] == ["CONTINUITY_GAP"]
    assert inst.sql("SELECT tfai_value_usable(%s)", [mvals[0][4]])[0][0] is False
    # TOTALS: opening + lines <> closing raises BALANCE_MISMATCH (FU-25) with the difference
    acct2 = account(bk, "7004")
    bad, _ = stmt(bk, acct2, [("2026-03-05", "Synthetic in", "200.00")], "2026-03-01", "2026-03-31", "0.00", "199.99")
    assert ok(bad)["balance_state"] == "BALANCE_FAILED" and bad["checks"]["failed"][0]["check"] == "TOTALS"
    (code, risk, status, ev), = exceptions(inst, bad["statement_id"])
    assert (code, risk, ev["check"], ev["difference_minor"]) == ("BALANCE_MISMATCH", "HIGH", "TOTALS", -1)
    # PERIOD: a line dated outside the statement period
    acct3 = account(bk, "7005")
    per, _ = stmt(bk, acct3, [("2026-04-02", "Synthetic in", "5.00")], "2026-03-01", "2026-03-31", "0.00", "5.00")
    assert [f["check"] for f in ok(per)["checks"]["failed"]] == ["PERIOD"]
    (code, _, _, ev), = exceptions(inst, per["statement_id"])
    assert (code, ev["check"], ev["lines_outside"]) == ("BALANCE_MISMATCH", "PERIOD", 1)


# ---------------------------------------------------------------- the ledger export
@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-020")
def test_the_ledger_import_writes_a_parser_record_and_tfai_references_survive_masking(pw):
    inst, bk = pw["inst"], pw["bk"]
    p = bk.approved()
    rows = [r[:6] + (f"{r[6]} acct {ACCT12}",) for r in bk.entry(p)]
    res = bk.snapshot(rows)
    assert res["form"] == "JOURNAL_LINES" and res["row_count"] == 2
    got = inst.sql("SELECT source_row, memo, memo_tokens FROM tfai_ledger_row WHERE snapshot_id = %s ORDER BY row_no",
                   [res["snapshot_id"]])
    assert [r[0] for r in got] == [4, 5]  # two header rows and the column header come first
    assert got[0][2] == [p["token"]] and p["token"] in got[0][1] and ACCT12 not in got[0][1] and "****5678" in got[0][1]
    (method, version, _, binding, kind, sid, snap, _, _), vals = record(inst, res["record_id"])
    assert (method, version, binding, kind, sid, snap) == ("PARSER", "CSV@5", "BOUND", "LEDGER_EXPORT", None,
                                                          uuid.UUID(res["snapshot_id"]))
    assert [(k, v, loc, s) for k, v, loc, s, _ in vals] == [
        ("row.1.date", p["day"], {"row": 4}, "VALIDATED"), ("row.1.amount", "120.00", {"row": 4}, "VALIDATED"),
        ("row.2.date", p["day"], {"row": 5}, "VALIDATED"), ("row.2.amount", "-120.00", {"row": 5}, "VALIDATED")]


@pytest.mark.req("INT-002")
@pytest.mark.req("NFR-020")
def test_a_ledger_key_changed_by_masking_is_refused(pw):
    inst = pw["inst"]
    bk = Books(inst, "P2", spec=KEY_NOMEMO, readback_key="LEDGER_ENTRY_ID")
    src, _ = bk.snapshot_source([(LONG_KEY, "J1", "2026-03-10", "6200 Office", "1.00", "", "Synthetic")])
    res = inst.call(bk.owner, "snapshot_import", company_id=bk.cid, source_id=src, coverage_basis="EXPORT_HEADER",
                    as_of=inst.uploaded_at(src))
    assert (res["code"], res["reason"], res["row"], res["column"]) == ("E-PARSER-FORMAT", "MASKED", 4, "entry_id")
    assert inst.sql("SELECT count(*) FROM tfai_ledger_snapshot WHERE source_id = %s", [src]) == [(0,)]


# ---------------------------------------------------------------- the registry
@pytest.mark.req("INT-002")
def test_the_parser_runs_only_with_its_registered_code(pw):
    inst, bk = pw["inst"], pw["bk"]
    # CSV@1 (increment B) is retired by increment E (0013) CSV@2 by banking 0023 and CSV@3 by banking 0031, CSV@4 by banking 0035; CSV@5 is the
    # active version and names its code
    assert inst.sql("SELECT version, status FROM tfai_parser WHERE id = 'CSV' ORDER BY version") == [
        (1, "RETIRED"), (2, "RETIRED"), (3, "RETIRED"), (4, "RETIRED"), (5, "ACTIVE")]
    (fns, code, status), = inst.sql("SELECT functions, code_sha256, status FROM tfai_parser WHERE id = 'CSV' "
                                    "AND version = 5")
    assert status == "ACTIVE" and inst.sql("SELECT tfai_parser_code_sha256(%s)", [fns]) == [(code,)]
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            c.execute("UPDATE tfai_parser SET code_sha256 = repeat('0', 64)")
    # a parser function changed outside a release migration: the parse is refused and nothing is imported
    (orig,), = inst.sql("SELECT pg_get_functiondef('public.tfai_minor_decimal(bigint,text)'::regprocedure)")
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        c.execute(orig.replace("SELECT round(", "SELECT /* changed */ round("))
    try:
        acct = account(bk, "7006")
        res, src = stmt(bk, acct, [("2026-03-05", "Synthetic", "1.00")], "2026-03-01", "2026-03-31", "0.00", "1.00")
        assert (res["ok"], res["code"]) == (False, "E-PARSER-CODE")
        assert inst.sql("SELECT count(*) FROM tfai_statement WHERE source_id = %s", [src]) == [(0,)]
    finally:
        with psycopg.connect(inst.super_url(), autocommit=True) as c:
            c.execute(orig)  # the owner stays tfai_svc
    assert inst.sql("SELECT tfai_parser_current('CSV')") == [("CSV@5",)]


# ---------------------------------------------------------------- the migration itself (keep last: it uses the module)
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible_only_while_no_parser_history_exists(pw, tmp_path_factory):
    inst = pw["inst"]
    coa_seed.remove_seeded(inst.super_url())  # test only: the harness's charts, so the reverse reaches WP-03
    res = inst.manage("migrate", "--database", "operator", "sources", "0009_wp03_extraction", check=False)
    assert res.returncode != 0 and "E-EXTRACTION-HISTORY" in res.stdout + res.stderr
    assert inst.sql("SELECT schema_head FROM tfai_instance") == [(12,)]  # increments D (0012) and C (0011) had no history: reversed
    t = Inst("wp03pr", tmp_path_factory.mktemp("wp03p-reverse")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM information_schema.columns WHERE (table_name, column_name) IN "
                     "(('tfai_source_record', 'text_basis'), ('tfai_source_record', 'line_digests'), ('tfai_txn_line', 'source_row'), "
                     "('tfai_ledger_row', 'source_row'), ('tfai_extraction_record', 'statement_id'))), "
                     "(SELECT count(*) FROM pg_class WHERE relname = 'tfai_parser'), "
                     "position('ORIGINAL_MASKED' IN pg_get_functiondef('public.tfai_op_source_verify_commit(jsonb)'"
                     "::regprocedure)) > 0, "
                     "position('BALANCE_MISMATCH' IN pg_get_functiondef('public.tfai_r0_statement_import(jsonb)'"
                     "::regprocedure)) > 0, "
                     "position('record_id' IN pg_get_functiondef('public.tfai_tool_snapshot_import(jsonb)'"
                     "::regprocedure)) > 0, "
                     "position('TFAI-' IN public.tfai_mask_kept()) > 0, "
                     "has_table_privilege('tfai_svc', 'public.tfai_statement', 'SELECT')")[0]

    def defs():
        return t.sql("SELECT md5(string_agg(pg_get_functiondef(f::regprocedure), '|' ORDER BY f)) FROM unnest(%s::text[]) f",
                     [["public.tfai_op_source_verify_commit(jsonb)", "public.tfai_r0_statement_import(jsonb)",
                       "public.tfai_tool_snapshot_import(jsonb)"]])[0][0]

    assert state() == ("49", 5, 1, True, True, True, True, True)
    patched = defs()
    res = t.manage("migrate", "--database", "operator", "sources", "0009_wp03_extraction", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("11", 0, 0, False, False, False, False, False) and defs() != patched
    assert t.sql("SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text = 'tfai_parser'") == [(0,)]
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("49", 5, 1, True, True, True, True, True)
    assert defs() == patched  # the reverse patches are the exact inverse of the forward ones
    assert t.sql("SELECT tfai_parser_current('CSV')") == [("CSV@5",)]
