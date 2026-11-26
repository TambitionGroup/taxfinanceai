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
        """FSD 0.3 §9.1 status classes."""
        if self.code == "E-NOT-FOUND":
            return 404
        if self.code.startswith("E-AUTH") or self.code == "E-WS-PENDING":
            return 403
        if self.code in ("E-VER-STALE", "E-CONFLICT"):
            return 409
        if self.code in ("E-FMT-SIZE", "E-STATE-TRANSITION", "E-IMMUTABLE", "E-CURRENCY", "E-CURRENCY-MIX",
                         "E-AMT-PRECISION", "E-AMT-RANGE") or (self.code.startswith("E-INPUT-")
                                                               and self.code not in ("E-INPUT-NOCHANGE",)):
            return 422
        if self.code == "E-BLOB-INTEGRITY":
            return 500
        return 400


def from_db_error(exc):
    """Map a database function error (SQLSTATE TFA01) to DomainError, else None.

    A row-level security WITH CHECK violation (42501 "new row violates row-level security
    policy") means the request's authority no longer holds at write time (membership revoked
    or role changed after the request's check): a controlled E-AUTH-ROLE refusal (S02R-05).
    Other privilege errors stay unmapped (they indicate a defect, not a refusal).
    """
    cause = exc.__cause__ if isinstance(exc, DatabaseError) else exc
    if getattr(cause, "sqlstate", None) == TFAI_SQLSTATE:
        return DomainError(cause.diag.message_primary)
    if getattr(cause, "sqlstate", None) == "42501" and "row-level security policy" in (
            getattr(cause.diag, "message_primary", "") or ""):
        return DomainError("E-AUTH-ROLE")
    return None
