"""Corrections for TFAI-MVP-REV-CHATGPT-012 (D06D-R01…R05), regression IDs DEV06D-R0x-T0y of REV-012 §6.
Synthetic instances (tests/b19_world.py) and companies only."""
import io
import json
import subprocess
import tarfile
import threading
import uuid

import psycopg
import pytest

from .b19_world import Inst
from .conftest import app_dsn, super_sql
from .fixtures import make_user
from .mcp import ok
from .test_b03_membership import create_self, grant
from .test_b06_concurrency import Held, concurrently, finish
from .test_b19_backup import decrypt, members, reencrypt, write_tar
from .test_b19_release import exceptions, quarantine, release

pytestmark = pytest.mark.usefixtures("b19")


# ---------------------------------------------------------------- D06D-R01 restore-time obligations
@pytest.mark.tid("T11-11")
def test_r01_t01_exception_invalidation_cannot_remove_a_restore_time_posting_search(b19):
    b = b19["exc"]
    i, p = b.i, b.p
    src = str(i.sql("SELECT l.source_id FROM tfai_proposal x JOIN tfai_txn_line l ON l.economic_event_id = x.economic_event_id "
                    "WHERE x.id = %s", [p["proposal_id"]])[0][0])
    exc = i.ok(b.usr, "exception_raise", company_id=b.cid, subject_type="SOURCE", subject_id=src, code="BANK_DETAIL_CHANGE",
               note="synthetic: payee bank details changed")
    assert b.status(p["proposal_id"]) == "PENDING_APPROVAL"  # the HIGH exception invalidated the approval
    i.ok(b.owner, "exception_resolve", company_id=b.cid, exception_id=exc["exception_id"], reason="FALSE_POSITIVE",
         evidence="synthetic: details confirmed unchanged")
    snap = b.snapshot(b.entry(p))  # the posting was made externally before the restore
    r = release(b, snapshot_id=snap["snapshot_id"])
    assert r["ok"] and quarantine(b) == "RELEASED", r
    assert (p["proposal_id"], "POSTING_SEARCH", "FOUND") in {(c["proposal_id"], c["check"], c["result"]) for c in r["checks"]}
    assert exceptions(b, p["proposal_id"]) == [("HIGH", "OPEN")]


@pytest.mark.tid("T11-11")
def test_r01_t02_a_quarantine_period_verification_keeps_its_readback_obligation(b19):
    b = b19["ver"]
    p = b.p
    s1 = b.snapshot(b.entry(p, key=p["key"]))
    assert [x["result"] for x in s1["readbacks"] if x["proposal_id"] == p["proposal_id"]] == ["MATCH"]
    assert b.status(p["proposal_id"]) == "VERIFIED_POSTED"
    s2 = b.snapshot([])  # another fresh snapshot used for the release
    r = release(b, snapshot_id=s2["snapshot_id"])
    assert r["ok"], r
    assert (p["proposal_id"], "READBACK", "MATCH") in {(c["proposal_id"], c["check"], c["result"]) for c in r["checks"]}
    assert b.i.sql("SELECT snapshot_id::text FROM tfai_release_check WHERE proposal_id = %s AND check_kind = 'READBACK'",
                   [p["proposal_id"]]) == [(s1["snapshot_id"],)]


# ---------------------------------------------------------------- D06D-R02 exclusive restore
@pytest.mark.tid("T11-02")
def test_r02_t01_concurrent_restores_of_one_target_cannot_overwrite_each_other(b19, tmp_path):
    tgt = Inst("race", tmp_path).install()
    outs = []

    def go():
        outs.append(tgt.manage("tfai_restore", "--archive", str(b19["archive"]), "--identity", str(b19["key"]), check=False))
    threads = [threading.Thread(target=go) for _ in range(2)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(300)
    assert sorted(o.returncode == 0 for o in outs) == [False, True], [o.stdout + o.stderr for o in outs]
    loser = next(o for o in outs if o.returncode != 0)
    assert "E-RESTORE-TARGET" in loser.stderr + loser.stdout
    restored = tgt.sql("SELECT count(*) FROM tfai_source_record")[0][0]
    assert restored == b19["backup"]["source_count"] > 0  # the winner's copy is whole


# ---------------------------------------------------------------- D06D-R03 database-to-inventory completeness (H-2 §10)
def forged(b19, tmp_path, edit):
    files = members(decrypt(b19, b19["archive"], tmp_path / "in.tar"))
    man = json.loads(files["manifest.json"])
    edit(files, man)
    import hashlib
    man["members"] = {n: hashlib.sha256(d).hexdigest() for n, d in files.items() if n != "manifest.json"}
    files["manifest.json"] = json.dumps(man).encode()
    return reencrypt(b19, write_tar(tmp_path / "out.tar", files), tmp_path / "forged.tfai.age")


def table(man, t):
    return man["tables"][t]["member"]


@pytest.mark.tid("T11-02")
@pytest.mark.parametrize("defect", ["db_source_without_inventory", "size_contradiction", "binding_dropped", "row_count"])
def test_r03_inventory_contradictions_fail_verify_and_restore(b19, tmp_path, defect):
    def edit(files, man):
        src = table(man, "tfai_source_record")
        rows = [json.loads(x) for x in files[src].decode().splitlines() if x]
        if defect == "db_source_without_inventory":  # drop one source from the inventory; the table copy keeps it
            man["sources"].pop()
            man["source_count"] = len(man["sources"])
        elif defect == "size_contradiction":
            r = next(r for r in rows if r["size_bytes"])
            r["size_bytes"] += 1
            files[src] = ("\n".join(json.dumps(x) for x in rows) + "\n").encode()
        elif defect == "binding_dropped":  # the table copy loses a binding the inventory names
            bnd = table(man, "tfai_custody_binding")
            kept = files[bnd].decode().splitlines()[1:]
            files[bnd] = ("\n".join(kept) + "\n").encode() if kept else b""
            man["tables"]["tfai_custody_binding"]["rows"] = len(kept)
        else:
            man["tables"]["tfai_source_record"]["rows"] = len(rows) + 1
    archive = forged(b19, tmp_path, edit)
    v = b19["src"].manage("tfai_backup_verify", "--archive", str(archive), "--identity", str(b19["key"]), check=False)
    assert v.returncode != 0 and "E-BACKUP-INVENTORY" in v.stderr + v.stdout, v.stdout + v.stderr
    blank = Inst(f"r03{defect[:4]}", tmp_path).install()
    r = blank.manage("tfai_restore", "--archive", str(archive), "--identity", str(b19["key"]), check=False)
    assert r.returncode != 0 and "E-BACKUP-INVENTORY" in r.stderr + r.stdout
    assert blank.sql("SELECT count(*) FROM auth_user")[0][0] == 0


# ---------------------------------------------------------------- D06D-R04 offboarding serialization
@pytest.fixture(scope="module")
def offb(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_r04")
    u = {k: make_user(k, tmp) for k in ("OWNER-OB", "CPA-OB", "CPA-OB2")}
    grant(u["OWNER-OB"], "COMPANY_CREATE")
    return u


@pytest.mark.tid("T05-11")
@pytest.mark.parametrize("initial", ["empty", "nonempty"])
def test_r04_offboarding_serializes_with_a_concurrent_membership_activation(offb, initial):
    u = offb
    a = create_self(u["OWNER-OB"], f"CO-OB {uuid.uuid4().hex[:4]} Synthetic")
    if initial == "nonempty":
        t0 = ok(u["OWNER-OB"], "member_invite", company_id=a, email=u["CPA-OB2"].email, role="CPA")["token"]
        ok(u["CPA-OB2"], "invitation_accept", token=t0)
    tok = ok(u["OWNER-OB"], "member_invite", company_id=a, email=u["CPA-OB"].email, role="CPA")["token"]
    held = Held(u["CPA-OB"], "invitation_accept", token=tok)  # the activation holds the company
    t, box = concurrently(u["OWNER-OB"], "company_offboard", company_id=a)
    assert held.res["ok"] and box["blocked"], (held.res, box)
    res = finish(held, t, box)
    assert res["ok"], res
    assert super_sql("SELECT count(*) FROM tfai_membership WHERE company_id = %s AND status = 'ACTIVE' AND role <> 'OWNER'",
                     [a])[0][0] == 0


# ---------------------------------------------------------------- D06D-R05 runtime and Operator capabilities
@pytest.mark.tid("T05-09")
def test_r05_t01_the_runtime_role_cannot_execute_any_operator_function(bootstrapped):
    rows = super_sql("SELECT p.proname FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace "
                     "AND p.proname LIKE 'tfai\\_op\\_%%' AND has_function_privilege('tfai_app', p.oid, 'EXECUTE')")
    assert rows == []
    for fn in ("tfai_op_source_verify_commit('{}'::jsonb)", "tfai_op_root_register('{}'::jsonb)"):
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            with psycopg.connect(app_dsn(), autocommit=True) as c:
                c.execute(f"SELECT {fn}")


@pytest.mark.tid("T11-02")
def test_r02_t02_a_failed_restore_never_destroys_previously_committed_evidence(b19, tmp_path):
    tgt = Inst("rr", tmp_path).install()
    tgt.manage("tfai_restore", "--archive", str(b19["archive"]), "--identity", str(b19["key"]))
    q = "SELECT md5(coalesce(string_agg(x::text, '|' ORDER BY x::text), '')) FROM {} x"
    before = {t: tgt.sql(q.format(t)) for t in ("tfai_source_record", "tfai_custody_binding", "tfai_instance")}
    again = tgt.manage("tfai_restore", "--archive", str(b19["archive"]), "--identity", str(b19["key"]), check=False)
    assert again.returncode != 0 and "E-RESTORE-TARGET" in again.stderr + again.stdout
    assert {t: tgt.sql(q.format(t)) for t in before} == before


@pytest.mark.tid("T11-02")
def test_r02_t02_an_uncertain_commit_is_reported_for_the_operator_to_inspect(b19, tmp_path, monkeypatch):
    from operations import backup as bk
    tgt = Inst("rc", tmp_path).install()
    monkeypatch.setenv("TFAI_BACKUP_DB_URL", tgt.super_url())

    def lost(self):
        raise psycopg.OperationalError("synthetic: connection lost during COMMIT")
    monkeypatch.setattr(psycopg.Connection, "commit", lost)
    with pytest.raises(bk.BackupError, match="E-RESTORE-UNCERTAIN.*inspect"):
        bk.restore(b19["archive"], b19["key"])
