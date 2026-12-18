"""DEV-06H H-02 (P1): platform neutrality of the Drive custody copy. An assistant that cannot copy Drive files (for
example ChatGPT) leaves the copy to the Owner's Operator commands: tfai_processed_root_init (the writer, drive.file,
creates and the verifier registers the company's PROCESSED root) and tfai_drive_copy (the verifier reads an INBOX
file, the writer uploads the same bytes into the PROCESSED root, the verifier reads the copy back). The source
candidate and the verifier then run unchanged. Against the synthetic Drive of tests/fake_drive.py; synthetic data
only; no network."""
import io
import json
import uuid

import psycopg
import pytest
from django.core.management import CommandError, call_command

from sources import custody

from . import h2
from .conftest import TEST_DRIVE_ACCOUNT, TEST_PROJECTS, migrator_dsn, record_test_compliance, super_dsn, super_sql
from .fake_drive import FakeWriter
from .fixtures import make_user
from .mcp import call
from .test_b03_membership import create_self, grant
from .test_h2_i2_custody import BUDGET

DRIVE = h2.MAIN.fake


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_p1_copy")
    u = {"OWNER": make_user("OWNER", tmp)}
    grant(u["OWNER"], "COMPANY_CREATE")
    conn = psycopg.connect(migrator_dsn(), autocommit=True)
    yield {"u": u, "db": custody.OperatorDB(conn), "w": FakeWriter(DRIVE)}
    conn.close()


def company(fx, processed=True):
    """A company with a registered INBOX root and, when asked, a writer-created PROCESSED root."""
    cid = create_self(fx["u"]["OWNER"], f"CO-P1-{uuid.uuid4().hex[:6]} Operator Copy Synthetic")
    inbox = h2.MAIN.register_root(cid, "INBOX")["folder_id"]
    folder = None
    if processed:
        custody.processed_root_init(fx["db"], DRIVE, fx["w"], cid, "operator@synthetic.invalid")
        folder = root(cid, "PROCESSED")[0]
    return cid, inbox, folder


def root(cid, role):
    rows = super_sql("SELECT folder_id, chain FROM tfai_drive_root WHERE company_id = %s AND role = %s "
                     "AND valid_to IS NULL", [str(cid), role])
    return rows[0] if rows else None


def inbox_file(inbox, data, media="text/csv"):
    return DRIVE.add_file(h2.fid("in"), inbox, data, media)


def decide_paths(**paths):
    """Test databases only: a superuser-recorded decision with some paths changed (record_test_compliance restores)."""
    all_paths = {p: paths.get(p, "PERMITTED") for p in ("AI_DRIVE_CONNECTOR", "OPERATOR_COPY", "VERIFIER",
                                                         "EXPORT_WRITER", "DATABASE_RETENTION", "INDEPENDENT_BACKUP",
                                                         "DISCONNECTION_HANDLING", "AGENT_INTAKE")}
    with psycopg.connect(super_dsn(), autocommit=True) as conn:
        conn.execute("INSERT INTO tfai_compliance_event (kind, decided_by_id, paths, google_account, cloud_project_ids, "
                     "reason) SELECT 'DECIDE', min(id), %s::jsonb, %s, %s::jsonb, 'synthetic P1 decision' "
                     "FROM auth_user", [json.dumps(all_paths), TEST_DRIVE_ACCOUNT, json.dumps(TEST_PROJECTS)])


# ---------------------------------------------------------------- H-02 PROCESSED root
def test_the_writer_creates_and_the_verifier_registers_the_processed_root(fx):
    cid, inbox, folder = company(fx)
    folder_id, chain = root(cid, "PROCESSED")
    assert chain == [h2.MY_DRIVE] and folder_id in fx["w"].created
    assert DRIVE.nodes[folder_id]["name"] == f"TFAI-Processed-{cid}"
    calls = len(DRIVE.calls)
    with pytest.raises(custody.CustodyError, match="E-PROCESSED-ROOT-EXISTS"):
        custody.processed_root_init(fx["db"], DRIVE, fx["w"], cid, "op")
    assert len(DRIVE.calls) == calls  # refused before any Google access
    assert super_sql("SELECT count(*) FROM tfai_drive_root WHERE company_id = %s AND role = 'PROCESSED'",
                     [str(cid)])[0][0] == 1


# ---------------------------------------------------------------- H-02 Operator copy
def test_an_operator_copy_becomes_a_verified_source_through_the_unchanged_candidate_and_verifier(fx):
    cid, inbox, folder = company(fx)
    o = fx["u"]["OWNER"]
    data = f"date,description,amount\n2026-04-02,Synthetic copy {uuid.uuid4().hex},-5.00\n".encode()
    src = inbox_file(inbox, data)
    res = custody.drive_copy(fx["db"], DRIVE, fx["w"], cid, src)
    copy = res["copy_file_id"]
    assert res["inbox_file_id"] == src and copy in fx["w"].created
    assert DRIVE.nodes[copy]["parents"] == [folder] and DRIVE.data[copy] == data
    assert DRIVE.nodes[src]["parents"] == [inbox]  # the INBOX original is untouched
    batch = str(uuid.uuid4())
    assert call(o, "source_batch_open", company_id=str(cid), batch_id=batch)["ok"]
    r = call(o, "source_candidate", company_id=str(cid), batch_id=batch, inbox_file_id=src, copy_file_id=copy,
             name="copy.csv", media_type="text/csv")
    assert r["ok"], r
    out = custody.verify_batch(fx["db"], DRIVE, batch, o.email, BUDGET)
    assert out[0]["integrity"] == "VERIFIED"


def test_the_operator_copy_refuses_what_is_not_a_stable_inbox_file(fx):
    cid, inbox, folder = company(fx)
    db, w = fx["db"], fx["w"]
    outside = DRIVE.add_file(h2.fid("out"), DRIVE.add_folder(h2.fid("elsewhere"), h2.MY_DRIVE), b"a,b\n1,2\n", "text/csv")
    with pytest.raises(custody.CustodyError, match="E-COPY-SOURCE: the file is not under"):
        custody.drive_copy(db, DRIVE, w, cid, outside)
    in_processed = DRIVE.add_file(h2.fid("pr"), folder, b"a,b\n1,2\n", "text/csv")
    with pytest.raises(custody.CustodyError, match="E-COPY-SOURCE: the file is not under"):
        custody.drive_copy(db, DRIVE, w, cid, in_processed)
    image = inbox_file(inbox, b"\x89PNG synthetic", media="image/png")
    with pytest.raises(custody.CustodyError, match="E-COPY-MEDIA"):
        custody.drive_copy(db, DRIVE, w, cid, image)
    trashed = inbox_file(inbox, b"a,b\n1,2\n")
    DRIVE.trash(trashed)
    with pytest.raises(custody.CustodyError, match="E-COPY-SOURCE: trashed"):
        custody.drive_copy(db, DRIVE, w, cid, trashed)
    moving = inbox_file(inbox, b"a,b\n1,2\n")
    DRIVE.on_download[moving] = lambda d: d.set_content(moving, b"a,b\n1,3\n")
    uploads = w.uploads
    with pytest.raises(custody.CustodyError, match="E-COPY-SOURCE: the file changed"):
        custody.drive_copy(db, DRIVE, w, cid, moving)
    assert w.uploads == uploads  # nothing was written
    other, other_inbox, _ = company(fx, processed=False)
    with pytest.raises(custody.CustodyError, match="E-ROOT-MISSING"):
        custody.drive_copy(db, DRIVE, w, other, inbox_file(other_inbox, b"a,b\n1,2\n"))
    good = inbox_file(inbox, b"a,b\n1,2\n")
    w.revoked = True
    try:
        with pytest.raises(custody.CustodyError, match="E-COPY-WRITER-ACCESS"):
            custody.drive_copy(db, DRIVE, w, cid, good)
    finally:
        w.revoked = False


def test_the_operator_copy_path_must_be_permitted(fx):
    cid, inbox, folder = company(fx)
    other, _, _ = company(fx, processed=False)
    src = inbox_file(inbox, b"a,b\n1,2\n")
    try:
        decide_paths(OPERATOR_COPY="NOT_USED")
        calls = len(DRIVE.calls)
        with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-PATH"):
            custody.drive_copy(fx["db"], DRIVE, fx["w"], cid, src)
        with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-PATH"):
            custody.processed_root_init(fx["db"], DRIVE, fx["w"], other, "op")
        assert len(DRIVE.calls) == calls  # refused before any Google access
        # the database refuses too, whatever the client does
        with pytest.raises(psycopg.Error, match="E-COMPLIANCE"):
            with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
                conn.execute("SELECT tfai_op_processed_root_prepare(%s::jsonb)", [json.dumps({"company_id": str(other)})])
        assert root(other, "PROCESSED") is None
    finally:
        record_test_compliance(super_dsn())


def test_the_operator_copy_commands(fx, monkeypatch):
    from sources.management import _custody_cli as cli

    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", DRIVE.account)
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: DRIVE)
    monkeypatch.setattr(cli, "writer_client", lambda *a, **k: fx["w"])
    monkeypatch.setattr(cli, "operator_db", lambda: fx["db"])
    cid, inbox, _ = company(fx, processed=False)
    out = io.StringIO()
    call_command("tfai_processed_root_init", "--company", str(cid), stdout=out)
    assert out.getvalue().startswith("PROCESSED_ROOT_REGISTERED")
    a, b = inbox_file(inbox, b"a,b\n1,2\n"), inbox_file(inbox, b"Synthetic memo\n", media="text/plain")
    out = io.StringIO()
    call_command("tfai_drive_copy", "--company", str(cid), "--inbox-file-id", a, "--inbox-file-id", b, stdout=out)
    lines = [json.loads(x.split(" ", 1)[1]) for x in out.getvalue().splitlines() if x.startswith("COPIED ")]
    assert [x["inbox_file_id"] for x in lines] == [a, b] and all(x["copy_file_id"] in fx["w"].created for x in lines)
    monkeypatch.setattr(cli, "writer_client", lambda *a, **k: FakeWriter(DRIVE, account="someone@synthetic.invalid"))
    with pytest.raises(CommandError, match="E-DRIVE-ACCOUNT"):
        call_command("tfai_drive_copy", "--company", str(cid), "--inbox-file-id", a)
