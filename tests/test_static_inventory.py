"""C-07 / T01-26: fail-closed static inventory of tenant-context writes and raw SQL
(QA-S01-005; REV-CHATGPT-006 S01R-05).

Scope: every Python module under ``tenancy/`` and ``tfai_site/`` (new modules are
picked up automatically), migrations included, and every ``tenancy/sql/*.sql``.

Rules
1. Tenant settings: ``set_config`` / ``app.user_id`` / ``app.company_id`` appear in
   Python only in ``tenancy/context.py`` (docstrings excluded) and never in product
   SQL or migration SQL (case-insensitive, also ``SET [LOCAL] app.*``).
2. Context writes: ``set_local`` is called exactly at the approved sites and with
   the approved arguments (APPROVED_CONTEXT_WRITES). The company write in
   ``process_view`` must be a top-level statement that comes after the
   ``membership is None`` guard (which returns). ``membership`` must be assigned
   exactly once, from ``Membership.objects`` filtered by ``company_id=company_id``,
   ``user_id=request.user.pk`` and ``status="ACTIVE"``. ``company_id`` must be
   bound once, from ``view_kwargs``, and never rebound.
3. SQL: every ``execute``/``executemany`` call receives its SQL, whether positional
   or as a keyword (``sql``/``query``), as one of:
   - a literal;
   - a module constant bound exactly once to a literal;
   - a parameter of a helper whose every call site in any product module (by
     name, attribute or import alias) passes a literal, provided the parameter is
     never rebound.
   ``execute`` must not be aliased or fetched with ``getattr``. ``raw``,
   ``RawSQL``, ``extra`` and ``RawSQL`` imports (aliases included) are forbidden.
   Migrations may pass ``RunSQL`` only literals or a module constant loaded with
   ``read_text`` from a file.

4. Trusted boundary (REV-CHATGPT-007 S01R-05-R): the context and middleware
   functions that write tenant settings must equal a reviewed AST fingerprint
   (REVIEWED_BOUNDARY). Any change, such as a broadened queryset, fails until the
   fingerprint is deliberately updated in review. Migration SQL sources
   (positional or keyword RunSQL arguments) must be literals, or module constants
   whose value is exactly ``(Path(__file__).resolve().parent.parent / 'sql' /
   '<name>.sql').read_text(encoding='utf-8')`` naming a scanned file.

The scanner is mutation-tested on synthetic violations (one per rule) so that a
passing inventory is not vacuous.
"""
import hashlib
import ast
import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
# Every top-level product package is in scope automatically (new apps cannot escape the inventory).
PRODUCT_DIRS = tuple(sorted(p.name for p in ROOT.iterdir() if p.is_dir() and (p / "__init__.py").is_file()
                            and p.name not in ("tests", "tools")))
CONTEXT_MODULE = "tenancy/context.py"
MIDDLEWARE_MODULE = "tenancy/middleware.py"
CONTEXT_TOKENS = ("set_config", "app.user_id", "app.company_id")
SQL_TENANT_RE = re.compile(r"set_config|\bset\s+(local\s+)?app\.", re.I)
SQL_CALLS = {"execute", "executemany"}
SQL_KEYWORDS = {"sql", "query"}
FORBIDDEN_CALLS = {"raw", "RawSQL", "extra"}
# (module, enclosing function, exact call) -> required count
APPROVED_CONTEXT_WRITES = {
    (CONTEXT_MODULE, "clear_local", "set_local(USER_KEY, '')"): 1,
    (CONTEXT_MODULE, "clear_local", "set_local(COMPANY_KEY, '')"): 1,
    (MIDDLEWARE_MODULE, "__call__", "set_local(USER_KEY, str(request.user.pk))"): 1,
    (MIDDLEWARE_MODULE, "process_view", "set_local(COMPANY_KEY, str(company_id))"): 1,
}


# Reviewed AST fingerprints (sha256 of ast.dump without positions). Update ONLY with a reviewed change
# to the function; the failure message prints the current source for that review.
REVIEWED_BOUNDARY = {
    (CONTEXT_MODULE, "set_local"): "1021655d4828116dc6a83bd0db6019ed73d5b1b59cca9fc46aed88a339a17f1f",
    (CONTEXT_MODULE, "clear_local"): "72ee32209892b6010be4008ea21948b37f843602d6a88547d54d397ddd24d8df",
    (MIDDLEWARE_MODULE, "TenantContextMiddleware.__call__"):
        "bb535a3c627fdfdeb3c3ed7b2f37ec276dcb969d8dca3e0049678639e3880c5f",
    (MIDDLEWARE_MODULE, "TenantContextMiddleware.process_view"):
        "3d82e76e6d189744607d20e58c666778d2c4c9905bb344fa5efe4904fe12ac8b",
}
# Architecture H-1: the database call contract is the context boundary for the MCP Worker (as the
# middleware is for the web tier). Its file may set tenant settings; any change fails until reviewed.
REVIEWED_SQL_BOUNDARY = {"api/sql/h1_api_call.sql": "c2dc602f0a53919eb80f29387d1d60e52c490301e29fb07b592799e33d2f9b5d",
                         # B-11A + C-01 writer order: backup lock before the mode check; company KEY SHARE before tool work
                         "api/sql/b11a_maintenance.sql": "bba87fdc91ce718d37615a8b15f4265b5e2aac92bf0bf94579f98e35f0c19a8c",
                         # B-19: the B-11A contract plus the restore-quarantine allowlist (E-QUAR-FROZEN, audited)
                         "api/sql/b19_quarantine_call.sql": "9903e65afd39d044d3c7c96be2a8ed167a4f6ab60a925248d9dabc7d8b94fa8a",
                         # REV-013 S03R-07: the call contract also records the authenticated logical connection
                         "api/sql/s03r_api_call.sql": "b0a871fc43794048e9f653788375c3ecff844af663f7cfbd3c631604e6ca644d",
                         # REV-022 H2I-B06/B07: the B-19 contract as tfai_api_dispatch with the live APP session check
                         # and the channel recorded by the call itself (submitted for the REV-022 delta review)
                         "api/sql/r22_api_dispatch.sql": "877eb2cbff67b6d605a02db0c0856d66350d0ba8a6e6abb35ebdc6c5071eaa23",
                         # REV-023 H2I-B07/H2J-B01/B06/B08: one dispatcher (tfai_api_call) without a channel argument; the
                         # channel only from a protected per-transaction entry written by its entry point; the binding and
                         # session checked after every lock (submitted for the REV-023 delta review)
                         "api/sql/r23_api_dispatch.sql": "8d9ff96b8edb1628239d1ae054ab6c3941b41206521bb0eb9b414a1853a6b43d",
                         # WP-01 GATE-006 and FU-27 item 4: the REV-023 dispatcher plus the declared-parameter check
                         # (E-PARAM-UNKNOWN) and the rule ID with a refusal; its reverse restores the REV-023 text
                         # (submitted for the WP-01 independent review)
                         "api/sql/wp01_api_call.sql": "1cac8a6f2be60c2a5da8bf288a854b24b93b9ca9bc8f0248fb0e21235c3211eb",
                         "api/sql/wp01_api_call_reverse.sql":
                             "ec9e8966bdb5e0863b161819d9bea0dee5d31e18e3c4f20f0fe433b74ab3418a",
                         # WP-09a part 2 (FU-33 (b) steps 1 and 5): the WP-01 dispatcher plus the sign-in time of the
                         # web session (app.signin_at) and E-COMPANY-FROZEN; its reverse is api/sql/wp01_api_call.sql
                         # (submitted for the WP-09a independent review)
                         "api/sql/wp09a_api_call.sql": "d4f7bf65fbdf22e785308615227469a49b8efe9d70a80b67edac9c279b9f3bc0",
                         # WP-09a part 2 increment D2 (FU-33 (c)): the D1 dispatcher with the company's write block
                         # (E-COMPANY-FROZEN, then E-COMPANY-ARCHIVED) in both checks; its reverse is
                         # api/sql/wp09a_api_call.sql (submitted for the WP-09a independent review)
                         "api/sql/wp09a_archive_api_call.sql": "4f2eeefbc3fac14eca30b24b07a8caa3ba2e2c5d8a110f9170b1d8f30c388645",
                         # TFAI-DEC-R1C-001: the D2 dispatcher, tfai_require and tfai_call_guard with the gate of the client: a tool
                         # that is not opened to clients is refused, and app.client_use says so for this one call; its reverse
                         # restores head 61 (submitted for the independent review of the two kinds of users)
                         "banking/sql/two_role_call.sql": "d13acb21021bfc80770fd3fb44c039bc1309bb677714287d75cf1b2b59fa128c",
                         "banking/sql/two_role_call_reverse.sql":
                             "09cdea007eb3122e979a830b5120fb95c69cd0f67afa7ce95a17ffb3e6d8b9e7"}
REVIEWED_SQL_SOURCE_RE = re.compile(
    r"^\(Path\(__file__\)\.resolve\(\)\.parent\.parent / 'sql' / '([a-z0-9_]+\.sql)'\)\.read_text\(encoding='utf-8'\)$")


def _find(tree, qualname):
    node = tree
    for part in qualname.split("."):
        node = next((n for n in ast.iter_child_nodes(node)
                     if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) and n.name == part), None)
        if node is None:
            return None
    return node


def fingerprint(node):
    return hashlib.sha256(ast.dump(node, include_attributes=False).encode()).hexdigest()


def boundary_violations(trees):
    out = []
    for (rel, qual), expected in REVIEWED_BOUNDARY.items():
        if rel not in trees:
            continue
        node = _find(trees[rel], qual)
        if node is None:
            out.append(f"{rel}: reviewed boundary function {qual} missing")
        elif fingerprint(node) != expected:
            out.append(f"{rel}: reviewed boundary {qual} changed (fingerprint {fingerprint(node)}); "
                       f"review this source before updating REVIEWED_BOUNDARY:\n{ast.unparse(node)}")
    return out


def product_files():
    for d in PRODUCT_DIRS:
        for p in sorted((ROOT / d).rglob("*.py")):
            yield p.relative_to(ROOT).as_posix(), p.read_text(encoding="utf-8")


def sql_files():
    for d in PRODUCT_DIRS:
        for p in sorted((ROOT / d / "sql").glob("*.sql")):
            yield p.relative_to(ROOT).as_posix(), p.read_text(encoding="utf-8")


def _docstring_nodes(tree):
    out = set()
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            body = getattr(node, "body", [])
            if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant):
                out.add(id(body[0].value))
    return out


def _callee(call):
    f = call.func
    return f.attr if isinstance(f, ast.Attribute) else f.id if isinstance(f, ast.Name) else None


def _is_literal(node):
    return isinstance(node, ast.Constant) and isinstance(node.value, str)


def _bindings(tree, name):
    out = []
    for node in ast.walk(tree):
        targets = []
        if isinstance(node, ast.Assign):
            targets = node.targets
        elif isinstance(node, (ast.AugAssign, ast.AnnAssign, ast.NamedExpr)):
            targets = [node.target]
        elif isinstance(node, (ast.For, ast.AsyncFor, ast.comprehension)):
            targets = [node.target]
        elif isinstance(node, ast.withitem) and node.optional_vars is not None:
            targets = [node.optional_vars]
        for t in targets:
            for n in ast.walk(t):
                if isinstance(n, ast.Name) and n.id == name:
                    out.append(node)
    return out


def _module_constants(tree, predicate):
    """Module-level names bound exactly once (anywhere in the module) to a value satisfying predicate."""
    names = {t.id for n in tree.body if isinstance(n, ast.Assign) for t in n.targets if isinstance(t, ast.Name)}
    out = set()
    for name in names:
        b = _bindings(tree, name)
        if len(b) == 1 and b[0] in tree.body and predicate(b[0].value):
            out.add(name)
    return out


def _is_file_read(node):
    return isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "read_text"


def _parents(tree):
    parents = {}
    for node in ast.walk(tree):
        for child in ast.iter_child_nodes(node):
            parents[id(child)] = node
    return parents


def _enclosing_function(node, parents):
    fn = parents.get(id(node))
    while fn is not None and not isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
        fn = parents.get(id(fn))
    return fn


def _sql_arg(call):
    if call.args:
        return call.args[0]
    for kw in call.keywords:
        if kw.arg in SQL_KEYWORDS:
            return kw.value
    return None


def scan(modules, sql=None):
    """Return violation strings for {relpath: python source} and optional {relpath: sql text}."""
    violations = []
    trees = {rel: ast.parse(src, rel) for rel, src in modules.items()}
    parents_of = {rel: _parents(tree) for rel, tree in trees.items()}
    helpers = []  # (module, helper name, SQL parameter position, parameter name, line)
    writes = {}
    for rel, tree in trees.items():
        docs = _docstring_nodes(tree)
        parents = parents_of[rel]
        literal_consts = _module_constants(tree, _is_literal)
        file_consts = _module_constants(tree, _is_file_read)
        is_migration = "/migrations/" in rel
        for node in ast.walk(tree):
            # Rule 1 (Python literals)
            if _is_literal(node) and id(node) not in docs and rel != CONTEXT_MODULE:
                if any(t in node.value for t in CONTEXT_TOKENS) or SQL_TENANT_RE.search(node.value):
                    violations.append(f"{rel}:{node.lineno}: tenant-context literal outside {CONTEXT_MODULE}")
            # Rule 3: forbidden imports, aliases and getattr
            if isinstance(node, ast.ImportFrom) and any(a.name in FORBIDDEN_CALLS for a in node.names):
                violations.append(f"{rel}:{node.lineno}: import of a raw-SQL API is not permitted")
            if isinstance(node, ast.Attribute) and node.attr in SQL_CALLS | {"raw", "extra"}:
                parent = parents.get(id(node))
                if not (isinstance(parent, ast.Call) and parent.func is node):
                    violations.append(f"{rel}:{node.lineno}: {node.attr} aliased or passed without a call")
            if isinstance(node, ast.Call) and _callee(node) == "getattr" and len(node.args) > 1 \
                    and _is_literal(node.args[1]) and node.args[1].value in SQL_CALLS | {"raw", "extra"}:
                violations.append(f"{rel}:{node.lineno}: getattr of {node.args[1].value} is not permitted")
            if not isinstance(node, ast.Call):
                continue
            name = _callee(node)
            if name in FORBIDDEN_CALLS:
                violations.append(f"{rel}:{node.lineno}: {name}() is not permitted")
            if name in SQL_CALLS:
                arg = _sql_arg(node)
                if arg is None:
                    violations.append(f"{rel}:{node.lineno}: execute() without a recognisable SQL argument")
                elif _is_literal(arg) or (isinstance(arg, ast.Name) and arg.id in literal_consts):
                    pass
                elif isinstance(arg, ast.Name):
                    fn = _enclosing_function(node, parents)
                    params = [a.arg for a in fn.args.args] if fn else []
                    if arg.id not in params:
                        violations.append(f"{rel}:{node.lineno}: execute() of non-literal {arg.id!r}")
                    elif _bindings(fn, arg.id):
                        violations.append(f"{rel}:{node.lineno}: SQL parameter {arg.id!r} is rebound in {fn.name}()")
                    else:
                        helpers.append((rel, fn.name, params.index(arg.id), arg.id, node.lineno))
                else:
                    violations.append(f"{rel}:{node.lineno}: execute() of built SQL ({type(arg).__name__})")
            if name == "RunSQL" and is_migration:
                values = list(node.args[:2]) + [kw.value for kw in node.keywords if kw.arg in ("sql", "reverse_sql")]
                for value in values:
                    items = value.elts if isinstance(value, (ast.List, ast.Tuple)) else [value]
                    for it in items:
                        ok = _is_literal(it) or (isinstance(it, ast.Name) and it.id in file_consts | literal_consts) \
                            or (isinstance(it, ast.Attribute) and it.attr == "noop")
                        if not ok:
                            violations.append(f"{rel}:{node.lineno}: RunSQL with built SQL")
                        elif isinstance(it, ast.Name) and it.id in file_consts:
                            src = ast.unparse(next(b for b in _bindings(tree, it.id)).value)
                            m = REVIEWED_SQL_SOURCE_RE.match(src)
                            app = rel.split("/")[0]
                            if not m or (sql is not None and f"{app}/sql/{m.group(1)}" not in sql):
                                violations.append(f"{rel}:{node.lineno}: RunSQL source {src} is not a reviewed, "
                                                  f"scanned tenancy/sql file")
            # Rule 2 inventory
            if name == "set_local":
                fn = _enclosing_function(node, parents)
                key = (rel, fn.name if fn else "<module>", ast.unparse(node))
                writes[key] = writes.get(key, 0) + 1
    # Rule 3: every call site of a SQL helper, in any module, by any spelling
    for rel, fname, pos, pname, line in helpers:
        aliases = {fname}
        for tree in trees.values():
            for n in ast.walk(tree):
                if isinstance(n, ast.ImportFrom):
                    aliases |= {a.asname for a in n.names if a.name == fname and a.asname}
        sites = [(r, c) for r, t in trees.items() for c in ast.walk(t)
                 if isinstance(c, ast.Call) and _callee(c) in aliases]
        if not sites:
            violations.append(f"{rel}:{line}: helper {fname}() has no call sites to verify")
        for r, c in sites:
            arg = c.args[pos] if len(c.args) > pos else next((k.value for k in c.keywords if k.arg == pname), None)
            if not _is_literal(arg):
                violations.append(f"{r}:{c.lineno}: {fname}() called with non-literal SQL")
        for r, tree in trees.items():  # helper passed around instead of called
            for n in ast.walk(tree):
                if isinstance(n, ast.Name) and n.id in aliases and isinstance(n.ctx, ast.Load):
                    parent = parents_of[r].get(id(n))
                    if not (isinstance(parent, ast.Call) and parent.func is n):
                        violations.append(f"{r}:{n.lineno}: helper {fname}() referenced without a call")
    # Rule 2: exactly the approved context writes
    for key, count in writes.items():
        if APPROVED_CONTEXT_WRITES.get(key) != count:
            violations.append(f"{key[0]}: unexpected tenant context write {key[2]} in {key[1]}() x{count}")
    if all(m in modules for m in (CONTEXT_MODULE, MIDDLEWARE_MODULE)):
        for key, count in APPROVED_CONTEXT_WRITES.items():
            if writes.get(key, 0) != count:
                violations.append(f"{key[0]}: approved context write {key[2]} missing")
    if MIDDLEWARE_MODULE in trees:
        violations.extend(_company_context_provenance(trees[MIDDLEWARE_MODULE]))
    violations.extend(boundary_violations(trees))
    # Rule 1 (SQL)
    for rel, text in (sql or {}).items():
        if rel in REVIEWED_SQL_BOUNDARY:
            if hashlib.sha256(text.encode()).hexdigest() != REVIEWED_SQL_BOUNDARY[rel]:
                violations.append(f"{rel}: reviewed SQL context boundary changed; review before updating "
                                  "REVIEWED_SQL_BOUNDARY")
            continue
        for m in SQL_TENANT_RE.finditer(text):
            violations.append(f"{rel}: product SQL writes tenant settings ({m.group(0)})")
    return violations


def _company_context_provenance(tree):
    fn = next((n for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name == "process_view"), None)
    if fn is None:
        return [f"{MIDDLEWARE_MODULE}: process_view not found"]
    out = []
    target = "set_local(COMPANY_KEY, str(company_id))"
    top = [s for s in fn.body if isinstance(s, ast.Expr) and isinstance(s.value, ast.Call)
           and ast.unparse(s.value) == target]
    if len(top) != 1:
        return [f"{MIDDLEWARE_MODULE}: company context write must be a single top-level statement of process_view"]
    write_line = top[0].lineno
    cid = _bindings(fn, "company_id")
    if len(cid) != 1 or "view_kwargs" not in ast.unparse(cid[0].value):
        out.append(f"{MIDDLEWARE_MODULE}: company_id must be bound once from view_kwargs")
    mem = _bindings(fn, "membership")
    if len(mem) != 1:
        out.append(f"{MIDDLEWARE_MODULE}: membership must be assigned exactly once")
    else:
        q = ast.unparse(mem[0].value)
        for frag in ("Membership.objects", "company_id=company_id", "user_id=request.user.pk", "status='ACTIVE'"):
            if frag not in q:
                out.append(f"{MIDDLEWARE_MODULE}: membership query lacks {frag}")
        if mem[0].lineno > write_line:
            out.append(f"{MIDDLEWARE_MODULE}: company context set before the membership query")
    guard = [s for s in fn.body if isinstance(s, ast.If) and ast.unparse(s.test) == "membership is None"
             and any(isinstance(b, ast.Return) for b in s.body)]
    if not guard or guard[0].lineno > write_line:
        out.append(f"{MIDDLEWARE_MODULE}: company context set before membership check")
    return out


@pytest.mark.tid("T01-26")
def test_product_code_inventory_is_clean():
    modules = dict(product_files())
    assert CONTEXT_MODULE in modules and MIDDLEWARE_MODULE in modules
    assert any("/migrations/" in m for m in modules), "migrations must be in scope"
    assert scan(modules, dict(sql_files())) == []


@pytest.mark.tid("T01-26")
def test_product_sql_files_never_set_tenant_context():
    assert scan({}, dict(sql_files())) == []


GOOD_MW = (
    "def process_view(self, request, view_func, view_args, view_kwargs):\n"
    "    company_id = view_kwargs.get('company_id')\n"
    "    membership = Membership.objects.filter(company_id=company_id, user_id=request.user.pk, status='ACTIVE').first()\n"
    "    if membership is None:\n        return 404\n"
    "    set_local(COMPANY_KEY, str(company_id))\n")


@pytest.mark.tid("T01-26")
def test_scanner_accepts_the_approved_middleware_shape():
    assert _company_context_provenance(ast.parse(GOOD_MW)) == []


@pytest.mark.tid("T01-26")
@pytest.mark.parametrize(
    "rel, src, fragment",
    [
        ("tenancy/x.py", "def f(c, cid):\n    c.execute(f'SELECT * FROM t WHERE id = {cid}')\n", "built SQL (JoinedStr)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute('SELECT %s' % cid)\n", "built SQL (BinOp)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute('SELECT {}'.format(cid))\n", "built SQL (Call)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute(sql='SELECT ' + cid)\n", "built SQL (BinOp)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute(query=f'SELECT {cid}')\n", "built SQL (JoinedStr)"),
        ("tenancy/x.py", "def run(c, sql):\n    c.execute(sql)\n\ndef g(c, x):\n    run(c, 'SELECT ' + x)\n",
         "run() called with non-literal SQL"),
        ("tenancy/x.py", "def run(c, sql):\n    sql = sql + ' --'\n    c.execute(sql)\n\ndef g(c):\n    run(c, 'SELECT 1')\n",
         "rebound"),
        ("tenancy/x.py", "def run(c, sql):\n    c.execute(sql)\n\ndef g(c):\n    f = run\n    f(c, 'SELECT 1')\n",
         "referenced without a call"),
        ("tenancy/x.py", "def f(c, s):\n    ex = c.execute\n    ex(s)\n", "aliased or passed without a call"),
        ("tenancy/x.py", "def f(c, s):\n    getattr(c, 'execute')(s)\n", "getattr of execute"),
        ("tenancy/x.py", "from django.db.models.expressions import RawSQL as R\n", "import of a raw-SQL API"),
        ("tenancy/x.py", "def f(qs):\n    return qs.raw('SELECT 1')\n", "raw() is not permitted"),
        ("tenancy/x.py", "Q = 'SELECT 1'\ndef f(c, x):\n    global Q\n    Q = Q + x\n    c.execute(Q)\n",
         "execute() of non-literal 'Q'"),
        ("tenancy/x.py", "def f(c, v):\n    c.execute(\"SELECT SET_CONFIG('app.company_id', %s, true)\", [v])\n",
         "tenant-context literal"),
        ("tenancy/x.py", "def f(request):\n    set_local(COMPANY_KEY, request.GET['c'])\n", "unexpected tenant context write"),
        ("tenancy/migrations/0099_x.py", "from django.db import migrations\n"
         "def ops(v):\n    return migrations.RunSQL(sql=['SELECT ' + v])\n", "RunSQL with built SQL"),
        (MIDDLEWARE_MODULE, GOOD_MW.replace(", status='ACTIVE'", ""), "membership query lacks status='ACTIVE'"),
        (MIDDLEWARE_MODULE, GOOD_MW.replace("user_id=request.user.pk", "user_id=request.GET['u']"),
         "membership query lacks user_id=request.user.pk"),
        (MIDDLEWARE_MODULE, GOOD_MW.replace("    if membership is None:\n        return 404\n", ""),
         "company context set before membership check"),
        (MIDDLEWARE_MODULE, GOOD_MW.replace("    set_local(COMPANY_KEY, str(company_id))\n",
                                            "    company_id = request.GET['c']\n    set_local(COMPANY_KEY, str(company_id))\n"),
         "company_id must be bound once"),
        (MIDDLEWARE_MODULE, GOOD_MW.replace("    set_local(COMPANY_KEY, str(company_id))\n",
                                            "    if True:\n        set_local(COMPANY_KEY, str(company_id))\n"),
         "single top-level statement"),
    ],
)
def test_scanner_detects_synthetic_violations(rel, src, fragment):
    found = scan({rel: src})
    assert any(fragment in v for v in found), found


@pytest.mark.tid("T01-26")
def test_scanner_detects_cross_module_helper_misuse():
    found = scan({
        "tenancy/a.py": "def run(c, sql):\n    c.execute(sql)\n",
        "tenancy/b.py": "from tenancy.a import run as go\n\ndef g(c, x):\n    go(c, 'SELECT ' + x)\n",
    })
    assert any("run() called with non-literal SQL" in v for v in found), found


@pytest.mark.tid("T01-26")
def test_scanner_detects_tenant_setting_in_sql_files():
    found = scan({}, {"tenancy/sql/x.sql": "SET LOCAL app.company_id = '00000000-0000-0000-0000-000000000000';"})
    assert found and "writes tenant settings" in found[0]


# ---------------------------------------------------------------- S01R-05-R: semantic boundary and migration sources
def _product_with(rel, old, new):
    modules = dict(product_files())
    assert old in modules[rel], old
    modules[rel] = modules[rel].replace(old, new, 1)
    return scan(modules, dict(sql_files()))


@pytest.mark.tid("T01-26")
@pytest.mark.parametrize("old, new", [
    ('status="ACTIVE")\n            .first()', 'status="ACTIVE") | Membership.objects.all()\n            .first()'),
    ('status="ACTIVE")\n            .first()', 'status="ACTIVE").exclude(role="NONE")\n            .first()'),
    ('.filter(company_id=company_id, user_id=request.user.pk, status="ACTIVE")',
     '.filter(Q(company_id=company_id, user_id=request.user.pk, status="ACTIVE") | Q(company_id=company_id))'),
    ('if membership is None:', 'if membership is None and request.method != "OPTIONS":'),
])
def test_boundary_change_on_real_middleware_requires_review(old, new):
    found = _product_with(MIDDLEWARE_MODULE, old, new)
    assert any("reviewed boundary TenantContextMiddleware.process_view changed" in v for v in found), found


@pytest.mark.tid("T01-26")
def test_boundary_change_on_real_context_module_requires_review():
    found = _product_with(CONTEXT_MODULE, 'cur.execute("SELECT set_config(%s, %s, true)", [key, value])',
                          'cur.execute("SELECT set_config(%s, %s, false)", [key, value])')
    assert any("reviewed boundary set_local changed" in v for v in found), found


@pytest.mark.tid("T01-26")
@pytest.mark.parametrize("src, fragment", [
    ("from django.db import migrations\ndef ops(v):\n    return migrations.RunSQL(['SELECT ' + v])\n", "RunSQL with built SQL"),
    ("from django.db import migrations\ndef ops(v):\n    return migrations.RunSQL('SELECT 1', 'SELECT ' + v)\n",
     "RunSQL with built SQL"),
    ("from pathlib import Path\nfrom django.db import migrations\n"
     "SQL = (Path(__file__).resolve().parent.parent / 'secrets' / 'x.sql').read_text(encoding='utf-8')\n"
     "OPS = [migrations.RunSQL(SQL)]\n", "not a reviewed, scanned tenancy/sql file"),
    ("from pathlib import Path\nfrom django.db import migrations\n"
     "SQL = (Path(__file__).resolve().parent.parent / 'sql' / 'unreviewed.sql').read_text(encoding='utf-8')\n"
     "OPS = [migrations.RunSQL(sql=[SQL])]\n", "not a reviewed, scanned tenancy/sql file"),
])
def test_migration_sql_sources_are_reviewed_and_scanned(src, fragment):
    found = scan({"tenancy/migrations/0099_x.py": src}, dict(sql_files()))
    assert any(fragment in v for v in found), found
