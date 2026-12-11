"""Operator CLI (H-2 §9 H-02 rollback): the Owner's disposition of one inventory item: REAPPLIED (the change was
made again here) or DISPOSITIONED (deliberately not re-applied), with a note."""
import json

from django.core.management.base import BaseCommand

from tenancy.operator import normalized_email, op_result, operator_alias


class Command(BaseCommand):
    help = "Record the Owner's disposition of one rollback inventory item (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--item", type=int, required=True)
        parser.add_argument("--disposition", required=True, choices=["REAPPLIED", "DISPOSITIONED"])
        parser.add_argument("--note", required=True)
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def handle(self, *args, **opts):
        payload = json.dumps({"item_id": opts["item"], "disposition": opts["disposition"], "note": opts["note"],
                              "owner_email": normalized_email(opts["actor"])})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_rollback_reconcile(%s::jsonb)", [payload]))
        self.stdout.write("ROLLBACK_ITEM_RECONCILED")
        self.stdout.write(json.dumps(res, default=str))
