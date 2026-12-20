"""WP-03 increment D2, K3: the figure trace store (FSD 1.0 Part B FU-32 items 1, 3, 4 and 5; NFR-021, DOC-005;
AT-074 R1a milestone in builder form; TFAI-DEC-R1A-002).

One isolated synthetic instance with one synthetic company (tests/b19_world.Books). Workpaper lines cite synthetic
extracted values read by a synthetic AI host from verified synthetic PDF sources, synthetic CSV statement lines, a
synthetic manual record, a source and a marked assumption. The tools are called as the runtime calls them
(tfai_api_call); tools/trace_recompute.py recomputes the traced figures independently. Synthetic data only."""
import json
import subprocess
import sys
import uuid
from pathlib import Path

import psycopg
import pytest

from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp03_exceptions import STATEMENT, ok, pdf, reading, refused, statement

ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture(scope="module")
def tw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-trace")
    inst = Inst("wp03t", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03t"), "--password-file", str(pw))
    bk = Books(inst, "TA")
    gen = [t for t in inst.ok(bk.owner, "workpaper_template_list", company_id=bk.cid)["templates"]
           if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    inst.ok(bk.owner, "workpaper_template_activate", company_id=bk.cid, template_id="GENERIC_DRAFT_V1",
            template_sha256=gen["sha256"])
    bk.acct2 = inst.settle(bk.owner, "account_register", company_id=bk.cid, kind="BANK", currency="CAD",
                           institution="Synthetic Bank", display_name="Savings", identifier="5555")["account_id"]
    yield {"inst": inst, "A": bk}


def workpaper(bk, title):
    return ok(bk.i.call(bk.owner, "workpaper_create", company_id=bk.cid, template_id="GENERIC_DRAFT_V1", title=title,
                        period_start="2026-01-01", period_end="2026-12-31"))["workpaper_id"]


def line(bk, wp, amount, **src):
    return ok(bk.i.call(bk.owner, "workpaper_line_add", company_id=bk.cid, workpaper_id=wp, category="Synthetic",
                        description=f"Synthetic {uuid.uuid4().hex[:6]}", amount=amount, currency="CAD", **src))["line_id"]


def export(bk, wp):
    return bk.i.call(bk.owner, "workpaper_export", company_id=bk.cid, workpaper_id=wp)


def trace_of(i, line_id):
    rows = i.sql("SELECT t.id::text, t.value_minor, t.formula, t.rule_ref, "
                 "array_agg(k.link_kind || ':' || coalesce(k.link_id::text, '') ORDER BY k.link_no) "
                 "FROM tfai_figure_trace t JOIN tfai_figure_trace_link k ON k.company_id = t.company_id "
                 "AND k.trace_id = t.id WHERE t.output_kind = 'WORKPAPER_LINE' AND t.output_id = %s "
                 "GROUP BY t.id, t.value_minor, t.formula, t.rule_ref", [line_id])
    assert len(rows) <= 1
    return rows[0] if rows else None


# ---------------------------------------------------------------- FU-32 items 1 and 3: every line figure is traced
def attest(i, a, line_id, reason="Synthetic reason: the figure was agreed with the bank", web=True, **over):
    ch = ok(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=line_id))["trace"]
    inp = {"company_id": a.cid, "line_id": line_id, "trace_id": ch["trace_id"], "value_minor": ch["value_minor"],
           "currency": ch["currency"], "reason": reason} | over
    return (i.web_call if web else i.call)(a.owner, "figure_attest", **inp)


@pytest.mark.req("NFR-021")
def test_every_workpaper_line_figure_is_traced_as_copied_or_entered(tw):
    i, a = tw["inst"], tw["A"]
    vals, rec, src = reading(a)
    st, txn = statement(a, a.acct2, "2026-05-10", 50000)  # one line of -120.00
    manual = ok(i.call(a.usr, "manual_record_create", company_id=a.cid, source_id=src["source_id"], date="2026-03-05",
                       amount="200.00", currency="CAD", description="Synthetic deposit slip"))["manual_record_id"]
    wp = workpaper(a, "Synthetic trace")
    lines = {
        "copy_value": line(a, wp, "1150.00", source_type="EXTRACTED_VALUE", source_id=vals["closing_balance"]),
        "copy_neg": line(a, wp, "-50.00", source_type="EXTRACTED_VALUE", source_id=vals["line.2.amount"]),
        "copy_txn": line(a, wp, "-120.00", source_type="TXN_LINE", source_id=txn),
        "negated_txn": line(a, wp, "120.00", source_type="TXN_LINE", source_id=txn),  # the outflow as an expense
        "copy_manual": line(a, wp, "200.00", source_type="MANUAL_RECORD", source_id=manual),
        "entered_source": line(a, wp, "75.00", source_type="SOURCE", source_id=src["source_id"]),
        "assumption": line(a, wp, "10.00", assumption_text="Synthetic estimate of the bank fee"),
    }
    got = {k: trace_of(i, v) for k, v in lines.items()}
    assert {k: (g[1], g[2]) for k, g in got.items()} == {
        "copy_value": (115000, "COPY@1"), "copy_neg": (-5000, "COPY@1"), "copy_txn": (-12000, "COPY@1"),
        "negated_txn": (12000, "NEGATED@1"), "copy_manual": (20000, "COPY@1"), "entered_source": (7500, "ENTERED@1"), "assumption": (1000, "ENTERED@1")}
    assert got["copy_txn"][4] == ["TXN_LINE:" + txn] and got["assumption"][4] == ["ASSUMPTION:"]
    assert got["entered_source"][4] == ["SOURCE:" + src["source_id"]]
    assert all(g[3] is None for g in got.values())  # no rule or rate before R2
    # R1A2-REV-007: a line citing an amount-bearing record but saying another amount is refused, whoever writes it (an
    # AI host's line citing CAD 1150.00 and saying CAD 1100.00; a date value cited for an amount; a statement line
    # cited with another amount); nothing is written. Red before the correction: each was recorded as ENTERED@1.
    n = i.sql("SELECT count(*) FROM tfai_workpaper_line WHERE workpaper_id = %s", [wp])[0][0]
    for amount, kind, sid in (("1100.00", "EXTRACTED_VALUE", vals["closing_balance"]),
                              ("5.00", "EXTRACTED_VALUE", vals["period_end"]), ("-121.00", "TXN_LINE", txn),
                              ("121.00", "TXN_LINE", txn), ("201.00", "MANUAL_RECORD", manual)):
        r = refused(i.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Synthetic",
                           description="Synthetic mismatched copy", amount=amount, currency="CAD", source_type=kind,
                           source_id=sid))
        assert r["code"] == "E-TRACE-AMOUNT", r
    assert i.sql("SELECT count(*) FROM tfai_workpaper_line WHERE workpaper_id = %s", [wp])[0][0] == n
    # a superseding line gets its own trace; the export reads the current lines
    new = ok(i.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Synthetic",
                    description="Synthetic corrected", amount="1150.00", currency="CAD", source_type="EXTRACTED_VALUE",
                    source_id=vals["closing_balance"], supersedes_line_id=lines["entered_source"]))["line_id"]
    assert trace_of(i, new)[2] == "COPY@1" and trace_of(i, lines["entered_source"])[2] == "ENTERED@1"
    # the entered figure is not exported until the user attests it, and only in the web app with a reason (F-157)
    ln = i.sql("SELECT line_no FROM tfai_workpaper_line WHERE id = %s", [lines["assumption"]])[0][0]
    r = refused(export(a, wp))
    assert (r["code"], r.get("row")) == ("E-TRACE-MISSING", ln)
    assert refused(attest(i, a, lines["assumption"], web=False))["code"] == "E-USER-ACTION-REQUIRED"
    assert refused(attest(i, a, lines["assumption"], value_minor=1001))["code"] == "E-VALUE-CHANGED"
    assert refused(attest(i, a, lines["assumption"], currency="USD"))["code"] == "E-VALUE-CHANGED"
    r = refused(attest(i, a, lines["assumption"], reason=" "))
    assert (r["code"], r.get("rule")) == ("E-FIELD-RULE", "F-157")
    assert refused(attest(i, a, lines["copy_value"]))["code"] == "E-TRACE-AMOUNT"  # a copy needs no attestation
    assert i.sql("SELECT count(*) FROM tfai_figure_attestation") == [(0,)]
    ch = ok(attest(i, a, lines["assumption"], reason="Synthetic estimate agreed with account 123456789"))
    assert ch["trace"]["attestation"]["valid"] is True and ch["trace"]["recomputable"] is False
    reason = ch["trace"]["attestation"]["reason"]  # digits masked as every free text (WP-01)
    assert reason.startswith("Synthetic estimate agreed with account ") and "123456789" not in reason
    assert refused(attest(i, a, lines["assumption"]))["code"] == "E-STATE-TRANSITION"
    assert i.sql("SELECT action, detail->>'value_minor' FROM tfai_audit_event WHERE action = 'FIGURE_ATTESTED'") == [
        ("FIGURE_ATTESTED", "1000")]
    ex = ok(export(a, wp))
    assert [t["line_id"] for t in ex["trace"]] == [lines[k] for k in lines if k != "entered_source"] + [new]
    assert {t["formula"] for t in ex["trace"]} == {"COPY@1", "NEGATED@1", "ENTERED@1"}
    assert [t["attested"] for t in ex["trace"] if t["formula"] == "ENTERED@1"] == [True]
    assert all(t["recomputable"] for t in ex["trace"] if t["formula"] in ("COPY@1", "NEGATED@1"))
    assert ex["trace"][0]["links"] == [{"kind": "EXTRACTED_VALUE", "id": vals["closing_balance"]}]
    md = ex["markdown"]
    assert "\n## Trace\n\n" in md
    assert f"amount_minor 115000 CAD = COPY@1 of EXTRACTED_VALUE {vals['closing_balance']}" in md
    assert "amount_minor 1000 CAD = ENTERED@1 (attested by the user) of ASSUMPTION" in md
    assert f"amount_minor 12000 CAD = NEGATED@1 of TXN_LINE {txn}" in md
    assert ok(export(a, wp))["markdown"] == md  # the same state gives the same export
    # traces and attestations are append-only
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_figure_trace SET value_minor = 1 WHERE output_id = %s", [lines["copy_value"]])
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("DELETE FROM tfai_figure_trace_link WHERE company_id = %s", [a.cid])
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            c.execute("UPDATE tfai_figure_attestation SET reason = 'x'")
    tw["wp"], tw["lines"], tw["vals"], tw["src"], tw["txn"] = wp, lines, vals, src, txn


# ---------------------------------------------------------------- FU-32 item 4, DOC-005: figure to source in one query
@pytest.mark.req("DOC-005")
def test_figure_trace_reaches_the_source_document_and_its_custody_copy(tw):
    i, a = tw["inst"], tw["A"]
    lines, vals, src = tw["lines"], tw["vals"], tw["src"]
    ch = ok(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=lines["copy_value"]))
    assert ch["trace"]["formula"] == "COPY@1" and ch["output"]["amount_minor"] == 115000
    (lk,) = ch["links"]
    assert lk["kind"] == "EXTRACTED_VALUE" and lk["amount_minor"] == 115000
    assert lk["value"]["value"] == "1150.00" and lk["value"]["value_id"] == vals["closing_balance"]
    assert lk["source"]["source_id"] == src["source_id"] and lk["source"]["sha256"] == src["sha256"]
    assert lk["source"]["copy"]["copy_file_id"] == src["copy_file_id"] and lk["source"]["copy"]["copy_head_revision"]
    # a statement line reaches the PARSER value it was read from, the CSV source and its custody copy
    ch = ok(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=lines["copy_txn"]))
    (lk,) = ch["links"]
    assert lk["amount_minor"] == -12000 and lk["statement_line"]["txn_line_id"] == tw["txn"]
    assert lk["value"]["method"] == "PARSER" and lk["value"]["key"] == f"line.{lk['statement_line']['line_no']}.amount"
    assert lk["source"]["sha256"] and lk["source"]["copy"]["copy_file_id"]
    # a manual record reaches its source; an assumption reaches nothing and says so
    ch = ok(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=lines["copy_manual"]))
    assert ch["links"][0]["source"]["source_id"] == src["source_id"]
    ch = ok(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=lines["assumption"]))
    assert ch["links"] == [{"kind": "ASSUMPTION"}] and ch["trace"]["formula"] == "ENTERED@1"
    assert refused(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=str(uuid.uuid4())))["code"] == "E-NOT-FOUND"
    # 20 sampled figures, each from figure to source SHA-256 and custody copy in one query
    wp = workpaper(a, "Synthetic sample")
    more = [reading(a)[0] for _ in range(2)]
    keys = [("opening_balance", "1000.00"), ("closing_balance", "1150.00"), ("line.1.amount", "200.00"),
            ("line.2.amount", "-50.00")]
    ids = [line(a, wp, amt, source_type="EXTRACTED_VALUE", source_id=v[k]) for v in [vals] + more for k, amt in keys]
    for n in range(8):
        _, txn = statement(a, a.acct2, f"2026-07-{n + 1:02d}", 38000 - 100 * n, amount_minor=-100)
        ids.append(line(a, wp, "-1.00", source_type="TXN_LINE", source_id=txn))
    assert len(ids) == 20
    rows = i.sql("SELECT t.output_id::text, c->'trace'->>'formula', l->'source'->>'sha256', "
                 "l->'source'->'copy'->>'copy_file_id', (l->>'amount_minor')::bigint = t.value_minor "
                 "FROM tfai_figure_trace t CROSS JOIN LATERAL tfai_trace_chain(t.company_id, t.id) c "
                 "CROSS JOIN LATERAL jsonb_array_elements(c->'links') l "
                 "WHERE t.output_kind = 'WORKPAPER_LINE' AND t.output_id = ANY(%s::uuid[])", [ids])
    assert sorted(r[0] for r in rows) == sorted(ids)
    assert all(r[1] == "COPY@1" and len(r[2]) == 64 and r[3] and r[4] for r in rows), rows
    assert ok(export(a, wp))["trace"][19]["formula"] == "COPY@1"
    tw["sample_wp"] = wp


# ---------------------------------------------------------------- FU-32 item 3: an untraced figure is not exported
@pytest.mark.req("NFR-021")
def test_the_export_refuses_a_figure_whose_trace_is_missing_or_broken(tw):
    i, a = tw["inst"], tw["A"]
    vals, _, _ = reading(a)
    wp = workpaper(a, "Synthetic broken")
    first = line(a, wp, "1000.00", source_type="EXTRACTED_VALUE", source_id=vals["opening_balance"])
    second = line(a, wp, "1150.00", source_type="EXTRACTED_VALUE", source_id=vals["closing_balance"])
    assert ok(export(a, wp))["trace"][1]["line_id"] == second
    n2 = i.sql("SELECT line_no FROM tfai_workpaper_line WHERE id = %s", [second])[0][0]
    with psycopg.connect(i.super_url(), autocommit=True) as c:  # a defect simulated below the K3 functions
        c.execute("SET session_replication_role = replica")
        c.execute("DELETE FROM tfai_figure_trace_link k USING tfai_figure_trace t WHERE k.company_id = t.company_id "
                  "AND k.trace_id = t.id AND t.output_id = %s", [second])
    r = refused(export(a, wp))
    assert (r["code"], r.get("row")) == ("E-TRACE-MISSING", n2)
    # a line written below the trigger has no trace at all; the migration's backfill traces it
    wp2 = workpaper(a, "Synthetic backfill")
    kept = line(a, wp2, "200.00", source_type="EXTRACTED_VALUE", source_id=vals["line.1.amount"])
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        new = c.execute("INSERT INTO tfai_workpaper_line SELECT company_id, gen_random_uuid(), workpaper_id, line_no + 1, "
                        "category, 'Synthetic below the trigger', amount_minor, currency, source_type, source_id, "
                        "is_assumption, assumption_text, tax_status, NULL, created_by, now() FROM tfai_workpaper_line "
                        "WHERE id = %s RETURNING id::text, line_no", [kept]).fetchone()
    assert trace_of(i, new[0]) is None
    r = refused(export(a, wp2))
    assert (r["code"], r.get("row")) == ("E-TRACE-MISSING", new[1])
    assert refused(i.call(a.owner, "figure_trace", company_id=a.cid, line_id=new[0]))["code"] == "E-TRACE-MISSING"
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute("SET ROLE tfai_svc")
        c.execute("SELECT public.tfai_trace_record(company_id, id) FROM public.tfai_workpaper_line "
                  "WHERE workpaper_id = %s", [wp2])
    assert trace_of(i, new[0])[2] == "COPY@1" and ok(export(a, wp2))["trace"][1]["line_id"] == new[0]
    # R1A2-REV-007: a line written before the copy rule whose figure differs from its record is UNVERIFIED@1 when
    # traced: it is never exported and cannot be attested; a superseding line replaces it
    wp3 = workpaper(a, "Synthetic unverified")
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute("SET session_replication_role = replica")
        old = c.execute("INSERT INTO tfai_workpaper_line SELECT company_id, gen_random_uuid(), %s, 1, category, "
                        "'Synthetic written before the rule', 21000, currency, source_type, source_id, is_assumption, "
                        "assumption_text, tax_status, NULL, created_by, now() FROM tfai_workpaper_line WHERE id = %s "
                        "RETURNING id::text", [wp3, kept]).fetchone()[0]
        c.execute("SET session_replication_role = origin")
        c.execute("SET ROLE tfai_svc")
        c.execute("SELECT public.tfai_trace_record(company_id, id) FROM public.tfai_workpaper_line WHERE id = %s", [old])
    assert trace_of(i, old)[1:3] == (21000, "UNVERIFIED@1")
    assert (refused(export(a, wp3))["code"], refused(export(a, wp3)).get("row")) == ("E-TRACE-MISSING", 1)
    assert refused(attest(i, a, old))["code"] == "E-TRACE-AMOUNT"
    fixed = ok(i.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp3, category="Synthetic",
                      description="Synthetic corrected copy", amount="200.00", currency="CAD",
                      source_type="EXTRACTED_VALUE", source_id=vals["line.1.amount"], supersedes_line_id=old))["line_id"]
    assert [t["line_id"] for t in ok(export(a, wp3))["trace"]] == [fixed]
    # the runtime cannot write or read the trace tables
    with psycopg.connect(i.super_url(), autocommit=True) as c:
        c.execute("SET ROLE tfai_app")
        with pytest.raises(psycopg.Error, match="permission denied"):
            c.execute("SELECT count(*) FROM tfai_figure_trace")
    assert first


# ---------------------------------------------------------------- FU-32 item 5, AT-074: independent recomputation
@pytest.mark.req("NFR-021")
def test_an_independent_recomputation_matches_every_sampled_figure(tw):
    i, a = tw["inst"], tw["A"]

    def run(*args):
        res = subprocess.run([sys.executable, str(ROOT / "tools" / "trace_recompute.py"), "--dsn", i.super_url(),
                              "--company", a.cid, *args], capture_output=True, text=True, timeout=120)
        return res.returncode, json.loads(res.stdout)

    rc, out = run("--sample", "20", "--seed", "7")
    # the broken trace of the previous test is reported if it is sampled; sample every figure of the sound workpapers
    sound = i.sql("SELECT t.id::text FROM tfai_figure_trace t JOIN tfai_workpaper_line l ON l.company_id = t.company_id "
                  "AND l.id = t.output_id WHERE l.workpaper_id = ANY(%s::uuid[])", [[tw["wp"], tw["sample_wp"]]])
    assert out["checked"] == 20
    bad = {m["trace_id"] for m in out["mismatches"]}
    assert not bad & {r[0] for r in sound}, out
    rc, out = run("--sample", "1000")
    # the broken link of the previous test; the superseded UNVERIFIED@1 figure written before the copy rule
    assert rc == 1 and sorted(m["problem"] for m in out["mismatches"]) == ["NO_LINK", "UNVERIFIED"], out
    # R1A2-REV-007: the attested entered figure is reported as entered, never as recomputed; the superseded entered
    # figure is in no output and needs no attestation
    assert out["recomputed"] >= 24 and out["entered"] == 1 and out["superseded_entered"] == 1
