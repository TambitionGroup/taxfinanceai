"""B-03 application services. Every write goes through a database function
that re-checks authority; this layer validates input, generates tokens and
records DENY audit events that must survive the rolled-back attempt."""
import hashlib
import secrets

from django.db import DatabaseError, connection, transaction

from . import audit
from .errors import DomainError, from_db_error
from .models import ROLES

DEFAULT_TTL_HOURS = 168
MEMBERSHIP_ACTIONS = ("REVOKE", "CHANGE_ROLE")


def new_token():
    """256-bit one-use token; only its SHA-256 is ever stored."""
    token = secrets.token_urlsafe(32)
    return token, token_hash(token)


def token_hash(token):
    return hashlib.sha256(token.strip().encode("utf-8")).hexdigest()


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


def validate_role(role):
    if role not in ROLES:
        raise DomainError("E-ROLE-INVALID")
    return role


def create_company(actor_id, legal_name):
    return _guarded(actor_id, "CREATE_COMPANY", "company:new", None,
                    lambda: _call("SELECT public.tfai_create_company(%s)", [legal_name]))


def create_client_company(actor_id, legal_name, owner_email, ttl_hours=DEFAULT_TTL_HOURS):
    token, digest = new_token()
    cid = _guarded(actor_id, "CREATE_CLIENT_COMPANY", "company:new", None,
                   lambda: _call("SELECT public.tfai_create_client_company(%s, %s, %s, %s)",
                                 [legal_name, owner_email, digest, ttl_hours]))
    return cid, token


def invite_member(actor_id, tenant, email, role, ttl_hours=DEFAULT_TTL_HOURS):
    def run():
        validate_role(role)
        return _call("SELECT public.tfai_invite_member(%s, %s, %s, %s, %s)",
                     [tenant.company_id, email, role, digest, ttl_hours])

    token, digest = new_token()
    _guarded(actor_id, "INVITE_MEMBER", f"company:{tenant.company_id}", tenant.company_id, run)
    return token


def accept_invitation(actor_id, token):
    return _guarded(actor_id, "ACCEPT_INVITATION", "invitation:token", None,
                    lambda: _call("SELECT public.tfai_accept_invitation(%s)", [token_hash(token)]))


def change_membership(actor_id, tenant, membership_id, action, new_role=None):
    def run():
        if action not in MEMBERSHIP_ACTIONS:
            raise DomainError("E-INPUT-ACTION")
        if action == "CHANGE_ROLE":
            validate_role(new_role)
        _call("SELECT public.tfai_change_membership(%s, %s, %s, %s)",
              [tenant.company_id, membership_id, action, new_role])

    _guarded(actor_id, "CHANGE_MEMBERSHIP", f"membership:{membership_id}", tenant.company_id, run)
