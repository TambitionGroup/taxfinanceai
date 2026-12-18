"""WP-09a increment C, K3: the signed agent channel of the backup (FSD 1.0 FU-1 "Canonical signed bytes" and "Check
order"; FU-7; TFAI-BDR-S3-001 §§2, 4, 9).

One isolated synthetic instance with a synthetic OpenPGP test key and agents registered through the Operator command.
Requests are signed in Python (operations/bk_agent_client.py) exactly as K4 signs them and sent through the tfai_backup
login as K2's backup module sends them: the build binding, the envelope and the body text, unparsed. The database clock
is held (tfai_clock_override) so that freshness is exact. Synthetic data only."""
import base64
import json
import os
import uuid
from datetime import datetime, timedelta, timezone

import psycopg
import pytest
from psycopg import IsolationLevel

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent

T0 = datetime(2026, 12, 16, 23, 0, 0, tzinfo=timezone.utc)
STATE = {"set_id": None}  # the staged-set query (BDR §4 step 1): the lightest valid request


def at(inst, when):
    inst.sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE SET at = EXCLUDED.at",
             [when])


def ts(when):
    return int(when.timestamp())


@pytest.fixture(scope="module")
def aw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-agent")
    inst = Inst("ag", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-ag"), "--password-file", str(pw))  # the instance row
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-agent-a")
    at(inst, T0)
    w = {"inst": inst, "tmp": tmp, "key": key, "code": code, "cred": sig.parse_code(code), "binding": binding_of(inst)}
    yield w
    key.close()


def raw(w, method, env, body, binding=None, iso=None):
    """One tool call with the envelope and body text exactly as given (``body`` None is SQL NULL)."""
    with psycopg.connect(bk_login(w["inst"])) as c:
        if iso is not None:
            c.isolation_level = iso
        return sig.send(c, method, binding or w["binding"], env, body)


def req(w, method="agent_backup_manifest", body=None, cred=None, when=T0, **over):
    """A correctly signed request (envelope, body text); ``over`` replaces envelope fields after signing."""
    text = sig.body_text(STATE if body is None else body)
    env = sig.envelope(cred or w["cred"], method, text, ts=ts(when))
    env.update(over)
    return env, text


def send(w, method="agent_backup_manifest", body=None, cred=None, when=T0, **over):
    env, text = req(w, method, body, cred, when, **over)
    return raw(w, method, env, text)


def refusals(inst):
    return inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED'")[0][0]


def code(res):
    assert res["ok"] is False, res
    return res["code"]


# ---------------------------------------------------------------- registration (FU-1 step 1)
@pytest.mark.req("OPS-009")
def test_the_registration_code_carries_a_fresh_key_that_is_recorded_nowhere_else(aw):
    inst, cred = aw["inst"], aw["cred"]
    assert sig.CODE.match(aw["code"]) and len(cred.key) == 32 and cred.agent_id not in repr(cred.key)
    assert inst.sql("SELECT hmac_key FROM tfai_agent_secret WHERE agent_id = %s", [cred.agent_id]) == [(cred.key,)]
    assert inst.sql("SELECT label, status, backup_authority FROM tfai_agent WHERE id = %s", [cred.agent_id]) == [
        ("k4-agent-a", "ACTIVE", True)]
    # the audit event names the agent, its label and its authority; neither the code nor the key is in any row
    assert inst.sql("SELECT detail FROM tfai_audit_event WHERE action = 'AGENT_REGISTERED' AND subject_ref = %s",
                    [f"agent:{cred.agent_id}"]) == [({"label": "k4-agent-a", "backup_authority": True},)]
    key_b64 = aw["code"].rsplit(".", 1)[1]
    for needle in (key_b64, base64.b64encode(cred.key).decode().rstrip("="), cred.key.hex()):
        assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE detail::text LIKE %s", [f"%{needle}%"]) == [(0,)]
    # every registration has its own key; a code that is not one is refused by the parser
    other = sig.parse_code(register_agent(inst, "k4-agent-other", authority=False))
    assert other.key != cred.key and other.agent_id != cred.agent_id
    for bad in ("", aw["code"] + "x", aw["code"].replace("TFAI-AGENT-1", "TFAI-AGENT-2"), aw["code"][:-1]):
        with pytest.raises(ValueError):
            sig.parse_code(bad)


POLICY = {"daily": 14, "weekly": 8, "monthly": 12, "yearly": 7, "timezone": "UTC", "year": "CALENDAR"}


# ---------------------------------------------------------------- the check order (FU-1)
@pytest.mark.req("OPS-009")
def test_a_correct_request_passes_and_every_refusal_is_audited_in_the_fu1_order(aw):
    inst, cred = aw["inst"], aw["cred"]
    assert send(aw) == {"ok": True, "result": {"staged": None, "retention": {"policy": POLICY, "keep": [], "prune": []}}}
    stranger = sig.Credential(str(uuid.uuid4()), os.urandom(32))
    wrong_key = sig.Credential(cred.agent_id, os.urandom(32))
    late, early = T0 - timedelta(seconds=301), T0 + timedelta(seconds=301)
    cases = [
        # 1. E-AGENT-MALFORMED: a field missing, empty or of the wrong format, the method of another tool, a body that is
        # not a JSON object or has a key the tool does not take, a company on an installation tool (checked first: an
        # unknown agent with a malformed request is MALFORMED)
        ("nonce missing", dict(nonce=None), "E-AGENT-MALFORMED"),
        ("nonce upper case", dict(nonce="A" * 32), "E-AGENT-MALFORMED"),
        ("signature short", dict(sig="0" * 63), "E-AGENT-MALFORMED"),
        ("timestamp not digits", dict(ts="1e9"), "E-AGENT-MALFORMED"),
        ("agent id not a uuid", dict(agent_id="agent-a"), "E-AGENT-MALFORMED"),
        ("method of another tool", dict(method="agent_backup_begin"), "E-AGENT-MALFORMED"),
        ("company on an installation tool", dict(company=str(uuid.uuid4())), "E-AGENT-MALFORMED"),
        ("unknown agent, malformed", dict(agent_id=stranger.agent_id, nonce="x"), "E-AGENT-MALFORMED"),
    ]
    before = refusals(inst)
    for label, over, want in cases:
        env, text = req(aw)
        env.update({k: v for k, v in over.items()})
        env = {k: v for k, v in env.items() if v is not None}
        assert code(raw(aw, "agent_backup_manifest", env, text)) == want, label
    bodies = [None, "", "{", "[]", '"x"', json.dumps({"set_id": None, "extra": 1}), json.dumps({"set_id": "x"}),
              json.dumps({"set_id": None, "company_id": str(uuid.uuid4())})]
    for body in bodies:
        env = sig.envelope(cred, "agent_backup_manifest", body or "", ts=ts(T0))
        assert code(raw(aw, "agent_backup_manifest", env, body)) == "E-AGENT-MALFORMED", body
    assert code(raw(aw, "agent_backup_manifest", ["not", "an", "envelope"], sig.body_text(STATE))) == "E-AGENT-MALFORMED"
    # 2. E-AGENT-UNKNOWN: no such agent (or no key); before the signature, which cannot be checked without a key
    assert code(send(aw, cred=stranger)) == "E-AGENT-UNKNOWN"
    assert code(send(aw, cred=stranger, when=late)) == "E-AGENT-UNKNOWN"
    # 3. E-AGENT-SIGNATURE: the wrong key; the body bytes changed after signing (the same JSON with a space: the digest
    # is over the text as received); a field changed after signing; before freshness
    assert code(send(aw, cred=wrong_key)) == "E-AGENT-SIGNATURE"
    env, text = req(aw)
    assert code(raw(aw, "agent_backup_manifest", env, text.replace(":", ": "))) == "E-AGENT-SIGNATURE"
    assert code(send(aw, ts=str(ts(T0) + 1))) == "E-AGENT-SIGNATURE"
    assert code(send(aw, cred=wrong_key, when=late)) == "E-AGENT-SIGNATURE"
    # 4. E-AGENT-STALE-REQUEST: more than five minutes either way from the database clock; before the replay check
    assert code(send(aw, when=late)) == code(send(aw, when=early)) == "E-AGENT-STALE-REQUEST"
    assert send(aw, when=T0 - timedelta(seconds=300))["ok"] and send(aw, when=T0 + timedelta(seconds=300))["ok"]
    env, text = req(aw, when=late)
    assert code(raw(aw, "agent_backup_manifest", env, text)) == code(raw(aw, "agent_backup_manifest", env, text)) == \
        "E-AGENT-STALE-REQUEST"
    # 5. E-AGENT-REPLAY: a nonce is single-use per agent
    env, text = req(aw)
    assert raw(aw, "agent_backup_manifest", env, text)["ok"]
    assert code(raw(aw, "agent_backup_manifest", env, text)) == "E-AGENT-REPLAY"
    n_refused = len(cases) + len(bodies) + 1 + 2 + 4 + 2 + 2 + 1
    assert refusals(inst) - before == n_refused
    rows = inst.sql("SELECT subject_ref, detail FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' ORDER BY id DESC "
                    "LIMIT 1")
    assert rows == [(f"agent:{cred.agent_id}", {"code": "E-AGENT-REPLAY", "method": "agent_backup_manifest",
                                                 "ts": str(ts(T0))})]
    # no signature, body or key is ever recorded with a refusal
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' AND "
                    "(detail ? 'sig' OR detail ? 'body' OR detail::text LIKE %s)", [f"%{env['sig']}%"]) == [(0,)]


@pytest.mark.req("OPS-009")
def test_a_build_of_another_binding_is_refused_before_any_check_and_consumes_nothing(aw):
    inst = aw["inst"]
    before = refusals(inst)
    env, text = req(aw)
    for wrong in ({**aw["binding"], "instance_uid": str(uuid.uuid4())},
                  {**aw["binding"], "schema_head_min": 7, "schema_head_max": 7},
                  {k: v for k, v in aw["binding"].items() if k != "data_class"}):
        assert raw(aw, "agent_backup_manifest", env, text, binding=wrong) == {"ok": False, "code": "E-BINDING-MISMATCH"}
    assert refusals(inst) == before  # not audited (as the MCP entry), and the nonce was not used:
    assert raw(aw, "agent_backup_manifest", env, text)["ok"]


@pytest.mark.req("OPS-009")
def test_nonces_are_kept_ten_minutes_and_a_pruned_nonce_is_stale(aw):
    inst = aw["inst"]
    env, text = req(aw)
    assert raw(aw, "agent_backup_manifest", env, text)["ok"]
    held = inst.sql("SELECT count(*) FROM tfai_agent_nonce")[0][0]
    try:
        at(inst, T0 + timedelta(minutes=9, seconds=59))  # still kept: a second use is a replay (and stale)
        assert send(aw, when=T0 + timedelta(minutes=9, seconds=59))["ok"]
        assert inst.sql("SELECT count(*) FROM tfai_agent_nonce")[0][0] == held + 1
        at(inst, T0 + timedelta(minutes=10, seconds=1))  # the next request prunes every nonce older than ten minutes
        assert send(aw, when=T0 + timedelta(minutes=10, seconds=1))["ok"]
        assert inst.sql("SELECT count(*) FROM tfai_agent_nonce WHERE seen_at < %s", [T0 + timedelta(seconds=1)]) == [(0,)]
        # the pruned nonce cannot pass again: its timestamp is now more than five minutes old
        assert code(raw(aw, "agent_backup_manifest", env, text)) == "E-AGENT-STALE-REQUEST"
    finally:
        at(inst, T0)


@pytest.mark.req("OPS-009")
def test_a_revoked_agent_is_refused_after_the_replay_check_and_its_key_stays(aw):
    inst = aw["inst"]
    code_b = register_agent(inst, "k4-agent-revoked")
    b = sig.parse_code(code_b)
    env, text = req(aw, cred=b)
    assert raw(aw, "agent_backup_manifest", env, text)["ok"]
    out = out_json(inst.manage("tfai_bk", "agent-revoke", "--agent", b.agent_id))
    assert out["status"] == "REVOKED"
    # 6. E-AGENT-REVOKED after a valid signature, a fresh timestamp and an unused nonce; a replayed or stale request of
    # a revoked agent is refused by the earlier check
    for method, body in (("agent_backup_manifest", STATE), ("agent_backup_begin", {"batch": 5}),
                         ("agent_backup_part", {"set_id": str(uuid.uuid4()), "table": "tfai_company", "part_no": 0})):
        assert code(send(aw, method, body, cred=b)) == "E-AGENT-REVOKED", method
    assert code(raw(aw, "agent_backup_manifest", env, text)) == "E-AGENT-REPLAY"
    assert code(send(aw, cred=b, when=T0 - timedelta(seconds=400))) == "E-AGENT-STALE-REQUEST"
    assert inst.sql("SELECT count(*) FROM tfai_agent_secret WHERE agent_id = %s", [b.agent_id]) == [(1,)]  # history


# ---------------------------------------------------------------- the tools behind the check
@pytest.mark.req("OPS-009")
def test_a_refusal_of_a_tool_is_recorded_in_the_backup_history_and_rolls_back_alone(aw):
    inst = aw["inst"]
    no_auth = sig.parse_code(register_agent(inst, "k4-agent-no-authority", authority=False))
    runs = inst.sql("SELECT count(*) FROM tfai_bk.backup_run")[0][0]
    env, text = req(aw, "agent_backup_begin", {"batch": 5}, cred=no_auth)
    res = raw(aw, "agent_backup_begin", env, text, iso=IsolationLevel.REPEATABLE_READ)
    assert res == {"ok": False, "code": "E-AGENT-NO-BACKUP-AUTHORITY", "detail": None}
    assert inst.sql("SELECT agent_id::text, outcome, set_id, detail FROM tfai_bk.backup_run ORDER BY run_no DESC LIMIT 1") \
        == [(no_auth.agent_id, "REFUSED", None, {"code": "E-AGENT-NO-BACKUP-AUTHORITY", "method": "agent_backup_begin"})]
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_run")[0][0] == runs + 1
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set") == [(0,)]
    # the request was checked and its nonce used: the same request again is a replay, not a second attempt
    assert code(raw(aw, "agent_backup_begin", env, text, iso=IsolationLevel.REPEATABLE_READ)) == "E-AGENT-REPLAY"
    # a part of a set that does not exist names the set in the history
    ghost = str(uuid.uuid4())
    res = send(aw, "agent_backup_part", {"set_id": ghost, "table": "tfai_company", "part_no": 0})
    assert res["ok"] is False and res["code"].startswith("E-BK-")
    assert inst.sql("SELECT set_id::text, detail ->> 'method' FROM tfai_bk.backup_run ORDER BY run_no DESC LIMIT 1") == \
        [(ghost, "agent_backup_part")]


@pytest.mark.req("OPS-009")
def test_a_begin_whose_snapshot_predates_the_revocation_is_abandoned_by_the_next_begin(aw):
    """REPEATABLE READ: a begin whose snapshot was taken before its agent's revocation committed sees the agent active and
    materializes a set the revocation could not abandon. Its parts are refused to the revoked agent, and the next begin
    of an active agent abandons it before anything else."""
    inst = aw["inst"]
    c_code = register_agent(inst, "k4-agent-race")
    c = sig.parse_code(c_code)
    with psycopg.connect(bk_login(inst)) as conn:
        conn.isolation_level = IsolationLevel.REPEATABLE_READ
        conn.execute("SELECT 1")  # the snapshot
        inst.manage("tfai_bk", "agent-revoke", "--agent", c.agent_id)  # committed after it
        res = sig.call(conn, aw["binding"], c, "agent_backup_begin", {"batch": 5}, env=sig.envelope(
            c, "agent_backup_begin", sig.body_text({"batch": 5}), ts=ts(T0)))
    assert res["ok"] and res["result"]["outcome"] == "MATERIALIZED", res
    raced = res["result"]["set_id"]
    assert inst.sql("SELECT state, agent_id::text FROM tfai_bk.backup_set WHERE set_id = %s", [raced]) == [
        ("MATERIALIZED", c.agent_id)]
    assert code(send(aw, "agent_backup_part", {"set_id": raced, "table": "tfai_company", "part_no": 0}, cred=c)) == \
        "E-AGENT-REVOKED"
    # the next begin of agent A: the raced set is abandoned and its staging cleared, then A's set is made
    env, text = req(aw, "agent_backup_begin", {"batch": 5})
    res = raw(aw, "agent_backup_begin", env, text, iso=IsolationLevel.REPEATABLE_READ)
    assert res["ok"] and res["result"]["outcome"] == "MATERIALIZED", res
    assert inst.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [raced]) == [("ABANDONED",)]
    assert inst.sql("SELECT detail ->> 'reason' FROM tfai_bk.backup_run WHERE outcome = 'ABANDONED' AND set_id = %s",
                    [raced]) == [("its agent was revoked after its begin",)]
    assert inst.sql("SELECT DISTINCT set_id::text FROM tfai_bk.backup_part") == [(res["result"]["set_id"],)]
    staged = send(aw)["result"]["staged"]
    assert staged == {"set_id": res["result"]["set_id"], "state": "MATERIALIZED", "own": True}
