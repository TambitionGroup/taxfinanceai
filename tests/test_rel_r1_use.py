"""REL-R1-USE-001 (docs/design/TFAI_REL_R1_Review_Build_Note.md section 7): a ledger export that came in through the
Drive intake is imported as a ledger export (FSD 1.0 Part B FU-2, FU-3 item 4, FU-17, FU-18).

Every file of the first test takes the path of real use: the automation agent registers it from the Inbox and sends its
text, then the user's tools import it. No test helper declares a kind. Each refusal below (E-INPUT-KIND) is what the
release 0c11ea8 answered for every ledger export of the agent. Synthetic data only."""
import json
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

import psycopg
import pytest

from operations import bk_agent_client as sig

from .b19_world import LEDGER_HEADER, MEMO_GROUP
from .test_b05_banking import BANK_MAP
from .test_wp02_intake import T0, at, company, ok
from .test_wp03_formats import parse, source, start
from .test_wp05_match import CHQ, ledger_rows, world
from .test_wp06_reports import COA, COA_COLS, GL, GL_COLS
from .test_wp09a_backup import binding_of, register_agent

MARCH = [("2026-03-03", "OFFICE DEPOT", "-84.10"), ("2026-03-12", "DEPOSIT INV-2001", "2500.00"),
         ("2026-03-25", "MONTHLY FEE", "-20.00")]
TB = "Account,Name,Debit,Credit\n1010,Chequing,5000.00,\n2000,Accounts payable,,800.00\n3000,Equity,,4200.00\n"
TB_COLS = {"account": "Account", "name": "Name", "debit": "Debit", "credit": "Credit"}


def journal(rows=(("2026-01-01", "10000.00", "Opening balance"), *[(d, a, t) for d, t, a in MARCH])):
    head = ["From,2026-01-01", "To,2026-03-31", ",".join(LEDGER_HEADER)]
    return "\n".join(head + [",".join(r) for r in ledger_rows(rows)]) + "\n"


def statement():
    return "date,description,amount,ref\n" + "".join(f"{d},{t},{a},\n" for d, t, a in MARCH)


def arrive(fw, co, text, name):
    """The file as in real use: registered from the Inbox by the agent and its text sent by the agent's run."""
    data = text.encode()
    start(fw, co)
    sid, copy = source(fw, co, data, name=name)
    assert ok(parse(fw, co, sid, copy, data))["outcome"] == "EXTRACTED"
    assert fw["inst"].sql("SELECT kind FROM tfai_source_record WHERE id = %s", [sid]) == [("STATEMENT_CSV",)]
    return sid


def drive_world(tmp_path_factory, name):
    """An instance with one registered automation agent, as in production."""
    inst = world(tmp_path_factory, name)
    code = register_agent(inst, "k4-use", authority=False)
    at(inst, T0)
    return {"inst": inst, "cred": sig.parse_code(code), "binding": binding_of(inst)}


def first_use(fw, ledger=True):
    """One company set up as in first use: profile, one account, both mappings, the designated ledger, the rules."""
    i, co = fw["inst"], company(fw["inst"], "USE")
    own, cid = co["owner"], co["cid"]
    i.settle(own, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
             functional_currency="CAD")
    acct = i.settle(own, "account_register", company_id=cid, kind="BANK", currency="CAD", institution="Synthetic Bank",
                    display_name="Chequing", identifier="4321")["account_id"]
    smap = i.ok(own, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    w = {"i": i, "co": co, "own": own, "cid": cid, "acct": acct, "smap": smap}
    if ledger:
        designate(w)
    i.dok(own, "reconciliation_rules_set", company_id=cid, reason="Synthetic first-use rules",
          rules={"tolerances": {"CAD": "0.00"}, "materiality": "100.00", "fx_rates": [], "ledger_accounts": {acct: CHQ}})
    return w


def designate(w):
    lmap = w["i"].ok(w["own"], "mapping_create", company_id=w["cid"], kind="LEDGER_SNAPSHOT", spec=MEMO_GROUP)["mapping_id"]
    w["i"].settle(w["own"], "ledger_designate", company_id=w["cid"], system_name="Synthetic Books",
                  ledger_identity="books-use", readback_key="TFAI_REFERENCE_IN_MEMO", snapshot_mapping_id=lmap)


@pytest.fixture(scope="module")
def fw(tmp_path_factory, bootstrapped):
    return drive_world(tmp_path_factory, "use")


@pytest.fixture(scope="module")
def uw(fw):
    return first_use(fw)


def st_args(w, sid):
    return dict(company_id=w["cid"], source_id=sid, account_id=w["acct"], mapping_id=w["smap"],
                period_start="2026-03-01", period_end="2026-03-31", opening="10000.00", closing="12395.90")


def snap_args(w, sid):
    return dict(company_id=w["cid"], source_id=sid, coverage_basis="EXPORT_HEADER", as_of=w["i"].uploaded_at(sid))


def gl_args(w, sid):
    return dict(company_id=w["cid"], source_id=sid, kind="GL_DETAIL", columns=GL_COLS)


@pytest.mark.req("SRC-007")
@pytest.mark.req("BNK-006")
@pytest.mark.req("LED-002")
def test_a_month_is_reconciled_from_files_that_all_came_in_through_the_drive_intake(fw, uw):
    i, own, cid, co = uw["i"], uw["own"], uw["cid"], uw["co"]
    st = i.ok(own, "statement_import", **st_args(uw, arrive(fw, co, statement(), "bank 2026-03.csv")))
    assert st["balance_state"] == "BALANCED", st
    snap = i.ok(own, "snapshot_import", **snap_args(uw, arrive(fw, co, journal(), "journal.csv")))
    assert (snap["form"], snap["row_count"]) == ("JOURNAL_LINES", 8), snap
    run = i.ok(own, "reconciliation_run", company_id=cid, account_id=uw["acct"], month="2026-03")
    assert run["snapshot_id"] == snap["snapshot_id"], run
    for (item,) in i.sql("SELECT id FROM tfai_recon_item WHERE run_id = %s AND "
                         "tfai_recon_item_state(company_id, id, class) = 'PROPOSED'", [run["run_id"]]):
        i.dok(own, "match_resolve", company_id=cid, item_id=str(item), decision="CONFIRM")  # the user's decision
    rep = i.ok(own, "reconciliation_report", company_id=cid, account_id=uw["acct"], month="2026-03")
    assert (rep["state"], rep["exportable_as_final"], rep["reasons"]) == ("COMPLETE", True, []), rep


@pytest.mark.req("LED-010")
@pytest.mark.req("SRC-007")
def test_the_ledger_reports_and_the_trial_balance_are_imported_from_the_drive_intake(fw, uw):
    i, own, cid, co = uw["i"], uw["own"], uw["cid"], uw["co"]
    gl = i.ok(own, "ledger_report_import", **gl_args(uw, arrive(fw, co, GL, "gl.csv")))
    assert (gl["outcome"], gl["row_count"]) == ("RECORDED", 4), gl
    coa = i.ok(own, "ledger_report_import", company_id=cid, source_id=arrive(fw, co, COA, "coa.csv"),
               kind="CHART_OF_ACCOUNTS", columns=COA_COLS)
    assert (coa["outcome"], coa["row_count"]) == ("RECORDED", 4), coa
    tb = i.ok(own, "trial_balance_import", company_id=cid, source_id=arrive(fw, co, TB, "tb.csv"), as_of="2026-03-31",
              columns=TB_COLS)
    assert tb["ok"] is True, tb


@pytest.mark.req("SRC-007")
def test_one_file_is_never_both_a_statement_and_a_ledger_export(fw, uw):
    i, own, co = uw["i"], uw["own"], uw["co"]
    n = lambda: i.sql("SELECT (SELECT count(*) FROM tfai_statement), (SELECT count(*) FROM tfai_ledger_snapshot), "  # noqa: E731
                      "(SELECT count(*) FROM tfai_ledger_report)")[0]
    # imported as a statement: no ledger import takes it any more
    apr = arrive(fw, co, statement().replace("2026-03", "2026-04"), "bank 2026-04.csv")
    args = dict(st_args(uw, apr), period_start="2026-04-01", period_end="2026-04-30", opening="12395.90",
                closing="14791.80")
    i.ok(own, "statement_import", **args)
    before = n()
    assert i.code(own, "snapshot_import", **snap_args(uw, apr)) == "E-INPUT-KIND"
    assert i.code(own, "ledger_report_import", **gl_args(uw, apr)) == "E-INPUT-KIND"
    assert i.code(own, "trial_balance_import", company_id=uw["cid"], source_id=apr, as_of="2026-04-30",
                  columns=TB_COLS) == "E-INPUT-KIND"
    # used by a ledger import: no statement comes from it, and the same report again is still the same report
    gl = arrive(fw, co, GL.replace("4412", "4413"), "gl-2.csv")
    first = i.ok(own, "ledger_report_import", **gl_args(uw, gl))
    assert i.code(own, "statement_import", **dict(args, source_id=gl)) == "E-INPUT-KIND"
    jr = arrive(fw, co, journal().replace("OFFICE DEPOT", "OFFICE DEPOT 2"), "journal-2.csv")
    i.ok(own, "snapshot_import", **snap_args(uw, jr))
    assert i.code(own, "statement_import", **dict(args, source_id=jr)) == "E-INPUT-KIND"
    assert i.ok(own, "ledger_report_import", **gl_args(uw, gl))["report_id"] == first["report_id"]
    assert n() == (before[0], before[1] + 2, before[2] + 1)


@pytest.mark.req("SRC-007")
def test_two_imports_at_the_same_time_cannot_both_use_one_file(fw, uw):
    """A ledger import holds the file (not committed); the statement import of the same file waits for it, then refuses."""
    i, own, co = uw["i"], uw["own"], uw["co"]
    sid = arrive(fw, co, GL.replace("4412", "4415"), "both.csv")
    call = "SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)"

    def args(tool, body):
        return [tool, json.dumps(i.cred(own)), json.dumps(body, default=str)]

    with psycopg.connect(i.app_dsn()) as a, psycopg.connect(i.app_dsn(), autocommit=True) as b, \
            ThreadPoolExecutor(1) as pool:
        first = a.execute(call, args("ledger_report_import", gl_args(uw, sid))).fetchone()[0]
        assert first["ok"] is True, first
        waiting = pool.submit(lambda: b.execute(call, args("statement_import", st_args(uw, sid))).fetchone()[0])
        blocked = False
        for _ in range(100):
            blocked = i.sql("SELECT %s = ANY (pg_blocking_pids(%s))", [a.info.backend_pid, b.info.backend_pid])[0][0]
            if blocked:
                break
            time.sleep(0.05)
        assert blocked and not waiting.done()
        a.commit()
        assert waiting.result(timeout=30)["code"] == "E-INPUT-KIND"
    assert i.sql("SELECT count(*) FROM tfai_statement WHERE source_id = %s", [sid]) == [(0,)]


@pytest.mark.req("SRC-007")
def test_a_kind_the_user_declared_is_kept(uw):
    """The Operator path (source_candidate names the kind): the R0 rule is unchanged in both directions."""
    i, own, cid = uw["i"], uw["own"], uw["cid"]
    st = i.register(own, cid, GL.replace("4412", "4414").encode(), f"declared-{uuid.uuid4().hex[:6]}.csv", "text/csv")
    assert i.code(own, "ledger_report_import", **gl_args(uw, st)) == "E-INPUT-KIND"
    led = i.register(own, cid, statement().encode() + b"2026-03-30,X,1.00,\n", f"declared-{uuid.uuid4().hex[:6]}.csv",
                     "text/csv", kind="LEDGER_SNAPSHOT")
    assert i.code(own, "statement_import", **st_args(uw, led)) == "E-INPUT-KIND"


@pytest.mark.req("SRC-007")
def test_the_use_check_is_internal_and_guarded(uw):
    i = uw["i"]
    # called outside a tool call it is refused, and no other role than the runtime's may call it
    assert i.sql("SELECT has_function_privilege('public', 'public.tfai_source_use_do(uuid, uuid, text)', 'EXECUTE'), "
                 "has_function_privilege('tfai_app', 'public.tfai_source_use_do(uuid, uuid, text)', 'EXECUTE')") == \
        [(False, True)]
    with psycopg.connect(i.app_dsn(), autocommit=True) as c, pytest.raises(psycopg.Error):
        c.execute("SELECT public.tfai_source_use_do(%s, %s, 'LEDGER')", [uw["cid"], uuid.uuid4()])


@pytest.mark.req("OPS-015")
def test_the_correction_is_reversible_and_comes_back_the_same(uw, tmp_path_factory):
    """With imports of CSV@3 in place, the reverse gives head 36 with CSV@2 and the old rule; again forward. Rows that
    head 36 cannot hold (a report's rows as a snapshot) stop it before anything changes."""
    down = ("migrate", "--database", "operator", "banking", "0022_rel_r1_dlt")
    res = uw["i"].manage(*down, check=False)
    assert res.returncode != 0 and "E-REVERSE-DATA" in res.stdout + res.stderr, res.stdout + res.stderr
    assert uw["i"].sql("SELECT schema_head FROM tfai_instance") == [(37,)]
    fw = drive_world(tmp_path_factory, "userev")
    w = first_use(fw, ledger=False)
    i, own, fns = w["i"], w["own"], [
        "public.tfai_tool_snapshot_import(jsonb)", "public.tfai_ledger_report_import_do(uuid, bigint, jsonb)",
        "public.tfai_trial_balance_import_do(uuid, bigint, jsonb)", "public.tfai_r0_statement_import(jsonb)",
        "public.tfai_recon_inputs_wp05(uuid, uuid, date)", "public.tfai_extraction_submit_do(uuid, bigint, jsonb)"]

    def state():
        return i.sql("SELECT (SELECT schema_head FROM tfai_instance), tfai_parser_current('CSV'), "
                     "to_regprocedure('public.tfai_source_use_do(uuid, uuid, text)') IS NOT NULL, "
                     "(SELECT md5(string_agg(pg_get_functiondef(f::regprocedure), '|' ORDER BY f)) FROM unnest(%s::text[]) f), "
                     "(SELECT md5(string_agg(t::text, '|' ORDER BY name)) FROM tfai_tool t)",
                     [fns])[0]

    here = state()
    assert here[:3] == (37, "CSV@3", True)
    src = arrive(fw, w["co"], GL, "gl.csv")
    i.ok(own, "ledger_report_import", **gl_args(w, src))
    for _ in range(2):
        res = i.manage(*down, check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        old = state()
        assert old[:3] == (36, "CSV@2", False) and old[3] != here[3] and old[4] != here[4]
        assert i.code(own, "ledger_report_import", **gl_args(w, src)) == "E-INPUT-KIND"  # the defect of 0c11ea8
        res = i.manage("migrate", "--database", "operator", "--noinput", check=False)
        assert res.returncode == 0, res.stdout + res.stderr
        assert state() == here
    assert i.ok(own, "ledger_report_import", **gl_args(w, src))["outcome"] == "UNCHANGED"
