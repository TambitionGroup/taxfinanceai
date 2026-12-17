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


def lock_accounts(alias):
    """FSD 1.0 FU-35: the account table is locked against concurrent writers for the rest of the transaction, so two
    Operator commands cannot both see an empty installation and each create its one user."""
    with connections[alias].cursor() as cur:
        cur.execute("LOCK TABLE auth_user IN SHARE ROW EXCLUSIVE MODE")


# H-2 §9 H-05: Operator CLI e-mail addresses are validated before any lookup or write
_EMAIL_LOCAL = set("abcdefghijklmnopqrstuvwxyz0123456789.!#$%&'*+/=?^_`{|}~-")


def normalized_email(raw):
    """Lower-cased, trimmed address; CommandError E-INPUT-EMAIL unless it is a plain addr-spec
    (local part of printable ASCII atoms, a dotted domain of LDH labels; no spaces, quotes or comments)."""
    email = (raw or "").strip().lower()
    local, at, domain = email.rpartition("@")
    labels = domain.split(".")
    ok = (at == "@" and 0 < len(local) <= 64 and len(email) <= 254 and set(local) <= _EMAIL_LOCAL
          and not local.startswith(".") and not local.endswith(".") and ".." not in local and len(labels) >= 2
          and all(0 < len(lb) <= 63 and lb[0] != "-" and lb[-1] != "-"
                  and all(c.isascii() and (c.isalnum() or c == "-") for c in lb) for lb in labels))
    if not ok:
        raise CommandError("E-INPUT-EMAIL")
    return email


def op_result(alias, run):
    """Run ``run(cursor)`` (one literal Operator statement) in a transaction; a TFA01 refusal becomes a
    CommandError carrying its code. Returns the first column of the first row."""
    from django.db import DatabaseError, transaction

    from tenancy.errors import from_db_error

    try:
        with transaction.atomic(using=alias):
            with connections[alias].cursor() as cur:
                run(cur)
                row = cur.fetchone()
    except DatabaseError as exc:
        err = from_db_error(exc)
        if err is None:
            raise
        raise CommandError(err.code) from exc
    val = row[0] if row else None
    if isinstance(val, str) and val[:1] in "{[":
        import json

        val = json.loads(val)  # Django's psycopg loader hands jsonb over as text
    return val
