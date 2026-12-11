"""Operator CLI: restore a verified backup into an empty instance (FSD 0.3 FC-10.03).

Before the application can start, the instance is RESTORED_QUARANTINE with a fresh epoch, the
backup ID and restored_at; every company is QUARANTINED; every session is deleted."""
import json

from django.core.management.base import BaseCommand, CommandError

from operations.backup import BackupError, restore


class Command(BaseCommand):
    help = "Restore a verified backup into a freshly installed, empty instance (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("--archive", required=True)
        parser.add_argument("--identity", required=True, help="age identity file of the Operator")

    def handle(self, *args, **opts):
        try:
            res = restore(opts["archive"], opts["identity"])
        except BackupError as e:
            raise CommandError(str(e)) from None
        self.stdout.write("RESTORED_QUARANTINE")
        self.stdout.write(json.dumps(res))
