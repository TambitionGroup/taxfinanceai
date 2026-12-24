"""WP-18, K2: the GST/HST page through the Worker (FU-55 to FU-59; TFAI-DEC-R1B-002).

Runs worker/test/gst.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the two quarters
of test_wp18_gst.py and a web session of the Owner. Then checks what the forms left in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets
from datetime import datetime, timezone

import psycopg
import pytest

from .test_wp02_intake import at
from .test_worker import _uri, run_node
from .test_wp18_gst import two_quarters

NODE_TESTS = 7


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    w = two_quarters(tmp_path_factory, "gstweb")
    inst, bk = w["inst"], w["bk"]
    at(inst, datetime(2026, 8, 20, 15, tzinfo=timezone.utc))
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "out": str(tmp_path_factory.mktemp("wp18-web") / "page.html"),
               "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_WP18_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("TAX-006")
@pytest.mark.req("TAX-009")
@pytest.mark.req("TAX-010")
def test_the_page_from_the_first_draft_to_the_settled_account(web):
    out = run_node(web["env"], "test/gst.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = web["inst"], web["bk"].cid
    kept = inst.sql("SELECT kind, amount_minor FROM tfai_gst_event WHERE company_id = %s ORDER BY id", [cid])
    assert kept[0] == ("FILED", 128440) and ("PAID", 128440) in kept and kept[-1][0] == "VOID", kept
    assert inst.sql("SELECT method, effective_from::text FROM tfai_gst_method WHERE company_id = %s", [cid]) == [("QUICK", "2026-07-01")]
