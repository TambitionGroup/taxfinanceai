"""Operator CLI: deactivate or reactivate a web account (FC-01.13, C-08).

The toggle runs through ``tfai_op_set_account_active`` (SECURITY DEFINER,
EXECUTE to tfai_migrator only), which refuses a deactivation that would leave
an ACTIVE company without an Owner whose account is active
(E-AUTH-LAST-OWNER-ACCOUNT) and writes the OPERATOR audit event. In the same
transaction the command deletes the user's sessions. Reactivation restores
sign-in only: revoked memberships stay revoked. WP-01 (FSD 1.0 FU-35, SET-001): an
installation has one user, so reactivation is refused while another account is
active (E-SECOND-USER), with nothing changed.
"""
from django.contrib.auth import get_user_model
from django.contrib.sessions.models import Session
from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections, transaction

from tenancy.errors import from_db_error
from tenancy.operator import operator_alias, writer_guard, normalized_email


def _delete_sessions(alias, user_id):
    """Delete every database session authenticated as ``user_id``. Returns the count."""
    doomed = [
        s.session_key
        for s in Session.objects.using(alias).all().iterator()
        if s.get_decoded().get("_auth_user_id") == str(user_id)
    ]
    Session.objects.using(alias).filter(session_key__in=doomed).delete()
    return len(doomed)


class Command(BaseCommand):
    help = "Deactivate or reactivate a web account (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("--email", required=True)
        mode = parser.add_mutually_exclusive_group(required=True)
        mode.add_argument("--deactivate", action="store_true")
        mode.add_argument("--reactivate", action="store_true")

    def handle(self, *args, **opts):
        if opts["deactivate"] == opts["reactivate"]:
            raise CommandError("E-INPUT-ACTION: exactly one of --deactivate or --reactivate is required.")
        alias = operator_alias()
        email = normalized_email(opts["email"])
        user = get_user_model().objects.using(alias).filter(username=email).first()
        if user is None:
            raise CommandError("E-USER-NOT-FOUND")
        active = bool(opts["reactivate"])
        try:
            with transaction.atomic(using=alias):
                writer_guard(alias)
                with connections[alias].cursor() as cur:
                    if active:
                        cur.execute("SELECT count(*) FROM auth_user WHERE is_active AND id <> %s", [user.pk])
                        if cur.fetchone()[0]:
                            raise CommandError("E-SECOND-USER: another account is active; one user per "
                                               "installation (FSD 1.0 FU-35). Nothing was changed.")
                    cur.execute("SELECT tfai_op_set_account_active(%s, %s)", [user.pk, active])
                removed = 0 if active else _delete_sessions(alias, user.pk)
        except DatabaseError as exc:
            err = from_db_error(exc)
            if err is None:
                raise
            raise CommandError(err.code) from exc
        state = "REACTIVATED" if active else "DEACTIVATED"
        self.stdout.write(f"{state} user_id={user.pk} sessions_deleted={removed}")
