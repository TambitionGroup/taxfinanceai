"""REV-026 corrections (TFAI-MVP-REV-CHATGPT-026): regression cases for the residual failure of H2I-B04 and the new
finding H2M-B01 (the freshness and single use of the MCP grant proof, H2I-B07), each traced with ``@finding``.

The concurrency cases are deterministic: the write fence is held exclusively by a test backend (as a backup, a mode
change or a deployment transition holds it), the call is started, and the case waits until PostgreSQL reports the
call's own backend blocked by exactly that holder (tests/pidtrack.py). Elapsed time while the call waits is simulated
on the database clock (tfai_clock_override, written only by the Operator role) and, for an already-recorded nonce, by
ageing its record by the same amount. Synthetic data only."""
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
from .conftest import app_dsn, super_dsn, super_sql
from .mcp import cred_of
from .pidtrack import Op
from .test_h2_i5_admission import REPO, FakeGitHub
from .test_h2_r22_corrections import binding, channels, last_audit
from .test_h2_r23_corrections import d16, until
from .test_h2_r24_corrections import bound5, proof

FINDINGS = ["H2I-B04", "H2M-B01"]
fx, reviews = r22.fx, r22.reviews
TRACE = {}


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


# ---------------------------------------------------------------- H2I-B04 exact header rows
@pytest.fixture()
def strict(reviews):
    """Later D-16 records on the synthetic repository: P closes H2-B05 (REQUEST_CHANGES); each other record is a final
    implementation review whose header has an extra empty cell (pipe or legacy tab form)."""
    rv = reviews
    c1 = rv["c1"]
    ok = d16("TFAI-REV-SYN-050", c1, "| H2-B05 | CLOSED |\n")
    bodies = {
        "P": d16("TFAI-REV-SYN-050", c1, "| H2-B05 | CLOSED |\n", "REQUEST_CHANGES"),
        "VERDICT_TRAILING": ok.replace("| Verdict | APPROVE |", "| Verdict | APPROVE ||"),
        "VERDICT_INTERIOR": ok.replace("| Verdict | APPROVE |", "| Verdict | | APPROVE |"),
        "COMMIT_TRAILING": ok.replace(f"| Commit reviewed | `{c1}` |", f"| Commit reviewed | `{c1}` ||"),
        "TAB_VERDICT": ok.replace(f"| Commit reviewed | `{c1}` |", f"Commit reviewed\t{c1}").replace(
            "| Verdict | APPROVE |", "Verdict\tAPPROVE\t"),
        "TAB_COMMIT": ok.replace(f"| Commit reviewed | `{c1}` |", f"Commit reviewed\t{c1}\t").replace(
            "| Verdict | APPROVE |", "Verdict\tAPPROVE"),
    }
    recs = {}
    for i, (k, b) in enumerate(bodies.items()):
        rid = f"TFAI-REV-SYN-0{50 + i}"
        recs[k] = (rid, 200 + 2 * i, b.replace("TFAI-REV-SYN-050", rid))
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "REV-026 header records")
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


@finding("H2I-B04")
@pytest.mark.parametrize("final, row", [("VERDICT_TRAILING", "Verdict"), ("VERDICT_INTERIOR", "Verdict"),
                                        ("COMMIT_TRAILING", "Commit reviewed"), ("TAB_VERDICT", "Verdict"),
                                        ("TAB_COMMIT", "Commit reviewed")])
def test_a_final_header_row_with_an_extra_empty_cell_refuses(strict, final, row):
    rid = strict["recs"][final][0]
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(strict["repo"], strict["lst"]("P", final), strict["c3"], strict["gh"])
    assert f"{rid}: malformed '{row}' row" in str(e.value), str(e.value)


@finding("H2I-B04")
def test_the_real_records_rev022_to_rev026_parse_and_link_with_their_open_findings():
    """The real records REV-022 to REV-026 with their real request comments pass every parser and linkage check;
    admission is refused only for what REV-026 leaves outstanding, D-15 and the final REQUEST_CHANGES."""
    _, body = admission.stored_body(i5.settings.BASE_DIR, "HEAD", "TFAI-MVP-REV-CHATGPT-026")
    disp, conflicts, malformed, duplicates = admission.dispositions(body)
    assert (conflicts, malformed, duplicates) == (set(), set(), set())
    assert {f: disp[f] for f in ("H2I-B03", "H2I-B04", "H2I-B07", "H2M-B01", "H2-B11", "H2R3-B05", "H2R4-B04")} == {
        "H2I-B03": "CLOSED", "H2I-B04": "PARTIALLY_CLOSED", "H2I-B07": "PARTIALLY_CLOSED", "H2M-B01": "OPEN",
        "H2-B11": "CLOSED", "H2R3-B05": "OPEN", "H2R4-B04": "CLOSED"}
    root, store, lst, gh = i5.real_reviews(26)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    assert str(e.value).split("; ") == (
        [f"TFAI-MVP-REV-CHATGPT-0{n}: required by D-15 but missing from the required-review list" for n in (14, 15, 16)]
        + [f"TFAI-MVP-REV-CHATGPT-026: the final review does not dispose of outstanding {f}"
           for f in ("H2I-B04", "H2R3-B05")]  # H2I-B07 was CLOSED before REV-026; reopened by it (latest below)
        + ["H2I-B04: latest disposition PARTIALLY_CLOSED", "H2I-B07: latest disposition PARTIALLY_CLOSED",
           "H2M-B01: latest disposition OPEN", "H2R3-B05: latest disposition OPEN",
           "TFAI-MVP-REV-CHATGPT-026: the implementation review must be the last record and its verdict APPROVE "
           "(verdict REQUEST_CHANGES)"])


# ---------------------------------------------------------------- H2M-B01 proof freshness and single use
def nonce_seen(prf):
    return bool(super_sql("SELECT 1 FROM tfai_channel_nonce WHERE nonce = %s", [prf["nonce"]]))


def batch_exists(batch):
    return bool(super_sql("SELECT 1 FROM tfai_source_batch WHERE id = %s", [batch]))


def set_clock(seconds_ahead):
    at = super_sql("SELECT clock_timestamp() + make_interval(secs => %s)", [seconds_ahead])[0][0]
    super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at",
              [at])


@pytest.fixture()
def fence():
    """A backend holding the write fence exclusively (as a backup, a mode change or a deployment transition does)."""
    hold = psycopg.connect(super_dsn())
    hold.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")
    yield hold
    if not hold.closed:
        hold.rollback()
        hold.close()
    super_sql("DELETE FROM tfai_clock_override")


def queued(fn, hold):
    op = Op(fn)
    until(lambda: op.done.is_set() or pidtrack.blocked(op, hold.info.backend_pid), "the call to wait on the fence")
    assert not op.done.is_set(), (op.result, op.error)
    return op


@finding("H2M-B01")
def test_a_proof_that_expires_while_its_call_waits_is_refused_and_not_consumed(fx, fence):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    batch, audit = str(uuid.uuid4()), last_audit()
    prf = proof(cred, "source_batch_open", "claude-client")  # fresh when the call starts
    call = queued(lambda: bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": batch}, prf), fence)
    set_clock(200)  # 200 s pass while the call waits; the binding does not change
    fence.rollback()
    fence.close()
    assert call.get()["code"] == "E-CHANNEL"
    assert not nonce_seen(prf) and not batch_exists(batch) and channels(audit) == []


@finding("H2M-B01")
def test_a_used_proof_whose_nonce_ages_out_while_its_replay_waits_is_refused(fx, fence):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    prf = proof(cred, "source_batch_open", "claude-client")
    fence.rollback()  # the first use runs normally
    assert bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": str(uuid.uuid4())}, prf)["ok"]
    fence.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")
    replay, audit = str(uuid.uuid4()), last_audit()
    call = queued(lambda: bound5(cred, "source_batch_open", {"company_id": str(a), "batch_id": replay}, prf), fence)
    # 11 minutes pass while the replay waits: the clock, and the age of the recorded nonce (eligible for cleanup)
    set_clock(660)
    super_sql("UPDATE tfai_channel_nonce SET seen_at = seen_at - interval '11 minutes' WHERE nonce = %s", [prf["nonce"]])
    fence.rollback()
    fence.close()
    assert call.get()["code"] == "E-CHANNEL"
    assert not batch_exists(replay) and channels(audit) == [] and nonce_seen(prf)


@finding("H2M-B01")
def test_a_key_rotation_waits_for_an_mcp_call_in_flight(fx):
    """A call that validated its proof with the current key holds the write fence to its commit; the rotation takes it
    exclusively, so the old key is valid exactly until the rotation commits."""
    o = fx["owner"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    prf = proof(cred, "company_list", "claude-client")
    tool = psycopg.connect(app_dsn())
    try:
        res = tool.execute("SELECT tfai_api_call_bound(%s::jsonb, 'company_list', %s::jsonb, '{}'::jsonb, %s::jsonb)",
                           [json.dumps(binding()), json.dumps(cred), json.dumps(prf)]).fetchone()[0]
        assert res["ok"], res
        before = super_sql("SELECT set_at FROM tfai_channel_key")
        rot = Op(lambda: call_command("tfai_channel_key", rotate=True, stdout=io.StringIO()))  # the same key, rotated
        until(lambda: rot.done.is_set() or pidtrack.blocked(rot, tool.info.backend_pid), "the rotation to wait")
        assert not rot.done.is_set(), (rot.result, rot.error)
        assert super_sql("SELECT set_at FROM tfai_channel_key") == before
    finally:
        tool.commit()
        tool.close()
    rot.get()
    assert super_sql("SELECT set_at FROM tfai_channel_key") != before


# ---------------------------------------------------------------- traceability
def test_every_rev026_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
