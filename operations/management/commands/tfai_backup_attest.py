"""Operator CLI (H-2 §10): record one run of the Owner's independent backup from its manifest
(tfai_backup_manifest). Each listed source whose proven SHA-256 matches is covered as of now."""
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import normalized_email, op_result, operator_alias


class Command(BaseCommand):
    help = "Attest an independent backup run from its manifest (Operator CLI, run by the Owner)."

    def add_arguments(self, parser):
        parser.add_argument("--company", required=True)
        parser.add_argument("--manifest", required=True)
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        try:
            manifest = json.loads(Path(opts["manifest"]).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            raise CommandError("E-BACKUP-MANIFEST") from None
        payload = json.dumps({"company_id": opts["company"], "owner_email": normalized_email(opts["actor"]),
                              "manifest": manifest})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_backup_attest(%s::jsonb)", [payload]))
        self.stdout.write(f"BACKUP_ATTESTED covered={res['covered']} unmatched={len(res['unmatched'])}")
        self.stdout.write(json.dumps(res, default=str))
