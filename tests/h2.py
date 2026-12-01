"""Synthetic Google Drive and verifier test double for H-2 (design rev 6 §2.2, §4).

Until the Owner-run verifier exists (I-2), tests reach a VERIFIED source the way the product will:
the AI's ``source_batch_open`` and ``source_candidate`` tools (tfai_app, through tfai_api_call), then
the verifier's Operator commit ``tfai_op_source_verify_commit`` (tfai_migrator) with the metadata a
verifier would have read from Drive. The Drive here is synthetic: folder ids, chains and revisions are
invented, and the hashes are computed from the test bytes. Synthetic data only.
"""
import datetime
import hashlib
import json
import secrets
import uuid

import psycopg

from sources import custody

from .conftest import TEST_DRIVE_ACCOUNT, TEST_PROJECTS, migrator_dsn, super_sql
from .fake_drive import FakeDrive
from .mcp import call

MY_DRIVE = "SYNmydriveROOT0000"
RELEASE_DIGEST = "0" * 64


def fid(prefix="f"):
    return f"SYN{prefix}{secrets.token_hex(10)}"


def file_obs(file_id, data, chain, media, revision=None, **meta):
    """files.get metadata (M1 = M2) and the media read of one Drive file holding ``data``."""
    m = {"head_revision": revision or f"rev-{secrets.token_hex(4)}", "size": str(len(data)), "mime_type": media,
         "trashed": "false", "parent_count": "1", "shared_drive": "false", "chain": chain,
         "sha256": hashlib.sha256(data).hexdigest(), "md5": hashlib.md5(data).hexdigest()}  # noqa: S324 (Drive's md5)
    m.update(meta)
    return {"file_id": file_id, "m1": m, "m2": dict(m), "bytes_read": str(len(data)),
            "sha256": hashlib.sha256(data).hexdigest(), "md5": hashlib.md5(data).hexdigest()}  # noqa: S324


class Drive:
    """The synthetic Drive and verifier of one test database: ``sql`` runs as the cluster superuser,
    ``migrator`` is the Operator DSN, ``call`` is the runtime's tfai_api_call (user, tool, **input)."""

    def __init__(self, sql, migrator, call, fake=None):
        self.sql, self.migrator, self.call = sql, migrator, call
        self._roots = {}
        self.fake = fake or FakeDrive(MY_DRIVE)  # the Owner's synthetic Drive, mirrored by every helper below

    def operator_db(self):
        return custody.OperatorDB(psycopg.connect(self.migrator(), autocommit=True))

    def sweep(self, company_id, restore=False, max_items=None):
        """The Owner-run sweep (§6) over this synthetic Drive."""
        db = self.operator_db()
        try:
            return custody.sweep(db, self.fake, company_id, max_items=max_items, restore=restore)
        finally:
            db.conn.close()

    # REV-023 H2I-B03: the Operator functions whose commits need a bound operation, and the paths they use
    BOUND = {"tfai_op_source_verify_commit": ["VERIFIER"], "tfai_op_source_recover_commit": ["VERIFIER"],
             "tfai_op_sweep_start": ["VERIFIER"], "tfai_op_root_register": ["VERIFIER"]}

    def op(self, fn, payload):
        """Run one Operator function as tfai_migrator in its own transaction; returns the jsonb result. A commit
        that needs a bound operation runs, like the commands, inside one opened for the payload's company with the
        synthetic configuration (the test double of the command's start check, ``_custody_cli.gate``)."""
        paths = list(self.BOUND.get(fn, []))
        if fn == "tfai_op_root_register" and payload.get("role") == "EXPORTS":
            paths.append("EXPORT_WRITER")
        with psycopg.connect(self.migrator(), autocommit=True) as conn:
            o = None
            if paths and payload.get("company_id"):  # its own transaction, as the command's start check
                o = conn.execute("SELECT tfai_op_operation_open(%s::jsonb)", [json.dumps(
                    {"paths": paths, "company_id": str(payload["company_id"]), "google_account": TEST_DRIVE_ACCOUNT,
                     "client_projects": {"reader": TEST_PROJECTS[0], "writer": TEST_PROJECTS[1]}})]).fetchone()[0]
            with conn.transaction():
                if o is not None:
                    conn.execute("SELECT tfai_op_operation_bind(%s::jsonb)",
                                 [json.dumps({"operation_id": o["operation_id"]})])
                return conn.execute(f"SELECT {fn}(%s::jsonb)", [json.dumps(payload, default=str)]).fetchone()[0]

    def op_code(self, fn, payload):
        """The TFA01 refusal code of an Operator call (asserts that it refused)."""
        try:
            self.op(fn, payload)
        except psycopg.Error as e:
            assert e.sqlstate == "TFA01", (e.sqlstate, str(e))
            return e.diag.message_primary
        raise AssertionError(f"{fn} did not refuse")

    def current_chains(self):
        """What the registration CLI observes live for every current root: here, the chain recorded with it."""
        return {r[0]: r[1] for r in self.sql("SELECT folder_id, chain FROM tfai_drive_root WHERE valid_to IS NULL")}

    def register_root(self, company_id, role, folder_id=None, chain=None, **over):
        folder_id = folder_id or fid(role.lower())
        chain = chain if chain is not None else [fid("co"), MY_DRIVE]
        payload = {"company_id": str(company_id), "role": role, "folder_id": folder_id, "chain": chain,
                   "mime_type": "application/vnd.google-apps.folder", "trashed": "false", "shared_drive": "false",
                   "parent_count": "1", "registered_by": "operator@synthetic.invalid",
                   "current_chains": self.current_chains()}
        payload.update(over)
        res = self.op("tfai_op_root_register", payload)
        self.fake.add_chain([folder_id, *chain])
        self._roots.pop(str(company_id), None)
        return {"folder_id": folder_id, "chain": [folder_id, *chain], "version": res["root_version"], **res}

    def roots(self, company_id):
        """The company's INBOX and PROCESSED roots, registered on first use."""
        cid = str(company_id)
        if cid not in self._roots:
            cur = {r[0]: (r[1], r[2]) for r in self.sql(
                "SELECT role, folder_id, chain FROM tfai_drive_root WHERE company_id = %s AND valid_to IS NULL", [cid])}
            out = {}
            for role in ("INBOX", "PROCESSED"):
                if role in cur:
                    out[role] = {"folder_id": cur[role][0], "chain": [cur[role][0], *cur[role][1]]}
                    self.fake.add_chain(out[role]["chain"])
                else:
                    out[role] = self.register_root(cid, role)
            self._roots[cid] = out
        return self._roots[cid]

    def root_versions(self, company_id):
        return {r[0]: r[1] for r in self.sql(
            "SELECT role, root_version FROM tfai_drive_root WHERE company_id = %s AND valid_to IS NULL "
            "AND role IN ('INBOX', 'PROCESSED')", [str(company_id)])}

    def owner_email(self, company_id):
        """The verifier's actor (A-1): the company's Owner, or its CPA where there is no Owner yet."""
        rows = self.sql("SELECT u.username FROM tfai_membership m JOIN auth_user u ON u.id = m.user_id "
                        "WHERE m.company_id = %s AND m.role IN ('OWNER', 'CPA') AND m.status = 'ACTIVE' AND u.is_active "
                        "ORDER BY m.role = 'OWNER' DESC, m.id LIMIT 1", [str(company_id)])
        assert rows, f"no active Owner or CPA for {company_id}"
        return rows[0][0]

    def candidate(self, user, company_id, name, media="text/plain", kind=None, batch_id=None, inbox_id=None,
                  copy_id=None):
        batch_id = batch_id or str(uuid.uuid4())
        res = self.call(user, "source_batch_open", company_id=str(company_id), batch_id=batch_id)
        assert res.get("ok"), res
        inp = {"company_id": str(company_id), "batch_id": batch_id, "inbox_file_id": inbox_id or fid("in"),
               "copy_file_id": copy_id or fid("cp"), "name": name, "media_type": media}
        if kind:
            inp["kind"] = kind
        res = self.call(user, "source_candidate", **inp)
        assert res.get("ok"), res
        return {**inp, "source_id": res["source_id"]}

    def commit_payload(self, company_id, cand, data, media, text=None, extraction=None, inbox_data=None, owner=None,
                       inbox_chain=None, copy_chain=None, versions=None, **over):
        r = self.roots(company_id)
        now = datetime.datetime.now(datetime.timezone.utc)
        payload = {
            "receipt_id": str(uuid.uuid4()), "execution_id": str(uuid.uuid4()), "source_id": cand["source_id"],
            "company_id": str(company_id), "owner_email": owner or self.owner_email(company_id),
            "verifier_version": "test-double-1", "release_digest": RELEASE_DIGEST, "receipt_schema_version": "1",
            "m1_at": (now - datetime.timedelta(seconds=2)).isoformat(),
            "m2_at": (now - datetime.timedelta(seconds=1)).isoformat(),
            "root_versions": versions or self.root_versions(company_id),
            "inbox": file_obs(cand["inbox_file_id"], inbox_data if inbox_data is not None else data,
                              inbox_chain or r["INBOX"]["chain"], media),
            "copy": file_obs(cand["copy_file_id"], data, copy_chain or r["PROCESSED"]["chain"], media),
        }
        if text is not None:
            payload["text"] = text
        if extraction is not None:
            payload["extraction"] = extraction
        for f, d in (("inbox", inbox_data if inbox_data is not None else data), ("copy", data)):  # mirror in the Drive
            chain = payload[f]["m1"]["chain"]
            self.fake.add_chain(chain)
            self.fake.add_file(payload[f]["file_id"], chain[0], d, media, revision=payload[f]["m1"]["head_revision"])
        payload.update(over)
        return payload

    def verify(self, user, company_id, data, name, media="text/plain", text=None, kind=None,
               extraction_failed_reason=None, extractor=None, **over):
        """Candidate by ``user``, then the Owner-run verifier's commit; returns the commit result with ``ok``."""
        cand = self.candidate(user, company_id, name, media=media, kind=kind)
        if text is None and media in ("text/plain", "text/csv"):
            text = data.decode("utf-8")
        extraction = None
        if extraction_failed_reason:  # the verifier's local extraction failed (budget, parser): bytes still proven
            extraction = {"state": "FAILED", "reason": extraction_failed_reason}
        elif media == "application/pdf":
            extraction = ({"state": "FAILED", "reason": "no text extracted"} if text is None
                          else {"state": "OK", "extractor": extractor or "pypdf"})
        elif extractor:
            extraction = {"state": "OK", "extractor": extractor}
        res = self.op("tfai_op_source_verify_commit", self.commit_payload(company_id, cand, data, media, text=text,
                                                                          extraction=extraction, **over))
        return {"ok": res.get("integrity") == "VERIFIED", **res, "candidate": cand}


MAIN = Drive(super_sql, migrator_dsn, call)
op, op_code, current_chains, register_root = MAIN.op, MAIN.op_code, MAIN.current_chains, MAIN.register_root
roots, root_versions, owner_email, candidate = MAIN.roots, MAIN.root_versions, MAIN.owner_email, MAIN.candidate
commit_payload, verify = MAIN.commit_payload, MAIN.verify
