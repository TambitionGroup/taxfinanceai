"""Operator CLI: the kind of this installation and its administrator (TFAI-NVR-002: OD-165, OD-167).

One program runs as three kinds of installation: PLATFORM (own companies, and CPAs with the companies of their users),
OWNER (own companies) and CPA (the companies of one CPA). The value is set here and nowhere in the web app; without a
value the installation is an OWNER edition, the most restricted. A value that contradicts the companies or the people of
the installation is refused, and the refusal names them by number, never by name."""
import json

from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections, transaction

from tenancy.errors import from_db_error
from tenancy.operator import normalized_email, operator_alias

EDITIONS = ("PLATFORM", "OWNER", "CPA")
SHOW = "SELECT tfai_op_installation_json()::text"
SET_EDITION = "SELECT tfai_op_edition_set(%s, %s)::text"
SET_ADMINISTRATOR = "SELECT tfai_op_administrator_set(%s, %s)::text"


def _items(exc):
    """The numbers a refusal names (DETAIL of the database: {"items": [...]}), or None."""
    detail = getattr(getattr(exc.__cause__, "diag", None), "message_detail", None)
    try:
        items = json.loads(detail or "").get("items")
    except (ValueError, AttributeError):
        return None
    return items if isinstance(items, list) else None


class Command(BaseCommand):
    help = "Show or set the kind of this installation and its administrator (Operator CLI only)."

    def add_arguments(self, parser):
        group = parser.add_mutually_exclusive_group(required=True)
        group.add_argument("--show", action="store_true")
        group.add_argument("--edition", choices=EDITIONS)
        group.add_argument("--administrator", metavar="EMAIL")
        parser.add_argument("--by", default="operator", help="who decided it, for the record")

    def handle(self, *args, **opts):
        alias = operator_alias()
        administrator = normalized_email(opts["administrator"]) if opts["administrator"] else None
        try:
            with transaction.atomic(using=alias):
                with connections[alias].cursor() as cur:
                    if opts["edition"]:
                        cur.execute(SET_EDITION, [opts["edition"], opts["by"]])
                    elif administrator:
                        cur.execute(SET_ADMINISTRATOR, [administrator, opts["by"]])
                    else:
                        cur.execute(SHOW)
                    (text,) = cur.fetchone()
        except DatabaseError as exc:
            err = from_db_error(exc)
            if err is None:
                raise
            items = _items(exc)
            raise CommandError(err.code + (": " + ", ".join(str(i) for i in items) if items else "")) from exc
        self.stdout.write(json.dumps(json.loads(text), sort_keys=True))
