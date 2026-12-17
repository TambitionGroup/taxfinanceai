"""WP-09a increment C, K3: Drive retention of backup sets and the prune log (TFAI-BDR-S3-001 §5; FSD 1.0 FU-7; OD-055).

K3 decides which sets K4 may move to the Drive trash (tfai_bk.retention, returned with the staged-set query), authorizes
and logs each pruning before K4 trashes the folder, and records it as pruned when K4 reports the trash step (signed tool
agent_backup_prune: set identity, date, rule, manifest hash; review TFAI-RR-R1A-WP09A1-001, W9A1-REV-001), so that the
status view lists every pruning (FU-7), a Drive failure in between is retried, and nothing else deletes a backup
(NFR-013). The rule is computed by an independent Python oracle over a long synthetic history and checked by hand on a
short one.

Backup set rows here are synthetic history written by the test as the superuser (no parts, no Drive): retention reads
only the set history. Synthetic data only."""
import hashlib
import json
import random
import uuid
from calendar import monthrange
from datetime import date, datetime, time, timedelta, timezone

import psycopg
import pytest
from psycopg import errors

from operations import bk_agent_client as sig
from .b19_world import Inst
from .conftest import synth_email
from .test_wp09a_agent import POLICY, T0
from .test_wp09a_backup import Key, binding_of, bk_login, out_json, register_agent

CLASSES = (("DAILY", 14), ("WEEKLY", 8), ("MONTHLY", 12), ("YEARLY", 7))


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp09a-retention")
    inst = Inst("rt", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(uuid.uuid4().hex)
    inst.manage("tfai_bootstrap", "--email", synth_email("first-rt"), "--password-file", str(pw))
    key = Key(tmp / "gnupg")
    inst.manage("tfai_bk", "key-register", "--public-key", str(key.public))
    code = register_agent(inst, "k4-agent-rt")
    w = {"inst": inst, "cred": sig.parse_code(code), "binding": binding_of(inst)}
    yield w
    key.close()


def call(w, method, body):
    with psycopg.connect(bk_login(w["inst"])) as c:
        return sig.call(c, w["binding"], w["cred"], method, body)


def mhash(set_id):
    return hashlib.sha256(f"synthetic manifest {set_id}".encode()).hexdigest()


def add_sets(cur, agent, rows):
    """Synthetic released sets: rows of (set_id, created_at, restore_verified, state)."""
    for sid, created, rv, state in rows:
        done = state in ("COMPLETE", "RELEASED")
        cur.execute(
            "INSERT INTO tfai_bk.backup_set (set_id, agent_id, state, created_at, snapshot, key_fingerprint, schema_head, "
            "data_sha256, manifest, manifest_sha256, cipher_bytes, completed_at, drive_verified_at, released_at, "
            "abandoned_at, restore_verified_at) VALUES (%s, %s, %s, %s, 'synthetic', 'synthetic', 8, %s, '{}', %s, 0, "
            "%s, %s, %s, %s, %s)",
            [sid, agent, state, created, "0" * 64, mhash(sid) if done else None, created if done else None,
             created if state == "RELEASED" else None, created if state == "RELEASED" else None,
             created if state == "ABANDONED" else None, created if rv else None])


# ---------------------------------------------------------------- the oracle (BDR §5, written independently)
def fiscal_year(d, fye):
    m, dd = (int(x) for x in fye.split("-"))
    end = date(d.year, m, min(dd, monthrange(d.year, m)[1]))
    return d.year if d <= end else d.year + 1


def oracle(sets, fye=None):
    """sets: (set_id, created_at, restore_verified) in Drive (complete or released, not pruned). Returns
    {set_id: [classes]} for the kept sets; every other set is pruned."""
    keyf = {"DAILY": lambda d: d.isoformat(), "WEEKLY": lambda d: d.isocalendar()[:2], "MONTHLY": lambda d: (d.year, d.month),
            "YEARLY": (lambda d: d.year) if fye is None else (lambda d: fiscal_year(d, fye))}
    order = sorted(sets, key=lambda s: (s[1], _desc(s[0])), reverse=True)  # newest first; ties: the smaller set id
    kept = {}
    for cls, n in CLASSES:
        newest_of = {}
        for s in order:
            newest_of.setdefault(keyf[cls](s[1].astimezone(timezone.utc).date()), s[0])
        for k in sorted(newest_of, reverse=True)[:n]:
            kept.setdefault(newest_of[k], []).append(cls)
    if order:
        kept.setdefault(order[0][0], []).append("NEWEST_COMPLETE")
    rv = [s for s in order if s[2]]
    if rv:
        kept.setdefault(rv[0][0], []).append("NEWEST_RESTORE_VERIFIED")
    return kept


class _desc(str):
    def __lt__(self, other):
        return str.__gt__(self, other)


def as_map(ret):
    return {k["set_id"]: k["classes"] for k in ret["keep"]}


# ---------------------------------------------------------------- the rule
@pytest.mark.req("OPS-009")
def test_retention_matches_the_independent_oracle_over_nine_years_calendar_and_fiscal(rw):
    """A long synthetic history (gaps of whole months, two sets on some days, abandoned and pruned sets, several
    restore-verified sets), computed by K3 and by the oracle, for the calendar year and for a fiscal year end. Nothing is
    committed."""
    inst = rw["inst"]
    rnd = random.Random(20261216)
    rows, day = [], date(2017, 6, 1)
    skipped = {(2019, 2), (2021, 7), (2021, 8), (2024, 11), (2026, 10)}
    while day <= T0.date():
        if (day.year, day.month) not in skipped and rnd.random() < 0.6:
            for _ in range(2 if rnd.random() < 0.1 else 1):
                when = datetime.combine(day, time(rnd.randrange(24), rnd.randrange(60)), timezone.utc)
                state = "ABANDONED" if rnd.random() < 0.03 else "RELEASED"
                rows.append((str(uuid.uuid4()), when, rnd.random() < 0.004, state))
        day += timedelta(days=1)
    # the newest set is complete and not yet released (it is the staged set of BDR §4)
    rows.append((str(uuid.uuid4()), T0 - timedelta(hours=1), False, "COMPLETE"))
    pruned = rows[100][0] if rows[100][3] == "RELEASED" else rows[101][0]
    in_drive = [(s, c, rv) for s, c, rv, st in rows if st != "ABANDONED" and s != pruned]
    assert sum(1 for r in in_drive if r[2]) >= 3, "several restore-verified sets"
    with psycopg.connect(inst.super_url()) as c:  # rolled back at the end
        cur = c.cursor()
        assert cur.execute("SELECT count(*) FROM tfai_bk.backup_set").fetchone() == (0,)
        add_sets(cur, rw["cred"].agent_id, rows)
        cur.execute("UPDATE tfai_bk.backup_set SET prune_authorized_at = released_at, pruned_at = released_at "
                    "WHERE set_id = %s", [pruned])

        ret = cur.execute("SELECT tfai_bk.retention()").fetchone()[0]
        assert ret["policy"] == POLICY
        want = oracle(in_drive)
        assert as_map(ret) == want
        assert {p["set_id"] for p in ret["prune"]} == {s for s, _, _ in in_drive} - set(want)
        assert [p["created_at"] for p in ret["prune"]] == sorted(p["created_at"] for p in ret["prune"])  # oldest first
        assert all(p["rule"].startswith("OD-055: in no retention class") and "calendar year" in p["rule"]
                   and p["manifest_sha256"] == mhash(p["set_id"]) for p in ret["prune"])
        assert len(ret["keep"]) <= 14 + 8 + 12 + 7 + 2 and len(ret["prune"]) > 1000
        newest = max(in_drive, key=lambda s: s[1])[0]
        assert "NEWEST_COMPLETE" in want[newest]  # the complete set of tonight is kept
        # the yearly class reaches back seven years that hold a set: 2020 (calendar) is the oldest
        years = sorted(datetime.fromisoformat(k["created_at"]).year for k in ret["keep"] if "YEARLY" in k["classes"])
        assert years == [2020, 2021, 2022, 2023, 2024, 2025, 2026]

        # a fiscal year end of the installation (every ordinary company accepted the same F-050/F-051)
        user = cur.execute("SELECT min(id) FROM auth_user").fetchone()[0]
        cos = settle(cur, user, [("03", "31"), ("3", "31")], drill=("06", "30"))
        assert cur.execute("SELECT tfai_bk.installation_year_end()").fetchone() == ("03-31",)
        ret = cur.execute("SELECT tfai_bk.retention()").fetchone()[0]
        assert ret["policy"]["year"] == "FISCAL 03-31" and "fiscal year end 03-31" in ret["prune"][0]["rule"]
        assert as_map(ret) == oracle(in_drive, "03-31")
        assert as_map(ret) != want  # the yearly class moved
        assert len(cos) == 2
        # mixed year ends, or an ordinary company without accepted settings: calendar year
        cur.execute("SAVEPOINT mixed")
        settle(cur, user, [("12", "31")])
        assert cur.execute("SELECT tfai_bk.installation_year_end()").fetchone() == (None,)
        assert as_map(cur.execute("SELECT tfai_bk.retention()").fetchone()[0]) == want
        cur.execute("ROLLBACK TO SAVEPOINT mixed")
        assert cur.execute("SELECT tfai_bk.installation_year_end()").fetchone() == ("03-31",)
        settle(cur, user, [None])
        assert cur.execute("SELECT tfai_bk.installation_year_end()").fetchone() == (None,)
        c.rollback()


def settle(cur, user, year_ends, drill=None):
    """Synthetic companies (uncommitted) with an ACCEPTED settings version naming each year end (None: no settings);
    ``drill`` adds a recovery drill company, which does not count."""
    ids = []
    for fye, purpose in [(y, "ORDINARY") for y in year_ends] + ([(drill, "RECOVERY_DRILL")] if drill else []):
        cid = str(uuid.uuid4())
        cur.execute("INSERT INTO public.tfai_company (id, legal_name, workspace_state, created_by_id, purpose) "
                    "VALUES (%s, %s, 'ACTIVE', %s, %s)", [cid, f"CO-RT Synthetic {cid[:8]}", user, purpose])
        if fye is not None:
            content = json.dumps({"fiscal": {"F-050": fye[0], "F-051": fye[1]}})
            cur.execute("INSERT INTO public.tfai_settings_version (company_id, version_no, state, content, content_sha256, "
                        "material_sha256, origin, accepted_at) VALUES (%s, 1, 'ACCEPTED', %s::jsonb, "
                        "encode(sha256(convert_to(%s::jsonb::text, 'UTF8')), 'hex'), %s, 'SYNTHETIC', now())",
                        [cid, content, content, "0" * 64])
        if purpose == "ORDINARY":
            ids.append(cid)
    return ids


@pytest.mark.req("OPS-009")
def test_fiscal_year_of_a_date_including_a_february_29_year_end(rw):
    with psycopg.connect(rw["inst"].super_url()) as c:
        for d, fye, fy in (("2026-03-31", "03-31", 2026), ("2026-04-01", "03-31", 2027), ("2025-12-31", "03-31", 2026),
                           ("2025-02-28", "02-29", 2025), ("2025-03-01", "02-29", 2026), ("2024-02-29", "02-29", 2024),
                           ("2024-03-01", "02-29", 2025), ("2026-12-31", "12-31", 2026), ("2027-01-01", "12-31", 2027)):
            assert c.execute("SELECT tfai_bk.fiscal_year(%s::date, %s)", [d, fye]).fetchone() == (fy,), (d, fye)
            assert fiscal_year(date.fromisoformat(d), fye) == fy


# ---------------------------------------------------------------- the prune log (FU-7) through the signed tool
DAYS = [date(2026, 11, 17) + timedelta(days=i) for i in range(30)]  # 2026-11-17 (Tuesday) .. 2026-12-16


@pytest.fixture(scope="module")
def month(rw):
    """One released set a day for 30 days, committed."""
    sets = {d: str(uuid.uuid4()) for d in DAYS}
    with psycopg.connect(rw["inst"].super_url()) as c:
        add_sets(c.cursor(), rw["cred"].agent_id,
                 [(sets[d], datetime.combine(d, time(23, 0), timezone.utc), False, "RELEASED") for d in DAYS])
    return sets


def staged_retention(w):
    res = call(w, "agent_backup_manifest", {"set_id": None})
    assert res["ok"] and res["result"]["staged"] is None, res
    return res["result"]["retention"]


@pytest.mark.req("OPS-009")
def test_a_month_of_nightly_sets_keeps_seventeen_by_hand(rw, month):
    ret = staged_retention(rw)
    d = lambda m, dd: month[date(2026, m, dd)]  # noqa: E731
    keep = as_map(ret)
    # daily: the 14 newest days; weekly: the newest set of each ISO week (Sundays and tonight); monthly: November 30
    # and tonight; yearly and newest complete: tonight
    assert keep == {**{d(12, k): ["DAILY"] for k in range(3, 16) if k not in (6, 13)},
                    d(12, 6): ["DAILY", "WEEKLY"], d(12, 13): ["DAILY", "WEEKLY"],
                    d(12, 16): ["DAILY", "WEEKLY", "MONTHLY", "YEARLY", "NEWEST_COMPLETE"],
                    d(11, 22): ["WEEKLY"], d(11, 29): ["WEEKLY"], d(11, 30): ["MONTHLY"]}
    assert [p["set_id"] for p in ret["prune"]] == [d(11, k) for k in (17, 18, 19, 20, 21, 23, 24, 25, 26, 27, 28)] \
        + [d(12, 1), d(12, 2)]
    assert keep == oracle([(s, datetime.combine(k, time(23, 0), timezone.utc), False) for k, s in month.items()])


def runs(inst, outcome):
    return inst.sql("SELECT set_id::text, detail FROM tfai_bk.backup_run WHERE outcome = %s ORDER BY run_no", [outcome])


@pytest.mark.req("OPS-009")
def test_prune_logs_only_a_set_the_rule_names_with_its_manifest_hash_and_keeps_the_set_history(rw, month):
    inst = rw["inst"]
    d = lambda m, dd: month[date(2026, m, dd)]  # noqa: E731
    # the newest restore-verified set is protected; an older restore-verified set is not
    inst.sql("UPDATE tfai_bk.backup_set SET restore_verified_at = created_at WHERE set_id IN (%s, %s)",
             [d(11, 17), d(11, 18)])
    keep = as_map(staged_retention(rw))
    assert keep[d(11, 18)] == ["NEWEST_RESTORE_VERIFIED"] and d(11, 17) not in keep
    sets_before = inst.sql("SELECT count(*) FROM tfai_bk.backup_set")[0][0]

    def prune(sid, sha=None, trashed=False):
        body = {"set_id": sid, "manifest_sha256": sha or mhash(sid)}
        return call(rw, "agent_backup_prune", dict(body, trashed=True) if trashed else body)

    # refusals: a set in a class, the protected set, a manifest hash that is not the set's, an unknown set; each is
    # recorded in the set history and changes nothing
    refused = [(sid, prune(sid, sha)) for sid, sha in ((d(11, 30), None), (d(11, 18), None), (d(11, 19), "f" * 64),
                                                        (str(uuid.uuid4()), "a" * 64))]
    assert [(r["ok"], r["code"]) for _, r in refused] == [(False, "E-BK-RETAINED")] * 3 + [(False, "E-BK-SET-STATE")]
    assert [x[1]["method"] for x in runs(inst, "REFUSED")[-4:]] == ["agent_backup_prune"] * 4
    # malformed bodies are FU-1 refusals (audited, not tool runs)
    mh = mhash(d(11, 19))
    for body in ({"set_id": d(11, 19), "manifest_sha256": "F" * 64}, {"set_id": d(11, 19)},
                 {"set_id": d(11, 19), "manifest_sha256": mh, "folder": "x"},
                 {"set_id": d(11, 19), "manifest_sha256": mh, "trashed": False},
                 {"set_id": d(11, 19), "manifest_sha256": mh, "trashed": "true"}):
        assert call(rw, "agent_backup_prune", body)["code"] == "E-AGENT-MALFORMED"
    # a trash report for a set K3 never authorized is refused
    assert prune(d(11, 19), trashed=True)["code"] == "E-BK-PRUNE-UNAUTHORIZED"
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set WHERE prune_authorized_at IS NOT NULL OR pruned_at IS NOT NULL") \
        == [(0,)]

    # the first pruning, step 1: authorized and logged with the set identity, its date, the rule and the manifest hash,
    # before K4 touches the folder; the set stays in the decision, marked authorized, until K4 reports the trash step
    assert prune(d(11, 19)) == {"ok": True, "result": {"outcome": "AUTHORIZED"}}
    [(sid, auth)] = runs(inst, "PRUNE_AUTHORIZED")
    assert sid == d(11, 19) and auth["manifest_sha256"] == mhash(sid) and auth["set_created_at"].startswith("2026-11-19T23:00")
    assert auth["rule"].startswith("OD-055: in no retention class (14 daily, 8 weekly, 12 monthly, 7 yearly by calendar year")
    assert runs(inst, "PRUNED") == []
    assert prune(d(11, 19)) == {"ok": True, "result": {"outcome": "ALREADY_AUTHORIZED"}}  # Drive failed; K4 tries again
    mid = staged_retention(rw)
    assert [(p["set_id"], p["authorized"]) for p in mid["prune"] if p["authorized"]] == [(d(11, 19), True)]
    assert inst.sql("SELECT pruned_at FROM tfai_bk.backup_set WHERE set_id = %s", [d(11, 19)]) == [(None,)]
    # step 2: K4 reports that the folder is in the Drive trash; K3 records the pruning with the same facts
    assert prune(d(11, 19), trashed=True) == {"ok": True, "result": {"outcome": "PRUNED"}}
    [(sid, det)] = runs(inst, "PRUNED")
    assert sid == d(11, 19) and {k: det[k] for k in auth} == auth and det["authorized_at"]
    assert prune(d(11, 19), trashed=True) == {"ok": True, "result": {"outcome": "ALREADY_PRUNED"}}  # a lost answer
    assert prune(d(11, 19)) == {"ok": True, "result": {"outcome": "ALREADY_PRUNED"}}
    assert len(runs(inst, "PRUNED")) == 1 and len(runs(inst, "PRUNE_AUTHORIZED")) == 1
    ret = staged_retention(rw)
    assert d(11, 19) not in [p["set_id"] for p in ret["prune"]] + [k["set_id"] for k in ret["keep"]]
    assert as_map(ret) == as_map(mid)

    # the rest of the list; pruning a set in no class never moves another set out of its class
    for p in ret["prune"]:
        assert p["authorized"] is False
        assert prune(p["set_id"], p["manifest_sha256"])["result"]["outcome"] == "AUTHORIZED"
        assert prune(p["set_id"], p["manifest_sha256"], trashed=True)["result"]["outcome"] == "PRUNED"
    after = staged_retention(rw)
    assert after["prune"] == [] and as_map(after) == as_map(ret)
    assert len(runs(inst, "PRUNED")) == 12  # the 13 of the month by hand, less the protected restore-verified set
    assert len(runs(inst, "PRUNE_AUTHORIZED")) == 12
    # NFR-013: the set history keeps every set; only the Drive folder goes to the trash
    assert inst.sql("SELECT count(*) FROM tfai_bk.backup_set")[0][0] == sets_before
    with pytest.raises(errors.CheckViolation):
        inst.sql("UPDATE tfai_bk.backup_set SET pruned_at = now(), state = 'ABANDONED', abandoned_at = now() "
                 "WHERE set_id = %s", [d(12, 1)])

    # the status view lists every pruning (FU-7) and the current decision
    st = out_json(inst.manage("tfai_bk", "status"))
    assert st["pruned"]["count"] == 12 and len(st["pruned"]["latest"]) == 12
    assert {p["set_id"] for p in st["pruned"]["latest"]} == {s for s, _ in runs(inst, "PRUNED")}
    assert all(p["rule"] and p["manifest_sha256"] and p["set_created_at"] and p["pruned_at"] for p in st["pruned"]["latest"])
    assert st["retention"]["prune"] == [] and st["retention"]["policy"] == POLICY and st["prune_pending"] == []
