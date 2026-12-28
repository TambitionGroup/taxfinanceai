"""R1B-REV-012: the web view Decisions through the Worker (FSD 1.0 Part B FU-5, FU-16; YIN-002; TFAI-DEC-R1B-001).

A decision reserved to the user that an AI host proposed over MCP waits as a PENDING decision; the user confirms or
declines it only in the web application. Here a synthetic company of this session's test database has three pending
decisions: two NOT_APPLICABLE marks (one to confirm, one to decline) and one whose subject changed after it was
proposed (stale). The Owner of the company signs in through tfai_web_session_open, as the Worker does after Google
sign-in; worker/test/decisions.test.mjs then runs the Worker unchanged in Node as tfai_app: every page and POST goes
through tfai_web_call. Afterwards the decisions and the mark are checked in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets
import uuid

import psycopg
import pytest

from .conftest import app_dsn, super_sql
from .mcp import _WEBS, dok, ok
from .test_wp01_settings import account, new_company, users  # noqa: F401
from .test_wp04_coverage import world
from .test_worker import _uri, run_node

NODE_TESTS = 10


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def session(user):
    """A web session of ``user`` opened as the Worker opens one (one synthetic Google subject bound to the user): the
    cookie token; its CSRF token is derived from it (worker/src/web.js csrfOf). Only SHA-256 values are stored."""
    sub = _WEBS.get(user.pk, {}).get("sub")  # the subject tests/mcp.py web_call bound, if any (one per user)
    if sub is None:
        sub = f"google-dec-{secrets.token_hex(6)}"
        super_sql("SELECT tfai_op_identity_bind(%s::jsonb)",
                  [json.dumps({"email": user.email, "subject_sha256": sha(sub), "bound_by": "operator"})])
    b = super_sql("SELECT tfai_op_instance_binding()")[0][0]
    binding = json.dumps({"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"],
                          "schema_head_min": b["schema_head"], "schema_head_max": b["schema_head"],
                          "deploy_epoch": b["deploy_epoch"], "data_class": b["data_class"]})
    token = secrets.token_urlsafe(32)
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        r = conn.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                         [binding, sha(sub), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    return token, b


@pytest.fixture(scope="module")
def dw(users):  # noqa: F811
    u = users["u"]
    bank = str(uuid.uuid4())
    w = world(users, [account(bank)])
    cid = w["cid"]
    slot = {"company_id": cid, "period_date": "2026-06-15", "kind": "STATEMENT", "account_id": bank}
    july = ok(u["OWNER-A"], "expected_document_mark", **slot, slot_start="2026-07-01",
              reason='Account closed <b>"June"</b> & moved')
    aug = ok(u["OWNER-A"], "expected_document_mark", **slot, slot_start="2026-08-01", reason="Closed in August")
    sep = ok(u["OWNER-A"], "expected_document_mark", **slot, slot_start="2026-09-01", reason="Closed in September")
    dok(u["OWNER-A"], "expected_document_mark", **slot, slot_start="2026-09-01",
        reason="Another reason")  # confirmed at once by the test helper: the September decision is now stale
    for p in (july, aug, sep):
        assert p["outcome"] == "AWAITING_USER_CONFIRMATION", p
    token, binding = session(u["OWNER-A"])
    b = new_company(users, owner="OWNER-B")
    fixture = {"dsn": _uri(app_dsn()), "binding": binding, "token": token, "a": cid, "b": b,
               "confirm": {"id": july["decision_id"], "sha": july["decision_sha256"]},
               "decline": {"id": aug["decision_id"], "sha": aug["decision_sha256"]},
               "stale": {"id": sep["decision_id"], "sha": sep["decision_sha256"]}}
    env = dict(os.environ, TFAI_WP04_DECISIONS_FIXTURE=json.dumps(fixture, default=str))
    return {"cid": cid, "env": env, "july": july, "aug": aug, "sep": sep, "owner": u["OWNER-A"]}


@pytest.mark.req("YIN-002")
@pytest.mark.req("INT-015")
def test_the_user_confirms_or_declines_an_ai_proposal_in_the_decisions_view(dw):
    out = run_node(dw["env"], "test/decisions.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-3000:]
    cid = dw["cid"]
    states = dict(super_sql("SELECT id::text, state || ':' || coalesce(decided_by_id::text, '') || ':' || "
                            "coalesce(reason, '') FROM tfai_user_decision WHERE company_id = %s", [cid]))
    who = str(dw["owner"].pk)
    assert states[dw["july"]["decision_id"]] == f"CONFIRMED:{who}:", states
    assert states[dw["aug"]["decision_id"]] == f"DECLINED:{who}:Synthetic: still open", states
    assert states[dw["sep"]["decision_id"]].startswith("PENDING:"), states  # stale: refused, still declinable
    marks = super_sql("SELECT slot_start::text, reason FROM tfai_expected_mark WHERE company_id = %s "
                      "AND withdrawn_at IS NULL ORDER BY slot_start", [cid])
    assert marks == [("2026-07-01", 'Account closed <b>"June"</b> & moved'), ("2026-09-01", "Another reason")], marks
    audit = super_sql("SELECT action, detail->>'channel' FROM tfai_audit_event WHERE company_id = %s "
                      "AND action IN ('USER_DECISION_CONFIRMED', 'USER_DECISION_DECLINED') "
                      "AND subject_ref IN (%s, %s) ORDER BY id",
                      [cid, "user_decision:" + dw["july"]["decision_id"], "user_decision:" + dw["aug"]["decision_id"]])
    assert [a for a, _ in audit] == ["USER_DECISION_CONFIRMED", "USER_DECISION_DECLINED"], audit
