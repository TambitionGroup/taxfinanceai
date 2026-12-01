"""Operator CLI, run by the Owner: observe the custody of every verified source (H-2 §6); read-only on Drive.
``--restore`` covers a restored company's complete inventory and the bytes of its obligation sources (§10)."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Observe the active custody binding of each verified source of a company (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--max", type=int, default=None)
        parser.add_argument("--restore", action="store_true")

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER"], ["reader"], company_id=opts["company"])
        client = cli.checked_drive(db)
        res = cli.run(custody.sweep, db, client, opts["company"], opts["max"], opts["restore"])
        self.stdout.write("SWEEP_DONE")
        self.stdout.write(json.dumps(res, default=str))
