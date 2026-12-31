"""WP-09a increment A: the backup layer in K3 (FSD 1.0 FU-7, FU-8; TFAI-BDR-S3-001 §§2-6, 8, 9; OPS-009; OPS-015 set
format; ISSUE-0027).

One isolated synthetic instance (tests/b19_world.py) with three companies, a synthetic OpenPGP test key pair generated
per run (public key registered in K3, private key only in the test's own GnuPG home) and the local K4 stand-in
(operations/bk_local_agent.py) writing into a local folder laid out like the Owner's Drive. The tests run in file order
as nights of one installation: three rotations with an interrupted upload, a lost completion notice, a refused release
and a capacity refusal; then the login boundary, revocation, fences and the Operator commands. Every call of the K4
stand-in and of the tests goes through the signed tools (FSD FU-1; tfai_bk.agent_backup_*), as K2's backup module
makes them; the FU-1 check itself is tested in tests/test_wp09a_agent.py. Synthetic data only."""
import hashlib
import json
import os
import subprocess
import tarfile
import threading
import time
import uuid

import psycopg
import pytest
from psycopg import IsolationLevel, errors

from operations import bk_agent_client as sig
from operations.bk_local_agent import Agent, AgentError, LocalDrive, verify_folder
from .b19_world import Books, Inst, age_keys
from .conftest import synth_email

ENTRY_POINTS = set(sig.TOOLS) | {"agent_intake", "intake_wake", "desk_wake", "calendar_step", "push_step", "fx_step", "store_step", "ai_step", "mail_step"}  # the signed tools (WP-09a, WP-02, WP-12), the daily run (WP-11) the notifications (TFAI-DEC-R1C-001) the exchange rates (TFAI-DEC-NEXT-003), the Drive of the platform (TFAI-DEC-NEXT-006) and the mailbox of the owner (TFAI-DEC-NEXT-007), each with the binding check; not the internals
EXPORTED = ("BUSINESS_HISTORY", "REINIT")
STAGED = ("MATERIALIZED", "UPLOADING", "COMPLETE")


class Key:
    """A synthetic OpenPGP key pair in a GnuPG home of its own (BDR §8: the private key stays off K3)."""

    def __init__(self, home, ecc=False):
        self.home = home
        home.mkdir(mode=0o700)
        self.env = dict(os.environ, GNUPGHOME=str(home))
        if ecc:  # gpg's default ed25519/cv25519 pair, which pgcrypto cannot encrypt to
            self._gpg("--passphrase", "", "--quick-gen-key", "TFAI ECC test <ecc@synthetic.invalid>", "default",
                      "default", "1d")
        else:
            spec = home / "spec"
            spec.write_text("%no-protection\nKey-Type: RSA\nKey-Length: 2048\nSubkey-Type: RSA\nSubkey-Length: 2048\n"
                            "Name-Real: TFAI WP-09a test key\nName-Email: backup-test@synthetic.invalid\n"
                            "Expire-Date: 1d\n%commit\n")
            self._gpg("--gen-key", str(spec))
        self.public = home / "public.asc"
        self.public.write_bytes(self._gpg("--armor", "--export").stdout)
        self.secret = home / "secret.asc"
        self.secret.write_bytes(self._gpg("--armor", "--export-secret-keys").stdout)
        cols = self._gpg("--with-colons", "--list-keys").stdout.decode()
        self.fpr = next(line.split(":")[9] for line in cols.splitlines() if line.startswith("fpr:"))

    def _gpg(self, *args, data=None, check=True):
        return subprocess.run(["gpg", "--batch", "--quiet", *args], input=data, env=self.env, capture_output=True,
                              check=check, timeout=120)

    def decrypt(self, data):
        res = self._gpg("--decrypt", data=data, check=False)
        if res.returncode:
            raise AgentError("E-RESTORE-DECRYPT")
        return res.stdout

    def close(self):
        subprocess.run(["gpgconf", "--kill", "gpg-agent"], env=self.env, capture_output=True)


def out_json(res):
    return json.loads(res.stdout.strip().splitlines()[-1])


def bk_login(inst):
    return (f"host={os.environ['TFAI_DB_HOST']} port={os.environ['TFAI_DB_PORT']} dbname={inst.db} user=tfai_backup "
            f"password={os.environ['TFAI_BACKUP_DB_PASSWORD']}")


def register_agent(inst, label, authority=True):
    """A new agent through the Operator command; returns its registration code (shown once)."""
    args = ["tfai_bk", "agent-register", "--label", label] + (["--backup-authority"] if authority else [])
    res = inst.manage(*args)
    out = out_json(res)
    assert set(out) == {"agent_id", "label", "backup_authority", "registration_code"}, out
    assert out["registration_code"] not in res.stderr and "shown once" in res.stderr
    assert sig.parse_code(out["registration_code"]).agent_id == out["agent_id"]
    return out["registration_code"]


def binding_of(inst):
    """The build binding a Worker for this database sends (worker/src/db.js bindingOf)."""
    return sig.k2_binding(inst.sql("SELECT public.tfai_op_instance_binding()")[0][0])


def signed(w, method, body, cred=None, iso=None, conn=None):
    """One signed tool call through the tfai_backup login, committed (or in ``conn``'s open transaction). Returns
    K3's answer {ok, result} or {ok: false, code, detail}."""
    cred = cred or w["cred"]
    if conn is not None:
        return sig.call(conn, w["binding"], cred, method, body)
    with psycopg.connect(bk_login(w["inst"])) as c:
        if iso is not None:
            c.isolation_level = iso
        return sig.call(c, w["binding"], cred, method, body)


def refused(res):
    assert res["ok"] is False, res
    return res["code"]


def staged(inst):
    return inst.sql("SELECT set_id::text, state FROM tfai_bk.backup_set WHERE state = ANY(%s)", [list(STAGED)])


def parts_in_neon(inst):
    return inst.sql("SELECT count(*) FROM tfai_bk.backup_part")[0][0]


def touch(inst, label):
    """A committed business write (an Operator audit event), so the next night is not skipped."""
    with psycopg.connect(inst.migrator_dsn(), autocommit=True) as c:
        c.execute("INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                  "VALUES (NULL, NULL, 'OPERATOR', 'TEST_TOUCH', %s, '{}'::jsonb)", [f"test:{label}"])


def code_of(exc_info):
    return str(exc_info.value).split(":")[0].strip()


def plaintexts(w, set_id):
    """{table: [row text, ...]} of a set in the Drive folder, decrypted with the test private key."""
    drive = LocalDrive(w["root"])
    manifest = json.loads(drive.read(set_id, f"{set_id}.manifest.json"))
    out = {}
    for tbl, t in manifest["tables"].items():
        rows = []
        for p in t["parts"]:
            plain = w["key"].decrypt(drive.read(set_id, p["file"]))
            assert hashlib.sha256(plain).hexdigest() == p["plain_sha256"], p["file"]
            lines = plain.decode("utf-8").split("\n")
            assert lines[-1] == "" and len(lines) - 1 == p["rows"], p["file"]
            rows += lines[:-1]
        assert len(rows) == t["rows"], tbl
        out[tbl] = rows
    return manifest, out


def data_sha256(rows_by_table):
    """K3's data digest (tfai_bk.data_digest) recomputed from row texts: per table SHA-256 over the per-row SHA-256 hex
    lines in primary-key order, then SHA-256 over '<table> <rows> <sha>' lines in table order."""
    lines, tables = "", {}
    for tbl in sorted(rows_by_table):
        rows = rows_by_table[tbl]
        sha = hashlib.sha256("\n".join(hashlib.sha256(r.encode()).hexdigest() for r in rows).encode()).hexdigest()
        tables[tbl] = sha
        lines += f"{tbl} {len(rows)} {sha}\n"
    return hashlib.sha256(lines.encode()).hexdigest(), tables


@pytest.fixture(scope="module")
def w(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a")
    inst = Inst("bk", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-bk"), "--password-file", str(pw))
    books = {n: Books(inst, n) for n in ("BKA", "BKB", "BKC")}
    for b in books.values():
        b.approved()
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-test-a")
    cred, binding = sig.parse_code(code), binding_of(inst)
    root = tmp / "drive"
    world = {"inst": inst, "tmp": tmp, "books": books, "key": key, "agent_id": cred.agent_id, "cred": cred,
             "binding": binding, "root": root, "sets": [],
             "agent": lambda batch=7: Agent(bk_login(inst), code, root, binding, batch=batch)}
    yield world
    key.close()


# ---------------------------------------------------------------- install, class list, key
@pytest.mark.req("OPS-009")
def test_install_registers_a_class_for_every_table_and_one_public_key(w):
    inst = w["inst"]
    assert inst.sql("SELECT schema_head FROM tfai_instance WHERE id = 1") == [(82,)]  # release check (10 after WP-02, 11-16 after WP-03 A-F, 17-22 after WP-04, 23-27 after WP-05, 28-33 WP-06 A-F, 34 REL-R1, 35 REL-R1 verification)
    assert inst.sql("SELECT tfai_bk.class_check()")[0][0] == {"missing": [], "stale": []}
    classes = dict(inst.sql("SELECT tbl, class FROM tfai_bk.table_class"))
    assert classes["tfai_channel_key"] == classes["tfai_agent_secret"] == "CREDENTIAL"
    assert classes["tfai_agent_nonce"] == classes["tfai_channel_nonce"] == "EPHEMERAL_NONCE"
    assert classes["tfai_web_session"] == "LIVE_SESSION" and classes["django_session"] == "EPHEMERAL_SESSION"
    assert classes["tfai_connection"] == classes["tfai_instance"] == classes["tfai_agent"] == "REINIT"
    shown = out_json(inst.manage("tfai_bk", "key-show"))
    assert shown["fingerprint"] == w["key"].fpr and shown["active"] is True and "armored" not in shown
    # the same key again is a no-op; a private key, an ECC key or a file that is not a key is refused (BDR §8)
    again = out_json(inst.manage("tfai_bk", "key-register", "--public-key", str(w["key"].public)))
    assert again["outcome"] == "ALREADY_ACTIVE"
    junk = w["tmp"] / "junk.asc"
    junk.write_text("-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nnot a key\n-----END PGP PUBLIC KEY BLOCK-----\n")
    ecc = Key(w["tmp"] / "gnupg-ecc", ecc=True)
    try:
        for bad in (w["key"].secret, junk, ecc.public):
            res = inst.manage("tfai_bk", "key-register", "--public-key", str(bad), check=False)
            assert res.returncode != 0 and "E-BK-KEY" in res.stderr, (bad.name, res.stdout, res.stderr)
    finally:
        ecc.close()
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_key") == [(1,)]
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'BACKUP_KEY_REGISTERED'") == [(1,)]


@pytest.mark.req("OPS-009")
def test_a_table_without_a_class_stops_the_backup(w):
    inst = w["inst"]
    inst.sql("CREATE TABLE public.tfai_unclassified_probe (id int PRIMARY KEY)")
    try:
        with pytest.raises(AgentError) as e:
            w["agent"]().begin()
        assert code_of(e) == "E-BK-CLASS-MISSING" and "tfai_unclassified_probe" in str(e.value)
    finally:
        inst.sql("DROP TABLE public.tfai_unclassified_probe")
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set") == [(0,)]


# ---------------------------------------------------------------- three rotations (OPS-009 fixture)
@pytest.mark.req("OPS-009")
def test_night_1_interrupted_upload_leaves_one_open_set_and_nothing_in_drive_marked(w):
    inst, a = w["inst"], w["agent"]()
    with pytest.raises(AgentError) as e:
        a.run_cycle(stop_after_parts=3)
    assert code_of(e) == "E-AGENT-INTERRUPTED"
    [(sid, state)] = staged(inst)
    assert state == "UPLOADING"
    w["sets"].append(sid)
    names = LocalDrive(w["root"]).names(sid)
    assert len(names) == 3 and not [n for n in names if n.endswith((".COMPLETE", ".manifest.json"))]
    # a second begin is refused while the set is open (BDR §4 step 2, invariant (d))
    with pytest.raises(AgentError) as e:
        a.begin()
    assert code_of(e) == "E-BK-OPEN-SET" and sid in str(e.value)
    # the database itself refuses a second staged set (OD-055: never two sets in Neon)
    with pytest.raises(errors.UniqueViolation):
        inst.sql("INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, key_fingerprint, "
                 "schema_head, data_sha256, manifest, cipher_bytes) SELECT gen_random_uuid(), agent_id, 'MATERIALIZED', "
                 "now(), snapshot, key_fingerprint, schema_head, data_sha256, '{}', 0 FROM tfai_bk.backup_set")


@pytest.mark.req("OPS-009")
def test_night_2_resumes_completes_releases_and_skips_an_unchanged_night(w):
    inst, a = w["inst"], w["agent"]()
    sid = w["sets"][0]
    before = {n: (w["root"] / "TFAI-Backups" / sid / n).stat().st_mtime_ns for n in LocalDrive(w["root"]).names(sid)}
    res = a.run_cycle()
    outcomes = [x[0] for x in a.log]
    assert outcomes == ["COMPLETE", "RELEASED", "SKIPPED_UNCHANGED"], a.log
    assert res["outcome"] == "SKIPPED_UNCHANGED" and res["set_id"] == sid
    after = {n: (w["root"] / "TFAI-Backups" / sid / n).stat().st_mtime_ns for n in before}
    assert after == before  # resumed: the three good parts were kept, only missing ones fetched
    assert inst.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [sid]) == [("RELEASED",)]
    assert parts_in_neon(inst) == 0 and staged(inst) == []
    verify_folder(LocalDrive(w["root"]), sid)
    runs = [(r[0], r[1].get("code")) for r in inst.sql("SELECT outcome, detail FROM tfai_bk.backup_run ORDER BY run_no")]
    # the refused begins of the class test and of night 1 are in the history too (the status view shows them)
    assert runs == [("REFUSED", "E-BK-CLASS-MISSING"), ("MATERIALIZED", None), ("UPLOADING", None),
                    ("REFUSED", "E-BK-OPEN-SET"), ("COMPLETE", None), ("RELEASED", None), ("SKIPPED_UNCHANGED", None)]


@pytest.mark.req("OPS-009")
def test_night_3_lost_completion_notice_is_reconciled_the_next_night(w):
    inst = w["inst"]
    w["books"]["BKA"].approved()
    a = w["agent"]()
    res = a.run_cycle(lose_complete_notice=True)
    assert res["outcome"] == "MATERIALIZED" and a.log[-1][0] == "NOTICE_LOST"
    sid = res["set_id"]
    w["sets"].append(sid)
    assert staged(inst) == [(sid, "UPLOADING")]
    verify_folder(LocalDrive(w["root"]), sid)  # Drive already holds the whole set and its marker
    # next night: the open set is found, every part is already good, the marker's set is completed in K3
    a2 = w["agent"]()
    with pytest.raises(AgentError) as e:
        a2.begin()
    assert code_of(e) == "E-BK-OPEN-SET"
    assert a2.upload(sid) == "COMPLETE" and a2.log[-1] == ("COMPLETE", sid, 0)
    report = verify_folder(LocalDrive(w["root"]), sid)  # a repeated notice is harmless
    again = signed(w, "agent_backup_complete", {"set_id": sid, "report": {"manifest_sha256": report["manifest_sha256"],
                                                                          "parts": report["parts"]}})
    assert again == {"ok": True, "result": {"outcome": "ALREADY_COMPLETE"}}
    assert staged(inst) == [(sid, "COMPLETE")]


@pytest.mark.req("OPS-009")
def test_a_drive_report_that_does_not_match_the_manifest_blocks_release(w):
    inst = w["inst"]
    sid = w["sets"][1]
    n_parts = parts_in_neon(inst)
    good = verify_folder(LocalDrive(w["root"]), sid)
    bad_reports = [dict(good, manifest_sha256="0" * 64), dict(good, marker_manifest_sha256="0" * 64),
                   dict(good, parts=dict(list(good["parts"].items())[1:])),
                   dict(good, parts={**good["parts"], next(iter(good["parts"])): "f" * 64})]
    for rep in bad_reports:
        assert refused(signed(w, "agent_backup_release", {"set_id": sid, "drive": rep})) == "E-BK-DRIVE-NOT-VERIFIED"
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_run WHERE outcome = 'REFUSED' AND set_id = %s "
                    "AND detail ->> 'code' = 'E-BK-DRIVE-NOT-VERIFIED'", [sid]) == [(len(bad_reports),)]
    # K4 side: a damaged or extra file in Drive stops the rotation before K3 is asked
    folder = w["root"] / "TFAI-Backups" / sid
    part = folder / sorted(good["parts"])[0]
    original = part.read_bytes()
    part.write_bytes(original[:-1] + bytes([original[-1] ^ 1]))
    with pytest.raises(AgentError) as e:
        w["agent"]().release(sid)
    assert code_of(e) == "E-BK-DRIVE-CHECKSUM"
    part.write_bytes(original)
    (folder / "stray.txt").write_text("synthetic")
    with pytest.raises(AgentError) as e:
        w["agent"]().release(sid)
    assert code_of(e) == "E-BK-DRIVE-FILES"
    (folder / "stray.txt").unlink()
    assert staged(inst) == [(sid, "COMPLETE")] and parts_in_neon(inst) == n_parts  # the Neon copy is kept


@pytest.mark.req("OPS-009")
def test_capacity_refusal_reports_figures_and_changes_nothing(w):
    inst = w["inst"]
    sid = w["sets"][1]
    assert w["agent"]().release(sid) == "RELEASED"
    w["books"]["BKB"].approved()
    # a project near its storage limit: 60 MB outside the release tables (incompressible bytes)
    inst.sql("CREATE SCHEMA tfai_test_pad; CREATE TABLE tfai_test_pad.pad (b bytea); "
             "INSERT INTO tfai_test_pad.pad SELECT tfai_crypto.gen_random_bytes(1024) FROM generate_series(1, 60000)")
    try:
        res = inst.manage("tfai_bk", "config", "--storage-limit-bytes", "104857600", "--headroom-pct", "60",
                          "--source", "test: synthetic 100 MiB project limit")
        assert out_json(res)["storage_limit_bytes"] == 104857600
        runs_before = inst.sql("SELECT count(*) FROM tfai_bk.backup_run")[0][0]
        with pytest.raises(AgentError) as e:
            w["agent"]().run_cycle()
        msg = str(e.value)
        assert code_of(e) == "E-BK-CAPACITY" and "60 % of 104857600 bytes" in msg and "newest complete set 20" in msg
        assert staged(inst) == [] and parts_in_neon(inst) == 0
        # begin rolled back whole; only the refusal is recorded
        assert inst.sql("SELECT count(*) FROM tfai_bk.backup_run")[0][0] == runs_before + 1
        assert inst.sql("SELECT outcome, detail ->> 'code', detail ->> 'method' FROM tfai_bk.backup_run "
                        "ORDER BY run_no DESC LIMIT 1") == [("REFUSED", "E-BK-CAPACITY", "agent_backup_begin")]
    finally:
        inst.sql("DROP SCHEMA tfai_test_pad CASCADE")
    res = inst.manage("tfai_bk", "config", "--storage-limit-bytes", "1073741824", "--headroom-pct", "85",
                      "--source", "Neon Free plan: 1 GB per project (neon.com/pricing, read 2026-12-16)")
    assert out_json(res)["headroom_pct"] == 85
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'BACKUP_CONFIG_SET'") == [(2,)]
    # without a source the limit is not changed (BDR §6: the figure is a planning value read from the vendor)
    res = inst.manage("tfai_bk", "config", "--storage-limit-bytes", "2147483648", check=False)
    assert res.returncode != 0 and "E-BK-CONFIG" in res.stderr


@pytest.mark.req("OPS-009")
def test_night_5_third_rotation_and_drive_keeps_every_set(w):
    inst = w["inst"]
    a = w["agent"](batch=5)
    res = a.run_cycle()
    assert res["outcome"] == "MATERIALIZED" and a.log[-1][0] == "COMPLETE"
    w["sets"].append(res["set_id"])
    assert len(set(w["sets"])) == 3
    drive = LocalDrive(w["root"])
    for sid in w["sets"]:
        verify_folder(drive, sid)
    states = dict(inst.sql("SELECT set_id::text, state FROM tfai_bk.backup_set"))
    assert [states[s] for s in w["sets"]] == ["RELEASED", "RELEASED", "COMPLETE"]
    st = out_json(inst.manage("tfai_bk", "status"))
    assert st["class_check"] == {"missing": [], "stale": []} and st["key"]["fingerprint"] == w["key"].fpr
    assert [s["state"] for s in st["sets"]][:3] == ["COMPLETE", "RELEASED", "RELEASED"]
    assert "manifest" not in st["sets"][0] and st["staging_bytes"] > 0


# ---------------------------------------------------------------- the set itself (TFAI-BACKUP-3)
@pytest.mark.req("OPS-015")
@pytest.mark.req("OPS-009")
def test_the_set_is_tfai_backup_3_encrypted_to_the_key_and_reproduces_the_database(w):
    inst, sid = w["inst"], w["sets"][-1]
    manifest, rows = plaintexts(w, sid)
    assert manifest["format"] == "TFAI-BACKUP-3" and manifest["set_id"] == sid and manifest["schema_head"] == 82
    assert manifest["key_fingerprint"] == w["key"].fpr and manifest["batch_rows"] == 5
    classes = dict(inst.sql("SELECT tbl, class FROM tfai_bk.table_class"))
    assert set(manifest["tables"]) == {t for t, c in classes.items() if c in EXPORTED}
    assert manifest["excluded_tables"]["tfai_agent_secret"] == "CREDENTIAL"  # the agent key never leaves K3
    assert manifest["excluded_tables"] == {t: c for t, c in classes.items() if c not in EXPORTED}
    assert set(manifest["sequences"]) == {r[0] for r in inst.sql("SELECT sequencename FROM pg_sequences "
                                                                 "WHERE schemaname = 'public'")}
    files = [p["file"] for t in manifest["tables"].values() for p in t["parts"]]
    assert len(files) == manifest["part_count"] and all(f.startswith(sid + ".") and f.endswith(".pgp") for f in files)
    assert max(len(t["parts"]) for t in manifest["tables"].values()) > 1  # keyset batches of 5 rows
    drive = LocalDrive(w["root"])
    for f in files:  # OpenPGP ciphertext only: no synthetic company name in any part
        raw = drive.read(sid, f)
        assert b"CO-BKA Synthetic" not in raw and b"tfai_" not in raw
    # the plaintext equals the database: the same digest K3 computes now (nothing changed since the set)
    data_sha, tables = data_sha256(rows)
    assert data_sha == manifest["data_sha256"] == inst.sql("SELECT tfai_bk.data_digest() ->> 'data_sha256'")[0][0]
    for tbl, r in rows.items():
        assert len(r) == inst.sql(f'SELECT count(*) FROM public."{tbl}"')[0][0], tbl
        assert all(isinstance(json.loads(x), dict) for x in r), tbl
    assert manifest["last_audit_id"] == max(json.loads(x)["id"] for x in rows["tfai_audit_event"])
    # a wrong private key cannot read it
    other = Key(w["tmp"] / "gnupg-other")
    try:
        with pytest.raises(AgentError):
            other.decrypt(drive.read(sid, files[0]))
    finally:
        other.close()


@pytest.mark.req("OPS-009")
def test_a_set_is_one_snapshot_under_concurrent_writes(w):
    inst = w["inst"]
    sid = staged(inst)[0][0]
    assert w["agent"]().release(sid) == "RELEASED"
    touch(inst, "before")
    stop, written = threading.Event(), []

    def writer():
        with psycopg.connect(inst.migrator_dsn(), autocommit=True) as c:
            while not stop.is_set():
                written.append(c.execute(
                    "INSERT INTO tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) "
                    "VALUES (NULL, NULL, 'OPERATOR', 'TEST_TOUCH', 'test:concurrent', '{}'::jsonb) RETURNING id"
                ).fetchone()[0])
                time.sleep(0.01)

    t = threading.Thread(target=writer)
    t.start()
    try:
        time.sleep(0.2)
        a = w["agent"](batch=3)
        res = a.run_cycle()
    finally:
        stop.set()
        t.join()
    assert res["outcome"] == "MATERIALIZED", res
    w["sets"].append(res["set_id"])
    manifest, rows = plaintexts(w, res["set_id"])
    ids = [json.loads(x)["id"] for x in rows["tfai_audit_event"]]
    assert written and min(written) <= manifest["last_audit_id"] < max(written)  # writes ran during the set
    assert max(ids) == manifest["last_audit_id"]
    assert data_sha256(rows)[0] == manifest["data_sha256"]  # digest and parts read the same snapshot


# ---------------------------------------------------------------- refusals of begin
@pytest.mark.req("OPS-009")
def test_begin_refuses_without_repeatable_read_bad_batch_authority_key_or_when_busy(w):
    inst = w["inst"]
    sid = staged(inst)[0][0]
    assert w["agent"]().release(sid) == "RELEASED"
    touch(inst, "refusals")

    def begin(cred=None, batch=5, iso=IsolationLevel.REPEATABLE_READ):
        return refused(signed(w, "agent_backup_begin", {"batch": batch}, cred=cred, iso=iso))

    assert begin(iso=IsolationLevel.READ_COMMITTED) == "E-BK-ISOLATION"
    assert begin(batch=0) == begin(batch=10001) == "E-BK-LIMIT"
    assert begin(sig.Credential(str(uuid.uuid4()), os.urandom(32))) == "E-AGENT-UNKNOWN"  # FU-1 step 2
    assert begin(sig.parse_code(register_agent(inst, "k4-no-authority", authority=False))) == "E-AGENT-NO-BACKUP-AUTHORITY"
    with psycopg.connect(inst.super_url()) as holder:  # another run holds the run lock
        holder.execute("SELECT pg_advisory_xact_lock(hashtextextended('tfai-bk-run', 0))")
        assert begin() == "E-BK-BUSY"
    inst.sql("UPDATE tfai_bk.backup_key SET active = false")
    try:
        assert begin() == "E-BK-NO-KEY"
    finally:
        inst.sql("UPDATE tfai_bk.backup_key SET active = true")
    assert staged(inst) == []


@pytest.mark.req("OPS-009")
def test_begin_waits_for_maintenance_or_a_restore_holding_the_fence(w):
    inst = w["inst"]
    with psycopg.connect(inst.super_url()) as holder:  # the R0 fence in exclusive mode, as a restore holds it
        holder.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")
        # every signed tool takes the fence first (tfai_agent_check), so none runs during a restore
        for method, body in (("agent_backup_begin", {"batch": 5}), ("agent_backup_manifest", {"set_id": None})):
            with psycopg.connect(bk_login(inst)) as c:
                c.isolation_level = IsolationLevel.REPEATABLE_READ
                c.execute("SET LOCAL lock_timeout = '700ms'")
                with pytest.raises(errors.LockNotAvailable):
                    signed(w, method, body, conn=c)
    assert staged(inst) == []
    # business writers hold the fence in shared mode: a running backup never blocks them, nor they it
    with psycopg.connect(inst.super_url()) as writer:
        writer.execute("SELECT pg_advisory_xact_lock_shared(tfai_backup_lock_key())")
        res = w["agent"]().run_cycle()
    assert res["outcome"] == "MATERIALIZED"
    w["sets"].append(res["set_id"])


@pytest.mark.req("OPS-009")
def test_a_schema_change_committed_after_the_snapshot_of_begin_refuses_the_night(w):
    """begin's REPEATABLE READ snapshot is taken when its statement starts, before the fence is granted: a table rewrite
    or a column change committed in between would be read through the new definition with the old snapshot."""
    inst = w["inst"]
    assert w["agent"]().release(staged(inst)[0][0]) == "RELEASED"
    inst.sql("CREATE TABLE public.tfai_test_stale (id int PRIMARY KEY, v int); "
             "INSERT INTO public.tfai_test_stale SELECT g, g FROM generate_series(1, 50) g; "
             "INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_test_stale', 'BUSINESS_HISTORY', 'test')")
    try:
        for ddl in ("ALTER TABLE public.tfai_test_stale ALTER COLUMN v TYPE bigint",  # a rewrite: reads as empty
                    "ALTER TABLE public.tfai_test_stale ADD COLUMN w int"):  # a new column, no rewrite
            with psycopg.connect(bk_login(inst)) as c:
                c.isolation_level = IsolationLevel.REPEATABLE_READ
                c.execute("SELECT 1")  # the transaction's snapshot
                inst.sql(ddl)  # committed after the snapshot, before begin takes the fence
                res = signed(w, "agent_backup_begin", {"batch": 7}, conn=c)
                assert refused(res) == "E-BK-SNAPSHOT-STALE" and res["detail"].startswith("tfai_test_stale changed"), res
            assert staged(inst) == [] and parts_in_neon(inst) == 0
        # the same night with a snapshot taken after the change is consistent and proceeds
        with psycopg.connect(bk_login(inst)) as c:
            c.isolation_level = IsolationLevel.REPEATABLE_READ
            r = signed(w, "agent_backup_begin", {"batch": 7}, conn=c)["result"]
            assert r["outcome"] == "MATERIALIZED"
            got = signed(w, "agent_backup_manifest", {"set_id": r["set_id"]}, conn=c)["result"]
            manifest = json.loads(got["manifest_text"])
            c.rollback()  # nothing kept: the test table is removed below
        assert manifest["tables"]["tfai_test_stale"]["rows"] == 50
    finally:
        inst.sql("DROP TABLE public.tfai_test_stale; DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_test_stale'")
    touch(inst, "stale")
    res = w["agent"]().run_cycle()
    assert res["outcome"] == "MATERIALIZED" and "tfai_test_stale" not in json.loads(
        LocalDrive(w["root"]).read(res["set_id"], f"{res['set_id']}.manifest.json"))["tables"]
    w["sets"].append(res["set_id"])


# ---------------------------------------------------------------- the tfai_backup login and revocation
@pytest.mark.req("OPS-009")
def test_backup_login_reaches_the_six_signed_tools_and_no_table(w):
    inst = w["inst"]
    roles = dict((r[0], r[1:]) for r in inst.sql(
        "SELECT rolname, rolcanlogin, rolbypassrls, rolsuper, rolinherit FROM pg_roles "
        "WHERE rolname IN ('tfai_bk_owner', 'tfai_backup')"))
    assert roles == {"tfai_bk_owner": (False, True, False, True), "tfai_backup": (True, False, False, True)}
    assert inst.sql("SELECT count(*) FROM pg_auth_members a JOIN pg_roles r ON r.oid IN (a.member, a.roleid) "
                    "WHERE r.rolname = 'tfai_backup'") == [(0,)]
    tables = inst.sql("SELECT c.oid::regclass::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                      "WHERE n.nspname IN ('public', 'tfai_bk') AND c.relkind IN ('r', 'p', 'v', 'm', 'S')")
    reachable = inst.sql("SELECT t FROM unnest(%s::text[]) t WHERE has_table_privilege('tfai_backup', t, "
                         "'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')", [[t[0] for t in tables]])
    assert reachable == []
    fns = inst.sql("SELECT n.nspname, p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
                   "WHERE n.nspname IN ('public', 'tfai_bk') AND has_function_privilege('tfai_backup', p.oid, 'EXECUTE')")
    assert sorted(fns) == sorted(("tfai_bk", f) for f in ENTRY_POINTS)
    assert inst.sql("SELECT has_schema_privilege('tfai_backup', 'tfai_crypto', 'USAGE'), "
                    "has_schema_privilege('tfai_backup', 'public', 'CREATE')") == [(False, False)]
    with psycopg.connect(bk_login(inst), autocommit=True) as c:
        # the internal functions of increment A, the FU-1 check and the agent key are out of the login's reach: an
        # unsigned call names an agent id only, which is not a credential
        for q in ("SELECT count(*) FROM public.tfai_company", "SELECT count(*) FROM tfai_bk.backup_part",
                  "SELECT count(*) FROM public.tfai_agent_secret", "SELECT count(*) FROM public.tfai_agent_nonce",
                  "SELECT tfai_bk.class_check()", "SELECT tfai_bk.company_digest(gen_random_uuid())",
                  "SELECT tfai_bk.materialize(gen_random_uuid(), 5, '{}')",
                  "SELECT tfai_bk.begin(gen_random_uuid(), 5)", "SELECT tfai_bk.manifest(gen_random_uuid(), gen_random_uuid())",
                  "SELECT tfai_bk.part(gen_random_uuid(), gen_random_uuid(), 'tfai_company', 0)",
                  "SELECT tfai_bk.complete(gen_random_uuid(), gen_random_uuid(), '{}')",
                  "SELECT tfai_bk.release(gen_random_uuid(), gen_random_uuid(), '{}')",
                  "SELECT tfai_bk.prune(gen_random_uuid(), gen_random_uuid(), repeat('0', 64), false)",
                  "SELECT tfai_bk.retention()", "SELECT tfai_bk.installation_year_end()",
                  "SELECT tfai_bk.agent_entry('agent_backup_begin', '{}', '{}', '{}')",
                  "SELECT public.tfai_agent_check('{}', 'agent_backup_begin', 'INSTALLATION', '{}', '{}', true)",
                  "SELECT tfai_bk.agent_register('x', true)"):
            with pytest.raises(errors.InsufficientPrivilege):
                c.execute(q)


@pytest.mark.req("OPS-009")
def test_revocation_waits_for_a_running_call_and_abandons_the_open_set(w):
    inst = w["inst"]
    sid_a = staged(inst)[0][0]  # agent A's complete set of the previous test
    b = Agent(bk_login(inst), register_agent(inst, "k4-test-b"), w["root"], w["binding"], batch=50)
    b_id = b.agent
    # a K4 registered again releases its predecessor's complete set after re-verifying it in the same Drive
    with pytest.raises(AgentError) as e:
        b.begin()
    assert code_of(e) == "E-BK-RELEASE-FIRST" and sid_a in str(e.value)
    assert b.release(sid_a) == "RELEASED"
    touch(inst, "revoke")
    r = b.begin()
    assert r["outcome"] == "MATERIALIZED"
    sid_b = r["set_id"]
    # revocation waits while a backup call of the agent is running (shared agent lock, exclusive revoke)
    with psycopg.connect(bk_login(inst)) as running:
        assert signed(w, "agent_backup_manifest", {"set_id": sid_b}, cred=b.cred, conn=running)["ok"]
        with psycopg.connect(inst.migrator_dsn()) as m:
            m.execute("SET LOCAL lock_timeout = '700ms'")
            with pytest.raises(errors.LockNotAvailable):
                m.execute("SELECT tfai_bk.agent_revoke(%s)", [b_id])
    res = out_json(inst.manage("tfai_bk", "agent-revoke", "--agent", b_id))
    assert res == {"agent_id": b_id, "status": "REVOKED", "abandoned_sets": [sid_b]}
    # FU-1 step 6: every request of the revoked agent is refused and audited, whatever its tool
    for call in (lambda: b.upload(sid_b), lambda: b.begin(), lambda: b.staged()):
        with pytest.raises(AgentError) as e:
            call()
        assert code_of(e) == "E-AGENT-REVOKED"
    assert refused(signed(w, "agent_backup_part", {"set_id": sid_b, "table": "tfai_company", "part_no": 0},
                          cred=b.cred)) == "E-AGENT-REVOKED"
    assert inst.sql("SELECT detail ->> 'method' FROM tfai_audit_event WHERE action = 'AGENT_REFUSED' AND subject_ref = %s "
                    "AND detail ->> 'code' = 'E-AGENT-REVOKED' ORDER BY id", [f"agent:{b_id}"]) == [
        ("agent_backup_manifest",), ("agent_backup_begin",), ("agent_backup_manifest",), ("agent_backup_part",)]
    assert staged(inst) == [] and parts_in_neon(inst) > 0  # the abandoned ciphertext waits for the next begin
    assert inst.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'AGENT_REVOKED' AND subject_ref = %s",
                    [f"agent:{b_id}"]) == [(1,)]
    a = w["agent"]()
    res = a.run_cycle()
    assert res["outcome"] == "MATERIALIZED" and a.log[-1][0] == "COMPLETE"
    w["sets"].append(res["set_id"])
    cleared = inst.sql("SELECT detail FROM tfai_bk.backup_run WHERE outcome = 'STAGING_CLEARED'")
    assert cleared == [({"abandoned_sets": [sid_b]},)]
    assert inst.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [sid_b]) == [("ABANDONED",)]
    assert inst.sql("SELECT DISTINCT set_id::text FROM tfai_bk.backup_part") == [(res["set_id"],)]


# ---------------------------------------------------------------- FU-33 step 2 digest, schema fingerprint
@pytest.mark.req("OPS-015")
def test_company_digest_covers_the_company_tables_and_changes_only_for_that_company(w):
    inst, books = w["inst"], w["books"]
    with psycopg.connect(inst.migrator_dsn(), autocommit=True) as c:
        d = {n: c.execute("SELECT tfai_bk.company_digest(%s)", [b.cid]).fetchone()[0] for n, b in books.items()}
    forced = {r[0] for r in inst.sql(
        "SELECT c.relname FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'company_id' "
        "WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND c.relforcerowsecurity")}
    assert set(d["BKA"]["tables"]) == forced | {"tfai_company"}
    for n, b in books.items():
        assert d[n]["tables"]["tfai_company"]["rows"] == 1
        assert d[n]["tables"]["tfai_proposal"]["rows"] == inst.sql(
            "SELECT count(*) FROM tfai_proposal WHERE company_id = %s", [b.cid])[0][0] > 0
    assert len({x["digest_sha256"] for x in d.values()}) == 3
    books["BKC"].approved()
    with psycopg.connect(inst.migrator_dsn(), autocommit=True) as c:
        d2 = {n: c.execute("SELECT tfai_bk.company_digest(%s)", [b.cid]).fetchone()[0] for n, b in books.items()}
    assert d2["BKA"] == d["BKA"] and d2["BKB"] == d["BKB"] and d2["BKC"] != d["BKC"]
    changed = {t for t in d["BKC"]["tables"] if d2["BKC"]["tables"][t] != d["BKC"]["tables"][t]}
    assert {"tfai_proposal", "tfai_statement", "tfai_txn_line"} <= changed


@pytest.mark.req("OPS-015")
def test_schema_fingerprint_is_equal_on_a_fresh_install_of_the_same_release(w, tmp_path):
    inst = w["inst"]
    fresh = Inst("bk2", tmp_path).install()
    q = "SELECT tfai_bk.schema_fingerprint()"
    with psycopg.connect(inst.migrator_dsn()) as a, psycopg.connect(fresh.migrator_dsn()) as b:
        fa, fb = a.execute(q).fetchone()[0], b.execute(q).fetchone()[0]
    assert fa == fb and len(fa["schema_sha256"]) == 64 and fa["extensions"]["pgcrypto"]
    inst.sql("ALTER TABLE public.tfai_agent ADD COLUMN probe_col int")
    try:
        with psycopg.connect(inst.migrator_dsn()) as a:
            changed = a.execute(q).fetchone()[0]
        assert changed["schema_sha256"] != fa["schema_sha256"] and changed["parts"]["columns"] != fa["parts"]["columns"]
    finally:
        inst.sql("ALTER TABLE public.tfai_agent DROP COLUMN probe_col")


# ---------------------------------------------------------------- Operator commands, ISSUE-0027
@pytest.mark.req("OPS-009")
def test_roles_check_and_writes_refused_in_maintenance(w):
    inst = w["inst"]
    got = out_json(inst.manage("tfai_bk", "roles-check"))
    assert ["tfai_bk_owner", "tfai_migrator", False, True, False] in got["memberships"]
    inst.manage("tfai_maintenance", "--on")
    try:
        res = inst.manage("tfai_bk", "agent-register", "--label", "k4-maint", check=False)
        assert res.returncode != 0 and "MAINTENANCE" in (res.stdout + res.stderr)
        assert out_json(inst.manage("tfai_bk", "status"))["key"]["fingerprint"] == w["key"].fpr  # reads still work
    finally:
        inst.manage("tfai_maintenance", "--off")


@pytest.mark.req("OPS-009")
def test_issue_0027_operator_backup_reads_every_row_through_the_backup_owner(w):
    """The TFAI-BACKUP-2 fallback (BDR §7) on a cluster without a superuser: TFAI_BACKUP_DB_URL is the Operator's own
    login (no BYPASSRLS), which reads as tfai_bk_owner; the application login is refused."""
    inst, tmp = w["inst"], w["tmp"]
    key, pub = age_keys(tmp)
    url = (f"postgresql://tfai_migrator:{os.environ['TFAI_OPERATOR_DB_PASSWORD']}@{os.environ['TFAI_DB_HOST']}:"
           f"{os.environ['TFAI_DB_PORT']}/{inst.db}")
    app = (f"postgresql://tfai_app:{os.environ['TFAI_DB_PASSWORD']}@{os.environ['TFAI_DB_HOST']}:"
           f"{os.environ['TFAI_DB_PORT']}/{inst.db}")
    inst.manage("tfai_maintenance", "--on")
    try:
        refused = inst.manage("tfai_backup", "--out", str(tmp / "app.age"), "--recipient", pub, check=False,
                              TFAI_BACKUP_DB_URL=app)
        assert refused.returncode != 0 and "E-BACKUP-CONFIG" in refused.stderr, refused.stdout + refused.stderr
        assert not (tmp / "app.age").exists()
        archive = tmp / "migrator.age"
        out = out_json(inst.manage("tfai_backup", "--out", str(archive), "--recipient", pub, TFAI_BACKUP_DB_URL=url))
    finally:
        inst.manage("tfai_maintenance", "--off")
    res = inst.manage("tfai_backup_verify", "--archive", str(archive), "--identity", str(key), check=False)
    assert res.returncode == 0 and "BACKUP_VERIFIED" in res.stdout, res.stdout + res.stderr
    plain = tmp / "migrator.tar"
    subprocess.run(["age", "-d", "-i", str(key), "-o", str(plain), str(archive)], check=True, capture_output=True)
    with tarfile.open(plain) as t:
        man = json.loads(t.extractfile("manifest.json").read())
    assert out["tables"] == len(man["tables"])
    # the agent key and the request nonces are not in the Operator backup either (BDR §9, CREDENTIAL)
    assert "tfai_agent_secret" not in man["tables"] and "tfai_agent_nonce" not in man["tables"]
    assert inst.sql("SELECT count(*) FROM tfai_agent_secret")[0][0] >= 2
    for tbl in ("tfai_company", "tfai_proposal", "tfai_membership", "tfai_source_record"):
        assert man["tables"][tbl]["rows"] == inst.sql(f"SELECT count(*) FROM {tbl}")[0][0], tbl
    # every audit event up to the backup's own (written after the snapshot, as is the maintenance switch-off)
    assert man["tables"]["tfai_audit_event"]["rows"] == inst.sql(
        "SELECT count(*) FROM tfai_audit_event WHERE id < (SELECT id FROM tfai_audit_event WHERE subject_ref = %s)",
        [f"backup:{out['backup_id']}"])[0][0]
    assert man["tables"]["tfai_company"]["rows"] == 3
