"""Operator CLI (H-2 §11.3): record which release and Worker version are deployed against this database. Refused
unless the release record's contract digest is this database's."""
import json
import os
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import op_result, operator_alias


class Command(BaseCommand):
    help = "Record the deployed release and Worker version (Operator CLI, run by the Owner after deploying)."

    def add_arguments(self, parser):
        parser.add_argument("--release-record", required=True)
        parser.add_argument("--worker-version-id", required=True, help="the version id wrangler printed")

    def handle(self, *args, **opts):
        try:
            rec = json.loads(Path(opts["release_record"]).read_text(encoding="utf-8"))
            payload = json.dumps({"release_id": rec["release_id"], "tested_commit": rec["tested_commit"],
                                  "worker_version_id": opts["worker_version_id"],
                                  "worker_src_sha256": rec["worker_release"]["src_sha256"],
                                  "contract_digest": rec["contract"]["tool_catalogue_digest"],
                                  "recorded_by": os.environ.get("TFAI_DRIVE_ACCOUNT", "operator")})
        except (OSError, ValueError, KeyError, TypeError):
            raise CommandError("E-DEPLOYMENT-INPUT: not a release record with contract and Worker release") from None
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_deployment_record(%s::jsonb)", [payload]))
        self.stdout.write(f"DEPLOYMENT_RECORDED id={res['deployment_id']} epoch={res['deploy_epoch']}")
