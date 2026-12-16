"""Local stand-in for K4, the backup agent (TFAI-BDR-S3-001 §4; FSD 1.0 FU-7), for builder tests and the Owner-run QA
phase of WP-09a (OPS-009). It runs the nightly cycle against K3 through the tfai_backup login exactly as K2's backup module will
(the five tfai_bk functions, nothing else) and writes the set into a local folder laid out like the Owner's Drive:

    <root>/TFAI-Backups/<set_id>/<set_id>.<table>.<nnnnn>.pgp   ciphertext parts, as K3 encrypted them
    <root>/TFAI-Backups/<set_id>/<set_id>.manifest.json          the manifest text K3 returned (UTF-8, no newline)
    <root>/TFAI-Backups/<set_id>/<set_id>.COMPLETE               the marker, written last; holds the manifest SHA-256

Every file is re-read after it is written and checked against the manifest before K3 is told; a set already in the
folder is resumed (existing good files are kept, missing ones fetched). Drive retention (BDR §5) is K4's and is not
simulated. The real K4 is the Apps Script module of increment C. Synthetic data only."""
import hashlib
import json
import os
from pathlib import Path

import psycopg
from psycopg import IsolationLevel

MARKER_FORMAT = "TFAI-BACKUP-3-COMPLETE"


class AgentError(Exception):
    """A refusal or a verification failure; ``str()`` starts with the error code."""


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def _code(exc):
    """The K3 error code and its detail, from a RAISE EXCEPTION message such as 'E-BK-OPEN-SET: <set id>'."""
    msg = (getattr(getattr(exc, "diag", None), "message_primary", None) or str(exc)).strip()
    code, _, rest = msg.partition(":")
    return code.strip(), rest.strip()


def _k3(dsn, sql, args, repeatable=False):
    """One call of a tfai_bk function (literal SQL) in its own transaction through the tfai_backup login."""
    with psycopg.connect(dsn, autocommit=False) as c:
        if repeatable:
            c.isolation_level = IsolationLevel.REPEATABLE_READ
        try:
            row = c.execute(sql, args).fetchone()
            c.commit()
        except psycopg.Error as exc:
            code, detail = _code(exc)
            raise AgentError(f"{code}: {detail}" if detail else code) from None
    return row[0]


class LocalDrive:
    """The Owner's Drive folder TFAI-Backups/, as a local directory."""

    def __init__(self, root):
        self.root = Path(root) / "TFAI-Backups"

    def folder(self, set_id):
        return self.root / str(set_id)

    def write(self, set_id, name, data):
        d = self.folder(set_id)
        d.mkdir(parents=True, exist_ok=True)
        tmp = d / (name + ".partial")
        tmp.write_bytes(data)
        os.replace(tmp, d / name)

    def read(self, set_id, name):
        return (self.folder(set_id) / name).read_bytes()

    def exists(self, set_id, name):
        return (self.folder(set_id) / name).is_file()

    def names(self, set_id):
        d = self.folder(set_id)
        return sorted(p.name for p in d.iterdir()) if d.is_dir() else []


def expected_files(manifest):
    """{file name: ciphertext SHA-256} of every part the manifest lists."""
    return {p["file"]: p["cipher_sha256"] for t in manifest["tables"].values() for p in t["parts"]}


def verify_folder(drive, set_id):
    """BDR §4 step 3: folder readable, exactly one marker, manifest SHA-256 equal to the marker, strict file list (no
    missing, no extra file), every part's SHA-256 equal to the manifest. Returns the report K3's release() compares."""
    sid = str(set_id)
    marker_name, manifest_name = f"{sid}.COMPLETE", f"{sid}.manifest.json"
    if not drive.exists(sid, marker_name):
        raise AgentError(f"E-BK-DRIVE-MARKER: {sid} has no completion marker")
    marker = json.loads(drive.read(sid, marker_name))
    manifest_bytes = drive.read(sid, manifest_name)
    manifest_sha = sha256(manifest_bytes)
    if marker.get("format") != MARKER_FORMAT or marker.get("set_id") != sid or marker.get("manifest_sha256") != manifest_sha:
        raise AgentError(f"E-BK-DRIVE-MANIFEST: {sid} marker and manifest disagree")
    manifest = json.loads(manifest_bytes)
    if manifest.get("format") != "TFAI-BACKUP-3" or manifest.get("set_id") != sid:
        raise AgentError(f"E-BK-DRIVE-MANIFEST: {sid} manifest is not a TFAI-BACKUP-3 manifest of this set")
    want = expected_files(manifest)
    present = set(drive.names(sid)) - {marker_name, manifest_name}
    if present != set(want):
        raise AgentError(f"E-BK-DRIVE-FILES: {sid} missing {sorted(set(want) - present)} extra {sorted(present - set(want))}")
    parts = {}
    for name, digest in sorted(want.items()):
        got = sha256(drive.read(sid, name))
        if got != digest:
            raise AgentError(f"E-BK-DRIVE-CHECKSUM: {name}")
        parts[name] = got
    return {"marker_manifest_sha256": marker["manifest_sha256"], "manifest_sha256": manifest_sha, "parts": parts}


class Agent:
    def __init__(self, dsn, agent_id, root, batch=500):
        self.dsn, self.agent, self.drive, self.batch = dsn, str(agent_id), LocalDrive(root), batch
        self.log = []

    def begin(self):
        return _k3(self.dsn, "SELECT tfai_bk.begin(%s, %s)", [self.agent, self.batch], repeatable=True)

    def upload(self, set_id, stop_after_parts=None, lose_complete_notice=False):
        """Steps 6 to 8: fetch and write every missing part, then the manifest, then the marker; re-read everything;
        report to K3. ``stop_after_parts`` and ``lose_complete_notice`` simulate an interrupted run."""
        sid = str(set_id)
        manifest_text = _k3(self.dsn, "SELECT tfai_bk.manifest(%s, %s)", [self.agent, sid])
        manifest = json.loads(manifest_text)
        fetched = 0
        for tbl, t in sorted(manifest["tables"].items()):
            for p in t["parts"]:
                if self.drive.exists(sid, p["file"]) and sha256(self.drive.read(sid, p["file"])) == p["cipher_sha256"]:
                    continue  # resumed: a good copy is already in the folder
                if stop_after_parts is not None and fetched >= stop_after_parts:
                    self.log.append(("INTERRUPTED", sid, fetched))
                    raise AgentError(f"E-AGENT-INTERRUPTED: after {fetched} parts (simulated)")
                data = bytes(_k3(self.dsn, "SELECT tfai_bk.part(%s, %s, %s, %s)", [self.agent, sid, tbl, p["part_no"]]))
                self.drive.write(sid, p["file"], data)
                if sha256(self.drive.read(sid, p["file"])) != p["cipher_sha256"]:
                    raise AgentError(f"E-BK-DRIVE-CHECKSUM: {p['file']} differs after writing")
                fetched += 1
        self.drive.write(sid, f"{sid}.manifest.json", manifest_text.encode("utf-8"))
        marker = {"format": MARKER_FORMAT, "set_id": sid, "manifest_sha256": sha256(manifest_text.encode("utf-8"))}
        self.drive.write(sid, f"{sid}.COMPLETE", json.dumps(marker, sort_keys=True).encode("utf-8"))
        report = verify_folder(self.drive, sid)
        if lose_complete_notice:
            self.log.append(("NOTICE_LOST", sid, fetched))
            return "NOTICE_LOST"
        res = _k3(self.dsn, "SELECT tfai_bk.complete(%s, %s, %s::jsonb)",
                         [self.agent, sid, json.dumps({"manifest_sha256": report["manifest_sha256"],
                                                       "parts": report["parts"]})])
        self.log.append((res, sid, fetched))
        return res

    def release(self, set_id):
        """Step 3 and 4: re-verify the complete set in the folder, then ask K3 to release its staging copy."""
        report = verify_folder(self.drive, set_id)
        res = _k3(self.dsn, "SELECT tfai_bk.release(%s, %s, %s::jsonb)", [self.agent, str(set_id), json.dumps(report)])
        self.log.append((res, str(set_id), 0))
        return res

    def run_cycle(self, **fault):
        """One night (BDR §4): resume an open set, release a complete one after re-verifying it, begin a new set
        unless nothing changed, upload it. Returns the outcome of the last begin and the log."""
        for _ in range(6):
            try:
                r = self.begin()
            except AgentError as exc:
                code, _, sid = str(exc).partition(": ")
                if code == "E-BK-OPEN-SET":
                    self.upload(sid, **fault)
                    fault = {}
                    continue
                if code == "E-BK-RELEASE-FIRST":
                    self.release(sid)
                    continue
                raise
            self.log.append((r["outcome"], r["set_id"], r.get("parts", 0)))
            if r["outcome"] == "MATERIALIZED":
                self.upload(r["set_id"], **fault)
            return {"outcome": r["outcome"], "set_id": r["set_id"], "log": self.log}
        raise AgentError("E-AGENT-LOOP: the cycle did not settle")
