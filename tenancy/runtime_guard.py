"""Runtime configuration guard (C-03; FSD 0.3 FC-10.09; QA-S01-004).

Invoked **explicitly** at every runtime entry point (``tfai_site/wsgi.py`` at
application load and the ``runserver`` override). It is deliberately not a
registered system check: Operator CLI commands legitimately run with the
operator database variables, and a registered check would either block them
or be silently skipped by commands that do not run checks.

- ``tfai.E003``: operator database variables are present in the web process.
- ``tfai.E004``: the runtime connects as a role that is superuser, BYPASSRLS,
  owns objects in the database, or is (or inherits) ``tfai_migrator`` or
  ``tfai_svc``.
- ``tfai.E005``-``tfai.E007`` (blob store) are retired by H-2 §12: originals are kept in the Owner's
  Google Drive, not on this host; custody is observed by the Owner-run sweep.
"""
import os

from django.conf import settings
from django.core.checks import Error
from django.core.exceptions import ImproperlyConfigured
from django.db import connections

OPERATOR_VARS = ("TFAI_OPERATOR_DB_USER", "TFAI_OPERATOR_DB_PASSWORD", "TFAI_BACKUP_DB_URL")
PRIVILEGED_ROLES = ("tfai_migrator", "tfai_svc")

_ROLE_SQL = """
SELECT r.rolname, r.rolsuper, r.rolbypassrls,
       EXISTS (SELECT 1 FROM pg_catalog.pg_class c WHERE c.relowner = r.oid)
         OR EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.proowner = r.oid)
         OR EXISTS (SELECT 1 FROM pg_catalog.pg_namespace n WHERE n.nspowner = r.oid)
         OR EXISTS (SELECT 1 FROM pg_catalog.pg_database d
                     WHERE d.datdba = r.oid AND d.datname = pg_catalog.current_database()),
       ARRAY(SELECT b.rolname FROM pg_catalog.pg_roles b
              WHERE b.rolname = ANY(%s) AND pg_catalog.pg_has_role(r.oid, b.oid, 'MEMBER')
              ORDER BY b.rolname)
  FROM pg_catalog.pg_roles r
 WHERE r.rolname = current_user
"""


def operator_env_errors():
    present = [v for v in OPERATOR_VARS if v in os.environ]
    if present or "operator" in settings.DATABASES:
        return [Error(
            f"Operator database variables {present or ['operator alias']} are present in the web process.",
            hint="Run the web process with .env.app only; Operator commands use .env.operator in a separate process.",
            id="tfai.E003",
        )]
    return []


def privileged_role_errors(using="default"):
    with connections[using].cursor() as cur:
        cur.execute(_ROLE_SQL, [list(PRIVILEGED_ROLES)])
        name, is_super, bypass, owns, member_of = cur.fetchone()
    reasons = []
    if is_super:
        reasons.append("superuser")
    if bypass:
        reasons.append("BYPASSRLS")
    if owns:
        reasons.append("owns database objects")
    if member_of:
        reasons.append("member of " + ", ".join(member_of))
    if reasons:
        return [Error(
            f"Runtime database role {name!r} is privileged: {'; '.join(reasons)}.",
            hint="The web process must connect as tfai_app (NOSUPERUSER, NOBYPASSRLS, owns nothing).",
            id="tfai.E004",
        )]
    return []


def runtime_checks():
    errors = operator_env_errors()
    errors.extend(privileged_role_errors())
    return errors


def enforce_runtime_guard():
    """Refuse to start a runtime entry point; raises ImproperlyConfigured."""
    errors = runtime_checks()
    if errors:
        raise ImproperlyConfigured(
            "Runtime start refused: " + " ".join(f"[{e.id}] {e.msg} {e.hint}" for e in errors)
        )
