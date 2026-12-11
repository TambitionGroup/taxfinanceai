"""Operator CLI: encrypted instance backup (FSD 0.3 FC-10.01). Requires MAINTENANCE."""
import json

from django.core.management.base import BaseCommand, CommandError

from operations.backup import BackupError, backup


class Command(BaseCommand):
    help = "Back up the instance to an age-encrypted archive (Operator CLI only; instance in MAINTENANCE)."

    def add_arguments(self, parser):
        parser.add_argument("--out", required=True)
        parser.add_argument("--recipient", action="append", default=[], help="age recipient (public key); repeatable")

    def handle(self, *args, **opts):
        try:
            res = backup(opts["out"], opts["recipient"])
        except BackupError as e:
            raise CommandError(str(e)) from None
        self.stdout.write("BACKUP_CREATED")
        self.stdout.write(json.dumps(res))
