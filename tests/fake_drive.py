"""A synthetic Google Drive with the interface of ``sources.drive.DriveClient`` (H-2 tests).

Folders and files live in memory; ids are synthetic. Faults are injected per file id: an HTTP-like error
kind (``NOT_FOUND``, ``FORBIDDEN``, ``TRANSIENT``, ``REAUTH``), a change of content or metadata between the
verifier's M1 and M2 (``on_download``), a short read, or a missing provider checksum. Nothing leaves the
process. Synthetic data only.
"""
import hashlib
import secrets

from sources.drive import DriveError

FOLDER = "application/vnd.google-apps.folder"


class FakeDrive:
    def __init__(self, my_drive, account="owner@synthetic.invalid"):
        self.my_drive = my_drive
        self.account = account
        self.nodes = {my_drive: {"id": my_drive, "mimeType": FOLDER, "parents": [], "trashed": False}}
        self.data = {}
        self.errors = {}          # file id -> DriveError kind (raised by get and download)
        self.download_errors = {}  # file id -> kind raised by download only
        self.on_download = {}     # file id -> callable(fake) run after the bytes are read (M1 != M2 cases)
        self.short = set()        # file ids whose download stops one byte early
        self.no_checksum = set()  # file ids for which Drive returns no md5/sha256 checksum
        self.calls = []

    # ------------------------------------------------------------ building the drive
    def add_folder(self, folder_id, parent, **extra):
        if parent not in self.nodes:
            self.add_folder(parent, self.my_drive)
        self.nodes[folder_id] = {"id": folder_id, "mimeType": FOLDER, "parents": [parent], "trashed": False, **extra}
        return folder_id

    def add_chain(self, chain):
        """``chain`` = [folder, parent, ..., my_drive]: create each folder under the next one."""
        for i in range(len(chain) - 2, -1, -1):
            if chain[i] not in self.nodes:
                self.add_folder(chain[i], chain[i + 1])

    def add_file(self, file_id, parent, data, mime, revision=None):
        self.nodes[file_id] = {"id": file_id, "mimeType": mime, "parents": [parent], "trashed": False,
                               "headRevisionId": revision or f"rev-{secrets.token_hex(4)}"}
        self.data[file_id] = data
        return file_id

    def set_content(self, file_id, data):
        self.data[file_id] = data
        self.nodes[file_id]["headRevisionId"] = f"rev-{secrets.token_hex(4)}"

    def move(self, node_id, parent):
        self.nodes[node_id]["parents"] = [parent]

    def trash(self, node_id):
        self.nodes[node_id]["trashed"] = True

    # ------------------------------------------------------------ DriveClient interface
    def _err(self, file_id):
        kind = self.errors.get(file_id)
        if kind:
            raise DriveError(kind, "injected")

    def get(self, file_id, fields=""):
        self.calls.append(("get", file_id))
        if file_id == "root":
            return {"id": self.my_drive}
        self._err(file_id)
        n = self.nodes.get(file_id)
        if n is None:
            raise DriveError("NOT_FOUND", "HTTP 404")
        out = dict(n)
        if n["mimeType"] != FOLDER:
            d = self.data[file_id]
            out["size"] = str(len(d))
            if file_id not in self.no_checksum:
                out["md5Checksum"] = hashlib.md5(d).hexdigest()  # noqa: S324 (Drive's md5Checksum)
                out["sha256Checksum"] = hashlib.sha256(d).hexdigest()
        return out

    def root_id(self):
        return self.my_drive

    def account_email(self):
        return self.account

    def download(self, file_id, limit=20 * 1024 * 1024):
        self.calls.append(("download", file_id))
        self._err(file_id)
        kind = self.download_errors.get(file_id)
        if kind:
            raise DriveError(kind, "injected")
        if file_id not in self.data:
            raise DriveError("NOT_FOUND", "HTTP 404")
        d = self.data[file_id]
        if file_id in self.short:
            d = d[:-1]
        if len(d) > limit:
            raise DriveError("PROTOCOL", "content beyond the size limit")
        for i in range(0, len(d), 7):
            yield d[i:i + 7]
        hook = self.on_download.pop(file_id, None)
        if hook:
            hook(self)

    def children(self, folder_id):
        self._err(folder_id)
        return [{"id": n["id"], "name": n["id"], "mimeType": n["mimeType"]} for n in self.nodes.values()
                if folder_id in (n.get("parents") or []) and not n.get("trashed")]
