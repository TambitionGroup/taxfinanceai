"""WP-11, K2: the Calendar page, the daily run and the Todoist sync through the Worker (FU-60 to FU-63; TFAI-DEC-R1B-002).

Runs worker/test/calendar.test.mjs: the Worker unchanged in Node as tfai_app and tfai_backup against an isolated synthetic instance,
with an imitation of Todoist. Then checks that the token is nowhere in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets

import psycopg
import pytest

from .test_wp02_intake import at
from .test_wp05_match import world
from .test_wp09a_backup import bk_login
from .test_wp11_calendar import NOW, made, year
from .test_worker import _uri, run_node

NODE_TESTS = 9
TOKEN = "synthetic-todoist-token-0011"


@pytest.fixture(scope="module")
def web(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "calweb")
    at(inst, NOW)
    w = made(inst, "WEB", [year("2025-01-01", "2025-12-31"), year("2026-01-01", "2026-12-31")])
    binding = json.loads(inst.web_session(w["owner"])["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                      [json.dumps(binding), sha(inst.web_subject(w["owner"])), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert r["ok"], r
    fixture = {"dsn": _uri(inst.app_dsn()), "backup": _uri(bk_login(inst)), "token": token, "a": w["cid"],
               "out": str(tmp_path_factory.mktemp("wp11-web") / "page.html"), "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, "env": dict(os.environ, TFAI_WP11_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("TAX-026")
@pytest.mark.req("TAX-028")
def test_the_page_the_daily_run_and_the_sync(web):
    out = run_node(web["env"], "test/calendar.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-9000:]
    inst = web["inst"]
    assert inst.sql("SELECT count(*) FROM tfai_todo_link WHERE company_id = %s AND state NOT IN ('LINKED', 'CLOSED')", [web["cid"]])[0][0] == 0
    # the token is in no table of the database
    with psycopg.connect(inst.super_url(), autocommit=True) as c:
        tables = [r[0] for r in c.execute("SELECT format('%I.%I', schemaname, tablename) FROM pg_tables WHERE schemaname IN ('public', 'tfai_bk')")]
        assert len(tables) > 50
        assert [t for t in tables if c.execute(f"SELECT EXISTS (SELECT 1 FROM {t} x WHERE x::text LIKE %s)", [f"%{TOKEN}%"]).fetchone()[0]] == []
