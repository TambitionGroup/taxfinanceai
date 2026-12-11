"""Shared wiring of the Owner-run custody commands (H-2 §4, §6, §7, §2.2): the Drive client from the Owner's
installed-app OAuth client, the expected Google account, and the Operator database connection."""
import os

from django.conf import settings
from django.core.management.base import CommandError
from django.db import connections

from sources import custody, drive, extract
from tenancy.operator import operator_alias


CLIENT_FILES = {"reader": "TFAI_DRIVE_CLIENT_FILE", "writer": "TFAI_DRIVE_WRITER_CLIENT_FILE"}


def client_config(which):
    """The configured OAuth client of ``which`` (file read once, locally; no Google call), through the one strict
    parser (REV-025 H2I-B03, ``drive.client_identity``): (normalized client configuration, its SHA-256, project id).
    The project the gate checks is the project of exactly the configuration the client is constructed from."""
    var = CLIENT_FILES[which]
    path = os.environ.get(var, "")
    if not path:
        raise CommandError(f"E-DRIVE-CONFIG: {var} is not set")
    with open(path, "rb") as fh:
        raw = fh.read()
    try:
        client = drive.client_identity(raw)
    except drive.ClientConfigError as e:
        raise CommandError(f"{e} ({var})") from None
    return client, drive.client_digest(client), client["installed"]["project_id"]


def client_project(which):
    """The Google Cloud project id of a configured OAuth client file (read locally; no Google call)."""
    return client_config(which)[2]


def gate(db, paths, clients, **scope):
    """REV-022/023/024 H2I-B03: before any Google call (client construction, token refresh, account lookup), the
    command starts its Operator operation: every path it uses usable for this company now, and the local
    configuration the latest decision's: TFAI_DRIVE_ACCOUNT, and for each OAuth client it constructs, the project of
    the client file and the file's hash. The configuration read here is the one the clients are constructed from
    (``db.config``; nothing is read again). The operation stays pinned on ``db``: every later transaction and every
    Google request of the command binds to the compliance record it started under (E-COMPLIANCE-STALE after a new
    decision or a reopen)."""
    account = os.environ.get("TFAI_DRIVE_ACCOUNT", "").strip().lower()
    loaded = {which: client_config(which) for which in clients}
    res = run(db.operation_open, paths, account, {w: c[2] for w, c in loaded.items()},
              {w: c[1] for w, c in loaded.items()}, **scope)
    db.config = {"account": account, "clients": {w: c[0] for w, c in loaded.items()}}
    return res


def _approved(db, which):
    config = getattr(db, "config", None) if db is not None else None
    if config is None or which not in config["clients"]:
        raise CommandError(f"E-COMPLIANCE-UNBOUND: the {which} client is constructed only after the start check")
    return config["clients"][which]


def drive_client(db=None):
    """The read-only Drive client, from exactly the client file the start check approved."""
    return drive.DriveClient(drive.OAuth(_approved(db, "reader"), drive.CredentialStore()))


def writer_client(db=None):
    """The export writer (§8.1): its own Desktop-app OAuth client and credential, scope drive.file only."""
    return drive.DriveWriter(drive.OAuth(_approved(db, "writer"), drive.CredentialStore(account="writer"),
                                         scope=drive.WRITER_SCOPE))


def checked_drive(db):
    """The read-only Drive client of the command's operation, refusing unless the signed-in Google account is the
    approved one (H2R6-N01). REV-024 H2I-B03: every request, the account lookup included, is bound to the operation."""
    return _checked(custody.guarded(drive_client(db), db), db)


def checked_writer(db):
    """The export writer, under the same check: the same Owner's Google account."""
    return _checked(custody.guarded(writer_client(db), db), db)


def _checked(client, db):
    expected = (getattr(db, "config", None) or {}).get("account", "")
    if not expected:
        raise CommandError("E-DRIVE-CONFIG: TFAI_DRIVE_ACCOUNT (the Owner's Google account e-mail) is not set")
    try:
        actual = client.account_email().strip().lower()
    except custody.CustodyError as e:
        raise CommandError(str(e)) from None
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
