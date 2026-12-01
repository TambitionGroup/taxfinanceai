"""H-2 I-1 (DEV-06G): original custody data model, candidates, verifier commit and removal of the
content store (design rev 6 §2.2, §3, §4.1-§4.2, §5 predicates, §12). Synthetic Drive and data only;
the verifier itself (Drive reads) is I-2, so the commit input is built by tests/h2.py."""
import hashlib
import json
import uuid

import psycopg
import pytest

from . import h2
from .conftest import app_dsn, super_bound_sql, super_sql
from .fixtures import make_user
from .mcp import code, ok
from .test_b03_membership import accept, create_self, grant, invite

TEXT = b"Synthetic H2 memo: quarterly rent receipt\r\n\xef\xbb\xbfsecond line\n"
CSV = b"date,description,amount\n2026-03-01,Synthetic H2 rent,1200.00\n"
PDF = b"%PDF-1.4 synthetic H2 document"


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_i1")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A H2 Custody Synthetic")
    b = create_self(u["OWNER-B"], "CO-B H2 Custody Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    h2.roots(a)
    h2.roots(b)
    return {"u": u, "A": a, "B": b}


def rec(sid):
    cols = ("integrity_state", "integrity_reason", "blob_sha256", "size_bytes", "identity_state", "processing_state",
            "extracted_text_sha256", "decided_receipt_id")
    row = super_sql(f"SELECT {', '.join(cols)} FROM tfai_source_record WHERE id = %s", [sid])[0]
    return dict(zip(cols, row))


def custody(sid):
    row = super_sql("SELECT custody_state, active_binding_no, custody_confirmed_at FROM tfai_custody_state "
                    "WHERE source_id = %s", [sid])
    return row[0] if row else None


def commit(fx, cand, data, media="text/plain", **kw):
    if "text" not in kw and media in ("text/plain", "text/csv"):
        kw["text"] = data.decode("utf-8")
    return h2.op("tfai_op_source_verify_commit", h2.commit_payload(fx["A"], cand, data, media, **kw))


# ---------------------------------------------------------------- §12: the content store is gone
def test_r2_and_blob_store_are_removed(fx):
    assert super_sql("SELECT to_regclass('public.tfai_source_blob')")[0][0] is None
    names = {r[0] for r in super_sql("SELECT name FROM tfai_tool")}
    assert not names & {"source_register", "source_download", "source_upload_authorize"}
    assert {"source_batch_open", "source_candidate"} <= names
    for fn in ("tfai_tool_source_register", "tfai_tool_source_download", "tfai_blob_store_check", "tfai_op_blob_inventory"):
        assert super_sql("SELECT count(*) FROM pg_proc WHERE proname = %s", [fn])[0][0] == 0
    assert code(fx["u"]["USER-A"], "source_register", company_id=fx["A"], sha256="a" * 64, size_bytes=1,
                filename="x.txt", media_type="text/plain", text="x") == "E-UNKNOWN-TOOL"


# ---------------------------------------------------------------- §4.1: a candidate is a claim
def test_candidate_is_a_pending_claim_that_nothing_can_use(fx):
    u, a = fx["u"], fx["A"]
    cand = h2.candidate(u["USER-A"], a, "claim.txt")
    r = rec(cand["source_id"])
    assert r["integrity_state"] == "PENDING" and r["blob_sha256"] is None and r["identity_state"] is None
    assert r["processing_state"] == "NEW" and custody(cand["source_id"]) is None
    got = ok(u["USER-A"], "source_get", company_id=a, source_id=cand["source_id"])
    assert (got["integrity"], got["sha256"], got["custody"]) == ("PENDING", None, None)
    assert code(u["USER-A"], "source_transition", company_id=a, source_id=cand["source_id"], dimension="evidence",
                to="VERIFIED", version=0, reason="looks fine") == "E-SOURCE-NOT-VERIFIED"
    assert super_sql("SELECT tfai_source_p_bytes(%s), tfai_source_p_recoverable(%s)",
                     [cand["source_id"], cand["source_id"]])[0] == (False, False)


def test_candidate_input_is_validated(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    batch = str(uuid.uuid4())
    ok(u["USER-A"], "source_batch_open", company_id=a, batch_id=batch)
    assert ok(u["USER-A"], "source_batch_open", company_id=a, batch_id=batch)["created"] is False  # idempotent
    assert code(u["OWNER-B"], "source_batch_open", company_id=b, batch_id=batch) == "E-INPUT-BATCH"
    good = {"company_id": a, "batch_id": batch, "inbox_file_id": h2.fid("in"), "copy_file_id": h2.fid("cp"),
            "name": "x.txt", "media_type": "text/plain"}
    for bad, want in ((dict(media_type="image/png"), "E-INPUT-MEDIA"),
                      (dict(media_type="application/vnd.google-apps.document"), "E-INPUT-MEDIA"),
                      (dict(kind="STATEMENT_CSV"), "E-INPUT-KIND"),
                      (dict(kind="EVIL"), "E-INPUT-KIND"),
                      (dict(inbox_file_id="../etc"), "E-INPUT-FILE"),
                      (dict(copy_file_id=good["inbox_file_id"]), "E-INPUT-FILE"),
                      (dict(batch_id=str(uuid.uuid4())), "E-INPUT-BATCH")):
        assert code(u["USER-A"], "source_candidate", **dict(good, **bad)) == want, bad
    assert code(u["OWNER-B"], "source_candidate", **dict(good, company_id=b)) == "E-INPUT-BATCH"  # not B's batch
    ok(u["USER-A"], "source_candidate", **good)
    assert code(u["USER-A"], "source_candidate", **dict(good, copy_file_id=h2.fid("cp"))) == "E-SOURCE-CANDIDATE-EXISTS"
    assert code(u["USER-A"], "source_candidate", **dict(good, inbox_file_id=h2.fid("in"))) == "E-SOURCE-CANDIDATE-EXISTS"


# ---------------------------------------------------------------- §4.2: the verifier commit
def test_commit_proves_the_bytes_and_creates_receipt_binding_and_observation(fx):
    u, a = fx["u"], fx["A"]
    cand = h2.candidate(u["USER-A"], a, "proof.txt")
    payload = h2.commit_payload(a, cand, TEXT, "text/plain", text=TEXT.decode())
    res = h2.op("tfai_op_source_verify_commit", payload)
    sha = hashlib.sha256(TEXT).hexdigest()
    assert (res["integrity"], res["sha256"], res["size_bytes"], res["identity"]) == ("VERIFIED", sha, len(TEXT), "UNIQUE")
    r = rec(cand["source_id"])
    assert (r["blob_sha256"], r["size_bytes"], r["extracted_text_sha256"]) == (sha, len(TEXT), sha)  # BOM, CRLF kept
    assert r["processing_state"] == "EXTRACTED"
    receipt = super_sql("SELECT purpose, sha256, md5, size_bytes, root_versions, committed_by_id FROM "
                        "tfai_verification_receipt WHERE id = %s", [payload["receipt_id"]])[0]
    assert receipt[:4] == ("ORIGINAL", sha, hashlib.md5(TEXT).hexdigest(), len(TEXT))  # noqa: S324
    assert receipt[4] == h2.root_versions(a) and receipt[5] == u["OWNER-A"].pk
    binding = super_sql("SELECT binding_no, kind, copy_file_id, inbox_file_id, copy_sha256, inbox_sha256 FROM "
                        "tfai_custody_binding WHERE source_id = %s", [cand["source_id"]])
    assert binding == [(1, "ORIGINAL", cand["copy_file_id"], cand["inbox_file_id"], sha, sha)]
    st = custody(cand["source_id"])
    assert st[:2] == ("AVAILABLE", 1)
    assert super_sql("SELECT tfai_source_p_bytes(%s), tfai_source_p_recoverable(%s)",
                     [cand["source_id"], cand["source_id"]])[0] == (True, True)
    acts = [x[0] for x in super_sql("SELECT action FROM tfai_audit_event WHERE subject_ref = %s ORDER BY id",
                                    [f"source:{cand['source_id']}"])]
    assert acts == ["SOURCE_CANDIDATE", "SOURCE_VERIFIED", "SOURCE_EXTRACTED"]
    got = ok(u["USER-A"], "source_get", company_id=a, source_id=cand["source_id"])
    assert got["integrity"] == "VERIFIED" and got["custody"]["state"] == "AVAILABLE"


def test_commit_is_idempotent_on_its_receipt_and_decides_once(fx):
    u, a = fx["u"], fx["A"]
    cand = h2.candidate(u["USER-A"], a, "twice.txt")
    payload = h2.commit_payload(a, cand, b"Synthetic twice\n", "text/plain", text="Synthetic twice\n")
    first = h2.op("tfai_op_source_verify_commit", payload)
    again = h2.op("tfai_op_source_verify_commit", payload)  # uncertain commit retried with the same receipt
    assert again["idempotent"] is True and again["integrity"] == first["integrity"] == "VERIFIED"
    other = dict(payload, receipt_id=str(uuid.uuid4()))
    assert h2.op_code("tfai_op_source_verify_commit", other) == "E-SOURCE-NOT-PENDING"
    assert super_sql("SELECT count(*) FROM tfai_verification_receipt WHERE source_id = %s", [cand["source_id"]])[0][0] == 1


@pytest.mark.parametrize("label,mutate,want", [
    ("m1 != m2", lambda p: p["copy"]["m2"].update(head_revision="rev-later"), "E-VERIFY-UNSTABLE"),
    ("partial read", lambda p: p["copy"].update(bytes_read="3"), "E-VERIFY-PARTIAL-READ"),
    ("provider checksum", lambda p: [p["copy"][m].update(sha256="f" * 64) for m in ("m1", "m2")], "E-VERIFY-CHECKSUM"),
    ("provider md5", lambda p: [p["copy"][m].update(md5="e" * 32) for m in ("m1", "m2")], "E-VERIFY-CHECKSUM"),
    ("google native", lambda p: [p["copy"][m].update(mime_type="application/vnd.google-apps.document")
                                 for m in ("m1", "m2")], "E-VERIFY-TYPE"),
    ("shortcut", lambda p: [p["inbox"][m].update(mime_type="application/vnd.google-apps.shortcut")
                            for m in ("m1", "m2")], "E-VERIFY-TYPE"),
    ("trashed", lambda p: [p["inbox"][m].update(trashed="true") for m in ("m1", "m2")], "E-VERIFY-TRASHED"),
    ("multi-parent", lambda p: [p["copy"][m].update(parent_count="2") for m in ("m1", "m2")], "E-VERIFY-CHAIN"),
    ("shared drive", lambda p: [p["copy"][m].update(shared_drive="true") for m in ("m1", "m2")], "E-VERIFY-CHAIN"),
    ("wrong file", lambda p: p["copy"].update(file_id=h2.fid("cp")), "E-VERIFY-FILE-MISMATCH"),
    ("stale root version", lambda p: p.update(root_versions={"INBOX": 99, "PROCESSED": 1}), "E-VERIFY-ROOT-VERSION"),
    ("text differs", lambda p: p.update(text="Synthetic reject X\n"), "E-VERIFY-TEXT"),
    ("local reject", lambda p: p.update(reject_reason="E-TEXT-ENCODING"), "E-TEXT-ENCODING"),
])
def test_a_failed_check_rejects_the_candidate_terminally(fx, label, mutate, want):
    u, a = fx["u"], fx["A"]
    data = f"Synthetic reject {label}\n".encode()
    cand = h2.candidate(u["USER-A"], a, f"reject-{uuid.uuid4().hex[:6]}.txt")
    payload = h2.commit_payload(a, cand, data, "text/plain", text=data.decode())
    mutate(payload)
    res = h2.op("tfai_op_source_verify_commit", payload)
    assert (res["integrity"], res["reason"]) == ("REJECTED", want)
    r = rec(cand["source_id"])
    assert (r["integrity_state"], r["integrity_reason"], r["blob_sha256"], r["identity_state"]) == ("REJECTED", want, None, None)
    assert super_sql("SELECT count(*) FROM tfai_custody_binding WHERE source_id = %s", [cand["source_id"]])[0][0] == 0
    assert h2.op_code("tfai_op_source_verify_commit", dict(payload, receipt_id=str(uuid.uuid4()))) == "E-SOURCE-NOT-PENDING"
    # the AI may propose a new copy of the same Inbox original
    ok(u["USER-A"], "source_candidate", company_id=a, batch_id=cand["batch_id"], inbox_file_id=cand["inbox_file_id"],
       copy_file_id=h2.fid("cp"), name="again.txt", media_type="text/plain")


def test_inbox_original_and_copy_must_hold_the_same_bytes(fx):
    u, a = fx["u"], fx["A"]
    cand = h2.candidate(u["USER-A"], a, "copy-differs.txt")
    res = commit(fx, cand, b"Synthetic copy bytes\n", inbox_data=b"Synthetic inbox bytes\n")
    assert (res["integrity"], res["reason"]) == ("REJECTED", "E-VERIFY-COPY-DIFFERS")


def test_chain_rule_exactly_one_registered_root_of_the_claimed_company_and_role(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    ra, rb = h2.roots(a), h2.roots(b)
    cases = {
        "copy under the INBOX root": dict(copy_chain=ra["INBOX"]["chain"]),
        "copy under another company's root": dict(copy_chain=rb["PROCESSED"]["chain"]),
        "inbox under no registered root": dict(inbox_chain=[h2.fid("x"), h2.MY_DRIVE]),
        # a claimed root moved beneath a foreign root: two registered roots in the chain
        "claimed root beneath a foreign root": dict(copy_chain=[ra["PROCESSED"]["folder_id"], *rb["INBOX"]["chain"]]),
        # a foreign root nested beneath the claimed root
        "foreign root beneath the claimed root": dict(copy_chain=[rb["PROCESSED"]["folder_id"], *ra["PROCESSED"]["chain"]]),
    }
    for label, kw in cases.items():
        cand = h2.candidate(u["USER-A"], a, f"chain-{uuid.uuid4().hex[:6]}.txt")
        res = commit(fx, cand, f"Synthetic chain {label}\n".encode(), **kw)
        assert (res["integrity"], res["reason"]) == ("REJECTED", "E-VERIFY-CHAIN"), label


def test_only_the_owner_or_cpa_commits_and_the_runtime_cannot_decide(fx):
    """§4.2 with Owner amendment A-1: the actor is an active OWNER or CPA member of the company."""
    u, a = fx["u"], fx["A"]
    cand = h2.candidate(u["USER-A"], a, "who.txt")
    data = b"Synthetic who commits\n"
    for email in (u["USER-A"].email, u["OWNER-B"].email, "nobody@synthetic.invalid"):
        assert h2.op_code("tfai_op_source_verify_commit",
                          h2.commit_payload(a, cand, data, "text/plain", text=data.decode(), owner=email)) == \
            "E-AUTH-VERIFIER"
    assert rec(cand["source_id"])["integrity_state"] == "PENDING"
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        for sql in ("SELECT tfai_op_source_verify_commit('{}'::jsonb)", "SELECT tfai_op_root_register('{}'::jsonb)",
                    "SELECT * FROM tfai_drive_root",
                    "UPDATE tfai_source_record SET integrity_state = 'VERIFIED' WHERE false"):
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql)


def test_identity_is_assigned_among_verified_sources_at_commit(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    first = h2.verify(u["USER-A"], a, CSV, "rent.csv", "text/csv")
    assert (first["identity"], first["processing"]) == ("UNIQUE", "EXTRACTED")
    h2.candidate(u["USER-A"], a, "rent.csv", media="text/csv")  # pending: ignored by identity
    dup = h2.verify(u["USER-A"], a, CSV, "rent-copy.csv", "text/csv")
    assert (dup["identity"], dup["related_source_id"]) == ("EXACT_DUPLICATE", first["source_id"])
    changed = h2.verify(u["USER-A"], a, CSV + b"2026-03-02,Synthetic H2 fee,5.00\n", "rent.csv", "text/csv")
    assert (changed["identity"], changed["related_source_id"]) == ("CHANGED", first["source_id"])
    other = h2.verify(u["OWNER-B"], b, CSV, "rent.csv", "text/csv")
    assert (other["identity"], other["related_source_id"]) == ("UNIQUE", None)
    super_sql("SELECT tfai_source_csv_check(%s)", [first["source_id"]])  # S03R-05 holds for the verified bytes


def test_pdf_text_is_evidence_only_masked_or_the_extraction_failed(fx):
    u, a = fx["u"], fx["A"]
    good = h2.verify(u["USER-A"], a, PDF + b"1", "stmt-000123456789.pdf", "application/pdf",
                     text="Account 000123456789 new bank details")
    body = super_sql("SELECT t.body FROM tfai_source_record s JOIN tfai_source_text t ON t.company_id = s.company_id "
                     "AND t.sha256 = s.extracted_text_sha256 WHERE s.id = %s", [good["source_id"]])[0][0]
    assert "000123456789" not in body and "********6789" in body
    assert sorted(x[0] for x in super_sql("SELECT code FROM tfai_exception WHERE subject_id = %s",
                                          [good["source_id"]])) == ["BANK_DETAIL_CHANGE"]
    failed = h2.verify(u["USER-A"], a, PDF + b"2", "scan.pdf", "application/pdf", extraction_failed_reason="parser failure")
    assert (failed["integrity"], failed["processing"]) == ("VERIFIED", "EXTRACTION_FAILED")  # bytes still verified
    assert super_sql("SELECT code, evidence_refs->>'reason' FROM tfai_exception WHERE subject_id = %s",
                     [failed["source_id"]]) == [("UNSUPPORTED_FORMAT", "parser failure")]


# ---------------------------------------------------------------- §3: append-only history, derived custody
def test_receipts_bindings_observations_and_batches_are_append_only(fx):
    u, a = fx["u"], fx["A"]
    sid = h2.verify(u["USER-A"], a, b"Synthetic append only\n", "append.txt")["source_id"]
    for sql in ("UPDATE tfai_verification_receipt SET md5 = md5 WHERE source_id = %s",
                "DELETE FROM tfai_verification_receipt WHERE source_id = %s",
                "UPDATE tfai_custody_binding SET copy_size = copy_size WHERE source_id = %s",
                "DELETE FROM tfai_custody_observation WHERE source_id = %s",
                "UPDATE tfai_source_record SET blob_sha256 = repeat('0', 64), state_version = state_version + 1 WHERE id = %s",
                "UPDATE tfai_source_record SET integrity_state = 'REJECTED', integrity_reason = 'E-X', "
                "state_version = state_version + 1 WHERE id = %s"):
        with pytest.raises(psycopg.Error) as e:
            super_sql(sql, [sid])
        assert e.value.diag.message_primary in ("E-IMMUTABLE", "E-STATE-TRANSITION"), sql
    with pytest.raises(psycopg.Error) as e:  # a binding only ever holds the proven bytes, in order
        super_bound_sql(a, "INSERT INTO tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, "
                  "copy_head_revision, copy_size, copy_sha256, root_versions, receipt_id) SELECT company_id, id, 3, "
                  "'RECOVERED', 'SYNx', 'r', size_bytes, blob_sha256, '{}', gen_random_uuid() FROM tfai_source_record "
                  "WHERE id = %s", [sid])
    assert e.value.diag.message_primary in ("E-CUSTODY-BINDING-ORDER", "E-CUSTODY-BYTES")
    with pytest.raises(psycopg.Error) as e:  # a record is inserted only as a candidate, by every writer
        super_sql("INSERT INTO tfai_source_record (id, company_id, original_filename, media_type, uploaded_by_id, "
                  "uploaded_at, kind, processing_state, evidence_state, state_version, extractor_version, "
                  "integrity_state, integrity_reason) VALUES (gen_random_uuid(), %s, 'x', 'text/plain', %s, now(), "
                  "'DOCUMENT', 'NEW', 'UNREVIEWED', 0, '', 'REJECTED', 'E-X')", [a, u["OWNER-A"].pk])
    assert e.value.diag.message_primary == "E-STATE-TRANSITION"


def _observe(fx, sid, result, binding_no=1, versions=None, at="now()"):
    super_bound_sql(fx["A"], f"INSERT INTO tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, "
              f"root_versions) VALUES (%s, %s, %s, {at}, %s, %s::jsonb)",
              [fx["A"], sid, binding_no, result, json.dumps(versions or h2.root_versions(fx["A"]))])


def test_custody_state_follows_the_latest_observation_of_the_active_binding(fx):
    u = fx["u"]
    sid = h2.verify(u["USER-A"], fx["A"], b"Synthetic custody states\n", "states.txt")["source_id"]
    for result in ("CHANGED", "RELOCATED", "UNAVAILABLE", "DELETED"):
        _observe(fx, sid, result)
        assert custody(sid)[0] == result
        assert super_sql("SELECT tfai_source_p_bytes(%s), tfai_source_p_recoverable(%s)", [sid, sid])[0] == (True, False)
    _observe(fx, sid, "AVAILABLE")
    assert custody(sid)[0] == "AVAILABLE"
    _observe(fx, sid, "AVAILABLE", at="now() - interval '8 days'")  # an older observation never wins
    assert custody(sid)[0] == "AVAILABLE"


def test_freshness_window_and_root_version_change_make_custody_unconfirmed(fx):
    u, a = fx["u"], fx["A"]
    stale = h2.verify(u["USER-A"], a, b"Synthetic stale\n", "stale.txt", m1_at="2026-01-01T00:00:00+00:00",
                      m2_at="2026-01-01T00:00:01+00:00")["source_id"]
    st = custody(stale)
    assert st[0] == "UNCONFIRMED" and st[2] is not None  # verified once, not confirmed within W
    assert super_sql("SELECT tfai_source_p_bytes(%s), tfai_source_p_recoverable(%s)", [stale, stale])[0] == (True, False)


def test_a_new_processed_root_version_unconfirms_custody_until_observed_again(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_root")
    owner = make_user("OWNER-R", tmp)
    grant(owner, "COMPANY_CREATE")
    c = create_self(owner, "CO-R H2 Root Synthetic")
    sid = h2.verify(owner, c, b"Synthetic root change\n", "root.txt")["source_id"]
    assert custody(sid)[0] == "AVAILABLE"
    new = h2.register_root(c, "PROCESSED")
    assert new["root_version"] == 2
    assert custody(sid)[0] == "UNCONFIRMED"
    assert super_sql("SELECT action, detail->>'custody_unconfirmed' FROM tfai_audit_event WHERE subject_ref = %s",
                     [f"drive_root:{new['root_id']}"]) == [("DRIVE_ROOT_REGISTERED", "true")]
    super_bound_sql(c, "INSERT INTO tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, root_versions) "
              "VALUES (%s, %s, 1, now(), 'AVAILABLE', %s::jsonb)", [c, sid, '{"INBOX": 1, "PROCESSED": 2}'])
    assert custody(sid)[0] == "AVAILABLE"


def test_an_observation_of_a_superseded_binding_never_changes_the_state(fx):
    u, a = fx["u"], fx["A"]
    data = b"Synthetic superseded binding\n"
    sid = h2.verify(u["USER-A"], a, data, "superseded.txt")["source_id"]
    sha = hashlib.sha256(data).hexdigest()
    rid = str(uuid.uuid4())
    versions = h2.root_versions(a)
    super_bound_sql(a, "INSERT INTO tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, copy, m1_at, "
              "m2_at, root_versions, sha256, md5, size_bytes, verifier_version, release_digest, receipt_schema_version, "
              "committed_by_id) VALUES (%s, %s, %s, 'RECOVERED', gen_random_uuid(), '{}', now(), now(), %s::jsonb, %s, "
              "%s, %s, 'test', %s, 1, %s)",
              [rid, a, sid, json.dumps({"PROCESSED": versions["PROCESSED"]}), sha,
               hashlib.md5(data).hexdigest(), len(data), "0" * 64, u["OWNER-A"].pk])  # noqa: S324
    super_bound_sql(a, "INSERT INTO tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision, "
              "copy_size, copy_sha256, root_versions, receipt_id) VALUES (%s, %s, 2, 'RECOVERED', %s, 'rev-r', %s, %s, "
              "%s::jsonb, %s)", [a, sid, h2.fid("rc"), len(data), sha,
                                 json.dumps({"PROCESSED": versions["PROCESSED"]}), rid])
    assert custody(sid)[:2] == ("UNCONFIRMED", 2)  # the new active binding has no observation yet
    _observe(fx, sid, "AVAILABLE", binding_no=2, versions={"PROCESSED": versions["PROCESSED"]})
    assert custody(sid)[:2] == ("AVAILABLE", 2)
    _observe(fx, sid, "DELETED", binding_no=1)  # the old copy disappears later
    assert custody(sid)[:2] == ("AVAILABLE", 2)


# ---------------------------------------------------------------- §2.2: the root registry
def test_root_registration_refuses_overlap_in_both_directions_and_stale_inventory(fx):
    a, b = fx["A"], fx["B"]
    ra = h2.roots(a)
    assert h2.op_code("tfai_op_root_register", {
        "company_id": b, "role": "EXPORTS", "folder_id": h2.fid("ex"), "chain": ra["INBOX"]["chain"],
        "mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
        "parent_count": "1", "registered_by": "op", "current_chains": h2.current_chains()}) == "E-ROOT-OVERLAP"
    # an existing root sits beneath the new folder: the new folder is in that root's chain
    parent = ra["PROCESSED"]["chain"][1]
    assert h2.op_code("tfai_op_root_register", {
        "company_id": b, "role": "EXPORTS", "folder_id": parent, "chain": ra["PROCESSED"]["chain"][2:],
        "mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
        "parent_count": "1", "registered_by": "op", "current_chains": h2.current_chains()}) == "E-ROOT-OVERLAP"
    stale = dict(h2.current_chains())
    stale.pop(next(iter(stale)))
    assert h2.op_code("tfai_op_root_register", {
        "company_id": b, "role": "EXPORTS", "folder_id": h2.fid("ex"), "chain": [h2.fid("co"), h2.MY_DRIVE],
        "mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
        "parent_count": "1", "registered_by": "op", "current_chains": stale}) == "E-ROOT-INVENTORY-STALE"
    for bad in ({"mime_type": "text/plain"}, {"shared_drive": "true"}, {"parent_count": "2"}, {"trashed": "true"}):
        payload = {"company_id": b, "role": "EXPORTS", "folder_id": h2.fid("ex"), "chain": [h2.fid("co"), h2.MY_DRIVE],
                   "mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
                   "parent_count": "1", "registered_by": "op", "current_chains": h2.current_chains()}
        assert h2.op_code("tfai_op_root_register", dict(payload, **bad)) == "E-ROOT-INPUT", bad
    with pytest.raises(psycopg.Error) as e:
        super_sql("DELETE FROM tfai_drive_root WHERE company_id = %s", [a])
    assert e.value.diag.message_primary == "E-IMMUTABLE"
