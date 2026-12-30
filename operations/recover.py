"""Recovery tool for TFAI-BACKUP-3 sets (FSD 1.0 FU-8, FU-33 (b) step 3; TFAI-BDR-S3-001 §§8 to 11, recovery steps
1 to 11; OPS-015; OPS-003 and NFR-006 mechanism). Run by the Operator on a workstation, never by the Worker or K4:

  list_sets      the sets in a local copy of the Drive folder TFAI-Backups/ (markers and manifests only)
  read_set       step 2 and 3: exactly one marker named after the folder, manifest SHA-256 equal to the marker, strict
                 manifest schema, contiguous part numbering, strict file list (only <set>.RESTORE_VERIFIED.json may be
                 added, BDR §12), every ciphertext SHA-256 and size equal to the manifest
  decrypt_set    step 4 to 6: the offline private key in a GnuPG home of its own (0700, removed afterwards), its
                 fingerprint equal to the set's, every part decrypted into the private working directory, plaintext
                 SHA-256, row count and one JSON object per line checked
  restore        step 7 to 11: into a fresh isolated database (TFAI_RECOVER_TARGET_URL, the release table owner
                 tfai_migrator), checked first (schema fingerprint, schema head, migrations, class list, capacity),
                 then tfai_bk.restore_begin (committed: the target is marked used), one transaction of restore_prepare,
                 restore_load per part and restore_finish (BDR §10), then the read-back of steps 10 and 11. A failed
                 load marks the target FAILED; it is dropped and created again, never reused

A set is checked completely before the target is touched: a wrong key, a damaged, missing or extra file, a gap in the
part numbers, a table missing from the set (E-BK-COVERAGE) or a set of another format (E-BK-FORMAT) leaves the target
unused. The output record (TFAI-RESTORE-VERIFICATION-1) carries the data digest and, for verify-company, the company's
per-table row counts and content hashes (FU-33 step 3); the K3 side that records RESTORE_VERIFIED is WP-09a increment D.

readable_copy  for a reset request (FU-33 (b): "the ZIP is still written beside the set as a readable copy"): after a
               verified restore, the company's rows of the set in the R0 full export layout (README.md, company.json,
               members.json, tables/<table>.jsonl, manifest.json, SHA256SUMS; the tables the R0 export selects, read
               from the decrypted set, never from the database in use), as one deterministic ZIP
               <set>.<company>.readable.zip written beside the set's folder in TFAI-Backups/. It is a copy to read,
               never a recovery basis (E-BK-FORMAT) and never inside the set's folder (strict file list)

Every error starts with its code. Synthetic data only in tests."""
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import uuid
import zipfile
from contextlib import contextmanager
from pathlib import Path

import psycopg

FORMAT = "TFAI-BACKUP-3"
MARKER_FORMAT = "TFAI-BACKUP-3-COMPLETE"
RECORD_FORMAT = "TFAI-RESTORE-VERIFICATION-1"
FOLDER = "TFAI-Backups"
VERIFIED_SUFFIX = ".RESTORE_VERIFIED.json"
EXPORTED = ("BUSINESS_HISTORY", "REINIT")
EXCLUDED = ("EPHEMERAL_SESSION", "LIVE_SESSION", "EPHEMERAL_NONCE", "EPHEMERAL_CALL", "CREDENTIAL")
MARKER_KEYS = {"format", "set_id", "manifest_sha256"}
MANIFEST_KEYS = {"format", "format_version", "set_id", "created_at", "snapshot", "key_fingerprint", "key_id",
                 "batch_rows", "instance", "schema_head", "schema", "migrations", "deployment", "last_audit_id",
                 "data_sha256", "tables", "sequences", "excluded_tables", "part_count", "cipher_bytes"}
INSTANCE_KEYS = {"instance_uid", "instance_epoch", "deploy_epoch", "data_class", "mode"}
TABLE_KEYS = {"class", "rows", "primary_key", "parts"}
PART_KEYS = {"file", "part_no", "rows", "plain_sha256", "cipher_sha256", "cipher_bytes"}
SEQUENCE_KEYS = {"last_value", "is_called", "increment_by"}
NAME = re.compile(r"^[a-z_][a-z0-9_]{0,62}$")
HEX64 = re.compile(r"^[0-9a-f]{64}$")
COPY_FORMAT = "TFAI-READABLE-COPY-1"
COPY_SUFFIX = ".readable.zip"
COPY_NAME = re.compile(r"^([0-9a-f-]{36})\.([0-9a-f-]{36})\.readable\.zip$")
COPY_DATE = (1980, 1, 1, 0, 0, 0)  # fixed member times: the same set and company give the same bytes
NON_EXECUTABLE = ("tfai_confirmation", "tfai_skill_activation", "tfai_template_activation")
# the R0 export's secret scan (operations/sql/b20_export.sql tfai_export_secret_found), plus the set's sentinel value
SECRET = re.compile(r"(pbkdf2_sha256\$|argon2\$argon2|bcrypt\$|md5\$[A-Za-z0-9]{6,}\$|AGE-SECRET-KEY-1|"
                    r"-----BEGIN [A-Z ]*PRIVATE KEY)")
# the tables of the R0 full export (b20_export.sql): company-scoped tables under row security whose every column the
# tool role reads; the company row and the invitations go to company.json and members.json (no token hashes)
COPY_TABLES_SQL = """
  SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname LIKE 'tfai\\_%%' AND c.relrowsecurity
     AND c.relname NOT IN ('tfai_company', 'tfai_invitation')
     AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped)
     AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
                       AND NOT has_column_privilege('tfai_svc', c.oid, a.attnum, 'SELECT'))
   ORDER BY c.relname"""
AGE_MAGIC = b"age-encryption.org/v1"
ZIP_MAGIC = b"PK\x03\x04"


class RecoverError(Exception):
    """A fail-closed refusal; ``str()`` starts with the error code."""


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def _set_id(text):
    try:
        return str(uuid.UUID(str(text)))
    except ValueError:
        raise RecoverError(f"E-RECOVER-SET: {text!r} is not a set id") from None


@contextmanager
def workdir():
    """A private working directory (0700) for the GnuPG home and the plaintext, always removed."""
    path = Path(tempfile.mkdtemp(prefix="tfai-recover-"))
    os.chmod(path, 0o700)
    try:
        yield path
    finally:
        shutil.rmtree(path, ignore_errors=True)


# ---------------------------------------------------------------------------------------------- format and folder
def sniff(path):
    """E-BK-FORMAT for anything that is not a TFAI-BACKUP-3 set folder: a TFAI-BACKUP-2 archive (age) is restored with
    tfai_restore (BDR §7); a ZIP (R0 export) is not a backup at all."""
    p = Path(path)
    if p.is_dir():
        return "FOLDER"
    if not p.is_file():
        raise RecoverError(f"E-RECOVER-SET: {p} does not exist")
    with open(p, "rb") as fh:
        head = fh.read(64)
    if head.startswith(AGE_MAGIC):
        raise RecoverError("E-BK-FORMAT: TFAI-BACKUP-2 archive (age): restore it with tfai_restore (BDR §7); "
                           "tfai_recover reads TFAI-BACKUP-3 set folders only")
    if head.startswith(ZIP_MAGIC):
        raise RecoverError("E-BK-FORMAT: a ZIP file (R0 export) is not a backup set; tfai_recover reads TFAI-BACKUP-3 "
                           "set folders only")
    raise RecoverError("E-BK-FORMAT: not a TFAI-BACKUP-3 set folder")


def set_dir(folder, set_ref):
    """The folder of one set: ``set_ref`` is a set id under ``folder`` (the TFAI-Backups folder or its parent), or a
    path to the set's own folder. A file is sniffed for its format."""
    ref = Path(str(set_ref))
    if ref.exists() or os.sep in str(set_ref):
        sniff(ref)
        return ref, _set_id(ref.name)
    sid = _set_id(set_ref)
    root = Path(folder)
    for cand in (root / sid, root / FOLDER / sid):
        if cand.exists():
            sniff(cand)
            return cand, sid
    raise RecoverError(f"E-RECOVER-SET: no folder {sid} under {root}")


def list_sets(folder):
    """The sets in a TFAI-Backups folder, newest first: complete sets with their manifest figures, folders without a
    marker as INCOMPLETE, anything else as NOT_A_SET. Nothing is decrypted."""
    root = Path(folder)
    if (root / FOLDER).is_dir():
        root = root / FOLDER
    if not root.is_dir():
        raise RecoverError(f"E-RECOVER-SET: {folder} is not a folder")
    out = []
    for p in sorted(root.iterdir()):
        entry = {"name": p.name}
        copy = COPY_NAME.match(p.name)
        if copy and p.is_file():
            data = p.read_bytes()
            entry.update(state="READABLE_COPY", set_id=copy.group(1), company_id=copy.group(2), bytes=len(data),
                         sha256=sha256(data))
            out.append(entry)
            continue
        try:
            sniff(p)
            sid = _set_id(p.name)
            marker = p / f"{sid}.COMPLETE"
            if not marker.is_file():
                entry["state"] = "INCOMPLETE"
            else:
                m = json.loads((p / f"{sid}.manifest.json").read_bytes())
                entry.update(state="COMPLETE", set_id=sid, created_at=m.get("created_at"), format=m.get("format"),
                             schema_head=m.get("schema_head"), part_count=m.get("part_count"),
                             cipher_bytes=m.get("cipher_bytes"),
                             rows=sum(t.get("rows", 0) for t in m.get("tables", {}).values()),
                             restore_verified=(p / f"{sid}{VERIFIED_SUFFIX}").is_file())
        except (RecoverError, OSError, ValueError) as exc:
            entry.update(state="NOT_A_SET", reason=str(exc))
        out.append(entry)
    created = {e["set_id"]: e["created_at"] for e in out if e.get("state") == "COMPLETE"}
    out.sort(key=lambda e: (e.get("created_at") or created.get(e.get("set_id")) or "", e["state"] != "READABLE_COPY"),
             reverse=True)
    return out


def _bad_manifest(why):
    return RecoverError(f"E-RECOVER-MANIFEST: {why}")


def check_manifest(m, sid):
    """Strict schema of a TFAI-BACKUP-3 manifest (format version 1) as K3's materialize writes it."""
    if not isinstance(m, dict):
        raise _bad_manifest("not a JSON object")
    if m.get("format") != FORMAT:
        raise RecoverError(f"E-BK-FORMAT: the manifest is {m.get('format')!r}, not {FORMAT}")
    if m.get("format_version") != 1:
        raise RecoverError(f"E-BK-FORMAT: {FORMAT} version {m.get('format_version')!r} is not supported")
    if set(m) != MANIFEST_KEYS:
        raise _bad_manifest(f"keys differ (missing {sorted(MANIFEST_KEYS - set(m))}, extra {sorted(set(m) - MANIFEST_KEYS)})")
    if m["set_id"] != sid:
        raise _bad_manifest(f"set id {m['set_id']} in the folder of {sid}")
    if not isinstance(m["instance"], dict) or set(m["instance"]) != INSTANCE_KEYS:
        raise _bad_manifest("instance binding")
    _set_id(m["instance"]["instance_uid"])
    if not HEX64.match(str(m["data_sha256"])) or not isinstance(m["schema"], dict) \
            or not HEX64.match(str(m["schema"].get("schema_sha256"))):
        raise _bad_manifest("data or schema digest")
    if not isinstance(m["schema_head"], int) or not isinstance(m["migrations"], list):
        raise _bad_manifest("schema head or migrations")
    if not isinstance(m["tables"], dict) or not m["tables"] or not isinstance(m["excluded_tables"], dict):
        raise _bad_manifest("table lists")
    if set(m["tables"]) & set(m["excluded_tables"]):
        raise _bad_manifest("a table is both exported and excluded")
    for tbl, cls in m["excluded_tables"].items():
        if not NAME.match(tbl) or cls not in EXCLUDED:
            raise _bad_manifest(f"excluded table {tbl!r} ({cls!r})")
    if not isinstance(m["sequences"], dict):
        raise _bad_manifest("sequences")
    for name, s in m["sequences"].items():
        if not NAME.match(name) or not isinstance(s, dict) or set(s) != SEQUENCE_KEYS \
                or not isinstance(s["last_value"], int) or not isinstance(s["is_called"], bool):
            raise _bad_manifest(f"sequence {name!r}")
    files, nparts, nbytes = {}, 0, 0
    for tbl, t in m["tables"].items():
        if not NAME.match(tbl) or not isinstance(t, dict) or set(t) != TABLE_KEYS or t["class"] not in EXPORTED:
            raise _bad_manifest(f"table {tbl!r}")
        if not isinstance(t["rows"], int) or t["rows"] < 0 or not isinstance(t["parts"], list):
            raise _bad_manifest(f"table {tbl}: rows or parts")
        rows = 0
        for i, p in enumerate(t["parts"]):
            if not isinstance(p, dict) or set(p) != PART_KEYS:
                raise _bad_manifest(f"table {tbl}: part {i} keys")
            if p["part_no"] != i:
                raise _bad_manifest(f"table {tbl}: part numbers are not 0..{len(t['parts']) - 1} in order (gap or duplicate)")
            want = f"{sid}.{tbl}.{i:05d}.pgp"
            if p["file"] != want:
                raise _bad_manifest(f"table {tbl}: part {i} file {p['file']!r}, expected {want}")
            if not (isinstance(p["rows"], int) and p["rows"] > 0 and isinstance(p["cipher_bytes"], int)
                    and HEX64.match(str(p["plain_sha256"])) and HEX64.match(str(p["cipher_sha256"]))):
                raise _bad_manifest(f"table {tbl}: part {i} figures")
            rows += p["rows"]
            nbytes += p["cipher_bytes"]
            files[p["file"]] = (tbl, p)
        if rows != t["rows"]:
            raise _bad_manifest(f"table {tbl}: parts hold {rows} rows, the table lists {t['rows']}")
        nparts += len(t["parts"])
    if m["part_count"] != nparts or m["cipher_bytes"] != nbytes:
        raise _bad_manifest(f"part count or size ({m['part_count']}/{nparts}, {m['cipher_bytes']}/{nbytes})")
    return files


def read_set(folder, set_ref):
    """BDR §11 steps 2 and 3. Returns the set's folder, id, manifest, manifest SHA-256 and {file: (table, part)}."""
    d, sid = set_dir(folder, set_ref)
    names = {p.name for p in d.iterdir()}
    markers = sorted(n for n in names if n.endswith(".COMPLETE"))
    if markers != [f"{sid}.COMPLETE"]:
        raise RecoverError(f"E-RECOVER-MARKER: {sid} needs exactly one marker {sid}.COMPLETE, found {markers}")
    try:
        marker = json.loads((d / markers[0]).read_bytes())
    except ValueError:
        raise RecoverError(f"E-RECOVER-MARKER: {sid} marker is not JSON") from None
    if not isinstance(marker, dict) or set(marker) != MARKER_KEYS or marker["format"] != MARKER_FORMAT \
            or marker["set_id"] != sid:
        raise RecoverError(f"E-RECOVER-MARKER: {sid} marker is not a {MARKER_FORMAT} marker of this set")
    mname = f"{sid}.manifest.json"
    if mname not in names:
        raise RecoverError(f"E-RECOVER-FILES: {sid} has no manifest")
    mbytes = (d / mname).read_bytes()
    msha = sha256(mbytes)
    if msha != marker["manifest_sha256"]:
        raise RecoverError(f"E-RECOVER-MANIFEST: {sid} manifest SHA-256 {msha} differs from the marker's")
    try:
        manifest = json.loads(mbytes)
    except ValueError:
        raise _bad_manifest("not JSON") from None
    files = check_manifest(manifest, sid)
    allowed = set(files) | {markers[0], mname, f"{sid}{VERIFIED_SUFFIX}"}
    missing, extra = sorted(set(files) - names), sorted(names - allowed)
    if missing or extra:
        raise RecoverError(f"E-RECOVER-FILES: {sid} missing {missing} extra {extra}")
    for name, (tbl, p) in sorted(files.items()):
        data = (d / name).read_bytes()
        if len(data) != p["cipher_bytes"] or sha256(data) != p["cipher_sha256"]:
            raise RecoverError(f"E-RECOVER-CHECKSUM: {name} differs from the manifest")
    return {"dir": d, "set_id": sid, "manifest": manifest, "manifest_sha256": msha, "files": files}


# ---------------------------------------------------------------------------------------------- decryption
class Gpg:
    """The offline private key in a GnuPG home of its own inside the working directory (BDR §8)."""

    def __init__(self, home, key_file, passphrase_file=None):
        self.home = Path(home)
        self.home.mkdir(mode=0o700)
        self.env = dict(os.environ, GNUPGHOME=str(self.home))
        self.loopback = ["--pinentry-mode", "loopback", "--passphrase-file", str(passphrase_file)] if passphrase_file else []
        res = self._gpg(*self.loopback, "--import", str(key_file))
        if res.returncode:
            raise RecoverError("E-RECOVER-KEY: gpg cannot import the private key file")
        cols = self._gpg("--with-colons", "--list-secret-keys").stdout.decode("utf-8", "replace")
        self.fingerprints = {line.split(":")[9].upper() for line in cols.splitlines() if line.startswith("fpr:")}
        if not self.fingerprints:
            raise RecoverError("E-RECOVER-KEY: the key file holds no private key")

    def _gpg(self, *args, data=None):
        return subprocess.run(["gpg", "--batch", "--quiet", "--no-tty", *args], input=data, env=self.env,
                              capture_output=True, timeout=300)

    def decrypt(self, data, name):
        res = self._gpg(*self.loopback, "--decrypt", data=data)
        if res.returncode:
            raise RecoverError(f"E-RECOVER-DECRYPT: {name} cannot be decrypted with the given private key")
        return res.stdout

    def close(self):
        subprocess.run(["gpgconf", "--kill", "all"], env=self.env, capture_output=True, timeout=60)


def decrypt_set(s, key_file, passphrase_file, wd):
    """BDR §11 steps 4 to 6 into ``wd``: key fingerprint, then every part, its plaintext SHA-256 and rows. Returns
    {table: [plaintext file, ...]} and the plaintext size."""
    m = s["manifest"]
    gpg = Gpg(wd / "gnupg", key_file, passphrase_file)
    try:
        if str(m["key_fingerprint"]).upper() not in gpg.fingerprints:
            raise RecoverError(f"E-RECOVER-KEY: the set is encrypted to {m['key_fingerprint']}; the key file holds "
                               f"{sorted(gpg.fingerprints)}")
        plain_dir = wd / "plain"
        plain_dir.mkdir(mode=0o700)
        out, total = {}, 0
        for tbl in sorted(m["tables"]):
            out[tbl] = []
            for p in m["tables"][tbl]["parts"]:
                plain = gpg.decrypt((s["dir"] / p["file"]).read_bytes(), p["file"])
                if sha256(plain) != p["plain_sha256"]:
                    raise RecoverError(f"E-RECOVER-PLAINTEXT: {p['file']} plaintext SHA-256 differs from the manifest")
                text = plain.decode("utf-8")
                lines = text.split("\n")
                if lines[-1] != "" or len(lines) - 1 != p["rows"]:
                    raise RecoverError(f"E-RECOVER-PLAINTEXT: {p['file']} holds {len(lines) - 1} rows, the manifest {p['rows']}")
                for line in lines[:-1]:
                    if not isinstance(json.loads(line), dict):
                        raise RecoverError(f"E-RECOVER-PLAINTEXT: {p['file']} holds a row that is not a JSON object")
                f = plain_dir / (p["file"][:-4] + ".jsonl")
                f.write_bytes(plain)
                total += len(plain)
                out[tbl].append(f)
        return out, total
    except ValueError as exc:
        raise RecoverError(f"E-RECOVER-PLAINTEXT: {type(exc).__name__}") from None
    finally:
        gpg.close()


def check_decrypt(folder, set_ref, key_file, passphrase_file=None):
    """Steps 2 to 6 without a target: the set read, every part decrypted and checked, the plaintext removed."""
    s = read_set(folder, set_ref)
    with workdir() as wd:
        plain, plain_bytes = decrypt_set(s, key_file, passphrase_file, wd)
        companies = sorted(company_ids(plain))
    m = s["manifest"]
    return {"set_id": s["set_id"], "manifest_sha256": s["manifest_sha256"], "created_at": m["created_at"],
            "key_fingerprint": m["key_fingerprint"], "tables": len(m["tables"]), "parts": m["part_count"],
            "rows": sum(t["rows"] for t in m["tables"].values()), "plaintext_bytes": plain_bytes,
            "companies": companies}


def summary(s):
    m = s["manifest"]
    return {"set_id": s["set_id"], "manifest_sha256": s["manifest_sha256"], "created_at": m["created_at"],
            "schema_head": m["schema_head"], "key_fingerprint": m["key_fingerprint"], "tables": len(m["tables"]),
            "parts": m["part_count"], "cipher_bytes": m["cipher_bytes"],
            "rows": sum(t["rows"] for t in m["tables"].values())}


def _lines(f):
    """The rows of a decrypted part. Only a line feed ends a row: a stored text may hold U+2028, U+2029 or U+0085, which str.splitlines() also takes as an end."""
    return [x for x in f.read_bytes().decode("utf-8").split("\n") if x]


def company_ids(plain):
    """The company ids in the decrypted tfai_company rows."""
    ids = set()
    for f in plain.get("tfai_company", []):
        for line in _lines(f):
            ids.add(str(json.loads(line)["id"]))
    return ids


# ---------------------------------------------------------------------------------------------- the target
def target_url():
    url = os.environ.get("TFAI_RECOVER_TARGET_URL", "")
    if not url:
        raise RecoverError("E-RECOVER-CONFIG: TFAI_RECOVER_TARGET_URL (the fresh target database, as tfai_migrator) "
                           "is not set")
    return url


def _k3_error(exc):
    msg = (getattr(getattr(exc, "diag", None), "message_primary", None) or str(exc)).strip()
    return msg if re.match(r"^E-[A-Z0-9-]+", msg) else f"E-RECOVER-DB: {type(exc).__name__}: {msg}"


def check_target(cur, s, plain_bytes, storage_limit):
    """Step 7 and 8 before anything is written: the release and its class list equal the set's; capacity."""
    m = s["manifest"]
    cur.execute("SELECT tfai_bk.target_state(), tfai_bk.schema_fingerprint()")
    state, fpr = cur.fetchone()
    # a fresh installation has no instance row until it is bootstrapped: its release is its migrations and catalog
    if state["schema_head"] not in (None, m["schema_head"]) or state["migrations"] != m["migrations"] \
            or fpr["schema_sha256"] != m["schema"]["schema_sha256"]:
        raise RecoverError(f"E-RECOVER-SCHEMA: the target is not the set's release (schema head {state['schema_head']}"
                           f"/{m['schema_head']}, fingerprint {fpr['schema_sha256'][:12]}/"
                           f"{m['schema']['schema_sha256'][:12]}); install the release of the set")
    want = {t: v["class"] for t, v in m["tables"].items()} | dict(m["excluded_tables"])
    if state["classes"] != want:
        diff = sorted(set(state["classes"].items()) ^ set(want.items()))
        raise RecoverError(f"E-BK-COVERAGE: the set does not list the release's tables and classes: {diff}")
    if storage_limit:
        cur.execute("SELECT coalesce(sum(pg_database_size(datname)), 0) FROM pg_database "
                    "WHERE datallowconn AND has_database_privilege(datname, 'CONNECT')")
        used = int(cur.fetchone()[0])
        need = 2 * plain_bytes
        if used + need > storage_limit:
            raise RecoverError(f"E-RECOVER-CAPACITY: about {need} bytes needed, {used} used of {storage_limit}")
    return state


def restore(folder, set_ref, key_file, passphrase_file=None, companies=(), storage_limit=None, readable_copy=False,
            passed=lambda *steps: None):
    """Steps 2 to 11 into the fresh target. Returns the TFAI-RESTORE-VERIFICATION-1 record; with ``readable_copy``
    (one company) the readable copy is written beside the set once the restore is verified, and the record names it.
    ``passed`` is called with the numbers of the runbook steps as they pass (WP-09b: the times of a drill)."""
    s = read_set(folder, set_ref)
    m, sid = s["manifest"], s["set_id"]
    passed(3, 4)
    companies = [_company(c) for c in companies]
    if readable_copy and len(companies) != 1:
        raise RecoverError("E-BK-COMPANY: the readable copy is made for exactly one company")
    copy = None
    with workdir() as wd:
        plain, plain_bytes = decrypt_set(s, key_file, passphrase_file, wd)
        passed(5, 6)
        missing = sorted(set(companies) - company_ids(plain))
        if missing:
            raise RecoverError(f"E-BK-COMPANY: {missing} not in set {sid}")
        with psycopg.connect(target_url(), autocommit=False) as db:
            cur = db.cursor()
            try:
                check_target(cur, s, plain_bytes, storage_limit)
                cur.execute("SELECT tfai_bk.restore_begin(%s, %s, %s)",
                            [sid, s["manifest_sha256"], m["instance"]["instance_uid"]])
                begun = cur.fetchone()[0]
                db.commit()
            except psycopg.Error as exc:
                db.rollback()
                raise RecoverError(_k3_error(exc)) from None
            passed(7, 8)
            try:
                cur.execute("SELECT tfai_bk.restore_prepare(%s::jsonb)", [json.dumps(m)])
                prepared = cur.fetchone()[0]
                for tbl in sorted(plain):
                    for f in plain[tbl]:
                        rows = "[" + ",".join(_lines(f)) + "]"
                        cur.execute("SELECT tfai_bk.restore_load(%s, %s::jsonb)", [tbl, rows])
                cur.execute("SELECT tfai_bk.restore_finish(%s::jsonb, %s::uuid[])", [json.dumps(m), companies])
                result = cur.fetchone()[0]
            except psycopg.Error as exc:
                db.rollback()
                err = _k3_error(exc)
                try:
                    cur.execute("SELECT tfai_bk.restore_failed(%s)", [err])
                    db.commit()
                except psycopg.Error:
                    db.rollback()
                raise RecoverError(f"E-RECOVER-FAILED: {err}; the target {begun['database']} is marked FAILED: drop it "
                                   "and create a fresh database (BDR §10)") from None
            try:
                db.commit()
            except psycopg.Error as exc:
                raise RecoverError(f"E-RECOVER-UNCERTAIN: commit outcome unknown ({type(exc).__name__}); inspect "
                                   "tfai_bk.restore_attempt in the target before anything else") from None
            cur.execute("SELECT tfai_bk.restore_report()")
            report = cur.fetchone()[0]
            # FU-8 verification: with row level security forced again, the owner itself sees no company row
            cur.execute("SELECT count(*) FROM public.tfai_company")
            report["owner_visible_companies"] = cur.fetchone()[0]
            if readable_copy:
                cur.execute(COPY_TABLES_SQL)
                selected = [r[0] for r in cur.fetchall()]
            db.rollback()
        if readable_copy:
            copy = build_copy(s, plain, companies[0], selected)  # from the decrypted set, before it is removed
    checks = read_back(m, sid, report)
    bad = sorted(k for k, ok in checks.items() if not ok)
    rec = {"format": RECORD_FORMAT, "set_id": sid, "manifest_sha256": s["manifest_sha256"],
           "source_instance_uid": m["instance"]["instance_uid"], "set_created_at": m["created_at"],
           "target": {"database": begun["database"], "attempt_no": begun["attempt_no"],
                      "instance_epoch": report["instance"]["instance_epoch"]},
           "restore": result, "prepared": prepared, "checks": checks,
           "data_sha256": result["data_sha256"], "company_digests": result["company_digests"],
           "result": "VERIFIED" if not bad else "FAILED"}
    if bad:
        raise RecoverError(f"E-RECOVER-VERIFY: {bad} after the restore of {sid}; the target is not a valid copy")
    passed(9, 10, 11)
    if copy is not None:
        rec["readable_copy"] = write_copy(s, copy)
    return rec


def restore_company(folder, set_ref, key_file, passphrase_file, company, confirm=None, unsaved=False):
    """One company of a set back into the installation that made the set (banking/sql/company_restore.sql), in one transaction.
    Without ``confirm`` (the id of the company again) everything is done, compared and undone: a rehearsal with the same report."""
    s = read_set(folder, set_ref)
    cid = _company(company)
    if confirm is not None and _company(confirm) != cid:
        raise RecoverError("E-RECOVER-CONFIRM: --confirm repeats the id of the company that is restored")
    m = json.dumps(s["manifest"])
    with workdir() as wd:
        plain, _ = decrypt_set(s, key_file, passphrase_file, wd)
        if cid not in company_ids(plain):
            raise RecoverError(f"E-BK-COMPANY: {cid} not in set {s['set_id']}")
        try:
            with psycopg.connect(target_url(), autocommit=False) as db:
                cur = db.cursor()

                def one(sql, args):
                    cur.execute(sql, args)
                    return cur.fetchone()[0]

                state = one("SELECT tfai_bk.company_restore_begin(%s::jsonb, %s, %s)", [m, cid, unsaved])
                rows, added = {}, 0
                for tbl in sorted(plain):
                    col = "id" if tbl == "tfai_company" else "company_id"
                    for f in plain[tbl]:
                        part = [x for x in _lines(f) if cid in x and json.loads(x).get(col) == cid]
                        if part:
                            added += one("SELECT tfai_bk.company_restore_load(%s, %s, %s::jsonb)", [cid, tbl, "[" + ",".join(part) + "]"])
                            rows[tbl] = rows.get(tbl, 0) + len(part)
                res = one("SELECT tfai_bk.company_restore_finish(%s::jsonb, %s, %s::jsonb, %s::jsonb)", [m, cid, json.dumps(state), json.dumps(rows)])
                if confirm is None:
                    db.rollback()
                else:
                    db.commit()
        except psycopg.Error as exc:
            raise RecoverError(_k3_error(exc)) from None
    return {**res, "executed": confirm is not None, "rows_written": added}


# ---------------------------------------------------------------------------------------------- the readable copy
def _rows(files):
    for f in files:
        for line in _lines(f):
            yield json.loads(line)


def _jsonl(rows):
    lines = sorted(json.dumps(r, sort_keys=True, ensure_ascii=False, separators=(",", ":")) for r in rows)
    return "".join(x + "\n" for x in lines)


def build_copy(s, plain, cid, selected):
    """The readable copy of company ``cid`` from the decrypted set: {name: bytes} and its figures. A secret pattern
    anywhere refuses it (E-EXPORT-SECRET), as the R0 export does; nothing is written then."""
    m, sid = s["manifest"], s["set_id"]
    company = [r for r in _rows(plain.get("tfai_company", [])) if str(r.get("id")) == cid]
    if len(company) != 1:
        raise RecoverError(f"E-BK-COMPANY: {cid} not in set {sid}")
    c = company[0]
    files, tables, skipped = {}, {}, []
    for tbl in selected:
        if tbl not in plain:  # a table of the release that the set does not export (its class)
            skipped.append(tbl)
            continue
        rows = [r for r in _rows(plain[tbl]) if str(r.get("company_id")) == cid]
        if tbl in NON_EXECUTABLE:
            rows = [{**r, "non_executable": True} for r in rows]
        files[f"tables/{tbl}.jsonl"] = _jsonl(rows)
        tables[tbl] = len(rows)
    invitations = [{k: v for k, v in r.items() if k != "token_sha256"}
                   for r in _rows(plain.get("tfai_invitation", [])) if str(r.get("company_id")) == cid]
    memberships = [r for r in _rows(plain.get("tfai_membership", [])) if str(r.get("company_id")) == cid]
    dump = lambda v: json.dumps(v, sort_keys=True, ensure_ascii=False, indent=2) + "\n"  # noqa: E731
    files["company.json"] = dump({"company_id": cid, "legal_name": c.get("legal_name"),
                                  "workspace_state": c.get("workspace_state"), "created_at": c.get("created_at")})
    files["members.json"] = dump({"memberships": sorted(memberships, key=lambda r: json.dumps(r, sort_keys=True)),
                                  "invitations": sorted(invitations, key=lambda r: json.dumps(r, sort_keys=True))})
    not_exported = sorted(set(m["tables"]) - set(selected) - {"tfai_company", "tfai_invitation"})
    files["manifest.json"] = dump({
        "format": COPY_FORMAT, "set_id": sid, "set_manifest_sha256": s["manifest_sha256"],
        "set_created_at": m["created_at"], "company_id": cid, "tables": tables,
        "rows": sum(tables.values()), "not_in_this_copy": {"tables_of_other_scope_or_class": not_exported,
                                                           "tables_not_in_the_set": skipped},
        "recovery_basis": False})
    files["README.md"] = (
        f"# READABLE COPY\n\nCompany: {cid}\nBackup set: {sid} (snapshot {m['created_at']})\n\n"
        "This is a copy to read. It is not a backup and is never restored: the backup is the encrypted set folder "
        f"{sid}/ beside this file (TFAI-BACKUP-3), restored with tfai_recover (FSD 1.0 FU-33 (b)).\n\n"
        "- `tables/<table>.jsonl`: every row of this company in the set, one JSON object per line.\n"
        "- `company.json`, `members.json`: the company and its memberships and invitations (no token hashes).\n"
        "- Confirmations and activations carry `non_executable: true`: they are history and authorize nothing.\n"
        "- Not included: password hashes, sessions, invitation token hashes, connections and other secrets; the "
        "originals in Drive (listed by hash in tables/tfai_source_record.jsonl).\n"
        "- `manifest.json` lists the tables and rows; `SHA256SUMS` the SHA-256 of every other file.\n\n"
        f"Tables: {', '.join(sorted(tables))}\n")
    files = {k: v.encode("utf-8") for k, v in files.items()}
    files["SHA256SUMS"] = "".join(f"{sha256(files[n])}  {n}\n" for n in sorted(files)).encode("utf-8")
    sentinel = [str(r.get("value")) for r in _rows(plain.get("tfai_secret_sentinel", [])) if r.get("value")]
    for name, data in files.items():
        text = data.decode("utf-8")
        if SECRET.search(text) or any(v in text for v in sentinel):
            raise RecoverError(f"E-EXPORT-SECRET: {name} of the readable copy holds a secret pattern; nothing written")
    return {"company_id": cid, "files": files, "tables": len(tables), "rows": sum(tables.values())}


def copy_bytes(files):
    """One ZIP of {name: bytes}: names sorted, fixed member times, deflated; the same files give the same bytes."""
    import io
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        for name in sorted(files):
            info = zipfile.ZipInfo(name, date_time=COPY_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, files[name])
    return buf.getvalue()


def write_copy(s, copy):
    """Writes <set>.<company>.readable.zip beside the set's folder (a partial file renamed at the end) and returns
    its description for the verification record."""
    sid, cid = s["set_id"], copy["company_id"]
    name = f"{sid}.{cid}{COPY_SUFFIX}"
    data = copy_bytes(copy["files"])
    dest = Path(s["dir"]).parent / name
    tmp = dest.with_name(name + ".partial")
    try:
        tmp.write_bytes(data)
        if sha256(tmp.read_bytes()) != sha256(data):
            raise OSError("read-back differs")
        os.replace(tmp, dest)
    except OSError as exc:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise RecoverError(f"E-RECOVER-COPY: the readable copy {name} cannot be written ({type(exc).__name__})") from None
    folder = Path(s["dir"]).parent.name
    return {"format": COPY_FORMAT, "file": name, "sha256": sha256(data), "bytes": len(data), "set_id": sid,
            "company_id": cid, "tables": copy["tables"], "rows": copy["rows"],
            "location": f"{folder}/{name}"}


def _company(c):
    try:
        return str(uuid.UUID(str(c)))
    except ValueError:
        raise RecoverError(f"E-BK-COMPANY: {c!r} is not a company id") from None


def read_back(m, sid, r):
    """BDR §11 steps 10 and 11 after the commit, from tfai_bk.restore_report (read through tfai_bk_owner)."""
    prep = r["attempt"]["detail"]["prepare"]
    disabled_before = sum(1 for t in prep["triggers"] if t[2] == "D")
    seq = r["sequences"]
    return {
        "attempt_restored": r["attempt"]["state"] == "RESTORED" and r["attempt"]["set_id"] == sid,
        "excluded_tables_empty": set(r["excluded_rows"]) == set(m["excluded_tables"])
                                 and all(n == 0 for n in r["excluded_rows"].values()),
        # compared by next value (FU-8); restore_finish required equality before the reinitialization, which draws
        # from some sequences (audit event, quarantine, obligations)
        "sequences_not_behind_the_set": set(seq) == set(m["sequences"]) and all(
            _next_value(seq[k]) >= _next_value(v) for k, v in m["sequences"].items()),
        "connections_revoked": r["open_connections"] == 0,
        "invitations_expired": r["pending_invitations"] == 0,
        "agents_revoked": r["active_agents"] == 0,
        "instance_quarantined": r["instance"]["mode"] == "RESTORED_QUARANTINE" and r["instance"]["backup_id"] == sid
                                and r["instance"]["deploy_epoch"] == m["instance"]["deploy_epoch"] + 1
                                and r["instance"]["instance_epoch"] != m["instance"]["instance_epoch"],
        "every_company_quarantined": r["companies_quarantined"] == r["companies"],
        "foreign_keys_validated": r["foreign_keys"]["validated"] == r["foreign_keys"]["total"] == len(prep["foreign_keys"]),
        "triggers_as_before": r["user_triggers"] == len(prep["triggers"]) and r["disabled_user_triggers"] == disabled_before,
        "forced_rls_as_before": r["forced_rls_tables"] == prep["forced"],
        "schema_fingerprint_equal": r["schema"]["schema_sha256"] == m["schema"]["schema_sha256"],
        "owner_sees_no_rows_under_forced_rls": r["owner_visible_companies"] == 0,
    }


def _next_value(s):
    """A sequence's next value from {last_value, is_called, increment_by} (as tfai_bk.sequence_next)."""
    return int(s["last_value"]) + (int(s["increment_by"]) if s["is_called"] else 0)
