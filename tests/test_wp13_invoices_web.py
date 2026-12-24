"""WP-13, K2: the Invoices page through the Worker (FU-47 to FU-50; TFAI-DEC-R1B-002).

Runs worker/test/invoices.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the
year of invoices of test_wp13_invoices.py and a web session of the Owner. Then checks what the forms left in K3. Synthetic
data only."""
import hashlib
import json
import os
import secrets

import psycopg
import pytest

from .test_worker import _uri, run_node
from .test_wp13_invoices import year_of_invoices

NODE_TESTS = 6


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    w = year_of_invoices(tmp_path_factory, "invw")
    inst, bk = w["inst"], w["bk"]
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "out": str(tmp_path_factory.mktemp("wp13-web") / "page.html"),
               "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_WP13_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("AP-010")
@pytest.mark.req("AP-011")
@pytest.mark.req("AP-012")
@pytest.mark.req("AR-010")
def test_the_invoices_page_from_the_first_check_to_the_correction(web):
    out = run_node(web["env"], "test/invoices.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = web["inst"], web["bk"].cid
    asked = inst.sql("SELECT question, answer, count(*) FROM tfai_invoice_answer WHERE company_id = %s GROUP BY 1, 2 ORDER BY 1, 2", [cid])
    assert asked == [("COST", "MIXED", 1), ("FINDING", "ACCEPT", 2), ("INSTRUCTION", "INSTRUCTED", 1), ("KIND", "ASSET", 1), ("NO_INVOICE", "YES", 1), ("REGISTRY", "REGISTERED", 1)]
    assert inst.sql("SELECT roles ->> '5900' FROM tfai_invoice_setting WHERE company_id = %s ORDER BY version_no DESC LIMIT 1", [cid]) == [("COST",)]
