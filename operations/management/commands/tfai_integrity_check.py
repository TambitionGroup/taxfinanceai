"""Operator CLI: blob store integrity (FSD 0.3 FC-10.04), the check every runtime start also runs."""
from django.core.management.base import BaseCommand, CommandError

from operations.integrity import blob_findings, blob_integrity_errors


class Command(BaseCommand):
    help = "Check that every registered blob is present with its hash (fails closed)."

    def handle(self, *args, **opts):
        errors = blob_integrity_errors()
        if errors:
            raise CommandError(" ".join(e.msg for e in errors))
        self.stdout.write(f"{blob_findings()[0]} BLOBS_OK")
