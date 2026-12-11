"""Operator CLI, run by the Owner (or the CPA of a client company, A-1): verify a batch of candidates
(H-2 §4.2), or report its orphans (§4.1 step 4). Reads Google Drive with drive.readonly only."""
import json

from django.core.management.base import BaseCommand, CommandError

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Verify the PENDING candidates of a batch against Google Drive, or --report its orphans (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--batch", required=True)
        parser.add_argument("--as", dest="actor", help="the Owner's (or client company CPA's) account e-mail")
        parser.add_argument("--report", action="store_true", help="list orphans only; nothing is changed")

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER"], ["reader"], batch_id=opts["batch"])
        client = cli.checked_drive(db)
        if opts["report"]:
            res = cli.run(custody.report_batch, db, client, opts["batch"])
            self.stdout.write("BATCH_REPORT")
        else:
            if not opts["actor"]:
                raise CommandError("E-INPUT: --as is required to verify")
            res = cli.run(custody.verify_batch, db, client, opts["batch"], opts["actor"], cli.budget())
            self.stdout.write("BATCH_VERIFIED")
        self.stdout.write(json.dumps(res, default=str))
