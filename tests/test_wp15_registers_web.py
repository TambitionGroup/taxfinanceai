"""WP-15, K2: the Registers page through the Worker (FU-64 to FU-72; TFAI-DEC-R1B-002).

Runs worker/test/registers.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the company
of test_wp15_registers.py and a web session of the Owner. Then checks what the forms left in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets

import psycopg
import pytest

from .test_worker import _uri, run_node
from .test_wp15_registers import half_year

NODE_TESTS = 10


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    w = half_year(tmp_path_factory, "regweb")
    inst, bk = w["inst"], w["bk"]
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    slip = inst.sql("SELECT id::text FROM tfai_source_record WHERE company_id = %s AND original_filename = 'T3 unread.pdf'", [bk.cid])[0][0]
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "out": str(tmp_path_factory.mktemp("wp15-web") / "page.html"), "slip": slip, "bill": w["laptop_bill"], "desk": w["desk"],
               "fields": [list(x) for x in inst.sql("SELECT field, spec FROM tfai_register_fields()")],
               "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "slip": slip, "env": dict(os.environ, TFAI_WP15_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("SHL-002")
@pytest.mark.req("SHL-005")
@pytest.mark.req("FA-001")
@pytest.mark.req("INV-008")
def test_the_page_records_answers_changes_and_orders_the_reports(web):
    out = run_node(web["env"], "test/registers.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = web["inst"], web["bk"].cid

    def last(kind, name):
        return inst.sql("SELECT content, source_id::text, reason, state FROM tfai_register_entry WHERE company_id = %s AND kind = %s AND content ->> 'name' = %s ORDER BY id DESC LIMIT 1", [cid, kind, name])[0]

    slip = inst.sql("SELECT content, source_id::text FROM tfai_register_entry WHERE company_id = %s AND kind = 'SLIP' ORDER BY id DESC LIMIT 1", [cid])[0]
    assert slip == ({"type": "T3", "issuer": "Summit Fund", "tax_year": 2025, "currency": "CAD", "boxes": {"21": 1250, "42": -300}}, web["slip"])
    laptop = last("ASSET", "Maple laptop")
    assert laptop[1] == web["laptop_bill"] and (laptop[0]["cost"], laptop[0]["acquired"], laptop[0]["supplier"]) == (100000, "2026-05-02", "Maple Computers")
    assert last("ASSET", "Desk")[2:] == ("Entered twice", "WITHDRAWN")
    assert inst.sql("SELECT count(*) FROM tfai_register_entry WHERE company_id = %s AND kind = 'PAYEE'", [cid])[0][0] == 1
    assert inst.sql("SELECT count(DISTINCT report) FROM tfai_output WHERE company_id = %s AND state = 'REQUESTED' AND fiscal_year = 2026", [cid])[0][0] >= 13
