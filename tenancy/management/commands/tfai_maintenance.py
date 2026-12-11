"""Operator CLI: instance maintenance mode (FSD 0.3 FC-10.10, §4.10; B-11A).

--on waits for every in-flight writer (they hold the shared backup lock until they commit), then
sets MAINTENANCE: from that point every mutating tool returns E-MAINTENANCE and AI results are
discarded without any write. --off returns to NORMAL. Both are audited as OPERATOR events."""
import json

from django.core.management.base import BaseCommand, CommandError
from django.db import connections, transaction

from tenancy.operator import operator_alias, operator_audit


class Command(BaseCommand):
    help = "Turn instance maintenance mode on or off (Operator CLI only)."

    def add_arguments(self, parser):
        group = parser.add_mutually_exclusive_group(required=True)
        group.add_argument("--on", action="store_true")
        group.add_argument("--off", action="store_true")

    def handle(self, *args, **opts):
        alias = operator_alias()
        target = "MAINTENANCE" if opts["on"] else "NORMAL"
        with transaction.atomic(using=alias):
            with connections[alias].cursor() as cur:
                cur.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")  # drain writers
                cur.execute("SELECT mode FROM tfai_instance WHERE id = 1 FOR UPDATE")
                row = cur.fetchone()
                if row is None:
                    raise CommandError("E-NOT-BOOTSTRAPPED")
                before = row[0]
                if before not in ("NORMAL", "MAINTENANCE"):
                    raise CommandError(f"E-MODE-{before}")  # restore quarantine is left by release (FC-10.05)
                cur.execute("UPDATE tfai_instance SET mode = %s WHERE id = 1", [target])
            operator_audit(alias, "MAINTENANCE_ON" if opts["on"] else "MAINTENANCE_OFF", "instance:1",
                           json.dumps({"from": before, "to": target}))
        self.stdout.write(f"MODE {before} -> {target}")
