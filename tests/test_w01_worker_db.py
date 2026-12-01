"""DEV-06E Worker, database side: Google sign-in binding (W-04) and upload authorization (W-07).
Synthetic accounts only; the Worker's own behaviour is in tests/test_worker.py."""
import hashlib
import json
import secrets

import psycopg
import pytest

from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import call, code, ok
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


@pytest.mark.tid("T01-01")
def test_w04_signin_binds_a_verified_google_subject_to_a_provisioned_account(wx):
    owner = wx["u"]["OWNER-W"]
    sub = f"google-sub-{secrets.token_hex(6)}"
    first = signin("GOOGLE", sub, owner.email.upper())  # e-mail compared case-insensitively
    assert first["ok"] is True and first["user_id"] == str(owner.pk)
    again = signin("GOOGLE", sub, owner.email)
    assert again["connection_id"] == first["connection_id"]  # one connection per subject
    cred = {"user_id": first["user_id"], "connection_id": first["connection_id"]}
    assert call(cred, "company_list")["ok"] is True  # the cred works through the call contract
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE actor_user_id = %s AND action = 'CONNECTION_OPENED'",
                     [owner.pk])[0][0] == 1


@pytest.mark.tid("T01-01")
def test_w04_signin_refuses_unknown_conflicting_revoked_inactive_and_other_providers(wx):
    other, idle = wx["u"]["OTHER-W"], wx["u"]["IDLE-W"]
    assert signin("GOOGLE", "s-unknown", "nobody@synthetic.invalid")["code"] == "E-SIGNIN-UNKNOWN"
    sub = f"google-sub-{secrets.token_hex(6)}"
    bound = signin("GOOGLE", sub, other.email)
    assert bound["ok"]
    assert signin("GOOGLE", f"{sub}-x", other.email)["code"] == "E-SIGNIN-CONFLICT"  # one Google identity per account
    super_sql("UPDATE tfai_connection SET revoked_at = now() WHERE id = %s", [bound["connection_id"]])
    assert signin("GOOGLE", sub, other.email)["code"] == "E-SIGNIN-REVOKED"
    super_sql("UPDATE auth_user SET is_active = false WHERE id = %s", [idle.pk])
    assert signin("GOOGLE", "s-idle", idle.email)["code"] == "E-SIGNIN-UNKNOWN"
    assert signin("TEST", "s-test", other.email)["code"] == "E-SIGNIN-PROVIDER"  # TEST connections are fixtures only
    assert signin("GOOGLE", "", other.email)["code"] == "E-SIGNIN-PROVIDER"
    assert not super_sql("SELECT 1 FROM tfai_connection WHERE user_id = %s AND provider = 'GOOGLE' AND revoked_at IS NULL",
                         [idle.pk])


@pytest.mark.tid("T01-01")
def test_w04_the_runtime_role_cannot_write_connections_directly(wx):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        with psycopg.connect(app_dsn(), autocommit=True) as conn:
            conn.execute("INSERT INTO tfai_connection (user_id, provider, subject_sha256) VALUES (%s, 'GOOGLE', %s)",
                         [wx["u"]["OWNER-W"].pk, "0" * 64])


@pytest.mark.tid("T05-09")
def test_w07_upload_authorization_needs_membership_and_is_audited(wx):
    owner, other = wx["u"]["OWNER-W"], wx["u"]["OTHER-W"]
    r = ok(owner, "source_upload_authorize", company_id=wx["A"])
    assert r["company_id"] == str(wx["A"]) and r["max_size_bytes"] == 20 * 1024 * 1024
    assert code(other, "source_upload_authorize", company_id=wx["A"]) == "E-NOT-FOUND"
    acts = [x[0] for x in super_sql("SELECT action FROM tfai_audit_event WHERE company_id = %s ORDER BY id", [wx["A"]])]
    assert "SOURCE_UPLOAD_AUTHORIZED" in acts
    assert super_sql("SELECT quarantine_allowed, read_only FROM tfai_tool WHERE name = 'source_upload_authorize'") == \
        [(True, False)]
    assert json.dumps(r)  # plain JSON result
