"""Domain errors. Codes match the FSD (E-*)."""
from django.db import DatabaseError

TFAI_SQLSTATE = "TFA01"


class DomainError(Exception):
    def __init__(self, code, detail=""):
        super().__init__(code)
        self.code = code
        self.detail = detail

    @property
    def http_status(self):
        if self.code == "E-NOT-FOUND":
            return 404
        if self.code.startswith("E-AUTH") or self.code == "E-WS-PENDING":
            return 403
        return 400


def from_db_error(exc):
    """Map a database function error (SQLSTATE TFA01) to DomainError, else None."""
    cause = exc.__cause__ if isinstance(exc, DatabaseError) else exc
    if getattr(cause, "sqlstate", None) == TFAI_SQLSTATE:
        return DomainError(cause.diag.message_primary)
    return None
