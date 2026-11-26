"""Synthetic fixtures (FX-M01). No real data.

Users are created through the real Operator CLI path. B-02 tests create
companies/memberships with the superuser (``super_*``) because the product
write path (B-03 functions) is deliberately tested separately; B-03 tests use
the product functions only.
"""
import secrets
import uuid
from contextlib import contextmanager

import psycopg
from django.contrib.auth import get_user_model
from django.core.management import call_command

from .conftest import app_dsn, super_dsn, super_sql, synth_email


def make_user(label, tmp_path):
    email = synth_email(f"{label}-{secrets.token_hex(3)}")  # unique per module fixture
    pw = tmp_path / f"{label}.pw"
    pw.write_text(secrets.token_urlsafe(18))
    call_command("tfai_provision_user", email=email, password_file=str(pw))
    user = get_user_model().objects.using("operator").get(username=email)
    user.plain_password = pw.read_text()
    return user


def super_company(name, created_by, state="ACTIVE", owner_role="OWNER"):
    """Company plus its creator's membership in ONE transaction (the deferred
    last-Owner backstop rejects an ACTIVE company committed without an Owner)."""
    cid = uuid.uuid4()
    with psycopg.connect(super_dsn()) as conn:
        conn.execute(
            "INSERT INTO tfai_company (id, legal_name, workspace_state, created_by_id) VALUES (%s, %s, %s, %s)",
            [cid, name, state, created_by.pk],
        )
        conn.execute(
            "INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
            "VALUES (%s, %s, %s, 'ACTIVE', 'COMPANY_CREATOR')",
            [cid, created_by.pk, owner_role],
        )
    return cid


def super_membership(company_id, user, role, assurance="COMPANY_CREATOR"):
    super_sql(
        "INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) VALUES (%s, %s, %s, 'ACTIVE', %s)",
        [company_id, user.pk, role, assurance],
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
