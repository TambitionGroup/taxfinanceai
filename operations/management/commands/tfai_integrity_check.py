"""Operator CLI: blob store integrity (FSD 0.3 FC-10.04), the check every runtime start also runs."""
from django.core.management.base import BaseCommand, CommandError
from django.db import connections

from operations.integrity import blob_findings, blob_integrity_errors


class Command(BaseCommand):
    help = "Check that every registered blob is present with its hash (fails closed)."

    def handle(self, *args, **opts):
        if "operator" not in connections.databases:  # D06D-R05: the full inventory is an Operator capability
            raise CommandError("E-OPERATOR-CONFIG: TFAI_OPERATOR_DB_USER (Operator environment) is not set")
        errors = blob_integrity_errors(using="operator")
        if errors:
            raise CommandError(" ".join(e.msg for e in errors))
        self.stdout.write(f"{blob_findings('operator')[0]} BLOBS_OK")
