"""Owner-run custody commands (H-2 rev 6 §2.2, §4, §6, §7; Owner amendment A-1).

These functions run on the Owner's computer as Operator commands: they read Google Drive (``sources.drive``)
and hand what they observed to the Operator functions of the database, which decide (chain rule, versions,
identity, results). The database is reached through ``OperatorDB`` (role tfai_migrator), never the runtime.

* ``verify_batch``: for each PENDING candidate of a batch, M1 metadata and complete chain, media read into
  SHA-256 and MD5 (20 MiB limit), M2 metadata and chain, for the Inbox original and the copy independently;
  strict UTF-8 text for text originals, local PDF text extraction; one commit per candidate, idempotent on the
  receipt id generated before the media read.
* ``report_batch``: copies in 30-Processed without a candidate and candidates whose copy is missing; reads only.
* ``sweep``: observes the active binding of each verified source (oldest confirmation first); in RESTORE mode
  the complete inventory, with the bytes of every source a restore obligation depends on.
* ``recover``: a copy placed by the Owner in 30-Processed from the independent backup becomes the next binding.
* ``register_root``: a company's INBOX or PROCESSED root, with the live chains of every current root.
* ``export_root_init``, ``export_write``, ``export_finalize`` (§8): the writer (``drive.file``) creates the company's
  EXPORTS root and each export's destination and uploads; the read-only verifier registers the root, reads the
  destination and every upload back; the database binds and decides (H2R6-N02).
"""
import contextlib
import datetime
import hashlib
import json
import os
import uuid

import psycopg

from . import drive as drive_module
from . import extract
from .drive import MAX_BYTES, DriveError

VERIFIER_VERSION = "tfai-verifier-1"
RECEIPT_SCHEMA_VERSION = 1
TEXT_MEDIA = ("text/csv", "text/plain")


class CustodyError(Exception):
    """A refusal that stops the command; ``str()`` starts with the code."""


def _jsonb(payload):
    return [json.dumps(payload, default=str)]


class OperatorDB:
    """One Operator function call per transaction (autocommit connection as tfai_migrator). Like every Operator
    writer (B-11A, I-14), the transaction holds the shared backup lock, so a backup drains it. Each method runs
    one fixed statement (static inventory rule: no SQL is passed around).

    REV-023 H2I-B03: ``operation`` is the Operator operation this connection runs (``operation_open``); every
    transaction of a call binds to it (``tfai_op_operation_bind``): the compliance lock (shared) to its end, the
    compliance record still the one the operation started under. ``fenced()`` makes one transaction around an
    external write and its record (H2I-B02), holding those locks across the Drive call."""

    def __init__(self, conn):
        self.conn = conn
        self.operation = None
        self.config = None  # the approved client configuration of the command (``_custody_cli.gate``)
        self._fenced = False

    def _enter(self):
        self.conn.execute("SELECT pg_advisory_xact_lock_shared(tfai_backup_lock_key())")
        if self.operation is not None:
            self.conn.execute("SELECT tfai_op_operation_bind(%s::jsonb)",
                              _jsonb({"operation_id": self.operation["operation_id"]}))

    def _one(self, run):
        try:
            with self.conn.transaction():
                if not self._fenced:
                    self._enter()
                row = run(self.conn).fetchone()
        except psycopg.Error as e:
            if getattr(e, "sqlstate", None) == "TFA01":
                raise CustodyError(e.diag.message_primary) from None
            raise
        # a Django-managed connection loads jsonb as text (the commands' operator_db); a plain one as objects
        return json.loads(row[0]) if isinstance(row[0], str) else row[0]

    @contextlib.contextmanager
    def fenced(self):
        """One transaction (the calls inside are its savepoints) holding the shared backup lock, the operation's
        compliance binding, and whatever the calls inside take (the export lock, the registry lock), until the
        block ends: a root registration, a compliance decision or a backup waits for the external write in it."""
        if self._fenced:
            yield
            return
        try:
            with self.conn.transaction():
                self._enter()
                self._fenced = True
                try:
                    yield
                finally:
                    self._fenced = False
        except psycopg.Error as e:
            if getattr(e, "sqlstate", None) == "TFA01":
                raise CustodyError(e.diag.message_primary) from None
            raise

    def operation_open(self, paths, account, client_projects, client_files=None, **scope):
        """REV-023/024 H2I-B03: start an operation: its paths usable for its company now, the local configuration
        (the Google account, the OAuth client project of each client the command constructs and the hash of the
        client file it is constructed from) the latest decision's. The result is kept as ``operation``; its id binds
        every later transaction and every Google request (``guarded``)."""
        self.operation = None
        res = self._one(lambda c: c.execute("SELECT tfai_op_operation_open(%s::jsonb)", _jsonb(
            {"paths": list(paths), "google_account": account, "client_projects": client_projects,
             "client_files": client_files or {}, **{k: str(v) for k, v in scope.items()}})))
        self.operation = res
        return res

    def batch(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_batch(%s::jsonb)", _jsonb(p)))

    def verify_commit(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_source_verify_commit(%s::jsonb)", _jsonb(p)))

    def worklist(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_custody_worklist(%s::jsonb)", _jsonb(p)))

    def sweep_start(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_sweep_start(%s::jsonb)", _jsonb(p)))

    def observe(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_custody_observe(%s::jsonb)", _jsonb(p)))

    def sweep_finish(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_sweep_finish(%s::jsonb)", _jsonb(p)))

    def recover_commit(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_source_recover_commit(%s::jsonb)", _jsonb(p)))

    def root_list(self):
        return self._one(lambda c: c.execute("SELECT tfai_op_root_list()"))

    def root_register(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_root_register(%s::jsonb)", _jsonb(p)))

    def compliance_check(self, path, **scope):
        """§11.2, REV-022 H2I-B03: refuse before any Google access unless the path is PERMITTED for the company
        (``company_id``, or through ``batch_id`` / ``export_id``); returns the decision's account and projects."""
        return self._one(lambda c: c.execute("SELECT tfai_op_compliance_check(%s::jsonb)",
                                             _jsonb({"path": path, **{k: str(v) for k, v in scope.items()}})))

    def export_destination_check(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_destination_check(%s::jsonb)", _jsonb(p)))

    def export_source_check(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_source_check(%s::jsonb)", _jsonb(p)))

    def export_readback_failure(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_readback_failure(%s::jsonb)", _jsonb(p)))

    def export_destination_prepare(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_destination_prepare(%s::jsonb)", _jsonb(p)))

    def export_lock(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_lock(%s::jsonb)", _jsonb(p)))

    def export_root_prepare(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_root_prepare(%s::jsonb)", _jsonb(p)))

    def processed_root_prepare(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_processed_root_prepare(%s::jsonb)", _jsonb(p)))

    def export_get(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_get(%s::jsonb)", _jsonb(p)))

    def export_destination(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_destination(%s::jsonb)", _jsonb(p)))

    def export_entry(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_entry(%s::jsonb)", _jsonb(p)))

    def export_readback(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_readback(%s::jsonb)", _jsonb(p)))

    def export_finalize(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_export_finalize(%s::jsonb)", _jsonb(p)))

    def settings_rendition_due(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_settings_rendition_due(%s::jsonb)", _jsonb(p)))

    def settings_rendition_commit(self, p):
        return self._one(lambda c: c.execute("SELECT tfai_op_settings_rendition_commit(%s::jsonb)", _jsonb(p)))


def now():
    return datetime.datetime.now(datetime.timezone.utc)


CLIENT_FILES = {"reader": "TFAI_DRIVE_CLIENT_FILE", "writer": "TFAI_DRIVE_WRITER_CLIENT_FILE"}
PATH_CLIENTS = {"VERIFIER": "reader", "EXPORT_WRITER": "writer", "OPERATOR_COPY": "writer"}


def client_project(which):
    """The Google Cloud project id of a configured OAuth client file ('' when none is configured)."""
    path = os.environ.get(CLIENT_FILES[which], "")
    if not path:
        return ""
    with open(path, "rb") as fh:
        raw = fh.read()
    try:  # REV-025 H2I-B03: the one strict parser (drive.client_identity)
        return drive_module.client_identity(raw)["installed"]["project_id"]
    except drive_module.ClientConfigError as e:
        raise CustodyError(str(e)) from None


def local_config(clients):
    """The configuration an operation runs with: the Owner's Google account and the clients' project ids."""
    return (os.environ.get("TFAI_DRIVE_ACCOUNT", "").strip().lower(),
            {which: client_project(which) for which in sorted(set(clients))})


@contextlib.contextmanager
def operation(db, paths, **scope):
    """REV-023 H2I-B03: the custody functions run inside one Operator operation. A command pins it before it
    constructs any Google client (``_custody_cli.gate``); a direct call opens one for itself, with the local
    configuration of the clients its paths use, and ends it when the call returns."""
    if db.operation is not None:
        missing = sorted(set(paths) - set(db.operation.get("paths") or []))
        if missing:
            raise CustodyError(f"E-COMPLIANCE-BINDING: the operation does not cover {missing}")
        yield db.operation
        return
    account, projects = local_config(PATH_CLIENTS[p] for p in paths if p in PATH_CLIENTS)
    db.operation_open(paths, account, projects, **scope)
    try:
        yield db.operation
    finally:
        db.operation = None


GUARDED_METHODS = ("get", "root_id", "account_email", "download", "children", "create_folder", "upload")


class Guarded:
    """REV-024 H2I-B03: a Google client of one Operator operation. Every request is made inside a transaction bound
    to the operation (the compliance lock, shared, to the end of the request; the compliance record still the one the
    operation started under), so a decision or a reopen waits for a request in flight, and no request starts after
    one (E-COMPLIANCE-STALE). Inside an upload transaction (``OperatorDB.fenced``) the request is part of it."""

    def __init__(self, client, db):
        self._client, self._db = client, db

    @property
    def auth(self):
        return self._client.auth

    def __getattr__(self, name):
        target = getattr(self._client, name)
        if name not in GUARDED_METHODS:
            return target

        def request(*a, **k):
            if self._db.operation is None:
                raise CustodyError("E-COMPLIANCE-UNBOUND: a Google request outside an Operator operation")
            with self._db.fenced():
                out = target(*a, **k)
                if name == "download":
                    out = list(out)  # the whole bounded read inside the window
                return out
        return request


def guarded(client, db):
    if client is None or (isinstance(client, Guarded) and client._db is db):
        return client
    return Guarded(client, db)


def release_digest():
    """SHA-256 of the verifier source itself (the release binding of a receipt)."""
    h = hashlib.sha256()
    for mod in (__file__, extract.__file__, drive_module.__file__):
        with open(mod, "rb") as fh:
            h.update(fh.read())
    return h.hexdigest()


# ---------------------------------------------------------------- Drive observations
class Chains:
    """Complete chains (§2.2): parent .. top of the Owner's My Drive. REV-022 H2I-B01: every observation reads its
    whole chain live (no ancestor cache), so M1, M2 and every later file see moves made in between."""

    def __init__(self, drive):
        self.drive = drive
        self.my_drive = drive.root_id()

    def folder(self, folder_id):
        return self.drive.get(folder_id, "id,mimeType,trashed,parents,driveId")

    def of(self, meta):
        """(chain, max parent count, outside My Drive) of a file or folder from its metadata."""
        parents = meta.get("parents") or []
        chain, most, outside = [], len(parents), bool(meta.get("driveId"))
        cur = parents[0] if parents else None
        while cur is not None and len(chain) < 100:
            chain.append(cur)
            if cur == self.my_drive:
                return chain, most, outside
            f = self.folder(cur)
            outside = outside or bool(f.get("driveId"))
            ps = f.get("parents") or []
            most = max(most, len(ps))
            cur = ps[0] if ps else None
        return chain, most, True  # never reached the top of My Drive: shared with the Owner, or a shared drive


def metadata(chains, file_id):
    """M1/M2: files.get metadata and the complete chain, in the shape the commit functions compare."""
    meta = chains.drive.get(file_id)
    chain, parents, outside = chains.of(meta)
    m = {"head_revision": meta.get("headRevisionId") or "", "size": str(meta.get("size", "")),
         "mime_type": meta.get("mimeType", ""), "trashed": "true" if meta.get("trashed") else "false",
         "parent_count": str(parents), "shared_drive": "true" if outside else "false", "chain": chain}
    if meta.get("sha256Checksum"):
        m["sha256"] = meta["sha256Checksum"].lower()
    if meta.get("md5Checksum"):
        m["md5"] = meta["md5Checksum"].lower()
    return m


def read(chains, file_id, keep=True):
    """M1, media read (SHA-256, MD5, byte count; 20 MiB limit), M2. Returns (observation, bytes or None)."""
    m1 = metadata(chains, file_id)
    sha, md5, n, parts = hashlib.sha256(), hashlib.md5(), 0, []  # noqa: S324 (Drive's md5Checksum)
    if m1["size"].isdigit() and int(m1["size"]) <= MAX_BYTES and m1["mime_type"] in TEXT_MEDIA + ("application/pdf",):
        for chunk in chains.drive.download(file_id):
            sha.update(chunk)
            md5.update(chunk)
            n += len(chunk)
            if keep:
                parts.append(chunk)
    m2 = metadata(chains, file_id)
    obs = {"file_id": file_id, "m1": m1, "m2": m2, "bytes_read": str(n), "sha256": sha.hexdigest(),
           "md5": md5.hexdigest()}
    return obs, (b"".join(parts) if keep else None)


# ---------------------------------------------------------------- §4.2 verifier


def _local_text(media, data, budget):
    """(text, extraction, reject_reason): strict UTF-8 for text originals (BOM kept, no line-ending
    normalisation), evidence-only PDF text with pypdf in the isolated worker."""
    if media in TEXT_MEDIA:
        try:
            text = data.decode("utf-8")  # strict; 'utf-8' (not 'utf-8-sig') keeps a BOM as U+FEFF
        except UnicodeDecodeError:
            return None, None, "E-TEXT-ENCODING"
        if len(text) > budget.max_chars:
            return text, {"state": "FAILED", "reason": "text exceeds extraction budget"}, ""
        return text, {"state": "OK", "extractor": "utf-8-strict"}, ""
    res = extract.extract("x.pdf", data, budget)
    if res.ok and res.media_type == "application/pdf":
        return res.text, {"state": "OK", "extractor": res.extractor}, ""
    return None, {"state": "FAILED", "reason": res.reason or "no text extracted"}, ""


def _commit(db, payload):
    """One commit; an uncertain outcome (connection lost) is retried once with the same receipt id (H2R3-N04)."""
    try:
        return db.verify_commit(payload)
    except psycopg.OperationalError:
        return db.verify_commit(payload)


def verify_batch(db, drive, batch_id, actor_email, budget, digest=None):
    with operation(db, ["VERIFIER"], batch_id=batch_id):
        return _verify_batch(db, guarded(drive, db), batch_id, actor_email, budget, digest)


def _verify_batch(db, drive, batch_id, actor_email, budget, digest=None):
    batch = db.batch({"batch_id": str(batch_id)})
    if not batch:
        raise CustodyError("E-NOT-FOUND: no such batch")
    roots = batch["roots"]
    if "INBOX" not in roots or "PROCESSED" not in roots:
        raise CustodyError("E-ROOT-MISSING: register the company's INBOX and PROCESSED roots first")
    versions = {"INBOX": roots["INBOX"]["root_version"], "PROCESSED": roots["PROCESSED"]["root_version"]}
    chains = Chains(drive)
    execution = str(uuid.uuid4())
    digest = digest or release_digest()
    out = []
    for cand in batch["candidates"]:
        if cand["integrity"] != "PENDING":
            continue
        receipt = str(uuid.uuid4())  # before the media read
        payload = {"receipt_id": receipt, "execution_id": execution, "source_id": cand["source_id"],
                   "company_id": batch["company_id"], "owner_email": actor_email, "verifier_version": VERIFIER_VERSION,
                   "release_digest": digest, "receipt_schema_version": str(RECEIPT_SCHEMA_VERSION),
                   "root_versions": versions}
        try:
            m1_at = now()
            inbox, _ = read(chains, cand["inbox_file_id"], keep=False)
            copy, data = read(chains, cand["copy_file_id"])
            m2_at = now()
        except DriveError as e:
            if e.kind == "REAUTH":
                raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
            if e.kind in ("NOT_FOUND", "FORBIDDEN"):
                res = _commit(db, dict(payload, reject_reason="E-VERIFY-UNREADABLE"))
                out.append({"source_id": cand["source_id"], **res})
                continue
            out.append({"source_id": cand["source_id"], "skipped": e.kind})  # stays PENDING; run again later
            continue
        payload.update(m1_at=m1_at.isoformat(), m2_at=m2_at.isoformat(), inbox=inbox, copy=copy)
        if data is not None and int(copy["bytes_read"]) == len(data) and data:
            text, extraction, reject = _local_text(cand["media_type"], data, budget)
            if reject:
                payload["reject_reason"] = reject
            if text is not None:
                payload["text"] = text
            if extraction is not None:
                payload["extraction"] = extraction
        if int(copy["m1"]["size"] or 0) > MAX_BYTES:
            payload["reject_reason"] = "E-FMT-SIZE"
        out.append({"source_id": cand["source_id"], **_commit(db, payload)})
    return out


def report_batch(db, drive, batch_id):
    """§4.1 step 4: orphans only; nothing is changed or deleted."""
    with operation(db, ["VERIFIER"], batch_id=batch_id):
        return _report_batch(db, guarded(drive, db), batch_id)


def _report_batch(db, drive, batch_id):
    batch = db.batch({"batch_id": str(batch_id)})
    if not batch:
        raise CustodyError("E-NOT-FOUND: no such batch")
    processed = batch["roots"].get("PROCESSED", {}).get("folder_id")
    if not processed:
        raise CustodyError("E-ROOT-MISSING: no PROCESSED root")
    claimed = {c["copy_file_id"] for c in batch["candidates"] if c["integrity"] != "REJECTED"}
    copies = {f["id"] for f in drive.children(processed) if f.get("mimeType") != "application/vnd.google-apps.folder"}
    missing = []
    for c in batch["candidates"]:
        if c["integrity"] == "REJECTED":
            continue
        try:
            drive.get(c["copy_file_id"], "id,trashed")
        except DriveError as e:
            if e.kind == "REAUTH":
                raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
            if e.kind in ("NOT_FOUND", "FORBIDDEN"):
                missing.append(c["source_id"])
    known = {c["copy_file_id"] for c in batch["candidates"]}
    return {"copies_without_candidate": sorted(copies - known), "candidates_without_copy": sorted(missing),
            "claimed": len(claimed)}


# ---------------------------------------------------------------- §6 sweep


def _observe_file(chains, file_id, with_bytes):
    """The sweep's view of one file: M1 (and the bytes when required) or its access status."""
    try:
        if with_bytes:
            obs, _ = read(chains, file_id, keep=False)
            return obs
        return {"file_id": file_id, "m1": metadata(chains, file_id)}
    except DriveError as e:
        if e.kind == "NOT_FOUND":
            return {"file_id": file_id, "status": "NOT_FOUND"}
        if e.kind == "FORBIDDEN":
            return {"file_id": file_id, "status": "FORBIDDEN"}
        raise


def sweep(db, drive, company_id, max_items=None, restore=False):
    with operation(db, ["VERIFIER"], company_id=company_id):
        return _sweep(db, guarded(drive, db), company_id, max_items, restore)


def _sweep(db, drive, company_id, max_items=None, restore=False):
    wl = db.worklist({"company_id": str(company_id), "max": max_items,
                                "mode": "RESTORE" if restore else "ROUTINE"})
    run = db.sweep_start({"company_id": str(company_id), "mode": wl["mode"], "backup_id": wl.get("backup_id")})
    chains = Chains(drive)
    skipped, results = 0, []
    try:
        for item in wl["items"]:
            try:
                copy = _observe_file(chains, item["copy_file_id"], item["needs_bytes"])
                inbox = _observe_file(chains, item["inbox_file_id"], False) if item["kind"] == "ORIGINAL" else None
            except DriveError as e:
                if e.kind == "REAUTH":
                    raise
                skipped += 1  # 429, 5xx, timeout: no observation written for that file
                continue
            payload = {"sweep_run_id": run["sweep_run_id"], "source_id": item["source_id"],
                       "binding_no": item["binding_no"], "observed_at": now().isoformat(), "copy": copy}
            if inbox is not None:
                payload["inbox"] = inbox
            results.append(db.observe(payload))
    except DriveError:
        db.sweep_finish({"sweep_run_id": run["sweep_run_id"], "skipped": skipped})
        raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
    done = db.sweep_finish({"sweep_run_id": run["sweep_run_id"], "skipped": skipped})
    return {**done, "results": results}


# ---------------------------------------------------------------- §7 recovery


def recover(db, drive, company_id, source_id, local_path, copy_file_id, actor_email, versions, digest=None):
    with operation(db, ["VERIFIER"], company_id=company_id):
        return _recover(db, guarded(drive, db), company_id, source_id, local_path, copy_file_id, actor_email, versions,
                        digest)


def _recover(db, drive, company_id, source_id, local_path, copy_file_id, actor_email, versions, digest=None):
    data = open(local_path, "rb").read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise CustodyError("E-FMT-SIZE: the backup file exceeds 20 MiB")
    chains = Chains(drive)
    receipt = str(uuid.uuid4())
    m1_at = now()
    try:
        copy, _ = read(chains, copy_file_id, keep=False)
    except DriveError as e:
        if e.kind == "REAUTH":
            raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
        raise CustodyError(f"E-VERIFY-UNREADABLE: {e.kind}") from None
    payload = {"receipt_id": receipt, "execution_id": str(uuid.uuid4()), "source_id": str(source_id),
               "company_id": str(company_id), "owner_email": actor_email, "verifier_version": VERIFIER_VERSION,
               "release_digest": digest or release_digest(), "receipt_schema_version": str(RECEIPT_SCHEMA_VERSION),
               "m1_at": m1_at.isoformat(), "m2_at": now().isoformat(), "copy": copy,
               "root_versions": {"PROCESSED": versions["PROCESSED"]},
               "local_sha256": hashlib.sha256(data).hexdigest(), "local_size": str(len(data))}
    try:
        return db.recover_commit(payload)
    except psycopg.OperationalError:
        return db.recover_commit(payload)


# ---------------------------------------------------------------- §2.2 root registration
def register_root(db, drive, company_id, role, folder_id, registered_by):
    if role not in ("INBOX", "PROCESSED"):
        raise CustodyError("E-ROOT-INPUT: EXPORTS is created and registered by the export writer (§8.1)")
    return _register_root(db, drive, company_id, role, folder_id, registered_by)


def _register_root(db, drive, company_id, role, folder_id, registered_by):
    with operation(db, ["VERIFIER", "EXPORT_WRITER"] if role == "EXPORTS" else ["VERIFIER"], company_id=company_id):
        return _register_root_in(db, guarded(drive, db), company_id, role, folder_id, registered_by)


def _register_root_in(db, drive, company_id, role, folder_id, registered_by):
    chains = Chains(drive)
    meta = drive.get(folder_id, "id,mimeType,trashed,parents,driveId")
    chain, parents, outside = chains.of(meta)
    current = {}
    for r in db.root_list() or []:
        try:
            rmeta = drive.get(r["folder_id"], "id,mimeType,trashed,parents,driveId")
        except DriveError as e:
            raise CustodyError(f"E-ROOT-INVENTORY: current root {r['folder_id']} unreadable ({e.kind})") from None
        current[r["folder_id"]] = chains.of(rmeta)[0]
    payload = {"company_id": str(company_id), "role": role, "folder_id": folder_id, "chain": chain,
               "mime_type": meta.get("mimeType", ""), "trashed": "true" if meta.get("trashed") else "false",
               "shared_drive": "true" if outside else "false", "parent_count": str(parents),
               "registered_by": registered_by, "current_chains": current}
    return db.root_register(payload)


# ---------------------------------------------------------------- §8 export
EXPORT_PACKAGE_NAME = "database-package.json"


def _writer(fn, *args):
    """A writer call; a missing permission or a revoked grant is E-EXPORT-WRITER-ACCESS (§8.1)."""
    try:
        return fn(*args)
    except DriveError as e:
        if e.kind in ("REAUTH", "NOT_FOUND", "FORBIDDEN"):
            raise CustodyError(f"E-EXPORT-WRITER-ACCESS: {e.kind}") from None
        raise


def export_root_init(db, reader, writer, company_id, registered_by):
    """Once per company: the writer creates ``TFAI-Exports-<company>`` at the top of My Drive (so it may write
    there), then the read-only verifier registers it as the EXPORTS root (§2.2 checks). A folder the writer did
    not create is never used."""
    with operation(db, ["EXPORT_WRITER", "VERIFIER"], company_id=company_id):
        reader, writer = guarded(reader, db), guarded(writer, db)
        # REV-023/024 H2I-B02: the registry lock (exclusive) and the absence of an EXPORTS root first, then the folder
        # is created and registered in the same transaction
        with db.fenced():
            db.export_root_prepare({"company_id": str(company_id)})
            folder = _writer(writer.create_folder, f"TFAI-Exports-{company_id}", "root")
            return _register_root(db, reader, company_id, "EXPORTS", folder, registered_by)



# ---------------------------------------------------------------- DEV-06H H-02: Operator copy (platform neutrality)
COPY_MEDIA = TEXT_MEDIA + ("application/pdf",)


def processed_root_init(db, reader, writer, company_id, registered_by):
    """Once per company, for an assistant that cannot copy Drive files (OPERATOR_COPY): the writer creates
    ``TFAI-Processed-<company>`` at the top of My Drive (so it may write there), then the read-only verifier registers
    it as the PROCESSED root (§2.2 checks), in one transaction holding the registry lock. Refused when the company
    already has a PROCESSED root."""
    with operation(db, ["OPERATOR_COPY", "VERIFIER"], company_id=company_id):
        reader, writer = guarded(reader, db), guarded(writer, db)
        with db.fenced():
            db.processed_root_prepare({"company_id": str(company_id)})
            folder = _copy_writer(writer.create_folder, f"TFAI-Processed-{company_id}", "root")
            return _register_root_in(db, reader, company_id, "PROCESSED", folder, registered_by)


def _copy_writer(fn, *args):
    try:
        return fn(*args)
    except DriveError as e:
        if e.kind in ("REAUTH", "NOT_FOUND", "FORBIDDEN"):
            raise CustodyError(f"E-COPY-WRITER-ACCESS: {e.kind} (the PROCESSED root must be the one "
                               "tfai_processed_root_init created)") from None
        raise


def drive_copy(db, reader, writer, company_id, inbox_file_id):
    """Copy one file of the company's INBOX root into its PROCESSED root (the step the assistant's Drive connector
    does in Claude, H-02): the verifier reads it (M1, bytes, M2) and checks it is a stable, untrashed file with one
    parent, under the current INBOX root, of a supported type and complete; the writer uploads the same bytes under
    the same name; the verifier reads the copy back and compares. Returns the two file ids for ``source_candidate``.
    Nothing is recorded: the candidate and the verifier (``tfai_source_verify``) check both files again."""
    with operation(db, ["OPERATOR_COPY", "VERIFIER"], company_id=company_id):
        reader, writer = guarded(reader, db), guarded(writer, db)
        roots = {r["role"]: r["folder_id"] for r in db.root_list() or [] if str(r["company_id"]) == str(company_id)}
        if "INBOX" not in roots or "PROCESSED" not in roots:
            raise CustodyError("E-ROOT-MISSING: register the company's INBOX and PROCESSED roots first")
        chains = Chains(reader)
        obs, data = read(chains, inbox_file_id)
        m1, m2 = obs["m1"], obs["m2"]
        if m1 != m2:
            raise CustodyError("E-COPY-SOURCE: the file changed while it was read; try again")
        if m1["trashed"] == "true" or m1["shared_drive"] == "true" or m1["parent_count"] != "1":
            raise CustodyError("E-COPY-SOURCE: trashed, in a shared drive or with more than one parent")
        if roots["INBOX"] not in m1["chain"] or roots["PROCESSED"] in m1["chain"]:
            raise CustodyError("E-COPY-SOURCE: the file is not under the company's INBOX root")
        if m1["mime_type"] not in COPY_MEDIA:
            raise CustodyError(f"E-COPY-MEDIA: {m1['mime_type']} is not a supported type (CSV, plain text, PDF)")
        if not m1["size"].isdigit() or obs["bytes_read"] != m1["size"] or data is None:
            raise CustodyError("E-COPY-SOURCE: incomplete read (size limit 20 MiB)")
        name = reader.get(inbox_file_id, "id,name").get("name") or f"{inbox_file_id}"
        up = _copy_writer(writer.upload, name, roots["PROCESSED"], data, m1["mime_type"])
        back, _ = read(chains, up["id"], keep=False)
        if back["sha256"] != obs["sha256"] or roots["PROCESSED"] not in back["m2"]["chain"]:
            raise CustodyError(f"E-COPY-READBACK: the copy {up['id']} differs from the INBOX file; trash it and retry")
        return {"company_id": str(company_id), "inbox_file_id": inbox_file_id, "copy_file_id": up["id"], "name": name,
                "media_type": m1["mime_type"], "size": m1["size"], "sha256": obs["sha256"]}

def _readback(db, chains, export_id, item, generation, file_id, execution):
    try:
        obs, _ = read(chains, file_id, keep=False)
    except DriveError as e:
        if e.kind == "REAUTH":
            raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
        if e.kind in ("NOT_FOUND", "FORBIDDEN"):
            # REV-022 H2I-B02: recorded as a failed readback, so an earlier success is no longer current
            return db.export_readback_failure({"export_id": str(export_id), "item": item, "generation": generation,
                                               "execution_id": execution, "reason": f"E-EXPORT-READBACK-{e.kind}"})
        raise
    return db.export_readback({"export_id": str(export_id), "item": item, "generation": generation,
                               "execution_id": execution, "observed": obs})


def export_write(db, reader, writer, export_id):
    """Upload every exportable item of a frozen export into its bound destination and read each back.
    Resumable: the destination is bound once; an item whose latest upload already has a current readback is
    left alone; otherwise the latest upload is read back, and uploaded again (next generation) if that fails."""
    with operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=export_id):
        return _export_write(db, guarded(reader, db), guarded(writer, db), export_id)


def _export_write(db, reader, writer, export_id):
    x = db.export_get({"export_id": str(export_id)})
    if not x:
        raise CustodyError("E-NOT-FOUND: no such export")
    root = x["exports_root"]
    if not root:
        raise CustodyError("E-ROOT-MISSING: run tfai_export_root_init for the company first")
    _writer(writer.get, root["folder_id"])  # access check before anything is written (§8.1)
    chains = Chains(reader)
    dest = x["destination"]
    if dest is None:
        # REV-023/024 H2I-B02: the export and registry locks and the current EXPORTS root first; the folder is created
        # under that root and bound in the same transaction
        with db.fenced():
            current = db.export_destination_prepare({"export_id": str(export_id)})
            folder = _writer(writer.create_folder, f"export-{export_id}", current["folder_id"])
            meta = metadata(chains, folder)
            dest = db.export_destination({"export_id": str(export_id), "folder_id": folder, "observed": meta})
    else:
        _writer(writer.get, dest["folder_id"])
    execution = str(uuid.uuid4())
    out = []
    for it in x["items"]:
        if it["state"] != "EXPORTABLE" or it["readback_current"]:
            out.append({"item": it["item"], "state": it["state"], "skipped": True})
            continue
        if it["entry"]:
            rb = _readback(db, chains, export_id, it["item"], it["entry"]["generation"], it["entry"]["dest_file_id"],
                           execution)
            if rb.get("ok"):
                out.append(rb)
                continue
        if it["item"] == "PACKAGE":
            data, name = x["package_text"].encode("utf-8"), EXPORT_PACKAGE_NAME
        else:
            try:
                obs, data = read(chains, it["copy_file_id"])
            except DriveError as e:
                if e.kind == "REAUTH":
                    raise CustodyError("E-DRIVE-REAUTH: sign in again with tfai_drive_login") from None
                out.append({"item": it["item"], "ok": False, "reason": f"E-EXPORT-SOURCE-{e.kind}"})
                continue
            if len(data) != it["expected_size"]:
                out.append({"item": it["item"], "ok": False, "reason": "E-EXPORT-SOURCE-CHANGED"})
                continue
            name = f"{it['source_id']}"
        # REV-022/023/024 H2I-B02: one transaction per upload: first the export lock and the registry lock (shared),
        # then the destination observed live under the current EXPORTS root of its bound generation, then (a source
        # item) the full verifier contract on the copy just read under the current PROCESSED root and the active
        # binding (with the company's identity lock), then the upload and its entry. A root registration, a recovery
        # or a compliance decision waits for the upload in flight; every later step sees it.
        refused = None
        with db.fenced():
            db.export_lock({"export_id": str(export_id)})
            db.export_destination_check({"export_id": str(export_id), "observed": metadata(chains, dest["folder_id"])})
            if it["item"] != "PACKAGE":
                try:
                    db.export_source_check({"export_id": str(export_id), "item": it["item"], "observed": obs})
                except CustodyError as e:
                    refused = str(e)
            if refused is None:
                up = _writer(writer.upload, name, dest["folder_id"], data, it["media_type"])
                entry = db.export_entry({"export_id": str(export_id), "item": it["item"], "dest_file_id": up["id"],
                                         "upload": {k: up.get(k) for k in ("headRevisionId", "size", "md5Checksum",
                                                                           "sha256Checksum")}})
        if refused is not None:
            out.append({"item": it["item"], "ok": False, "reason": refused})
            continue
        out.append(_readback(db, chains, export_id, it["item"], entry["generation"], up["id"], execution))
    return {"export_id": str(export_id), "destination": dest["folder_id"], "execution_id": execution, "items": out}


def export_finalize(db, reader, export_id, actor_email):
    """§8.3: read every latest upload back again in this run, then let the database reconcile the frozen
    inventory against those readbacks (a move or replacement since an earlier readback is seen here)."""
    with operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=export_id):
        return _export_finalize(db, guarded(reader, db), export_id, actor_email)


def _export_finalize(db, reader, export_id, actor_email):
    x = db.export_get({"export_id": str(export_id)})
    if not x:
        raise CustodyError("E-NOT-FOUND: no such export")
    chains = Chains(reader)
    execution = str(uuid.uuid4())
    for it in x["items"]:
        if it["state"] == "EXPORTABLE" and it["entry"]:
            _readback(db, chains, export_id, it["item"], it["entry"]["generation"], it["entry"]["dest_file_id"],
                      execution)
    return db.export_finalize({"export_id": str(export_id), "execution_id": execution, "owner_email": actor_email})


# ---------------------------------------------------------------- WP-01 OPS-014: settings rendition (FU-28)
GOOGLE_DOC = "application/vnd.google-apps.document"


def settings_render(db, reader, writer, company_id):
    """Write the rendition of the company's ACCEPTED settings version as a Google Doc into its EXPORTS root (the
    drive.file writer uploads text and Drive converts it), observe it with the read-only verifier and record it with
    the version number. A version already rendered is left alone; a pending version is never rendered. The Doc is
    an output only: nothing here or elsewhere reads it back (FU-4: the settings change only by a confirmed version)."""
    with operation(db, ["EXPORT_WRITER", "VERIFIER"], company_id=company_id):
        reader, writer = guarded(reader, db), guarded(writer, db)
        due = db.settings_rendition_due({"company_id": str(company_id)})
        if due["version_no"] is None:
            raise CustodyError("E-SETTINGS-NONE: the company has no accepted settings version")
        if due["rendition"] is not None:
            return {"written": False, "version_no": due["version_no"], "doc_id": due["rendition"]["doc_id"]}
        root = due["exports_root"]
        if not root:
            raise CustodyError("E-ROOT-MISSING: run tfai_export_root_init for the company first")
        _writer(writer.get, root["folder_id"])  # access check before anything is written (§8.1)
        with db.fenced():
            up = _writer(writer.upload, due["name"], root["folder_id"], due["text"].encode("utf-8"), GOOGLE_DOC,
                         "text/plain; charset=utf-8")
            meta = reader.get(up["id"])
            rec = db.settings_rendition_commit({
                "company_id": str(company_id), "version_no": due["version_no"], "text_sha256": due["text_sha256"],
                "doc_id": up["id"], "doc_name": due["name"],
                "observed": {"mime_type": meta.get("mimeType"), "trashed": bool(meta.get("trashed")),
                             "parents": list(meta.get("parents") or [])}})
        return {"written": rec["recorded"], "version_no": due["version_no"], "doc_id": up["id"]}

