"""WP-03 increment F: the three WP-03 web views (FSD 1.0 Part B FU-11 item 0; FU-3 item 2, FU-21, FU-32 item 5;
INT-015, EXC-005, NFR-021; TFAI-DEC-R1A-002).

One isolated synthetic instance with two synthetic companies. Synthetic AI-host readings of verified synthetic PDF
sources wait for confirmation, raise a balance exception and a document-total exception (dispositioned), and a
confirmed reading is cited by a workpaper line. The Owner of company A signs in to the web application through
tfai_web_session_open, as the Worker does after Google sign-in. worker/test/review.test.mjs then runs the Worker unchanged
in Node against this instance as tfai_app: every page and the confirmation POST go through tfai_web_call. Afterwards
the decisions are checked in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets
import uuid

import psycopg
import pytest

from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp03_exceptions import STATEMENT, ok, pdf, reading, val
from .test_wp09a_backup import binding_of
from .test_worker import _uri, run_node

NODE_TESTS = 11
REGION = {"x": 0.55, "y": 0.62, "w": 0.3, "h": 0.04}


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def session(inst, user):
    """A web session of ``user`` opened as the Worker opens one: the cookie token, and the CSRF token derived from it
    (worker/src/web.js csrfOf), each stored only as a SHA-256."""
    sub = inst.web_subject(user)  # the one Google subject bound to the user (b19_world)
    b = json.dumps(binding_of(inst))
    token = secrets.token_urlsafe(32)
    csrf = sha(f"csrf:{token}")
    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [b, sha(sub), sha(token), sha(csrf)]).fetchone()[0]
    assert r["ok"], r
    return token


@pytest.fixture(scope="module")
def vw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-web")
    inst = Inst("wp03w", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03w"), "--password-file", str(pw))
    a, b = Books(inst, "WA"), Books(inst, "WB")
    gen = [t for t in inst.ok(a.owner, "workpaper_template_list", company_id=a.cid)["templates"]
           if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    inst.ok(a.owner, "workpaper_template_activate", company_id=a.cid, template_id="GENERIC_DRAFT_V1",
            template_sha256=gen["sha256"])
    # 1. a reading that waits for confirmation: a region on the page image, and an untrusted description with markup
    pend = [dict(v) for v in STATEMENT]
    for v in pend:
        if v["key"] == "closing_balance":
            v["locator"] = {"page": 1, "line": 30, "region": REGION}
        if v["key"] == "line.2.amount":  # R1A2-REV-010: a value on page two
            v["locator"] = {"page": 2, "line": 3, "region": REGION}
    pend.append(val("line.1.description", '<script>alert("x")</script> Synthetic deposit', 10))
    pvals, prec, psrc = reading(a, pend, confirm=False)
    # 2. a statement whose closing balance does not follow: BALANCE_MISMATCH (open)
    bad = [dict(v) for v in STATEMENT]
    for v in bad:
        if v["key"] == "closing_balance":
            v["value"] = "1200.00"
    reading(a, bad)
    # 3. a bill whose total is wrong: DOCUMENT_TOTAL_MISMATCH, dispositioned as a defect of the document
    _, _, bsrc = reading(a, [val("subtotal", "100.00"), val("tax_amount", "13.00"), val("total", "113.50"),
                             val("line.1.amount", "100.00")], kind="BILL")
    x = inst.sql("SELECT id::text FROM tfai_exception WHERE subject_id = %s AND code = 'DOCUMENT_TOTAL_MISMATCH'",
                 [bsrc["source_id"]])[0][0]
    ok(inst.call(a.owner, "exception_disposition", company_id=a.cid, exception_id=x,
                 disposition="SOURCE_DOCUMENT_DEFECTIVE", note="Synthetic: the supplier's total is wrong"))
    # 4. a confirmed reading cited by a workpaper line (its trace reaches the source and its Processed copy)
    cvals, crec, csrc = reading(a)
    wp = ok(inst.call(a.owner, "workpaper_create", company_id=a.cid, template_id="GENERIC_DRAFT_V1",
                      title="Synthetic <i>trace</i>", period_start="2026-01-01", period_end="2026-12-31"))["workpaper_id"]
    line = ok(inst.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Synthetic",
                        description="Synthetic closing balance", amount="1150.00", currency="CAD",
                        source_type="EXTRACTED_VALUE", source_id=cvals["closing_balance"]))["line_id"]
    # R1A2-REV-007: a figure the user entered (an assumption), exported only once attested in the Trace view
    entered = ok(inst.call(a.owner, "workpaper_line_add", company_id=a.cid, workpaper_id=wp, category="Synthetic",
                           description="Synthetic fee estimate", amount="12.50", currency="CAD",
                           assumption_text="Synthetic estimate of the March fee"))["line_id"]
    # company B: a reading of its own (never reachable from company A's pages)
    _, brec, _ = reading(b, confirm=False)
    token = session(inst, a.owner)
    fixture = {"dsn": _uri(inst.app_dsn()), "binding": inst.sql("SELECT public.tfai_op_instance_binding()")[0][0],
               "token": token, "a": a.cid, "b": b.cid, "a_name": "CO-WA Synthetic",
               "pending": {"record_id": prec["record_id"], "copy_file_id": psrc["copy_file_id"],
                           "values": {v["key"]: {"value_id": v["value_id"], "value_sha256": v["value_sha256"]}
                                      for v in prec["values"]}},
               "b_record": brec["record_id"], "workpaper": wp, "line": line, "entered": entered,
               "source_sha256": csrc["sha256"],
               "copy_file_id": csrc["copy_file_id"], "region": REGION}
    env = dict(os.environ, TFAI_WP03_WEB_FIXTURE=json.dumps(fixture, default=str))
    yield {"inst": inst, "a": a, "b": b, "env": env, "pending": prec, "pvals": pvals, "wp": wp, "entered": entered}


@pytest.mark.req("INT-015")
@pytest.mark.req("EXC-005")
@pytest.mark.req("NFR-021")
@pytest.mark.req("DOC-006")
def test_the_confirmation_worklist_and_trace_views_through_the_worker(vw):
    inst, a = vw["inst"], vw["a"]
    out = run_node(vw["env"], "test/review.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-3000:]
    # what the Worker's requests left in K3: one value confirmed by the signed-in Owner, one rejected with the fixed
    # reason; the others still wait (no value was confirmed without the F-077 box or with a changed hash)
    rows = dict(inst.sql("SELECT key, state || ':' || coalesce(confirmed_by_id::text, '') || ':' || "
                         "coalesce(rejected_reason, '') FROM tfai_extracted_value WHERE record_id = %s",
                         [vw["pending"]["record_id"]]))
    assert rows["closing_balance"] == f"CONFIRMED:{a.owner['id']}:", rows
    # R1A2-REV-010: the page-two value was confirmed only once the page box named page two
    assert rows["line.2.amount"] == f"CONFIRMED:{a.owner['id']}:", rows
    assert rows["opening_balance"] == \
        "REJECTED::The user found in the web view that the value does not match the document.", rows
    rest = {k: v for k, v in rows.items() if k not in ("closing_balance", "opening_balance", "line.2.amount")}
    assert rest and all(v in ("EXTRACTED::", "VALIDATED::") for v in rest.values()), rows
    audit = inst.sql("SELECT detail->>'confirmed', detail->>'rejected' FROM tfai_audit_event "
                     "WHERE action = 'EXTRACTION_CONFIRM' AND subject_ref = %s ORDER BY id",
                     ["extraction_record:" + vw["pending"]["record_id"]])
    assert audit == [("1", "0"), ("0", "1"), ("1", "0")], audit
    # R1A2-REV-007: the entered figure was attested once, through the Worker, with the reason typed in the form; the
    # workpaper now exports
    assert inst.sql("SELECT a.value_minor, a.currency, a.reason, a.attested_by FROM tfai_figure_attestation a "
                    "JOIN tfai_figure_trace t ON t.id = a.trace_id WHERE t.output_id = %s", [vw["entered"]]) == [
        (1250, "CAD", "Synthetic: the fee schedule of the bank", a.owner["id"])]
    assert ok(inst.call(a.owner, "workpaper_export", company_id=a.cid, workpaper_id=vw["wp"]))["trace"][1]["attested"]


@pytest.mark.req("OPS-001")
def test_the_web_channel_reaches_the_view_tools_and_no_other_wp03_tool(vw):
    """The web channel's tool list (tfai_call_entry_app): the tools of the views and the worklist of the Home page pass to the session check;
    submitting a reading, raising, resolving or dispositioning an exception and the parse request stay in the AI chat."""
    inst = vw["inst"]
    b = json.dumps(binding_of(inst))

    def entry(tool):
        return inst.sql("SELECT tfai_call_entry_app(%s::jsonb, %s, %s) ->> 'code'", [b, "0" * 64, tool])[0][0]

    for tool in ("extraction_get", "extraction_confirm", "exception_list", "workpaper_list", "workpaper_get",
                 "figure_trace", "figure_attest", "intake_status", "proposal_decide", "worklist"):
        assert entry(tool) == "E-WEB-SESSION", tool
    for tool in ("extraction_submit", "exception_raise", "exception_resolve", "exception_disposition",
                 "exception_threshold_set", "statement_balance_confirm", "parse_request", "dependency_status",
                 "workpaper_line_add", "workpaper_export"):
        assert entry(tool) == "E-UNKNOWN-TOOL", tool


@pytest.mark.req("INT-015")
def test_extraction_get_lists_the_readings_that_wait_for_confirmation(vw):
    inst, a, b = vw["inst"], vw["a"], vw["b"]

    def listed(bk, **inp):
        return inst.call(bk.owner, "extraction_get", company_id=bk.cid, **inp)

    got = ok(listed(a, review="NEEDS_CONFIRMATION"))["records"]
    # the pending reading of A only: the confirmed readings and B's reading are not listed
    assert [r["record_id"] for r in got] == [vw["pending"]["record_id"]], got
    assert got[0]["pending"] == len([v for v in vw["pending"]["values"] if v["present"]]) - 3
    assert set(got[0]) == {"record_id", "source_id", "kind", "method", "binding", "created_at", "pending", "source_name", "second_reading"}
    assert len(ok(listed(b, review="NEEDS_CONFIRMATION"))["records"]) == 1
    for bad in ({"review": "ALL"}, {"review": None}, {"review": "NEEDS_CONFIRMATION", "record_id": vw["pending"]["record_id"]},
                {"review": "NEEDS_CONFIRMATION", "source_id": str(uuid.uuid4())}):
        assert listed(a, **bad)["code"] == "E-INPUT-FILTER", bad
    # the other forms are unchanged
    assert listed(a)["code"] == "E-NOT-FOUND"
    assert ok(listed(a, record_id=vw["pending"]["record_id"]))["records"][0]["review"] == "NEEDS_CONFIRMATION"


@pytest.mark.req("INT-015")
def test_one_document_page_is_confirmed_at_once_through_the_worker(vw):
    """REL-R1-USE-005: a reading of two pages; the user confirms the values of each page together, bound to the hash of
    every value shown, the values of page two only with the page box; a page holding a rejected value confirms the rest"""
    inst, a = vw["inst"], vw["a"]
    values = [dict(v, locator={"page": 2, "line": 3}) if v["key"].startswith("line.2.") else dict(v) for v in STATEMENT]
    _, rec, _ = reading(a, values, confirm=False)
    by_page = {n: [{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "key": v["key"]}
                   for v in rec["values"] if v["present"] and v["locator"]["page"] == n] for n in (1, 2)}
    assert len(by_page[1]) == 6 and len(by_page[2]) == 2, by_page
    fixture = dict(json.loads(vw["env"]["TFAI_WP03_WEB_FIXTURE"]), pages={"record_id": rec["record_id"], **by_page})
    out = run_node(dict(vw["env"], TFAI_WP03_WEB_FIXTURE=json.dumps(fixture)), "test/review_page.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 4" in out, out[-3000:]
    rows = dict(inst.sql("SELECT key, state || ':' || coalesce(confirmed_by_id::text, '') FROM tfai_extracted_value "
                         "WHERE record_id = %s", [rec["record_id"]]))
    assert rows.pop("opening_balance") == "REJECTED:", rows
    assert set(rows.values()) == {f"CONFIRMED:{a.owner['id']}"}, rows
    assert inst.sql("SELECT detail->>'confirmed', detail->>'rejected' FROM tfai_audit_event "
                    "WHERE action = 'EXTRACTION_CONFIRM' AND subject_ref = %s ORDER BY id",
                    ["extraction_record:" + rec["record_id"]]) == [("0", "1"), ("5", "0"), ("2", "0")]


# ---------------------------------------------------------------- the migration itself (keep last)
@pytest.mark.req("OPS-015")
def test_the_migration_is_reversible(vw):
    inst = vw["inst"]

    def state():
        return inst.sql("SELECT (SELECT schema_head FROM tfai_instance), "
                        "(SELECT params::text FROM tfai_tool WHERE name = 'extraction_get'), "
                        "position('figure_trace' IN pg_get_functiondef('public.tfai_call_entry_app(jsonb,text,text)'"
                        "::regprocedure)) > 0, "
                        "md5(pg_get_functiondef('public.tfai_extraction_get_do(uuid,jsonb)'::regprocedure))")[0]

    fwd = state()
    assert fwd[:3] == (60, "{record_id,source_id,review}", True)
    res = inst.manage("migrate", "--database", "operator", "sources", "0013_wp03_formats", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    back = state()
    assert back[:3] == (15, "{record_id,source_id}", False) and back[3] != fwd[3]
    res = inst.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == fwd
