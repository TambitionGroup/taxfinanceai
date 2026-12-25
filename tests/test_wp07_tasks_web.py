"""WP-07, K2: the page AI tasks through the Worker (FU-6, FU-12, FU-22, FU-23; TFAI-DEC-R1B-002).

Runs worker/test/tasks.test.mjs: the Worker unchanged in Node as tfai_app against an isolated synthetic instance with the tasks of two
hosts and a web session of the Owner. Then checks what the forms left in K3. Synthetic data only."""
import hashlib
import json
import os
import secrets

import psycopg
import pytest

from .b19_world import Books
from .test_wp05_match import world
from .test_wp07_handoff import NOTES, SKILLS, Host, expire, web
from .test_worker import _uri, run_node

NODE_TESTS = 8


@pytest.fixture(scope="module")
def page(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "tasksweb")
    bk = Books(inst, "TA")
    w = {"inst": inst, "A": bk, "B": Books(inst, "TB", owner=bk.owner)}
    bk.approved("2026-04-30")
    a, b = Host(w, "Claude"), Host(w, "ChatGPT")
    assert web(w, "skill_release_activate")["ok"]
    make = lambda purpose, **p: a.start(a("task_create", purpose=purpose, skill_key="RECONCILE_MONTH_V1", **p))
    ask = make("Reconcile April")
    ask = a("task_checkpoint", task_id=ask["task_id"], task_version=ask["task_version"], checkpoint=NOTES, state="WAITING_OPERATOR", question="Which month first?")
    lost = make("Look at the ledger export")
    a("task_operation", task_id=lost["task_id"], task_version=lost["task_version"], key="upload-0001", what="Put the export into the ledger folder")
    a("task_operation", task_id=lost["task_id"], key="upload-0001", state="UNKNOWN", result="The connection broke")
    lost = b("task_switch_provider", task_id=lost["task_id"], task_version=lost["task_version"], host_label="ChatGPT")
    late = make("Reconcile March")
    expire(w, late)
    draft = b("skill_draft", template_key="PAYROLL_RUN_V1", instructions="Work through the pay period in this order. Ask first.", budget={"calls": 50})
    a("requirement_add", words="short", understanding="Answer in three lines.", effect="AT_ONCE", for_all_companies=True)
    a("requirement_add", words="bank first", understanding="Work the bank account before the cards.", effect="AT_ONCE")
    binding = json.loads(inst.web_session(bk.owner)["binding"])
    token = secrets.token_urlsafe(32)

    def sha(text):
        return hashlib.sha256(text.encode()).hexdigest()

    with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
        s = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)", [json.dumps(binding), sha(inst.web_subject(bk.owner)), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
    assert s["ok"], s
    fixture = {"dsn": _uri(inst.app_dsn()), "token": token, "a": bk.cid, "b": w["B"].cid, "ask": ask["task_id"], "lost": lost["task_id"], "late": late["task_id"], "draft": draft["skill_version_id"],
               "out": str(tmp_path_factory.mktemp("wp07-web")), "binding": {**binding, "schema_head": binding["schema_head_min"]}}
    return {**w, **fixture, "env": dict(os.environ, TFAI_WP07_FIXTURE=json.dumps(fixture))}


@pytest.mark.req("AI-011")
@pytest.mark.req("AI-031")
@pytest.mark.req("SKL-008")
def test_the_page_shows_the_tasks_takes_the_answers_and_puts_packages_into_use(page):
    out = run_node(page["env"], "test/tasks.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and f"ℹ pass {NODE_TESTS}" in out, out[-6000:]
    sql, cid = page["inst"].sql, page["a"]
    assert dict(sql("SELECT id::text, state FROM tfai_work_task WHERE company_id = %s", [cid])) == {page["ask"]: "OPEN", page["lost"]: "CANCELLED", page["late"]: "OPEN"}
    assert sql("SELECT checkpoint -> 'answers' -> 0 ->> 'answer' FROM tfai_work_task WHERE id = %s", [page["ask"]]) == [("April first",)]
    assert sql("SELECT state, evidence FROM tfai_work_operation WHERE task_id = %s", [page["lost"]]) == [("DONE", "The file is in the folder")]
    assert sql("SELECT status FROM tfai_skill_version WHERE id = %s", [page["draft"]]) == [("ACTIVE",)]
    assert sql("SELECT count(*) FROM tfai_skill_version WHERE company_id = %s AND status = 'ACTIVE' AND spec ->> 'kind' = 'HOST'", [page["b"]]) == [(len(SKILLS),)]
