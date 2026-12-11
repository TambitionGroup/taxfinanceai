"""Operator CLI, run by the Owner: register (or replace) a company's 20-Inbox or 30-Processed folder as its INBOX or
PROCESSED root (H-2 §2.2). Reads the folder and the live chains of every current root; the database serializes
registrations and refuses an overlap in either direction."""
import json
import os

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Register a company's INBOX or PROCESSED Drive folder (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--role", required=True, choices=["INBOX", "PROCESSED"])
        parser.add_argument("--folder-id", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER"], ["reader"], company_id=opts["company"])
        client = cli.checked_drive(db)
        res = cli.run(custody.register_root, db, client, opts["company"], opts["role"], opts["folder_id"],
                      os.environ.get("TFAI_DRIVE_ACCOUNT", "operator"))
        self.stdout.write("ROOT_REGISTERED")
        self.stdout.write(json.dumps(res, default=str))
