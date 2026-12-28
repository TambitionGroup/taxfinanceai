"""WP-03 increment C, K3: dependency invalidation (FSD 1.0 Part B FU-15; Annex B §18; CORE-006, CORE-007, CORE-009,
SKL-009, NFR-007; AT-056 in builder form; TFAI-DEC-R1A-002).

One isolated synthetic instance with two synthetic companies (tests/b19_world.Books: designated ledger, bank account,
statement mapping). Extracted values are read by a synthetic AI host from verified synthetic PDF sources and confirmed
by the user; proposals and workpaper lines rest on them. The tools are called as the runtime calls them
(tfai_api_call). Synthetic data only."""
import hashlib
import json
import time
import uuid

import psycopg
import pytest

from .b19_world import LINES, ROOT, Books, Inst
from .conftest import synth_email

RESULTS = {}


def activate_template(bk):
    gen = [t for t in bk.i.ok(bk.owner, "workpaper_template_list", company_id=bk.cid)["templates"]
           if t["template_id"] == "GENERIC_DRAFT_V1"][0]
    bk.i.ok(bk.owner, "workpaper_template_activate", company_id=bk.cid, template_id="GENERIC_DRAFT_V1",
            template_sha256=gen["sha256"])


@pytest.fixture(scope="module")
def dw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp03-dependency")
    inst = Inst("wp03d", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-wp03d"), "--password-file", str(pw))
    cos = {n: Books(inst, n) for n in ("DA", "DB")}
    for bk in cos.values():
        activate_template(bk)
    yield {"inst": inst, "A": cos["DA"], "B": cos["DB"]}


# ---------------------------------------------------------------- helpers
def ok(res):
    assert res.get("ok") is True, res
    return res


def refused(res):
    assert res.get("ok") is False, res
    return res


def val(key, value, line=1):
    return {"key": key, "value": value, "locator": {"page": 1, "line": line}, "confidence": 0.97}


VALUES = [val("period_start", "2026-03-01"), val("period_end", "2026-03-31"), val("opening_balance", "1000.00"),
          val("closing_balance", "1150.00"), val("line.1.date", "2026-03-05", 10), val("line.1.amount", "200.00", 10),
          val("line.1.description", "Synthetic deposit", 10), val("line.2.date", "2026-03-20", 11),
          val("line.2.amount", "-50.00", 11), val("line.2.description", "Synthetic fee", 11)]


def reading(bk, src=None, supersedes=None):
    """A host reading of a verified synthetic PDF, every value confirmed by the user: {key: value}, record, source."""
    i = bk.i
    if src is None:
        data = f"%PDF-1.4 synthetic statement {uuid.uuid4().hex}".encode()
        sid = i.register(bk.usr, bk.cid, data, f"stmt-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
        cp = i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
                   [sid])[0][0]
        src = {"source_id": sid, "copy_file_id": cp, "sha256": hashlib.sha256(data).hexdigest()}
    body = {"company_id": bk.cid, "source_id": src["source_id"], "copy_file_id": src["copy_file_id"], "host": "claude",
            "model": "synthetic-model-1", "observed_sha256": src["sha256"], "account_last4": "4321",
            "classification": {"kind": "BANK_STATEMENT", "evidence": ["institution header", "statement period"]},
            "values": VALUES}
    if supersedes:
        body["supersedes_record_id"] = supersedes
    rec = ok(i.call(bk.owner, "extraction_submit", **body))
    rec = ok(i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                    decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                               for v in rec["values"] if v["present"]]))
    return {v["key"]: v["value_id"] for v in rec["values"]}, rec["record_id"], src


def draft(bk, value_id=None, day=None):
    """An EXPENSE proposal on a statement line and its event (tests/b19_world.Books.approved), its debit line resting
    on ``value_id``; submitted for approval (PENDING_APPROVAL)."""
    i, cid = bk.i, bk.cid
    bk.n += 1
    day = day or f"2026-04-{bk.n:02d}"
    csv = f"date,description,amount,ref\n{day},Synthetic {bk.name} {bk.n},-120.00,\n".encode()
    src = i.register(bk.usr, cid, csv, f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    opening = bk.opening(day)
    st = i.ok(bk.usr, "statement_import", company_id=cid, source_id=src, account_id=bk.acct, mapping_id=bk.smap,
              period_start=day, period_end=day, opening=f"{opening / 100:.2f}",
              closing=f"{(opening - 12000) / 100:.2f}")["statement_id"]
    line = str(i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    ev = i.ok(bk.usr, "event_confirm", company_id=cid, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    lines = [dict(LINES[0], value_id=value_id) if value_id else LINES[0], LINES[1]]
    p = i.ok(bk.usr, "proposal_create", company_id=cid, kind="EXPENSE", economic_event_id=ev,
             content={"entry_date": day, "memo": "Synthetic chair", "lines": lines})
    p = i.ok(bk.usr, "proposal_validate", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p = i.ok(bk.usr, "proposal_submit", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    return dict(p, statement_source=src, line_id=line, event_id=ev, day=day)


def decide(bk, p):
    return bk.i.call(bk.owner, "proposal_decide", company_id=bk.cid, proposal_id=p["proposal_id"],
                     lock_version=p["lock_version"], version_no=p["version_no"], content_sha256=p["content_sha256"],
                     decision="APPROVE")


def status(bk, **inp):
    return bk.i.call(bk.owner, "dependency_status", company_id=bk.cid, **inp)


def state(bk, kind, cid, version=1):
    return bk.i.sql("SELECT dep_state FROM tfai_dep_consumer WHERE consumer_kind = %s AND consumer_id = %s "
                    "AND consumer_version = %s", [kind, cid, version])[0][0]


def workpaper(bk, title="Synthetic 2026 bank"):
    return bk.i.ok(bk.owner, "workpaper_create", company_id=bk.cid, template_id="GENERIC_DRAFT_V1", title=title,
                   period_start="2026-01-01", period_end="2026-12-31")["workpaper_id"]


def wp_line(bk, wp, value_id, supersedes=None):
    inp = {"company_id": bk.cid, "workpaper_id": wp, "category": "Bank", "description": "Closing balance",
           "amount": "1150.00", "currency": "CAD", "source_type": "EXTRACTED_VALUE", "source_id": value_id}
    if supersedes:
        inp["supersedes_line_id"] = supersedes
    return bk.i.ok(bk.owner, "workpaper_line_add", **inp)["line_id"]


# ---------------------------------------------------------------- edges
@pytest.mark.req("SKL-009")
@pytest.mark.req("CORE-007")
def test_every_consumer_gets_its_edges_in_the_transaction_that_writes_it(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    p = draft(bk, vals["line.1.amount"])
    s = ok(status(bk, consumer_kind="PROPOSAL", consumer_id=p["proposal_id"]))
    assert s["consumer"]["dep_state"] == "CURRENT" and s["consumer"]["version_no"] == 1 and s["check"]["ok"] is True
    kinds = {(x["producer_kind"], x["producer_id"]) for x in s["producers"]}
    cid = bk.cid
    assert {("EVENT", p["event_id"]), ("TXN_LINE", p["line_id"]), ("SOURCE", p["statement_source"]),
            ("EXTRACTED_VALUE", vals["line.1.amount"]), ("SETTINGS", cid)} == kinds
    # one query walks from the proposal to the extraction record and the original source (CORE-007)
    v = [x for x in s["producers"] if x["producer_kind"] == "EXTRACTED_VALUE"][0]
    assert (v["record_id"], v["source_id"], v["method"]) == (rec, src["source_id"], "AI:claude")
    assert all(x["live"] == {"state": "CURRENT"} for x in s["producers"])
    settings = [x for x in s["producers"] if x["producer_kind"] == "SETTINGS"][0]
    assert (settings["producer_version"], settings["producer_hash"]) == tuple(i.sql(
        "SELECT profile_version_no, profile_material_hash FROM tfai_proposal_version WHERE proposal_id = %s",
        [p["proposal_id"]])[0])
    # a workpaper consumes its settings and its lines; a line consumes its value
    wp = workpaper(bk)
    ln = wp_line(bk, wp, vals["closing_balance"])
    w = ok(status(bk, consumer_kind="WORKPAPER", consumer_id=wp))
    assert {(x["producer_kind"], x["producer_id"]) for x in w["producers"]} == {("SETTINGS", cid), ("WORKPAPER_LINE", ln)}
    lw = ok(status(bk, consumer_kind="WORKPAPER_LINE", consumer_id=ln))
    assert [(x["producer_kind"], x["producer_id"]) for x in lw["producers"]] == [("EXTRACTED_VALUE", vals["closing_balance"])]
    # the impact list of the value names both consumers and the workpaper behind the line
    imp = ok(status(bk, producer_kind="EXTRACTED_VALUE", producer_id=vals["closing_balance"]))
    assert {(x["kind"], x["id"], x["depth"]) for x in imp["impact"]} == {("WORKPAPER_LINE", ln, 1), ("WORKPAPER", wp, 2)}
    # SKL-009 negative: a consumer row whatever its path gets its edges or is refused; a direct insert of a proposal
    # version that names a source which does not exist is refused, nothing is written
    with psycopg.connect(i.super_url()) as conn:
        n = conn.execute("SELECT count(*) FROM tfai_proposal_version").fetchone()[0]
        with pytest.raises(psycopg.Error, match="E-DEP-EDGE-MISSING"):
            conn.execute("INSERT INTO tfai_proposal_version (company_id, proposal_id, version_no, content, content_sha256, "
                         "profile_version_no, profile_material_hash, created_by) SELECT company_id, proposal_id, 2, c, "
                         "encode(sha256(convert_to(c::text, 'UTF8')), 'hex'), profile_version_no, profile_material_hash, "
                         "created_by FROM tfai_proposal_version, jsonb_set(content, '{source_ids}', %s::jsonb) c "
                         "WHERE proposal_id = %s",
                         [json.dumps([str(uuid.uuid4())]), p["proposal_id"]])
        conn.rollback()
        # a direct insert that names real inputs is given its edges by the same trigger
        conn.execute("INSERT INTO tfai_proposal_version (company_id, proposal_id, version_no, content, content_sha256, "
                     "profile_version_no, profile_material_hash, created_by) SELECT company_id, proposal_id, 2, content, "
                     "content_sha256, profile_version_no, profile_material_hash, created_by FROM tfai_proposal_version "
                     "WHERE proposal_id = %s", [p["proposal_id"]])
        assert conn.execute("SELECT count(*) FROM tfai_dependency WHERE consumer_id = %s AND consumer_version = 2",
                            [p["proposal_id"]]).fetchone()[0] == 5
        assert conn.execute("SELECT superseded_by FROM tfai_dep_consumer WHERE consumer_id = %s AND consumer_version = 1",
                            [p["proposal_id"]]).fetchone()[0] == "2"
        conn.rollback()
        assert conn.execute("SELECT count(*) FROM tfai_proposal_version").fetchone()[0] == n
    # the runtime has no grant on the graph; edges are never changed
    with psycopg.connect(i.app_dsn()) as conn:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("SELECT * FROM tfai_dependency")
    with psycopg.connect(i.super_url()) as conn:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            conn.execute("UPDATE tfai_dependency SET producer_hash = repeat('0', 64) WHERE consumer_id = %s",
                         [p["proposal_id"]])


# ---------------------------------------------------------------- AT-056 (builder form)
@pytest.mark.req("SKL-009")
@pytest.mark.req("CORE-009")
@pytest.mark.req("CORE-006")
@pytest.mark.req("EXC-008")
def test_a_corrected_value_makes_its_dependents_stale_and_unrelated_results_stay_current(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    other, _, _ = reading(bk)  # another document: its results are unrelated
    p1 = draft(bk, vals["line.1.amount"])
    p2 = draft(bk, other["line.1.amount"])
    wp = workpaper(bk, "Synthetic AT-056")
    ln = wp_line(bk, wp, vals["closing_balance"])
    ln_other = wp_line(bk, wp, other["closing_balance"])
    # the reading is corrected: a new record supersedes it, its values are SUPERSEDED
    new, new_rec, _ = reading(bk, src=src, supersedes=rec)
    assert state(bk, "PROPOSAL", p1["proposal_id"]) == "STALE"
    assert state(bk, "WORKPAPER_LINE", ln) == "STALE" and state(bk, "WORKPAPER", wp) == "STALE"
    assert state(bk, "PROPOSAL", p2["proposal_id"]) == "CURRENT" and state(bk, "WORKPAPER_LINE", ln_other) == "CURRENT"
    reason = i.sql("SELECT dep_reason FROM tfai_dep_consumer WHERE consumer_id = %s", [p1["proposal_id"]])[0][0]
    assert reason["cause"] == {"producer_kind": "EXTRACTED_VALUE", "producer_id": vals["line.1.amount"]}
    assert reason["producers"] == [{"producer_kind": "EXTRACTED_VALUE", "producer_id": vals["line.1.amount"],
                                    "producer_version": 1, "state": "STALE", "reason": "SUPERSEDED"}]
    # the open proposal is refused at approval, naming the producer; the unrelated one is approved
    r = refused(decide(bk, p1))
    assert (r["code"], r["producer_kind"], r["producer_id"], r["reason"]) == (
        "E-DEP-STALE", "EXTRACTED_VALUE", vals["line.1.amount"], "SUPERSEDED")
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [p1["proposal_id"]]) == [("PENDING_APPROVAL",)]
    assert ok(decide(bk, p2))["status"] == "APPROVED_PENDING_POSTING"
    # the DRAFT export shows the state; it is not refused (it is never a final export)
    ex = ok(i.call(bk.owner, "workpaper_export", company_id=bk.cid, workpaper_id=wp))
    assert ex["dependency"]["state"] == "STALE" and [x["line_id"] for x in ex["dependency"]["lines"]] == [ln]
    assert "Dependencies: STALE — recompute lines 1" in ex["markdown"]
    # recompute: a new proposal version on the corrected value is CURRENT and approved; the old version keeps its
    # edges, is superseded and stays readable
    rv = ok(i.call(bk.usr, "proposal_revise", company_id=bk.cid, proposal_id=p1["proposal_id"],
                   lock_version=r.get("lock_version", p1["lock_version"]),
                   content={"entry_date": p1["day"], "memo": "Synthetic chair corrected",
                            "lines": [dict(LINES[0], value_id=new["line.1.amount"]), LINES[1]]}))
    assert state(bk, "PROPOSAL", p1["proposal_id"], 2) == "CURRENT"
    old = ok(status(bk, consumer_kind="PROPOSAL", consumer_id=p1["proposal_id"], version_no="1"))
    assert old["consumer"]["superseded_by"] == "2" and old["consumer"]["dep_state"] == "STALE"
    assert {x["producer_id"] for x in old["producers"] if x["producer_kind"] == "EXTRACTED_VALUE"} == {vals["line.1.amount"]}
    rv = ok(i.call(bk.usr, "proposal_validate", company_id=bk.cid, proposal_id=rv["proposal_id"],
                   lock_version=rv["lock_version"]))
    rv = ok(i.call(bk.usr, "proposal_submit", company_id=bk.cid, proposal_id=rv["proposal_id"],
                   lock_version=rv["lock_version"]))
    assert ok(decide(bk, rv))["status"] == "APPROVED_PENDING_POSTING"
    # the workpaper: a line replaced on the corrected value makes it CURRENT again (its state is that of its lines)
    wp_line(bk, wp, new["closing_balance"], supersedes=ln)
    assert state(bk, "WORKPAPER", wp) == "CURRENT" and state(bk, "WORKPAPER_LINE", ln) == "STALE"
    assert ok(i.call(bk.owner, "workpaper_export", company_id=bk.cid, workpaper_id=wp))["dependency"] == {
        "state": "CURRENT", "lines": []}
    # history: the original decision and evidence are kept beside the correction
    assert i.sql("SELECT count(*) FROM tfai_extracted_value WHERE record_id = %s AND state = 'SUPERSEDED'", [rec])[0][0] > 0
    assert i.sql("SELECT version_no FROM tfai_confirmation WHERE proposal_id = %s AND decision = 'APPROVE' "
                 "ORDER BY version_no", [p1["proposal_id"]]) == [(2,)]


@pytest.mark.req("SKL-009")
def test_a_source_that_can_no_longer_be_used_blocks_its_dependents_until_recompute(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    p = draft(bk, vals["line.1.amount"])
    ver = i.sql("SELECT state_version FROM tfai_source_record WHERE id = %s", [src["source_id"]])[0][0]
    ok(i.call(bk.owner, "source_transition", company_id=bk.cid, source_id=src["source_id"], dimension="evidence",
              to="CONFLICTING", version=str(ver), reason="Synthetic conflicting copy"))
    assert state(bk, "PROPOSAL", p["proposal_id"]) == "BLOCKED"
    r = refused(decide(bk, p))
    assert (r["code"], r["producer_kind"], r["producer_id"]) == ("E-DEP-BLOCKED", "EXTRACTED_VALUE", vals["line.1.amount"])
    # the value itself stays CONFIRMED; the results resting on it are blocked while its source conflicts
    assert i.sql("SELECT state FROM tfai_extracted_value WHERE id = %s", [vals["line.1.amount"]]) == [("CONFIRMED",)]
    assert r["reason"] == "SOURCE_EVIDENCE_CONFLICTING"
    # the source is restored: the proposal is STALE (it still needs its recompute), never CURRENT again by itself
    ok(i.call(bk.owner, "source_transition", company_id=bk.cid, source_id=src["source_id"], dimension="evidence",
              to="VERIFIED", version=str(ver + 1), reason="Synthetic conflict resolved"))
    assert state(bk, "PROPOSAL", p["proposal_id"]) == "STALE"
    assert refused(decide(bk, p))["code"] == "E-DEP-STALE"


@pytest.mark.req("CORE-009")
def test_an_open_high_exception_on_a_producer_blocks_approval_and_posting_instructions(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    approved = draft(bk, vals["line.1.amount"])
    a = ok(decide(bk, approved))
    pending = draft(bk, vals["line.2.amount"])
    unrelated = draft(bk)
    exc = ok(i.call(bk.owner, "exception_raise", company_id=bk.cid, subject_type="SOURCE", subject_id=src["source_id"],
                    code="BANK_DETAIL_CHANGE", note="Synthetic changed bank details"))
    assert exc["risk"] in ("HIGH", "CRITICAL")
    r = refused(decide(bk, pending))
    assert (r["code"], r["reason"], r["exception_id"], r["producer_id"]) == (
        "E-DEP-BLOCKED", "EXCEPTION", exc["exception_id"], vals["line.2.amount"])
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [a["proposal_id"]]) == [("APPROVED_PENDING_POSTING",)]
    r = refused(i.call(bk.usr, "posting_instructions", company_id=bk.cid, proposal_id=a["proposal_id"]))
    assert (r["code"], r["exception_id"]) == ("E-DEP-BLOCKED", exc["exception_id"])
    # the proposal that does not rest on that source is approved
    assert ok(decide(bk, unrelated))["status"] == "APPROVED_PENDING_POSTING"
    assert ok(i.call(bk.usr, "posting_instructions", company_id=bk.cid, proposal_id=unrelated["proposal_id"]))


# ---------------------------------------------------------------- approved and posted history
@pytest.mark.req("SKL-009")
def test_an_approved_proposal_needs_reconfirmation_and_a_posted_one_is_flagged_approved_stale(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    approved = draft(bk, vals["line.1.amount"])
    a = ok(decide(bk, approved))
    posted = draft(bk, vals["line.2.amount"])
    b = ok(decide(bk, posted))
    ok(i.call(bk.usr, "posting_attest", company_id=bk.cid, proposal_id=b["proposal_id"], lock_version=b["lock_version"],
              external_key=f"JE-{uuid.uuid4().hex[:6]}"))
    _, rec2, _ = reading(bk, src=src, supersedes=rec)
    # APPROVED_PENDING_POSTING: the approval is withdrawn, the decision kept, the user confirms again
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [a["proposal_id"]]) == [("PENDING_APPROVAL",)]
    ev = i.sql("SELECT reason, trigger_ref, actor_kind FROM tfai_validity_event WHERE proposal_id = %s", [a["proposal_id"]])
    assert ev == [("DEPENDENCY_CHANGED", "extracted_value:" + vals["line.1.amount"], "SYSTEM")]
    assert i.sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s AND decision = 'APPROVE'",
                 [a["proposal_id"]]) == [("DEPENDENCY_CHANGED",)]
    # posted: never reverted; APPROVED_STALE, an audit event, and the impact list names it for a correction
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [b["proposal_id"]]) == [("POSTED_PENDING_VERIFICATION",)]
    s = ok(status(bk, consumer_kind="PROPOSAL", consumer_id=b["proposal_id"]))
    assert s["consumer"]["approved_stale"] is True and s["consumer"]["dep_state"] == "STALE"
    assert i.sql("SELECT detail->>'status' FROM tfai_audit_event WHERE action = 'APPROVED_STALE' AND subject_ref = %s",
                 ["proposal:" + b["proposal_id"]]) == [("POSTED_PENDING_VERIFICATION",)]
    imp = ok(status(bk, producer_kind="EXTRACTED_VALUE", producer_id=vals["line.2.amount"]))["impact"]
    assert [(x["id"], x["approved_stale"]) for x in imp][0] == (b["proposal_id"], True)
    # R1B-REV-013: the correction draft linked to the original rests on it, so it is in the impact list too
    adj = i.sql("SELECT id::text FROM tfai_proposal WHERE adjusts_proposal_id = %s", [b["proposal_id"]])
    assert [(x["id"], x["approved_stale"]) for x in imp][1:] == [(adj[0][0], False)], imp
    # R1b (FU-15 with FU-18, TFAI-DEC-R1A-003, R1B-REV-013): one inert ADJUSTMENT draft linked to the posted original,
    # origin DEPENDENCY, no lines, never approved or posted on its own; the original keeps its status and history
    drafts = i.sql("SELECT id::text, kind, status, origin, current_version_no FROM tfai_proposal "
                   "WHERE company_id = %s AND adjusts_proposal_id = %s", [bk.cid, b["proposal_id"]])
    assert [d[1:] for d in drafts] == [("ADJUSTMENT", "PROPOSED", "DEPENDENCY", 1)]
    (content,) = i.sql("SELECT content FROM tfai_proposal_version WHERE proposal_id = %s", [drafts[0][0]])[0]
    assert content["lines"] == [] and "EXTRACTED_VALUE" in content["memo"]
    (det,) = i.sql("SELECT detail FROM tfai_audit_event WHERE action = 'PROPOSAL_CREATED' AND subject_ref = %s",
                   ["proposal:" + drafts[0][0]])[0]
    assert det["origin"] == "DEPENDENCY" and det["adjusts_proposal_id"] == b["proposal_id"]
    assert det["cause"]["producer_kind"] == "EXTRACTED_VALUE"
    assert i.sql("SELECT count(*) FROM tfai_confirmation WHERE proposal_id = %s", [drafts[0][0]]) == [(0,)]
    # a further change of the same input: APPROVED_STALE is already set, no second draft (idempotent)
    reading(bk, src=src, supersedes=rec2)
    assert i.sql("SELECT count(*) FROM tfai_proposal WHERE company_id = %s AND adjusts_proposal_id = %s",
                 [bk.cid, b["proposal_id"]]) == [(1,)]
    assert i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [b["proposal_id"]]) == [("POSTED_PENDING_VERIFICATION",)]
    # APPROVED_STALE is never cleared
    with psycopg.connect(i.super_url()) as conn:
        with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
            conn.execute("UPDATE tfai_dep_consumer SET approved_stale = false WHERE consumer_id = %s", [b["proposal_id"]])


@pytest.mark.req("SKL-009")
@pytest.mark.req("EXC-008")
def test_a_settings_change_makes_dependents_stale_and_r0_keeps_its_reconfirmation_reason(dw):
    bk, i = dw["B"], dw["inst"]
    p = draft(bk)
    a = ok(decide(bk, draft(bk)))
    wp = workpaper(bk, "Synthetic B settings")
    assert state(bk, "PROPOSAL", p["proposal_id"]) == "CURRENT" and state(bk, "WORKPAPER", wp) == "CURRENT"
    i.settle(bk.owner, "profile_set", company_id=bk.cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
             functional_currency="USD")
    latest = i.sql("SELECT material_hash FROM tfai_profile_version WHERE company_id = %s ORDER BY version_no DESC "
                   "LIMIT 1", [bk.cid])[0][0]
    assert latest != i.sql("SELECT profile_material_hash FROM tfai_proposal_version WHERE proposal_id = %s",
                           [p["proposal_id"]])[0][0]  # a material change
    assert state(bk, "PROPOSAL", p["proposal_id"]) == "STALE" and state(bk, "WORKPAPER", wp) == "STALE"
    assert i.sql("SELECT reason FROM tfai_validity_event WHERE proposal_id = %s", [a["proposal_id"]]) == [("PROFILE_CHANGED",)]
    r = refused(decide(bk, p))
    assert r["code"] in ("E-VALIDATION", "E-DEP-STALE")  # R0 PROFILE_CHANGED answers first
    # company A is not touched
    assert i.sql("SELECT count(*) FROM tfai_dep_consumer WHERE company_id = %s AND dep_reason->'cause'->>'producer_kind' "
                 "= 'SETTINGS'", [dw["A"].cid]) == [(0,)]


@pytest.mark.req("SKL-009")
@pytest.mark.req("EXC-008")
def test_skill_versions_and_manual_records_as_producers(dw):
    bk, i = dw["B"], dw["inst"]
    uid = i.sql("SELECT created_by FROM tfai_proposal WHERE company_id = %s LIMIT 1", [bk.cid])[0][0]
    ids = {}
    with psycopg.connect(i.super_url()) as conn:  # synthetic rows of the states a Skill version can reach
        conn.execute("SET session_replication_role = replica")
        for st in ("ACTIVE", "SUPERSEDED", "WITHDRAWN"):
            ids[st] = conn.execute(
                "INSERT INTO tfai_skill_version (company_id, id, template_key, skill_key, version_no, spec, spec_sha256, "
                "status, created_by) VALUES (%s, gen_random_uuid(), 'SYNTH', %s, 1, '{}', %s, %s, %s) "
                "RETURNING id", [bk.cid, "synthetic-" + st.lower(), hashlib.sha256(b"{}").hexdigest(), st,
                                 uid]).fetchone()[0]
        conn.commit()

    def live(kind, pid, ver=1, h=None):
        h = h or i.sql("SELECT (tfai_dep_now(%s, %s, %s)).hash", [bk.cid, kind, pid])[0][0]
        return i.sql("SELECT tfai_dep_producer_state(%s, %s, %s, %s, %s)", [bk.cid, kind, pid, ver, h])[0][0]

    assert live("SKILL_VERSION", ids["ACTIVE"]) == {"state": "CURRENT"}
    assert live("SKILL_VERSION", ids["SUPERSEDED"]) == {"state": "STALE", "reason": "SKILL_SUPERSEDED"}
    assert live("SKILL_VERSION", ids["WITHDRAWN"]) == {"state": "BLOCKED", "reason": "SKILL_WITHDRAWN"}
    assert live("SKILL_VERSION", uuid.uuid4(), h="0" * 64) == {"state": "BLOCKED", "reason": "MISSING"}
    # a changed hash is STALE even at the same version
    assert live("SKILL_VERSION", ids["ACTIVE"], h="1" * 64) == {"state": "STALE", "reason": "CHANGED"}
    # a manual record replaced by a successor is STALE for the results that used it
    src = i.register(bk.usr, bk.cid, f"%PDF-1.4 synthetic receipt {uuid.uuid4().hex}".encode(), "receipt.pdf",
                     media="application/pdf")
    m1 = ok(i.call(bk.usr, "manual_record_create", company_id=bk.cid, source_id=src, date="2026-04-02",
                   amount="120.00", currency="CAD", description="Synthetic taxi"))
    mid = m1["manual_record_id"]
    ev = i.ok(bk.usr, "event_confirm", company_id=bk.cid, kind="EXPENSE", members=[["MANUAL_RECORD", mid]])["event_id"]
    p = i.ok(bk.usr, "proposal_create", company_id=bk.cid, kind="EXPENSE", economic_event_id=ev,
             content={"entry_date": "2026-04-02", "memo": "Synthetic taxi", "lines": LINES})["proposal_id"]
    assert {(r[0], r[1]) for r in i.sql("SELECT producer_kind, producer_id::text FROM tfai_dependency "
                                        "WHERE consumer_id = %s", [p])} >= {("MANUAL_RECORD", mid), ("SOURCE", src)}
    assert live("MANUAL_RECORD", mid) == {"state": "CURRENT"} and state(bk, "PROPOSAL", p) == "CURRENT"
    ok(i.call(bk.usr, "manual_record_create", company_id=bk.cid, source_id=src, date="2026-04-02", amount="36.00",
              currency="CAD", description="Synthetic taxi corrected", supersedes_id=mid))
    assert live("MANUAL_RECORD", mid) == {"state": "STALE", "reason": "SUPERSEDED"}
    assert state(bk, "PROPOSAL", p) == "STALE"


# ---------------------------------------------------------------- NFR-007: same inputs, same output; no in-place change
@pytest.mark.req("NFR-007")
def test_the_same_inputs_give_the_same_export_and_a_recompute_is_a_new_version(dw):
    bk, i = dw["A"], dw["inst"]
    vals, rec, src = reading(bk)
    wp = workpaper(bk, "Synthetic NFR-007")
    wp_line(bk, wp, vals["closing_balance"])
    one = ok(i.call(bk.owner, "workpaper_export", company_id=bk.cid, workpaper_id=wp))
    two = ok(i.call(bk.owner, "workpaper_export", company_id=bk.cid, workpaper_id=wp))
    assert one["markdown"] == two["markdown"] and one["csv"] == two["csv"] and one["dependency"] == two["dependency"]
    p = draft(bk, vals["line.1.amount"])
    edges = i.sql("SELECT producer_kind, producer_id, producer_version, producer_hash, created_at FROM tfai_dependency "
                  "WHERE consumer_id = %s ORDER BY 1, 2", [p["proposal_id"]])
    assert {e[0] for e in edges} >= {"EXTRACTED_VALUE", "SETTINGS"}  # the versions of the inputs are recorded
    reading(bk, src=src, supersedes=rec)
    # the producer change marks the consumer; it never rewrites the consumer or its edges
    assert i.sql("SELECT producer_kind, producer_id, producer_version, producer_hash, created_at FROM tfai_dependency "
                 "WHERE consumer_id = %s ORDER BY 1, 2", [p["proposal_id"]]) == edges
    assert i.sql("SELECT count(*) FROM tfai_proposal_version WHERE proposal_id = %s", [p["proposal_id"]]) == [(1,)]


# ---------------------------------------------------------------- isolation
@pytest.mark.req("CORE-007")
def test_the_graph_is_per_company(dw):
    a, b, i = dw["A"], dw["B"], dw["inst"]
    p = draft(a)
    assert refused(i.call(b.owner, "dependency_status", company_id=b.cid, consumer_kind="PROPOSAL",
                          consumer_id=p["proposal_id"]))["code"] == "E-NOT-FOUND"
    assert refused(i.call(b.owner, "dependency_status", company_id=b.cid, producer_kind="SOURCE",
                          producer_id=p["statement_source"]))["code"] == "E-NOT-FOUND"
    assert refused(status(a, consumer_kind="PROPOSAL"))["code"] == "E-INPUT-SUBJECT"
    assert refused(status(a, consumer_kind="PROPOSAL", consumer_id=p["proposal_id"], producer_kind="SOURCE",
                          producer_id=p["statement_source"]))["code"] == "E-INPUT-SUBJECT"
    assert i.sql("SELECT count(*) FROM tfai_dependency d JOIN tfai_proposal p ON p.id = d.consumer_id "
                 "WHERE d.consumer_kind = 'PROPOSAL' AND p.company_id <> d.company_id") == [(0,)]


# ---------------------------------------------------------------- the walk: fan-out, deep chains, cycles, cost
@pytest.mark.req("SKL-009")
def test_the_walk_ends_on_cycles_and_deep_chains_and_its_cost_is_measured(dw):
    """A synthetic graph in company B (NFR-007 walk cost, FU-15 "Failure handling and limits"): one confirmed value
    feeding 5000 proposal-kind consumers directly (fan-out) and a chain of 300 consumers, the last feeding the first
    (cycle). The consumers are synthetic rows of the graph only (no proposal behind them), so the chain's inner
    producers read as BLOCKED (MISSING) once the walk reaches them; what is measured is the walk."""
    bk, i = dw["B"], dw["inst"]
    vals, rec, src = reading(bk)
    v = vals["closing_balance"]
    h = i.sql("SELECT value_sha256 FROM tfai_extracted_value WHERE id = %s", [v])[0][0]
    fan = [str(uuid.uuid4()) for _ in range(5000)]
    chain = [str(uuid.uuid4()) for _ in range(300)]
    with psycopg.connect(i.super_url()) as conn:
        rows = [(bk.cid, c) for c in fan + chain]
        with conn.cursor() as cur:
            cur.executemany("INSERT INTO tfai_dep_consumer (company_id, consumer_kind, consumer_id, consumer_version, "
                            "dep_state) VALUES (%s, 'PROPOSAL', %s, 1, 'CURRENT')", rows)
            cur.executemany("INSERT INTO tfai_dependency (company_id, consumer_kind, consumer_id, consumer_version, "
                            "producer_kind, producer_id, producer_version, producer_hash) VALUES "
                            "(%s, 'PROPOSAL', %s, 1, 'EXTRACTED_VALUE', %s, 1, %s)",
                            [(bk.cid, c, v, h) for c in fan + chain[:1]])
            cur.executemany("INSERT INTO tfai_dependency (company_id, consumer_kind, consumer_id, consumer_version, "
                            "producer_kind, producer_id, producer_version, producer_hash) VALUES "
                            "(%s, 'PROPOSAL', %s, 1, 'PROPOSAL', %s, 1, %s)",
                            [(bk.cid, chain[n], chain[n - 1], "0" * 64) for n in range(1, len(chain))]
                            + [(bk.cid, chain[0], chain[-1], "0" * 64)])  # the cycle
        conn.commit()
    t0 = time.monotonic()
    reading(bk, src=src, supersedes=rec)  # the producer change: one transaction, the walk inside it
    elapsed = time.monotonic() - t0
    counts = dict(i.sql("SELECT dep_state, count(*) FROM tfai_dep_consumer WHERE consumer_id = ANY (%s::uuid[]) "
                        "GROUP BY 1", [fan + chain]))
    # the fan-out is STALE; the chain is BLOCKED (its inner producers have no proposal behind them, and its head also
    # rests on the last link through the cycle)
    assert counts == {"STALE": 5000, "BLOCKED": 300}
    RESULTS["walk"] = {"consumers": 5300, "edges": 5301, "depth": 300, "seconds": round(elapsed, 2)}
    print("WP-03 FU-15 walk cost:", json.dumps(RESULTS["walk"]))
    assert elapsed < 120
    imp = ok(status(bk, producer_kind="EXTRACTED_VALUE", producer_id=v))
    assert imp["truncated"] is True and len(imp["impact"]) == 500
    # the limit: a walk above 200000 refreshes fails and rolls the producer change back (checked on the function)
    assert "E-DEP-WALK-LIMIT" in i.sql("SELECT prosrc FROM pg_proc WHERE proname = 'tfai_dep_propagate'")[0][0]


# ---------------------------------------------------------------- the migration itself (keep last: it uses the module)
@pytest.mark.req("OPS-015")
def test_the_migration_backfills_existing_consumers_and_is_reversible_only_without_dependency_history(dw, tmp_path_factory):
    inst = dw["inst"]
    # the companies of this world have the synthetic chart of accounts (tests.coa_seed, R1B-REV-005): the reverse
    # stops at the WP-06 report migration first, which keeps its history
    res = inst.manage("migrate", "--database", "operator", "sources", "0010_wp03_parser", check=False)
    assert res.returncode != 0 and "E-LEDGER-HISTORY" in res.stdout + res.stderr
    # the WP-03 increment C reverse itself refuses on the dependency history (its check, in a rolled-back transaction)
    with psycopg.connect(inst.migrator_dsn()) as c:
        with pytest.raises(psycopg.Error, match="E-DEPENDENCY-HISTORY"):
            c.execute((ROOT / "sources" / "sql" / "wp03_dependency_reverse.sql").read_text())
        c.rollback()
    tmp = tmp_path_factory.mktemp("wp03d-reverse")
    t = Inst("wp03dr", tmp).install()
    fns = ["public.tfai_tool_proposal_decide(jsonb)", "public.tfai_tool_posting_instructions(jsonb)",
           "public.tfai_tool_workpaper_export(jsonb)", "public.tfai_refusal_detail(text)"]

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), "
                     "(SELECT count(*) FROM pg_class WHERE relname IN ('tfai_dependency', 'tfai_dep_consumer')), "
                     "(SELECT count(*) FROM tfai_tool WHERE name = 'dependency_status'), "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname LIKE 'tfai\\_dep\\_%%' OR tgname LIKE 'tfai\\_dependency\\_%%'), "
                     "position('DEPENDENCY_CHANGED' IN (SELECT pg_get_constraintdef(oid) FROM pg_constraint "
                     "WHERE conname = 'tfai_validity_event_reason_check')) > 0, "
                     "has_table_privilege('tfai_svc', 'public.tfai_workpaper_line', 'SELECT'), "
                     "(SELECT count(*) FROM tfai_bk.table_class WHERE tbl::text IN ('tfai_dependency', 'tfai_dep_consumer'))"
                     )[0]

    def defs():
        return t.sql("SELECT md5(string_agg(pg_get_functiondef(f::regprocedure), '|' ORDER BY f)) FROM unnest(%s::text[]) f",
                     [fns])[0][0]

    assert state() == ("66", 2, 1, 14, True, True, 2)
    patched = defs()
    pw = tmp / "first.pw"  # the command writes the administrator too, whose table comes with head 66: it runs before the way back
    pw.write_text(uuid.uuid4().hex)
    t.manage("tfai_bootstrap", "--email", synth_email("first-wp03dr"), "--password-file", str(pw))
    res = t.manage("migrate", "--database", "operator", "sources", "0010_wp03_parser", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("12", 0, 0, 0, False, False, 0) and defs() != patched
    # a consumer written while the graph did not exist is given its edges by the forward migration (backfill)
    bk = Books(t, "RV")
    p = bk.approved()
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("66", 2, 1, 14, True, True, 2)
    assert defs() == patched  # the reverse patches are the exact inverse of the forward ones
    assert t.sql("SELECT dep_state FROM tfai_dep_consumer WHERE consumer_id = %s", [p["proposal_id"]]) == [("CURRENT",)]
    assert {r[0] for r in t.sql("SELECT producer_kind FROM tfai_dependency WHERE consumer_id = %s",
                                [p["proposal_id"]])} == {"EVENT", "TXN_LINE", "SOURCE", "SETTINGS"}
