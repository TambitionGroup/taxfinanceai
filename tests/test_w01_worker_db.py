"""DEV-06E Worker, database side: Google sign-in (W-04) as amended by H-2 §9 H-05: the Owner binds a subject with
the Operator CLI (tfai_identity_bind); sign-in only finds it. Upload authorization (W-07) is retired by H-2 §12.
Synthetic accounts only; the Worker's own behaviour is in tests/test_worker.py."""
import hashlib
import secrets

from django.core.management import CommandError, call_command

import psycopg
import pytest

from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import call
from .test_b03_membership import create_self, grant


def signin(provider, subject, email):
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute("SELECT tfai_api_signin(%s, %s, %s)",
                            [provider, hashlib.sha256(subject.encode()).hexdigest(), email]).fetchone()[0]


@pytest.fixture(scope="module")
def wx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_w01")
    u = {k: make_user(k, tmp) for k in ("OWNER-W", "OTHER-W", "IDLE-W")}
    grant(u["OWNER-W"], "COMPANY_CREATE")
    return {"u": u, "A": create_self(u["OWNER-W"], "CO-W Worker Synthetic")}


def bind(email, sub):
    call_command("tfai_identity_bind", email=email, sub=sub)


@pytest.mark.tid("T01-01")
def test_w04_signin_finds_the_subject_the_owner_bound(wx):
    owner = wx["u"]["OWNER-W"]
    sub = f"google-sub-{secrets.token_hex(6)}"
    assert signin("GOOGLE", sub, owner.email)["code"] == "E-SIGNIN-UNBOUND"  # never bound by e-mail at sign-in
    bind(owner.email.upper(), sub)  # e-mail compared case-insensitively
    first = signin("GOOGLE", sub, "someone-else@synthetic.invalid")  # the subject is the key, not the e-mail
    assert first["ok"] is True and first["user_id"] == str(owner.pk)
    again = signin("GOOGLE", sub, owner.email)
    assert again["connection_id"] == first["connection_id"]  # one connection per subject
    cred = {"user_id": first["user_id"], "connection_id": first["connection_id"]}
    assert call(cred, "company_list")["ok"] is True  # the cred works through the call contract
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE subject_ref = %s AND action = 'IDENTITY_BOUND'",
                     [f"connection:{first['connection_id']}"])[0][0] == 1


@pytest.mark.tid("T01-01")
def test_w04_signin_refuses_unknown_conflicting_revoked_inactive_and_other_providers(wx):
    other, idle = wx["u"]["OTHER-W"], wx["u"]["IDLE-W"]
    assert signin("GOOGLE", "s-unknown", "nobody@synthetic.invalid")["code"] == "E-SIGNIN-UNBOUND"
    sub = f"google-sub-{secrets.token_hex(6)}"
    bind(other.email, sub)
    bound = signin("GOOGLE", sub, other.email)
    assert bound["ok"]
    with pytest.raises(CommandError, match="E-SIGNIN-CONFLICT"):  # one Google identity per account
        bind(other.email, f"{sub}-x")
    with pytest.raises(CommandError, match="E-IDENTITY-TAKEN"):  # one account per Google identity
        bind(idle.email, sub)
    super_sql("UPDATE tfai_connection SET revoked_at = now() WHERE id = %s", [bound["connection_id"]])
    assert signin("GOOGLE", sub, other.email)["code"] == "E-SIGNIN-REVOKED"
    bind(idle.email, "s-idle")
    super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [idle.pk])
    assert signin("GOOGLE", "s-idle", idle.email)["code"] == "E-SIGNIN-UNKNOWN"
    with pytest.raises(CommandError, match="E-USER-NOT-FOUND"):  # an inactive account gets no new binding
        bind(idle.email, "s-idle-2")
    assert signin("TEST", "s-test", other.email)["code"] == "E-SIGNIN-PROVIDER"  # TEST connections are fixtures only
    assert signin("GOOGLE", "", other.email)["code"] == "E-SIGNIN-PROVIDER"
    assert super_sql("SELECT count(*) FROM tfai_connection WHERE user_id = %s AND provider = 'GOOGLE'", [idle.pk]) == [(1,)]


@pytest.mark.tid("T01-01")
def test_w04_the_runtime_role_cannot_write_connections_directly(wx):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        with psycopg.connect(app_dsn(), autocommit=True) as conn:
            conn.execute("INSERT INTO tfai_connection (user_id, provider, subject_sha256) VALUES (%s, 'GOOGLE', %s)",
                         [wx["u"]["OWNER-W"].pk, "0" * 64])


