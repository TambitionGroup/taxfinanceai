"""WP-09b: the complete recovery drill (TFAI-DEC-R1B-002; TFAI-BDR-S3-001 §11 steps 1 to 17, §12; OPS-003, OPS-009, NFR-006, NFR-015).

A synthetic installation with two companies makes one set through the local K4 stand-in, is recorded (before) and is then dropped: the
loss. A fresh installation of the same release is recovered from the set alone with manage.py tfai_recovery_run, step by step, as the
runbook says. Builder evidence only: the independent drill (OD-040) is not executed here. Synthetic data only."""
import hashlib
import json
import uuid

import psycopg
import pytest

from operations import recover, recovery_run
from operations.bk_local_agent import Agent, LocalDrive
from .b19_world import Books, Inst
from .conftest import synth_email
from .test_b19_release import quarantine, release
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent
from .test_wp09a_recover import refused, target_url
from .test_wp14_payroll import CIPHER, HOURLY

SECRETS = ("BACKUP_DATABASE_URL", "DATABASE_URL", "GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET", "TFAI_CHANNEL_KEY", "SIN_KEY")
SIN_KEY = "ab" * 32
MARK = hashlib.sha256(f"tfai-sin-key:{SIN_KEY}".encode()).hexdigest()[:16]
CHANNEL = "5e" * 32


def runs(w, *args):
    """manage.py tfai_recovery_run against the restored database, from an installation that is not the lost one."""
    return w["t"].manage("tfai_recovery_run", *[str(a) for a in args], check=False, TFAI_RECOVER_TARGET_URL=target_url(w["t"]))


def passed(w, *args):
    res = runs(w, *args, "--drill", w["drill"])
    assert res.returncode == 0, res.stdout + res.stderr
    return out_json(res)


def failed(w, *args):
    """A step that does not pass: its result and the error."""
    res = runs(w, *args, "--drill", w["drill"])
    assert res.returncode != 0 and res.stdout.startswith("DRILL_STEP_FAILED"), res.stdout + res.stderr
    return out_json(res)


def steps(w):
    return {int(n): s["state"] for n, s in json.loads(w["drill"].read_text())["steps"].items()}


def month(b, day, n):
    """A statement of ``n`` transactions of 10.00 without a business event."""
    opening = b.opening(day)
    rows = "".join(f"{day},Synthetic line {k},-10.00,R{k}\n" for k in range(n))
    src = b.i.register(b.usr, b.cid, f"date,description,amount,ref\n{rows}".encode(), f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
    b.i.ok(b.usr, "statement_import", company_id=b.cid, source_id=src, account_id=b.acct, mapping_id=b.smap, period_start=day, period_end=day,
           opening=f"{opening / 100:.2f}", closing=f"{opening / 100 - 10 * n:.2f}")


@pytest.fixture(scope="module")
def w(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09b")
    src = Inst("ds", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    src.manage("tfai_bootstrap", "--email", synth_email("first-ds"), "--password-file", str(pw))
    a, b = Books(src, "DRA"), Books(src, "DRB")
    for _ in range(6):
        a.approved()
    month(a, "2026-04-10", 18)
    b.posted()  # posted and not verified: an unknown outcome in the ledger after the restore
    e = src.web_call(a.owner, "employee_set", company_id=a.cid, **HOURLY)
    assert e["ok"], e
    r = src.web_call(a.owner, "employee_sin_set", company_id=a.cid, employee_id=e["employee_id"], **{**CIPHER, "key": MARK})
    assert r["ok"], r
    src.web_session(b.owner)  # both users have signed in with Google
    note = b"Synthetic custody note of DRA\n"
    src.register(a.owner, a.cid, note, "dra-note.txt")
    src.manage("tfai_channel_key", TFAI_CHANNEL_KEY=CHANNEL)
    key = Key(tmp / "gnupg")
    src.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    root = tmp / "drive"
    made = Agent(bk_login(src), register_agent(src, "k4-before"), root, binding_of(src), batch=50).run_cycle()
    assert made["outcome"] == "MATERIALIZED"
    before = tmp / "before.json"
    res = src.manage("tfai_recovery_run", "before", "--out", str(before))
    t = Inst("dt", tmp).install()
    t.drive.fake = src.drive.fake  # one Google Drive: the restored installation reads the same originals
    t._subs = dict(src._subs)      # and the user has the same Google account
    w = {"src": src, "t": t, "a": a, "b": b, "tmp": tmp, "key": key, "root": root, "sid": made["set_id"], "before": before, "recorded": out_json(res),
         "drill": tmp / "drill.json", "note": note, "sources": src.sql("SELECT count(*) FROM tfai_source_record")[0][0]}
    w["uid"] = src.sql("SELECT instance_uid::text FROM tfai_instance")[0][0]
    yield w
    key.close()


# ---------------------------------------------------------------- before the loss
@pytest.mark.req("NFR-006", "OPS-003")
def test_the_record_before_the_loss_holds_the_lineage_of_twenty_transactions_and_no_business_text(w):
    a, b = w["a"], w["b"]
    assert w["recorded"]["companies"] == {a.cid: 20, b.cid: 1}
    text = w["before"].read_text()
    rec = json.loads(text)
    assert rec["format"] == recovery_run.BEFORE_FORMAT and rec["instance_uid"] == w["uid"]
    chain = rec["companies"][a.cid]["lineage"]
    assert sum(x["approved"] for x in chain) == 6  # the ones with an approval come first
    full = next(x for x in chain if x["approved"])
    assert full["event_id"] and full["proposals"][0]["approvals"][0]["content_sha256"] == full["proposals"][0]["content_sha256"]
    assert full["source"]["sha256"] and full["statement"]["source_id"] == full["source"]["source_id"]
    for word in ("Synthetic", "CO-DRA", "120.00", "12000", "Chequing"):
        assert word not in text, word


@pytest.mark.req("OPS-003")
def test_the_recovery_point_is_the_newest_proven_set_at_or_before_the_time(tmp_path, monkeypatch):
    def entry(sid, at, proven, state="COMPLETE"):
        return {"name": sid, "state": state, "set_id": sid, "created_at": at, "restore_verified": proven, "schema_head": 61, "part_count": 1,
                "cipher_bytes": 1, "rows": 1}

    s = [str(uuid.UUID(int=n)) for n in range(1, 5)]
    sets = [entry(s[3], "2027-01-04T02:00:00Z", False), entry(s[2], "2027-01-03T02:00:00Z", False), entry(s[1], "2027-01-02T02:00:00Z", True),
            entry(s[0], "2027-01-01T02:00:00Z", True)]
    monkeypatch.setattr(recover, "list_sets", lambda f: sets)
    monkeypatch.setattr(recover, "set_dir", lambda f, r: (tmp_path, r))
    monkeypatch.setattr(recover, "read_set", lambda f, r: {"manifest_sha256": "0" * 64, "manifest": {"instance": {"instance_uid": "u"}}})

    def pick(n, **kw):
        return recovery_run.choose("x", tmp_path / f"d{n}.json", by="Synthetic Operator", **kw)

    r = pick(1)
    assert r["set_id"] == s[1] and r["newest"] == {"set_id": s[3], "created_at": "2027-01-04T02:00:00Z", "restore_verified": False}
    assert pick(2, at="2027-01-01T21:30:00-05:00")["set_id"] == s[1]  # 02:30 UTC on the second
    assert pick(3, at="2027-01-01T12:00:00Z")["set_id"] == s[0]
    assert pick(4, set_ref=s[3])["set_id"] == s[3]
    for n, kw, code in ((5, {"at": "2026-12-31T00:00:00Z"}, "E-RECOVER-SET"), (6, {"at": "2027-01-01"}, "E-RECOVER-TIME"), (1, {}, "E-RECOVER-DRILL")):
        with pytest.raises(recover.RecoverError, match=code):
            pick(n, **kw)
    with pytest.raises(recover.RecoverError, match="E-RECOVER-DRILL"):
        recovery_run.choose("x", tmp_path / "d9.json")
    sets[:] = [entry(s[0], "2027-01-01T02:00:00Z", False), entry(s[1], "2027-01-02T02:00:00Z", False, "INCOMPLETE")]
    assert pick(7)["set_id"] == s[0]  # nothing proven yet: the newest complete one


# ---------------------------------------------------------------- the drill, in the order of the runbook
@pytest.mark.req("OPS-003", "NFR-006", "NFR-015")
def test_the_complete_drill_brings_a_lost_installation_back(w):
    src, t, a, b = w["src"], w["t"], w["a"], w["b"]
    with psycopg.connect(src.super_url("postgres"), autocommit=True) as c:
        c.execute(f'DROP DATABASE "{src.db}" WITH (FORCE)')  # the loss (the synthetic database this fixture made)

    # steps 1 and 2; a later step before the restore finds no restored installation
    got = passed(w, "choose", "--folder", w["root"], "--by", "Synthetic Operator")
    assert got["set_id"] == w["sid"] and got["kind"] == "DRILL"
    assert refused(runs(w, "config", "--drill", w["drill"])).startswith("E-RECOVER-TARGET")
    assert steps(w) == {1: "PASSED", 2: "PASSED", 12: "FAILED"}

    # steps 3 to 11; a set without its key does not reach the database
    other = Key(w["tmp"] / "gnupg-other")
    assert refused(runs(w, "restore", "--folder", w["root"], "--key-file", other.secret, "--drill", w["drill"])).startswith("E-RECOVER-KEY")
    other.close()
    assert steps(w)[5] == "FAILED" and steps(w)[4] == "PASSED" and 7 not in steps(w)
    rec = passed(w, "restore", "--folder", w["root"], "--key-file", w["key"].secret)
    assert rec["set_id"] == w["sid"]
    assert all(steps(w)[n] == "PASSED" for n in range(1, 12))

    # step 12: named one by one; then the channel key, the user's identity and a new agent are recorded
    need = ["config"] + [x for s in SECRETS for x in ("--secret", s)]
    got = failed(w, "config")
    assert len([m for m in got["missing"] if m.startswith("secret ")]) == 6 and any("Google identity" in m for m in got["missing"])
    assert any("channel key" in m for m in got["missing"]) and any("backup key" in m for m in got["missing"])
    assert any("agent" in m for m in got["missing"]) and any(MARK in m for m in got["missing"])
    wrong, right = w["tmp"] / "wrong.key", w["tmp"] / "sin.key"
    wrong.write_text("cd" * 32)
    right.write_text(SIN_KEY.upper() + "\n")
    for x in (a, b):
        x.i = t
        t.manage("tfai_identity_bind", "--email", x.owner["email"], "--sub", t._subs[x.owner["id"]])
    t.manage("tfai_channel_key", TFAI_CHANNEL_KEY=CHANNEL)  # a set holds no credential: every key is recorded again
    register_agent(t, "k4-after")
    t.manage("tfai_bk", "key-register", "--public-key", str(w["key"].public))
    assert [m for m in failed(w, *need, "--sin-key-file", wrong)["missing"]] == [f"the key of the stored social insurance numbers, mark {MARK} (--sin-key-file)"]
    got = passed(w, *need, "--sin-key-file", right)
    assert got["missing"] == [] and sorted(got["bind_the_agent_after_release"]) == sorted([a.cid, b.cid])

    # step 13: no sweep, then both
    assert sorted(failed(w, "references")["without_a_complete_sweep"]) == sorted([a.cid, b.cid])
    for x in (a, b):
        assert t.drive.sweep(x.cid, restore=True)["complete"]
    got = passed(w, "references")
    assert got["sources"] == w["sources"] and got["problems"] == {}

    # step 14: the same results and the same lineage as before the loss
    got = passed(w, "compute", "--before", w["before"])
    assert got["compared_with_the_record_before"] and got["open"] == []
    line = got["companies"][a.cid]
    assert line["lineage"]["sampled"] == 20 and line["lineage"]["approved"] == 6 and line["lineage"]["different"] == []
    assert line["checked"]["statements"] == 7 and line["checked"]["approvals"] == 6

    # step 15: the entry that was posted and not verified, and the approved ones that may have been posted after the set was made
    got = passed(w, "open")
    assert sorted(got["open"]) == sorted([a.cid, b.cid])
    assert [o["kind"] for o in got["companies"][b.cid]["ledger"]] == ["READBACK"] and len(got["companies"][a.cid]["ledger"]) == 6, got

    # step 16: the same file is known, a new one is new, a Google document is counted and not read
    ia, ib = w["tmp"] / "inbox-a", w["tmp"] / "inbox-b"
    for d in (ia / "28", ib):
        d.mkdir(parents=True)
    (ia / "28" / "renamed.txt").write_bytes(w["note"])
    (ia / "new.txt").write_bytes(b"Synthetic new file\n")
    (ia / "notes.gdoc").write_text("{}")
    (ia / ".hidden").write_text("x")
    got = passed(w, "intake", "--inbox", f"{a.cid}={ia}", "--inbox", f"{b.cid}={ib}")
    assert got["companies"][a.cid] == {"files": 2, "already_registered": 1, "new": 1, "google_documents_not_read": 1, "duplicates": []}
    assert t.sql("SELECT count(*) FROM tfai_source_record")[0][0] == w["sources"]  # a dry run

    # step 17: a drill is not finished before a company is released
    assert refused(runs(w, "finish", "--folder", w["root"], "--drill", w["drill"])).startswith("E-RECOVER-DRILL: not passed: steps 17")
    assert failed(w, "companies")["released"] == []
    r = release(a, snapshot_id=a.snapshot([])["snapshot_id"])
    assert r["ok"], r
    assert quarantine(a) == "RELEASED" and quarantine(b) == "QUARANTINED"
    got = passed(w, "companies")
    assert got == {"released": [a.cid], "frozen_because_of_steps": {b.cid: [15]}, "frozen_without_a_reason": []}

    # the end: measured, written beside the set, and the set stays a valid set
    drill = json.loads(w["drill"].read_text())
    assert refused(runs(w, "finish", "--folder", w["root"], "--drill", w["drill"], "--lost-at", "2020-01-01T00:00:00Z")).startswith("E-RECOVER-TIME")
    got = passed(w, "finish", "--folder", w["root"])
    assert got["result"] == "PASSED" and got["measured"]["rpo_met"] and got["measured"]["rto_met"]
    assert got["measured"]["rpo_target_hours"] == 24 and got["measured"]["rto_target_working_days"] == 2 and got["measured"]["rto_seconds"] > 0
    beside = LocalDrive(w["root"]).folder(w["sid"]) / f"{w['sid']}{recover.VERIFIED_SUFFIX}"
    rec = json.loads(beside.read_text())
    assert rec["set_id"] == w["sid"] and set(rec["steps"]) == {str(n) for n in range(1, 18)} and rec["steps"] == drill["steps"]
    assert rec["steps"]["14"]["seconds"] >= 0 and rec["steps"]["5"]["attempts"] == 2 and rec["by"] == "Synthetic Operator"
    assert [s["restore_verified"] for s in recover.list_sets(w["root"]) if s["state"] == "COMPLETE"] == [True]
    assert recover.read_set(w["root"], w["sid"])["set_id"] == w["sid"]
    assert refused(runs(w, "open", "--drill", w["drill"])).startswith("E-RECOVER-DRILL: this drill is closed")
    text = beside.read_text()
    for word in ("Synthetic custody", "CO-DR", "Chequing", a.owner["email"], SIN_KEY):
        assert word not in text, word


@pytest.mark.req("NFR-015", "OPS-003")
def test_after_the_recovery_the_user_signs_in_again_and_a_known_file_is_not_a_second_source(w):
    t, a = w["t"], w["a"]
    if quarantine(a) != "RELEASED":
        pytest.fail("the drill did not finish")
    r = t.web_call(a.owner, "company_list")
    assert r["ok"] and a.cid in json.dumps(r), r
    # one live identity; the connection of before the loss stays revoked, and a token of it stays without effect
    rows = t.sql("SELECT revoked_at IS NULL FROM tfai_connection WHERE user_id = %s AND provider = 'GOOGLE' ORDER BY created_at", [a.owner["id"]])
    assert rows == [(False,), (True,)]
    n = t.sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s AND identity_state <> 'EXACT_DUPLICATE'", [a.cid])[0][0]
    t.drive.verify(a.owner, a.cid, w["note"], "dra-note-again.txt")
    assert t.sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s AND identity_state <> 'EXACT_DUPLICATE'", [a.cid])[0][0] == n
    ident = t.sql("SELECT identity_state FROM tfai_source_record WHERE company_id = %s ORDER BY uploaded_at DESC, id LIMIT 1", [a.cid])[0][0]
    assert ident == "EXACT_DUPLICATE"


@pytest.mark.req("NFR-006")
def test_a_changed_record_a_lost_file_and_a_double_source_are_found(w):
    """The checks against a restored database that is not what it was (changed here behind the product's back)."""
    t, a, b = w["t"], w["a"], w["b"]
    with psycopg.connect(t.super_url()) as c:
        c.execute("SET session_replication_role = replica")
        line, st = c.execute("SELECT id::text, statement_id::text FROM tfai_txn_line WHERE company_id = %s ORDER BY economic_event_id NULLS LAST, id LIMIT 1", [a.cid]).fetchone()
        c.execute("UPDATE tfai_txn_line SET amount_minor = amount_minor + 1 WHERE id = %s", [line])
        got = c.execute("SELECT tfai_op_recovery_compute(%s)", [a.cid]).fetchone()[0]
        assert got["statements"]["different"] == [st]
        was = json.loads(w["before"].read_text())["companies"][a.cid]["lineage"]
        now = c.execute("SELECT tfai_op_recovery_lineage(%s, 20, %s::uuid[])", [a.cid, [x["transaction_id"] for x in was]]).fetchone()[0]
        assert [x["transaction_id"] for x, y in zip(was, now) if x != y] == [line]
        c.execute("UPDATE tfai_confirmation SET content_sha256 = repeat('0', 64) WHERE company_id = %s", [b.cid])
        assert len(c.execute("SELECT tfai_op_recovery_compute(%s)", [b.cid]).fetchone()[0]["approvals"]["different"]) == 1
        two = c.execute("SELECT array_agg(id::text ORDER BY uploaded_at, id), min(blob_sha256) FROM (SELECT * FROM tfai_source_record WHERE company_id = %s "
                        "AND integrity_state = 'VERIFIED' AND identity_state <> 'EXACT_DUPLICATE' ORDER BY uploaded_at, id LIMIT 2) q", [a.cid]).fetchone()
        c.execute("UPDATE tfai_source_record SET blob_sha256 = %s WHERE id = ANY (%s::uuid[])", [two[1], two[0]])
        got = c.execute("SELECT tfai_op_recovery_intake(%s, %s::jsonb)", [a.cid, json.dumps({"files": [{"sha256": two[1]}]})]).fetchone()[0]
        assert got["files"][0]["outcome"] == "ALREADY_REGISTERED" and got["duplicates"] == [two[0]]
        c.rollback()


@pytest.mark.req("CORE-001", "OPS-003")
def test_the_checks_are_for_the_operator_alone(w):
    t = w["t"]
    names = [r[0] for r in t.sql("SELECT p.oid::regprocedure::text FROM pg_proc p WHERE p.proname LIKE 'tfai\\_op\\_recovery\\_%' OR p.proname = 'drill_record'")]
    assert len(names) == 8
    for role in ("tfai_app", "tfai_backup"):
        assert not [n for n in names if t.sql("SELECT has_function_privilege(%s, %s::regprocedure, 'EXECUTE')", [role, n])[0][0]], role


@pytest.mark.req("OPS-003")
def test_the_mark_of_a_proven_set_needs_the_whole_drill_and_the_same_manifest(w):
    """tfai_bk.drill_record in the installation that made the set (here: a set made by the recovered one)."""
    t = w["t"]
    made = Agent(bk_login(t), register_agent(t, "k4-mark"), w["tmp"] / "drive-2", binding_of(t), batch=200).run_cycle()
    sid = made["set_id"]
    sha = t.sql("SELECT manifest_sha256 FROM tfai_bk.backup_set WHERE set_id = %s", [sid])[0][0]
    good = {"format": "TFAI-RECOVERY-DRILL-1", "result": "PASSED", "set_id": sid, "manifest_sha256": sha,
            "steps": {str(n): {"state": "PASSED"} for n in range(1, 18)}, "measured": {"rpo_seconds": 1}}

    def mark(**kw):
        with psycopg.connect(t.migrator_dsn()) as c:
            return c.execute("SELECT tfai_bk.drill_record(%s::jsonb)", [json.dumps(good | kw)]).fetchone()[0]

    assert mark(steps={k: v for k, v in good["steps"].items() if k != "16"})["code"] == "E-RECOVER-DRILL"
    assert mark(result=None)["code"] == "E-RECOVER-DRILL"
    assert mark(manifest_sha256="0" * 64)["code"] == "E-RECOVER-SET"
    assert mark(set_id=str(uuid.uuid4()))["code"] == "E-RECOVER-SET"
    first = mark()
    assert first["ok"] and mark()["restore_verified_at"] == first["restore_verified_at"]
    assert t.sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'BACKUP_RESTORE_VERIFIED' AND subject_ref = %s", [f"backup_set:{sid}"])[0][0] == 2


@pytest.mark.req("REL-005")
def test_the_migration_is_reversible_until_an_identity_was_bound_again(w, tmp_path, bootstrapped):
    with pytest.raises(AssertionError, match="E-RECOVERY-HISTORY"):
        w["t"].manage("migrate", "--database", "operator", "banking", "0044_handoff")
    inst = Inst("dr", tmp_path).install()
    pw = tmp_path / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-dr"), "--password-file", str(pw))
    text = """SELECT (SELECT schema_head FROM tfai_instance), (SELECT count(*) FROM pg_proc WHERE proname LIKE 'tfai\\_op\\_recovery\\_%' OR proname = 'drill_record'),
                     (SELECT md5(string_agg(pg_get_functiondef(oid), '|' ORDER BY oid::regprocedure::text)) FROM pg_proc
                       WHERE proname IN ('tfai_api_signin', 'tfai_op_identity_bind')),
                     (SELECT count(*) FROM pg_constraint WHERE conname = 'tfai_connection_provider_subject_sha256_key')"""
    now = inst.sql(text)[0]
    assert now[:2] == (61, 8) and now[3] == 0
    inst.manage("migrate", "--database", "operator", "banking", "0044_handoff")
    was = inst.sql(text)[0]
    assert was[:2] == (58, 0) and was[2] != now[2] and was[3] == 1
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert inst.sql(text)[0] == now


@pytest.mark.req("OPS-009", "OPS-003")
def test_the_fallback_backup_is_checked_by_the_same_steps(b19):
    """TFAI-BACKUP-2 (tfai_backup and tfai_restore, the way without the nightly sets): the steps after the restore are the same."""
    w = {"t": b19["tgt"]}
    res = runs(w, "compute")
    assert res.returncode == 0 and res.stdout.startswith("DRILL_STEP_PASSED"), res.stdout + res.stderr
    got = out_json(res)
    assert len(got["companies"]) >= 13 and not got["compared_with_the_record_before"]
    assert all(c["checked"]["statements"] and c["lineage"]["sampled"] and not c["different"] for c in got["companies"].values())
    got = out_json(runs(w, "open"))
    assert b19["flag"].cid in got["open"]
    res = runs(w, "references")
    cid = b19["nosweep"].cid  # test_h2_i2_custody gives this company its sweep when it runs before this test
    swept = b19["tgt"].sql("SELECT EXISTS (SELECT 1 FROM tfai_sweep_run WHERE company_id = %s AND mode = 'RESTORE' AND complete)", [cid])[0][0]
    assert (res.returncode == 0, out_json(res)["without_a_complete_sweep"]) == (swept, [] if swept else [cid])
    assert refused(runs({"t": b19["src"]}, "open")).startswith("E-RECOVER-TARGET")
