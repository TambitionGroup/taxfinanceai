"""Google Drive access for the Owner-run Operator commands (H-2 rev 6 §4.2, §6, §7, §2.2).

The verifier is read-only: scope ``drive.readonly`` only. The export writer (§8.1) is a separate credential
with scope ``drive.file``: it reaches only folders and files it created itself. Used by the Operator CLI on
the Owner's computer, never by the runtime (the web process and the Worker hold no Drive credential, H-2 §1). Installed-app OAuth (loopback
redirect with PKCE) in the Owner's own Google Cloud project; the OAuth mode (Personal or External/Testing) is
the Owner's compliance decision (§11.2). Credentials and document bytes are never logged (H2R3-N01).

Errors are classified for the callers: ``REAUTH`` (expired or revoked authorization: every command stops with
E-DRIVE-REAUTH, H2R5-N01), ``NOT_FOUND`` (404: never means deleted), ``FORBIDDEN`` (403 other than a rate
limit), ``TRANSIENT`` (429, 5xx, rate-limit 403, timeout, network) and ``PROTOCOL``.
"""
import base64
import hashlib
import json
import os
import secrets
import stat
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from .oauth_client import ClientConfigError, client_digest, client_identity  # noqa: F401 (re-exported)

API = "https://www.googleapis.com/drive/v3"
TOKEN_URL = "https://oauth2.googleapis.com/token"
AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
SCOPE = "https://www.googleapis.com/auth/drive.readonly"
WRITER_SCOPE = "https://www.googleapis.com/auth/drive.file"
UPLOAD_API = "https://www.googleapis.com/upload/drive/v3"
FOLDER_MIME = "application/vnd.google-apps.folder"
FILE_FIELDS = "id,name,mimeType,trashed,parents,driveId,headRevisionId,size,md5Checksum,sha256Checksum"
FOLDER_FIELDS = "id,mimeType,trashed,parents,driveId"
MAX_BYTES = 20 * 1024 * 1024
CHUNK = 256 * 1024
TIMEOUT = 60
KEYRING_SERVICE = "taxfinanceai-drive"


class DriveError(Exception):
    def __init__(self, kind, detail=""):
        super().__init__(f"{kind}: {detail}" if detail else kind)
        self.kind = kind
        self.detail = detail


class UrllibTransport:
    """HTTPS through urllib (TLS verified by the platform). ``request`` returns (status, headers, body iterator)."""

    def request(self, method, url, headers=None, data=None, stream=False):
        req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
        try:
            resp = urllib.request.urlopen(req, timeout=TIMEOUT)  # noqa: S310 (https URLs built in this module)
        except urllib.error.HTTPError as e:
            return e.code, dict(e.headers or {}), iter([e.read()])
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise DriveError("TRANSIENT", type(e).__name__) from None

        def body():
            with resp:
                while True:
                    chunk = resp.read(CHUNK)
                    if not chunk:
                        return
                    yield chunk
        return resp.status, dict(resp.headers), body() if stream else iter([resp.read()])


def _classify(status, body):
    if status == 401:
        return "REAUTH"
    if status == 404:
        return "NOT_FOUND"
    if status == 429 or status >= 500:
        return "TRANSIENT"
    if status == 403:
        try:
            reasons = {e.get("reason") for e in json.loads(body).get("error", {}).get("errors", [])}
        except (ValueError, AttributeError):
            reasons = set()
        return "TRANSIENT" if reasons & {"rateLimitExceeded", "userRateLimitExceeded"} else "FORBIDDEN"
    return "PROTOCOL"


# ---------------------------------------------------------------- credentials (keyring; owner-only file fallback)
class CredentialStore:
    """The refresh token and client identity, in the OS credential store when ``keyring`` is available, else
    in an owner-only file (mode 0600, refused if any other user can read it)."""

    def __init__(self, path=None, account="default"):
        env, name = (("TFAI_DRIVE_TOKEN_FILE", "drive_token.json") if account == "default"
                     else ("TFAI_DRIVE_WRITER_TOKEN_FILE", f"drive_{account}_token.json"))
        self.path = Path(path or os.environ.get(env, Path.home() / ".tfai" / name))
        self.account = account
        try:
            import keyring  # optional dependency

            self.keyring = keyring
        except ImportError:
            self.keyring = None

    def load(self):
        if self.keyring is not None:
            raw = self.keyring.get_password(KEYRING_SERVICE, self.account)
            return json.loads(raw) if raw else None
        if not self.path.exists():
            return None
        mode = self.path.stat().st_mode
        if mode & (stat.S_IRWXG | stat.S_IRWXO):
            raise DriveError("PROTOCOL", f"credential file {self.path} is readable by other users; chmod 600")
        return json.loads(self.path.read_text(encoding="utf-8"))

    def save(self, value):
        raw = json.dumps(value)
        if self.keyring is not None:
            self.keyring.set_password(KEYRING_SERVICE, self.account, raw)
            return
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(raw)
        os.chmod(self.path, 0o600)


class OAuth:
    """Installed-app OAuth for exactly one scope (``drive.readonly`` for the verifier, ``drive.file`` for the export
    writer). ``client`` is the Desktop-app client JSON of the Owner's project."""

    def __init__(self, client, store, transport=None, scope=SCOPE):
        try:  # REV-025 H2I-B03: the same strict parser as the compliance gate; nothing else is read
            installed = client_identity(client)["installed"]
        except ClientConfigError as e:
            raise DriveError("PROTOCOL", str(e)) from None
        self.client_id = installed["client_id"]
        self.client_secret = installed["client_secret"]
        self.project_id = installed["project_id"]
        if scope not in (SCOPE, WRITER_SCOPE):
            raise DriveError("PROTOCOL", "unsupported scope")
        self.scope = scope
        self.store = store
        self.transport = transport or UrllibTransport()
        self._access = None
        self._expires = 0.0

    @staticmethod
    def pkce():
        verifier = base64.urlsafe_b64encode(secrets.token_bytes(48)).rstrip(b"=").decode()
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        return verifier, challenge

    def authorization_url(self, redirect_uri, state, challenge):
        q = {"client_id": self.client_id, "redirect_uri": redirect_uri, "response_type": "code", "scope": self.scope,
             "code_challenge": challenge, "code_challenge_method": "S256", "access_type": "offline",
             "prompt": "consent", "state": state}
        return f"{AUTH_URL}?{urllib.parse.urlencode(q)}"

    def _token(self, form):
        data = urllib.parse.urlencode(form).encode()
        status, _, body = self.transport.request("POST", TOKEN_URL, {"content-type": "application/x-www-form-urlencoded"},
                                                 data)
        raw = b"".join(body)
        try:
            doc = json.loads(raw)
        except ValueError:
            raise DriveError("PROTOCOL", "token endpoint answer is not JSON") from None
        if status != 200:
            if doc.get("error") in ("invalid_grant", "invalid_client", "unauthorized_client"):
                raise DriveError("REAUTH", doc.get("error"))
            raise DriveError(_classify(status, raw), f"token endpoint HTTP {status}")
        granted = set((doc.get("scope") or "").split())
        if granted and granted != {self.scope}:
            raise DriveError("PROTOCOL", f"granted scopes {sorted(granted)} differ from {self.scope}")
        return doc

    def exchange(self, code, verifier, redirect_uri):
        doc = self._token({"grant_type": "authorization_code", "code": code, "code_verifier": verifier,
                           "redirect_uri": redirect_uri, "client_id": self.client_id, "client_secret": self.client_secret})
        if not doc.get("refresh_token"):
            raise DriveError("PROTOCOL", "no refresh token returned (prompt=consent and access_type=offline expected)")
        self.store.save({"client_id": self.client_id, "project_id": self.project_id,
                         "refresh_token": doc["refresh_token"], "scope": self.scope})
        self._access, self._expires = doc.get("access_token"), time.time() + int(doc.get("expires_in", 0)) - 60

    def access_token(self, force=False):
        if self._access and not force and time.time() < self._expires:
            return self._access
        saved = self.store.load()
        if not saved or saved.get("client_id") != self.client_id or not saved.get("refresh_token") \
                or saved.get("scope", SCOPE) != self.scope:
            raise DriveError("REAUTH", "no stored authorization for this OAuth client")
        doc = self._token({"grant_type": "refresh_token", "refresh_token": saved["refresh_token"],
                           "client_id": self.client_id, "client_secret": self.client_secret})
        self._access, self._expires = doc["access_token"], time.time() + int(doc.get("expires_in", 0)) - 60
        return self._access


class DriveClient:
    """The few read-only Drive v3 calls the Operator commands need."""

    def __init__(self, auth, transport=None):
        self.auth = auth
        self.transport = transport or UrllibTransport()
        self._root = None

    def _get(self, path, params, stream=False):
        url = f"{API}/{path}?{urllib.parse.urlencode(params)}"
        for attempt in (0, 1):
            headers = {"authorization": f"Bearer {self.auth.access_token(force=attempt == 1)}"}
            status, _, body = self.transport.request("GET", url, headers, stream=stream)
            if status == 200:
                return body
            raw = b"".join(body)
            kind = _classify(status, raw)
            if kind != "REAUTH" or attempt == 1:
                raise DriveError(kind, f"HTTP {status}")
        raise DriveError("REAUTH")

    def _json(self, path, params):
        raw = b"".join(self._get(path, params))
        try:
            return json.loads(raw)
        except ValueError:
            raise DriveError("PROTOCOL", "Drive answer is not JSON") from None

    def get(self, file_id, fields=FILE_FIELDS):
        return self._json(f"files/{urllib.parse.quote(file_id, safe='')}", {"fields": fields, "supportsAllDrives": "false"})

    def root_id(self):
        if self._root is None:
            self._root = self.get("root", "id")["id"]
        return self._root

    def account_email(self):
        return (self._json("about", {"fields": "user(emailAddress)"}).get("user") or {}).get("emailAddress", "")

    def download(self, file_id, limit=MAX_BYTES):
        """Yields the bytes of the file's current content; DriveError PROTOCOL beyond ``limit``."""
        total = 0
        for chunk in self._get(f"files/{urllib.parse.quote(file_id, safe='')}", {"alt": "media"}, stream=True):
            total += len(chunk)
            if total > limit:
                raise DriveError("PROTOCOL", "content beyond the size limit")
            yield chunk

    def children(self, folder_id):
        out, token = [], None
        while True:
            params = {"q": f"'{folder_id}' in parents and trashed = false", "fields": "nextPageToken,files(id,name,mimeType)",
                      "pageSize": "1000", "supportsAllDrives": "false"}
            if token:
                params["pageToken"] = token
            doc = self._json("files", params)
            out += doc.get("files", [])
            token = doc.get("nextPageToken")
            if not token:
                return out


class DriveWriter:
    """The export writer (§8.1): ``drive.file`` only. It creates its own folders and uploads into them; it never
    opens anything else, so a folder it did not create answers 404 to it."""

    def __init__(self, auth, transport=None):
        if auth.scope != WRITER_SCOPE:
            raise DriveError("PROTOCOL", "the export writer needs the drive.file credential")
        self.auth = auth
        self.transport = transport or UrllibTransport()

    def _call(self, method, url, headers, data=None):
        for attempt in (0, 1):
            h = dict(headers, authorization=f"Bearer {self.auth.access_token(force=attempt == 1)}")
            status, _, body = self.transport.request(method, url, h, data)
            raw = b"".join(body)
            if status == 200:
                try:
                    return json.loads(raw)
                except ValueError:
                    raise DriveError("PROTOCOL", "Drive answer is not JSON") from None
            kind = _classify(status, raw)
            if kind != "REAUTH" or attempt == 1:
                raise DriveError(kind, f"HTTP {status}")
        raise DriveError("REAUTH")

    def get(self, file_id):
        q = urllib.parse.urlencode({"fields": "id,mimeType,trashed,parents", "supportsAllDrives": "false"})
        return self._call("GET", f"{API}/files/{urllib.parse.quote(file_id, safe='')}?{q}", {})

    def account_email(self):
        q = urllib.parse.urlencode({"fields": "user(emailAddress)"})
        return (self._call("GET", f"{API}/about?{q}", {}).get("user") or {}).get("emailAddress", "")

    def create_folder(self, name, parent):
        meta = {"name": name, "mimeType": FOLDER_MIME, "parents": [parent]}
        q = urllib.parse.urlencode({"fields": "id,parents"})
        return self._call("POST", f"{API}/files?{q}", {"content-type": "application/json; charset=utf-8"},
                          json.dumps(meta).encode())["id"]

    def upload(self, name, parent, data, mime, media=None):
        """One multipart upload; returns the new file's id, head revision, size and checksums. With ``media`` the
        data is sent as that type and Drive converts it to ``mime`` (WP-01 OPS-014: text to a Google Doc)."""
        boundary = f"tfai-{secrets.token_hex(16)}"
        meta = json.dumps({"name": name, "parents": [parent], "mimeType": mime}).encode()
        body = (f"--{boundary}\r\ncontent-type: application/json; charset=utf-8\r\n\r\n".encode() + meta
                + f"\r\n--{boundary}\r\ncontent-type: {media or mime}\r\n\r\n".encode() + data
                + f"\r\n--{boundary}--\r\n".encode())
        q = urllib.parse.urlencode({"uploadType": "multipart",
                                    "fields": "id,headRevisionId,size,md5Checksum,sha256Checksum,parents"})
        return self._call("POST", f"{UPLOAD_API}/files?{q}", {"content-type": f"multipart/related; boundary={boundary}"},
                          body)
