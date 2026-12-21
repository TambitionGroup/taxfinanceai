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


def _seed_chart(who, cid, csv, accounts):
    """A synthetic chart of accounts of a company, through the product path (see tests.coa_seed). A refusal is left to
    the call that needed the chart."""
    from . import coa_seed, h2
    from django.contrib.auth import get_user_model
    user = who
    if isinstance(who, dict):
        user = get_user_model().objects.db_manager("operator").get(pk=int(who["user_id"]))
    try:
        src = h2.verify(user, cid, csv, coa_seed.name(), media="text/csv", kind="LEDGER_SNAPSHOT")
    except AssertionError:
        return
    if src.get("ok"):
        res = _call(who, "ledger_report_import", company_id=cid, source_id=src["source_id"], kind="CHART_OF_ACCOUNTS",
                    columns=coa_seed.COLS)
        if res.get("ok") is True:
            coa_seed.seeded(super_sql, cid, accounts)


def call(who, tool, **inp):
    """``who`` is a user (a cached connection is used) or a cred dict. A company's first call of a tool that names
    accounts brings the synthetic chart of accounts first (tests.coa_seed, R1B-REV-005)."""
    from . import coa_seed
    chart = coa_seed.plan(tool, inp, super_sql)
    if chart:
        _seed_chart(who, str(inp["company_id"]), *chart)
    return _call(who, tool, **inp)


def _call(who, tool, **inp):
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


_WEBS = {}


def web_call(user, tool, **inp):
    """A tool call through the web channel, as the Worker sends it (``tfai_web_call``: the user's web session and the
    installation binding): the user's own act in the web app (R1A2-REV-002), e.g. ``figure_attest`` (R1A2-REV-007).
    One synthetic Google identity is bound per user and one session opened; a lost session is opened again."""
    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    res = None
    for attempt in (0, 1):
        if user.pk not in _WEBS or attempt:
            sub = _WEBS.get(user.pk, {}).get("sub")
            if sub is None:
                sub = f"google-test-{secrets.token_hex(6)}"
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
            _WEBS[user.pk] = {"sub": sub, "binding": binding, "token": sha(token)}
        w = _WEBS[user.pk]
        with psycopg.connect(app_dsn(), autocommit=True) as conn:
            res = conn.execute("SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)",
                               [w["binding"], w["token"], tool, json.dumps(inp, default=str)]).fetchone()[0]
        if res.get("code") not in ("E-WEB-SESSION", "E-BINDING-MISMATCH"):
            return res
    return res


def decide(user, tool, **inp):
    """R1B-REV-012: a decision reserved to the user. Called over MCP (the AI host), the tool only proposes: it answers
    AWAITING_USER_CONFIRMATION with a pending decision (a dry run, nothing changed). The user then confirms that
    decision in the web app, view Decisions (``decision_confirm`` on the web channel), which runs the tool. A refusal
    of the proposal comes back as it is. MCP success alone is never the user's confirmation."""
    res = call(user, tool, **inp)
    if res.get("ok") is True and res.get("outcome") == "AWAITING_USER_CONFIRMATION":
        res = web_call(user, "decision_confirm", company_id=inp["company_id"], decision_id=res["decision_id"],
                       decision_sha256=res["decision_sha256"])
        if res.get("ok") is True:  # the tool's own result (decision_confirm adds the decision id and CONFIRMED)
            assert res.pop("decision") == "CONFIRMED" and res.pop("decision_id"), res
    return res


def dok(user, tool, **inp):
    res = decide(user, tool, **inp)
    assert res.get("ok") is True, (tool, res)
    return res


def attest_figure(user, company_id, line_id, reason="Synthetic: the user checked the figure against its evidence"):
    """The user attests an entered figure (ENTERED@1) in the web Trace view (R1A2-REV-007, WP-03 D-46)."""
    ch = ok(user, "figure_trace", company_id=company_id, line_id=line_id)["trace"]
    res = web_call(user, "figure_attest", company_id=company_id, line_id=line_id, trace_id=ch["trace_id"],
                   value_minor=ch["value_minor"], currency=ch["currency"], reason=reason)
    assert res.get("ok") is True, res
    return res
