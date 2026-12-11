"""Operator CLI (H-2 §11.2), run by the Owner: record the compliance decision (append-only) from a JSON file the
Owner filled in from docs/design/TFAI_H2_Compliance_Decision_Input.md: every access path with PERMITTED,
NOT_USED, PROHIBITED or UNRESOLVED; the Google account and Cloud project ids; the documents relied on (URL,
version or last-modified date, SHA-256 of the text read); the retained-data lifecycle. The builder and the
reviewer make no legal determination; uncertainty is UNRESOLVED, never PERMITTED."""
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import normalized_email, op_result, operator_alias


class Command(BaseCommand):
    help = "Record the Owner's compliance decision (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--file", required=True)
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        try:
            decision = json.loads(Path(opts["file"]).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            raise CommandError("E-COMPLIANCE-INPUT") from None
        payload = json.dumps({"owner_email": normalized_email(opts["actor"]), "decision": decision})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_compliance_decide(%s::jsonb)", [payload]))
        self.stdout.write(f"COMPLIANCE_DECIDED id={res['compliance_event_id']}")
        self.stdout.write(json.dumps(res["paths"], sort_keys=True))
