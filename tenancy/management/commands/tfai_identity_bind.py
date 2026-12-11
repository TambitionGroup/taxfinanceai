"""Operator CLI (H-2 §9 H-05): bind the first Google identity of a provisioned account. The person signs in once;
the refusal page shows them their own Google subject; they give it to the Owner, who binds it here. Afterwards
the subject is the only key: sign-in never binds by e-mail. Only the SHA-256 of the subject is stored."""
import hashlib
import json
import os

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import normalized_email, op_result, operator_alias


class Command(BaseCommand):
    help = "Bind a Google subject to a provisioned account (Operator CLI, run by the Owner)."

    def add_arguments(self, parser):
        parser.add_argument("--email", required=True)
        parser.add_argument("--sub", required=True, help="the Google subject shown to the person at sign-in")

    def handle(self, *args, **opts):
        email = normalized_email(opts["email"])
        sub = opts["sub"].strip()
        if not sub or len(sub) > 255 or not sub.isascii() or not sub.isprintable():
            raise CommandError("E-INPUT-SUBJECT")
        alias = operator_alias()
        payload = json.dumps({"email": email, "subject_sha256": hashlib.sha256(sub.encode()).hexdigest(),
                              "bound_by": os.environ.get("TFAI_DRIVE_ACCOUNT", "operator")})
        res = op_result(alias, lambda c: c.execute("SELECT tfai_op_identity_bind(%s::jsonb)", [payload]))
        self.stdout.write(f"IDENTITY_BOUND user_id={res['user_id']} connection_id={res['connection_id']}")
