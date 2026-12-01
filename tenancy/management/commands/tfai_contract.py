"""Operator CLI (H-2 §9 H-01, H-07): print this instance's binding for the Worker build (wrangler vars
INSTANCE_UID, CONTRACT_DIGEST, SCHEMA_HEAD_MIN, SCHEMA_HEAD_MAX, DEPLOY_EPOCH, DATA_CLASS from I-5) and the release record."""
import json

from django.core.management.base import BaseCommand

from tenancy.operator import op_result, operator_alias


class Command(BaseCommand):
    help = "Print the instance binding (uid, contract digest, schema head, deployment epoch) (Operator CLI)."

    def handle(self, *args, **opts):
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_instance_binding()"))
        self.stdout.write(json.dumps(res, sort_keys=True))
