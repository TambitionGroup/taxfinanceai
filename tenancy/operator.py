"""Operator CLI helpers. The Operator is a technical CLI identity, not a
business role and not a web account (FC-01.01, FC-01.09)."""
from django.core.management.base import CommandError
from django.db import connections

OPERATOR_ALIAS = "operator"
OPERATOR_DB_ROLE = "tfai_migrator"


def operator_alias():
    if OPERATOR_ALIAS not in connections.databases:
        raise CommandError(
            "E-OPERATOR-DB: Operator commands require TFAI_OPERATOR_DB_USER/TFAI_OPERATOR_DB_PASSWORD (tfai_migrator)."
        )
    with connections[OPERATOR_ALIAS].cursor() as cur:
        cur.execute("SELECT current_user")
        (role,) = cur.fetchone()
    if role != OPERATOR_DB_ROLE:
        raise CommandError(f"E-OPERATOR-DB: connected as {role!r}, expected {OPERATOR_DB_ROLE!r}.")
    return OPERATOR_ALIAS


def read_password_file(path):
    with open(path, encoding="utf-8") as fh:
        value = fh.read().strip()
    if not value:
        raise CommandError("E-PASSWORD-EMPTY")
    return value


def operator_audit(alias, action, subject_ref, detail_json="{}"):
    """Instance-level OPERATOR audit event (company NULL), permitted by RLS for tfai_migrator."""
    with connections[alias].cursor() as cur:
        cur.execute(
            "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)"
            " VALUES (NULL, NULL, 'OPERATOR', %s, %s, %s::jsonb)",
            [action, subject_ref, detail_json],
        )


def writer_guard(alias):
    """Operator CLI writers (B-11A, I-14): inside the write transaction, hold the shared backup lock
    and refuse while the instance is in MAINTENANCE."""
    with connections[alias].cursor() as cur:
        cur.execute("SELECT pg_advisory_xact_lock_shared(tfai_backup_lock_key())")
        cur.execute("SELECT mode FROM tfai_instance WHERE id = 1")
        row = cur.fetchone()
    if row and row[0] == "MAINTENANCE":
        raise CommandError("E-MAINTENANCE")
