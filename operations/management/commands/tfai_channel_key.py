"""Operator CLI (REV-024 H2I-B07), run by the Owner at deployment: record the channel key with which the Worker proves
the verified OAuth grant of each MCP call. Generate 32 random bytes as 64 hex characters (for example
`openssl rand -hex 32`), put them into the Worker with `wrangler secret put TFAI_CHANNEL_KEY`, and into the environment
of this command as TFAI_CHANNEL_KEY. The key is never printed or logged, and is stored only in the database table that
the function owner tfai_svc and the table owner tfai_migrator (the Operator role) can read, never the runtime role
tfai_app (REV-026 H2M-N01); the command prints a short fingerprint to compare. Use --rotate to replace a key (then update the
Worker secret at the same time: MCP calls are refused while the two differ). REV-025 H2L-N02: --verify compares the
fingerprint of TFAI_CHANNEL_KEY with the recorded key and changes nothing (run it after a deployment, a rotation or a
restore: a restored database holds the key recorded when its backup was taken). It compares the key given to this
command, not a readback of the secret deployed in the Worker (Cloudflare does not return secrets). REV-026 H2M-B01:
a rotation waits for every MCP call in flight (write fence), so a key is valid exactly until the rotation commits."""
import hashlib
import json
import os

from django.core.management.base import BaseCommand, CommandError

from tenancy.operator import op_result, operator_alias


class Command(BaseCommand):
    help = "Record the Worker's MCP channel key (from the environment variable TFAI_CHANNEL_KEY) (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("--rotate", action="store_true", help="replace the key that is set")
        parser.add_argument("--verify", action="store_true",
                            help="only compare TFAI_CHANNEL_KEY with the recorded key (exit status 1 when they differ)")

    def handle(self, *args, **opts):
        key = os.environ.get("TFAI_CHANNEL_KEY", "").strip().lower()
        if len(key) != 64 or any(c not in "0123456789abcdef" for c in key):
            raise CommandError("E-CHANNEL-KEY-INPUT: TFAI_CHANNEL_KEY must be 64 hexadecimal characters")
        if opts["verify"]:
            if opts["rotate"]:
                raise CommandError("E-CHANNEL-KEY-INPUT: --verify changes nothing; it cannot be combined with --rotate")
            fp = hashlib.sha256(f"tfai-channel-key:{key}".encode()).hexdigest()[:12]
            st = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_channel_key_status()"))
            if not st["set"]:
                raise CommandError("E-CHANNEL-KEY-UNSET: no channel key is recorded (run tfai_channel_key)")
            if st["fingerprint"] != fp:
                raise CommandError(f"E-CHANNEL-KEY-MISMATCH: recorded fingerprint={st['fingerprint']} "
                                   f"TFAI_CHANNEL_KEY fingerprint={fp} (MCP calls are refused until they match)")
            self.stdout.write(f"CHANNEL_KEY_MATCH fingerprint={fp}")
            return
        payload = json.dumps({"key_hex": key, "rotate": "true" if opts["rotate"] else "false"})
        res = op_result(operator_alias(), lambda c: c.execute("SELECT tfai_op_channel_key_set(%s::jsonb)", [payload]))
        self.stdout.write(f"CHANNEL_KEY_SET fingerprint={res['fingerprint']} rotated={str(res['rotated']).lower()}")
