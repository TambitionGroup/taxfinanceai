"""Operator CLI (TFAI-DEC-MVP-DEV-06H H-02), run by the Owner: copy files of the company's 20-Inbox (INBOX root) into
its writer-created PROCESSED root, for an assistant that cannot copy Drive files itself (for example ChatGPT).
Prints, per file, the INBOX file id and the copy's file id; give both to the assistant for source_candidate."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Copy INBOX files into the PROCESSED root (Operator CLI, DEV-06H)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--inbox-file-id", action="append", required=True, dest="files")

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "OPERATOR_COPY"], ["reader", "writer"], company_id=opts["company"])
        reader, writer = cli.checked_drive(db), cli.checked_writer(db)
        for file_id in opts["files"]:
            res = cli.run(custody.drive_copy, db, reader, writer, opts["company"], file_id)
            self.stdout.write("COPIED " + json.dumps(res, default=str))
