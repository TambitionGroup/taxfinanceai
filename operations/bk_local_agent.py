"""Local stand-in for K4, the backup agent (TFAI-BDR-S3-001 §4; FSD 1.0 FU-7), for builder tests and the Owner-run QA
phase of WP-09a (OPS-009). It runs the nightly cycle against K3 through the tfai_backup login as K2's backup module does
(the signed tools tfai_bk.agent_backup_*, nothing else; every request signed with the agent's registration code,
FSD FU-1, operations/bk_agent_client.py) and writes the set into a local folder laid out like the Owner's Drive:

    <root>/TFAI-Backups/<set_id>/<set_id>.<table>.<nnnnn>.pgp   ciphertext parts, as K3 encrypted them
    <root>/TFAI-Backups/<set_id>/<set_id>.manifest.json          the manifest text K3 returned (UTF-8, no newline)
    <root>/TFAI-Backups/<set_id>/<set_id>.COMPLETE               the marker, written last; holds the manifest SHA-256

Every file is re-read after it is written and checked against the manifest before K3 is told; a set already in the
folder is resumed (existing good files are kept, missing ones fetched). Drive retention (BDR §5) is K4's and is not
simulated. The real K4 is the Apps Script module agent/k4/backup.js. Synthetic data only.

daily_log (WP-09a increment D3; FU-33 (b) step 7) appends the reset log's Daily Log entries to a local text file that
stands for the Owner's Daily Log (a Google Doc): the entries K3 queued (agent_daily_log_next), each after its marker line
unless the marker is already in the document, then acknowledged (agent_daily_log_ack). A lost acknowledgement appends
nothing twice: the next run finds the marker and only acknowledges."""
import base64
import hashlib
import json
import os
from pathlib import Path

import psycopg
from psycopg import IsolationLevel

from operations import bk_agent_client as sig

MARKER_FORMAT = "TFAI-BACKUP-3-COMPLETE"


class AgentError(Exception):
    """A refusal or a verification failure; ``str()`` starts with the error code."""


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def _k3(dsn, binding, cred, method, body, repeatable=False):
    """One signed tool call in its own transaction through the tfai_backup login (REPEATABLE READ for begin, as K2's
    backup module runs it). Returns the result; a refusal raises AgentError('<code>: <detail>')."""
    with psycopg.connect(dsn, autocommit=False) as c:
        if repeatable:
            c.isolation_level = IsolationLevel.REPEATABLE_READ
        res = sig.call(c, binding, cred, method, body)
        c.commit()
    if not res.get("ok"):
        raise AgentError(f"{res['code']}: {res['detail']}" if res.get("detail") else res["code"])
    return res["result"]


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
    """``code``: the registration code of the agent (TFAI-AGENT-1...); ``binding``: the build binding K2 would send
    (bk_agent_client.k2_binding)."""

    def __init__(self, dsn, code, root, binding, batch=500):
        self.cred = code if isinstance(code, sig.Credential) else sig.parse_code(code)
        self.dsn, self.agent, self.drive, self.batch, self.binding = dsn, self.cred.agent_id, LocalDrive(root), batch, binding
        self.log = []

    def k3(self, method, body, repeatable=False):
        return _k3(self.dsn, self.binding, self.cred, method, body, repeatable=repeatable)

    def staged(self):
        """BDR §4 step 1: the staged set, if any ({set_id, state, own} or None)."""
        return self.k3("agent_backup_manifest", {"set_id": None})["staged"]

    def begin(self):
        return self.k3("agent_backup_begin", {"batch": self.batch}, repeatable=True)

    def upload(self, set_id, stop_after_parts=None, lose_complete_notice=False):
        """Steps 6 to 8: fetch and write every missing part, then the manifest, then the marker; re-read everything;
        report to K3. ``stop_after_parts`` and ``lose_complete_notice`` simulate an interrupted run."""
        sid = str(set_id)
        manifest_text = self.k3("agent_backup_manifest", {"set_id": sid})["manifest_text"]
        manifest = json.loads(manifest_text)
        fetched = 0
        for tbl, t in sorted(manifest["tables"].items()):
            for p in t["parts"]:
                if self.drive.exists(sid, p["file"]) and sha256(self.drive.read(sid, p["file"])) == p["cipher_sha256"]:
                    continue  # resumed: a good copy is already in the folder
                if stop_after_parts is not None and fetched >= stop_after_parts:
                    self.log.append(("INTERRUPTED", sid, fetched))
                    raise AgentError(f"E-AGENT-INTERRUPTED: after {fetched} parts (simulated)")
                got = self.k3("agent_backup_part", {"set_id": sid, "table": tbl, "part_no": p["part_no"]})
                data = base64.b64decode(got["cipher_b64"], validate=True)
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
        res = self.k3("agent_backup_complete", {"set_id": sid, "report": {"manifest_sha256": report["manifest_sha256"],
                                                                          "parts": report["parts"]}})["outcome"]
        self.log.append((res, sid, fetched))
        return res

    def release(self, set_id):
        """Step 3 and 4: re-verify the complete set in the folder, then ask K3 to release its staging copy."""
        report = verify_folder(self.drive, set_id)
        res = self.k3("agent_backup_release", {"set_id": str(set_id), "drive": report})["outcome"]
        self.log.append((res, str(set_id), 0))
        return res

    def run_cycle(self, **fault):
        """One night (BDR §4): find the staged set; resume it when it is this agent's open set; re-verify and release
        it when it is complete; then begin a new set unless nothing changed, and upload it. Returns the outcome of the
        last begin and the log. An open set of another agent is left to begin (E-BK-OPEN-SET, or abandoned when that
        agent was revoked)."""
        for _ in range(6):
            st = self.staged()
            if st and st["state"] == "COMPLETE":
                self.release(st["set_id"])
                continue
            if st and st["own"]:
                self.upload(st["set_id"], **fault)
                fault = {}
                continue
            r = self.begin()
            self.log.append((r["outcome"], r["set_id"], r.get("parts", 0)))
            if r["outcome"] == "MATERIALIZED":
                self.upload(r["set_id"], **fault)
            return {"outcome": r["outcome"], "set_id": r["set_id"], "log": self.log}
        raise AgentError("E-AGENT-LOOP: the cycle did not settle")

    def daily_log(self, doc, limit=20, lose_ack_after=None):
        """The reset log's waiting Daily Log entries appended to ``doc`` (a LocalDailyLog), oldest first. Returns
        {appended, already, acknowledged, pending}. ``lose_ack_after`` simulates a run that stops after that many
        appends, before their acknowledgement."""
        res = self.k3("agent_daily_log_next", {"limit": limit})
        out = {"appended": [], "already": [], "acknowledged": []}
        for e in res["entries"]:
            if sha256(e["entry"].encode("utf-8")) != e["entry_sha256"]:
                raise AgentError(f"E-DAILY-LOG-MISMATCH: entry {e['entry_no']} differs from its hash")
            if e["marker"] in doc.text().splitlines():
                out["already"].append(e["entry_no"])
            else:
                doc.append([e["marker"], *e["entry"].split("\n")])
                out["appended"].append(e["entry_no"])
                if lose_ack_after is not None and len(out["appended"]) >= lose_ack_after:
                    self.log.append(("DAILY_LOG_ACK_LOST", e["entry_no"], 0))
                    raise AgentError(f"E-AGENT-INTERRUPTED: after {len(out['appended'])} entries (simulated)")
            ack = self.k3("agent_daily_log_ack", {"entry_no": e["entry_no"], "entry_sha256": e["entry_sha256"]})
            out["acknowledged"].append((e["entry_no"], ack["outcome"]))
        out["pending"] = res["pending"] - len(out["acknowledged"])
        self.log.append(("DAILY_LOG", len(out["appended"]), len(out["already"])))
        return out


class LocalDailyLog:
    """The Owner's Daily Log (a Google Doc) as a local UTF-8 text file: one paragraph per line, appended at the end."""

    def __init__(self, path):
        self.path = Path(path)

    def text(self):
        return self.path.read_text(encoding="utf-8") if self.path.exists() else ""

    def append(self, lines):
        with open(self.path, "a", encoding="utf-8") as fh:
            fh.write("".join(line + "\n" for line in lines))
