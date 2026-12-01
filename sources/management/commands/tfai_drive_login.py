"""Operator CLI, run by the Owner on the Owner's computer: sign in to Google Drive with the installed-app OAuth
client (loopback redirect, PKCE, scope drive.readonly; with --writer the export writer's own client and scope
drive.file, §8.1) and keep the refresh token in the OS credential store or
an owner-only file (H-2 §4.2). Nothing is printed but the sign-in address and the outcome."""
import http.server
import secrets
import urllib.parse

from django.core.management.base import BaseCommand, CommandError

from sources import drive
from sources.management import _custody_cli as cli


class Command(BaseCommand):
    help = ("Sign in to Google Drive for the Owner-run custody commands: drive.readonly (verifier), or with --writer "
            "drive.file (export writer) (Operator CLI).")

    def add_arguments(self, parser):
        parser.add_argument("--writer", action="store_true", help="sign in the export writer (drive.file)")

    def handle(self, *args, **opts):
        # REV-022 H2I-B03: no Google call (consent, token) unless the path is permitted for this configuration
        which = "writer" if opts["writer"] else "reader"
        cli.gate(cli.operator_db(), ["EXPORT_WRITER" if opts["writer"] else "VERIFIER"], [which], setup="true")
        client = cli.writer_client() if opts["writer"] else cli.drive_client()
        auth = client.auth
        verifier, challenge = drive.OAuth.pkce()
        state = secrets.token_urlsafe(24)
        box = {}

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802
                q = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
                box.update({k: v[0] for k, v in q.items()})
                self.send_response(200)
                self.send_header("content-type", "text/plain; charset=utf-8")
                self.end_headers()
                self.wfile.write(b"TaxFinanceAI: you can close this window.")

            def log_message(self, *a):  # no request (and no code) in any log
                return

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        redirect = f"http://127.0.0.1:{server.server_port}"
        self.stdout.write("Open this address in the browser and sign in with the Owner's Google account:")
        self.stdout.write(auth.authorization_url(redirect, state, challenge))
        server.timeout = 300
        server.handle_request()
        server.server_close()
        if box.get("state") != state or "code" not in box:
            raise CommandError("E-DRIVE-LOGIN: no authorization received (or a wrong state)")
        try:
            auth.exchange(box["code"], verifier, redirect)
        except drive.DriveError as e:
            raise CommandError(f"E-DRIVE-LOGIN: {e.kind}") from None
        self.stdout.write("DRIVE_SIGNED_IN")
