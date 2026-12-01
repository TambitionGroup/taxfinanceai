"""Operator CLI, run by the Owner once per company (H-2 §8.1): the export writer (drive.file) creates
TFAI-Exports-<company> at the top of My Drive; the read-only verifier registers it as the company's EXPORTS root."""
import json
import os

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Create and register the company's Drive export folder (EXPORTS root) (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "EXPORT_WRITER"], ["reader", "writer"], company_id=opts["company"])
        reader, writer = cli.checked_drive(db), cli.checked_writer(db)
        res = cli.run(custody.export_root_init, db, reader, writer, opts["company"],
                      os.environ.get("TFAI_DRIVE_ACCOUNT", "operator"))
        self.stdout.write("EXPORT_ROOT_REGISTERED")
        self.stdout.write(json.dumps(res, default=str))
