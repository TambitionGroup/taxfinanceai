"""B-19 backup, verify, restore and startup integrity (FSD 0.3 FC-10.01–10.04, 10.10; I-14).
Operator CLI against isolated synthetic instances (tests/b19_world.py); age encryption; no network."""
import hashlib
import io
import json
import shutil
import subprocess
import tarfile
import threading
import time
import uuid

import psycopg
import pytest

from .b19_world import PY, ROOT, Books, Inst
from skills.adapters import MockA

pytestmark = pytest.mark.usefixtures("b19")


@pytest.fixture(scope="module")
def blank(tmp_path_factory, b19):
    """An empty installed instance: a refused restore must leave it exactly as empty."""
    return Inst("blank", tmp_path_factory.mktemp("b19blank")).install()


def assert_empty(inst):
    assert inst.sql("SELECT count(*) FROM auth_user")[0][0] == 0
    assert inst.sql("SELECT count(*) FROM tfai_company_quarantine")[0][0] == 0
    assert not [f for f in inst.blobs.rglob("*") if f.is_file()]


def decrypt(w, archive, out):
    subprocess.run(["age", "-d", "-i", str(w["key"]), "-o", str(out), str(archive)], check=True, capture_output=True)
    return out


def reencrypt(w, tar_path, out):
    subprocess.run(["age", "-r", w["pub"], "-o", str(out), str(tar_path)], check=True, capture_output=True)
    return out


def verify(w, archive):
    return w["src"].manage("tfai_backup_verify", "--archive", str(archive), "--identity", str(w["key"]), check=False)


def members(tar_path):
    with tarfile.open(tar_path) as t:
        return {m.name: t.extractfile(m).read() for m in t.getmembers() if m.isfile()}


def write_tar(path, files):
    with tarfile.open(path, "w") as t:
        for name, data in sorted(files.items()):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            t.addfile(info, io.BytesIO(data))
    return path


# ---------------------------------------------------------------- FC-10.01 / 10.02 (T11-01)
@pytest.mark.tid("T11-01")
def test_backup_is_an_encrypted_archive_with_a_per_member_manifest_and_verifies(b19):
    w, src = b19, b19["src"]
    raw = w["archive"].read_bytes()
    assert raw.startswith(b"age-encryption.org/v1") and b"tfai_proposal" not in raw  # encrypted, no plaintext
    res = verify(w, w["archive"])
    assert res.returncode == 0 and "BACKUP_VERIFIED" in res.stdout, res.stdout + res.stderr
    files = members(decrypt(w, w["archive"], w["tmp"] / "t1.tar"))
    man = json.loads(files["manifest.json"])
    assert man["format"] == "TFAI-BACKUP-1" and man["backup_id"] == w["backup"]["backup_id"]
    assert set(man["members"]) == set(files) - {"manifest.json"}
    for name, digest in man["members"].items():
        assert hashlib.sha256(files[name]).hexdigest() == digest, name
    blob_rows = {r[0] for r in src.sql("SELECT storage_key FROM tfai_source_blob")}
    assert {b["storage_key"] for b in man["blobs"]} == blob_rows and man["blob_count"] == len(blob_rows)
    assert man["instance_epoch"] == str(src.sql("SELECT instance_epoch FROM tfai_instance")[0][0])
    assert man["software_commit"] and "django_session" not in man["tables"]
    assert src.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id IS NULL AND action = 'BACKUP_CREATED' "
                   "AND subject_ref = %s", [f"backup:{man['backup_id']}"])[0][0] == 1
    assert not list((w["tmp"]).glob("tfai-backup-*"))  # no plaintext working copy left behind


@pytest.mark.tid("T11-01")
def test_backup_refuses_outside_maintenance(b19):
    res = b19["src"].manage("tfai_backup", "--out", str(b19["tmp"] / "x.age"), "--recipient", b19["pub"], check=False)
    assert res.returncode != 0 and "E-NOT-MAINTENANCE" in res.stderr and not (b19["tmp"] / "x.age").exists()


# ---------------------------------------------------------------- tampering (T11-02, T11-12)
@pytest.mark.tid("T11-02")
def test_a_corrupted_or_missing_member_fails_verify_and_restore_closed(b19, blank, tmp_path):
    w = b19
    files = members(decrypt(w, w["archive"], tmp_path / "plain.tar"))
    blob = next(n for n in files if n.startswith("blobs/"))
    corrupt = dict(files, **{blob: files[blob] + b"x"})
    missing = {k: v for k, v in files.items() if k != blob}
    for label, content, reason in (("corrupt", corrupt, "E-BACKUP-HASH"), ("missing", missing, "E-BACKUP-MEMBER-MISSING")):
        bad = reencrypt(w, write_tar(tmp_path / f"{label}.tar", content), tmp_path / f"{label}.age")
        res = verify(w, bad)
        assert res.returncode != 0 and reason in res.stderr, (label, res.stderr)
        r = blank.manage("tfai_restore", "--archive", str(bad), "--identity", str(w["key"]), check=False)
        assert r.returncode != 0 and reason in r.stderr
        assert_empty(blank)


@pytest.mark.tid("T11-12")
def test_ciphertext_tampering_and_an_unencrypted_forged_manifest_fail_closed(b19, blank, tmp_path):
    w = b19
    raw = bytearray(w["archive"].read_bytes())
    raw[len(raw) // 2] ^= 0x01
    flipped = tmp_path / "flipped.age"
    flipped.write_bytes(bytes(raw))
    files = members(decrypt(w, w["archive"], tmp_path / "plain.tar"))
    man = json.loads(files["manifest.json"])
    man["members"] = {k: v for k, v in man["members"].items() if not k.startswith("blobs/")}
    man["blobs"], man["blob_count"] = [], 0
    forged_files = {k: v for k, v in files.items() if not k.startswith("blobs/")}
    forged_files["manifest.json"] = json.dumps(man).encode()
    forged = tmp_path / "forged.age"  # self-consistent, but not encrypted to the Operator key
    forged.write_bytes(write_tar(tmp_path / "forged.tar", forged_files).read_bytes())
    for bad in (flipped, forged):
        res = verify(w, bad)
        assert res.returncode != 0 and "E-BACKUP-DECRYPT" in res.stderr, res.stderr
        r = blank.manage("tfai_restore", "--archive", str(bad), "--identity", str(w["key"]), check=False)
        assert r.returncode != 0 and "E-BACKUP-DECRYPT" in r.stderr
        assert_empty(blank)  # no partial restore


# ---------------------------------------------------------------- FC-10.03 restore (T11-03)
TENANT_TABLES_COMPARED = ("tfai_company", "tfai_membership", "tfai_proposal", "tfai_proposal_version", "tfai_confirmation",
                          "tfai_posting_attestation", "tfai_source_record", "tfai_source_blob", "tfai_exception")


@pytest.mark.tid("T11-03")
def test_restore_quarantines_with_a_new_epoch_before_start_and_preserves_history(b19):
    w, src, tgt = b19, b19["src"], b19["tgt"]
    assert "RESTORED_QUARANTINE" in w["restore_out"].stdout
    inst = tgt.sql("SELECT mode, instance_epoch, backup_id, restored_at FROM tfai_instance")[0]
    assert inst[0] == "RESTORED_QUARANTINE" and str(inst[2]) == w["backup"]["backup_id"] and inst[3] is not None
    assert inst[1] != src.sql("SELECT instance_epoch FROM tfai_instance")[0][0]  # fresh epoch
    comps = {r[0] for r in tgt.sql("SELECT id FROM tfai_company")}
    quar = tgt.sql("SELECT company_id, state, backup_id, restored_at FROM tfai_company_quarantine")
    assert {q[0] for q in quar} == comps and {q[1] for q in quar} == {"QUARANTINED"}
    assert {str(q[2]) for q in quar} == {w["backup"]["backup_id"]} and {q[3] for q in quar} == {inst[3]}
    assert tgt.sql("SELECT count(*) FROM django_session")[0][0] == 0
    # history identical to the backup (the source changed only by the Operator's maintenance toggle since)
    for t in TENANT_TABLES_COMPARED:
        q = f"SELECT md5(coalesce(string_agg(x::text, '|' ORDER BY x::text), '')) FROM {t} x"
        assert tgt.sql(q) == src.sql(q), t
    src_audit = src.sql("SELECT id, action, subject_ref, detail::text FROM tfai_audit_event WHERE id < "
                        "(SELECT min(id) FROM tfai_audit_event WHERE action = 'BACKUP_CREATED') ORDER BY id")
    tgt_audit = tgt.sql("SELECT id, action, subject_ref, detail::text FROM tfai_audit_event WHERE id <= %s ORDER BY id",
                        [src_audit[-1][0]])
    assert tgt_audit == src_audit
    assert tgt.sql("SELECT count(*) FROM tfai_audit_event WHERE company_id IS NULL AND action = 'INSTANCE_RESTORED'")[0][0] == 1
    # every restored blob is present with its registered hash
    for key, sha in tgt.sql("SELECT storage_key, sha256 FROM tfai_source_blob"):
        assert hashlib.sha256((tgt.blobs / key).read_bytes()).hexdigest() == sha
    assert tgt.manage("tfai_integrity_check").stdout.strip().endswith("BLOBS_OK")
    # a restore never runs into a non-empty target
    again = tgt.manage("tfai_restore", "--archive", str(w["archive"]), "--identity", str(w["key"]), check=False)
    assert again.returncode != 0 and "E-RESTORE-TARGET" in again.stderr


# ---------------------------------------------------------------- FC-10.04 startup integrity (T11-07)
@pytest.mark.tid("T11-07")
def test_start_fails_closed_when_a_registered_blob_is_missing_or_changed(b19, tmp_path):
    tgt = b19["tgt"]
    key = tgt.sql("SELECT storage_key FROM tfai_source_blob ORDER BY storage_key LIMIT 1")[0][0]
    path = tgt.blobs / key
    keep = tmp_path / "keep"
    shutil.copy2(path, keep)
    env = {k: v for k, v in tgt.env(TFAI_STARTUP_BLOB_CHECK="1").items()
           if k not in ("TFAI_OPERATOR_DB_USER", "TFAI_OPERATOR_DB_PASSWORD", "TFAI_BACKUP_DB_URL")}
    load = [PY, "-c", "import tfai_site.wsgi; print('WSGI_LOADED')"]
    try:
        path.unlink()
        res = subprocess.run(load, cwd=ROOT, env=env, capture_output=True, text=True)
        assert res.returncode != 0 and "BLOB_MISSING" in res.stderr and "WSGI_LOADED" not in res.stdout
        assert "BLOB_MISSING" in tgt.manage("tfai_integrity_check", check=False).stderr
        path.write_bytes(b"changed")
        res = subprocess.run(load, cwd=ROOT, env=env, capture_output=True, text=True)
        assert res.returncode != 0 and "BLOB_MISMATCH" in res.stderr
    finally:
        shutil.copy2(keep, path)
    assert "WSGI_LOADED" in subprocess.run(load, cwd=ROOT, env=env, capture_output=True, text=True).stdout


# ---------------------------------------------------------------- I-14 drain (T11-08, T11-13)
class Held:
    """A tool call whose transaction stays open (an in-flight writer holding the shared backup lock)."""

    def __init__(self, inst, user, tool, **inp):
        self.conn = psycopg.connect(inst.app_dsn())
        self.res = self.conn.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                                     [tool, json.dumps(inst.cred(user)), json.dumps(inp, default=str)]).fetchone()[0]

    def commit(self):
        if not self.conn.closed:
            self.conn.commit()
            self.conn.close()


def in_thread(fn):
    box = {}
    t = threading.Thread(target=lambda: box.update(r=fn()))
    t.start()
    return t, box


def waiters(inst):
    return inst.sql("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted")[0][0]


def wait_for(cond, timeout=10):
    end = time.time() + timeout
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.05)
    return cond()


def skill_run(inst, b):
    """A started MOCK_A run of an activated Skill over one of the company's lines, with its output."""
    inst.ok(b.owner, "provider_policy_set", company_id=b.cid, allowed_providers=["MOCK_A"],
            allowed_categories=["TRANSACTIONS", "DESCRIPTIONS", "AMOUNTS"], max_calls_per_task=2)
    v = inst.ok(b.owner, "skill_draft", company_id=b.cid, template_key="TXN_CATEGORIZE_V1")["skill_version_id"]
    d = inst.ok(b.owner, "skill_delta", company_id=b.cid, skill_version_id=v)
    inst.ok(b.owner, "skill_activate", company_id=b.cid, skill_version_id=v, delta_sha256=d["delta_sha256"])
    line = str(inst.sql("SELECT l.id FROM tfai_txn_line l JOIN tfai_statement s ON s.id = l.statement_id "
                        "WHERE s.company_id = %s LIMIT 1", [b.cid])[0][0])
    t = inst.ok(b.usr, "task_create", company_id=b.cid, skill_version_id=v, line_ids=[line])["task_id"]
    s = inst.ok(b.usr, "task_run_start", company_id=b.cid, task_id=t, provider="MOCK_A")
    return s, MockA().invoke(s["request"])["output"]


@pytest.mark.tid("T11-08", "T11-13")
def test_backup_drains_in_flight_writers_and_refuses_new_ones(b19, tmp_path):
    w, src = b19, b19["src"]
    b = Books(src, f"DRN{uuid.uuid4().hex[:3].upper()}")
    b.approved()
    started, output = skill_run(src, b)
    data = f"Synthetic in-flight upload {uuid.uuid4().hex}\n".encode()
    sha = hashlib.sha256(data).hexdigest()
    path = src.blobs / b.cid / sha[:2] / sha
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)  # the blob file is written before its transaction commits
    upload = Held(src, b.usr, "source_register", company_id=b.cid, sha256=sha, size_bytes=len(data),
                  filename="inflight.txt", media_type="text/plain", text=data.decode())
    result = Held(src, b.usr, "task_run_result", company_id=b.cid, run_id=started["run_id"], epoch=started["epoch"],
                  output=output)
    assert upload.res["ok"] and result.res["ok"] and result.res["accepted"] is True
    out = tmp_path / "drain.age"
    try:
        mt, mbox = in_thread(lambda: src.manage("tfai_maintenance", "--on", check=False))
        assert wait_for(lambda: waiters(src) == 1)
        bt, bbox = in_thread(lambda: src.manage("tfai_backup", "--out", str(out), "--recipient", w["pub"], check=False))
        assert wait_for(lambda: waiters(src) == 2)
        time.sleep(0.3)
        assert mt.is_alive() and bt.is_alive() and not out.exists()  # both wait for the in-flight writers
        lt, lbox = in_thread(lambda: src.call(b.usr, "source_register", company_id=b.cid, sha256="1" * 64, size_bytes=1,
                                              filename="late.txt", media_type="text/plain", text="x"))
        assert wait_for(lambda: waiters(src) == 3)
        upload.commit()
        result.commit()
        for t in (mt, bt, lt):
            t.join(120)
        assert mbox["r"].returncode == 0 and bbox["r"].returncode == 0, (mbox["r"].stderr, bbox["r"].stderr)
        assert lbox["r"] == {"ok": False, "code": "E-MAINTENANCE"}  # a new upload during the backup is refused
        assert src.code(b.usr, "exception_raise", company_id=b.cid, subject_type="SOURCE", subject_id=upload.res["source_id"],
                        code="UNTRUSTED_REQUEST", note="x") == "E-MAINTENANCE"
        files = members(decrypt(w, out, tmp_path / "d.tar"))
        man = json.loads(files["manifest.json"])
        keys = {x["storage_key"] for x in man["blobs"]}
        assert keys == {r[0] for r in src.sql("SELECT storage_key FROM tfai_source_blob")}  # exactly the committed rows
        assert f"{b.cid}/{sha[:2]}/{sha}" in keys and f"{b.cid}/11/{'1' * 64}" not in keys
        run_status = src.sql("SELECT status FROM tfai_task_run WHERE id = %s", [started["run_id"]])[0][0]
        assert run_status == "SUCCEEDED" and man["tables"]["tfai_task_run"]["rows"] == \
            src.sql("SELECT count(*) FROM tfai_task_run")[0][0]  # the AI result committed before the snapshot
        assert verify(w, out).returncode == 0
    finally:
        upload.commit()  # never leave a writer open (a failed assertion would otherwise block the Operator)
        result.commit()
        src.manage("tfai_maintenance", "--off")
