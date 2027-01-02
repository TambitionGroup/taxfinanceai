"""DEV-06E MCP Worker (docs/design/TFAI_Worker_Design.md): runs the Worker's Node test suite against this
session's PostgreSQL 17 test database, as tfai_app, with synthetic accounts created here. KV and Google are faked
inside the Node tests; any other outbound request fails them. H-2 §12: the Worker has no R2 and no upload path."""
import hashlib
import json
import os
import secrets
import shutil
import subprocess
import uuid
from pathlib import Path

import psycopg
import pytest

from .conftest import app_dsn, migrator_dsn, super_dsn
from .fixtures import add_member, make_user
from .mcp import ok, settle
from .test_b03_membership import create_self, grant
from .test_b05_banking import BANK_MAP
from .test_b06_proposals import event
from .test_wp01_settings import TAX_NONE, account, fiscal, profile

WORKER = Path(__file__).resolve().parent.parent / "worker"


def _uri(dsn):
    if dsn.startswith("postgres"):
        return dsn
    parts = dict(p.split("=", 1) for p in dsn.split())
    return f"postgresql://{parts['user']}:{parts['password']}@{parts['host']}:{parts['port']}/{parts['dbname']}"


@pytest.fixture(scope="module")
def node_env(tmp_path_factory, bootstrapped):
    assert shutil.which("node"), "node 22 is required for the Worker tests"
    assert (WORKER / "node_modules").is_dir(), "run `npm ci` in worker/ first (ops/run_tests.sh does)"
    tmp = tmp_path_factory.mktemp("fx_worker")
    u = {k: make_user(k, tmp) for k in ("OWNER-WK", "STRANGER-WK", "REVOKE-WK", "UNBOUND-WK", "USER-WK")}
    grant(u["OWNER-WK"], "COMPANY_CREATE")
    a = create_self(u["OWNER-WK"], "CO-WK Worker Synthetic")
    proposals = pending_proposals(u, a)
    fixture = {"owner_email": u["OWNER-WK"].email, "owner_user_id": str(u["OWNER-WK"].pk), "company_id": str(a),
               "other_company_id": str(uuid.uuid4()), "stranger_email": u["STRANGER-WK"].email,
               "revoke_email": u["REVOKE-WK"].email, "unbound_email": u["UNBOUND-WK"].email}
    for k in ("owner", "stranger", "revoke"):
        fixture[f"{k}_sub"] = sub = f"google-{k}-{secrets.token_hex(8)}"
        # H-2 §9 H-05: the Owner binds each Google subject (tfai_identity_bind); sign-in never binds by e-mail
        bind_identity(fixture[f"{k}_email"], sub)
    fixture["proposals"] = proposals
    fixture["binding"] = binding()
    fixture["bank_map"] = BANK_MAP
    fixture["settings_content"] = {"profile": profile(), "tax": dict(TAX_NONE), "fiscal": fiscal(),
                                   "accounts": [account(None, alias="Chequing two")]}
    env = dict(os.environ, TFAI_WORKER_FIXTURE=json.dumps(fixture), TFAI_WORKER_TEST_DSN=_uri(app_dsn()),
               TFAI_WORKER_SUPER_DSN=_uri(super_dsn()))
    return env


def pending_proposals(u, a):
    """H-2 §13: two proposals of the Owner's company waiting for approval (prepared by a USER member); the
    memo of the first holds markup, which the web approval page must show as text."""
    add_member(a, u["USER-WK"])
    settle(u["OWNER-WK"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = settle(u["USER-WK"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    mapping = ok(u["USER-WK"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    fx = {"u": {"USER-A": u["USER-WK"], "OWNER-A": u["OWNER-WK"]}, "A": a, "acct": acct, "map": mapping, "n": [0]}
    out = []
    for memo in ('<b>Synthetic</b> chair & "desk"', "Synthetic lamp"):
        ev, _ = event(fx)
        p = ok(u["USER-WK"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
               content={"entry_date": "2026-03-15", "memo": memo, "lines": [
                   {"account": "6200 Office", "side": "DEBIT", "amount": "120.00", "currency": "CAD"},
                   {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]})
        p = ok(u["USER-WK"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
        assert p["valid"], p["problems"]
        p = ok(u["USER-WK"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
        assert p["status"] == "PENDING_APPROVAL", p
        out.append(p["proposal_id"])
    return out


def bind_identity(email, sub):
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
        conn.execute("SELECT tfai_op_identity_bind(%s::jsonb)", [json.dumps({
            "email": email, "subject_sha256": hashlib.sha256(sub.encode()).hexdigest(), "bound_by": "operator"})])


def binding():
    with psycopg.connect(migrator_dsn(), autocommit=True) as conn:
        return conn.execute("SELECT tfai_op_instance_binding()").fetchone()[0]


def run_node(env, *files):
    res = subprocess.run(["node", "--import", "./test/register.mjs", "--test", "--test-reporter=spec", *files],
                         cwd=WORKER, env=env, capture_output=True, text=True, timeout=240)
    # what failed and why stands under "failing tests"; the page texts in it can be long
    left = res.stdout.find("No Chinese entry")  # printed by test/chinese.mjs when every test passed and a text has no Chinese
    assert res.returncode == 0, res.stdout[res.stdout.rfind("failing tests:"):][:16000] + (res.stdout[left:][:6000] if left >= 0 else "") + res.stderr[-3000:]
    return res.stdout


@pytest.mark.tid("T01-01", "T02-08")
def test_worker_signin_mcp_tools_and_candidates(node_env):
    out = run_node(node_env, "test/worker.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 41" in out, out[-2000:]


def test_worker_reads_lists_and_objects_sent_as_text(node_env):
    """UL-023 (first real use): an AI host sends a list or an object as JSON text when no type is published."""
    out = run_node(node_env, "test/tool_inputs.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 5" in out, out[-2000:]


@pytest.mark.req("AI-033")
def test_a_host_is_told_the_current_instructions_when_it_connects(node_env):
    out = run_node(node_env, "test/mcp_instructions.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 3" in out, out[-2000:]


@pytest.mark.tid("T05-09")
def test_worker_static_rules(node_env):
    out = run_node(node_env, "test/static.test.mjs")
    assert "ℹ fail 0" in out, out[-2000:]


def test_the_look_of_the_web_views_is_readable(node_env):
    """OD-082, OD-083: contrast of every text colour of every look, own-origin assets only, an icon beside each menu word"""
    out = run_node(node_env, "test/look.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 8" in out, out[-2000:]


def test_the_home_page_and_the_settings_check(node_env):
    """OD-078, UL-031: one company on one screen; every message of the Settings form at its field"""
    out = run_node(node_env, "test/home_view.test.mjs", "test/settings_check.test.mjs", "test/page_reads.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 24" in out, out[-2000:]


def test_the_two_languages_of_the_web_views(node_env):
    """OD-072, OD-077, OD-110: English or Chinese, never mixed; every form message and every character has its Chinese"""
    out = run_node(node_env, "test/lang.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 21" in out, out[-2000:]


def test_no_text_of_the_pages_is_a_word_of_trial_or_construction(node_env):
    """R-036: the register of the texts holds none of the forbidden words, in either language"""
    out = run_node(node_env, "test/wording.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 1" in out, out[-2000:]


def test_what_a_person_may_not_do_is_grey_and_a_further_company_is_added(node_env):
    """R-010, R-011, R-016, R-044, R-201, R-202: the buttons of an owner, an added CPA, a client and a suspended account; the mark of the company for tests"""
    out = run_node(node_env, "test/rights.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 7" in out, out[-2000:]


def test_a_refused_form_keeps_what_was_typed_and_says_beside_the_field_what_is_wrong(node_env):
    """R-289: every form of every page, refused for each of its fields; a sentence for every rule on a field"""
    out = run_node(node_env, "test/fields.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 6" in out, out[-4000:]


def test_the_scripts_of_the_fields_and_of_the_upload_in_a_real_browser(node_env):
    """R-289, F-446: which fields a button needs, a second press, a lost answer of the upload"""
    out = run_node(node_env, "test/browser_rules.test.mjs")
    assert "ℹ fail 0" in out and "ℹ cancelled 0" in out and "ℹ pass 5" in out, out[-4000:]
