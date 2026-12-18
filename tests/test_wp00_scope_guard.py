"""WP-00 scope guard (FSD 1.0 FU-24; CORE-003, CORE-016; scenario AT-065).

The guard enumerates every catalogue tool, Worker web operation, harness route, scheduled job and Operator command,
and fails on any entry without a declared effect class, with a filing, ledger-posting or payment effect, or with an
external host that is not allowlisted. Meta-tests inject such entries and show the guard fails. WP00-REV-002: the
Worker surface, the product network surface and the runtime egress allowlists are closed; the mutation tests (a) to
(d) of review TFAI-RR-R1A-WP00-001 fail the guard without any registry change. The DRAFT marker of T2-related outputs
is checked byte-exact in the database. Synthetic data only."""
import copy
import json
import os
import shutil
import subprocess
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
    shutil.copy2(ROOT / "manage.py", tmp_path / "manage.py")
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


@pytest.mark.req("CORE-016", "CORE-003")
def test_the_agent_surface_is_closed(bootstrapped, tmp_path):
    """The Apps Script agent K4 (WP-09a) under the closed guard: a new outbound call or destination, a new Google
    service, a new OAuth scope or a manifest without an explicit scope list fails until the registry is changed."""
    root = copy_tree(tmp_path)
    js = root / "agent" / "k4" / "backup.js"
    js.write_text(js.read_text(encoding="utf-8") + "\n// synthetic injected entries\nfunction planted_(base) {\n"
                  "  UrlFetchApp.fetch(base + '/v1/charges', { method: 'post' });\n"
                  "  GmailApp.sendEmail('cpa@example.com', 'T2', 'filed');\n}\n", encoding="utf-8")
    problems = problems_of(root)
    changed = lambda key: any(p.startswith(f"agent source k4/backup.js: {key} differs from the reviewed surface")
                              for p in problems)
    assert changed("outbound") and changed("names") and changed("literals"), problems
    manifest = root / "agent" / "k4" / "appsscript.json"
    m = json.loads(manifest.read_text(encoding="utf-8"))
    m["oauthScopes"].append("https://www.googleapis.com/auth/gmail.send")
    manifest.write_text(json.dumps(m), encoding="utf-8")
    problems = problems_of(root)
    assert any(p.startswith("agent source k4/appsscript.json: oauthScopes differs from the reviewed surface "
                            "(added ['https://www.googleapis.com/auth/gmail.send']") for p in problems), problems
    del m["oauthScopes"]
    manifest.write_text(json.dumps(m), encoding="utf-8")
    assert ("agent source k4/appsscript.json: no explicit oauthScopes (Apps Script would infer the agent's scopes "
            "from its code)") in problems_of(root)
    unknown = guard.agent_js_surface("synthetic.js", "function f(s) { return globalThis['Url' + 'FetchApp'] || eval(s); }",
                                     set())["unknown"]
    assert any("globalThis" in u for u in unknown) and any("eval" in u for u in unknown), unknown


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


# ---------------------------------------------------------------------------------------------- WP00-REV-002
# Review TFAI-RR-R1A-WP00-001: the inventory is closed. Each variant below is injected into a copy of the repository
# with the registry unchanged; each must fail the guard. The unchanged tree passes (first test of this module).
def inject(root, rel, anchor, text, before=True):
    f = root / rel
    src = f.read_text(encoding="utf-8")
    assert src.count(anchor) == 1, (rel, anchor)
    f.write_text(src.replace(anchor, text + anchor if before else anchor + text), encoding="utf-8")


def problems_of(root):
    return guard.check(inventory(root), guard.load_registry(root))


def surface_changed(problems, f, key):
    return any(p.startswith(f"worker source {f}: {key} differs from the reviewed surface") for p in problems)


STATUS = "  if (request.method === 'GET' && path === '/app/status') {"


@pytest.mark.req("CORE-016", "CORE-003")
def test_a_double_quoted_payment_route_fails_the_guard(bootstrapped, tmp_path):
    """(a) The regex inventory read single quotes only; the token analysis reads either quote style."""
    root = copy_tree(tmp_path)
    inject(root, "worker/src/web.js", STATUS,
           '  if (request.method === "POST" && path === "/app/pay") return html("Paid", "", 200);  // synthetic\n')
    problems = problems_of(root)
    assert "worker_routes: /app/pay has no declared effect class (unclassified entry)" in problems
    root2 = copy_tree(tmp_path / "template")
    inject(root2, "worker/src/web.js", STATUS,
           "  if (request.method === 'POST' && `/app/pay` === path) return html('Paid', '', 200);  // synthetic\n")
    assert "worker_routes: /app/pay has no declared effect class (unclassified entry)" in problems_of(root2)


@pytest.mark.req("CORE-016", "CORE-003")
@pytest.mark.parametrize("label, top, body", [
    ("dispatch table", "const PAY_ROUTES = { ['/app/' + 'pay']: (r) => r };  // synthetic\n",
     "  if (PAY_ROUTES[path]) return PAY_ROUTES[path](request);  // synthetic\n"),
    ("computed comparison", "", "  if (path.slice(5) === atob('cGF5')) return html('Paid', '', 200);  // synthetic\n"),
    ("route helper", "const routeOf = (p) => ({ pay: 1 })[p.split('/').pop()];  // synthetic\n",
     "  if (routeOf(url.pathname)) return html('Paid', '', 200);  // synthetic\n"),
    ("concatenated literal", "", "  if (path === '/app/' + 'pay') return html('Paid', '', 200);  // synthetic\n"),
])
def test_a_dispatch_table_or_computed_route_fails_the_guard(bootstrapped, tmp_path, label, top, body):
    """(b) A route the analysis cannot read as one literal comparison is a new read of the path, which is not in the
    reviewed surface; no registry entry is needed to make it fail."""
    root = copy_tree(tmp_path)
    if top:
        inject(root, "worker/src/web.js", "export async function handleWeb(", top)
    inject(root, "worker/src/web.js", STATUS, body)
    problems = problems_of(root)
    assert surface_changed(problems, "web.js", "path_reads"), problems
    assert not any(p.startswith("worker_routes: /app/pay") for p in problems)  # no route was recognised: the read is


@pytest.mark.req("CORE-016", "CORE-003")
@pytest.mark.parametrize("label, call", [
    ("assembled host", "  const host = ['api', 'stripe', 'com'].join('.');\n"
                       "  return fetchImpl(`https://${host}/v1/charges`, { method: 'POST' });\n"),
    ("encoded endpoint", "  return fetchImpl(atob('aHR0cHM6Ly9hcGkuc3RyaXBlLmNvbS92MS9jaGFyZ2Vz'), { method: 'POST' });\n"),
    ("configured endpoint", "  return fetchImpl(env.SETTLE_URL, { method: 'POST' });\n"),
])
def test_a_dynamically_assembled_payment_endpoint_fails_the_guard(bootstrapped, tmp_path, label, call):
    """(c) No source literal names the host, so the host check cannot see it; the new outbound call and its
    destination are outside the reviewed surface. At run time the egress allowlist refuses the request
    (worker/test/egress.test.mjs, run below)."""
    root = copy_tree(tmp_path)
    inject(root, "worker/src/web.js", "export async function handleWeb(",
           f"export async function settle(env, fetchImpl) {{  // synthetic\n{call}}}\n")
    problems = problems_of(root)
    assert surface_changed(problems, "web.js", "outbound"), problems
    assert surface_changed(problems, "web.js", "names"), problems
    assert not any("api.stripe.com" in p for p in problems)  # invisible to the host check: the surface catches it


@pytest.mark.req("CORE-016", "CORE-003")
def test_a_scheduled_worker_effect_fails_the_guard(bootstrapped, tmp_path):
    """(d) A scheduled handler of the Worker, with the global fetch or the guarded one."""
    root = copy_tree(tmp_path)
    (root / "worker" / "src" / "index.js").write_text(
        "import { createWorker } from './app.js';\nimport { installGlobalEgress } from './egress.js';\n\n"
        "installGlobalEgress();\nconst worker = createWorker();\n"
        "export default { ...worker, async scheduled(event, env) {  // synthetic\n"
        "  await fetch(new URL('/v1/charges', 'https://api.' + 'stripe.com'), { method: 'POST' });\n} };\n",
        encoding="utf-8")
    problems = problems_of(root)
    assert "scheduled_jobs: worker-scheduled:index.js has no declared effect class (unclassified entry)" in problems
    assert any(p.startswith("worker source index.js:7: the global fetch is used outside egress.js") for p in problems)
    assert surface_changed(problems, "index.js", "names")
    root2 = copy_tree(tmp_path / "guarded")
    (root2 / "worker" / "src" / "index.js").write_text(
        "import { createWorker } from './app.js';\nimport { egressFetch, installGlobalEgress } from './egress.js';\n\n"
        "installGlobalEgress();\nconst worker = createWorker();\n"
        "export default { ...worker, scheduled: async (event, env) => egressFetch(env.SETTLE_URL) };  // synthetic\n",
        encoding="utf-8")
    problems = problems_of(root2)
    assert "scheduled_jobs: worker-scheduled:index.js has no declared effect class (unclassified entry)" in problems
    assert surface_changed(problems, "index.js", "imports") and surface_changed(problems, "index.js", "names")


@pytest.mark.req("CORE-016", "CORE-003")
def test_an_operator_outbound_effect_to_a_computed_url_fails_the_guard(bootstrapped, tmp_path):
    """(d) An Operator module that gains a network path to a computed URL: no host literal, so the host check of the
    import closure sees nothing; the module's network surface is outside the reviewed one. A dynamic import and a
    new command that runs a process fail the same way."""
    root = copy_tree(tmp_path)
    mod = root / "operations" / "backup.py"
    mod.write_text(mod.read_text(encoding="utf-8") + "\n\nimport urllib.request  # noqa: E402  synthetic\n\n\n"
                   "def _settle(base, path):\n    return urllib.request.urlopen(base + path, data=b'{}')\n",
                   encoding="utf-8")
    problems = problems_of(root)
    assert ("product network surface of operations/backup.py differs from the reviewed surface "
            "(added ['import urllib.request'], removed [])") in problems
    assert not any(p.startswith(("source contacts", "operator_commands: tfai_backup ")) for p in problems)
    root2 = copy_tree(tmp_path / "dynamic")
    (root2 / "operations" / "settle.py").write_text(
        '"""Synthetic injected module."""\n\n\ndef settle(url):\n'
        '    return getattr(__import__("urllib.request").request, "urlopen")(url)\n', encoding="utf-8")
    (root2 / "operations" / "management" / "commands" / "tfai_settle.py").write_text(
        '"""Synthetic injected command."""\nimport subprocess\n\nfrom operations import settle  # noqa: F401\n\n\n'
        'def run(url):\n    return subprocess.run(["curl", "-X", "POST", url], check=False)\n', encoding="utf-8")
    problems = problems_of(root2)
    assert ("product network surface of operations/settle.py differs from the reviewed surface "
            "(added ['call __import__'], removed [])") in problems
    assert ("product network surface of operations/management/commands/tfai_settle.py differs from the reviewed "
            "surface (added ['import subprocess'], removed [])") in problems
    assert "operator_commands: tfai_settle has no declared effect class (unclassified entry)" in problems


@pytest.mark.req("CORE-016")
@pytest.mark.parametrize("label, src, expected", [
    ("eval", "export const f = (s) => eval(s);\n", "eval is not allowed in the Worker"),
    ("new Function", "export const f = new Function('u', 'return fetch(u)');\n", "new Function is not allowed"),
    ("dynamic import", "export const f = (m) => import(m);\n", "dynamic import() is not allowed"),
    ("WebSocket", "export const f = (u) => new WebSocket(u);\n", "WebSocket is not allowed"),
    ("raw socket", "import { connect } from 'cloudflare:sockets';\nexport const f = (h) => connect(h);\n",
     "raw sockets (cloudflare:sockets) are not allowed"),
    ("global fetch", "export const f = (u) => fetch(u);\n", "the global fetch is used outside egress.js"),
    ("globalThis", "export const f = (u) => globalThis['fe' + 'tch'](u);\n", "the global globalThis is used outside"),
    ("destructured path", "export const f = ({ pathname }) => pathname;\n", "a path is bound by destructuring"),
    ("provider route list", "export const c = { apiRoute: ['/mcp', '/pay'] };\n", "apiRoute is not one literal path"),
    ("unreadable", "export const f = (s) => s.replace(/[/g, '');\n", "cannot be read as JavaScript"),
])
def test_constructs_that_escape_the_analysis_fail_whatever_the_registry_says(label, src, expected):
    unknown = guard.js_surface("synthetic.js", src)["unknown"]
    assert any(expected in u for u in unknown), unknown


@pytest.mark.req("CORE-016")
def test_the_worker_is_read_as_tokens_not_as_text():
    src = ("// path === '/app/commented'\n/* url.pathname === '/app/block' */\n"
           "export function r(request) {\n  const url = new URL(request.url);\n  const path = url.pathname;\n"
           "  const s = 'not a // comment';\n  const re = /['\"`]/g;\n  const t = `a ${`b ${s}`} c`;\n"
           "  if (path === \"/app/x\" || path.startsWith('/app/y/') || url.pathname === `/app/z`) return t;\n"
           "  const m = path.match(/^\\/app\\/q\\/([^/]+)$/);\n  return m && re && 'https://www.googleapis.com/x';\n}\n")
    a = guard.js_surface("synthetic.js", src)
    assert a["unknown"] == []
    assert a["routes"] == {"/app/x", "/app/y/*", "/app/z", "/app/q/{}"}
    assert a["hosts"] == {"www.googleapis.com"}
    assert a["surface"]["path_reads"] == []
    assert a["surface"]["literals"] == ["'https://www.googleapis.com/x'"]


@pytest.mark.req("CORE-016")
def test_only_a_global_event_listener_is_a_worker_handler():
    """A bare addEventListener registers a Worker handler; a member call (browser code the Worker serves as text, such
    as the Settings form binding) is not one, but every call stays counted in the pinned surface."""
    worker = guard.js_surface("synthetic.js", "addEventListener('scheduled', (e) => e.waitUntil(job()));\n")
    browser = guard.js_surface("synthetic.js", "function bind(form) {\n  form.addEventListener('submit', (e) => 1);\n"
                                                "  form?.addEventListener('change', (e) => 2);\n}\n")
    assert worker["handlers"] == {"scheduled"} and worker["unknown"] == []
    assert browser["handlers"] == set() and browser["unknown"] == []
    assert browser["surface"]["names"]["addEventListener"] == 2


@pytest.mark.req("CORE-016", "CORE-003")
def test_the_worker_runtime_egress_allowlist_refuses_every_other_origin():
    """The Node tests of worker/src/egress.js: payment endpoints (literal, assembled, Request, URL), a scheduled
    handler through the global fetch, and the Neon driver outside the admitted database origin are refused."""
    res = subprocess.run(["node", "--import", "./test/register.mjs", "--test", "--test-reporter=spec",
                          "test/egress.test.mjs"], cwd=ROOT / "worker", capture_output=True, text=True, timeout=120)
    assert res.returncode == 0, res.stdout[-4000:] + res.stderr[-2000:]
    assert "ℹ pass 7" in res.stdout and "ℹ fail 0" in res.stdout, res.stdout[-2000:]


OPERATOR_PROBE = """
import socket, sys
from tfai_site import egress
fake = lambda host, port, *a, **k: [(socket.AF_INET, socket.SOCK_STREAM, 6, '', ('192.0.2.10', port))]
socket.getaddrinfo = fake  # no DNS leaves the test


def stub_connect(self, address):
    raise OSError('stub connect: nothing leaves the test')


socket.socket.connect = stub_connect
egress.install()
out = []
for host in ('api.stripe.com', 'api.waveapps.com', 'www.canada.ca', 'oauth2.googleapis.com', 'localhost', '127.0.0.1'):
    try:
        socket.getaddrinfo(host, 443)
        out.append(host + ' resolved')
    except egress.EgressRefused as e:
        out.append(host + ' refused ' + str(e).split(':')[0])
for addr in (('198.51.100.7', 443), ('192.0.2.10', 443), ('api.stripe.com', 443)):
    s = socket.socket()
    try:
        s.connect(addr)
        out.append(addr[0] + ' connected')
    except egress.EgressRefused as e:
        out.append(addr[0] + ' refused ' + str(e).split(':')[0])
    except OSError:
        out.append(addr[0] + ' passed the guard')
    finally:
        s.close()
print('|'.join(out))
"""


@pytest.mark.req("CORE-016", "CORE-003")
def test_the_operator_runtime_egress_allowlist_refuses_every_other_host():
    """tfai_site/egress.py in a separate process: names outside the Operator allowlist are not even resolved; an
    address is reachable only when it was resolved from an allowed name; manage.py installs the guard."""
    res = subprocess.run([sys.executable, "-c", OPERATOR_PROBE], cwd=ROOT, capture_output=True, text=True, timeout=60)
    assert res.returncode == 0, res.stderr[-2000:]
    assert res.stdout.strip().split("|") == [
        "api.stripe.com refused E-EGRESS-REFUSED", "api.waveapps.com refused E-EGRESS-REFUSED",
        "www.canada.ca refused E-EGRESS-REFUSED", "oauth2.googleapis.com resolved", "localhost resolved",
        "127.0.0.1 resolved", "198.51.100.7 refused E-EGRESS-REFUSED", "192.0.2.10 passed the guard",
        "api.stripe.com refused E-EGRESS-REFUSED"]
    shell = ("import socket\nfrom tfai_site import egress\nprint('installed', egress.installed())\n"
             "try:\n    socket.getaddrinfo('api.stripe.com', 443)\nexcept egress.EgressRefused as e:\n    print(e)\n")
    res = subprocess.run([sys.executable, "manage.py", "shell", "-c", shell], cwd=ROOT, capture_output=True, text=True,
                         timeout=120)
    assert "installed True" in res.stdout, res.stdout[-1000:] + res.stderr[-2000:]
    assert "E-EGRESS-REFUSED: api.stripe.com is not on the Operator egress allowlist" in res.stdout


DATABASE_HOST_PROBE = """
import json, os, socket, sys
real = socket.getaddrinfo
# the named database host stands for a Neon endpoint; it resolves to the local test cluster, below the guard
socket.getaddrinfo = lambda h, *a, **k: real('127.0.0.1' if h == 'qa-db.example.invalid' else h, *a, **k)
from tfai_site import egress
mode = sys.argv[1]
if mode == 'manage':  # the upgrade's PREFLIGHT command, as release/upgrade.sh runs it
    import runpy
    sys.argv = ['manage.py', 'tfai_upgrade_migrate', '--state']
    runpy.run_path('manage.py', run_name='__main__')
    raise SystemExit(0)
egress.install(databases=frozenset() if mode == 'without' else None)
import psycopg
out = []
try:
    url = os.environ['TFAI_PG_SUPER_URL'].replace('127.0.0.1', 'qa-db.example.invalid')
    with psycopg.connect(url, sslmode='disable') as c:
        out.append('database ' + str(c.execute('SELECT 1').fetchone()[0]))
except psycopg.OperationalError as e:
    out.append('database refused ' + ('E-EGRESS-REFUSED' if 'E-EGRESS-REFUSED' in str(e) else str(e)[:80]))
for host in ('api.stripe.com', 'other-db.example.invalid'):
    try:
        socket.getaddrinfo(host, 5432)
        out.append(host + ' resolved')
    except egress.EgressRefused:
        out.append(host + ' refused')
print('|'.join(out))
"""


@pytest.mark.req("CORE-016", "OPS-002")
def test_the_operator_guard_admits_only_the_database_hosts_its_environment_names():
    """The Owner's QA run on Neon (2026-12-18) stopped at the upgrade's PREFLIGHT with E-EGRESS-REFUSED: psycopg
    resolves a database host name in Python before libpq connects, and the guard refused the Neon host. The hosts that
    the Operator environment names as its databases are admitted; nothing else is."""
    from tfai_site import egress
    env = {"TFAI_DB_HOST": "Db.Example.Invalid.", "PGHOST": "",
           "TFAI_BACKUP_DB_URL": "postgresql://u:synthetic@bk.example.invalid:5432/neondb?sslmode=require",
           "TFAI_BK_LOGIN_URL": "host=agent.example.invalid dbname=neondb user=tfai_backup",
           "TFAI_RECOVER_TARGET_URL": "postgresql://u@h1.example.invalid,h2.example.invalid/x",
           "TFAI_PG_SUPER_URL": "postgresql://postgres:x@127.0.0.1:55432/postgres",
           "TFAI_ABANDONED_DB_URL": "postgresql://u@192.0.2.44/x",
           "TFAI_WORKER_URL": "https://api.stripe.com/v1/charges", "TFAI_NOTE_URL": "not a connection string",
           "OTHER_DB_URL": "postgresql://u@other.example.invalid/x", "TFAI_DB_URL_HOST": "postgresql://u@x.invalid/x"}
    assert egress.database_hosts(env) == {"db.example.invalid", "bk.example.invalid", "agent.example.invalid",
                                          "h1.example.invalid", "h2.example.invalid"}
    assert egress.database_hosts({"TFAI_DB_HOST": "/var/run/postgresql"}) == frozenset()

    base = dict(os.environ, TFAI_DB_HOST="qa-db.example.invalid")
    res = subprocess.run([sys.executable, "-c", DATABASE_HOST_PROBE, "with"], cwd=ROOT, env=base,
                         capture_output=True, text=True, timeout=60)
    assert res.stdout.strip() == "database 1|api.stripe.com refused|other-db.example.invalid refused", \
        res.stdout + res.stderr[-2000:]
    res = subprocess.run([sys.executable, "-c", DATABASE_HOST_PROBE, "without"], cwd=ROOT, env=base,
                         capture_output=True, text=True, timeout=60)
    assert res.stdout.strip() == ("database refused E-EGRESS-REFUSED|api.stripe.com refused|"
                                  "other-db.example.invalid refused"), res.stdout + res.stderr[-2000:]
    # the PREFLIGHT command itself, through manage.py and a named database host
    res = subprocess.run([sys.executable, "-c", DATABASE_HOST_PROBE, "manage"], cwd=ROOT, env=base,
                         capture_output=True, text=True, timeout=120)
    assert res.returncode == 0 and "E-EGRESS-REFUSED" not in res.stdout + res.stderr, res.stdout + res.stderr[-2000:]
    assert "schema_head" in json.loads(res.stdout.strip().splitlines()[-1]), res.stdout[-1000:]


@pytest.mark.req("CORE-016")
def test_the_command_line_guard_checks_the_static_surfaces(tmp_path):
    """``python tools/scope_guard.py`` exits 0 on the unchanged tree and 1 with the violation on a changed one."""
    res = subprocess.run([sys.executable, "tools/scope_guard.py"], cwd=ROOT, capture_output=True, text=True, timeout=120)
    assert res.returncode == 0 and "SCOPE_GUARD PASS" in res.stdout, res.stdout + res.stderr
    root = copy_tree(tmp_path)
    inject(root, "worker/src/web.js", STATUS,
           '  if (request.method === "POST" && path === "/app/pay") return html("Paid", "", 200);  // synthetic\n')
    res = subprocess.run([sys.executable, str(ROOT / "tools" / "scope_guard.py"), "--root", str(root)], cwd=ROOT,
                         capture_output=True, text=True, timeout=120)
    assert res.returncode == 1 and "SCOPE_GUARD FAIL" in res.stdout, res.stdout + res.stderr
    assert "VIOLATION worker_routes: /app/pay has no declared effect class (unclassified entry)" in res.stdout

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
