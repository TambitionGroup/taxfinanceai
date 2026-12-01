"""Operator CLI, run by the Owner (or the client company's CPA, A-1): recovery of a source (H-2 §7). The Owner
first places the file from the independent backup into 30-Processed through the Drive UI; this command hashes the
local backup file, verifies the new copy and records it as the next binding."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Record a copy restored from the independent backup as the source's next custody binding (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--source", required=True)
        parser.add_argument("--file", required=True, help="the file from the independent backup")
        parser.add_argument("--copy-file-id", required=True, help="the copy placed in 30-Processed")
        parser.add_argument("--as", dest="actor", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER"], ["reader"], company_id=opts["company"])
        client = cli.checked_drive(db)
        wl = cli.run(db.worklist, {"company_id": opts["company"], "max": 0})
        res = cli.run(custody.recover, db, client, opts["company"], opts["source"], opts["file"], opts["copy_file_id"],
                      opts["actor"], wl["versions"])
        self.stdout.write("SOURCE_RECOVERED")
        self.stdout.write(json.dumps(res, default=str))
