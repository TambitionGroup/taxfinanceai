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
    clean = {k: (str(v) if not isinstance(v, (int, float, bool, list, dict, type(None))) else v) for k, v in inp.items()}
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                            [tool, json.dumps(cred), json.dumps(clean)]).fetchone()[0]


def ok(who, tool, **inp):
    res = call(who, tool, **inp)
    assert res.get("ok") is True, (tool, res)
    return res


def code(who, tool, **inp):
    res = call(who, tool, **inp)
    assert res.get("ok") is False, (tool, res)
    return res["code"]
