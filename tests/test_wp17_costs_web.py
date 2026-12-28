"""WP-17, K2: the page Office and vehicle through the Worker (FU-51 to FU-54; TFAI-DEC-R1B-002).

Runs worker/test/costs.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the year
of home and vehicle costs of test_wp17_costs.py and a web session of the Owner. Then checks what the forms left in K3.
Synthetic data only."""
import hashlib
import json
import os
import secrets

import psycopg
import pytest

from .test_worker import _uri, run_node
from .test_wp17_costs import TRIPS, put_report, rented_home, triplog

NODE_TESTS = 9


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    w = rented_home(tmp_path_factory, "costw")
    inst, bk = w["inst"], w["bk"]
    put_report(w, triplog(TRIPS).replace("Mileage (km)", "Mileage"), "trips.csv")  # the unit is not said
    receipt = inst.register(bk.usr, bk.cid, b"%PDF-1.4 a synthetic gas bill", "gas march.pdf", "application/pdf")
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "receipt": receipt, "out": str(tmp_path_factory.mktemp("wp17-web") / "page.html"),
               "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_WP17_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("OFC-001")
@pytest.mark.req("OFC-004")
@pytest.mark.req("VEH-001")
@pytest.mark.req("VEH-003")
@pytest.mark.req("VEH-007")
def test_the_page_from_the_empty_year_to_the_monthly_entry(web):
    out = run_node(web["env"], "test/costs.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    inst, cid = web["inst"], web["bk"].cid
    kept = inst.sql("SELECT kind, content ->> 'share', content -> 'rent' ->> 'amount_minor', content -> 'opening_km' FROM tfai_cost_setting WHERE company_id = %s ORDER BY id", [cid])
    assert kept == [("OFFICE", "27.5", None, None), ("OFFICE", "27.5", "200000", None), ("VEHICLE", None, None, {})]
    assert inst.sql("SELECT basis, state FROM tfai_mileage_report WHERE company_id = %s ORDER BY id", [cid])[-1] == ("USER", "READY")
    assert inst.sql("SELECT count(*) FROM tfai_ledger_change_request WHERE company_id = %s", [cid])[0][0] >= 6
