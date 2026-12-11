"""B-19 restored-instance quarantine and Owner release (FSD 0.3 FC-10.05, §4.11, D1, D4-R; T05-28,
T11-04…T11-06, T11-09…T11-11, T11-14…T11-17). Runs on the restored synthetic target of tests/b19_world.py."""
import pytest

from .b19_world import LINES

pytestmark = pytest.mark.usefixtures("b19")


def release(b, who=None, snapshot_id=None):
    return b.i.call(who or b.owner, "company_release", company_id=b.cid,
                    **({"snapshot_id": snapshot_id} if snapshot_id else {}))


def quarantine(b):
    return b.i.sql("SELECT state FROM tfai_company_quarantine WHERE company_id = %s", [b.cid])[0][0]


def confirmations(b, pid):
    return b.i.sql("SELECT decision, superseded_reason, consumed_at IS NOT NULL FROM tfai_confirmation WHERE proposal_id = %s "
                   "ORDER BY created_at", [pid])


def exceptions(b, pid, code="POSSIBLE_UNRECORDED_POSTING"):
    return b.i.sql("SELECT risk, status FROM tfai_exception WHERE subject_type = 'PROPOSAL' AND subject_id = %s AND code = %s",
                   [pid, code])


def dispose(b, pid, disposition):
    ev = b.i.register(b.owner, b.cid, f"Synthetic disposition evidence for {pid}\n".encode(), f"ev-{pid[:6]}.txt")
    return b.i.ok(b.owner, "release_disposition_record", company_id=b.cid, proposal_id=pid, disposition=disposition,
                  evidence_source_id=ev)


# ---------------------------------------------------------------- frozen (T05-28, T11-04)
@pytest.mark.tid("T05-28", "T11-04")
def test_quarantined_company_refuses_every_nonterminal_transition_and_never_replays(b19):
    b = b19["frozen"]
    i, cid, p = b.i, b.cid, b.pending
    before = i.sql("SELECT status, lock_version, current_version_no FROM tfai_proposal WHERE company_id = %s ORDER BY id", [cid])
    line = str(i.sql("SELECT l.id FROM tfai_txn_line l JOIN tfai_statement s ON s.id = l.statement_id "
                     "WHERE s.company_id = %s LIMIT 1", [cid])[0][0])
    ev = i.sql("SELECT economic_event_id FROM tfai_proposal WHERE id = %s", [p["proposal_id"]])[0][0]
    calls = [
        ("proposal_create", dict(kind="EXPENSE", economic_event_id=str(ev),
                                 content={"entry_date": "2026-03-10", "memo": "x", "lines": LINES})),
        ("proposal_revise", dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                                 content={"entry_date": "2026-03-10", "memo": "y", "lines": LINES})),
        ("proposal_submit", dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"])),
        ("proposal_decide", dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"], version_no=1,
                                 content_sha256="0" * 64, decision="APPROVE")),
        ("posting_attest", dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"], external_key="JE-FRZ")),
        ("proposal_withdraw", dict(proposal_id=p["proposal_id"], lock_version=p["lock_version"])),
        ("event_confirm", dict(kind="EXPENSE", members=[["TXN_LINE", line]])),
        ("profile_set", dict(fiscal_year_end="12-31", fiscal_period_start="2026-01-01", functional_currency="CAD")),
        ("member_invite", dict(email="late@example.test", role="CPA")),
    ]
    for tool, kw in calls:
        assert i.code(b.owner, tool, company_id=cid, **kw) == "E-QUAR-FROZEN", tool
    assert i.code(b.owner, "posting_instructions", company_id=cid, proposal_id=p["proposal_id"]) == "E-NOT-ACTIONABLE"
    why = i.ok(b.owner, "proposal_not_actionable", company_id=cid, proposal_id=p["proposal_id"])
    assert "QUARANTINED" in why["reasons"]
    assert i.ok(b.usr, "draft_preview", company_id=cid, proposal_id=p["proposal_id"])  # drafts stay viewable
    assert i.ok(b.usr, "proposal_get", company_id=cid, proposal_id=p["proposal_id"])["status"] == "APPROVED_PENDING_POSTING"
    # allowed while quarantined: uploads, exceptions
    src = i.register(b.usr, cid, b"Synthetic quarantined upload\n", "q.txt")
    assert i.ok(b.usr, "exception_raise", company_id=cid, subject_type="SOURCE", subject_id=src, code="UNTRUSTED_REQUEST",
                note="synthetic")
    after = i.sql("SELECT status, lock_version, current_version_no FROM tfai_proposal WHERE company_id = %s ORDER BY id", [cid])
    assert after == before  # nothing replayed, nothing changed
    denied = i.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND detail->>'code' = 'E-QUAR-FROZEN'", [cid])
    assert denied[0][0] == len(calls)
    # the database refuses an approval even through direct runtime SQL
    with pytest.raises(Exception, match="E-QUAR-FROZEN"):
        i.sql("UPDATE tfai_proposal SET status = 'POSTED_PENDING_VERIFICATION', lock_version = lock_version + 1 "
              "WHERE id = %s", [p["proposal_id"]])
    with pytest.raises(Exception, match="E-QUAR-FROZEN"):
        i.sql("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, "
              "decision, actor_id) SELECT company_id, proposal_id, version_no, content_sha256, profile_material_hash, "
              "'APPROVE', actor_id FROM tfai_confirmation WHERE proposal_id = %s", [p["proposal_id"]])


# ---------------------------------------------------------------- release evidence (T11-05, T11-06)
@pytest.mark.tid("T11-05", "T11-06")
def test_release_needs_the_owner_and_a_fresh_snapshot_and_invalidates_approvals(b19):
    b = b19["basic"]
    assert release(b)["code"] == "E-RELEASE-EVIDENCE"                                   # no snapshot
    assert release(b, snapshot_id=b.pre_snap["snapshot_id"])["code"] == "E-RELEASE-EVIDENCE"  # pre-restore snapshot
    snap = b.snapshot(b.entry(b.p, memo="unrelated memo"))
    for who in (b.cpa, b.usr):
        assert release(b, who, snap["snapshot_id"])["code"] == "E-AUTH-ROLE"
    assert quarantine(b) == "QUARANTINED" and confirmations(b, b.p["proposal_id"]) == [("APPROVE", None, False)]
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["ok"] and r["state"] == "RELEASED" and quarantine(b) == "RELEASED"
    assert r["checks"] == [{"proposal_id": b.p["proposal_id"], "check": "POSTING_SEARCH", "result": "NOT_FOUND_IN_COVERAGE"}]
    # T11-06: the approval no longer authorizes posting; reconfirmation required
    assert b.status(b.p["proposal_id"]) == "PENDING_APPROVAL"
    assert confirmations(b, b.p["proposal_id"]) == [("APPROVE", "RESTORE_RELEASE", False)]
    assert release(b, snapshot_id=snap["snapshot_id"])["code"] == "E-STATE-TRANSITION"  # released once
    cur = b.i.ok(b.owner, "proposal_get", company_id=b.cid, proposal_id=b.p["proposal_id"])
    again = b.i.ok(b.owner, "proposal_decide", company_id=b.cid, proposal_id=b.p["proposal_id"],
                   lock_version=cur["lock_version"], version_no=cur["version_no"], content_sha256=cur["content_sha256"],
                   decision="APPROVE")
    assert again["status"] == "APPROVED_PENDING_POSTING"  # a released company works normally


@pytest.mark.tid("T11-09", "T11-15")
def test_non_fresh_or_unusable_release_evidence_is_refused_without_side_effects(b19):
    b, u = b19["fresh"], b19["unsup"]
    pid = b.p["proposal_id"]
    refused = []
    refused.append(b.d1_snap["snapshot_id"])  # T11-09 (c): a snapshot of the superseded designation (and pre-restore)
    restored_at = b.i.sql("SELECT restored_at FROM tfai_instance")[0][0]
    old_src = b.snapshot_source([], end=restored_at.date().isoformat())[0]
    old = b.snapshot(src=old_src, as_of=(restored_at - __import__("datetime").timedelta(seconds=1)).isoformat())  # (a)
    refused.append(old["snapshot_id"])
    reup = b.i.register(b.owner, b.cid, b.d1_data, "reupload.csv", "text/csv", kind="LEDGER_SNAPSHOT")  # (b) re-upload
    refused.append(b.snapshot(src=reup)["snapshot_id"])
    late_start = b.snapshot(src=b.snapshot_source([], start="2026-02-11")[0])  # T11-15 (b): after the pending entry
    refused.append(late_start["snapshot_id"])
    blank_group = b.snapshot(b.entry(b.p, group=""))  # T11-15 (c): the token's row has no group key
    refused.append(blank_group["snapshot_id"])
    declared = b.snapshot([], basis="DECLARED")  # T11-15 (d)
    refused.append(declared["snapshot_id"])
    for sid in refused:
        assert release(b, snapshot_id=sid)["code"] == "E-RELEASE-EVIDENCE", sid
    usnap = u.snapshot([])  # T11-15 (a): the designation's form is UNSUPPORTED
    assert u.i.sql("SELECT form FROM tfai_ledger_snapshot WHERE id = %s", [usnap["snapshot_id"]])[0][0] == "UNSUPPORTED"
    assert release(u, snapshot_id=usnap["snapshot_id"])["code"] == "E-RELEASE-EVIDENCE"
    for x, p in ((b, pid), (u, u.p["proposal_id"])):
        assert quarantine(x) == "QUARANTINED" and x.status(p) == "APPROVED_PENDING_POSTING"
        assert confirmations(x, p) == [("APPROVE", None, False)] and exceptions(x, p) == []


@pytest.mark.tid("T11-10")
def test_releasing_one_company_leaves_the_others_quarantined_and_frozen(b19):
    one, two = b19["one"], b19["two"]
    r = release(one, snapshot_id=one.snapshot([])["snapshot_id"])
    assert r["ok"] and quarantine(one) == "RELEASED" and quarantine(two) == "QUARANTINED"
    assert one.i.sql("SELECT mode FROM tfai_instance")[0][0] == "RESTORED_QUARANTINE"  # others still quarantined
    assert two.i.code(two.owner, "proposal_withdraw", company_id=two.cid, proposal_id=two.p["proposal_id"],
                      lock_version=two.p["lock_version"]) == "E-QUAR-FROZEN"
    cur = one.i.ok(one.owner, "proposal_get", company_id=one.cid, proposal_id=one.p["proposal_id"])
    assert one.i.ok(one.owner, "proposal_withdraw", company_id=one.cid, proposal_id=one.p["proposal_id"],
                    lock_version=cur["lock_version"])["status"] == "WITHDRAWN"


# ---------------------------------------------------------------- D4-R checks (T11-11, T11-14)
@pytest.mark.tid("T11-11", "T11-14")
def test_found_token_flags_before_invalidation_and_blocks_reapproval_until_resolved(b19):
    b = b19["flag"]
    i, cid, p1, p2 = b.i, b.cid, b.p1, b.p2
    att_before = i.sql("SELECT id, external_key FROM tfai_posting_attestation WHERE proposal_id = %s", [p2["proposal_id"]])
    conf2 = confirmations(b, p2["proposal_id"])
    snap = b.snapshot(b.entry(p1, key="JE-FLG-1") + b.entry(p2, group="J-P2"))
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED"
    assert {(c["proposal_id"], c["check"], c["result"]) for c in r["checks"]} == {
        (p1["proposal_id"], "POSTING_SEARCH", "FOUND"), (p2["proposal_id"], "READBACK", "MATCH")}
    assert exceptions(b, p1["proposal_id"]) == [("HIGH", "OPEN")]
    exc_id = str(i.sql("SELECT id FROM tfai_exception WHERE subject_id = %s AND code = 'POSSIBLE_UNRECORDED_POSTING'",
                       [p1["proposal_id"]])[0][0])
    flagged = i.sql("SELECT id FROM tfai_audit_event WHERE action = 'EXCEPTION_RAISED' AND subject_ref = %s",
                    [f"exception:{exc_id}"])[0][0]
    invalidated = i.sql("SELECT id FROM tfai_audit_event WHERE action = 'RECONFIRMATION_REQUIRED' AND subject_ref = %s "
                        "AND detail->>'reason' = 'RESTORE_RELEASE'", [f"proposal:{p1['proposal_id']}"])[0][0]
    assert flagged < invalidated  # the flag is raised before the invalidation, in the same release transaction
    assert confirmations(b, p1["proposal_id"]) == [("APPROVE", "RESTORE_RELEASE", False)]
    assert confirmations(b, p2["proposal_id"]) == conf2  # consumed confirmation unchanged
    assert i.sql("SELECT id, external_key FROM tfai_posting_attestation WHERE proposal_id = %s", [p2["proposal_id"]]) == att_before
    assert i.sql("SELECT count(*) FROM tfai_posting_attestation WHERE proposal_id = %s", [p1["proposal_id"]])[0][0] == 0
    # T11-14: re-approval refused while the flag is open; resolution restores nothing; then normal flow
    cur = i.ok(b.owner, "proposal_get", company_id=cid, proposal_id=p1["proposal_id"])
    decide = dict(proposal_id=p1["proposal_id"], lock_version=cur["lock_version"], version_no=cur["version_no"],
                  content_sha256=cur["content_sha256"], decision="APPROVE")
    assert i.code(b.owner, "proposal_decide", company_id=cid, **decide) == "E-EXC-OPEN"  # the open HIGH flag blocks it
    assert i.code(b.usr, "exception_resolve", company_id=cid, exception_id=exc_id, reason="POSTED_EXTERNALLY",
                  evidence=f"snapshot {snap['snapshot_id']}") == "E-AUTH-ROLE"
    i.ok(b.owner, "exception_resolve", company_id=cid, exception_id=exc_id, reason="POSTED_EXTERNALLY",
         evidence=f"snapshot {snap['snapshot_id']} entry JE-FLG-1")
    assert b.status(p1["proposal_id"]) == "PENDING_APPROVAL"  # resolution restores no approval
    assert i.sql("SELECT count(*) FROM tfai_posting_attestation WHERE proposal_id = %s", [p1["proposal_id"]])[0][0] == 0
    cur = i.ok(b.owner, "proposal_get", company_id=cid, proposal_id=p1["proposal_id"])
    ok = i.ok(b.owner, "proposal_decide", company_id=cid, proposal_id=p1["proposal_id"], lock_version=cur["lock_version"],
              version_no=cur["version_no"], content_sha256=cur["content_sha256"], decision="APPROVE")
    i.ok(b.usr, "posting_attest", company_id=cid, proposal_id=p1["proposal_id"], lock_version=ok["lock_version"],
         external_key="JE-FLG-1")
    later = b.snapshot(b.entry(p1, key="JE-FLG-1", group="J-P1-LATER"))
    assert [x["result"] for x in later["readbacks"] if x["proposal_id"] == p1["proposal_id"]] == ["MATCH"]
    assert b.status(p1["proposal_id"]) == "VERIFIED_POSTED"


@pytest.mark.tid("T11-16")
def test_unevaluable_posting_search_needs_a_disposition_and_absence_is_never_assumed(b19):
    b = b19["nomemo"]
    p1, p2 = b.p1["proposal_id"], b.p2["proposal_id"]
    snap = b.snapshot([("JE-OTHER", "", "2026-03-20", "6200 Office", "5.00", "", ""),
                       ("JE-OTHER", "", "2026-03-20", "1000 Bank", "", "5.00", "")])
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["code"] == "E-RELEASE-EVIDENCE" and quarantine(b) == "QUARANTINED"
    assert confirmations(b, p1) == [("APPROVE", None, False)] and exceptions(b, p1) == []
    assert b.i.code(b.usr, "release_disposition_record", company_id=b.cid, proposal_id=p1, disposition="NOT_POSTED",
                    evidence_source_id=b.i.register(b.usr, b.cid, b"x\n", "x.txt")) == "E-AUTH-ROLE"
    assert b.i.code(b.owner, "release_disposition_record", company_id=b.cid, proposal_id=p1, disposition="NOT_POSTED") \
        == "E-INPUT-EVIDENCE"
    dispose(b, p1, "NOT_POSTED")
    assert release(b, snapshot_id=snap["snapshot_id"])["code"] == "E-RELEASE-EVIDENCE"  # P2 still unevaluable
    dispose(b, p2, "POSTED_EXTERNALLY")
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED"
    assert {(c["proposal_id"], c["result"]) for c in r["checks"]} == {(p1, "DISPOSITION_NOT_POSTED"),
                                                                      (p2, "DISPOSITION_POSTED_EXTERNALLY")}
    assert confirmations(b, p1) == [("APPROVE", "RESTORE_RELEASE", False)] and exceptions(b, p1) == []
    assert exceptions(b, p2) == [("HIGH", "OPEN")] and confirmations(b, p2) == [("APPROVE", "RESTORE_RELEASE", False)]
    for p in (p1, p2):
        assert b.i.sql("SELECT count(*) FROM tfai_posting_attestation WHERE proposal_id = %s", [p])[0][0] == 0
    assert b.i.code(b.owner, "release_disposition_record", company_id=b.cid, proposal_id=p1, disposition="NOT_POSTED",
                    evidence_source_id=b.i.register(b.owner, b.cid, b"y\n", "y.txt")) == "E-STATE-TRANSITION"


@pytest.mark.tid("T11-17")
def test_unsupported_readback_needs_a_disposition_and_verification_is_never_inferred(b19):
    b = b19["unsupported_rb"]
    p3 = b.p3["proposal_id"]
    att = b.i.sql("SELECT id, external_key FROM tfai_posting_attestation WHERE proposal_id = %s", [p3])
    conf = confirmations(b, p3)
    snap = b.snapshot(b.entry(b.p3, group=""))  # an ungrouped row: entry identity unknowable
    assert [x["result"] for x in snap["readbacks"] if x["proposal_id"] == p3] == ["UNSUPPORTED"]
    assert release(b, snapshot_id=snap["snapshot_id"])["code"] == "E-RELEASE-EVIDENCE"
    dispose(b, p3, "POSTED_EXTERNALLY")
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED"
    assert b.status(p3) == "POSTED_PENDING_VERIFICATION" and confirmations(b, p3) == conf
    assert b.i.sql("SELECT id, external_key FROM tfai_posting_attestation WHERE proposal_id = %s", [p3]) == att
