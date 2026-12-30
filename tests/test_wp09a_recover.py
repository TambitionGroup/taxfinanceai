"""WP-09a increment B: recovery of TFAI-BACKUP-3 sets (FSD 1.0 FU-8, FU-33 (b) step 3; TFAI-BDR-S3-001 §§8 to 11,
recovery steps 1 to 11 and 17; OPS-015; OPS-003 and NFR-006 mechanism, final drill WP-09b).

A synthetic source instance (tests/b19_world.py) with three companies makes one set through the local K4 stand-in
and the tfai_backup login, encrypted to a synthetic OpenPGP key generated per run. Fresh installations of the same
release are the isolated targets. The Operator command tfai_recover reads, decrypts and restores the set; the
negatives run against copies of the set folder, forged consistently where the check under test sits behind the hash
checks. Each target is used once. Synthetic data only."""
import json
import os
import shutil
import subprocess
import uuid
import zipfile
from urllib.parse import quote

import psycopg
import pytest

from operations import recover
from operations.bk_local_agent import MARKER_FORMAT, Agent, LocalDrive
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_b19_release import quarantine, release
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent

LINE_ENDS = "Synthetic words\u2028copied from\u2029a page\u0085with other line ends"  # they stand in a row of the set as they are, and none of them ends the row


def target_url(inst):
    return (f"postgresql://tfai_migrator:{quote(os.environ['TFAI_OPERATOR_DB_PASSWORD'], safe='')}@"
            f"{os.environ['TFAI_DB_HOST']}:{os.environ['TFAI_DB_PORT']}/{inst.db}")


def recover_cli(inst, *args, target=None):
    """manage.py tfai_recover with the target database in the environment, as the Operator runs it."""
    return inst.manage("tfai_recover", *[str(a) for a in args], check=False,
                       **({"TFAI_RECOVER_TARGET_URL": target_url(target)} if target else {}))


def refused(res):
    assert res.returncode != 0, res.stdout
    return res.stderr.strip().splitlines()[-1].removeprefix("CommandError: ")


def attempts(inst):
    return inst.sql("SELECT state, set_id::text FROM tfai_bk.restore_attempt")


def fresh(rw, label):
    return Inst(label, rw["tmp"]).install()


def copy_set(rw, label):
    """A copy of the set folder under a root of its own: (root, set folder)."""
    root = rw["tmp"] / f"copy-{label}"
    d = root / recover.FOLDER / rw["sid"]
    shutil.copytree(rw["set_dir"], d)
    return root, d


def rewrite(d, manifest):
    """Write a manifest and a consistent marker for it (a forger with write access to the folder)."""
    sid = d.name
    text = json.dumps(manifest).encode()
    (d / f"{sid}.manifest.json").write_bytes(text)
    (d / f"{sid}.COMPLETE").write_bytes(json.dumps({"format": MARKER_FORMAT, "set_id": sid,
                                                     "manifest_sha256": recover.sha256(text)}).encode())


def manifest_of(d):
    return json.loads((d / f"{d.name}.manifest.json").read_bytes())


def replace_part(rw, d, m, tbl, part_no, plain):
    """Encrypt ``plain`` to the set's public key as part ``part_no`` of ``tbl`` and update the manifest's figures."""
    p = m["tables"][tbl]["parts"][part_no]
    cipher = rw["key"]._gpg("--encrypt", "--recipient", rw["key"].fpr, "--trust-model", "always", data=plain).stdout
    (d / p["file"]).write_bytes(cipher)
    m["cipher_bytes"] += len(cipher) - p["cipher_bytes"]
    p.update(plain_sha256=recover.sha256(plain), cipher_sha256=recover.sha256(cipher), cipher_bytes=len(cipher),
             rows=plain.count(b"\n"))


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-recover")
    src = Inst("rs", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-rs"), "--password-file", str(pw))
    books = {n: Books(src, n) for n in ("RSA", "RSB", "RSC")}
    books["RSA"].p = books["RSA"].approved()
    books["RSB"].p = books["RSB"].posted()  # a restore obligation (POSTED_PENDING_VERIFICATION)
    c = books["RSC"]  # a source in custody, checked by the restore sweep of step 17
    src.register(c.owner, c.cid, b"Synthetic custody note of RSC\n", "rsc-note.txt")
    # a text with line ends that end no row of a part (Unicode U+2028, U+2029 and U+0085)
    src.ok(books["RSA"].owner, "requirement_add", company_id=books["RSA"].cid, words=LINE_ENDS, understanding="Synthetic understanding", effect="AT_ONCE")
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(src, "k4-recover")
    root = tmp / "drive"
    res = Agent(bk_login(src), code, root, binding_of(src), batch=5).run_cycle()
    assert res["outcome"] == "MATERIALIZED"
    sid = res["set_id"]
    assert src.sql("SELECT state FROM tfai_bk.backup_set WHERE set_id = %s", [sid])[0][0] == "COMPLETE"
    # FU-33 step 2 stand-in: each company's digest under the set's state (nothing written since the snapshot)
    digests = {n: src.sql("SELECT tfai_bk.company_digest(%s)", [b.cid])[0][0] for n, b in books.items()}
    t1 = fresh({"tmp": tmp}, "rt1")
    w = {"src": src, "tmp": tmp, "books": books, "key": key, "root": root, "sid": sid,
         "set_dir": LocalDrive(root).folder(sid), "digests": digests, "t1": t1}
    w["manifest"] = manifest_of(w["set_dir"])
    yield w
    key.close()


# ------------------------------------------------------------------------------------------------ reading the set
@pytest.mark.req("OPS-015")
def test_list_and_verify_read_the_set_without_the_key(rw):
    src, sid, m = rw["src"], rw["sid"], rw["manifest"]
    res = recover_cli(src, "list", "--folder", rw["root"])
    assert res.returncode == 0, res.stderr
    sets = out_json(res)
    assert [(s["set_id"], s["state"], s["restore_verified"]) for s in sets] == [(sid, "COMPLETE", False)]
    assert sets[0]["part_count"] == m["part_count"] == sum(len(t["parts"]) for t in m["tables"].values())
    assert any(len(t["parts"]) > 1 for t in m["tables"].values())  # batch 5: some tables span several parts
    res = recover_cli(src, "verify", "--folder", rw["root"], "--set", sid)
    assert res.returncode == 0 and res.stdout.splitlines()[0] == "SET_VERIFIED", res.stderr
    got = out_json(res)
    assert got["manifest_sha256"] == recover.sha256((rw["set_dir"] / f"{sid}.manifest.json").read_bytes())
    assert got["rows"] == sum(t["rows"] for t in m["tables"].values()) and got["parts"] == m["part_count"]
    # the drill record of BDR §12 may sit beside the set; nothing else may
    root, d = copy_set(rw, "verified")
    (d / f"{sid}{recover.VERIFIED_SUFFIX}").write_text("{}")
    assert recover.read_set(root, sid)["set_id"] == sid
    assert [s["restore_verified"] for s in recover.list_sets(root)] == [True]


@pytest.mark.req("OPS-015")
def test_a_damaged_missing_or_extra_file_or_a_second_marker_is_refused(rw):
    sid, m = rw["sid"], rw["manifest"]
    some = sorted(p["file"] for t in m["tables"].values() for p in t["parts"])
    cases = {
        "damaged": lambda d: (d / some[0]).write_bytes(b"\0" + (d / some[0]).read_bytes()[1:]),
        "missing": lambda d: (d / some[1]).unlink(),
        "extra": lambda d: (d / "notes.txt").write_text("synthetic"),
        "second-marker": lambda d: (d / f"{uuid.uuid4()}.COMPLETE").write_text("{}"),
        "manifest-edited": lambda d: (d / f"{sid}.manifest.json").write_bytes(
            (d / f"{sid}.manifest.json").read_bytes().replace(b'"batch_rows": 5', b'"batch_rows": 6')),
    }
    codes = {}
    for label, damage in cases.items():
        root, d = copy_set(rw, label)
        damage(d)
        res = recover_cli(rw["src"], "verify", "--folder", root, "--set", sid)
        codes[label] = refused(res).split(":")[0]
    assert codes == {"damaged": "E-RECOVER-CHECKSUM", "missing": "E-RECOVER-FILES", "extra": "E-RECOVER-FILES",
                     "second-marker": "E-RECOVER-MARKER", "manifest-edited": "E-RECOVER-MANIFEST"}


@pytest.mark.req("OPS-015")
def test_a_consistently_forged_manifest_with_a_part_gap_or_a_wrong_file_name_is_refused(rw):
    sid = rw["sid"]
    multi = next(t for t, v in rw["manifest"]["tables"].items() if len(v["parts"]) >= 2)

    def gap(m, d):  # the last part renumbered one higher, its file renamed to match
        parts = m["tables"][multi]["parts"]
        p, n = parts[-1], len(parts)
        new = f"{sid}.{multi}.{n:05d}.pgp"
        (d / p["file"]).rename(d / new)
        p.update(part_no=n, file=new)

    def duplicate(m, d):
        m["tables"][multi]["parts"][1]["part_no"] = 0

    def renamed(m, d):
        p = m["tables"][multi]["parts"][0]
        (d / p["file"]).rename(d / "elsewhere.pgp")
        p["file"] = "elsewhere.pgp"

    for label, edit in (("gap", gap), ("duplicate", duplicate), ("renamed", renamed)):
        root, d = copy_set(rw, label)
        m = manifest_of(d)
        edit(m, d)
        m["part_count"] = sum(len(t["parts"]) for t in m["tables"].values())
        m["cipher_bytes"] = sum(p["cipher_bytes"] for t in m["tables"].values() for p in t["parts"])
        m["tables"][multi]["rows"] = sum(p["rows"] for p in m["tables"][multi]["parts"])
        rewrite(d, m)
        with pytest.raises(recover.RecoverError) as exc:
            recover.read_set(root, sid)
        assert str(exc.value).startswith("E-RECOVER-MANIFEST: table " + multi), (label, str(exc.value))


@pytest.mark.req("OPS-015")
def test_tfai_backup_2_archives_zip_files_and_other_formats_are_refused_with_e_bk_format(rw):
    src, tmp = rw["src"], rw["tmp"]
    age_file = tmp / "backup-2.tfai.age"
    plain = tmp / "plain.txt"
    plain.write_text("synthetic")
    subprocess.run(["age-keygen", "-o", str(tmp / "k.age")], check=True, capture_output=True)
    pub = next(line.split(": ", 1)[1] for line in (tmp / "k.age").read_text().splitlines() if "public key" in line)
    subprocess.run(["age", "-r", pub.strip(), "-o", str(age_file), str(plain)], check=True, capture_output=True)
    zip_file = tmp / "export.zip"
    with zipfile.ZipFile(zip_file, "w") as z:
        z.writestr("manifest.json", "{}")
    msgs = {}
    for label, path in (("age", age_file), ("zip", zip_file)):
        msgs[label] = refused(recover_cli(src, "verify", "--folder", tmp, "--set", path))
    assert msgs["age"].startswith("E-BK-FORMAT: TFAI-BACKUP-2 archive (age): restore it with tfai_restore")
    assert msgs["zip"].startswith("E-BK-FORMAT: a ZIP file (R0 export) is not a backup set")
    # a set folder whose manifest names another format, consistently marked
    root, d = copy_set(rw, "format")
    m = manifest_of(d)
    m["format"] = "TFAI-BACKUP-2"
    rewrite(d, m)
    assert refused(recover_cli(src, "verify", "--folder", root, "--set", rw["sid"])).startswith(
        "E-BK-FORMAT: the manifest is 'TFAI-BACKUP-2'")
    # the listing shows them as not a set instead of failing
    states = {s["name"]: s["state"] for s in recover.list_sets(tmp)}
    assert states.get(age_file.name) == "NOT_A_SET"


# ------------------------------------------------------------------------------------------------ decryption
@pytest.mark.req("OPS-015")
def test_the_wrong_private_key_a_public_key_and_a_damaged_ciphertext_are_refused(rw):
    src, sid, t1 = rw["src"], rw["sid"], rw["t1"]
    other = Key(rw["tmp"] / "gnupg-other")
    try:
        msg = refused(recover_cli(src, "decrypt", "--folder", rw["root"], "--set", sid, "--key-file", other.secret))
        assert msg.startswith("E-RECOVER-KEY: the set is encrypted to " + rw["manifest"]["key_fingerprint"])
        # the wrong key against the target: refused before the target is touched
        msg = refused(recover_cli(src, "verify-company", "--folder", rw["root"], "--set", sid, "--key-file", other.secret,
                                  "--company", rw["books"]["RSA"].cid, target=t1))
        assert msg.startswith("E-RECOVER-KEY")
    finally:
        other.close()
    assert refused(recover_cli(src, "decrypt", "--folder", rw["root"], "--set", sid, "--key-file", rw["key"].public)
                   ).startswith("E-RECOVER-KEY: the key file holds no private key")
    # a part whose bytes were changed and whose hashes were forged to match: gpg refuses it
    root, d = copy_set(rw, "cipher")
    m = manifest_of(d)
    tbl = next(t for t in sorted(m["tables"]) if m["tables"][t]["parts"])
    p = m["tables"][tbl]["parts"][0]
    data = bytearray((d / p["file"]).read_bytes())
    data[len(data) // 2] ^= 0xFF
    (d / p["file"]).write_bytes(bytes(data))
    p.update(cipher_sha256=recover.sha256(bytes(data)))
    rewrite(d, m)
    assert refused(recover_cli(src, "decrypt", "--folder", root, "--set", sid, "--key-file", rw["key"].secret)
                   ).startswith(f"E-RECOVER-DECRYPT: {p['file']}")
    # two parts swapped (each re-encrypted correctly, hashes forged): the plaintext hash catches it
    root, d = copy_set(rw, "swap")
    m = manifest_of(d)
    multi = next(t for t, v in m["tables"].items() if len(v["parts"]) >= 2)
    a, b = m["tables"][multi]["parts"][:2]
    (d / a["file"]).rename(d / "tmp")
    (d / b["file"]).rename(d / a["file"])
    (d / "tmp").rename(d / b["file"])
    a["cipher_sha256"], b["cipher_sha256"] = b["cipher_sha256"], a["cipher_sha256"]
    a["cipher_bytes"], b["cipher_bytes"] = b["cipher_bytes"], a["cipher_bytes"]
    rewrite(d, m)
    assert refused(recover_cli(src, "decrypt", "--folder", root, "--set", sid, "--key-file", rw["key"].secret)
                   ).startswith(f"E-RECOVER-PLAINTEXT: {a['file']}")
    # and the right key decrypts every part of the real set
    res = recover_cli(src, "decrypt", "--folder", rw["root"], "--set", sid, "--key-file", rw["key"].secret)
    assert res.returncode == 0, res.stderr
    got = out_json(res)
    assert sorted(got["companies"]) == sorted(b.cid for b in rw["books"].values())
    assert attempts(t1) == []


# ------------------------------------------------------------------------------------------------ the target
@pytest.mark.req("OPS-015")
def test_a_target_of_another_release_too_small_or_not_fresh_is_refused_and_left_unused(rw):
    src, sid, t1 = rw["src"], rw["sid"], rw["t1"]
    args = ("verify-company", "--folder", rw["root"], "--set", sid, "--key-file", rw["key"].secret,
            "--company", rw["books"]["RSA"].cid)
    before = t1.sql("SELECT tfai_bk.schema_fingerprint() ->> 'schema_sha256'")[0][0]
    t1.sql("ALTER TABLE tfai_company ADD COLUMN zz_probe integer")
    try:
        assert refused(recover_cli(src, *args, target=t1)).startswith("E-RECOVER-SCHEMA: the target is not the set's release")
    finally:
        t1.sql("ALTER TABLE tfai_company DROP COLUMN zz_probe")
    assert t1.sql("SELECT tfai_bk.schema_fingerprint() ->> 'schema_sha256'")[0][0] == before
    # a table the set does not list (a consistently forged set without it): E-BK-COVERAGE
    root, d = copy_set(rw, "coverage")
    m = manifest_of(d)
    gone = "tfai_restore_obligation"
    for p in m["tables"].pop(gone)["parts"]:
        (d / p["file"]).unlink()
    m["part_count"] = sum(len(t["parts"]) for t in m["tables"].values())
    m["cipher_bytes"] = sum(p["cipher_bytes"] for t in m["tables"].values() for p in t["parts"])
    rewrite(d, m)
    msg = refused(recover_cli(src, "verify-company", "--folder", root, "--set", sid, "--key-file", rw["key"].secret,
                              "--company", rw["books"]["RSA"].cid, target=t1))
    assert msg.startswith("E-BK-COVERAGE") and gone in msg
    assert refused(recover_cli(src, *args, "--storage-limit-bytes", 1, target=t1)).startswith("E-RECOVER-CAPACITY")
    # a company that is not in the set
    assert refused(recover_cli(src, "verify-company", "--folder", rw["root"], "--set", sid, "--key-file",
                               rw["key"].secret, "--company", str(uuid.uuid4()), target=t1)).startswith("E-BK-COMPANY")
    # the installation the set came from
    assert refused(recover_cli(src, *args, target=src)).startswith(
        "E-RECOVER-TARGET: " + src.db + " is the installation the set was taken from")
    assert attempts(src) == [] and attempts(t1) == []


@pytest.mark.req("OPS-015", "OPS-003", "NFR-006")
def test_verify_company_restores_into_a_fresh_target_and_reproduces_the_company_digest(rw):
    """--company repeated: every named company is compared in the one restore (the QA phase RESTORE)."""
    src, sid, t1, m = rw["src"], rw["sid"], rw["t1"], rw["manifest"]
    a, b = rw["books"]["RSA"], rw["books"]["RSB"]
    out = rw["tmp"] / "verification.json"
    res = recover_cli(src, "verify-company", "--folder", rw["root"], "--set", sid, "--key-file", rw["key"].secret,
                      "--company", a.cid, "--company", b.cid, "--out", out, target=t1)
    assert res.returncode == 0, res.stderr
    assert res.stdout.splitlines()[0] == "COMPANY_RESTORE_VERIFIED"
    rec = out_json(res)
    assert rec == json.loads(out.read_text())
    assert rec["format"] == "TFAI-RESTORE-VERIFICATION-1" and rec["result"] == "VERIFIED" and rec["set_id"] == sid
    assert all(rec["checks"].values()) and len(rec["checks"]) == 13, rec["checks"]
    assert rec["data_sha256"] == m["data_sha256"]
    # FU-33 step 3: the restored company's per-table counts and hashes equal the source's under the set's state
    got, want = rec["company_digests"][a.cid], rw["digests"]["RSA"]
    assert {k: (v, got["tables"].get(k)) for k, v in want["tables"].items() if got["tables"].get(k) != v} == {}
    assert rec["company_digests"] == {a.cid: want, b.cid: rw["digests"]["RSB"]}
    assert rec["restore"]["rows_loaded"] == sum(t["rows"] for t in m["tables"].values())
    assert rec["restore"]["companies_quarantined"] == 3 and rec["restore"]["restore_obligations"] == 2
    assert t1.sql("SELECT words FROM tfai_requirement") == [(LINE_ENDS,)]
    # the target as the read-back saw it (BDR §9, §10)
    assert attempts(t1) == [("RESTORED", sid)]
    inst = t1.sql("SELECT mode, backup_id::text, deploy_epoch, instance_uid::text FROM tfai_instance")[0]
    assert inst == ("RESTORED_QUARANTINE", sid, m["instance"]["deploy_epoch"] + 1, m["instance"]["instance_uid"])
    assert t1.sql("SELECT count(*) FILTER (WHERE revoked_at IS NULL), count(*) FROM tfai_connection")[0][0] == 0
    assert t1.sql("SELECT count(*) FROM tfai_agent WHERE status = 'ACTIVE'")[0][0] == 0
    assert t1.sql("SELECT count(*) FROM tfai_agent")[0][0] == 1  # the source's agent, revoked
    assert "tfai_agent_secret" in m["excluded_tables"]  # and without its key (CREDENTIAL): registered again
    for tbl in m["excluded_tables"]:
        assert t1.sql(f"SELECT count(*) FROM public.{tbl}")[0][0] == 0, tbl
    for tbl, t in m["tables"].items():
        if tbl not in ("tfai_instance", "tfai_audit_event", "tfai_company_quarantine", "tfai_restore_obligation"):
            assert t1.sql(f"SELECT count(*) FROM public.{tbl}")[0][0] == t["rows"], tbl
    assert t1.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'INSTANCE_RESTORED'")[0][0] == 1
    assert t1.sql("SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid WHERE c.relnamespace = "
                  "'public'::regnamespace AND NOT t.tgisinternal AND t.tgenabled = 'D'")[0][0] == 0
    assert src.sql("SELECT count(*) FROM pg_constraint WHERE connamespace = 'public'::regnamespace AND contype = 'f'") == \
        t1.sql("SELECT count(*) FROM pg_constraint WHERE connamespace = 'public'::regnamespace AND contype = 'f' "
               "AND convalidated")
    assert src.sql("SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relforcerowsecurity "
                   "ORDER BY 1") == t1.sql("SELECT relname FROM pg_class WHERE relnamespace = 'public'::regnamespace "
                                           "AND relforcerowsecurity ORDER BY 1")
    # the source is unchanged by any of it
    assert attempts(src) == [] and src.sql("SELECT mode FROM tfai_instance")[0][0] == "NORMAL"


@pytest.mark.req("OPS-015")
def test_a_used_target_is_refused_and_a_change_after_the_set_gives_another_company_digest(rw):
    src, sid, t1 = rw["src"], rw["sid"], rw["t1"]
    a, b = rw["books"]["RSA"], rw["books"]["RSB"]
    msg = refused(recover_cli(src, "verify-company", "--folder", rw["root"], "--set", sid, "--key-file",
                              rw["key"].secret, "--company", a.cid, target=t1))
    assert msg.startswith(f"E-RECOVER-TARGET-USED: {t1.db} already holds restore attempt")
    assert attempts(t1) == [("RESTORED", sid)]
    # stale data: company A changes on the source after the set; its digest no longer equals the verified one,
    # while company B, unchanged, still equals its digest under the set's state
    a.approved()
    now = {n: src.sql("SELECT tfai_bk.company_digest(%s)", [x.cid])[0][0] for n, x in (("RSA", a), ("RSB", b))}
    assert now["RSA"] != rw["digests"]["RSA"] and now["RSB"] == rw["digests"]["RSB"]
    changed = sorted(t for t, v in now["RSA"]["tables"].items() if v != rw["digests"]["RSA"]["tables"].get(t))
    assert "tfai_proposal" in changed


@pytest.mark.req("OPS-015")
def test_a_failed_restore_marks_the_target_failed_rolls_everything_back_and_the_target_is_never_reused(rw):
    src, sid = rw["src"], rw["sid"]
    t2 = fresh(rw, "rt2")
    fresh_rows = t2.sql("SELECT count(*) FROM tfai_tool")[0][0]
    fresh_seqs = t2.sql("SELECT tfai_bk.sequence_state()")[0][0]
    # the set continues some sequences elsewhere than the fresh install, so a restart that stayed would show
    assert any(t2.sql("SELECT tfai_bk.sequence_next(%s::jsonb)", [json.dumps(v)])[0][0]
               != t2.sql("SELECT tfai_bk.sequence_next(%s::jsonb)", [json.dumps(fresh_seqs[k])])[0][0]
               for k, v in rw["manifest"]["sequences"].items())
    # a consistently forged set (re-encrypted to the public key, hashes, manifest and marker matching) whose company
    # rows carry a column this release does not have: refused inside the load transaction
    root, d = copy_set(rw, "columns")
    m = manifest_of(d)
    key = rw["key"]
    plain = key.decrypt((d / m["tables"]["tfai_company"]["parts"][0]["file"]).read_bytes())
    rows = [json.loads(line) | {"zz_column": 1} for line in plain.decode().splitlines()]
    replace_part(rw, d, m, "tfai_company", 0, "".join(json.dumps(r) + "\n" for r in rows).encode())
    rewrite(d, m)
    msg = refused(recover_cli(src, "restore", "--folder", root, "--set", sid, "--key-file", key.secret, target=t2))
    assert msg.startswith("E-RECOVER-FAILED: E-RECOVER-COLUMNS:") and "tfai_company" in msg
    assert msg.endswith(f"the target {t2.db} is marked FAILED: drop it and create a fresh database (BDR §10)")
    state = t2.sql("SELECT state, detail ->> 'error', finished_at IS NOT NULL FROM tfai_bk.restore_attempt")
    assert state[0][0] == "FAILED" and state[0][1].startswith("E-RECOVER-COLUMNS") and state[0][2]
    # everything of the load transaction rolled back: the fresh install's rows, triggers, keys and RLS as installed
    assert t2.sql("SELECT count(*) FROM tfai_tool")[0][0] == fresh_rows > 0
    assert t2.sql("SELECT count(*) FROM tfai_company")[0][0] == 0
    assert t2.sql("SELECT count(*) FROM tfai_instance")[0][0] == 0  # not bootstrapped: no instance row
    # FU-8 step 5: the sequences were restarted by ALTER SEQUENCE in the failed transaction, and the restart rolled back
    assert t2.sql("SELECT tfai_bk.sequence_state()")[0][0] == fresh_seqs
    assert t2.sql("SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' "
                  "AND relforcerowsecurity")[0][0] == \
        src.sql("SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' "
                "AND relforcerowsecurity")[0][0]
    # the real set is refused too: a failed target is never reused
    msg = refused(recover_cli(src, "restore", "--folder", rw["root"], "--set", sid, "--key-file", key.secret, target=t2))
    assert msg.startswith(f"E-RECOVER-TARGET-USED: {t2.db}")
    # a forged data digest (rows intact, manifest digest changed): the restored rows do not hash to it
    t3 = fresh(rw, "rt3")
    root, d = copy_set(rw, "digest")
    m = manifest_of(d)
    m["data_sha256"] = "0" * 64
    rewrite(d, m)
    msg = refused(recover_cli(src, "restore", "--folder", root, "--set", sid, "--key-file", key.secret, target=t3))
    assert msg.startswith("E-RECOVER-FAILED: E-RECOVER-DIGEST: the restored rows hash to " + rw["manifest"]["data_sha256"])
    assert [s for s, _ in attempts(t3)] == ["FAILED"] and t3.sql("SELECT count(*) FROM tfai_company")[0][0] == 0
    # FU-8 step 2: inside the restore transaction the catalog fingerprint is compared again (the tool checked it first)
    t5 = fresh(rw, "rt5")
    m = json.loads(json.dumps(rw["manifest"]))
    m["schema"]["schema_sha256"] = "0" * 64
    with psycopg.connect(target_url(t5)) as c:
        c.execute("SELECT tfai_bk.restore_begin(%s, %s, %s)", [sid, "0" * 64, str(uuid.uuid4())])
        c.commit()
        with pytest.raises(psycopg.errors.RaiseException) as exc:
            c.execute("SELECT tfai_bk.restore_prepare(%s::jsonb)", [json.dumps(m)])
        assert str(exc.value).startswith("E-RECOVER-SCHEMA: the target's schema fingerprint is not the set's")


@pytest.mark.req("OPS-015")
def test_a_database_with_a_user_is_not_a_restore_target(rw):
    t4 = fresh(rw, "rt4")
    pw = rw["tmp"] / "t4.pw"
    pw.write_text(uuid.uuid4().hex)
    t4.manage("tfai_bootstrap", "--email", synth_email("first-rt4"), "--password-file", str(pw))
    msg = refused(recover_cli(rw["src"], "restore", "--folder", rw["root"], "--set", rw["sid"], "--key-file",
                              rw["key"].secret, target=t4))
    assert msg.startswith(f"E-RECOVER-TARGET-NOT-EMPTY: {t4.db} holds 1 users and 0 companies")
    assert attempts(t4) == []
    # the load functions refuse out of order, and only the release table owner may begin
    with pytest.raises(Exception) as exc:
        t4.sql("SELECT tfai_bk.restore_prepare(%s::jsonb)", [json.dumps(rw["manifest"])])
    assert "E-RECOVER-ORDER" in str(exc.value)
    with psycopg.connect(t4.app_dsn(), autocommit=True) as c:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            c.execute("SELECT tfai_bk.restore_begin(%s, %s, %s)", [rw["sid"], "0" * 64, str(uuid.uuid4())])


# ------------------------------------------------------------------------------------------------ step 17
@pytest.mark.req("OPS-003", "NFR-006")
def test_step_17_one_restored_company_is_released_with_fresh_credentials_and_the_others_stay_quarantined(rw):
    src, t1 = rw["src"], rw["t1"]
    c, a = rw["books"]["RSC"], rw["books"]["RSA"]
    old = dict(src.creds)
    t1.drive.fake = src.drive.fake  # one Owner's Google Drive: the restored instance reads the same originals
    t1.creds = {}  # the restore revoked every connection: the Owner signs in again
    for x in (c, a):
        x.i = t1
    # the old connection is refused on the restored instance
    stale = t1.sql("SELECT revoked_at IS NOT NULL FROM tfai_connection WHERE id = %s",
                   [old[c.owner["id"]]["connection_id"]])
    assert stale == [(True,)]
    done = t1.drive.sweep(c.cid, restore=True)
    assert done["complete"] and done["counts"]["checked"] == done["counts"]["unchanged"] > 0, done
    r = release(c, snapshot_id=c.snapshot([])["snapshot_id"])
    assert r["ok"], r
    assert quarantine(c) == "RELEASED" and quarantine(a) == "QUARANTINED"
    assert t1.sql("SELECT mode FROM tfai_instance")[0][0] == "RESTORED_QUARANTINE"
