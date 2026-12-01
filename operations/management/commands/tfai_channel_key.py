"""Operator CLI (REV-024 H2I-B07), run by the Owner at deployment: record the channel key with which the Worker proves
the verified OAuth grant of each MCP call. Generate 32 random bytes as 64 hex characters (for example
`openssl rand -hex 32`), put them into the Worker with `wrangler secret put TFAI_CHANNEL_KEY`, and into the environment
of this command as TFAI_CHANNEL_KEY. The key is never printed, logged or stored outside the database table only the
function owner reads; the command prints a short fingerprint to compare. Use --rotate to replace a key (then update the
Worker secret at the same time: MCP calls are refused while the two differ)."""
import json
import os

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import op_result, operator_alias


class Command(BaseCommand):
    help = "Record the Worker's MCP channel key (from the environment variable TFAI_CHANNEL_KEY) (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--rotate", action="store_true", help="replace the key that is set")

    def handle(self, *args, **opts):
        key = os.environ.get("TFAI_CHANNEL_KEY", "").strip().lower()
        if len(key) != 64 or any(c not in "0123456789abcdef" for c in key):
            raise CommandError("E-CHANNEL-KEY-INPUT: TFAI_CHANNEL_KEY must be 64 hexadecimal characters")
        payload = json.dumps({"key_hex": key, "rotate": "true" if opts["rotate"] else "false"})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_channel_key_set(%s::jsonb)", [payload]))
        self.stdout.write(f"CHANNEL_KEY_SET fingerprint={res['fingerprint']} rotated={str(res['rotated']).lower()}")
