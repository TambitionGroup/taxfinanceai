"""Operator CLI: verify an encrypted backup (FSD 0.3 FC-10.02); fails closed."""
import json

from django.core.management.base import BaseCommand, CommandError

from operations.backup import BackupError, verify


class Command(BaseCommand):
    help = "Decrypt and verify every member of a backup archive against its manifest (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("--archive", required=True)
        parser.add_argument("--identity", required=True, help="age identity file of the Operator")

    def handle(self, *args, **opts):
        try:
            res = verify(opts["archive"], opts["identity"])
        except BackupError as e:
            raise CommandError(str(e)) from None
        self.stdout.write("BACKUP_VERIFIED")
        self.stdout.write(json.dumps(res))
