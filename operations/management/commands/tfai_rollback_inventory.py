"""Operator CLI (H-2 §9 H-02 rollback): build the reconciliation inventory from the abandoned branch, re-apply
its revocations here, quarantine every company with company-level items, keep the instance in maintenance while
instance-level items are open, and use up today's client registrations."""
import json
import os

from django.core.management.base import BaseCommand

from operations import rollback
from tenancy.operator import operator_alias


class Command(BaseCommand):
    help = "Record the rollback reconciliation inventory from the abandoned branch (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--abandoned-url-env", default="TFAI_ABANDONED_DB_URL",
                            help="environment variable holding the abandoned branch's read connection string")
        parser.add_argument("--since-audit-id", type=int, required=True, help="the last audit id of the branch point")
        parser.add_argument("--label", required=True, help="the abandoned branch's name, e.g. abandoned-<ts>")

    def handle(self, *args, **opts):
        url = os.environ.get(opts["abandoned_url_env"], "")
        if not url:
            from django.core.management.base import CommandError
            raise CommandError(f"E-ROLLBACK-INPUT: {opts['abandoned_url_env']} is not set")
        res = rollback.inventory(operator_alias(), url, opts["since_audit_id"], opts["label"],
                                 os.environ.get("TFAI_DRIVE_ACCOUNT", "operator"))
        self.stdout.write("ROLLBACK_RECORDED")
        self.stdout.write(json.dumps(res, default=str))
