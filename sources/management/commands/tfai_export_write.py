"""Operator CLI, run by the Owner (H-2 §8.2): copy a frozen export (opened with the tool export_open) into its
destination under the company's EXPORTS root and read every copy back. Safe to run again after an interruption."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Write a frozen export to the Owner's Drive and read every copy back (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--export", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "EXPORT_WRITER"], ["reader", "writer"], export_id=opts["export"])
        reader, writer = cli.checked_drive(db), cli.checked_writer(db)
        res = cli.run(custody.export_write, db, reader, writer, opts["export"])
        self.stdout.write("EXPORT_WRITTEN")
        self.stdout.write(json.dumps(res, default=str))
