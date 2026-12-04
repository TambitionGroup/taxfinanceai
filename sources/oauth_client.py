"""REV-025 H2I-B03: the one strict parser of an Owner's OAuth client file (no network, no Drive access). Used by the
custody commands' compliance gate and client constructors (``sources.drive``), the custody functions and the
real-data admission command, so that the project the gate checks is the project of the client that is built."""
import hashlib
import json
import re


class ClientConfigError(ValueError):
    """An OAuth client file that is not exactly one unambiguous Desktop-app client (REV-025 H2I-B03)."""


PROJECT_RE = re.compile(r"^[a-z][a-z0-9-]{4,28}[a-z0-9]$")
CLIENT_KEYS_REQUIRED = ("client_id", "project_id")
CLIENT_KEYS_OPTIONAL = ("client_secret", "auth_uri", "token_uri", "auth_provider_x509_cert_url", "redirect_uris")


def _no_duplicate_keys(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise ClientConfigError(f"E-DRIVE-CLIENT: duplicate key {k!r}")
        out[k] = v
    return out


def client_identity(source):
    """REV-025 H2I-B03: the one parser of an OAuth client file, used by the compliance gate, the client constructors,
    the custody functions and admission. ``source`` is the file bytes (or an already-decoded object). The file must be
    exactly ``{"installed": {...}}`` (a Desktop-app client): no other top-level key, no duplicate key, a non-empty
    ``client_id``, a Google project id in ``project_id``, string values only and no unknown field. Returns the
    normalized configuration ``{"installed": {"client_id", "client_secret", "project_id"}}``: the only form a client
    is constructed from, and the form whose hash (``client_digest``) is bound to the operation."""
    if isinstance(source, (bytes, bytearray)):
        try:
            doc = json.loads(bytes(source).decode("utf-8"), object_pairs_hook=_no_duplicate_keys)
        except (UnicodeDecodeError, json.JSONDecodeError) as e:
            raise ClientConfigError("E-DRIVE-CLIENT: not a JSON OAuth client file") from e
    else:
        doc = source
    if not isinstance(doc, dict) or set(doc) != {"installed"} or not isinstance(doc["installed"], dict):
        raise ClientConfigError("E-DRIVE-CLIENT: the file must hold exactly one Desktop-app client ({\"installed\": ...})")
    inst = doc["installed"]
    unknown = sorted(set(inst) - set(CLIENT_KEYS_REQUIRED) - set(CLIENT_KEYS_OPTIONAL))
    if unknown:
        raise ClientConfigError(f"E-DRIVE-CLIENT: unknown client field(s) {unknown}")
    for k in CLIENT_KEYS_REQUIRED:
        if not isinstance(inst.get(k), str) or not inst[k] or inst[k] != inst[k].strip():
            raise ClientConfigError(f"E-DRIVE-CLIENT: {k} missing or malformed")
    if not PROJECT_RE.match(inst["project_id"]):
        raise ClientConfigError("E-DRIVE-CLIENT: project_id is not a Google Cloud project id")
    secret = inst.get("client_secret", "")
    if not isinstance(secret, str):
        raise ClientConfigError("E-DRIVE-CLIENT: client_secret malformed")
    return {"installed": {"client_id": inst["client_id"], "client_secret": secret, "project_id": inst["project_id"]}}


def client_digest(normalized):
    """SHA-256 of the canonical JSON of a normalized client configuration (the hash bound to the operation)."""
    return hashlib.sha256(json.dumps(normalized, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
