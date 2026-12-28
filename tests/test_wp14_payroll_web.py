"""WP-14, K2: the employees' numbers and the Payroll pages through the Worker (FU-40 to FU-46; TFAI-DEC-R1B-002).

Runs worker/test/payroll.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance, with a web
session of the Owner. Then checks what the forms left in K3 and that the ciphertext in the database is the only trace of the
number. Synthetic data only; the number is a fictitious one."""
import hashlib
import json
import os
import re
import secrets
from datetime import datetime, timezone

import psycopg
import pytest

from .h2 import fid
from .test_wp02_intake import PDF, T0, company
from .test_wp12_desk import make, year
from .test_wp14_payroll import clock, drop, home
from .test_worker import _uri, run_node

NODE_TESTS = 12


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("wp14-web")
    w = make(tmp, "wp14w")
    inst = w["inst"]
    clock(w, T0)
    co = w["cos"]["A"] = company(inst, "A")
    co["home"] = fid("homeA")
    home(w, co)
    year(w, co, 2026)  # June 2026 to May 2027
    clock(w, datetime(2027, 1, 18, 15, 0, tzinfo=timezone.utc))
    drop(w, co, b"%PDF-1.4 signed and scanned", "signed scan.pdf", media=PDF)
    binding = json.loads(inst.web_session(co["owner"])["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(co["owner"])), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": co["cid"], "out": str(tmp / "page.html"),
               "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {"inst": inst, "co": co, "env": dict(os.environ, TFAI_WP14_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("PAY-001")
@pytest.mark.req("PAY-002")
@pytest.mark.req("PAY-003")
@pytest.mark.req("PAY-004")
@pytest.mark.req("PAY-006")
def test_the_payroll_pages_from_the_employee_to_the_final_pay_slip(web):
    out = run_node(web["env"], "test/payroll.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-4000:]
    inst, cid = web["inst"], web["co"]["cid"]
    [(cipher, last3)] = inst.sql("SELECT sin_cipher, sin_last3 FROM tfai_employee WHERE company_id = %s", [cid])
    assert re.fullmatch(r"v1\.[\w-]{16}\.[\w-]{34}", cipher) and last3 == "286"
    assert inst.sql("SELECT count(*) FROM tfai_pay_line WHERE company_id = %s AND state = 'FINAL'", [cid]) == [(1,)]
    actions = {a for a, in inst.sql("SELECT DISTINCT action FROM tfai_audit_event WHERE company_id = %s AND actor_user_id IS NOT NULL", [cid])}
    assert {"EMPLOYEE_RECORDED", "EMPLOYEE_SIN_SET", "PAY_PERIOD_OPENED", "TIMESHEET_ACCEPTED", "PAYROLL_RATES_CONFIRMED", "PAYROLL_CALCULATED",
            "PAYSLIP_RETURNED", "PAY_PERIOD_REOPENED", "PAY_RUN_APPROVED", "TIMESHEET_SUBMITTED", "TIMESHEET_PAPER_CONFIRMED", "PAYROLL_SETTING_CHANGED"} <= actions, actions
    # the number is nowhere in the database: every table, every row
    for table, in inst.sql("SELECT format('%I.%I', schemaname, tablename) FROM pg_tables WHERE schemaname IN ('public', 'tfai_bk')"):
        assert inst.sql(f"SELECT count(*) FROM {table} t WHERE t::text ~ '046.?454.?286'") == [(0,)], table
