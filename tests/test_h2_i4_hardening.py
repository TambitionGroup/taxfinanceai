"""H-2 I-4 (DEV-06G): deployment hardening (design rev 6 §9 H-01…H-05, H-07) and independent backup coverage
(§10), database and Operator side. The Worker side (H-01, H-03, H-04, H-05, H-06 fault tests) is in
worker/test/worker.test.mjs, run by tests/test_worker.py. Synthetic data only."""
import hashlib
import io
import json
import secrets
import threading
import uuid

import psycopg
import pytest
from django.core.management import CommandError, call_command

from . import h2
from .b19_world import Books, Inst, age_keys, synth_email
from .conftest import call_bound, app_dsn, migrator_dsn, super_sql
from .fixtures import add_member, make_user
from .mcp import cred_of, ok
from .test_b03_membership import create_self, grant


def op(sql, *params):
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
        return conn.execute(sql, params).fetchone()[0]


def binding():
    b = op("SELECT tfai_op_instance_binding()")
    return {"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"],
            "schema_head_min": b["schema_head"], "schema_head_max": b["schema_head"], "deploy_epoch": b["deploy_epoch"],
            "data_class": b["data_class"]}


def app(sql, *params):
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        return conn.execute(sql, params).fetchone()[0]


def bound_call(b, user, tool, **inp):
    return call_bound(b, tool, {**cred_of(user), "client_id": "claude-client"}, inp)  # REV-024: with the grant proof


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_i4")
    # FU-35: "USER" is an Owner of the company like every member; "OUTSIDER" (no membership) is the refused actor
    u = {k: make_user(k, tmp) for k in ("OWNER", "USER", "OUTSIDER")}
    grant(u["OWNER"], "COMPANY_CREATE")
    a = create_self(u["OWNER"], "CO-I4 Hardening Synthetic")
    add_member(a, u["USER"])
    return {"u": u, "A": a, "tmp": tmp}


# ---------------------------------------------------------------- H-01 binding (H-07 contract digest)
def test_every_bound_action_refuses_a_mismatched_binding_and_writes_nothing(fx):
    b, o = binding(), fx["u"]["OWNER"]
    assert bound_call(b, o, "company_list")["ok"] is True
    audits = super_sql("SELECT count(*) FROM tfai_audit_event")[0][0]
    for over in ({"instance_uid": str(uuid.uuid4())}, {"contract_digest": "0" * 64}, {"deploy_epoch": b["deploy_epoch"] + 1},
                 {"schema_head_min": b["schema_head_max"] + 1, "schema_head_max": b["schema_head_max"] + 3}, {}):
        bad = dict(b, **over) if over else {"instance_uid": b["instance_uid"]}
        r = bound_call(bad, o, "company_create", legal_name="CO-I4 must not exist Synthetic")
        assert r == {"ok": False, "code": "E-BINDING-MISMATCH"}, over
        assert app("SELECT tfai_api_tools_bound(%s::jsonb)", json.dumps(bad))["code"] == "E-BINDING-MISMATCH"
        assert app("SELECT tfai_api_signin_bound(%s::jsonb, 'GOOGLE', %s, '')", json.dumps(bad),
                   "a" * 64)["code"] == "E-BINDING-MISMATCH"
        assert app("SELECT tfai_dcr_reserve(%s::jsonb)", json.dumps(bad))["code"] == "E-BINDING-MISMATCH"
        assert app("SELECT tfai_health(%s::jsonb)", json.dumps(bad))["ok"] is False
    assert super_sql("SELECT count(*) FROM tfai_audit_event")[0][0] == audits
    assert not super_sql("SELECT 1 FROM tfai_company WHERE legal_name = 'CO-I4 must not exist Synthetic'")
    tools = app("SELECT tfai_api_tools_bound(%s::jsonb)", json.dumps(b))["tools"]
    assert {t["name"] for t in tools} == {r[0] for r in super_sql("SELECT name FROM tfai_tool")}
    h = app("SELECT tfai_health(%s::jsonb)", json.dumps(b))
    assert set(h) == {"ok", "schema_head", "schema_range", "bindings_ok", "data_class"}
    assert (h["ok"], h["bindings_ok"], h["data_class"]) == (True, True, "REAL")  # the test instance (conftest)


def test_a_tool_catalogue_change_changes_the_contract_digest(fx):
    b = binding()
    desc = super_sql("SELECT description FROM tfai_tool WHERE name = 'company_list'")[0][0]
    super_sql("UPDATE tfai_tool SET description = description || ' (synthetic change)' WHERE name = 'company_list'")
    try:
        assert binding()["contract_digest"] != b["contract_digest"]  # H-07: a release that changes tools
        assert bound_call(b, fx["u"]["OWNER"], "company_list")["code"] == "E-BINDING-MISMATCH"
    finally:
        super_sql("UPDATE tfai_tool SET description = %s WHERE name = 'company_list'", [desc])
    assert binding()["contract_digest"] == b["contract_digest"]
    out = io.StringIO()
    call_command("tfai_contract", stdout=out)
    printed = json.loads(out.getvalue())
    assert (printed["contract_digest"], printed["instance_uid"]) == (b["contract_digest"], b["instance_uid"])


def test_the_runtime_cannot_change_the_binding_or_the_registration_count(fx):
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        for sql in ("UPDATE tfai_instance SET deploy_epoch = 99", "UPDATE tfai_dcr_day SET used = 0",
                    "SELECT tfai_op_epoch_bump('{}'::jsonb)", "SELECT tfai_op_identity_bind('{}'::jsonb)",
                    "SELECT tfai_op_rollback_record('{}'::jsonb)", "SELECT tfai_op_backup_attest('{}'::jsonb)"):
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql)


# ---------------------------------------------------------------- H-04 registrations
def at_clock(iso):
    super_sql("INSERT INTO tfai_clock_override (id, at) VALUES (1, %s) ON CONFLICT (id) DO UPDATE SET at = %s", [iso, iso])


def test_at_most_twenty_registrations_per_utc_day_also_concurrently(fx):
    b = json.dumps(binding())
    try:
        at_clock("2032-06-30T23:59:59Z")
        results = []

        def one():
            results.append(app("SELECT tfai_dcr_reserve(%s::jsonb)", b))
        threads = [threading.Thread(target=one) for _ in range(25)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(30)
        assert sorted(r.get("used", 0) for r in results if r["ok"]) == list(range(1, 21))
        assert [r["code"] for r in results if not r["ok"]] == ["E-DCR-LIMIT"] * 5
        at_clock("2032-07-01T00:00:00Z")  # the next UTC day
        assert app("SELECT tfai_dcr_reserve(%s::jsonb)", b) == {"ok": True, "used": 1, "day": "2032-07-01"}
        assert op("SELECT tfai_op_dcr_exhaust()")["used"] == 20  # rollback step: none left today
        assert app("SELECT tfai_dcr_reserve(%s::jsonb)", b)["code"] == "E-DCR-LIMIT"
    finally:
        super_sql("DELETE FROM tfai_clock_override")
        super_sql("DELETE FROM tfai_dcr_day WHERE day IN ('2032-06-30', '2032-07-01')")


# ---------------------------------------------------------------- H-05 identity binding and e-mail validation
@pytest.mark.parametrize("bad", ["no-at-sign", "two@@synthetic.invalid", "x@nodot", "sp ace@synthetic.invalid",
                                 "a@-bad.invalid", ".dot@synthetic.invalid", "quote\"d@synthetic.invalid", ""])
def test_operator_commands_validate_e_mail_addresses(fx, bad):
    pw = fx["tmp"] / "pw.txt"
    pw.write_text(secrets.token_urlsafe(18))
    for name, kw in (("tfai_provision_user", {"password_file": str(pw)}), ("tfai_identity_bind", {"sub": "google-x"}),
                     ("tfai_account", {"deactivate": True}), ("tfai_entitlement", {"grant": "COMPANY_CREATE"})):
        with pytest.raises(CommandError, match="E-INPUT-EMAIL"):
            call_command(name, email=bad, **kw)


def test_the_owner_binds_a_google_subject_and_sign_in_never_binds_by_e_mail(fx, tmp_path):
    user = make_user("BIND", tmp_path)
    b = json.dumps(binding())
    sub = f"google-{secrets.token_hex(8)}"
    digest = hashlib.sha256(sub.encode()).hexdigest()
    assert app("SELECT tfai_api_signin_bound(%s::jsonb, 'GOOGLE', %s, %s)", b, digest, user.email)["code"] == \
        "E-SIGNIN-UNBOUND"
    out = io.StringIO()
    call_command("tfai_identity_bind", email=f"  {user.email.upper()} ", sub=sub, stdout=out)
    assert out.getvalue().startswith("IDENTITY_BOUND")
    r = app("SELECT tfai_api_signin_bound(%s::jsonb, 'GOOGLE', %s, '')", b, digest)
    assert (r["ok"], r["user_id"]) == (True, str(user.pk))
    assert super_sql("SELECT subject_sha256 FROM tfai_connection WHERE id = %s", [r["connection_id"]]) == [(digest,)]
    assert not super_sql("SELECT 1 FROM tfai_audit_event WHERE detail::text LIKE %s", [f"%{sub}%"])  # never stored raw


# ---------------------------------------------------------------- §10 backup coverage
def test_backup_attestation_covers_exactly_the_matching_verified_sources(fx, tmp_path):
    o, a = fx["u"]["OWNER"], fx["A"]
    data = [f"Synthetic backup {i} {uuid.uuid4().hex}\n".encode() for i in range(3)]
    ids = [h2.verify(o, a, d, f"b{i}.txt")["source_id"] for i, d in enumerate(data)]
    backup = tmp_path / "independent-backup"
    (backup / "2026").mkdir(parents=True)
    (backup / "2026" / "one.txt").write_bytes(data[0])
    (backup / "two.txt").write_bytes(data[1])
    (backup / "unrelated.bin").write_bytes(b"Synthetic unrelated\n")
    manifest = tmp_path / "manifest.json"
    out = io.StringIO()
    call_command("tfai_backup_manifest", company=str(a), dir=str(backup), out=str(manifest), stdout=out)
    m = json.loads(manifest.read_text())
    assert {e["source_id"] for e in m["entries"]} >= {ids[0], ids[1]} and ids[2] not in {e["source_id"] for e in m["entries"]}
    assert "one.txt" not in manifest.read_text()  # no file names in the manifest
    wl = ok(o, "worklist", company_id=a)["backup"]
    before_uncovered = wl["not_covered"]
    with pytest.raises(CommandError, match="E-AUTH-OWNER"):
        call_command("tfai_backup_attest", company=str(a), manifest=str(manifest), actor=fx["u"]["OUTSIDER"].email)
    m["entries"].append({"source_id": ids[2], "sha256": "0" * 64})  # a wrong hash never covers
    manifest.write_text(json.dumps(m))
    out = io.StringIO()
    call_command("tfai_backup_attest", company=str(a), manifest=str(manifest), stdout=out, actor=o.email)
    res = json.loads(out.getvalue().splitlines()[-1])
    assert {u["source_id"] for u in res["unmatched"]} == {ids[2]}
    covered = {r[0] for r in super_sql("SELECT source_id::text FROM tfai_backup_coverage WHERE attestation_id = %s",
                                        [res["attestation_id"]])}
    assert {ids[0], ids[1]} <= covered and ids[2] not in covered
    wl = ok(o, "worklist", company_id=a)["backup"]
    assert wl["not_covered"] == before_uncovered - len(covered) and wl["last_attested_at"]
    with pytest.raises(psycopg.Error, match="E-IMMUTABLE"):
        super_sql("UPDATE tfai_backup_attestation SET covered = 0 WHERE id = %s", [res["attestation_id"]])


# ---------------------------------------------------------------- H-02 epoch (last: it changes the binding)
def test_the_deployment_epoch_rises_only_in_maintenance_and_ends_the_old_build(fx):
    old = binding()
    with pytest.raises(CommandError, match="E-MODE-NORMAL"):
        call_command("tfai_epoch_bump")
    call_command("tfai_maintenance", on=True)
    try:
        out = io.StringIO()
        call_command("tfai_epoch_bump", floor=old["deploy_epoch"] + 5, stdout=out)
        assert out.getvalue().strip() == f"DEPLOY_EPOCH {old['deploy_epoch'] + 6}"
    finally:
        call_command("tfai_maintenance", off=True)
    assert bound_call(old, fx["u"]["OWNER"], "company_list")["code"] == "E-BINDING-MISMATCH"
    assert bound_call(binding(), fx["u"]["OWNER"], "company_list")["ok"] is True


# ---------------------------------------------------------------- H-02 rollback reconciliation
@pytest.fixture(scope="module")
def rb(tmp_path_factory, bootstrapped):
    """A source instance (the abandoned branch after the branch point) and a target restored from the branch point."""
    tmp = tmp_path_factory.mktemp("rb")
    src, tgt = Inst("rbs", tmp).install(), Inst("rbt", tmp).install()
    pw = tmp / "first.pw"
    pw.write_text(secrets.token_urlsafe(18))
    src.manage("tfai_bootstrap", "--email", synth_email("first-rb"), "--password-file", str(pw))
    one, two = Books(src, "RB1"), Books(src, "RB2")
    one.p = one.approved()
    src.ok(one.usr, "company_list")  # the User's connection exists at the branch point
    src.manage("tfai_maintenance", "--on")
    key, pub = age_keys(tmp)
    archive = tmp / "rb.tfai.age"
    src.manage("tfai_backup", "--out", str(archive), "--recipient", pub)
    since = src.sql("SELECT max(id) FROM tfai_audit_event")[0][0]  # the branch point
    tgt.manage("tfai_restore", "--archive", str(archive), "--identity", str(key))
    src.manage("tfai_maintenance", "--off")
    # the abandoned branch after the branch point: a company change, instance-level changes, an unaudited revocation
    src.settle(one.owner, "profile_set", company_id=one.cid, fiscal_year_end="12-31", fiscal_period_start="2026-02-01",
           functional_currency="CAD")  # WP-00: was a CPA invitation (no membership tools since FU-35)
    src.manage("tfai_entitlement", "--email", two.owner["email"], "--grant", "COMPANY_CREATE")
    src.sql("UPDATE tfai_connection SET revoked_at = now() WHERE user_id = %s", [one.usr["id"]])
    src.manage("tfai_account", "--email", two.usr["email"], "--deactivate")
    tgt.drive.fake = src.drive.fake
    tgt.creds = src.creds
    one.i, two.i = tgt, tgt
    return {"src": src, "tgt": tgt, "one": one, "two": two, "since": since}


def items(tgt, **where):
    rows = tgt.sql("SELECT id, scope, company_id::text, action, reason, disposition FROM tfai_rollback_item ORDER BY id")
    keys = ("id", "scope", "company_id", "action", "reason", "disposition")
    return [dict(zip(keys, r)) for r in rows if all(dict(zip(keys, r))[k] == v for k, v in where.items())]


def test_rollback_keeps_the_instance_and_companies_held_until_every_item_is_reconciled(rb):
    src, tgt, one, two = rb["src"], rb["tgt"], rb["one"], rb["two"]
    tgt.sql("UPDATE tfai_instance SET mode = 'MAINTENANCE'")  # maintenance on for the target branch
    out = tgt.manage("tfai_rollback_inventory", "--since-audit-id", str(rb["since"]), "--label", "abandoned-20261201T0400Z",
                     TFAI_ABANDONED_DB_URL=src.super_url()).stdout
    assert "ROLLBACK_RECORDED" in out
    assert src.super_url() not in json.dumps(tgt.sql("SELECT to_jsonb(r) FROM tfai_rollback r"), default=str)
    # current effective authorization first: the abandoned branch's revocations are re-applied here
    assert tgt.sql("SELECT revoked_at IS NOT NULL FROM tfai_connection WHERE user_id = %s", [one.usr["id"]]) == [(True,)]
    assert tgt.sql("SELECT is_active FROM auth_user WHERE id = %s", [two.usr["id"]]) == [(False,)]
    assert {i["action"] for i in items(tgt, disposition="REAPPLIED")} == {"AUTH_CONNECTION_REVOKED",
                                                                          "AUTH_ACCOUNT_DEACTIVATED"}
    company = items(tgt, scope="COMPANY", disposition=None)
    instance = items(tgt, scope="INSTANCE", disposition=None)
    assert {i["company_id"] for i in company} == {one.cid}
    assert {"ENTITLEMENT_GRANTED", "ACCOUNT_DEACTIVATED"} <= {i["action"] for i in instance}
    assert tgt.sql("SELECT mode FROM tfai_instance")[0][0] == "MAINTENANCE"
    assert tgt.sql("SELECT used FROM tfai_dcr_day WHERE day = (now() AT TIME ZONE 'UTC')::date") == [(20,)]
    off = tgt.manage("tfai_maintenance", "--off", check=False)
    assert off.returncode != 0 and "E-ROLLBACK-OPEN" in off.stderr + off.stdout
    bad = tgt.manage("tfai_rollback_reconcile", "--item", str(instance[0]["id"]), "--disposition", "DISPOSITIONED",
                     "--note", "Synthetic", "--as", two.usr["email"], check=False)  # deactivation re-applied above
    assert bad.returncode != 0 and "E-AUTH-OWNER" in bad.stderr + bad.stdout
    for i in instance:
        tgt.manage("tfai_rollback_reconcile", "--item", str(i["id"]), "--disposition", "DISPOSITIONED", "--note",
                   "Synthetic: not re-applied after review", "--as", one.owner["email"])
    assert tgt.sql("SELECT mode FROM tfai_instance")[0][0] == "RESTORED_QUARANTINE"  # companies are still held
    again = tgt.manage("tfai_rollback_reconcile", "--item", str(instance[0]["id"]), "--disposition", "REAPPLIED",
                       "--note", "x", "--as", one.owner["email"], check=False)
    assert again.returncode != 0 and "E-STATE-TRANSITION" in again.stderr + again.stdout  # disposed once
    # the company with an open company-level item is not released, even with its restore sweep and a fresh snapshot
    assert tgt.drive.sweep(one.cid, restore=True)["complete"]
    snap = one.snapshot([])["snapshot_id"]
    assert tgt.code(one.owner, "company_release", company_id=one.cid, snapshot_id=snap) == "E-ROLLBACK-OPEN"
    for i in company:
        tgt.manage("tfai_rollback_reconcile", "--item", str(i["id"]), "--disposition", "REAPPLIED", "--note",
                   "Synthetic: profile change made again", "--as", one.owner["email"])
    assert tgt.ok(one.owner, "company_release", company_id=one.cid, snapshot_id=snap)["ok"]
    assert tgt.sql("SELECT state FROM tfai_company_quarantine WHERE company_id = %s AND state = 'RELEASED'",
                   [one.cid]) == [("RELEASED",)]
