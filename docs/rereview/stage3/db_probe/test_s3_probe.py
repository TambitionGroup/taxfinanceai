"""Stage 3 database probe tests (V-03, V-07, V-08, V-09). SYNTHETIC DATA ONLY; disposable database.

Run: S3P_DSN=postgresql://... python -m pytest -q docs/rereview/stage3/db_probe/test_s3_probe.py
"""
import datetime
import hashlib
import hmac
import json
import os
import pathlib
import threading
import uuid

import psycopg
import pytest

DSN = os.environ["S3P_DSN"]
SQL = (pathlib.Path(__file__).parent / "s3_probe.sql").read_text()


@pytest.fixture(scope="module", autouse=True)
def schema():
    with psycopg.connect(DSN, autocommit=True) as c:
        c.execute(SQL)


def conn():
    c = psycopg.connect(DSN, autocommit=True)
    c.execute("SET search_path = s3p, public")
    return c


def q(c, sql, *args):
    return c.execute(sql, args).fetchone()


@pytest.fixture
def world():
    c = conn()
    co1 = q(c, "INSERT INTO company(name) VALUES ('ZZ Synthetic A') RETURNING id")[0]
    co2 = q(c, "INSERT INTO company(name) VALUES ('ZZ Synthetic B') RETURNING id")[0]
    key = os.urandom(32)
    ag = q(c, "INSERT INTO agent(key) VALUES (%s) RETURNING id", key)[0]
    c.execute("INSERT INTO agent_binding VALUES (%s,%s)", (ag, co1))
    c.execute("INSERT INTO root(company_id, kind, folder_id) VALUES (%s,'INBOX','in-A'),(%s,'PROCESSED','pr-A')", (co1, co1))
    c.execute("INSERT INTO root(company_id, kind, folder_id) VALUES (%s,'INBOX','in-B'),(%s,'PROCESSED','pr-B')", (co2, co2))
    yield {"c": c, "co1": co1, "co2": co2, "agent": ag, "key": key}
    c.close()


def call(w, company, file_id="f1", rev="r1", inbox="in-A", processed="pr-A", version=1, nonce=None, ts=None, key=None, c=None):
    c = c or w["c"]
    ts = ts or q(c, "SELECT now()")[0]
    nonce = nonce or uuid.uuid4().hex
    body = {"company_id": str(company), "file_id": file_id, "head_revision": rev, "sha256": "ab" * 32,
            "inbox_root": inbox, "processed_root": processed, "inbox_root_version": version}
    body_txt = q(c, "SELECT %s::jsonb::text", json.dumps(body))[0]  # canonical jsonb text, as the server sees it
    ts_txt = q(c, "SELECT %s::timestamptz::text", ts)[0]
    sig = hmac.new(key or w["key"], f"{ts_txt}|{nonce}|{body_txt}".encode(), hashlib.sha256).hexdigest()
    return q(c, "SELECT agent_source_register(%s,%s,%s,%s,%s::jsonb)", w["agent"], ts, nonce, sig, json.dumps(body))[0], nonce, ts


def refused(code, fn, *a, **k):
    with pytest.raises(psycopg.errors.RaiseException) as e:
        fn(*a, **k)
    assert code in str(e.value), str(e.value)


# ---------------------------------------------------------------- V-03

def test_v03_register_and_idempotent_repeat(world):
    r1, _, _ = call(world, world["co1"])
    r2, _, _ = call(world, world["co1"])
    assert r1["outcome"] == "REGISTERED" and r2 == {"receipt_id": r1["receipt_id"], "outcome": "ALREADY_REGISTERED"}


def test_v03_wrong_company_refused(world):
    refused("E-AGENT-COMPANY", call, world, world["co2"], inbox="in-B", processed="pr-B")


def test_v03_stale_root_refused(world):
    world["c"].execute("UPDATE root SET folder_id='in-A2', version=version+1 WHERE company_id=%s AND kind='INBOX'", (world["co1"],))
    refused("E-ROOT-NOT-CURRENT", call, world, world["co1"])                       # old folder id
    refused("E-ROOT-NOT-CURRENT", call, world, world["co1"], inbox="in-A2")        # old version
    r, _, _ = call(world, world["co1"], inbox="in-A2", version=2)
    assert r["outcome"] == "REGISTERED"


def test_v03_replay_refused(world):
    _, nonce, ts = call(world, world["co1"])
    refused("E-AGENT-REPLAY", call, world, world["co1"], nonce=nonce, ts=ts)


def test_v03_old_timestamp_and_bad_signature_refused(world):
    old = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=10)
    refused("E-AGENT-STALE-REQUEST", call, world, world["co1"], ts=old)
    refused("E-AGENT-SIGNATURE", call, world, world["co1"], key=os.urandom(32))


def test_v03_revocation_immediate(world):
    call(world, world["co1"])
    world["c"].execute("UPDATE agent SET status='REVOKED' WHERE id=%s", (world["agent"],))
    refused("E-AGENT-REVOKED", call, world, world["co1"], file_id="f2")


def test_v03_overlapping_runs_one_receipt(world):
    out, errs = [], []
    def run():
        c = conn()
        try:
            out.append(call(world, world["co1"], file_id="f-overlap", c=c)[0]["outcome"])
        except Exception as e:  # noqa: BLE001
            errs.append(e)
        finally:
            c.close()
    ts = [threading.Thread(target=run) for _ in range(8)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert not errs and sorted(out) == ["ALREADY_REGISTERED"] * 7 + ["REGISTERED"]
    assert q(world["c"], "SELECT count(*) FROM receipt WHERE drive_file_id='f-overlap'")[0] == 1


# ---------------------------------------------------------------- V-07

def test_v07_handoff_and_stale_write(world):
    c = world["c"]
    t = q(c, "INSERT INTO task(company_id) VALUES (%s) RETURNING id", world["co1"])[0]
    v = q(c, "SELECT task_write(%s,1,'host-A','RUNNING','{\"step\":1}'::jsonb)", t)[0]
    assert v == 2
    # host A stops; host B reads the task and its checkpoint and continues from version 2
    state, ver, cp = q(c, "SELECT state, version, checkpoint FROM task WHERE id=%s", t)
    assert (state, ver, cp) == ("RUNNING", 2, {"step": 1})
    assert q(c, "SELECT task_write(%s,2,'host-B','RUNNING','{\"step\":2}'::jsonb)", t)[0] == 3
    # host A wakes up and writes with its old version: refused
    refused("E-TASK-STALE", q, c, "SELECT task_write(%s,2,'host-A','DONE',NULL)", t)


def test_v07_lazy_timeout(world):
    c = world["c"]
    t = q(c, "INSERT INTO task(company_id, state, timeout, touched_at) VALUES (%s,'RUNNING','1 minute', now()-interval '5 minutes') RETURNING id", world["co1"])[0]
    assert q(c, "SELECT effective_state FROM task_effective WHERE id=%s", t)[0] == "TIMED_OUT"


# ---------------------------------------------------------------- V-08

def test_v08_settings_authority(world):
    c, co = world["c"], world["co1"]
    base = {"fiscal_year": {"start": "2026-04-01", "end": "2027-03-31"}, "roots": {"inbox": "in-A"}, "display_name": "ZZ A"}
    assert q(c, "SELECT settings_import(%s,'h1',%s::jsonb)", co, json.dumps(base))[0]["outcome"] == "ACCEPTED"
    assert q(c, "SELECT settings_import(%s,'h1',%s::jsonb)", co, json.dumps(base))[0]["outcome"] == "UNCHANGED"
    nm = dict(base, display_name="ZZ A Ltd")
    assert q(c, "SELECT settings_import(%s,'h2',%s::jsonb)", co, json.dumps(nm))[0]["outcome"] == "ACCEPTED"
    mat = dict(nm, fiscal_year={"start": "2026-07-01", "end": "2027-06-30"})
    r = q(c, "SELECT settings_import(%s,'h3',%s::jsonb)", co, json.dumps(mat))[0]
    assert r["outcome"] == "PENDING_CONFIRMATION" and r["material"] == ["fiscal_year"]
    assert q(c, "SELECT file_sha256 FROM settings_effective WHERE company_id=%s", co)[0] == "h2"  # old version stays in force
    c.execute("SELECT settings_confirm(%s)", (r["id"],))
    assert q(c, "SELECT file_sha256 FROM settings_effective WHERE company_id=%s", co)[0] == "h3"
    bad = dict(mat, mail={"refresh_token": "x"})
    assert q(c, "SELECT settings_import(%s,'h4',%s::jsonb)", co, json.dumps(bad))[0]["outcome"] == "REJECTED"
    assert q(c, "SELECT count(*) FROM settings_version WHERE company_id=%s AND status='ACCEPTED'", co)[0] == 1


# ---------------------------------------------------------------- V-09

def test_v09_fiscal_periods_and_window(world):
    c, a, b = world["c"], world["co1"], world["co2"]
    # Company A: year-end 31 March; first period short (incorporated 2025-11-15)
    c.execute("INSERT INTO fiscal_period VALUES (%s,'FY2026S','2025-11-15','2026-03-31','SHORT'),(%s,'FY2027','2026-04-01','2027-03-31','REGULAR')", (a, a))
    # Company B (another CPA client): calendar year-end; different year-end in the same database
    c.execute("INSERT INTO fiscal_period VALUES (%s,'FY2026','2026-01-01','2026-12-31','REGULAR')", (b,))
    # overlap and non-month-end refused
    with pytest.raises(psycopg.errors.ExclusionViolation):
        c.execute("INSERT INTO fiscal_period VALUES (%s,'X','2027-03-01','2028-02-29','REGULAR')", (a,))
    with pytest.raises(psycopg.errors.CheckViolation):
        c.execute("INSERT INTO fiscal_period VALUES (%s,'Y','2027-04-01','2028-03-15','REGULAR')", (a,))
    # Intake for FY2027 retrieves from 2025-10-01 (before the year) to 2027-04-30 (after it): window is not attribution
    c.execute("INSERT INTO intake_run(company_id, period_label, retrieve_from, retrieve_to) VALUES (%s,'FY2027','2025-10-01','2027-04-30')", (a,))
    assert q(c, "SELECT fact_record(%s,'s1',1,'2026-03-20',100)", a)[0] == {"period": "FY2026S", "outcome": "RECORDED"}
    assert q(c, "SELECT fact_record(%s,'s1',2,'2026-04-02',50)", a)[0] == {"period": "FY2027", "outcome": "RECORDED"}
    assert q(c, "SELECT fact_record(%s,'s1',2,'2026-04-02',50)", a)[0]["outcome"] == "DUPLICATE_IGNORED"  # re-run
    refused("E-PERIOD-NONE", q, c, "SELECT fact_record(%s,'s1',3,'2025-10-05',10)", a)  # retrieved, but before any period
    ids = [r[0] for r in c.execute("SELECT id FROM fact WHERE company_id=%s ORDER BY line_no", (a,)).fetchall()]
    c.execute("SELECT proposal_check(%s,'FY2027',%s)", (a, ids[1:]))
    refused("E-CROSS-PERIOD", q, c, "SELECT proposal_check(%s,'FY2027',%s)", a, ids)
