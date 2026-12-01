"""Operator CLI, run by the Owner (H-2 §8.3): read every copy of an export back again and record its completion
(INCOMPLETE, INVENTORY_REPORT_COMPLETE or EVIDENCE_PACKAGE_COMPLETE) with its manifest."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Finalize an export: fresh readback, then the completion manifest (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--export", required=True)
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "EXPORT_WRITER"], ["reader"], export_id=opts["export"])
        reader = cli.checked_drive(db)
        res = cli.run(custody.export_finalize, db, reader, opts["export"], opts["actor"])
        self.stdout.write("EXPORT_FINALIZED")
        self.stdout.write(json.dumps({k: res[k] for k in ("completion_id", "result", "manifest_sha256")}, default=str))
