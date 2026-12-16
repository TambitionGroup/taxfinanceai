"""WP-00 scope guard (FSD 1.0 FU-24; CORE-003, CORE-016; scenario AT-065).

The guard enumerates every catalogue tool, Worker web operation, harness route, scheduled job and Operator command,
and fails on any entry without a declared effect class, with a filing, ledger-posting or payment effect, or with an
external host that is not allowlisted. Meta-tests inject such entries and show the guard fails. The DRAFT marker of
T2-related outputs is checked byte-exact in the database. Synthetic data only."""
import copy
import shutil
import sys
from pathlib import Path

import psycopg
import pytest
from django.urls import get_resolver

from .conftest import super_dsn, super_sql

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import scope_guard as guard  # noqa: E402

MARKER = "DRAFT - prepared for CPA review - not filed"


def harness_routes():
    res = get_resolver()
    names = {p.name for p in res.url_patterns if getattr(p, "name", None)}
    return names | {p.name for r in res.url_patterns for p in getattr(r, "url_patterns", []) if getattr(p, "name", None)}


def tool_rows(conn=None):
    q = "SELECT name, read_only FROM tfai_tool ORDER BY name"
    return conn.execute(q).fetchall() if conn is not None else super_sql(q)


def inventory(root=ROOT, conn=None):
    return guard.collect(root, tool_rows(conn), harness_routes())


def copy_tree(tmp_path):
    """The parts of the repository the guard reads (Worker source and configuration, the Apps Script agent, product
    apps, registry)."""
    ign = shutil.ignore_patterns("__pycache__", "node_modules", "*.pyc")
    for d in ("worker", "agent", "governance", *guard.PRODUCT_APPS):
        shutil.copytree(ROOT / d, tmp_path / d, ignore=ign)
    return tmp_path


# ---------------------------------------------------------------------------------------------- the live guard
@pytest.mark.req("CORE-016", "CORE-003")
def test_every_tool_web_operation_job_and_command_is_classified_and_none_files_posts_or_pays(bootstrapped):
    reg = guard.load_registry()
    assert set(reg["forbidden_effect_classes"]) == {"FILE", "LEDGER_POST", "PAYMENT"}
    inv = inventory()
    assert inv["tools"] and inv["worker_routes"] and inv["harness_routes"] and inv["operator_commands"]
    # the only scheduled jobs are the two time triggers of the K4 backup agent (WP-09a; BDR §4, FU-7, D-07)
    assert set(inv["scheduled_jobs"]) == set(reg["scheduled_jobs"]) == {"agent-trigger:k4/backup.js:tfaiBackupNight", "agent-trigger:k4/backup.js:tfaiBackupContinue"}
    assert {v["effect"] for v in reg["scheduled_jobs"].values()} == {"ADMINISTER"}
    assert super_sql("SELECT count(*) FROM pg_extension WHERE extname IN ('pg_cron', 'pg_timetable')") == [(0,)]
    assert guard.check(inv, reg) == []


# ---------------------------------------------------------------------------------------------- meta-tests
@pytest.mark.req("CORE-016")
def test_an_injected_catalogue_tool_fails_the_guard(bootstrapped):
    with psycopg.connect(super_dsn()) as c:
        c.execute("INSERT INTO tfai_tool (name, fn, needs_company, deny_action, read_only, description) VALUES "
                  "('ledger_entry_post', 'tfai_tool_ledger_entry_post', true, 'DENY_LEDGER_POST', false, "
                  "'Synthetic injected entry: post an entry to the external ledger')")
        problems = guard.check(inventory(conn=c), guard.load_registry())
        c.rollback()
    assert "tools: ledger_entry_post has no declared effect class (unclassified entry)" in problems
    assert super_sql("SELECT count(*) FROM tfai_tool WHERE name = 'ledger_entry_post'") == [(0,)]


@pytest.mark.req("CORE-016")
@pytest.mark.parametrize("effect", ["FILE", "LEDGER_POST", "PAYMENT"])
def test_a_filing_posting_or_payment_effect_fails_the_guard(bootstrapped, effect):
    reg = guard.load_registry()
    reg["tools"]["posting_attest"]["effect"] = effect
    reg["worker_routes"]["/app/decide"]["effect"] = effect
    problems = guard.check(inventory(), reg)
    assert f"tools: posting_attest has the forbidden effect {effect}" in problems
    assert f"worker_routes: /app/decide has the forbidden effect {effect}" in problems


@pytest.mark.req("CORE-016")
def test_an_injected_web_operation_with_a_payment_endpoint_fails_the_guard(bootstrapped, tmp_path):
    root = copy_tree(tmp_path)
    web = root / "worker" / "src" / "web.js"
    web.write_text(web.read_text(encoding="utf-8") + "\n// synthetic injected entry\nexport async function pay(url) {\n"
                   "  if (url.pathname === '/app/pay') return fetch('https://api.stripe.com/v1/payment_intents');\n}\n",
                   encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert "worker_routes: /app/pay has no declared effect class (unclassified entry)" in problems
    assert "source contacts api.stripe.com, which is not on the host allowlist" in problems
    assert "source contacts api.stripe.com, a filing, ledger or payment service" in problems
    assert any(p.startswith("worker hosts in the source") for p in problems)


@pytest.mark.req("CORE-016")
def test_an_injected_scheduled_job_fails_the_guard(bootstrapped, tmp_path):
    root = copy_tree(tmp_path)
    conf = root / "worker" / "wrangler.toml"
    conf.write_text(conf.read_text(encoding="utf-8") + '\n[triggers]\ncrons = ["0 3 * * *"]\n', encoding="utf-8")
    idx = root / "worker" / "src" / "index.js"
    idx.write_text(idx.read_text(encoding="utf-8") + "\n// synthetic injected entry\nexport const job = { async scheduled(e) {} };\n",
                   encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert "scheduled_jobs: cron:0 3 * * * has no declared effect class (unclassified entry)" in problems
    assert "scheduled_jobs: worker-scheduled:index.js has no declared effect class (unclassified entry)" in problems


@pytest.mark.req("CORE-016")
def test_an_injected_agent_trigger_fails_the_guard(bootstrapped, tmp_path):
    root = copy_tree(tmp_path)
    js = root / "agent" / "k4" / "backup.js"
    js.write_text(js.read_text(encoding="utf-8") + "\n// synthetic injected entries\nfunction planted_() {\n"
                  "  ScriptApp.newTrigger('tfaiLedgerPush').timeBased().everyHours(1).create();\n"
                  "  ScriptApp.newTrigger(HANDLER).timeBased().after(1000).create();\n}\n", encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert "scheduled_jobs: agent-trigger:k4/backup.js:tfaiLedgerPush has no declared effect class (unclassified entry)" in problems
    assert "scheduled_jobs: agent-trigger:k4/backup.js:<not a literal> has no declared effect class (unclassified entry)" in problems
    # a registered trigger that the agent no longer creates is stale
    js.write_text(js.read_text(encoding="utf-8").replace("newTrigger('tfaiBackupContinue')", "newTrigger('tfaiBackupLater')"),
                  encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert any(p.startswith("scheduled_jobs: agent-trigger:k4/backup.js:tfaiBackupContinue") for p in problems), problems


@pytest.mark.req("CORE-016")
def test_an_injected_operator_command_that_reaches_a_ledger_host_fails_the_guard(bootstrapped, tmp_path):
    root = copy_tree(tmp_path)
    (root / "operations" / "ledger_push.py").write_text(
        '"""Synthetic injected module."""\nENDPOINT = "https://api.waveapps.com/graphql/public"\n', encoding="utf-8")
    (root / "operations" / "management" / "commands" / "tfai_ledger_push.py").write_text(
        '"""Synthetic injected command."""\nfrom operations import ledger_push  # noqa: F401\n', encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert "operator_commands: tfai_ledger_push has no declared effect class (unclassified entry)" in problems
    assert "source contacts api.waveapps.com, a filing, ledger or payment service" in problems
    # a reviewed command whose imports start to reach a new host fails too
    cmd = root / "operations" / "management" / "commands" / "tfai_backup_verify.py"
    cmd.write_text(cmd.read_text(encoding="utf-8") + "\nfrom operations import ledger_push  # noqa: E402,F401\n",
                   encoding="utf-8")
    problems = guard.check(inventory(root), guard.load_registry(root))
    assert "operator_commands: tfai_backup_verify can reach ['api.waveapps.com'] but declares []" in problems


@pytest.mark.req("CORE-016")
def test_registry_errors_fail_the_guard(bootstrapped):
    inv = inventory()
    base = guard.load_registry()
    reg = copy.deepcopy(base)
    reg["hosts"]["api.stripe.com"] = "synthetic injected host"
    assert "allowlisted host api.stripe.com is a filing, ledger or payment service" in guard.check(inv, reg)
    reg = copy.deepcopy(base)
    reg["tools"]["synthetic_gone_tool"] = {"effect": "READ"}
    assert ("tools: synthetic_gone_tool is declared but does not exist (stale registry entry)"
            in guard.check(inv, reg))
    reg = copy.deepcopy(base)
    reg["tools"]["proposal_list"]["effect"] = "RECORD"
    reg["tools"]["proposal_create"]["effect"] = "READ"
    reg["worker_routes"]["/healthz"]["effect"] = "SEND"
    problems = guard.check(inv, reg)
    assert "tools: proposal_list is read_only in the catalogue but declared RECORD" in problems
    assert "tools: proposal_create writes but is declared READ" in problems
    assert "worker_routes: /healthz has an unknown effect class 'SEND'" in problems
    reg = copy.deepcopy(base)
    reg["worker_routes"]["/healthz"]["hosts"] = ["www.canada.ca"]
    problems = guard.check(inv, reg)
    assert "worker_routes: /healthz contacts www.canada.ca, which is not on the host allowlist" in problems
    assert "worker_routes: /healthz contacts www.canada.ca, a filing, ledger or payment service" in problems


# ---------------------------------------------------------------------------------------------- DRAFT marker
def marker_check(conn, kind, name, content):
    conn.execute("SELECT public.tfai_draft_marker_check(%s, %s, %s)", [kind, name, content])


@pytest.mark.req("CORE-016")
def test_the_draft_marker_is_the_canonical_ascii_string(bootstrapped):
    (hexed,) = super_sql("SELECT encode(convert_to(public.tfai_draft_marker(), 'UTF8'), 'hex')")[0]
    raw = bytes.fromhex(hexed)
    assert raw == MARKER.encode("ascii") and all(b < 0x80 for b in raw)
    assert b"  " not in raw and raw.count(b"-") == 2 and raw.count(b" - ") == 2
    assert super_sql("SELECT count(*) FROM tfai_t2_output_kind") == [(0,)]  # no T2 output before R4


@pytest.mark.req("CORE-016")
@pytest.mark.parametrize("label, name, content", [
    ("no marker in the name", "T2 draft 2026.pdf", MARKER),
    ("marker not at the start of the name", "Synthetic " + MARKER + " T2.pdf", MARKER),
    ("no marker in the content", MARKER + " T2 2026.pdf", "T2 schedule 1 synthetic"),
    ("en dash", MARKER.replace(" - ", " – ") + " T2.pdf", MARKER.replace(" - ", " – ")),
    ("em dash", MARKER.replace(" - ", " — ") + " T2.pdf", MARKER.replace(" - ", " — ")),
    ("doubled space", MARKER.replace("prepared for", "prepared  for") + " T2.pdf", MARKER.replace("prepared for", "prepared  for")),
    ("lower case", MARKER.lower() + " T2.pdf", MARKER.lower()),
    ("upper case", MARKER.upper() + " T2.pdf", MARKER.upper()),
    ("no-break space", MARKER.replace(" ", " ", 1) + " T2.pdf", MARKER.replace(" ", " ", 1)),
])
def test_a_t2_output_without_the_exact_marker_is_refused(bootstrapped, label, name, content):
    with psycopg.connect(super_dsn()) as c:
        c.execute("INSERT INTO tfai_t2_output_kind (kind, description, basis) VALUES "
                  "('T2_SYNTHETIC_TEST', 'Synthetic test kind', 'test only, rolled back')")
        marker_check(c, "T2_SYNTHETIC_TEST", MARKER + " T2 2026 synthetic.pdf",
                     ("Synthetic T2 draft\n" + MARKER + "\n").encode())  # the exact marker passes
        with pytest.raises(psycopg.Error, match="E-DRAFT-MARKER"):
            marker_check(c, "T2_SYNTHETIC_TEST", name, ("Synthetic T2 draft\n" + content + "\n").encode())
        c.rollback()
    assert super_sql("SELECT count(*) FROM tfai_t2_output_kind") == [(0,)]


@pytest.mark.req("CORE-016")
def test_other_outputs_pass_and_the_runtime_role_cannot_reach_the_check(bootstrapped):
    with psycopg.connect(super_dsn()) as c:
        marker_check(c, "WORKPAPER_MARKDOWN", "workpaper.md", b"no marker needed")  # not a T2-related kind
        with pytest.raises(psycopg.Error, match="E-INPUT-OUTPUT"):
            marker_check(c, None, "x", b"x")
    rows = super_sql("SELECT has_function_privilege('tfai_app', 'public.tfai_draft_marker_check(text, text, bytea)', "
                     "'EXECUTE'), has_table_privilege('tfai_app', 'public.tfai_t2_output_kind', 'SELECT'), "
                     "has_table_privilege('tfai_app', 'public.tfai_t2_output_kind', 'INSERT'), "
                     "has_table_privilege('tfai_svc', 'public.tfai_t2_output_kind', 'INSERT')")
    assert rows == [(False, False, False, False)]
