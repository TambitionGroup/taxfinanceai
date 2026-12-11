"""Operator CLI (H-2 §9 H-02): a new deployment epoch, in maintenance, never lower than the Operator-held floor
(from the release or rollback record). Every Worker built for the previous epoch is then refused
(E-BINDING-MISMATCH) on its next database action."""
import json

from django.core.management.base import BaseCommand

from tenancy.operator import op_result, operator_alias


class Command(BaseCommand):
    help = "Raise the deployment epoch (instance in maintenance) (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--floor", type=int, default=0, help="the highest epoch ever deployed (rollback)")

    def handle(self, *args, **opts):
        payload = json.dumps({"floor": max(opts["floor"], 0)})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_epoch_bump(%s::jsonb)", [payload]))
        self.stdout.write(f"DEPLOY_EPOCH {res['deploy_epoch']}")
