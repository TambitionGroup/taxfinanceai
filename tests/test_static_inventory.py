"""C-07 / T01-26: static inventory of tenant-context writes and raw SQL (QA-S01-005).

Rules (FSD 0.3 FC-01.08):
1. Only ``tenancy/context.py`` mentions ``set_config`` or the ``app.user_id`` /
   ``app.company_id`` settings (docstrings excluded); product SQL files never
   call ``set_config``.
2. ``set_local`` is called only by ``tenancy/context.py`` (clearing) and by the
   request middleware, with exactly ``str(request.user.pk)`` and, after the
   membership check has returned on failure, ``str(company_id)``.
3. No string-built SQL: every ``execute`` receives a literal SQL string, a
   module-level name bound exactly once to a literal, or a parameter of a
   helper whose every call site passes a literal. ``raw``,
   ``RawSQL`` and ``extra`` are not used.

The scanner is self-tested on synthetic violations so a passing inventory is
not vacuous.
"""
import ast
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
PRODUCT_DIRS = ("tenancy", "tfai_site")
CONTEXT_MODULE = "tenancy/context.py"
MIDDLEWARE_MODULE = "tenancy/middleware.py"
CONTEXT_TOKENS = ("set_config", "app.user_id", "app.company_id")
SQL_CALLS = {"execute", "executemany"}
FORBIDDEN_CALLS = {"raw", "RawSQL", "extra"}


def product_files():
    for d in PRODUCT_DIRS:
        for p in sorted((ROOT / d).rglob("*.py")):
            rel = p.relative_to(ROOT).as_posix()
            if "/migrations/" in rel:
                continue  # migrations load SQL from tenancy/sql/*.sql (scanned below)
            yield rel, p.read_text(encoding="utf-8")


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


def _literal_constants(tree):
    """Module-level names bound exactly once, to a literal string, and never rebound anywhere."""
    bound = {}
    for node in ast.walk(tree):
        targets = node.targets if isinstance(node, ast.Assign) else [node.target] if isinstance(
            node, (ast.AugAssign, ast.AnnAssign)) else []
        for t in targets:
            if isinstance(t, ast.Name):
                bound.setdefault(t.id, []).append(node)
    return {name for name, nodes in bound.items()
            if len(nodes) == 1 and isinstance(nodes[0], ast.Assign) and nodes[0] in tree.body
            and _is_literal(nodes[0].value)}


def scan(modules):
    """Return a list of violation strings for {relpath: source}."""
    violations = []
    trees = {rel: ast.parse(src, rel) for rel, src in modules.items()}
    for rel, tree in trees.items():
        docs = _docstring_nodes(tree)
        constants = _literal_constants(tree)
        parents = {}
        for node in ast.walk(tree):
            for child in ast.iter_child_nodes(node):
                parents[id(child)] = node
        # Rule 1
        if rel != CONTEXT_MODULE:
            for node in ast.walk(tree):
                if _is_literal(node) and id(node) not in docs and any(t in node.value for t in CONTEXT_TOKENS):
                    violations.append(f"{rel}:{node.lineno}: tenant-context literal outside {CONTEXT_MODULE}")
        for node in ast.walk(tree):
            if not isinstance(node, ast.Call):
                continue
            name = _callee(node)
            # Rule 3: forbidden raw-SQL APIs
            if name in FORBIDDEN_CALLS:
                violations.append(f"{rel}:{node.lineno}: {name}() is not permitted")
            if name in SQL_CALLS and node.args:
                arg = node.args[0]
                if _is_literal(arg) or (isinstance(arg, ast.Name) and arg.id in constants):
                    pass
                elif isinstance(arg, ast.Name):
                    fn = parents.get(id(node))
                    while fn is not None and not isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
                        fn = parents.get(id(fn))
                    params = [a.arg for a in fn.args.args] if fn else []
                    if arg.id not in params:
                        violations.append(f"{rel}:{node.lineno}: execute() of non-literal {arg.id!r}")
                    else:
                        pos = params.index(arg.id)
                        sites = [c for c in ast.walk(tree) if isinstance(c, ast.Call) and _callee(c) == fn.name]
                        if not sites:
                            violations.append(f"{rel}:{node.lineno}: helper {fn.name}() has no call sites to verify")
                        for c in sites:
                            if len(c.args) <= pos or not _is_literal(c.args[pos]):
                                violations.append(f"{rel}:{c.lineno}: {fn.name}() called with non-literal SQL")
                else:
                    violations.append(f"{rel}:{node.lineno}: execute() of built SQL ({type(arg).__name__})")
            # Rule 2
            if name == "set_local" and rel != CONTEXT_MODULE:
                expr = ast.unparse(node)
                if rel != MIDDLEWARE_MODULE or expr not in (
                    "set_local(USER_KEY, str(request.user.pk))",
                    "set_local(COMPANY_KEY, str(company_id))",
                ):
                    violations.append(f"{rel}:{node.lineno}: unexpected tenant context write {expr}")
    mw = trees.get(MIDDLEWARE_MODULE)
    if mw is not None:
        violations.extend(_company_context_after_membership_check(mw))
    return violations


def _company_context_after_membership_check(tree):
    for fn in ast.walk(tree):
        if not (isinstance(fn, ast.FunctionDef) and fn.name == "process_view"):
            continue
        guard_line = None
        for stmt in fn.body:
            if (isinstance(stmt, ast.If) and ast.unparse(stmt.test) == "membership is None"
                    and any(isinstance(s, ast.Return) for s in stmt.body)):
                guard_line = stmt.lineno
            for call in ast.walk(stmt):
                if isinstance(call, ast.Call) and ast.unparse(call) == "set_local(COMPANY_KEY, str(company_id))":
                    if guard_line is None or call.lineno < guard_line:
                        return [f"{MIDDLEWARE_MODULE}:{call.lineno}: company context set before membership check"]
                    return []
        return [f"{MIDDLEWARE_MODULE}: process_view never sets the company context"]
    return [f"{MIDDLEWARE_MODULE}: process_view not found"]


@pytest.mark.tid("T01-26")
def test_product_code_inventory_is_clean():
    modules = dict(product_files())
    assert CONTEXT_MODULE in modules and MIDDLEWARE_MODULE in modules
    assert scan(modules) == []


@pytest.mark.tid("T01-26")
def test_product_sql_files_never_set_tenant_context():
    offenders = [p.name for p in sorted((ROOT / "tenancy" / "sql").glob("*.sql"))
                 if "set_config" in p.read_text(encoding="utf-8")]
    assert offenders == []


@pytest.mark.tid("T01-26")
@pytest.mark.parametrize(
    "rel, src, fragment",
    [
        ("tenancy/x.py", "def f(c, cid):\n    c.execute(f'SELECT * FROM t WHERE id = {cid}')\n", "built SQL (JoinedStr)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute('SELECT %s' % cid)\n", "built SQL (BinOp)"),
        ("tenancy/x.py", "def f(c, cid):\n    c.execute('SELECT {}'.format(cid))\n", "built SQL (Call)"),
        ("tenancy/x.py", "def run(c, sql):\n    c.execute(sql)\n\ndef g(c, x):\n    run(c, 'SELECT ' + x)\n",
         "run() called with non-literal SQL"),
        ("tenancy/x.py", "def f(qs):\n    return qs.raw('SELECT 1')\n", "raw() is not permitted"),
        ("tenancy/x.py", "Q = 'SELECT 1'\ndef f(c, x):\n    global Q\n    Q = Q + x\n    c.execute(Q)\n",
         "execute() of non-literal 'Q'"),
        ("tenancy/x.py", "def f(c, v):\n    c.execute(\"SELECT set_config('app.company_id', %s, true)\", [v])\n",
         "tenant-context literal"),
        ("tenancy/x.py", "def f(request):\n    set_local(COMPANY_KEY, request.GET['c'])\n", "unexpected tenant context write"),
        (MIDDLEWARE_MODULE,
         "def process_view(self, request, view_func, view_args, view_kwargs):\n"
         "    company_id = view_kwargs.get('company_id')\n"
         "    set_local(COMPANY_KEY, str(company_id))\n"
         "    membership = None\n"
         "    if membership is None:\n        return 404\n",
         "company context set before membership check"),
    ],
)
def test_scanner_detects_synthetic_violations(rel, src, fragment):
    found = scan({rel: src})
    assert any(fragment in v for v in found), found
