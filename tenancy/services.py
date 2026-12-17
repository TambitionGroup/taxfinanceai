"""B-03 application services. Every write goes through a database function
that re-checks authority; this layer validates input and records DENY audit
events that must survive the rolled-back attempt.

FSD 1.0 FU-35 (D-04): client-company creation, invitations and membership
changes were removed; company creation always makes the user its Owner."""
from django.db import DatabaseError, connection, transaction

from . import audit
from .errors import DomainError, from_db_error


def _call(sql, params):
    try:
        with transaction.atomic():  # savepoint: a failed call leaves the request transaction usable
            with connection.cursor() as cur:
                cur.execute(sql, params)
                row = cur.fetchone()
                return row[0] if row else None
    except DatabaseError as exc:
        err = from_db_error(exc)
        if err is None:
            raise
        raise err from None


def _guarded(actor_id, action, subject, company_id, fn):
    try:
        return fn()
    except DomainError as err:
        audit.record(
            actor_user_id=actor_id, action=f"DENY_{action}", subject_ref=subject,
            company_id=company_id, detail={"code": err.code},
        )
        raise


def create_company(actor_id, legal_name):
    return _guarded(actor_id, "CREATE_COMPANY", "company:new", None,
                    lambda: _call("SELECT public.tfai_create_company(%s)", [legal_name]))
