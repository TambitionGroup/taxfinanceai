"""Operator CLI (TFAI-DEC-MVP-DEV-06H H-03), run by the Owner once, while the instance is SYNTHETIC: record the
phase-1 waiver, so that the real-data admission does not require the recovery drill receipt and its backup
attestation. Without --authorization it prints the exact phrase to type; with it, the database records the waiver."""
import json

from django.core.management.base import BaseCommand

from tenancy.operator import normalized_email, op_result, operator_alias

DECISION = "TFAI-DEC-MVP-DEV-06H"


class Command(BaseCommand):
    help = "Record the phase-1 waiver of the recovery drill and backup attestation (Operator CLI, DEV-06H)."

    def add_arguments(self, parser):
        parser.add_argument("--reason", required=True)
        parser.add_argument("--authorization", default="", help="WAIVE RECOVERY DRILL <instance uid>")
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        alias = operator_alias()
        if not opts["authorization"]:
            state = op_result(alias, lambda c: c.execute("SELECT tfai_op_admission_state()"))
            uid = state["instance"]["instance_uid"]
            self.stdout.write("PHASE1_WAIVER_READY")
            self.stdout.write(json.dumps({"decision": DECISION, "type": f"WAIVE RECOVERY DRILL {uid}"}))
            return
        payload = json.dumps({"owner_email": normalized_email(opts["actor"]), "decision_ref": DECISION,
                              "reason": opts["reason"], "authorization": opts["authorization"]})
        res = op_result(alias, lambda c: c.execute("SELECT tfai_op_phase1_waive(%s::jsonb)", [payload]))
        self.stdout.write(f"PHASE1_WAIVER_RECORDED id={res['phase1_waiver_id']}")
