"""Append-only audit writes from the runtime role.

Plain INSERT without RETURNING: instance-level DENY rows (company NULL) are
deliberately not readable by the runtime role (RLS), so RETURNING would fail.
"""
import json

from django.db import connection


def record(*, actor_user_id, action, subject_ref, company_id=None, detail=None):
    with connection.cursor() as cur:
        cur.execute(
            "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)"
            " VALUES (%s, %s, 'USER', %s, %s, %s::jsonb)",
            [company_id, actor_user_id, action, subject_ref[:200], json.dumps(detail or {})],
        )
