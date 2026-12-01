"""Shared wiring of the Owner-run custody commands (H-2 §4, §6, §7, §2.2): the Drive client from the Owner's
installed-app OAuth client, the expected Google account, and the Operator database connection."""
import json
import os

from django.conf import settings
from django.core.management.base import CommandError
from django.db import connections

from sources import custody, drive, extract
from tenancy.operator import operator_alias


def drive_client():
    path = os.environ.get("TFAI_DRIVE_CLIENT_FILE", "")
    if not path:
        raise CommandError("E-DRIVE-CONFIG: TFAI_DRIVE_CLIENT_FILE (the Desktop-app OAuth client JSON) is not set")
    with open(path, encoding="utf-8") as fh:
        client = json.load(fh)
    return drive.DriveClient(drive.OAuth(client, drive.CredentialStore()))


def writer_client():
    """The export writer (§8.1): its own Desktop-app OAuth client and credential, scope drive.file only."""
    path = os.environ.get("TFAI_DRIVE_WRITER_CLIENT_FILE", "")
    if not path:
        raise CommandError("E-DRIVE-CONFIG: TFAI_DRIVE_WRITER_CLIENT_FILE (the export writer's OAuth client JSON) is not set")
    with open(path, encoding="utf-8") as fh:
        client = json.load(fh)
    return drive.DriveWriter(drive.OAuth(client, drive.CredentialStore(account="writer"), scope=drive.WRITER_SCOPE))


def checked_drive():
    """The read-only Drive client, refusing unless the signed-in Google account is the configured one (H2R6-N01).
    The comparison with the Owner's recorded compliance decision is added with admission (part I-5)."""
    return _checked(drive_client())


def checked_writer():
    """The export writer, under the same check: the same Owner's Google account."""
    return _checked(writer_client())


def _checked(client):
    expected = os.environ.get("TFAI_DRIVE_ACCOUNT", "").strip().lower()
    if not expected:
        raise CommandError("E-DRIVE-CONFIG: TFAI_DRIVE_ACCOUNT (the Owner's Google account e-mail) is not set")
    try:
        actual = client.account_email().strip().lower()
    except drive.DriveError as e:
        raise CommandError("E-DRIVE-REAUTH: sign in again with tfai_drive_login" if e.kind == "REAUTH"
                           else f"E-DRIVE-{e.kind}") from None
    if actual != expected:
        raise CommandError("E-DRIVE-ACCOUNT: the signed-in Google account is not TFAI_DRIVE_ACCOUNT")
    return client


def operator_db():
    alias = operator_alias()
    connections[alias].ensure_connection()
    conn = connections[alias].connection
    conn.autocommit = True
    return custody.OperatorDB(conn)


def budget():
    return extract.Budget(max_chars=settings.TFAI_EXTRACT_MAX_CHARS,
                          timeout_seconds=settings.TFAI_EXTRACT_TIMEOUT_SECONDS,
                          memory_mb=settings.TFAI_EXTRACT_MAX_MEMORY_MB)


def run(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except custody.CustodyError as e:
        raise CommandError(str(e)) from None
    except drive.DriveError as e:
        raise CommandError("E-DRIVE-REAUTH: sign in again with tfai_drive_login" if e.kind == "REAUTH"
                           else f"E-DRIVE-{e.kind}") from None
