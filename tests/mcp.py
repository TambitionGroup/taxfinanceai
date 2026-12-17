"""Test client for the Architecture H-1 call contract: what the MCP Worker does, without the Worker.

``connect(user)`` creates a verified connection (as the Worker's OAuth step would); ``call``
runs exactly one statement ``SELECT tfai_api_call(tool, cred, input)`` as tfai_app in its own
transaction, like the Worker's Neon HTTP call.
"""
import hashlib
import json
import secrets

import psycopg

from .conftest import app_dsn, super_sql


def connect(user):
    sub = hashlib.sha256(f"test:{user.pk}:{secrets.token_hex(8)}".encode()).hexdigest()
    cid = super_sql("INSERT INTO tfai_connection (user_id, provider, subject_sha256) VALUES (%s, 'TEST', %s) "
                    "RETURNING id", [user.pk, sub])[0][0]
    return {"user_id": str(user.pk), "connection_id": str(cid)}


_CREDS = {}


def cred_of(user):
    if user.pk not in _CREDS:
        _CREDS[user.pk] = connect(user)
    return _CREDS[user.pk]


def call(who, tool, **inp):
    """``who`` is a user (a cached connection is used) or a cred dict."""
    cred = who if isinstance(who, dict) else cred_of(who)
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                            [tool, json.dumps(cred), json.dumps(inp, default=str)]).fetchone()[0]


def ok(who, tool, **inp):
    res = call(who, tool, **inp)
    assert res.get("ok") is True, (tool, res)
    return res


def code(who, tool, **inp):
    res = call(who, tool, **inp)
    assert res.get("ok") is False, (tool, res)
    return res["code"]


def confirm_pending(who_ok, who, res, company_id):
    """The user's confirmation of the pending settings version a settings tool returned (FC-01.10 after WP-01)."""
    pend = (res or {}).get("settings") or {}
    if pend.get("state") != "PENDING_CONFIRMATION":
        return res
    conf = who_ok(who, "settings_confirm", company_id=company_id, version_no=pend["version_no"],
                  content_sha256=pend["content_sha256"])
    return dict(res, confirmed=conf, **{k: v for k, v in conf["applied"].items() if k not in res})


def settle(who, tool, **inp):
    """A settings tool (profile_set, account_register, ledger_designate, settings_submit) followed by the user's
    confirmation of the version it submitted: the R0 call sites keep their one-step meaning. Against an R0 instance
    (no settings versions) it is ``ok``."""
    return confirm_pending(ok, who, ok(who, tool, **inp), inp["company_id"])
