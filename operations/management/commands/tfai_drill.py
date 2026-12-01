"""Operator CLI (H-2 §11.1), run by the Owner: the technical recovery drill on synthetic evidence in a fenced
RECOVERY_DRILL company (invisible to the tools; the only company that takes evidence while the instance is
SYNTHETIC). The drill company is the drill execution (REV-023 H2I-B05): ``create`` binds it to the recorded deployment
of the running release (tfai_deployment_record first), and its receipt certifies only evidence made after that, on
that deployment, once; a newer deployment needs a new drill. Steps: ``create``; register its Drive folders (tfai_drive_root_register); ``candidate`` for each
synthetic file; tfai_source_verify; the Owner's real independent backup; tfai_backup_manifest and
tfai_backup_attest; trash the drill copies in Drive; tfai_source_recover from the backup; ``record``."""
import json

from django.core.management.base import BaseCommand, CommandError

from operations.admission import PROCEDURE_VERSION
from tenancy.operator import normalized_email, op_result, operator_alias


class Command(BaseCommand):
    help = "Recovery drill: create the drill company, record a candidate, or record the drill receipt (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("step", choices=["create", "candidate", "record"])
        parser.add_argument("--as", dest="actor", help="the Owner's account e-mail (create, record)")
        parser.add_argument("--company")
        parser.add_argument("--name")
        parser.add_argument("--media-type")
        parser.add_argument("--inbox-file-id")
        parser.add_argument("--copy-file-id")
        parser.add_argument("--release-id", help="the release id of the deployed release (record)")

    def handle(self, *args, **opts):
        alias, step = operator_alias(), opts["step"]
        need = {"create": ["actor"], "candidate": ["company", "name", "media_type", "inbox_file_id", "copy_file_id"],
                "record": ["actor", "company", "release_id"]}[step]
        missing = [k for k in need if not opts.get(k)]
        if missing:
            raise CommandError(f"E-DRILL-INPUT: missing {missing}")
        if step == "create":
            payload = json.dumps({"owner_email": normalized_email(opts["actor"])})
            res = op_result(alias, lambda c: c.execute("SELECT tfai_op_drill_company(%s::jsonb)", [payload]))
            self.stdout.write(f"DRILL_COMPANY {res['company_id']} deployment={res['deployment_id']}")
        elif step == "candidate":
            payload = json.dumps({"company_id": opts["company"], "name": opts["name"], "media_type": opts["media_type"],
                                  "inbox_file_id": opts["inbox_file_id"], "copy_file_id": opts["copy_file_id"]})
            res = op_result(alias, lambda c: c.execute("SELECT tfai_op_drill_candidate(%s::jsonb)", [payload]))
            self.stdout.write(f"DRILL_CANDIDATE source={res['source_id']} batch={res['batch_id']}")
        else:
            payload = json.dumps({"company_id": opts["company"], "owner_email": normalized_email(opts["actor"]),
                                  "procedure_version": PROCEDURE_VERSION, "release_id": opts["release_id"]})
            res = op_result(alias, lambda c: c.execute("SELECT tfai_op_drill_record(%s::jsonb)", [payload]))
            self.stdout.write("DRILL_RECORDED")
            self.stdout.write(json.dumps(res, default=str))
