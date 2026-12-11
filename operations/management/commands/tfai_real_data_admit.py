"""Operator CLI (H-2 §11.3), run by the Owner: admit real data. Without --authorization it fetches and checks all
evidence and prints the evidence-bundle SHA-256 and the exact phrase to type; with it, the database admits in one
transaction after re-checking every version the bundle names, and sets data_class = REAL."""
import json
import os
from pathlib import Path

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError

from operations import admission
from sources import oauth_client
from tenancy.operator import normalized_email, op_result, operator_alias


def project_ids():
    out = []
    for var in ("TFAI_DRIVE_CLIENT_FILE", "TFAI_DRIVE_WRITER_CLIENT_FILE"):
        path = os.environ.get(var, "")
        if not path:
            raise CommandError(f"E-ADMIT-CONFIG: {var} is not set")
        try:  # REV-025 H2I-B03: the one strict parser of the custody commands
            out.append(oauth_client.client_identity(Path(path).read_bytes())["installed"]["project_id"])
        except oauth_client.ClientConfigError as e:
            raise CommandError(f"E-ADMIT-CONFIG: {e} ({var})") from None
    return sorted(set(out))


class Command(BaseCommand):
    help = "Check the admission evidence and, with the Owner's typed authorization, admit real data (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--release-record", required=True, help="release/<id>/TFAI_Release_Record.json")
        parser.add_argument("--review-list", default="governance/admission/REQUIRED_REVIEWS.json")
        parser.add_argument("--approve-review-list", default="", help="the SHA-256 of the review list the Owner approves")
        parser.add_argument("--authorization", default="", help="ADMIT REAL DATA <instance uid> <evidence bundle sha256>")
        parser.add_argument("--as", dest="actor", required=True, help="the Owner's account e-mail")

    def github(self):
        return admission.GitHub(os.environ.get("TFAI_GITHUB_TOKEN") or None)

    def handle(self, *args, **opts):
        owner = normalized_email(opts["actor"])
        alias = operator_alias()
        state = op_result(alias, lambda c: c.execute("SELECT tfai_op_admission_state()"))
        try:
            bundle, bundle_sha, list_sha = admission.build_bundle(
                Path(settings.BASE_DIR), opts["review_list"], opts["release_record"], state, self.github(),
                os.environ.get("TFAI_DRIVE_ACCOUNT", ""), project_ids())
        except (admission.AdmissionRefused, OSError, ValueError) as e:
            raise CommandError(f"E-ADMIT-REFUSED: {e}") from None
        uid = state["instance"]["instance_uid"]
        if not opts["authorization"]:
            self.stdout.write("ADMISSION_READY")
            self.stdout.write(json.dumps({"bundle_sha256": bundle_sha, "review_list_sha256": list_sha,
                                          "type": f"ADMIT REAL DATA {uid} {bundle_sha}"}))
            return
        if opts["approve_review_list"] != list_sha:
            raise CommandError("E-ADMIT-AUTHORIZATION: the approved review-list SHA-256 differs")
        payload = json.dumps({"owner_email": owner, "authorization": opts["authorization"], "bundle_sha256": bundle_sha,
                              "review_list_sha256": list_sha, "release_id": bundle["release_id"],
                              "deployment_id": bundle["deployment_id"], "deploy_epoch": state["instance"]["deploy_epoch"],
                              "drill_receipt_id": bundle["drill_receipt_id"],
                              "phase1_waiver_id": (bundle.get("phase1_waiver") or {}).get("id"),
                              "compliance_event_id": bundle["compliance_event_id"],
                              "backup_attestation_id": (bundle["backup_attestation"] or {}).get("id")}, default=str)
        res = op_result(alias, lambda c: c.execute("SELECT tfai_op_admit(%s::jsonb)", [payload]))
        self.stdout.write("REAL_DATA_ADMITTED")
        self.stdout.write(json.dumps(res, default=str))
