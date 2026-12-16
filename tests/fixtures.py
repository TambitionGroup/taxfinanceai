"""Synthetic fixtures (FX-M01). No real data.

B-02 tests create companies/memberships with the superuser (``super_*``)
because the product write path (B-03 functions) is deliberately tested
separately; B-03 tests use the product functions only.

FSD 1.0 FU-35 (D-04, WP-00): an installation has one user, created by
``tfai_bootstrap`` (the session fixture ``bootstrapped``), and every membership
is OWNER. ``tfai_provision_user`` now refuses a second account, so the further
synthetic accounts that the isolation and concurrency suites use are created by
this harness directly (``make_user``), never by a product path: they exercise
the database's company isolation with more than one account as defence in
depth. The R0 labels (``USER-B``, ``CPA-AB``) name synthetic identities, not
roles; ``super_membership`` and ``super_company`` always write OWNER.
"""
import json
import secrets
import uuid
from contextlib import contextmanager

import psycopg
from django.contrib.auth import get_user_model

from .conftest import app_dsn, super_dsn, super_sql, synth_email


def make_user(label, tmp_path):
    """A further synthetic account, created by the harness (see the module note); never through a product path."""
    email = synth_email(f"{label}-{secrets.token_hex(3)}")  # unique per module fixture
    pw = tmp_path / f"{label}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    user = get_user_model().objects.db_manager("operator").create_user(username=email, email=email,
                                                                        password=pw.read_text())
    user.plain_password = pw.read_text()
    return user


def super_company(name, created_by, state="ACTIVE", owner_role="OWNER"):
    """Company plus its creator's membership in ONE transaction (the deferred
    last-Owner backstop rejects an ACTIVE company committed without an Owner).
    ``owner_role`` is kept for the R0 call sites; the row is always OWNER (FU-35)."""
    cid = uuid.uuid4()
    with psycopg.connect(super_dsn()) as conn:
        conn.execute(
            "INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id) VALUES (%s, %s, %s, %s)",
            [cid, name, state, created_by.pk],
        )
        conn.execute(
            "INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
            "VALUES (%s, %s, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR')",
            [cid, created_by.pk],
        )
    return cid


def super_membership(company_id, user, role="OWNER", assurance="COMPANY_CREATOR"):
    """An ACTIVE OWNER membership. ``role`` is kept for the R0 call sites and ignored: FU-35 freezes every membership
    at OWNER (the database refuses any other role)."""
    super_sql(
        "INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
        "VALUES (%s, %s, 'OWNER', 'ACTIVE', %s)",
        [company_id, user.pk, assurance],
    )


@contextmanager
def app_tx(user=None, company=None, raw_user=None, raw_company=None):
    """A runtime-role (tfai_app) transaction with transaction-local context."""
    with psycopg.connect(app_dsn()) as conn:
        with conn.transaction():
            uid = raw_user if raw_user is not None else (str(user.pk) if user is not None else None)
            cid = raw_company if raw_company is not None else (str(company) if company is not None else None)
            if uid is not None:
                conn.execute("SELECT set_config('app.user_id', %s, true)", [uid])
            if cid is not None:
                conn.execute("SELECT set_config('app.company_id', %s, true)", [cid])
            yield conn


def scalar(conn, sql, params=None):
    return conn.execute(sql, params).fetchone()[0]


def add_member(company_id, user):
    """FU-35: a further account's ACTIVE OWNER membership, written by the harness (the R0 fixtures added members
    through the removed invitation path)."""
    super_membership(company_id, user, assurance="INVITE_TOKEN_ONLY")


def _uid(user):
    """A Django user, a b19_world user dict ({"id": ..}) or a bare id."""
    return user["id"] if isinstance(user, dict) else getattr(user, "pk", user)


def set_policy(company_id, actor, providers, categories, max_calls=3, paid_enabled=None, dsn=None):
    """FSD 1.0 FU-35, D-04 item 14: the provider policy is frozen and no product path sets it (the tools are removed;
    the runtime role cannot execute the function). Until WP-07 replaces the mock adapters with the supported hosts, the
    harness writes a policy version through the frozen function, as the runtime role in the actor's context, so the R0
    run guards (policy version, staleness) stay exercised. ``dsn`` selects another instance's superuser URL."""
    payload = {"company_id": str(company_id), "allowed_providers": list(providers),
               "allowed_categories": list(categories), "max_calls_per_task": max_calls}
    if paid_enabled is not None:
        payload["paid_enabled"] = paid_enabled
    with psycopg.connect(dsn or super_dsn()) as c:
        c.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)",
                  [str(_uid(actor)), str(company_id)])
        # R0 ran the tool as the runtime role under company RLS (the version number is per company). The grant exists
        # only inside this transaction: it is revoked again before the commit, so tfai_app never holds it.
        fns = "public.tfai_tool_provider_policy_set(jsonb), public.tfai_tool_provider_policy_get(jsonb)"
        c.execute(f"GRANT EXECUTE ON FUNCTION {fns} TO tfai_app")
        c.execute("SET LOCAL ROLE tfai_app")
        res = c.execute("SELECT public.tfai_tool_provider_policy_set(%s::jsonb)", [json.dumps(payload)]).fetchone()[0]
        c.execute("RESET ROLE")
        c.execute(f"REVOKE EXECUTE ON FUNCTION {fns} FROM tfai_app")
        return res


def revoke_member(company_id, user):
    """FU-35: no product path revokes a membership any more. The harness revokes directly (the R0 history state); the
    membership triggers (confirmation invalidation, last-Owner backstop) run as for the removed function."""
    super_sql("UPDATE tfai_membership SET status = 'REVOKED', revoked_at = now() "
              "WHERE company_id = %s AND user_id = %s AND status = 'ACTIVE'", [company_id, _uid(user)])
