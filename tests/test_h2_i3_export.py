"""H-2 I-3 (DEV-06G): export to the Owner's Drive (design rev 6 §8, §2.1) with REV-021 H2R6-N02, against the
synthetic Drive of tests/fake_drive.py: the writer (drive.file view) creates and uploads, the read-only verifier
reads back, the database binds and decides. Synthetic data only; no network."""
import hashlib
import io
import json
import uuid

import psycopg
import pytest

from sources import custody
from sources.drive import DriveError

from . import h2
from .conftest import app_dsn, migrator_dsn, super_sql
from .fake_drive import FakeWriter
from .fixtures import app_tx, make_user
from .mcp import code, ok
from .test_b03_membership import accept, create_self, grant, invite
from .test_b05_banking import BANK_MAP, csv_bytes

DRIVE = h2.MAIN.fake


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_i3")
    u = {k: make_user(k, tmp) for k in ("OWNER", "USER", "CPA")}
    grant(u["OWNER"], "COMPANY_CREATE")
    conn = psycopg.connect(migrator_dsn(), autocommit=True)
    f = {"u": u, "db": custody.OperatorDB(conn), "w": FakeWriter(DRIVE), "n": [0], "acct": {}}
    f["A"] = company(f, "A")
    for k, role in (("USER", "USER"), ("CPA", "CPA")):
        assert accept(u[k], invite(u["OWNER"], f["A"], u[k].email, role)).status_code == 302
    yield f
    conn.close()


def company(fx, label, exports=True):
    cid = create_self(fx["u"]["OWNER"], f"CO-{label}-{uuid.uuid4().hex[:6]} H2 Export Synthetic")
    h2.roots(cid)
    if exports:
        custody.export_root_init(fx["db"], DRIVE, fx["w"], cid, "operator@synthetic.invalid")
    return cid


def plain(fx, cid, label="memo"):
    return h2.verify(fx["u"]["OWNER"], cid, f"Synthetic {label} {uuid.uuid4().hex}\n".encode(), f"{label}.txt")["source_id"]


def statement(fx, cid):
    """A referenced source: a verified CSV statement imported into the books (synthetic)."""
    o = fx["u"]["OWNER"]
    if cid not in fx["acct"]:
        ok(o, "profile_set", company_id=cid, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
           functional_currency="CAD")
        fx["acct"][cid] = (
            ok(o, "account_register", company_id=cid, kind="BANK", currency="CAD", institution="Synthetic Bank",
               display_name="Chequing", identifier="4321")["account_id"],
            ok(o, "mapping_create", company_id=cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"])
    acct, mapping = fx["acct"][cid]
    fx["n"][0] += 1
    n = fx["n"][0]
    data = csv_bytes(("date", "description", "amount", "ref"), [(f"2026-04-{n % 28 + 1:02d}", f"Synthetic {n}", "-12.00", "")])
    src = h2.verify(o, cid, data, f"st-{n}.csv", media="text/csv")["source_id"]
    ok(o, "statement_import", company_id=cid, source_id=src, account_id=acct, mapping_id=mapping,
       period_start="2026-04-01", period_end="2026-04-30", opening="12.00", closing="0.00")
    return src


def open_export(fx, cid):
    return ok(fx["u"]["OWNER"], "export_open", company_id=cid)["export_id"]


def write(fx, eid):
    return custody.export_write(fx["db"], DRIVE, fx["w"], eid)


def finalize(fx, eid, who="OWNER"):
    return custody.export_finalize(fx["db"], DRIVE, eid, fx["u"][who].email)


def get(fx, eid):
    return fx["db"].export_get({"export_id": eid})


def exports_root(cid):
    return super_sql("SELECT folder_id, chain FROM tfai_drive_root WHERE company_id = %s AND role = 'EXPORTS' "
                     "AND valid_to IS NULL", [str(cid)])[0]


# ---------------------------------------------------------------- §8.1 EXPORTS root
def test_the_writer_creates_the_exports_root_at_the_top_of_my_drive(fx):
    folder, chain = exports_root(fx["A"])
    assert chain == [h2.MY_DRIVE] and folder in fx["w"].created
    assert DRIVE.nodes[folder]["name"] == f"TFAI-Exports-{fx['A']}"
    with pytest.raises(custody.CustodyError, match="E-EXPORT-ROOT-EXISTS"):
        custody.export_root_init(fx["db"], DRIVE, fx["w"], fx["A"], "op")
    other = company(fx, "NEST", exports=False)
    with pytest.raises(custody.CustodyError, match="E-ROOT-OVERLAP"):  # inside another root
        custody._register_root(fx["db"], DRIVE, other, "EXPORTS", fx["w"].create_folder("in-root", folder), "op")
    nested = fx["w"].create_folder("nested", fx["w"].create_folder("top", "root"))
    with pytest.raises(custody.CustodyError, match="E-ROOT-INPUT"):  # not at the top of My Drive
        custody._register_root(fx["db"], DRIVE, other, "EXPORTS", nested, "op")


def test_a_folder_the_writer_did_not_create_is_never_written(fx):
    cid = company(fx, "PRE", exports=False)
    pre = DRIVE.add_folder(h2.fid("pre"), h2.MY_DRIVE)  # created in the Drive UI, not by the writer
    custody._register_root(fx["db"], DRIVE, cid, "EXPORTS", pre, "op")
    plain(fx, cid)
    eid = open_export(fx, cid)
    with pytest.raises(custody.CustodyError, match="E-EXPORT-WRITER-ACCESS"):
        write(fx, eid)
    assert get(fx, eid)["destination"] is None and not DRIVE.children(pre)


def test_a_revoked_writer_grant_writes_nothing(fx):
    cid = company(fx, "REV")
    plain(fx, cid)
    eid = open_export(fx, cid)
    fx["w"].revoked = True
    try:
        with pytest.raises(custody.CustodyError, match="E-EXPORT-WRITER-ACCESS"):
            write(fx, eid)
    finally:
        fx["w"].revoked = False
    assert get(fx, eid)["destination"] is None


# ---------------------------------------------------------------- §8.2 open
def test_export_open_is_the_owners_and_freezes_package_and_inventory(fx):
    a, u = fx["A"], fx["u"]
    ref, memo = statement(fx, a), plain(fx, a)
    for who in ("USER", "CPA"):
        assert code(u[who], "export_open", company_id=a) == "E-AUTH-ROLE"
    eid = open_export(fx, a)
    x = get(fx, eid)
    items = {i["item"]: i for i in x["items"]}
    assert x["package_sha256"] == hashlib.sha256(x["package_text"].encode()).hexdigest()
    assert items["PACKAGE"]["expected_sha256"] == x["package_sha256"] and items["PACKAGE"]["referenced"]
    assert items[ref]["referenced"] and not items[memo]["referenced"]
    assert {items[ref]["state"], items[memo]["state"]} == {"EXPORTABLE"}
    later = plain(fx, a, "later")
    again = get(fx, eid)
    assert later not in {i["item"] for i in again["items"]} and again["package_sha256"] == x["package_sha256"]
    with psycopg.connect(app_dsn(), autocommit=True) as conn:
        for sql in ("SELECT package FROM tfai_export", "SELECT tfai_op_export_get('{}'::jsonb)",
                    "SELECT tfai_op_export_finalize('{}'::jsonb)", "UPDATE tfai_export_item SET referenced = false"):
            with pytest.raises(psycopg.errors.InsufficientPrivilege):
                conn.execute(sql)
    st = ok(u["USER"], "export_status", company_id=a)["exports"]
    assert eid in {e["export_id"] for e in st}


# ---------------------------------------------------------------- happy path and custody transfer
def test_write_readback_finalize_and_custody_transfer(fx):
    cid = company(fx, "OK")
    ref, memo = statement(fx, cid), plain(fx, cid)
    eid = open_export(fx, cid)
    w = write(fx, eid)
    assert {r["item"]: r["ok"] for r in w["items"]} == {"PACKAGE": True, ref: True, memo: True}
    root, _ = exports_root(cid)
    dest = w["destination"]
    assert DRIVE.nodes[dest]["parents"] == [root]
    for it in get(fx, eid)["items"]:
        f = it["entry"]["dest_file_id"]
        assert DRIVE.nodes[f]["parents"] == [dest] and hashlib.sha256(DRIVE.data[f]).hexdigest() == it["expected_sha256"]
    assert write(fx, eid)["items"][0].get("skipped")  # nothing uploaded again once read back
    with pytest.raises(custody.CustodyError, match="E-AUTH-EXPORT"):  # Owner only, checked at finalization
        finalize(fx, eid, "CPA")
    done = finalize(fx, eid)
    assert done["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    assert super_sql("SELECT manifest_sha256 = encode(sha256(convert_to(manifest::text, 'UTF8')), 'hex') "
                     "FROM tfai_export_completion WHERE id = %s", [done["completion_id"]]) == [(True,)]
    assert {i["result"] for i in done["manifest"]["items"]} == {"READ_BACK"}
    o = fx["u"]["OWNER"]
    st = ok(o, "export_status", company_id=cid)["exports"][0]
    assert (st["completion"]["result"], st["package_current"]) == ("EVIDENCE_PACKAGE_COMPLETE", True)
    assert code(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=memo) == "E-EXPORT-INCOMPLETE"
    res = ok(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=memo, export_id=eid)
    assert res["export_id"] == eid and ok(o, "custody_status", company_id=cid)["status"] == "COMPLETE"
    with pytest.raises(Exception, match="E-EXPORT-INCOMPLETE"):  # the database refuses any other insert path
        with app_tx(o, cid) as c:
            c.execute("INSERT INTO tfai_custody_event (company_id, status, evidence_source_id, actor_id) "
                      "VALUES (%s, 'COMPLETE', %s, %s)", [cid, memo, o.pk])
    # §5 still applies to the attestation's evidence: a PROCESSED root change makes it unconfirmed
    h2.register_root(cid, "PROCESSED")
    assert code(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=memo, export_id=eid) == \
        "E-EVIDENCE-NOT-RECOVERABLE"


# ---------------------------------------------------------------- §8.3 report vs package; missing item
def test_report_complete_is_not_an_evidence_package(fx):
    cid = company(fx, "RPT")
    ref = statement(fx, cid)
    plain(fx, cid)
    copy = super_sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s", [ref])[0][0]
    DRIVE.trash(copy)
    h2.MAIN.sweep(cid)  # DELETED: the referenced source is no longer recoverable
    eid = open_export(fx, cid)
    assert {i["item"]: i["state"] for i in get(fx, eid)["items"]}[ref] == "NOT_EXPORTABLE"
    write(fx, eid)
    done = finalize(fx, eid)
    assert done["result"] == "INVENTORY_REPORT_COMPLETE"
    item = next(i for i in done["manifest"]["items"] if i["item"] == ref)
    assert (item["result"], item["custody"]) == ("NOT_EXPORTABLE", "DELETED")
    o = fx["u"]["OWNER"]
    assert code(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=ref, export_id=eid) == \
        "E-EXPORT-INCOMPLETE"


def test_a_copy_moved_between_readback_and_finalization_is_missing_until_written_again(fx):
    cid = company(fx, "MOV")
    memo = plain(fx, cid)
    eid = open_export(fx, cid)
    write(fx, eid)  # read back once
    f = next(i for i in get(fx, eid)["items"] if i["item"] == memo)["entry"]["dest_file_id"]
    DRIVE.move(f, h2.MY_DRIVE)  # moved before finalization (H2R6-N02)
    done = finalize(fx, eid)
    assert done["result"] == "INCOMPLETE"
    assert next(i for i in done["manifest"]["items"] if i["item"] == memo)["result"] == "MISSING"
    w = write(fx, eid)  # resumed: the failed readback leads to a new upload generation in the bound folder
    r = next(i for i in w["items"] if i["item"] == memo)
    assert (r["ok"], r["generation"]) == (True, 2)
    assert finalize(fx, eid)["result"] == "EVIDENCE_PACKAGE_COMPLETE"


# ---------------------------------------------------------------- H2R6-N02 replacement, stale readback, root change
def test_a_replacement_upload_or_a_root_change_ends_the_current_readback(fx):
    cid = company(fx, "N02")
    memo = plain(fx, cid)
    eid = open_export(fx, cid)
    w = write(fx, eid)
    done = finalize(fx, eid)
    assert done["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    db, o = fx["db"], fx["u"]["OWNER"]
    item = next(i for i in get(fx, eid)["items"] if i["item"] == memo)
    data = DRIVE.data[item["entry"]["dest_file_id"]]
    up = fx["w"].upload("replacement", w["destination"], data, "text/plain")  # same bytes, a new upload
    with custody.operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=eid):  # REV-023: a bound operation
        assert db.export_entry({"export_id": eid, "item": memo, "dest_file_id": up["id"], "upload": {}})["generation"] == 2
    st = ok(o, "export_status", company_id=cid)["exports"][0]
    assert st["package_current"] is False
    assert code(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=memo, export_id=eid) == \
        "E-EXPORT-INCOMPLETE"
    stale = custody.read(custody.Chains(DRIVE), item["entry"]["dest_file_id"], keep=False)[0]
    with pytest.raises(custody.CustodyError, match="E-EXPORT-READBACK-STALE"):
        db.export_readback({"export_id": eid, "item": memo, "generation": 1, "execution_id": str(uuid.uuid4()),
                            "observed": stale})
    again = db.export_finalize({"export_id": eid, "execution_id": done["manifest"]["execution_id"],
                                "owner_email": o.email})
    assert again["result"] == "INCOMPLETE"  # the earlier run's readbacks are not current any more
    assert finalize(fx, eid)["result"] == "EVIDENCE_PACKAGE_COMPLETE"  # generation 2 read back
    assert ok(o, "export_status", company_id=cid)["exports"][0]["package_current"] is True
    # a new EXPORTS root version: every readback under the old version stops being current
    new_root = fx["w"].create_folder("TFAI-Exports-new", "root")
    custody._register_root(db, DRIVE, cid, "EXPORTS", new_root, "op")
    assert ok(o, "export_status", company_id=cid)["exports"][0]["package_current"] is False
    assert code(o, "custody_record", company_id=cid, status="COMPLETE", evidence_source_id=memo, export_id=eid) == \
        "E-EXPORT-INCOMPLETE"


def test_a_same_hash_file_outside_the_bound_destination_is_not_accepted(fx):
    cid = company(fx, "OUT")
    memo = plain(fx, cid)
    eid = open_export(fx, cid)
    write(fx, eid)
    root, _ = exports_root(cid)
    item = next(i for i in get(fx, eid)["items"] if i["item"] == memo)
    outside = fx["w"].upload("outside", root, DRIVE.data[item["entry"]["dest_file_id"]], "text/plain")
    with custody.operation(fx["db"], ["EXPORT_WRITER", "VERIFIER"], export_id=eid):  # REV-023: a bound operation
        gen = fx["db"].export_entry({"export_id": eid, "item": memo, "dest_file_id": outside["id"],
                                     "upload": {}})["generation"]
        rb = custody._readback(fx["db"], custody.Chains(DRIVE), eid, memo, gen, outside["id"], str(uuid.uuid4()))
    assert (rb["ok"], rb["reason"]) == (False, "E-EXPORT-READBACK-CHAIN")
    assert next(i for i in finalize(fx, eid)["manifest"]["items"] if i["item"] == memo)["result"] == "MISSING"


# ---------------------------------------------------------------- concurrency, interruption, destinations
def test_two_exports_of_one_company_each_keep_their_own_destination(fx):
    cid = company(fx, "TWO")
    plain(fx, cid, "one")
    plain(fx, cid, "two")
    e1, e2 = open_export(fx, cid), open_export(fx, cid)
    w = fx["w"]
    w.fail_upload = w.uploads + 2  # E1 is interrupted after its first upload
    with pytest.raises(DriveError):
        write(fx, e1)
    w.fail_upload = None
    d1 = get(fx, e1)["destination"]["folder_id"]
    assert sum(1 for i in get(fx, e1)["items"] if i["entry"]) == 1
    assert finalize(fx, e1)["result"] == "INCOMPLETE"
    write(fx, e2)
    assert finalize(fx, e2)["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    assert write(fx, e1)["destination"] == d1  # resumed on its own binding
    assert finalize(fx, e1)["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    d2 = get(fx, e2)["destination"]["folder_id"]
    assert d1 != d2
    for eid, d in ((e1, d1), (e2, d2)):
        assert all(DRIVE.nodes[i["entry"]["dest_file_id"]]["parents"] == [d] for i in get(fx, eid)["items"])


def test_destinations_are_bound_once_unique_and_under_the_companys_own_root(fx):
    a, b = company(fx, "DA"), company(fx, "DB")
    plain(fx, a)
    plain(fx, b)
    ea, eb = open_export(fx, a), open_export(fx, b)
    db, w = fx["db"], fx["w"]
    root_b, _ = exports_root(b)
    foreign = w.create_folder("foreign", root_b)
    obs = custody.metadata(custody.Chains(DRIVE), foreign)
    with pytest.raises(custody.CustodyError, match="E-EXPORT-DESTINATION"), \
            custody.operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=ea):  # another company's root
        db.export_destination({"export_id": ea, "folder_id": foreign, "observed": obs})
    write(fx, ea)
    da = get(fx, ea)["destination"]["folder_id"]
    other = fx["w"].create_folder("other", exports_root(a)[0])
    with pytest.raises(custody.CustodyError, match="E-EXPORT-DESTINATION-BOUND"), \
            custody.operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=ea):
        db.export_destination({"export_id": ea, "folder_id": other,
                               "observed": custody.metadata(custody.Chains(DRIVE), other)})
    ea2 = open_export(fx, a)
    with pytest.raises(custody.CustodyError, match="E-EXPORT-DESTINATION-DUPLICATE"), \
            custody.operation(db, ["EXPORT_WRITER", "VERIFIER"], export_id=ea2):
        db.export_destination({"export_id": ea2, "folder_id": da,
                               "observed": custody.metadata(custody.Chains(DRIVE), da)})
    assert write(fx, eb)["destination"] != da


# ---------------------------------------------------------------- the commands
def test_export_commands_on_the_synthetic_drive(fx, monkeypatch):
    from django.core.management import CommandError, call_command

    from sources.management import _custody_cli as cli

    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", DRIVE.account)
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: DRIVE)
    monkeypatch.setattr(cli, "writer_client", lambda *a, **k: fx["w"])
    monkeypatch.setattr(cli, "operator_db", lambda: fx["db"])
    cid = company(fx, "CMD", exports=False)
    plain(fx, cid)
    out = io.StringIO()
    call_command("tfai_export_root_init", "--company", str(cid), stdout=out)
    assert out.getvalue().startswith("EXPORT_ROOT_REGISTERED")
    eid = open_export(fx, cid)
    out = io.StringIO()
    call_command("tfai_export_write", "--export", eid, stdout=out)
    assert out.getvalue().startswith("EXPORT_WRITTEN")
    out = io.StringIO()
    call_command("tfai_export_finalize", "--export", eid, "--as", fx["u"]["OWNER"].email, stdout=out)
    assert json.loads(out.getvalue().splitlines()[-1])["result"] == "EVIDENCE_PACKAGE_COMPLETE"
    monkeypatch.setattr(cli, "writer_client", lambda *a, **k: FakeWriter(DRIVE, account="someone@synthetic.invalid"))
    with pytest.raises(CommandError, match="E-DRIVE-ACCOUNT"):
        call_command("tfai_export_write", "--export", eid)
