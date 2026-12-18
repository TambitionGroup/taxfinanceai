"""Operator CLI (H-2 §11.2), run by the Owner after a material change (terms version, account or project, enabled
path): every operation of a reopened path refuses from now on, before any Google access or evidence entry. The
assistant's Drive connector (Claude or ChatGPT; AI_DRIVE_CONNECTOR) cannot be switched off here: disconnect it in the
assistant first, then confirm."""
import json

from django.core.management.base import BaseCommand

from tenancy.operator import normalized_email, op_result, operator_alias

PATHS = ["AI_DRIVE_CONNECTOR", "OPERATOR_COPY", "VERIFIER", "EXPORT_WRITER", "DATABASE_RETENTION", "INDEPENDENT_BACKUP",
         "DISCONNECTION_HANDLING", "AGENT_INTAKE"]


class Command(BaseCommand):
    help = "Reopen the compliance decision for one or more access paths (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--path", action="append", required=True, choices=PATHS)
        parser.add_argument("--reason", required=True)
        parser.add_argument("--connector-disconnected", action="store_true",
                            help="the Owner has disconnected the Google Drive connector in the assistant (Claude or ChatGPT)")
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        payload = json.dumps({"owner_email": normalized_email(opts["actor"]), "paths": opts["path"],
                              "reason": opts["reason"],
                              "connector_disconnected": "true" if opts["connector_disconnected"] else "false"})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_compliance_reopen(%s::jsonb)", [payload]))
        self.stdout.write(f"COMPLIANCE_REOPENED id={res['compliance_event_id']} paths={','.join(sorted(res['paths']))}")
