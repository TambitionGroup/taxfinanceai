"""Transaction-local database context (FC-01.08)."""
from dataclasses import dataclass
from uuid import UUID

from django.db import connection

USER_KEY = "app.user_id"
COMPANY_KEY = "app.company_id"


def set_local(key, value):
    """set_config(..., is_local => true): the value disappears at COMMIT/ROLLBACK."""
    if not connection.in_atomic_block:
        raise RuntimeError("tenant context may only be set inside a transaction")
    with connection.cursor() as cur:
        cur.execute("SELECT set_config(%s, %s, true)", [key, value])


def clear_local():
    set_local(USER_KEY, "")
    set_local(COMPANY_KEY, "")


@dataclass(frozen=True)
class TenantContext:
    company_id: UUID
    company_name: str
    workspace_state: str
    role: str
    membership_id: int
