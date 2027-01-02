"""WP-09a part 2, increment D2: the execution of a confirmed reset, archive or deletion request (FSD 1.0 FU-33 (b) step 6
and (c); OPS-015, OPS-016; NFR-013 (3); AT-075 with its negatives; TFAI-BDR-S3-001 §11).

Three synthetic companies besides the one under test, one of them rich (statements, events, proposals approved and
posted, a ledger snapshot with its read-back, verified sources with their custody records): a confirmed reset clears every
record the verified snapshot holds and nothing of another company; an archive clears nothing and refuses every later
writer; a deletion clears the company and leaves its tombstone, and its backup still restores it. The guards of the
append-only tables refuse every other DELETE as before. The last company is the executor's own test over every company
table: one synthetic row in each table the ordinary flow leaves empty (written by the test as the database superuser,
triggers and foreign keys off), and a request brought to VERIFIED by the test with the snapshot of those rows, since such
rows cannot pass a restore verification; it says what it is in its name. Synthetic data only."""
import datetime
import hashlib
import json
import re
import uuid

import psycopg
import pytest
from psycopg.types.json import Json, Jsonb

from operations.bk_local_agent import Agent
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, binding_of, bk_login, register_agent
from .test_wp09a_recover import fresh, recover_cli
from .test_wp09a_reset import Bg, Web, legal_name, night, request, row, steps, verify, wait_for_lock, write_ok

KEPT_ON_RESET = ("tfai_company", "tfai_membership", "tfai_client", "tfai_client_use", "tfai_client_share",  # a reset empties the books; the client stays
                 "tfai_company_holder", "tfai_holder_offer", "tfai_platform_access", "tfai_platform_view", "tfai_store")  # and so do its holder and who was let in
COMPANY_TABLES = ("SELECT c.relname::text FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace "
                  "AND c.relkind IN ('r', 'p') AND c.relrowsecurity AND EXISTS (SELECT 1 FROM pg_attribute a "
                  "WHERE a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped) ORDER BY 1")


@pytest.fixture(scope="module")
def rx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-execute")
    src = Inst("rx", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-rx"), "--password-file", str(pw))
    books = {n: Books(src, n) for n in ("RXA", "RXB", "RXC", "RXD")}
    a = books["RXA"]
    a.snapshot(a.entry(a.posted()))  # a posted entry, read back from a ledger snapshot
    a.approved()  # and one approved proposal still to post
    books["RXC"].approved()  # a company that keeps its verified sources and custody records throughout
    web = {n: Web(src, b.owner) for n, b in books.items()}
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    root = tmp / "drive"
    agent = Agent(bk_login(src), register_agent(src, "k4-execute"), root, binding_of(src), batch=50)
    assert agent.run_cycle()["outcome"] == "MATERIALIZED"
    w = {"src": src, "tmp": tmp, "books": books, "web": web, "key": key, "root": root, "agent": agent}
    yield w
    src.sql("DELETE FROM tfai_clock_override")
    key.close()


# ------------------------------------------------------------------------------------------------------ helpers
def tables(w):
    return [t for (t,) in w["src"].sql(COMPANY_TABLES)]


def counts(w, cid):
    """Rows of the company in each company table (the audit table: every row of the company)."""
    q = " UNION ALL ".join(f"SELECT '{t}', count(*) FROM public.{t} WHERE company_id = %(c)s" for t in tables(w))
    return dict(w["src"].sql(q, {"c": cid}))


def digest(w, n, audit_max):
    return w["src"].sql("SELECT tfai_bk.reset_digest(%s, %s)", [w["books"][n].cid, audit_max])[0][0]


def diff(w, a, b):
    return w["src"].sql("SELECT tfai_bk.digest_diff(%s::jsonb, %s::jsonb)", [json.dumps(a), json.dumps(b)])[0][0]


def audit_max(w):
    return w["src"].sql("SELECT max(id) FROM tfai_audit_event")[0][0]


def company(w, n):
    return w["src"].sql("SELECT workspace_state, profile_version_current, archived_at FROM tfai_company WHERE id = %s",
                        [w["books"][n].cid])[0]


def verified(w, n, action, label):
    """A request of company ``n`` brought to VERIFIED by the real night and the Operator's restore verification."""
    rid = request(w, n, action)
    sid = night(w)["set_id"]
    res = verify(w, rid, fresh(w, label))
    assert res.returncode == 0, res.stderr
    assert row(w, rid)["state"] == "VERIFIED"
    return rid, sid


def preview(w, n, rid):
    p = w["web"][n].signin().call("reset_preview", company_id=w["books"][n].cid, request_id=rid)
    assert p["ok"], p
    return p


def confirm(w, n, rid, p, conn=None, typed=None):
    return w["web"][n].call("reset_confirm", conn=conn, company_id=w["books"][n].cid, request_id=rid,
                            set_id=p["preview"]["set_id"], preview_sha256=p["preview_sha256"],
                            typed_name=typed or p["preview"]["legal_name"], confirm=True)


# ----------------------------------------------------------------------------------- FU-33 (b) step 6: the reset
@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-016")
def test_a_confirmed_reset_clears_every_record_of_the_company_and_nothing_of_another(rx):
    src, a = rx["src"], rx["books"]["RXA"]
    m0 = audit_max(rx)
    others = {n: digest(rx, n, m0) for n in ("RXB", "RXC", "RXD")}
    rid, sid = verified(rx, "RXA", "RESET", "rxt1")
    snap = row(rx, rid)["snapshot"]
    held = {k for k, t in snap["tables"].items() if t["rows"]}
    # the rich company holds records of every R1a area the ordinary flow writes
    assert {"tfai_account", "tfai_statement", "tfai_txn_line", "tfai_economic_event", "tfai_event_member",
            "tfai_proposal", "tfai_proposal_version", "tfai_confirmation", "tfai_posting_attestation",
            "tfai_ledger_snapshot", "tfai_ledger_row", "tfai_readback", "tfai_source_record", "tfai_source_batch",
            "tfai_custody_binding", "tfai_verification_receipt", "tfai_csv_mapping", "tfai_ledger_designation",
            "tfai_profile_version", "tfai_settings_version", "tfai_membership", "tfai_audit_event"} <= held, held
    # the preview names the effect on each table: everything is cleared but the company and its access
    p = preview(rx, "RXA", rid)
    v = p["preview"]
    effect = {t["table"]: t["effect"] for t in v["tables"]}
    assert effect == {k: ("KEPT" if k in KEPT_ON_RESET else "CLEARED") for k in snap["tables"]}
    cleared = {k: t["rows"] for k, t in snap["tables"].items() if k not in KEPT_ON_RESET}
    assert v["clears_total"] == sum(cleared.values()) and sum(v["clears"].values()) == v["clears_total"]
    assert (v["reset_log"], v["audit_after_snapshot"], v["drive_originals"], v["read_only_after"]) == (
        "KEPT", "KEPT", "KEPT", False)
    r = confirm(rx, "RXA", rid, p)
    assert r["ok"] is True, r
    assert (r["outcome"], r["action"], r["cleared"], r["company_state"], r["archived"]) == (
        "CONFIRMED", "RESET", True, "ACTIVE", False), r
    # exactly the snapshot's rows were cleared, and none of the company's rows is left but its access and the audit
    # events written after the snapshot (this request's own trail)
    assert r["cleared_rows"] == cleared and r["cleared_total"] == sum(cleared.values())
    q = row(rx, rid)
    left = {k: n for k, n in counts(rx, a.cid).items() if n}
    assert left == {"tfai_membership": snap["tables"]["tfai_membership"]["rows"],
                    "tfai_company_holder": snap["tables"]["tfai_company_holder"]["rows"],
                    "tfai_audit_event": left.get("tfai_audit_event")}, left
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND id <= %s",
                   [a.cid, q["audit_max_id"]]) == [(0,)]
    assert company(rx, "RXA")[0::2] == ("ACTIVE", None)
    # the other companies did not change
    assert all(diff(rx, others[n], digest(rx, n, m0)) == [] for n in others)
    # the log keeps the step with what was cleared; the request names its executing transaction
    assert steps(rx, rid) == ["REQUESTED", "BACKED_UP", "VERIFIED", "PREVIEWED", "CONFIRMED"]
    d = src.sql("SELECT detail FROM tfai_reset_log WHERE request_id = %s AND step = 'CONFIRMED'", [rid])[0][0]
    assert (d["cleared"], d["cleared_rows"], d["company_state"], d["archived"]) == (True, cleared, "ACTIVE", False)
    assert q["executed_xid"] is not None and q["detail"]["cleared_total"] == sum(cleared.values())
    # the company starts again empty: its settings, an account and a mapping are written anew
    src.settle(a.owner, "profile_set", company_id=a.cid, fiscal_year_end="12-31", fiscal_period_start="2027-01-01",
               functional_currency="CAD")
    assert src.ok(a.owner, "account_list", company_id=a.cid)["accounts"] == []
    assert write_ok(rx, "RXA")["ok"] is True
    # NFR-013 (3): the set the reset rests on is kept
    keep = {k["set_id"]: k["classes"] for k in src.sql("SELECT tfai_bk.retention()")[0][0]["keep"]}
    assert "RESET_BASIS" in keep[sid]
    rx["A"], rx["A_set"] = rid, sid


# ------------------------------------------------------------------------- the guards outside the executor
@pytest.mark.req("OPS-015")
def test_every_other_delete_of_an_append_only_record_is_refused_as_before(rx):
    src, c = rx["src"], rx["books"]["RXC"]
    stmts = {"tfai_audit_event": "E-AUDIT-APPEND-ONLY", "tfai_source_record": "E-IMMUTABLE",
             "tfai_verification_receipt": "E-IMMUTABLE", "tfai_custody_binding": "E-IMMUTABLE",
             "tfai_source_batch": "E-IMMUTABLE"}
    # the database superuser, and the executor's own role outside a request's execution (it holds DELETE on every
    # company table and bypasses row level security)
    with psycopg.connect(src.super_url(), autocommit=True) as conn:
        for role in ("postgres", "tfai_bk_owner"):
            if role != "postgres":
                conn.execute(f"SET ROLE {role}")
            for tbl, code in stmts.items():
                with pytest.raises(psycopg.Error, match=code):
                    conn.execute(f"DELETE FROM {tbl} WHERE company_id = %s", [c.cid])
            conn.execute("RESET ROLE")
    # the tables' owner (the Operator role) sees no company row to delete (row level security, no delete policy)
    with psycopg.connect(src.migrator_dsn(), autocommit=True) as conn:
        for tbl in stmts:
            assert conn.execute(f"DELETE FROM {tbl} WHERE company_id = %s", [c.cid]).rowcount == 0
    # the key of the guards' exception is the executor's: no other role writes it, and a request never starts with it
    with psycopg.connect(src.migrator_dsn(), autocommit=True) as conn:
        with pytest.raises(psycopg.Error, match="E-RESET-GUARD"):
            conn.execute("UPDATE tfai_reset_request SET executed_xid = pg_current_xact_id() WHERE request_id = %s",
                         [rx["A"]])
        with pytest.raises(psycopg.Error, match="E-RESET-GUARD"):
            conn.execute("INSERT INTO tfai_reset_request (subject_company, legal_name, action, scope, user_id, state, "
                         "requested_at, executed_xid) VALUES (%s, 'x', 'RESET', 'COMPANY', 1, 'REQUESTED', now(), "
                         "pg_current_xact_id())", [c.cid])
    # the executor runs only for a verified request, and only from the confirmation (tfai_svc)
    with pytest.raises(psycopg.Error, match="E-RESET-STATE"):
        src.sql("SELECT tfai_bk.reset_execute(%s)", [rx["A"]])
    with psycopg.connect(src.migrator_dsn(), autocommit=True) as conn:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT tfai_bk.reset_execute(%s)", [rx["A"]])
    assert counts(rx, c.cid)["tfai_source_record"] > 0


# -------------------------------------------------------------------------------- FU-33 (c): the archive
@pytest.mark.req("OPS-015")
def test_a_confirmed_archive_clears_nothing_and_makes_the_company_read_only(rx):
    src, b, web = rx["src"], rx["books"]["RXB"], rx["web"]["RXB"]
    before = counts(rx, b.cid)
    rid, sid = verified(rx, "RXB", "ARCHIVE", "rxt2")
    p = preview(rx, "RXB", rid)
    v = p["preview"]
    assert {t["effect"] for t in v["tables"]} == {"KEPT"} and (v["clears"], v["clears_total"]) == ({}, 0)
    assert (v["clears_records"], v["removes_company"], v["read_only_after"]) == (False, False, True)
    m = row(rx, rid)["audit_max_id"]
    snap = digest(rx, "RXB", m)
    r = confirm(rx, "RXB", rid, p)
    assert (r["ok"], r["outcome"], r["cleared"], r["cleared_rows"], r["cleared_total"], r["company_state"],
            r["archived"]) == (True, "CONFIRMED", False, {}, 0, "ACTIVE", True), r
    # nothing was cleared: only the company row changed (its archive time)
    assert diff(rx, snap, digest(rx, "RXB", m)) == ["tfai_company"]
    after = counts(rx, b.cid)
    assert {k: n for k, n in after.items() if k != "tfai_audit_event"} == {
        k: n for k, n in before.items() if k != "tfai_audit_event"}
    state, _, archived_at = company(rx, "RXB")
    assert state == "ACTIVE" and archived_at is not None
    assert row(rx, rid)["executed_xid"] is None
    # every writer is refused; reads go on
    assert write_ok(rx, "RXB") == {"ok": False, "code": "E-COMPANY-ARCHIVED"}
    assert src.code(b.owner, "export_open", company_id=b.cid) == "E-COMPANY-ARCHIVED"
    web.signin()
    assert web.call("settings_submit", company_id=b.cid, base_version_no=1, content={})["code"] == "E-COMPANY-ARCHIVED"
    assert src.ok(b.owner, "account_list", company_id=b.cid)["accounts"]
    assert web.call("settings_get", company_id=b.cid)["ok"] is True
    st = web.call("reset_status", company_id=b.cid)
    assert (st["frozen"], st["archived"]) == (False, True)
    # the company switcher hides it unless asked (FU-35 item 4)
    listed = {c["company_id"]: c for c in src.ok(b.owner, "company_list")["companies"]}
    assert b.cid not in listed
    listed = {c["company_id"]: c for c in src.ok(b.owner, "company_list", include_archived=True)["companies"]}
    assert listed[b.cid]["archived"] is True and listed[b.cid]["workspace_state"] == "ACTIVE"
    # an archived company is not reset or archived again; its deletion may be asked for
    for action in ("RESET", "ARCHIVE"):
        r = web.signin().call("reset_request", company_id=b.cid, action=action, scope="COMPANY")
        assert (r["ok"], r["code"]) == (False, "E-COMPANY-ARCHIVED"), r
    assert steps(rx, rid) == ["REQUESTED", "BACKED_UP", "VERIFIED", "PREVIEWED", "CONFIRMED"]
    assert src.sql("SELECT detail->'archived' FROM tfai_reset_log WHERE request_id = %s AND step = 'CONFIRMED'",
                   [rid]) == [(True,)]


# ------------------------------------------------------------------------------ FU-33 (c): the deletion
@pytest.mark.req("OPS-015")
@pytest.mark.req("NFR-013")
def test_a_confirmed_deletion_clears_the_company_and_leaves_its_tombstone(rx):
    src, b, web = rx["src"], rx["books"]["RXB"], rx["web"]["RXB"]
    m0 = audit_max(rx)
    other = digest(rx, "RXC", m0)
    rid, sid = verified(rx, "RXB", "DELETE", "rxt3")
    snap = row(rx, rid)["snapshot"]
    p = preview(rx, "RXB", rid)
    effect = {t["table"]: t["effect"] for t in p["preview"]["tables"]}
    assert effect == {k: ("TOMBSTONE" if k == "tfai_company" else "CLEARED") for k in snap["tables"]}
    assert p["preview"]["removes_company"] is True
    # the confirmation holds the company lock: a writer waiting for it finds no company afterwards
    with psycopg.connect(src.app_dsn()) as conn:
        r = confirm(rx, "RXB", rid, p, conn=conn)
        assert r["ok"] is True, r
        bg = Bg(lambda: write_ok(rx, "RXB"))
        bg.start()
        wait_for_lock(rx)
        conn.commit()
    bg.join(30)
    assert bg.exc is None and bg.res["code"] == "E-NOT-FOUND" and b.cid not in {c["company_id"] for c in bg.res.get("companies", [])}, (bg.exc, bg.res)
    assert (r["outcome"], r["action"], r["cleared"], r["company_state"]) == ("CONFIRMED", "DELETE", True, "DELETED")
    assert r["cleared_rows"] == {k: t["rows"] for k, t in snap["tables"].items() if k != "tfai_company"}
    # the tombstone: the company row, DELETED, its archive time kept; no member, no record but the audit events after
    # the snapshot
    state, _, archived_at = company(rx, "RXB")
    assert state == "DELETED" and archived_at is not None
    assert {k for k, n in counts(rx, b.cid).items() if n} == {"tfai_audit_event"}
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND id <= %s",
                   [b.cid, row(rx, rid)["audit_max_id"]]) == [(0,)]
    # the company is gone for its former Owner: not listed, every call answers as for a company that does not exist
    for flag in (False, True):
        assert b.cid not in {c["company_id"] for c in
                             src.ok(b.owner, "company_list", include_archived=flag)["companies"]}
    assert src.code(b.owner, "account_list", company_id=b.cid) == "E-NOT-FOUND"
    assert web.signin().call("reset_status", company_id=b.cid)["code"] == "E-NOT-FOUND"
    assert web.call("reset_request", company_id=b.cid, action="DELETE", scope="COMPANY")["code"] == "E-NOT-FOUND"
    # the reset log survives with the whole trail; the other company did not change
    assert steps(rx, rid) == ["REQUESTED", "BACKED_UP", "VERIFIED", "PREVIEWED", "CONFIRMED"]
    assert src.sql("SELECT detail->>'company_state' FROM tfai_reset_log WHERE request_id = %s AND step = 'CONFIRMED'",
                   [rid]) == [("DELETED",)]
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'RESET_CONFIRMED'",
                   [b.cid]) == [(1,)]
    assert diff(rx, other, digest(rx, "RXC", m0)) == []
    # NFR-013 (3): the deleted company is still in its backup: the set restores it as the snapshot recorded it
    out = rx["tmp"] / "verification-deleted.json"
    res = recover_cli(src, "verify-company", "--folder", rx["root"], "--set", sid, "--key-file", rx["key"].secret,
                      "--company", b.cid, "--out", out, target=fresh(rx, "rxt4"))
    assert res.returncode == 0, res.stderr
    assert diff(rx, json.loads(out.read_text())["company_digests"][b.cid], snap) == []
    rx["B_set"] = sid


@pytest.mark.req("NFR-013")
def test_the_nights_after_a_deletion_go_on_and_keep_its_basis(rx):
    src = rx["src"]
    res = night(rx)
    assert res["outcome"] in ("MATERIALIZED", "SKIPPED_UNCHANGED"), res
    keep = {k["set_id"]: k["classes"] for k in src.sql("SELECT tfai_bk.retention()")[0][0]["keep"]}
    assert "RESET_BASIS" in keep[rx["B_set"]] and "RESET_BASIS" in keep[rx["A_set"]]
    # the deleted company no longer counts for the installation's fiscal year end (retention, BDR §5); the reset one
    # does (its settings were accepted again)
    assert src.sql("SELECT tfai_bk.installation_year_end()") == [("12-31",)]


# ------------------------------------------------------------------- the executor over every company table
def _json_sample(col, checks):
    c = re.escape(col)
    if any(re.search(r"jsonb_typeof\(%s\) = 'array'" % c, k) for k in checks):
        return ["synthetic"] if any(re.search(r"jsonb_array_length\(%s\) >= 1" % c, k) for k in checks) else []
    return {}


def _allowed(col, checks):
    for chk in checks:
        m = re.search(r"\(?\(?%s\)?(?:::text)?\s*=\s*ANY\s*\(+(?:ARRAY)?\[\s*'([^']*)'" % re.escape(col), chk)
        if m:
            return m.group(1)
        m = re.search(r"\b%s\b\)?(?:::text)?\s*=\s*'([^']*)'" % re.escape(col), chk)
        if m:
            return m.group(1)
    return None


def _sample(col, typ, checks):
    if typ in ("jsonb", "json"):
        return (Jsonb if typ == "jsonb" else Json)(_json_sample(col, checks))
    allowed = _allowed(col, checks)
    if allowed is not None:
        return allowed
    if col.endswith("sha256") or any(re.search(r"\b%s ~ '\^\[0-9a-f\]\{64\}\$'" % re.escape(col), k) for k in checks):
        return "a" * 64
    t = typ.split("(")[0]
    simple = {"uuid": lambda: str(uuid.uuid4()), "text": lambda: "synthetic-" + uuid.uuid4().hex[:8],
              "character varying": lambda: "synthetic-" + uuid.uuid4().hex[:8], "integer": lambda: 1,
              "bigint": lambda: 1, "smallint": lambda: 1, "numeric": lambda: 0, "boolean": lambda: False,
              "date": lambda: datetime.date(2026, 1, 2), "bytea": lambda: b"synthetic",
              "interval": lambda: datetime.timedelta(days=1), "xid8": lambda: None}
    if t in simple:
        return simple[t]()
    if t.startswith("timestamp"):
        return datetime.datetime(2026, 1, 2, tzinfo=datetime.timezone.utc)
    if t.endswith("[]"):
        return []
    raise AssertionError(f"no synthetic sample for {col} {typ}")


# the checks that tie columns together, per table: one consistent synthetic row
EMPTY = hashlib.sha256(b"{}").hexdigest()
SHAPES = {
    # TFAI-DEC-NEXT-002: the ledger
    "tfai_entry": {"line_count": 2}, "tfai_entry_line": {"debit_minor": 1, "credit_minor": 0}, "tfai_line_confirmation": {"basis": "BEFORE", "confirmed_by_id": None},
    # TFAI-DEC-NEXT-002: the holder and the authorization of the administrator
    "tfai_holder_offer": {"user_id": 1, "offered_by_id": 2, "state": "OPEN", "closed_at": None},
    "tfai_platform_access": {"given_at": datetime.datetime(2026, 1, 2, tzinfo=datetime.timezone.utc), "hours": 24, "ends_at": datetime.datetime(2026, 1, 3, tzinfo=datetime.timezone.utc),
                             "reason": "Synthetic reason", "ended_at": None, "ended_by_id": None},
    "tfai_platform_view": {"call_no": 1, "tools": ["company_list"]},
    # TFAI-DEC-R1C-001
    "tfai_client": {"gmail": None, "gmail_key": None, "user_id": None},
    "tfai_client_use": {"month": datetime.date(2026, 1, 1)},
    "tfai_client_share": {"state": "ADDING", "folder_id": "synthFolder02"},
    "tfai_inbox_file": {"file_id": "synthFile3", "revision": "r1", "state": "WAITING"},
    "tfai_client_todo": {"state": "OPEN", "kind": "MANUAL"},
    "tfai_client_mail": {"state": "QUEUED"},
    "tfai_client_delivery": {"fiscal_year": 2026},
    "tfai_invoice_mark": {"mark": "ACCEPTED", "carried": "INBOX"},
    # TFAI-DEC-NEXT-003: the review of the invoices
    "tfai_invoice_review": {"actor": "AI", "result": "OK", "points": Jsonb([]), "findings": Jsonb([]), "change": Jsonb({}), "number": None},
    "tfai_invoice_series": {"prefix": "Syn"},
    # TFAI-DEC-NEXT-007: matching with one press, quotes and invoices, payments, bills
    "tfai_invoice_press": {"rows": Jsonb([{}]), "counts": Jsonb({})}, "tfai_line_no_invoice": {"state": "MARKED", "source_id": None},
    "tfai_sale_document": {"kind": "INVOICE", "origin": "PERSON", "from_id": None, "plan_day": None}, "tfai_sale_event": {"event": "SENT", "number": None, "data": Jsonb({})},
    "tfai_payment": {"side": "INCOME", "kind": "WRITE_OFF", "state": "POSTED", "account_id": None}, "tfai_bill": {"side": "EXPENSE", "kind": "BILL", "state": "POSTED", "origin": "PERSON"},
    "tfai_change_over": {"state": "DRAFT", "content": Jsonb({}), "entry_no": None, "reason": None},
    "tfai_dividend_plan": {"no": 1, "version_no": 1, "state": "OFFERED", "content": Jsonb({}), "figures": Jsonb({}), "amount_minor": 1, "declared_on": None, "source_id": None, "entry_no": None, "reason": None},
    "tfai_pack_text": {"span": "YEAR", "part": "YEAR", "version_no": 1, "origin": "AI", "state": "DRAFT", "sentences": Jsonb([]), "refused": 0, "figures_sha256": "0" * 64},
    "tfai_booking": {"kind": "JOURNAL", "state": "POSTED", "account_id": None, "party_id": None, "version_no": 1, "reason": None, "origin": "PERSON"},
    # TFAI-DEC-NEXT-007: the files of the bank, the securities of investment accounts
    "tfai_statement_file": {"version_no": 1, "state": "REPEATED", "reason": None, "note": None, "statement_id": None, "content": Jsonb({}), "figures": Jsonb({})},
    "tfai_security_trade": {"n": 1, "action": "IN", "line_id": None, "units": 1}, "tfai_security_holding": {"n": 1, "security": "Synthetic Fund", "security_key": "SYNTHETIC FUND"},
    # TFAI-DEC-NEXT-004: the reconciliation of a year
    "tfai_rec_run": {"fiscal_year": 2026, "result": Jsonb({})},
    "tfai_rec_answer": {"item_key": "BALANCE:synthetic", "item_sha": "0" * 24, "kind": "EXPLAIN", "reason_code": "NO_DOCUMENT", "reason": "synthetic", "adjustment_id": None},
    # TFAI-DEC-NEXT-004: the CPA papers and the T2 draft
    "tfai_paper_event": {"actor": "PERSON", "kind": "PAPER", "code": "PAPER_LOANS", "state": "NEEDED", "title": None, "accounts": None, "question": None, "reason": "synthetic", "fact": None, "facts_sha256": None},
    "tfai_cpa_firm": {"version_no": 1, "firm": "Synthetic CPA", "cpa_name": None, "address": None, "phone": None, "email": None},
    "tfai_letter_text": {"code": "T2_FILING", "version_no": 1, "body": None},
    "tfai_tax_reason": {"form": "T2", "code": "360", "reason": None, "output_id": None, "stated_minor": 1, "calculated_minor": 2},
    # TFAI-DEC-NEXT-006: the files in the Drive of the platform
    "tfai_store": {"key": "0" * 32},
    "tfai_store_folder": {"path": "Inbox/2026", "drive_id": "synthDrive01"},
    "tfai_store_file": {"id": "pf_" + "0" * 32, "role": "INBOX", "path": "Inbox/2026/24-Invoice-Expense", "media_type": "application/pdf", "drive_id": None, "state": "PLANNED", "revision": None, "size_bytes": None,
                        "sha256": None, "md5": None, "code": None},
    "tfai_upload": {"year": 2026, "kind": "INVOICE_EXPENSE", "media_type": "application/pdf", "state": "OPEN", "closed_at": None},
    "tfai_store_copy": {"file_id": "pf_" + "0" * 32, "drive_id": None, "cipher_sha256": None, "key_mark": None},
    "tfai_message": {"side": "USER", "kind": "MESSAGE", "answer_to": None, "state": "SENT", "body": "Synthetic message", "approved_by_id": None},
    "tfai_leave": {"parts": 1, "items": "[]", "done": "{}", "missing": "[]", "confirmed_at": None},
    "tfai_cpa_wanted": {"name": "Synthetic CPA", "gmail": "wanted.cpa@example.com", "gmail_key": "wanted.cpa@example.com", "state": "WAITING"},
    "tfai_company_document": {"version_no": 1, "kind": "ARTICLES", "title": "Articles", "day": None, "valid_to": None},
    "tfai_wave_report": {"record_id": None, "medium": "PDF", "kind": "GL_DETAIL", "basis": "ACCRUAL", "state": "STOPPED", "checks": Jsonb([]), "data": Jsonb({}), "content_sha256": None, "report_id": None, "changes": Jsonb({}), "confirmed_by_id": None, "confirmed_at": None},
    "tfai_early_row": {"answer": "YEAR"},
    "tfai_line_note": {"version_no": 1, "note": "synthetic", "source_id": None},
    "tfai_system_file": {"file_id": "synthFile1", "again": False},
    "tfai_timesheet_paper": {"source_id": None, "origin": "USER", "from_date": "2026-01-05", "to_date": "2026-01-05", "days": Jsonb([{"date": "2026-01-05", "regular": "8"}]), "days_total": 8, "printed_total": None,
                             "approval": "APPROVED", "state": "WAITING", "same_as_id": None, "content_sha256": "0" * 64, "decided_by_id": None, "decided_at": None},
    "tfai_wage_outside": {"year": 2026, "version_no": 1, "answer": "NONE"},
    "tfai_cost_item": {"version_no": 1, "state": "ENTERED", "use": "INTERNET", "from_date": "2026-01-01", "to_date": "2026-01-31", "issued_on": "2026-01-31", "total_minor": 11300, "tax_minor": 1300,
                       "payer": "COMPANY", "paid_by": None, "source_id": None, "origin": "USER"},
    "tfai_source_out": {"removed": False, "hidden": [], "records": [], "set_by_id": 1},
    "tfai_inbox_check": {"file_id": "synthFile1", "revision": "r1", "year": 2026, "kind": "INVOICE_EXPENSE", "company_ok": True, "legible": True, "note": None},
    "tfai_inbox_change": {"file_id": "synthFile1", "name": "Bill.pdf", "action": "CHANGE", "old_folder": "2026/24-Invoice-Expense", "new_folder": "2027/24-Invoice-Expense", "sources": [], "periods": [], "numbers": [], "reason": None},
    "tfai_copy_move": {"copy_file_id": "synthCopy1", "archive": False, "year_name": "2026", "tried_at": None, "code": None, "moved_at": None},
    "tfai_invoice_number": {"side": "EXPENSE", "label": 2025, "no": 1, "number": "S-Y25-0001", "state": "GIVEN", "void_reason": None, "voided_by_id": None, "voided_at": None},
    "tfai_account_number": {"last4": "4321", "gone_by_id": None, "gone_at": None, "gone_reason": None},
    "tfai_cra_notice": {"version_no": 1, "record_id": None, "kind": "OTHER", "tax_account": "OTHER", "effect": "NONE", "amount_minor": None, "state": "ACTIVE", "done_on": None, "done_by_id": None, "done_at": None},
    "tfai_office_area": {"fiscal_year": 2026, "business_area": 1, "total_area": 2, "state": "WAITING"},
    "tfai_mail_message": {"message_id": "synthMail1", "state": "NEW"},
    "tfai_year_lock": {"act": "LOCK", "proof": Jsonb({})},
    "tfai_ledger_mark": {"mark": "ACCEPTED"},
    "tfai_year_check": {"what": "LEDGER", "fiscal_year": 2026, "items": Jsonb([]), "gaps": Jsonb([])},
    "tfai_account": {"masked_identifier": "****1234"},
    "tfai_company_quarantine": {"state": "QUARANTINED"},
    "tfai_custody_binding": {"kind": "RECOVERED", "binding_no": 2},
    "tfai_custody_event": {"status": "INCOMPLETE", "gap_text": "synthetic gap"},
    "tfai_delivery_attestation": {"kind": "OUTCOME_UNKNOWN"},
    "tfai_delivery_comparison": {"result": "MATCH"},
    "tfai_exception": {"code": "SYNTHETIC_CODE"},
    "tfai_export_item": {"item": "PACKAGE", "state": "NOT_EXPORTABLE"},
    "tfai_export_readback": {"ok": False, "reason": "synthetic"},
    # one origin (REL-R1-USE-003): a mapped file, not an ACCOUNT_LINES report; UNSUPPORTED needs no entry identity
    "tfai_ledger_snapshot": {"coverage_basis": "DECLARED", "form": "UNSUPPORTED", "mapping_id": uuid.UUID(int=6),
                             "report_id": None},
    "tfai_manual_match": {"state": "UNRESOLVED"},
    "tfai_proposal": {"kind": "EXPENSE", "origin": "MANUAL"},
    "tfai_proposal_version": {"content_sha256": EMPTY},
    "tfai_readback": {"result": "NO_MATCH"},
    "tfai_settings_version": {"content_sha256": EMPTY, "state": "PENDING_CONFIRMATION", "origin": "SYNTHETIC"},
    "tfai_skill_version": {"spec_sha256": EMPTY},
    "tfai_source_record": {"inbox_file_id": "synthInbox1", "copy_file_id": "synthCopy1", "integrity_state": "REJECTED",
                           "integrity_reason": "synthetic"},
    "tfai_sweep_run": {"mode": "ROUTINE"},
    "tfai_task": {"status": "READY", "input_line_ids": [uuid.UUID(int=1)]},
    "tfai_task_checkpoint": {"version_no": 1, "epoch": 2},
    "tfai_task_run": {"started_at": datetime.datetime(2026, 1, 2, tzinfo=datetime.timezone.utc),
                      "lease_expires_at": datetime.datetime(2026, 1, 3, tzinfo=datetime.timezone.utc)},
    "tfai_verification_receipt": {"purpose": "RECOVERED", "md5": "0" * 32},
    "tfai_workpaper_line": {"is_assumption": True, "assumption_text": "synthetic assumption"},
    # WP-02 (FU-1, FU-2)
    "tfai_agent_binding": {"status": "ACTIVE"},
    "tfai_drive_root_request": {"role": "INBOX", "folder_id": "synthFolder01", "state": "PENDING"},
    "tfai_intake_request": {"scope": "INBOX", "scope_hash": hashlib.sha256(b"INBOX").hexdigest(),
                            "entry_point": "PROCESS_INBOX", "state": "DONE",
                            "closed_at": datetime.datetime(2026, 1, 2, tzinfo=datetime.timezone.utc)},
    "tfai_intake_item": {"file_id": "synthFile1", "revision": "r1", "kind": "FILE", "step": "LISTED", "state": "PENDING"},
    "tfai_intake_receipt": {"inbox_file_id": "synthInbox2", "inbox_revision": "r1", "kind": "FILE", "outcome": "REJECTED",
                            "reason": "E-SYNTHETIC", "verifier_kind": "APPS_SCRIPT", "verifier_version": "synthetic"},
    "tfai_intake_report": {"code": "UNASSIGNED", "file_id": "synthFile2"},
    "tfai_native_export_receipt": {"file_id": "synthNative1", "version": 1, "kind": "PDF", "artifact_file_id": "synthArt1",
                                   "size_bytes": 1, "sha256": "0" * 64, "md5": "0" * 32},
    "tfai_native_source": {"file_id": "synthNative2", "version": 1, "mime_type": "application/vnd.google-apps.document",
                           "modified_time": "2026-01-02T00:00:00.000Z", "name": "synthetic"},
    "tfai_source_derived": {"kind": "PDF", "method": "DRIVE_EXPORT", "file_id": "synthDerived1", "revision": "r1",
                            "size_bytes": 1, "sha256": "0" * 64, "md5": "0" * 32},
    # WP-03 (FU-3)
    "tfai_extraction_record": {"kind": "OTHER", "copy_file_id": "synthCopy1", "copy_revision": "r1", "binding": "UNBOUND",
                               "binding_reason": "UNKNOWN", "method": "OCR", "method_version": "synthetic-1",
                               "processor": "host:synthetic", "currency": "CAD", "values_sha256": "0" * 64,
                               "state": "ACTIVE"},
    "tfai_extracted_value": {"key": "total", "present": True, "value": "1.00",
                             "value_sha256": hashlib.sha256(b"1.00").hexdigest(), "state": "EXTRACTED"},
    "tfai_second_reading": {"values_sha256": "0" * 64, "compared": 1, "differences": "[]", "method": "AI:synthetic",  # OD-109
                            "method_version": "synthetic-1", "processor": "host:synthetic", "read_by_id": 1,
                            "read_at": "2031-01-02T00:00:00Z", "reasons": [], "accepted_at": None, "basis": None},
    # WP-03 (FU-15)
    "tfai_dependency": {"consumer_kind": "PROPOSAL", "consumer_version": 1, "producer_kind": "SOURCE",
                        "producer_version": 1, "producer_hash": "0" * 64},
    "tfai_dep_consumer": {"consumer_kind": "PROPOSAL", "consumer_version": 1, "dep_state": "CURRENT"},
    # WP-03 (FU-21)
    "tfai_exception_threshold": {"code": "REVIEW_REQUIRED", "version_no": 1, "risk": "HIGH", "reason": "synthetic"},
    "tfai_exception_disposition": {"disposition": "SOURCE_STATEMENT_DEFECTIVE", "note": "synthetic"},
    # WP-03 (FU-32)
    "tfai_figure_trace": {"output_kind": "WORKPAPER_LINE", "figure": "amount_minor", "value_minor": 1, "currency": "CAD",
                          "formula": "ENTERED@1"},
    "tfai_figure_trace_link": {"link_no": 1, "link_kind": "ASSUMPTION", "link_id": None},
    "tfai_figure_attestation": {"value_minor": 1, "currency": "CAD", "reason": "synthetic"},  # R1A2-REV-007
    # WP-03 (FU-3 formats and the full-bytes path)
    "tfai_derivation": {"method": "ZIP_MEMBER", "method_version": "ZIP@1", "path": "synthetic.csv", "depth": 1,
                        "outcome": "DUPLICATE", "source_id": None, "related_source_id": uuid.UUID(int=2),
                        "file_id": "synthMember1", "sha256": "0" * 64, "size_bytes": 1},
    "tfai_container": {"family": "ZIP", "outcome": "EXPANDED", "code": None},
    "tfai_parse_request": {"state": "PENDING", "cells": None, "error_code": None, "completed_at": None},
    "tfai_parse_cell": {"row_no": 2, "column_key": "amount_column", "value": "12345678.00"},
    # WP-04 (FU-5)
    "tfai_fiscal_period": {"label": "FY2031-12-31", "start_date": "2031-01-01", "end_date": "2031-12-31", "kind": "REGULAR",
                           "status": "OPEN", "reason": "REGULAR", "settings_version_no": 1},
    # WP-04 (FU-16)
    "tfai_intake_run": {"mode": "CURRENT_YEAR", "retrieve_from": "2031-01-01", "retrieve_to": "2031-12-31",
                        "request_id": None, "repeats_run_id": None, "state": "OPEN", "started_by_id": 1,
                        "started_at": "2031-01-02T00:00:00Z", "closed_by_id": None, "closed_at": None, "summary": None},
    "tfai_expected_mark": {"kind": "STATEMENT", "account_id": None, "slot_start": "2031-01-01",
                           "reason": "Synthetic: no statement for this month", "marked_by_id": 1,
                           "marked_at": "2031-01-02T00:00:00Z", "withdrawn_by_id": None, "withdrawn_at": None},
    "tfai_company_knowledge": {"version_no": 1, "content": "{}", "generated_by_id": 1,
                               "content_sha256": "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
                               "generated_at": "2031-01-02T00:00:00Z"},
    # WP-04 (FU-16, FU-20)
    "tfai_ledger_report": {"kind": "TRIAL_BALANCE", "as_of": "2031-01-01", "currency": "CAD", "columns": "{}",
                           "row_count": 0, "lines_sha256": "0" * 64, "imported_by_id": 1,
                           "imported_at": "2031-01-02T00:00:00Z"},
    "tfai_ledger_report_line": {"line_no": 1, "source_row": 2, "account_code": "1000", "account_name": "Synthetic cash",
                                "debit_minor": 1, "credit_minor": 0},
    "tfai_reference_document": {"document_type": "CPA_FINAL_STATEMENTS", "values_sha256": "0" * 64, "period_end": "2031-12-31",
                                "registered_by_id": 1, "registered_at": "2031-01-02T00:00:00Z"},
    "tfai_reference_link": {"link_kind": "ASSESSES", "from_reference_id": uuid.UUID(int=3),
                            "to_reference_id": uuid.UUID(int=4), "recorded_by_id": 1,
                            "recorded_at": "2031-01-02T00:00:00Z"},
    "tfai_opening_baseline": {"evaluation_no": 1, "account_code": "1000", "currency": "CAD", "cpa_final_minor": None,
                              "ledger_opening_minor": 1, "difference_minor": None, "state": "UNVERIFIED",
                              "reason": "NO_CPA_FINAL_LINE", "exception_id": None, "evaluated_by_id": 1,
                              "evaluated_at": "2031-01-02T00:00:00Z"},
    "tfai_year_status": {"from_state": "OPEN", "to_state": "INTAKE_COMPLETE", "direction": "FORWARD", "reason": None,
                         "checklist": "[]", "checklist_sha256": "0" * 64, "recorded_by_id": 1,
                         "recorded_at": "2031-01-02T00:00:00Z"},
    # WP-05 (FU-17)
    "tfai_recon_rules": {"version_no": 1, "tolerances": "{}", "materiality_minor": None, "fx_rates": "[]",
                         "ledger_accounts": "{}", "rules_sha256": "0" * 64, "reason": "Synthetic rules",
                         "set_by_id": 1, "set_at": "2031-01-02T00:00:00Z"},
    "tfai_statement": {"mapping_id": uuid.UUID(int=5), "record_id": None},  # WP-05 A: one origin
    "tfai_class_rules": {"version_no": 1, "rules": "[]", "rules_sha256": "0" * 64, "reason": "Synthetic rules",
                         "set_by_id": 1, "set_at": "2031-01-02T00:00:00Z"},
    "tfai_line_class": {"version_no": 1, "class": "UNRESOLVED", "basis": "NONE", "rules_version": None, "rule_id": None,
                        "event_id": None, "reason": "no classification rule matches", "set_by_id": 1,
                        "set_at": "2031-01-02T00:00:00Z"},
    # WP-05 C (FU-17)
    "tfai_line_fx": {"version_no": 1, "txn_currency": "USD", "txn_minor": 1, "functional_minor": None,
                     "reason": "Synthetic FX record", "evidence": "Synthetic", "set_by_id": 1,
                     "set_at": "2031-01-02T00:00:00Z"},
    "tfai_recon_run": {"month": "2031-01-01", "run_no": 1, "ledger_account_code": "1000", "rules_version": 0,
                       "class_rules_version": 0, "statement_ids": [], "ledger_balance_state": "UNAVAILABLE",
                       "rejected_pairs": [], "input": "{}", "input_sha256": "0" * 64, "created_by_id": 1,
                       "created_at": "2031-01-02T00:00:00Z"},
    "tfai_recon_item": {"item_no": 1, "class": "BANK_ONLY", "pass": None, "currency": "CAD", "bank_minor": 1,
                        "ledger_minor": 0, "ledger_in_minor": 0, "difference_minor": 1, "reason_class": None,
                        "evidence": "{}", "carried_from": None},
    "tfai_recon_member": {"side": "BANK", "fingerprint": None, "signed_minor": 1, "on_date": "2031-01-02"},
    "tfai_recon_decision": {"decision_no": 1, "decision": "CONFIRM", "reason": None, "reason_class": None,
                            "evidence": None, "carried_from": None, "decided_by_id": 1,
                            "decided_at": "2031-01-02T00:00:00Z"},
    # WP-05 F (FU-19)
    "tfai_supplier_document": {"kind": "RECEIPT", "supplier": "Synthetic supplier", "supplier_key": "SYNTHETICSUPPLIER",
                               "document_number": None, "number_key": None, "issue_date": "2031-01-02", "due_date": None,
                               "currency": "CAD", "subtotal_minor": None, "tax_minor": None, "total_minor": 1,
                               "tax_code": None, "lines": "[]", "payer_marking": "NONE", "payment_status": "PAID",
                               "card_last4": None, "remuneration": [], "totals_state": "AGREE",
                               "source_sha256": "0" * 64, "values_sha256": "0" * 64, "value_refs": "{}",
                               "registered_by_id": 1, "registered_at": "2031-01-02T00:00:00Z"},
    "tfai_supplier_doc_class": {"version_no": 1, "class": "UNRESOLVED", "payer": "NONE", "basis": "NONE",
                                "line_id": None, "reason": "no payment evidence and no payer marking", "set_by_id": 1,
                                "set_at": "2031-01-02T00:00:00Z"},
    "tfai_supplier_doc_proposal": {"class_version_no": 1, "created_by_id": 1, "created_at": "2031-01-02T00:00:00Z"},
    # WP-06 A (FU-18)
    "tfai_ledger_detail_line": {"line_no": 1, "source_row": 2, "entry_date": "2031-01-02", "account_code": "2400",
                                "description": "Synthetic row", "debit_minor": 1, "credit_minor": 0,
                                "balance_minor": None},
    "tfai_ledger_aging_line": {"line_no": 1, "source_row": 2, "party": "Synthetic party", "document_number": None,
                               "document_date": None, "due_date": None, "total_minor": 1, "buckets": "{}"},
    "tfai_coa_line": {"line_no": 1, "source_row": 2, "account_code": "1000", "account_name": "Synthetic cash",
                      "account_type": "", "active": True, "gifi_code": None},
    # WP-06 B (FU-18)
    "tfai_coa_gifi": {"account_code": "1000", "version_no": 1, "gifi_code": None, "reason": "Synthetic reason",
                      "set_at": "2031-01-02T00:00:00Z"},
    # WP-06 C (FU-18)
    "tfai_ledger_compare": {"ledger_identity": "books-synthetic", "added_count": 0, "removed_count": 0,
                            "changed_count": 1, "unchanged_count": 0, "compared_at": "2031-01-02T00:00:00Z"},
    "tfai_ledger_difference": {"seq": 1, "entry_key": "G:J-1", "change": "CHANGED", "fields": "[]",
                               "old_sha256": "0" * 64, "new_sha256": "1" * 64, "accounts": "[]", "amount_minor": 0,
                               "currency": "CAD", "basis": "UNEXPECTED", "attestation_id": None,
                               "exception_id": "00000000-0000-4000-8000-000000000001"},
    # WP-06 D (FU-18)
    "tfai_ledger_change_request": {"token": "TFAI-ABCDEFGH", "origin_kind": "USER", "origin_item_id": None,
                                   "target_entry_key": None, "entry_date": "2031-01-02", "currency": "CAD",
                                   "lines": '[{"account": "1000", "debit_minor": 1, "credit_minor": 0}]',
                                   "reason": "Synthetic reason", "created_at": "2031-01-02T00:00:00Z"},
    "tfai_ledger_change_state": {"version_no": 1, "state": "OPEN", "compare_id": None, "difference_id": None,
                                 "note": "", "set_at": "2031-01-02T00:00:00Z"},
    # WP-06 E (FU-18)
    "tfai_cpa_adjustment": {"locator": "aje_1", "kind": "TAX_ONLY", "entry_date": "2031-01-02", "currency": "CAD",
                            "lines": None, "amount_minor": 1, "description": "Synthetic adjustment", "reference": None,
                            "record_id": "00000000-0000-4000-8000-000000000003", "source_id": "00000000-0000-4000-8000-000000000004",
                            "value_ids": ["00000000-0000-4000-8000-000000000001"], "change_request_id": None,
                            "workpaper_id": "00000000-0000-4000-8000-000000000002", "created_by_id": 1,
                            "created_at": "2031-01-02T00:00:00Z"},
    "tfai_cpa_adjustment_state": {"version_no": 1, "state": "IDENTIFIED", "workpaper_line_id": None, "set_by_id": 1,
                                  "set_at": "2031-01-02T00:00:00Z"},
    "tfai_user_decision": {"tool": "year_status_transition", "input": "{}", "input_sha256": "0" * 64,
                           "subject": "{}", "subject_sha256": "0" * 64, "preview": "{}", "preview_sha256": "0" * 64,
                           "decision_sha256": "0" * 64, "state": "PENDING", "preview_txid": None,
                           "proposed_by_id": 1, "proposed_via": "MCP", "proposed_at": "2031-01-02T00:00:00Z",
                           "decided_by_id": None, "decided_at": None, "reason": None, "result": None},
    # WP-12 (FU-36 to FU-39)
    "tfai_drive_folder": {"path": "50-Corp-Reports", "parent_id": "synthFolder01", "folder_id": "synthFolder02", "code": None,
                          "tried_at": "2031-01-02T00:00:00Z"},
    "tfai_output": {"report": "MISSING_DOCUMENTS", "fiscal_year": 2031, "variant": "", "version_no": 1, "name": "17 Missing documents 2031 v1",
                    "folder": "50-Corp-Reports/2031", "spec": "{}", "spec_sha256": "0" * 64, "totals": "[]", "state": "REQUESTED",
                    "tries": 0, "code": None, "files": "[]", "requested_by_id": 1, "requested_at": "2031-01-02T00:00:00Z", "closed_at": None},
    "tfai_requirement": {"requirement_no": 1, "revision": 1, "words": "Synthetic words", "understanding": "Synthetic understanding",
                         "effect": "AT_ONCE", "state": "ACTIVE", "note": None, "recorded_by_id": 1, "recorded_at": "2031-01-02T00:00:00Z",
                         "written_at": None},
    "tfai_event_log": {"kind": "EVENT", "code": "NOTE", "origin": "AI", "event_at": "2031-01-02T00:00:00Z", "last_at": "2031-01-02T00:00:00Z",
                       "text": "Synthetic entry", "state": None, "corrects_id": None, "recorded_by_id": 1, "written_at": None},
    # WP-14 (FU-40 to FU-46)
    "tfai_employee": {"code": "E001", "sin_cipher": None, "sin_key": None, "sin_last3": None, "sin_set_at": None},
    "tfai_employee_version": {"version_no": 1, "effective_from": "2031-01-02", "data": "{}"},
    "tfai_payroll_setting": {"version_no": 1, "effective_from": "2031-01-02", "remitter": "REGULAR"},
    "tfai_payroll_pack_use": {"pack": "T4127-124", "data_sha256": "0" * 64},
    "tfai_pay_period": {"frequency": "WEEKLY", "start_date": "2031-01-02", "end_date": "2031-01-08", "pay_date": "2031-01-08"},
    "tfai_timesheet_reading": {"state": "REFUSED", "basis": "FILE", "rows": "[]", "findings": "[]", "recorded_by_id": None},
    "tfai_pay_amount": {"kind": "BONUS", "amount_minor": 1, "reason": "Synthetic reason"},
    "tfai_pay_opening": {"year": 2031, "version_no": 1, "data": "{}"},
    "tfai_pay_line": {"version_no": 1, "state": "DRAFT", "pack": "T4127-124", "inputs": "{}", "result": "{}", "steps": "[]", "returned": None, "final_at": None},
    "tfai_payroll_payment": {"period_from": "2031-01-01", "period_to": "2031-01-31", "amount_minor": 1, "withdrawn_at": None},
    # WP-13 (FU-47 to FU-50)
    "tfai_customer_invoice": {"record_id": "00000000-0000-4000-8000-000000000001", "customer": "Synthetic Customer", "customer_key": "SYNTHETICCUSTOMER", "document_number": "S-1", "number_key": "S1", "issue_date": "2031-01-02",
                              "due_date": None, "service_from": None, "service_to": None, "subtotal_minor": None, "tax_minor": None, "total_minor": 1, "lines": "[]",
                              "source_sha256": "0" * 64, "values_sha256": "0" * 64, "value_refs": "{}"},
    "tfai_invoice_setting": {"version_no": 1, "roles": "{}", "names": "[]", "reason": "Synthetic reason"},
    "tfai_invoice_answer": {"side": "EXPENSE", "subject": "DOC:synthetic", "question": "KIND", "target": "", "answer": "EXPENSE", "value": "{}", "reason": "Synthetic reason"},
    "tfai_invoice_run": {"side": "EXPENSE", "fiscal_year": 2031, "result": "{}", "result_sha256": "0" * 64},
    # WP-17 (FU-51 to FU-54)
    "tfai_cost_setting": {"kind": "OFFICE", "effective_from": "2031-01-01", "content": "{}", "reason": "Synthetic reason"},
    "tfai_mileage_report": {"basis": "FILE", "state": "OPEN", "from_date": None, "to_date": None, "trips": "[]", "findings": "[]", "reason": "", "recorded_by_id": None},
    # WP-18 (FU-55 to FU-59)
    "tfai_gst_method": {"effective_from": "2031-01-01", "method": "REGULAR", "category": None, "source_id": None, "reason": "Synthetic reason"},
    "tfai_gst_return": {"from_date": "2031-01-01", "to_date": "2031-03-31", "method": "REGULAR", "result": "{}", "result_sha256": "0" * 64},
    "tfai_gst_event": {"kind": "BALANCE", "from_date": None, "to_date": None, "day": "2031-01-01", "detail": "{}", "return_id": None, "source_id": None, "line_id": None, "void_id": None, "reason": "Synthetic reason"},
    # WP-11 (FU-60 to FU-63)
    "tfai_deadline": {"rule_id": "T2-RETURN", "period_key": "2031-12-31", "from_date": "2031-01-01", "to_date": "2031-12-31", "state": "OPEN", "why": None, "due": "2032-06-30",
                      "rule_version": 1, "settings_version_no": 1, "note": "Synthetic note", "done_on": None, "done_by": None},
    "tfai_deadline_change": {"deadline_id": 1, "version_no": 1, "new_state": "OPEN", "new_due": "2032-06-30", "rule_version": 1, "settings_version_no": 1, "reason": "Synthetic reason", "origin": "DAILY"},
    "tfai_calendar_setting": {"remind_days": "{30,7,1}", "todoist": False},
    "tfai_todo_link": {"deadline_id": 1, "state": "UNKNOWN"},
    "tfai_todo_odd": {"task_id": "synthetic", "kind": "DUPLICATE", "deadline_id": 1},
    # WP-15 (FU-64)
    "tfai_register_entry": {"kind": "PAYEE", "version_no": 1, "state": "ACTIVE", "content": '{"name": "Synthetic", "t4a": "NO"}', "source_id": None, "reason": "Synthetic reason"},
    # WP-16 (FU-78)
    "tfai_cpa_package": {"type": "PACKAGE", "stage": "COLLECT", "papers": "[]", "zips": "[]", "gaps": "[]", "index_id": None, "code": None, "closed_at": None},
    # WP-07 (FU-6, FU-22)
    "tfai_work_task": {"state": "OPEN", "minutes": 60, "pins": "{}", "calls_max": 1, "retries_max": 0, "purpose": "Synthetic purpose"},
    "tfai_work_checkpoint": {"no": 1, "event": "CREATED", "content": "{}"},
    "tfai_work_object": {"object_type": "PROPOSAL"},
    "tfai_work_operation": {"key": "synthetic-0001", "state": "DONE"},
    "tfai_work_call": {"key": "synthetic-0001", "input_sha256": "0" * 64, "result": "{}"},
    "tfai_skill_test": {"spec_sha256": "0" * 64, "passed": True, "cases": "[]"},
}


def fill_every_table(w, cid):
    """One synthetic row of company ``cid`` in each company table that has none (superuser, triggers and foreign keys
    off): the tables the ordinary flow of increment D2 does not reach still hold a row to clear."""
    filled = []
    with psycopg.connect(w["src"].super_url()) as conn:
        conn.execute("SET session_replication_role = replica")
        for t in tables(w):
            if conn.execute(f"SELECT count(*) FROM public.{t} WHERE company_id = %s", [cid]).fetchone()[0]:
                continue
            cols = conn.execute(
                "SELECT a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull, "
                "(a.atthasdef OR a.attidentity <> '' OR a.attgenerated <> '') FROM pg_attribute a "
                "WHERE a.attrelid = %s::regclass AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum",
                [f"public.{t}"]).fetchall()
            checks = [c for (c,) in conn.execute("SELECT pg_get_constraintdef(oid) FROM pg_constraint "
                                                 "WHERE conrelid = %s::regclass AND contype = 'c' ORDER BY conname",
                                                 [f"public.{t}"])]
            shape = SHAPES.get(t, {})
            vals = {"company_id": cid}
            for name, typ, notnull, hasdef in cols:
                if name in shape:
                    vals[name] = shape[name]
                elif name != "company_id" and notnull and not hasdef:
                    vals[name] = _sample(name, typ, checks)
            vals.update(shape)
            conn.execute(f"INSERT INTO public.{t} ({', '.join(vals)}) VALUES ({', '.join(['%s'] * len(vals))})",
                         list(vals.values()))
            filled.append(t)
        conn.commit()
    return filled


@pytest.mark.req("OPS-015")
def test_executor_on_a_test_verified_request_clears_every_company_table(rx):
    src, d = rx["src"], rx["books"]["RXD"]
    rid = request(rx, "RXD", "DELETE")
    sid = night(rx)["set_id"]
    assert row(rx, rid)["state"] == "BACKED_UP"
    filled = fill_every_table(rx, d.cid)
    src.sql("INSERT INTO tfai_company_key (company_id, kind, value) VALUES (%s, 'SHORT_CODE', 'SYN1') "
            "ON CONFLICT (company_id, kind) DO UPDATE SET value = excluded.value", [d.cid])
    before = counts(rx, d.cid)
    assert all(before.values()) and len(before) == len(tables(rx)) >= 64, before
    assert "tfai_export" in filled and "tfai_task" in filled and "tfai_drive_root" in filled
    # the test brings the request to VERIFIED with the snapshot of the company as it now is (the synthetic rows have no
    # parents, so no restore verifies them; the restore verification itself is tested above)
    rec = json.dumps({"synthetic": "test-verified request", "set_id": sid})
    src.sql("WITH s AS (SELECT tfai_bk.reset_digest(subject_company, audit_max_id) AS snap FROM tfai_reset_request "
            "WHERE request_id = %(r)s) UPDATE tfai_reset_request q SET state = 'VERIFIED', snapshot = s.snap, "
            "snapshot_sha256 = encode(sha256(convert_to(s.snap::text, 'UTF8')), 'hex'), verification = %(v)s::jsonb, "
            "verification_sha256 = encode(sha256(convert_to(%(v)s::jsonb::text, 'UTF8')), 'hex'), "
            "verified_at = now() FROM s WHERE q.request_id = %(r)s", {"r": rid, "v": rec})
    snap = row(rx, rid)["snapshot"]
    assert all(snap["tables"][t]["rows"] for t in tables(rx) if t != "tfai_audit_event")
    p = preview(rx, "RXD", rid)
    held = counts(rx, d.cid)  # the preview added its audit event
    # E-RESET-RESIDUE: a cleared count that differs from the snapshot undoes everything (the snapshot is altered for
    # this check, inside a transaction that is rolled back)
    with psycopg.connect(src.super_url()) as conn:
        conn.execute("UPDATE tfai_reset_request SET snapshot = jsonb_set(snapshot, '{tables,tfai_account,rows}', "
                     "'99'), snapshot_sha256 = encode(sha256(convert_to(jsonb_set(snapshot, "
                     "'{tables,tfai_account,rows}', '99')::text, 'UTF8')), 'hex') WHERE request_id = %s", [rid])
        with pytest.raises(psycopg.Error, match="E-RESET-RESIDUE") as exc:
            conn.execute("SELECT tfai_bk.reset_execute(%s)", [rid])
        assert json.loads(exc.value.diag.message_detail) == {"fields": ["tfai_account"]}
        conn.rollback()
    assert counts(rx, d.cid) == held and row(rx, rid)["state"] == "VERIFIED"
    assert row(rx, rid)["executed_xid"] is None
    assert confirm(rx, "RXD", rid, p, typed="SYN1")["code"] == "E-RESET-NAME-MISMATCH"  # every deletion is confirmed with the full name of the company (R-017), never with its code
    r = confirm(rx, "RXD", rid, p)
    assert r["ok"] is True and r["company_state"] == "DELETED", r
    want = {t: before[t] if t != "tfai_audit_event" else snap["tables"][t]["rows"] for t in tables(rx)}
    assert r["cleared_rows"] == want
    left = {k: n for k, n in counts(rx, d.cid).items() if n}
    assert set(left) <= {"tfai_audit_event"}, left
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND id <= %s",
                   [d.cid, row(rx, rid)["audit_max_id"]]) == [(0,)]
    assert company(rx, "RXD")[0] == "DELETED"
    assert counts(rx, rx["books"]["RXC"].cid)["tfai_source_record"] > 0
