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
import datetime
import hashlib
import json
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
    one fixed statement (static inventory rule: no SQL is passed around)."""

    def __init__(self, conn):
        self.conn = conn

    def _one(self, run):
        try:
            with self.conn.transaction():
                self.conn.execute("SELECT pg_advisory_xact_lock_shared(tfai_backup_lock_key())")
                row = run(self.conn).fetchone()
        except psycopg.Error as e:
            if getattr(e, "sqlstate", None) == "TFA01":
                raise CustodyError(e.diag.message_primary) from None
            raise
        # a Django-managed connection loads jsonb as text (the commands' operator_db); a plain one as objects
        return json.loads(row[0]) if isinstance(row[0], str) else row[0]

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


def now():
    return datetime.datetime.now(datetime.timezone.utc)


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
    db.compliance_check("VERIFIER", batch_id=batch_id)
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
    db.compliance_check("VERIFIER", batch_id=batch_id)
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
    db.compliance_check("VERIFIER", company_id=company_id)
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
    db.compliance_check("VERIFIER", company_id=company_id)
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
    db.compliance_check("VERIFIER", company_id=company_id)
    if role == "EXPORTS":
        db.compliance_check("EXPORT_WRITER", company_id=company_id)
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
    db.compliance_check("EXPORT_WRITER", company_id=company_id)
    db.compliance_check("VERIFIER", company_id=company_id)
    if any(r["company_id"] == str(company_id) and r["role"] == "EXPORTS" for r in db.root_list() or []):
        raise CustodyError("E-EXPORT-ROOT-EXISTS: the company already has an EXPORTS root")
    folder = _writer(writer.create_folder, f"TFAI-Exports-{company_id}", "root")
    return _register_root(db, reader, company_id, "EXPORTS", folder, registered_by)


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
    db.compliance_check("EXPORT_WRITER", export_id=export_id)
    db.compliance_check("VERIFIER", export_id=export_id)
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
        folder = _writer(writer.create_folder, f"export-{export_id}", root["folder_id"])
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
            # REV-022 H2I-B02: the full verifier contract on the copy (M1 = M2 with live chains, current root)
            try:
                db.export_source_check({"export_id": str(export_id), "item": it["item"], "observed": obs})
            except CustodyError as e:
                out.append({"item": it["item"], "ok": False, "reason": str(e)})
                continue
            if len(data) != it["expected_size"]:
                out.append({"item": it["item"], "ok": False, "reason": "E-EXPORT-SOURCE-CHANGED"})
                continue
            name = f"{it['source_id']}"
        # REV-022 H2I-B02: immediately before each upload, the destination's live chain must still end at the
        # company's current EXPORTS root of the bound generation; otherwise nothing more is written
        db.export_destination_check({"export_id": str(export_id), "observed": metadata(chains, dest["folder_id"])})
        up = _writer(writer.upload, name, dest["folder_id"], data, it["media_type"])
        entry = db.export_entry({"export_id": str(export_id), "item": it["item"], "dest_file_id": up["id"],
                                 "upload": {k: up.get(k) for k in ("headRevisionId", "size", "md5Checksum",
                                                                   "sha256Checksum")}})
        out.append(_readback(db, chains, export_id, it["item"], entry["generation"], up["id"], execution))
    return {"export_id": str(export_id), "destination": dest["folder_id"], "execution_id": execution, "items": out}


def export_finalize(db, reader, export_id, actor_email):
    """§8.3: read every latest upload back again in this run, then let the database reconcile the frozen
    inventory against those readbacks (a move or replacement since an earlier readback is seen here)."""
    db.compliance_check("EXPORT_WRITER", export_id=export_id)
    db.compliance_check("VERIFIER", export_id=export_id)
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
