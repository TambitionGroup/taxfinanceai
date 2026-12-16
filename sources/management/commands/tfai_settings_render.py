"""Operator CLI, run by the Owner (WP-01 OPS-014, FSD 1.0 FU-28): write the rendition of the company's accepted
settings version as a Google Doc into its EXPORTS root. Safe to run again: a version already rendered is left alone."""
import json

from django.core.management.base import BaseCommand

from sources import custody
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = "Write the company's accepted settings version as a Google Doc to the Owner's Drive (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)

    def handle(self, *args, **opts):
        db = cli.operator_db()
        cli.gate(db, ["VERIFIER", "EXPORT_WRITER"], ["reader", "writer"], company_id=opts["company"])
        reader, writer = cli.checked_drive(db), cli.checked_writer(db)
        res = cli.run(custody.settings_render, db, reader, writer, opts["company"])
        self.stdout.write("SETTINGS_RENDERED" if res["written"] else "SETTINGS_RENDITION_CURRENT")
        self.stdout.write(json.dumps(res, default=str))
