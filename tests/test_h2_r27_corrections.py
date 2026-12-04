"""REV-027 corrections (TFAI-MVP-REV-CHATGPT-027): regression cases for the residual failures of H2I-B04 and H2M-B01
(the key rotation boundary of the MCP grant proof, H2I-B07), each traced with ``@finding``, and advice H2N-N02 (the
freshness check after a same-nonce insert wait). Concurrency is deterministic: waits are asserted on the specific
waiting and holding backends (tests/pidtrack.py); elapsed time is moved on the database clock (tfai_clock_override,
Operator-only). Synthetic data only."""
import io
import json
import uuid

import psycopg
import pytest
from django.core.management import call_command

from operations import admission

from . import pidtrack
from . import test_h2_i5_admission as i5
from . import test_h2_r22_corrections as r22
from .conftest import TEST_CHANNEL_KEY, app_dsn, super_sql
from .mcp import cred_of
from .pidtrack import Op
from .test_h2_i5_admission import REPO, FakeGitHub
from .test_h2_r22_corrections import binding, channels, last_audit
from .test_h2_r23_corrections import d16, until
from .test_h2_r24_corrections import bound5, proof
from .test_h2_r26_corrections import batch_exists, nonce_seen, set_clock

FINDINGS = ["H2I-B04", "H2M-B01"]
fx, reviews = r22.fx, r22.reviews
TRACE = {}
OTHER_KEY = "6a" * 32  # a second synthetic channel key


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


@pytest.fixture(autouse=True)
def _track_backends(monkeypatch):
    pidtrack.install(monkeypatch)


# ---------------------------------------------------------------- H2I-B04 a header row with a leading extra cell
@pytest.fixture()
def strict(reviews):
    """P closes H2-B05 (REQUEST_CHANGES); each other record is a final implementation review with a valid header plus
    a conflicting header row framed with a leading empty cell, or only such a row."""
    rv = reviews
    c0, c1 = rv["c0"], rv["c1"]
    ok = d16("TFAI-REV-SYN-060", c1, "| H2-B05 | CLOSED |\n")
    verdict_row, commit_row = "| Verdict | APPROVE |\n", f"| Commit reviewed | `{c1}` |\n"
    bodies = {
        "P": d16("TFAI-REV-SYN-060", c1, "| H2-B05 | CLOSED |\n", "REQUEST_CHANGES"),
        "VERDICT_EXTRA": ok.replace(verdict_row, verdict_row + "|| Verdict | REQUEST_CHANGES |\n"),
        "COMMIT_EXTRA": ok.replace(commit_row, commit_row + f"|| Commit reviewed | `{c0}` |\n"),
        "VERDICT_ONLY_LEADING": ok.replace(verdict_row, "|| Verdict | APPROVE |\n"),
        "COMMIT_ONLY_LEADING": ok.replace(commit_row, f"|| Commit reviewed | `{c1}` |\n"),
        "PROSE": ok.replace("| Field | Value |", "The Verdict and the Commit reviewed rows follow.\n\n| Field | Value |"),
    }
    recs = {}
    for i, (k, b) in enumerate(bodies.items()):
        rid = f"TFAI-REV-SYN-0{60 + i}"
        recs[k] = (rid, 300 + 2 * i, b.replace("TFAI-REV-SYN-060", rid))
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "REV-027 header records")
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    for rid, cn, body in recs.values():
        gh.add(cn, f"REVIEW-REQUEST {rid}\n**Commit to review:** `{c1[:7]}`\n")
        gh.add(cn + 1, body)
    base = [dict(r) for r in rv["list"]["records"]]
    base[-1]["implementation_review"] = False

    def lst(*keys):
        out = list(base)
        for k in keys:
            rid, cn, _ = recs[k]
            out.append({"id": rid, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": cn,
                        "record_comment_id": cn + 1, "provenance_confirmed": True, "implementation_review": k == keys[-1]})
        return {**rv["list"], "records": out}
    return {**rv, "c3": c3, "gh": gh, "lst": lst, "recs": recs}


def refusal(sq, *keys):
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(sq["repo"], sq["lst"](*keys), sq["c3"], sq["gh"])
    return str(e.value)


@finding("H2I-B04")
@pytest.mark.parametrize("final, expect", [("VERDICT_EXTRA", "more than one 'Verdict' row"),
                                           ("COMMIT_EXTRA", "more than one 'Commit reviewed' row"),
                                           ("VERDICT_ONLY_LEADING", "malformed 'Verdict' row"),
                                           ("COMMIT_ONLY_LEADING", "malformed 'Commit reviewed' row")])
def test_a_header_row_with_a_leading_extra_cell_is_never_skipped(strict, final, expect):
    msg = refusal(strict, "P", final)
    assert f"{strict['recs'][final][0]}: {expect}" in msg, msg


@finding("H2I-B04")
def test_prose_that_mentions_a_header_label_is_not_a_header(strict):
    """The control: a sentence naming the labels outside the table is not a header; the synthetic review list with
    this final APPROVE record passes every check."""
    sq = strict
    records, findings = admission.check_reviews(sq["repo"], sq["lst"]("P", "PROSE"), sq["c3"], sq["gh"])
    assert records[-1]["id"] == sq["recs"]["PROSE"][0] and findings["H2-B05"] == "CLOSED"


@finding("H2I-B04")
def test_the_real_records_rev022_to_rev027_parse_and_link_with_their_open_findings():
    _, body = admission.stored_body(i5.settings.BASE_DIR, "HEAD", "TFAI-MVP-REV-CHATGPT-027")
    disp, conflicts, malformed, duplicates = admission.dispositions(body)
    assert (conflicts, malformed, duplicates) == (set(), set(), set())
    assert admission.verdict(body) == "REQUEST_CHANGES"
    assert {f: disp[f] for f in ("H2I-B04", "H2I-B07", "H2M-B01", "H2R3-B05")} == {
        "H2I-B04": "PARTIALLY_CLOSED", "H2I-B07": "PARTIALLY_CLOSED", "H2M-B01": "PARTIALLY_CLOSED", "H2R3-B05": "OPEN"}
    root, store, lst, gh = i5.real_reviews(27)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    assert str(e.value).split("; ") == (
        [f"TFAI-MVP-REV-CHATGPT-0{n}: required by D-15 but missing from the required-review list" for n in (14, 15, 16)]
        + [f"TFAI-MVP-REV-CHATGPT-027: the final review does not dispose of outstanding {f}"
           for f in ("H2I-B04", "H2I-B07", "H2M-B01", "H2R3-B05")]
        + ["H2I-B04: latest disposition PARTIALLY_CLOSED", "H2I-B07: latest disposition PARTIALLY_CLOSED",
           "H2M-B01: latest disposition PARTIALLY_CLOSED", "H2R3-B05: latest disposition OPEN",
           "TFAI-MVP-REV-CHATGPT-027: the implementation review must be the last record and its verdict APPROVE "
           "(verdict REQUEST_CHANGES)"])


# ---------------------------------------------------------------- H2M-B01 the key rotation boundary
def rotate(monkeypatch, key):
    monkeypatch.setenv("TFAI_CHANNEL_KEY", key)
    call_command("tfai_channel_key", rotate=True, stdout=io.StringIO())


@finding("H2M-B01")
def test_no_old_key_proof_is_admitted_after_a_rotation_even_from_an_older_snapshot(fx, monkeypatch):
    """A runtime-role transaction fixes a REPEATABLE READ snapshot, the Operator rotates to a different key and
    commits, then the transaction presents a fresh, unused proof made with the old key: refused, no nonce, no channel
    entry, no business effect. Controls: the old key is refused in an ordinary transaction too, and a proof with the
    new key is admitted."""
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    audit, batch = last_audit(), str(uuid.uuid4())
    old = proof(cred, "source_batch_open", "claude-client", key=TEST_CHANNEL_KEY)
    tool = psycopg.connect(app_dsn())
    tool.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ
    try:
        tool.execute("SELECT count(*) FROM tfai_tool").fetchone()  # the snapshot is taken here, before the rotation
        rotate(monkeypatch, OTHER_KEY)
        res = tool.execute("SELECT tfai_api_call_bound(%s::jsonb, 'source_batch_open', %s::jsonb, %s::jsonb, %s::jsonb)",
                           [json.dumps(binding()), json.dumps(cred), json.dumps({"company_id": str(a), "batch_id": batch}),
                            json.dumps(old)]).fetchone()[0]
        tool.commit()
        assert res.get("ok") is not True and res["code"] in ("E-CHANNEL-ISOLATION", "E-CHANNEL"), res
        assert not nonce_seen(old) and not batch_exists(batch) and channels(audit) == []
        assert bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": batch}, old)["code"] == "E-CHANNEL"
        assert not nonce_seen(old) and not batch_exists(batch)
        new = proof(cred, "source_batch_open", "claude-client", key=OTHER_KEY)
        assert bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": batch}, new)["ok"]
        assert batch_exists(batch) and [c[:3] for c in channels(audit)] == [
            ("MCP", "claude-client", "tool:source_batch_open")]
    finally:
        tool.close()
        rotate(monkeypatch, TEST_CHANNEL_KEY)  # the following tests use the synthetic key


@finding("H2M-B01")
def test_the_entry_step_refuses_any_isolation_level_but_read_committed(fx):
    o = fx["owner"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    for level in (psycopg.IsolationLevel.REPEATABLE_READ, psycopg.IsolationLevel.SERIALIZABLE):
        prf = proof(cred, "company_list", "claude-client")
        with psycopg.connect(app_dsn()) as tool:
            tool.isolation_level = level
            res = tool.execute("SELECT tfai_api_call_bound(%s::jsonb, 'company_list', %s::jsonb, '{}'::jsonb, "
                               "%s::jsonb)", [json.dumps(binding()), json.dumps(cred), json.dumps(prf)]).fetchone()[0]
        assert res == {"ok": False, "code": "E-CHANNEL-ISOLATION"} and not nonce_seen(prf), (level, res)


# ---------------------------------------------------------------- H2N-N02 the freshness check after the nonce insert
def test_a_proof_that_expires_while_its_nonce_insert_waits_for_a_rolled_back_call_is_refused(fx):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    prf = proof(cred, "source_batch_open", "claude-client")
    first_batch, second_batch, audit = str(uuid.uuid4()), str(uuid.uuid4()), last_audit()
    first = psycopg.connect(app_dsn())
    try:
        res = first.execute("SELECT tfai_api_call_bound(%s::jsonb, 'source_batch_open', %s::jsonb, %s::jsonb, "
                            "%s::jsonb)", [json.dumps(binding()), json.dumps(cred),
                                           json.dumps({"company_id": str(a), "batch_id": first_batch}),
                                           json.dumps(prf)]).fetchone()[0]
        assert res["ok"], res  # the same proof's nonce, inserted and not yet committed
        second = Op(lambda: bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": second_batch}, prf))
        until(lambda: second.done.is_set() or pidtrack.blocked(second, first.info.backend_pid),
              "the second call's nonce insert to wait for the first call")
        assert not second.done.is_set(), (second.result, second.error)
        set_clock(200)  # the proof expires while the insert waits
        first.rollback()
        assert second.get()["code"] == "E-CHANNEL"
        assert not batch_exists(first_batch) and not batch_exists(second_batch) and channels(audit) == []
    finally:
        first.close()
        super_sql("DELETE FROM tfai_clock_override")


# ---------------------------------------------------------------- traceability
def test_every_rev027_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
