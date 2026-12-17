"""WP-01 company settings rendition (FSD 1.0 FU-28, FU-4; OPS-014), against the synthetic Drive of
tests/fake_drive.py: the Owner-run writer (drive.file) uploads the rendition text of the accepted settings version and
Drive converts it to a Google Doc; the read-only verifier observes it; K3 records it with the version number. The Doc
is never read back. Synthetic data only; no network."""
import re
import uuid
from pathlib import Path

import psycopg
import pytest

from sources import custody

from . import h2
from .conftest import migrator_dsn, super_sql
from .fake_drive import FakeWriter
from .fixtures import make_user
from .mcp import ok
from .test_b03_membership import create_self, grant
from .test_wp01_settings import confirm, full, submitted

ROOT = Path(__file__).resolve().parent.parent
DRIVE = h2.MAIN.fake
GOOGLE_DOC = "application/vnd.google-apps.document"


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_wp01_rendition")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    conn = psycopg.connect(migrator_dsn(), autocommit=True)
    yield {"u": u, "db": custody.OperatorDB(conn), "w": FakeWriter(DRIVE)}
    conn.close()


def company(fx):
    cid = create_self(fx["u"]["OWNER-A"], f"CO-R {uuid.uuid4().hex[:6]} Rendition Synthetic")
    h2.roots(cid)
    custody.export_root_init(fx["db"], DRIVE, fx["w"], cid, "operator@synthetic.invalid")
    return cid


def render(fx, cid):
    return custody.settings_render(fx["db"], DRIVE, fx["w"], cid)


def exports_root(cid):
    return super_sql("SELECT folder_id FROM tfai_drive_root WHERE company_id = %s AND role = 'EXPORTS' "
                     "AND valid_to IS NULL", [str(cid)])[0][0]


def k3_text(cid, version_no):
    return super_sql("SELECT public.tfai_settings_rendition_text(v) FROM tfai_settings_version v "
                     "WHERE company_id = %s AND version_no = %s", [cid, version_no])[0][0]


def renditions(cid):
    return super_sql("SELECT version_no, doc_id, mime_type FROM tfai_settings_rendition WHERE company_id = %s "
                     "ORDER BY version_no", [cid])


@pytest.mark.req("OPS-014")
def test_an_accepted_version_becomes_a_google_doc_with_the_same_values_and_its_version_number(fx):
    o = fx["u"]["OWNER-A"]
    cid = company(fx)
    c = full(fx, cid)
    v = submitted(o, cid, c)
    # negative: the first version is pending; a pending, unconfirmed version produces no rendition
    uploads = fx["w"].uploads
    with pytest.raises(custody.CustodyError, match="E-SETTINGS-NONE"):
        render(fx, cid)
    assert fx["w"].uploads == uploads and renditions(cid) == []
    confirm(o, cid, v)  # the same confirmation the Settings web view makes
    res = render(fx, cid)
    assert res["written"] is True and res["version_no"] == 1
    doc = DRIVE.nodes[res["doc_id"]]
    assert doc["mimeType"] == GOOGLE_DOC and doc["parents"] == [exports_root(cid)]
    assert fx["w"].media == "text/plain; charset=utf-8"  # uploaded as text, converted by Drive; never .md or .yaml
    assert not re.search(r"\.(md|ya?ml)$", doc.get("name", ""), re.I)
    text = DRIVE.data[res["doc_id"]].decode("utf-8")
    assert text == k3_text(cid, 1)
    acc = ok(o, "settings_get", company_id=cid)["accepted"]
    assert "Settings version: 1," in text and f"Content SHA-256: {acc['content_sha256']}" in text
    # every value of the accepted content, with its field rule
    for path, rule, shown in super_sql(
            "SELECT f.path, public.tfai_settings_rule(f.path), public.tfai_settings_rendition_value(f.value) "
            "FROM tfai_settings_version v, public.tfai_settings_flat(v.content) f "
            "WHERE v.company_id = %s AND v.version_no = 1", [cid]):
        assert f"({rule}): {shown}" in text, (path, shown)
    for value in (c["profile"]["F-010"], c["profile"]["F-013"], c["tax"]["F-037"], "2025-01-01", "FINALIZED"):
        assert value in text
    assert renditions(cid) == [(1, res["doc_id"], GOOGLE_DOC)]
    assert super_sql("SELECT actor_kind, detail->>'version_no' FROM tfai_audit_event WHERE company_id = %s "
                     "AND action = 'SETTINGS_RENDITION_WRITTEN'", [cid]) == [("OPERATOR", "1")]
    # a second run leaves the rendered version alone
    uploads = fx["w"].uploads
    again = render(fx, cid)
    assert (again["written"], again["doc_id"]) == (False, res["doc_id"]) and fx["w"].uploads == uploads


@pytest.mark.req("OPS-014")
def test_a_pending_version_gives_no_rendition_and_a_hand_edit_changes_nothing(fx):
    o = fx["u"]["OWNER-A"]
    cid = company(fx)
    c = full(fx, cid)
    confirm(o, cid, submitted(o, cid, c))
    first = render(fx, cid)
    # a material change waits for confirmation: the render command still writes only the accepted version
    pend = submitted(o, cid, dict(c, profile=dict(c["profile"], **{"F-010": "Synthetic Renamed Ltd"})))
    assert pend["state"] == "PENDING_CONFIRMATION"
    uploads = fx["w"].uploads
    res = render(fx, cid)
    assert (res["written"], res["version_no"]) == (False, 1) and fx["w"].uploads == uploads
    assert [r[0] for r in renditions(cid)] == [1]
    # a hand edit of the Doc in Drive: K3 is unchanged and nothing reads the Doc back
    before = ok(o, "settings_get", company_id=cid)
    DRIVE.set_content(first["doc_id"], b"Legal name (F-010): Edited By Hand Ltd\n")
    calls = len(DRIVE.calls)
    render(fx, cid)
    assert ok(o, "settings_get", company_id=cid) == before
    assert not any(c[1] == first["doc_id"] for c in DRIVE.calls[calls:] if c[0] == "download")
    # once confirmed, the new version gets its own Doc; the earlier Doc stays as it is
    confirm(o, cid, pend)
    second = render(fx, cid)
    assert second["written"] is True and second["version_no"] == 2 and second["doc_id"] != first["doc_id"]
    assert "Settings version: 2," in DRIVE.data[second["doc_id"]].decode("utf-8")
    assert "Synthetic Renamed Ltd" in DRIVE.data[second["doc_id"]].decode("utf-8")
    assert not DRIVE.nodes[first["doc_id"]]["trashed"] and [r[0] for r in renditions(cid)] == [1, 2]


@pytest.mark.req("OPS-014")
def test_k3_records_only_a_google_doc_of_the_exact_text_of_a_confirmed_version(fx):
    o = fx["u"]["OWNER-A"]
    cid = company(fx)
    c = full(fx, cid)
    confirm(o, cid, submitted(o, cid, c))
    pend = submitted(o, cid, dict(c, profile=dict(c["profile"], **{"F-010": "Synthetic Pending Ltd"})))
    due = fx["db"].settings_rendition_due({"company_id": str(cid)})
    assert due["version_no"] == 1 and due["text"] == k3_text(cid, 1)
    root = exports_root(cid)
    good = {"company_id": str(cid), "version_no": 1, "text_sha256": due["text_sha256"], "doc_id": h2.fid("doc"),
            "doc_name": due["name"], "observed": {"mime_type": GOOGLE_DOC, "trashed": False, "parents": [root]}}
    cases = (({"text_sha256": "0" * 64}, "E-RENDITION-TEXT"),
             ({"observed": dict(good["observed"], mime_type="text/plain")}, "E-RENDITION-OBSERVED"),
             ({"observed": dict(good["observed"], parents=[h2.fid("elsewhere")])}, "E-RENDITION-OBSERVED"),
             ({"version_no": pend["version_no"]}, "E-SETTINGS-PENDING"))
    with custody.operation(fx["db"], ["EXPORT_WRITER", "VERIFIER"], company_id=cid):
        for over, want in cases:
            with pytest.raises(custody.CustodyError, match=want):
                fx["db"].settings_rendition_commit(dict(good, **over))
    # outside a bound Operator operation nothing is recorded (H-2 compliance binding)
    with pytest.raises(custody.CustodyError, match="E-COMPLIANCE-UNBOUND"):
        fx["db"].settings_rendition_commit(good)
    assert renditions(cid) == []
    # the runtime cannot record a rendition
    assert super_sql("SELECT has_table_privilege('tfai_app', 'tfai_settings_rendition', 'INSERT')")[0][0] is False


@pytest.mark.req("OPS-014")
def test_no_settings_yaml_is_read_and_no_code_reads_a_rendition_back():
    """OPS-014 (4) and the FU-4 negative: the YAML settings import is gone (there is no reader of a settings file in
    Drive) and the rendition Doc ids are only written, never passed to a download."""
    runtime = [p for base in ("sources", "proposals", "api", "operations", "tenancy", "worker/src")
               for p in (ROOT / base).rglob("*") if p.suffix in (".py", ".js", ".sql") and "migrations" not in p.parts]
    for path in runtime:
        text = path.read_text(encoding="utf-8")
        assert not re.search(r"tfai-company\.ya?ml|00-Settings/|import yaml|\.ya?ml['\"]", text), path
    src = (ROOT / "sources" / "custody.py").read_text(encoding="utf-8")
    body = src[src.index("def settings_render("):]
    assert "download" not in body and "doc_id" in body
