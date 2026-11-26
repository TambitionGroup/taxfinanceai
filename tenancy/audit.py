"""Append-only audit writes from the runtime role.

Plain INSERT without RETURNING: instance-level DENY rows (company NULL) are
deliberately not readable by the runtime role (RLS), so RETURNING would fail.
"""
import json

from django.db import DatabaseError, connection, transaction


def record(*, actor_user_id, action, subject_ref, company_id=None, detail=None):
    with connection.cursor() as cur:
        cur.execute(
            "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)"
            " VALUES (%s, %s, 'USER', %s, %s, %s::jsonb)",
            [company_id, actor_user_id, action, subject_ref[:200], json.dumps(detail or {})],
        )


def deny(request, *, action, subject_ref, code):
    """FSD §9.1: a synchronous refusal changes no business state and leaves a DENY event.

    Called after the refused operation's savepoint has rolled back, inside the request
    transaction. Bound to the authenticated actor and the validated context company; if the
    company context is no longer valid (authority lost during the request), the event is
    recorded at instance level (company NULL) with the company in the detail.
    """
    detail = {"code": code[:48], "path": request.path[:150], "method": request.method}
    tenant = getattr(request, "tenant", None)
    company_id = tenant.company_id if tenant is not None else None
    try:
        with transaction.atomic():
            record(actor_user_id=request.user.pk, action=action, subject_ref=subject_ref, company_id=company_id,
                   detail=detail)
    except DatabaseError:
        if company_id is None:
            raise
        record(actor_user_id=request.user.pk, action=action, subject_ref=subject_ref,
               detail=dict(detail, company=str(company_id)))
