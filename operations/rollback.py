"""H-2 §9 H-02 rollback reconciliation (Operator, run by the Owner on the target branch in maintenance).

Reads the abandoned branch (read-only) after the branch point: (a) company writes and membership changes and
(b) instance-level authorization, security and configuration changes from its audit, and the revocations it
holds (connections revoked, accounts deactivated) even where no audit event names them. Revocations are
re-applied on the target at once (current effective authorization before any company reopens); every item is
recorded by ``tfai_op_rollback_record``, which quarantines each company with an (a) item and keeps the instance
in maintenance while any (b) item is open. Nothing is read from the abandoned branch but these rows; its
connection string is never stored (only the Owner's label)."""
import datetime
import json
import uuid

import psycopg
from django.core.management.base import CommandError
from django.db import DatabaseError, connections, transaction

from tenancy.errors import from_db_error


def read_abandoned(url, since_audit_id):
    with psycopg.connect(url, autocommit=True) as a:
        a.execute("SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY")
        point = a.execute("SELECT at FROM tfai_audit_event WHERE id = %s", [since_audit_id]).fetchone()
        if point is None:
            raise CommandError("E-ROLLBACK-INPUT: the branch-point audit id is not on the abandoned branch")
        events = a.execute("SELECT id, company_id, action, subject_ref, at, detail FROM tfai_audit_event "
                           "WHERE id > %s ORDER BY id", [since_audit_id]).fetchall()
        revoked = a.execute("SELECT id, revoked_at FROM tfai_connection WHERE revoked_at IS NOT NULL").fetchall()
        inactive = a.execute("SELECT id, username FROM auth_user WHERE NOT is_active").fetchall()
    return point[0], events, revoked, inactive


def _iso(v):
    return v.isoformat() if isinstance(v, (datetime.datetime, datetime.date)) else v


def inventory(alias, url, since_audit_id, label, recorded_by):
    point, events, revoked, inactive = read_abandoned(url, since_audit_id)
    items = []
    for eid, cid, action, subject, at, detail in events:
        if action.startswith("DENY"):
            continue  # refused attempts changed nothing
        items.append({"source_audit_id": eid, "company_id": str(cid) if cid else None, "action": action,
                      "subject_ref": subject, "at": _iso(at),
                      "detail": detail if isinstance(detail, dict) else json.loads(detail or "{}")})
    rollback_id = str(uuid.uuid4())
    try:
        with transaction.atomic(using=alias):
            with connections[alias].cursor() as cur:
                for conn_id, revoked_at in revoked:
                    cur.execute("UPDATE tfai_connection SET revoked_at = %s WHERE id = %s AND revoked_at IS NULL",
                                [revoked_at, conn_id])
                    if cur.rowcount:
                        items.append({"action": "AUTH_CONNECTION_REVOKED", "subject_ref": f"connection:{conn_id}",
                                      "reason": "AUTH_REAPPLY", "disposition": "REAPPLIED", "detail": {}})
                for user_id, username in inactive:
                    cur.execute("SELECT is_active FROM auth_user WHERE id = %s AND username = %s", [user_id, username])
                    row = cur.fetchone()
                    if not row or not row[0]:
                        continue
                    item = {"action": "AUTH_ACCOUNT_DEACTIVATED", "subject_ref": f"user:{user_id}", "detail": {}}
                    try:
                        with transaction.atomic(using=alias):
                            cur.execute("SELECT tfai_op_set_account_active(%s, false)", [user_id])
                        item.update(reason="AUTH_REAPPLY", disposition="REAPPLIED")
                    except DatabaseError as exc:
                        err = from_db_error(exc)
                        if err is None:
                            raise
                        item["reason"] = f"REAPPLY_REFUSED:{err.code}"[:64]  # stays open for the Owner
                    items.append(item)
                cur.execute("SELECT tfai_op_rollback_record(%s::jsonb)", [json.dumps({
                    "rollback_id": rollback_id, "since_audit_id": since_audit_id, "branch_point_at": _iso(point),
                    "abandoned_label": label, "recorded_by": recorded_by, "items": items}, default=str)])
                res = cur.fetchone()[0]
                cur.execute("SELECT tfai_op_dcr_exhaust()")
    except DatabaseError as exc:
        err = from_db_error(exc)
        if err is None:
            raise
        raise CommandError(err.code) from exc
    return json.loads(res) if isinstance(res, str) else res
