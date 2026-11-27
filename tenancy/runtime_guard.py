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
- ``tfai.E005``: the blob store (``TFAI_BLOB_ROOT``, symlinks resolved) and a web-served
  root overlap in either direction (S02R-04).
- ``tfai.E006``: the blob store is missing, not a directory or not writable (S02R-04).
- ``tfai.E007``: a registered blob is missing (``BLOB_MISSING``) or differs from its hash
  (``BLOB_MISMATCH``) (B-19, FC-10.04). ``TFAI_STARTUP_BLOB_CHECK=0`` skips it only where the blob
  store is not on this host (the test database registers blobs as the MCP Worker's store holds them).
"""
import os
from pathlib import Path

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


def _web_roots():
    from django.apps import apps

    roots = [getattr(settings, "STATIC_ROOT", None), getattr(settings, "MEDIA_ROOT", None)]
    roots += list(getattr(settings, "STATICFILES_DIRS", []))
    roots += [Path(a.path) / "static" for a in apps.get_app_configs()]
    return [Path(os.path.realpath(r)) for r in roots if r]


def blob_root_errors():
    blob = Path(os.path.realpath(settings.TFAI_BLOB_ROOT))
    overlap = [str(r) for r in _web_roots() if blob == r or r in blob.parents or blob in r.parents]
    if overlap:
        return [Error(f"TFAI_BLOB_ROOT {blob} overlaps a web-served root {overlap}.",
                      hint="Use a dedicated volume outside the application tree (e.g. /app/var/blobs).",
                      id="tfai.E005")]
    if not blob.is_dir() or not os.access(blob, os.W_OK | os.X_OK):
        return [Error(f"TFAI_BLOB_ROOT {blob} is missing, not a directory or not writable.",
                      hint="Provision the protected blob volume before starting the runtime.", id="tfai.E006")]
    return []


def runtime_checks():
    errors = operator_env_errors()
    errors.extend(privileged_role_errors())
    errors.extend(blob_root_errors())
    if not errors and os.environ.get("TFAI_STARTUP_BLOB_CHECK", "1") != "0":
        from operations.integrity import blob_integrity_errors

        errors.extend(blob_integrity_errors())
    return errors


def enforce_runtime_guard():
    """Refuse to start a runtime entry point; raises ImproperlyConfigured."""
    errors = runtime_checks()
    if errors:
        raise ImproperlyConfigured(
            "Runtime start refused: " + " ".join(f"[{e.id}] {e.msg} {e.hint}" for e in errors)
        )
