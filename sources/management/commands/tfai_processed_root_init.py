"""Operator CLI (TFAI-DEC-MVP-DEV-06H H-02), run by the Owner once per company when the assistant cannot copy Drive
files (for example ChatGPT): the writer (drive.file) creates TFAI-Processed-<company> at the top of My Drive; the
read-only verifier registers it as the company's PROCESSED root. Then tfai_drive_copy copies INBOX files into it."""
import json
import os

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Create and register a writer-created PROCESSED root for Operator copies (Operator CLI, DEV-06H)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "OPERATOR_COPY"], ["reader", "writer"], company_id=opts["company"])
        reader, writer = cli.checked_drive(db), cli.checked_writer(db)
        res = cli.run(custody.processed_root_init, db, reader, writer, opts["company"],
                      os.environ.get("TFAI_DRIVE_ACCOUNT", "operator"))
        self.stdout.write("PROCESSED_ROOT_REGISTERED")
        self.stdout.write(json.dumps(res, default=str))
