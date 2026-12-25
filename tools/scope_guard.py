"""Scope guard (FSD 1.0 FU-24; CORE-003, CORE-016; scenario AT-065).

TaxFinanceAI never files a return or form, never posts to the external ledger and never initiates a payment. This
module enumerates every surface that can act (the MCP tool catalogue rows, the Worker web operations, the local
Django harness routes, the scheduled jobs (Worker cron triggers and scheduled handlers, and the time triggers of the
Apps Script agent in ``agent/``) and the Operator commands) and checks each against the reviewed registry
``governance/TFAI_Scope_Guard.json``:

* every live entry has a registry entry and every registry entry has a live counterpart;
* every entry declares a permitted effect class; a forbidden class (FILE, LEDGER_POST, PAYMENT) or an unknown one fails;
* every external host an entry may contact is on the registry's host allowlist, and no allowlisted host is a filing,
  ledger or payment service (forbidden host patterns);
* the declared hosts equal the hosts found in the source: the Worker's ``https://`` literals, and for each Operator
  command the hosts of the product modules its imports can reach;
* a catalogue tool marked ``read_only`` in the database is never declared with a writing effect, and a writing tool
  is never declared READ.

WP00-REV-002 (review TFAI-RR-R1A-WP00-001) closes the inventory; the effect classes alone are not taken as proof of
behaviour:

* the Worker sources are read as JavaScript tokens (comments dropped; strings in either quote style, template chunks
  and regular expressions are tokens of their own). Route comparisons, prefix and pattern dispatches and the OAuth
  provider's endpoints are recognised in any quoting. Every other read of a path, every location literal (a string or
  template chunk that starts with ``/`` or holds ``://``, a regular expression that matches ``/``), every outbound
  call with its destination argument, every import and the count of each security-relevant name form the file's
  *surface*, which must equal the reviewed surface in the registry (``worker_surface``). A dispatch table, a computed
  route, a new outbound call or destination, a new handler or library import therefore fails the guard until the
  registry is changed, and that change is reviewed. Constructs that can bypass the analysis or the runtime allowlist
  (``eval``, ``new Function``, dynamic ``import()``, sockets, WebSocket, XMLHttpRequest, EventSource, ``sendBeacon``,
  the global ``fetch`` or ``globalThis`` outside ``egress.js``) fail outright;
* the Worker's runtime egress allowlist (``worker/src/egress.js`` ``EGRESS_ORIGINS``) must equal the registry's
  ``egress.worker_origins``, and the Operator's (``tfai_site/egress.py`` ``EGRESS_HOSTS``) the union of the hosts
  declared for the Operator commands; every one of them is on the host allowlist and none is forbidden; and both
  runtime allowlists carry the registry's ``forbidden_host_patterns`` themselves (``FORBIDDEN_HOST_PATTERNS``), so a
  database host taken from the configuration is checked at run time as well (R1A-REV-001);
* the Apps Script agent in ``agent/`` (WP-09a K4) is read with the same tokens: its time triggers are scheduled jobs;
  its manifest's explicit ``oauthScopes`` and advanced services (Apps Script's runtime allowlist for the script) and,
  per source, its location literals, ``UrlFetchApp`` calls with their destination and the count of each Apps Script
  service form its reviewed surface (``agent_surface``); ``eval``, ``globalThis`` and the Function constructor fail;
* every product Python module's network, process and dynamic-code capabilities (imports such as ``urllib.request``,
  ``socket``, ``subprocess``; calls such as ``os.system``, ``__import__``, ``exec``) are read with ``ast`` and must
  equal the reviewed ``product_network`` entry, so an Operator module that gains a way to reach a computed URL fails
  even when no ``https://`` literal names the host.

``collect`` builds the live inventory from a repository root (and the tool rows and harness routes the caller reads
from a database and the URLconf); ``check`` returns the list of violations (empty when the guard passes). The tests
in ``tests/test_wp00_scope_guard.py`` run it on the live inventory and on injected entries. ``python
tools/scope_guard.py`` checks every surface that needs no database (exit 1 on any violation); ``--surface`` prints
the live surfaces for review.
"""
from __future__ import annotations

import argparse
import ast
import json
import re
import sys
import tomllib
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REGISTRY = Path("governance") / "TFAI_Scope_Guard.json"
SURFACES = ("tools", "worker_routes", "harness_routes", "scheduled_jobs", "operator_commands")
PRODUCT_APPS = ("api", "banking", "core", "exceptions", "ledger", "proposals", "skills", "sources", "tenancy", "tfai_site",
                "workpapers", "workspace", "delivery", "operations")
HOST = re.compile(r"https://([A-Za-z0-9.-]+\.[A-Za-z]{2,})")
WORKER_SRC = Path("worker") / "src"
EGRESS_JS = "egress.js"
OPERATOR_EGRESS = Path("tfai_site") / "egress.py"
AGENT = Path("agent")
AGENT_MANIFEST = "appsscript.json"


def load_registry(root: Path = ROOT) -> dict:
    return json.loads((root / REGISTRY).read_text(encoding="utf-8"))


# ---------------------------------------------------------------------------------------------- JavaScript tokens
# WP00-REV-002: the Worker is read as a token stream, not as raw text. Comments are dropped; strings in either quote
# style, template chunks and regular expression literals are tokens of their own.
@dataclass(frozen=True)
class Tok:
    kind: str      # id, str, tpl (one template chunk), re, num, p (punctuator)
    value: str
    line: int
    whole: bool = False  # tpl: the whole template, without any ${...} expression


class JSLexError(ValueError):
    pass


_REGEX_AFTER = frozenset({"return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do",
                          "else", "yield", "await"})
_PUNCTS = sorted([">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=", "=>", "==", "!=", "<=",
                  ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "**", "<<",
                  ">>"], key=len, reverse=True)
_NUMBER = re.compile(r"0[xXoObB][0-9a-fA-F_]+n?|(?:\d[\d_]*\.?[\d_]*|\.\d[\d_]*)(?:[eE][+-]?\d+)?n?")
_IDENT = re.compile(r"[A-Za-z_$\u00c0-\uffff][\w$\u00c0-\uffff]*")


def js_tokens(src: str) -> list[Tok]:
    toks: list[Tok] = []
    i, n, line = 0, len(src), 1
    expr_depth: list[int] = []  # brace depth inside each open ${ ... } of a template

    def regex_allowed() -> bool:
        if not toks:
            return True
        t = toks[-1]
        if t.kind == "id":
            return t.value in _REGEX_AFTER
        return t.kind == "p" and t.value not in (")", "]", "}", "++", "--")

    def template(j: int, head: bool) -> int:
        nonlocal line
        start, buf = j, []
        while j < n:
            ch = src[j]
            if ch == "\\":
                buf.append(src[j:j + 2])
                j += 2
                continue
            if ch == "`" or src.startswith("${", j):
                toks.append(Tok("tpl", "".join(buf), line, whole=head and ch == "`"))
                line += src.count("\n", start, j)
                if ch == "`":
                    return j + 1
                expr_depth.append(0)
                return j + 2
            buf.append(ch)
            j += 1
        raise JSLexError(f"unterminated template literal at line {line}")

    while i < n:
        c = src[i]
        if c == "\n":
            line += 1
            i += 1
        elif c.isspace() or c == "\ufeff":
            i += 1
        elif src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j < 0 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            if j < 0:
                raise JSLexError(f"unterminated comment at line {line}")
            line += src.count("\n", i, j)
            i = j + 2
        elif c in "'\"":
            j, buf = i + 1, []
            while j < n and src[j] != c:
                if src[j] == "\n":
                    raise JSLexError(f"unterminated string at line {line}")
                if src[j] == "\\":
                    nxt = src[j + 1:j + 2]
                    buf.append(nxt if nxt in "'\"\\" else src[j:j + 2])
                    line += nxt == "\n"
                    j += 2
                    continue
                buf.append(src[j])
                j += 1
            if j >= n:
                raise JSLexError(f"unterminated string at line {line}")
            toks.append(Tok("str", "".join(buf), line))
            i = j + 1
        elif c == "`":
            i = template(i + 1, True)
        elif c == "}" and expr_depth and expr_depth[-1] == 0:
            expr_depth.pop()
            i = template(i + 1, False)
        elif c == "/" and regex_allowed():
            j, in_class = i + 1, False
            while j < n and (in_class or src[j] != "/"):
                if src[j] == "\n":
                    raise JSLexError(f"unterminated regular expression at line {line}")
                if src[j] == "\\":
                    j += 1
                elif src[j] == "[":
                    in_class = True
                elif src[j] == "]":
                    in_class = False
                j += 1
            if j >= n:
                raise JSLexError(f"unterminated regular expression at line {line}")
            body, j = src[i + 1:j], j + 1
            while j < n and src[j].isalpha():
                j += 1
            toks.append(Tok("re", body, line))
            i = j
        elif m := _IDENT.match(src, i):
            toks.append(Tok("id", m.group(), line))
            i = m.end()
        elif c.isdigit() or (c == "." and src[i + 1:i + 2].isdigit()):
            m = _NUMBER.match(src, i)
            toks.append(Tok("num", m.group(), line))
            i = m.end()
        else:
            p = next((q for q in _PUNCTS if src.startswith(q, i)), c)
            if expr_depth and p == "{":
                expr_depth[-1] += 1
            elif expr_depth and p == "}":
                expr_depth[-1] -= 1
            toks.append(Tok("p", p, line))
            i += len(p)
    if expr_depth:
        raise JSLexError("unterminated template expression")
    depth = []  # a regular expression read as a division (or the reverse) leaves the brackets unbalanced
    for t in toks:
        if _isp(t, "(", "[", "{"):
            depth.append({"(": ")", "[": "]", "{": "}"}[t.value])
        elif _isp(t, ")", "]", "}") and (not depth or depth.pop() != t.value):
            raise JSLexError(f"unbalanced {t.value} at line {t.line}")
    if depth:
        raise JSLexError("unbalanced brackets at the end of the file")
    return toks


# ---------------------------------------------------------------------------------------------- the Worker surface
_PROVIDER_KEYS = frozenset({"apiRoute", "authorizeEndpoint", "tokenEndpoint", "clientRegistrationEndpoint"})
_CMP = frozenset({"===", "!==", "==", "!="})
_START = frozenset({"(", "&&", "||", ";", "?", ",", ":", "{", "}", "="})
_END = frozenset({")", "&&", "||", ";", "?", ",", ":", "}"})
HANDLERS = ("scheduled", "queue", "email", "tail", "trace", "alarm", "webSocketMessage", "webSocketClose",
            "webSocketError")
# names whose number of occurrences in each file is part of its reviewed surface
WATCHED = ("fetch", "fetchImpl", "fetchFunction", "fetchEndpoint", "egressFetch", "guardedFetch", "installGlobalEgress",
           "admitDatabase", "neon", "neonConfig", "Pool", "Client", "query", "connect", "Request", "caches",
           "waitUntil", "addEventListener", "pathname", "searchParams", "redirect", "import", "export", "require",
           "process", "globalThis", "Reflect", "Proxy", *HANDLERS)
# constructs that would escape the analysis or the runtime egress allowlist: never part of a reviewed surface
_FORBIDDEN = {"eval": "eval", "importScripts": "importScripts", "XMLHttpRequest": "XMLHttpRequest",
              "WebSocket": "WebSocket", "WebSocketPair": "WebSocketPair", "EventSource": "EventSource",
              "sendBeacon": "navigator.sendBeacon", "webSocketConstructor": "a WebSocket constructor for the driver",
              "apiHandlers": "a multi-route API dispatch of the OAuth provider", "self": "the global scope (self)"}


def _isp(t: Tok, *values: str) -> bool:
    return t.kind == "p" and t.value in values


def _lit(t: Tok) -> bool:
    return t.kind == "str" or (t.kind == "tpl" and t.whole)


def _location(t: Tok) -> bool:
    if t.kind in ("str", "tpl"):
        return t.value.startswith("/") or "://" in t.value
    return t.kind == "re" and "\\/" in t.value


def _render(toks: list[Tok]) -> str:
    out = []
    for t in toks:
        out.append({"str": f"'{t.value}'", "tpl": f"`{t.value}`", "re": f"/{t.value}/"}.get(t.kind, t.value))
    return " ".join(out)


def _pattern_route(body: str) -> str | None:
    """``^\\/app\\/p\\/([^/]+)$`` -> ``/app/p/{}``; None for a pattern that is not one anchored path."""
    if not (body.startswith("^\\/") and body.endswith("$")) or "|" in body:
        return None
    path = re.sub(r"\((?:[^()\\]|\\.)*\)", "{}", body[1:-1]).replace("\\/", "/")
    return path if re.fullmatch(r"(/(?:[A-Za-z0-9_.-]+|\{\}))+/?", path) else None


def js_surface(name: str, src: str) -> dict:
    """Routes, handlers, egress origins, hosts, unknown constructs and the reviewed surface of one Worker source."""
    try:
        toks = js_tokens(src)
    except JSLexError as e:
        return {"routes": set(), "handlers": set(), "hosts": set(), "egress": None,
                "unknown": [f"{name}: cannot be read as JavaScript ({e})"], "surface": {}}
    n = len(toks)
    none = Tok("p", "", 0)

    def at(k: int) -> Tok:
        return toks[k] if 0 <= k < n else none

    def member(k: int) -> bool:
        return _isp(at(k - 1), ".", "?.")

    def start(k: int) -> bool:  # the token before an expression that a comparison may begin with
        t = at(k)
        return (t.kind == "p" and t.value in _START) or (t.kind == "id" and t.value == "return") or t is none

    routes: set[str] = set()
    handlers: set[str] = set()
    consumed: set[int] = set()
    unknown: list[str] = []
    path_reads: list[str] = []
    outbound: list[str] = []
    imports: list[str] = []
    egress = None
    suffixes = None
    forbidden_patterns = None

    # names bound to a request path: const|let|var NAME = <expression ending in .pathname>;
    decl: dict[str, set[int]] = {}
    for k, t in enumerate(toks):
        if t.kind == "id" and t.value in ("const", "let", "var") and at(k + 1).kind == "id" and _isp(at(k + 2), "="):
            depth, j = 0, k + 3
            while j < n:
                v = toks[j]
                if _isp(v, "(", "[", "{"):
                    depth += 1
                elif _isp(v, ")", "]", "}"):
                    if depth == 0:
                        break
                    depth -= 1
                elif _isp(v, ";", ",") and depth == 0:
                    break
                j += 1
            if j > k + 4 and at(j - 1).kind == "id" and at(j - 1).value == "pathname" and _isp(at(j - 2), ".", "?."):
                decl.setdefault(at(k + 1).value, set()).add(k + 1)
                consumed.add(j - 1)
    occurrences = []
    for k, t in enumerate(toks):
        if t.kind != "id" or k in consumed:
            continue
        if t.value == "pathname":
            if member(k):
                occurrences.append(k)
            else:
                unknown.append(f"{name}:{t.line}: a path is bound by destructuring (unknown dispatch construct)")
        elif t.value in decl and k not in decl[t.value] and not member(k):
            if _isp(at(k + 1), ":") and _isp(at(k - 1), "{", ","):
                continue  # an object key of the same spelling
            occurrences.append(k)
    for k in occurrences:
        first = k - 2 if toks[k].value == "pathname" else k
        if toks[k].value == "pathname" and at(k - 2).kind != "id":
            first = None  # the object is an expression: not a recognised form
        nxt = at(k + 1)
        if first is not None and start(first - 1):
            if nxt.kind == "p" and nxt.value in _CMP and _lit(at(k + 2)) and at(k + 3).kind == "p" and at(k + 3).value in _END:
                routes.add(at(k + 2).value)
                consumed.update({k, k + 2})
                continue
            if (_isp(nxt, ".") and at(k + 2).kind == "id" and at(k + 2).value == "startsWith" and _isp(at(k + 3), "(")
                    and _lit(at(k + 4)) and _isp(at(k + 5), ")") and at(k + 6).kind == "p" and at(k + 6).value in _END):
                routes.add(at(k + 4).value + "*")
                consumed.update({k, k + 4})
                continue
            if (_isp(nxt, ".") and at(k + 2).kind == "id" and at(k + 2).value == "match" and _isp(at(k + 3), "(")
                    and at(k + 4).kind == "re" and _isp(at(k + 5), ")") and at(k + 6).kind == "p" and at(k + 6).value in _END):
                pattern = _pattern_route(at(k + 4).value)
                if pattern is not None:
                    routes.add(pattern)
                    consumed.update({k, k + 4})
                    continue
        if (first is not None and _isp(at(first - 1), *_CMP) and _lit(at(first - 2)) and start(first - 3)
                and nxt.kind == "p" and nxt.value in _END):
            routes.add(at(first - 2).value)
            consumed.update({k, first - 2})
            continue
        path_reads.append(_render(toks[max(0, k - 5):k + 4]))  # any other read of a path: reviewed one by one

    for k, t in enumerate(toks):
        if t.kind != "id":
            continue
        v = t.value
        if v in _PROVIDER_KEYS and _isp(at(k + 1), ":") and not member(k):
            if _lit(at(k + 2)) and at(k + 3).kind == "p" and at(k + 3).value in _END:
                routes.add(at(k + 2).value)
                consumed.add(k + 2)
            else:
                unknown.append(f"{name}:{t.line}: {v} is not one literal path (unknown dispatch construct)")
        elif v == "OAuthProvider" and at(k - 1).kind == "id" and at(k - 1).value == "new":
            routes.add("/.well-known/oauth-authorization-server")
        elif v == "resourceMetadata" and _isp(at(k + 1), ":"):
            routes.add("/.well-known/oauth-protected-resource")
        if v in HANDLERS and not member(k):
            prev, nxt = at(k - 1), at(k + 1)
            method = _isp(nxt, "(") and (_isp(prev, "{", ",", "*") or (prev.kind == "id" and prev.value == "async"))
            keyed = _isp(nxt, ":") and _isp(prev, "{", ",") and (
                (at(k + 2).kind == "id" and at(k + 2).value in ("async", "function")) or _isp(at(k + 2), "(")
                or (at(k + 2).kind == "id" and _isp(at(k + 3), "=>")))
            if method or keyed:
                handlers.add(v)
        # A Worker registers an event handler only on its global scope: a bare call (self and globalThis are refused
        # outside egress.js). A member call such as form.addEventListener belongs to browser code the Worker serves
        # as text; it is no Worker handler, and its count stays pinned among the watched names.
        if v == "addEventListener" and not member(k) and _isp(at(k + 1), "(") and at(k + 2).kind == "str":
            handlers.add(at(k + 2).value)
        if v in _FORBIDDEN and not (v == "self" and member(k)):
            unknown.append(f"{name}:{t.line}: {_FORBIDDEN[v]} is not allowed in the Worker")
        if v == "Function" and (_isp(at(k + 1), "(") or at(k - 1).value == "new") and not member(k):
            unknown.append(f"{name}:{t.line}: new Function is not allowed in the Worker")
        if v == "import" and _isp(at(k + 1), "("):
            unknown.append(f"{name}:{t.line}: dynamic import() is not allowed in the Worker")
        if v in ("fetch", "globalThis") and name != EGRESS_JS and not member(k):
            prev, nxt = at(k - 1), at(k + 1)
            definition = v == "fetch" and (
                (_isp(nxt, "(") and (_isp(prev, "{", ",") or (prev.kind == "id" and prev.value == "async")))
                or (_isp(nxt, ":") and _isp(prev, "{", ",")))
            if not definition:
                unknown.append(f"{name}:{t.line}: the global {v} is used outside {EGRESS_JS} (bypasses the egress allowlist)")
        if v in ("fetch", "fetchImpl") and _isp(at(k + 1), "(") and not member(k):
            prev = at(k - 1)
            if not (_isp(prev, "{", ",") or (prev.kind == "id" and prev.value == "async")):
                depth, j = 0, k + 2
                while j < n and not (depth == 0 and _isp(toks[j], ",", ")")):
                    depth += _isp(toks[j], "(", "[", "{") - _isp(toks[j], ")", "]", "}")
                    j += 1
                outbound.append(f"{v}({_render(toks[k + 2:j])})")
        if v == "import" and not _isp(at(k + 1), "(", ".") and not member(k):
            j = k + 1
            while j < n and not (toks[j].kind == "str" and (j == k + 1 or (at(j - 1).kind == "id" and at(j - 1).value == "from"))):
                j += 1
            names = [x.value for x in toks[k + 1:j] if x.kind == "id" and x.value not in ("from", "as")]
            imports.append(f"{at(j).value}: {', '.join(names)}" if names else at(j).value)
        if v == "export" and _isp(at(k + 1), "*", "{"):
            j = k + 1
            while j < n and toks[j].kind != "str" and not _isp(toks[j], ";"):
                j += 1
            if at(j).kind == "str":
                imports.append(f"{at(j).value}: re-export")
        if v in ("EGRESS_ORIGINS", "EGRESS_SUFFIXES", "FORBIDDEN_HOST_PATTERNS") and _isp(at(k + 1), "=") and name == EGRESS_JS:
            j, found = k + 2, []
            while j < n and not _isp(toks[j], ";"):
                if toks[j].kind == "str":
                    found.append(toks[j].value)
                elif toks[j].kind not in ("id", "p"):
                    unknown.append(f"{name}:{toks[j].line}: {v} holds a computed entry")
                j += 1
            if v == "EGRESS_ORIGINS":
                egress = found
            elif v == "EGRESS_SUFFIXES":
                suffixes = found
            else:
                forbidden_patterns = found
    for k, t in enumerate(toks):
        if t.kind == "str" and t.value == "cloudflare:sockets":
            unknown.append(f"{name}:{t.line}: raw sockets (cloudflare:sockets) are not allowed in the Worker")
    literals = sorted(_render([t]) for k, t in enumerate(toks) if _location(t) and k not in consumed)
    names = Counter(t.value for t in toks if t.kind == "id" and t.value in WATCHED)
    hosts = {h.lower() for t in toks if t.kind in ("str", "tpl") for h in HOST.findall(t.value)}
    surface = {"literals": literals, "path_reads": sorted(path_reads), "outbound": sorted(outbound),
               "imports": sorted(imports), "names": dict(sorted(names.items()))}
    return {"routes": routes, "handlers": handlers, "hosts": hosts, "egress": egress, "unknown": unknown,
            "surface": surface, "forbidden": forbidden_patterns, "suffixes": suffixes}


def _worker_files(root: Path) -> list[Path]:
    src = root / WORKER_SRC
    return sorted(p for p in src.rglob("*") if p.is_file() and "node_modules" not in p.parts)


def worker_analysis(root: Path) -> dict:
    """The Worker as the guard sees it: routes, scheduled handlers, hosts, egress list, unknown constructs, surface."""
    routes: set[str] = set()
    jobs: set[str] = set()
    hosts: set[str] = set()
    unknown: list[str] = []
    surface: dict[str, dict] = {}
    egress = None
    suffixes = None
    forbidden_patterns = None
    for f in _worker_files(root):
        rel = f.relative_to(root / WORKER_SRC).as_posix()
        if f.suffix != ".js":
            unknown.append(f"{rel}: only .js sources are allowed in worker/src")
            continue
        a = js_surface(rel, f.read_text(encoding="utf-8"))
        routes |= a["routes"]
        hosts |= a["hosts"]
        unknown += a["unknown"]
        jobs |= {f"worker-{h}:{rel}" for h in a["handlers"]}
        surface[rel] = a["surface"]
        if rel == EGRESS_JS:
            egress, suffixes, forbidden_patterns = a["egress"], a["suffixes"], a["forbidden"]
    conf = root / "worker" / "wrangler.toml"
    if conf.exists():
        cfg = tomllib.loads(conf.read_text(encoding="utf-8"))
        jobs |= {f"cron:{c}" for c in cfg.get("triggers", {}).get("crons", [])}
        jobs |= {f"queue-consumer:{q.get('queue')}" for q in cfg.get("queues", {}).get("consumers", [])}
        surface["wrangler.toml"] = {"keys": sorted(cfg)}
    pkg = root / "worker" / "package.json"
    if pkg.exists():
        surface["package.json"] = {"dependencies": json.loads(pkg.read_text(encoding="utf-8")).get("dependencies", {})}
    return {"routes": routes, "jobs": jobs, "hosts": hosts, "unknown": unknown, "surface": surface,
            "egress": egress, "suffixes": suffixes, "forbidden": forbidden_patterns}


# ---------------------------------------------------------------------------------------------- the Apps Script agent
# WP-09a: K4, the backup agent in the Owner's Google account (TFAI-BDR-S3-001 §4). Apps Script grants a script only the
# OAuth scopes its manifest lists when the manifest lists them, so the manifest's ``oauthScopes`` and advanced services
# are the agent's runtime allowlist; the guard pins them, and refuses a manifest without an explicit scope list (Apps
# Script would then infer the scopes from the code). Its sources are read with the same JavaScript tokens as the Worker.
# Apps Script global services: the count of each in a source is part of its reviewed surface.
AGENT_SERVICES = ("AdminDirectory", "Browser", "CacheService", "CalendarApp", "CardService", "Charts", "ContactsApp",
                  "ContentService", "DataStudioApp", "DocumentApp", "DriveApp", "FormApp", "GmailApp", "GroupsApp",
                  "HtmlService", "Jdbc", "LanguageApp", "LockService", "Logger", "MailApp", "Maps", "PropertiesService",
                  "ScriptApp", "Session", "SitesApp", "SlidesApp", "SpreadsheetApp", "UrlFetchApp", "Utilities",
                  "XmlService", "console")
_AGENT_FORBIDDEN = {"eval": "eval", "globalThis": "the global scope (globalThis)", "Function": "the Function constructor"}


def agent_js_surface(name: str, src: str, advanced: set[str]) -> dict:
    """Time triggers, hosts, unknown constructs and the reviewed surface of one source of the Apps Script agent."""
    try:
        toks = js_tokens(src)
    except JSLexError as e:
        return {"triggers": set(), "hosts": set(), "unknown": [f"{name}: cannot be read as JavaScript ({e})"],
                "surface": {}}
    n = len(toks)
    none = Tok("p", "", 0)

    def at(k: int) -> Tok:
        return toks[k] if 0 <= k < n else none

    triggers: set[str] = set()
    outbound: list[str] = []
    unknown: list[str] = []
    for k, t in enumerate(toks):
        if t.kind != "id":
            continue
        member = _isp(at(k - 1), ".", "?.")
        if t.value == "newTrigger" and _isp(at(k + 1), "("):
            literal = at(k + 2).kind == "str" and _isp(at(k + 3), ")")
            triggers.add(at(k + 2).value if literal else "<not a literal>")
        if t.value in ("fetch", "fetchAll") and member and at(k - 2).value == "UrlFetchApp" and _isp(at(k + 1), "("):
            depth, j = 0, k + 2
            while j < n and not (depth == 0 and _isp(toks[j], ",", ")")):
                depth += _isp(toks[j], "(", "[", "{") - _isp(toks[j], ")", "]", "}")
                j += 1
            outbound.append(f"UrlFetchApp.{t.value}({_render(toks[k + 2:j])})")
        if t.value in _AGENT_FORBIDDEN and not member:
            unknown.append(f"{name}:{t.line}: {_AGENT_FORBIDDEN[t.value]} is not allowed in the agent")
    watched = set(AGENT_SERVICES) | advanced
    names = Counter(t.value for k, t in enumerate(toks)
                    if t.kind == "id" and t.value in watched and not _isp(at(k - 1), ".", "?."))
    literals = sorted(_render([t]) for t in toks if _location(t))
    hosts = {h.lower() for t in toks if t.kind in ("str", "tpl") for h in HOST.findall(t.value)}
    return {"triggers": triggers, "hosts": hosts, "unknown": unknown,
            "surface": {"literals": literals, "outbound": sorted(outbound), "names": dict(sorted(names.items()))}}


def agent_analysis(root: Path) -> dict:
    """The Apps Script agent as the guard sees it: time triggers, hosts, unknown constructs and its reviewed surface."""
    jobs: set[str] = set()
    hosts: set[str] = set()
    unknown: list[str] = []
    surface: dict[str, dict] = {}
    base = root / AGENT
    files = sorted(p for p in base.rglob("*") if p.is_file()) if base.is_dir() else []
    advanced: dict[Path, set[str]] = {}
    for f in files:
        if f.name != AGENT_MANIFEST:
            continue
        rel = f.relative_to(base).as_posix()
        try:
            manifest = json.loads(f.read_text(encoding="utf-8"))
        except ValueError as e:
            unknown.append(f"{rel}: cannot be read as JSON ({e})")
            continue
        services = manifest.get("dependencies", {}).get("enabledAdvancedServices", [])
        advanced[f.parent] = {s.get("userSymbol") for s in services if isinstance(s.get("userSymbol"), str)}
        if not manifest.get("oauthScopes"):
            unknown.append(f"{rel}: no explicit oauthScopes (Apps Script would infer the agent's scopes from its code)")
        surface[rel] = {"keys": sorted(manifest), "oauthScopes": sorted(manifest.get("oauthScopes", [])),
                        "advanced_services": sorted(f"{s.get('userSymbol')}:{s.get('serviceId')}:{s.get('version')}"
                                                    for s in services),
                        "urlFetchWhitelist": sorted(manifest.get("urlFetchWhitelist", []))}
    for f in files:
        rel = f.relative_to(base).as_posix()
        if f.name == AGENT_MANIFEST:
            continue
        if f.suffix not in (".js", ".gs"):
            unknown.append(f"{rel}: only .js or .gs sources and {AGENT_MANIFEST} are allowed in agent/")
            continue
        if f.parent not in advanced:
            unknown.append(f"{rel}: no {AGENT_MANIFEST} beside it (its scopes are not declared)")
        a = agent_js_surface(rel, f.read_text(encoding="utf-8"), advanced.get(f.parent, set()))
        jobs |= {f"agent-trigger:{rel}:{h}" for h in a["triggers"]}
        hosts |= a["hosts"]
        unknown += a["unknown"]
        surface[rel] = a["surface"]
    return {"jobs": jobs, "hosts": hosts, "unknown": unknown, "surface": surface}


# ---------------------------------------------------------------------------------------------- live inventory
def worker_routes(root: Path) -> set[str]:
    """Paths the Worker serves: literal path comparisons (either quote style), prefix dispatches (``/app/*``), path
    patterns (``/app/p/{}/{}``), the OAuth provider's configured endpoints and the metadata documents it serves."""
    return worker_analysis(root)["routes"]


def worker_hosts(root: Path) -> set[str]:
    return worker_analysis(root)["hosts"]


def scheduled_jobs(root: Path) -> set[str]:
    """Cron triggers and queue consumers of the Worker configuration, any event handler in the Worker source, and every
    time trigger the Apps Script agent in ``agent/`` creates (``agent-trigger:<file>:<handler>``; a handler that is
    not one string literal is listed as ``<not a literal>`` and so fails the guard)."""
    return worker_analysis(root)["jobs"] | agent_analysis(root)["jobs"]


# ---------------------------------------------------------------------------------------------- product network
# Modules that open connections, run processes or load code at run time. ``urllib.parse`` and ``http`` constants are
# not among them; a bare ``import urllib`` or ``import http`` is, because the package reaches its network modules.
NET_MODULES = ("socket", "socketserver", "ssl", "http.client", "http.server", "urllib.request", "urllib3", "ftplib",
               "smtplib", "imaplib", "poplib", "telnetlib", "nntplib", "xmlrpc", "asyncio", "selectors", "requests",
               "httpx", "aiohttp", "httplib2", "websocket", "websockets", "grpc", "google", "googleapiclient", "boto3",
               "botocore", "paramiko", "pycurl", "webbrowser", "subprocess", "multiprocessing", "concurrent", "pty",
               "ctypes", "cffi", "importlib", "runpy", "code", "pydoc")
_OS_PROCESS = re.compile(r"^(system|popen|fork|forkpty|exec\w*|spawn\w*|posix_spawn\w*|startfile)$")
_DYNAMIC = ("__import__", "exec", "eval", "compile", "breakpoint")


def _net_module(name: str) -> bool:
    return name in ("urllib", "http") or any(name == m or name.startswith(m + ".") for m in NET_MODULES)


def network_surface(path: Path) -> list[str]:
    """The network, process and dynamic-code capabilities of one Python module, read with ``ast``."""
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    found: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            found |= {f"import {a.name}" for a in node.names if _net_module(a.name)}
        elif isinstance(node, ast.ImportFrom) and not node.level and node.module:
            for a in node.names:
                full = f"{node.module}.{a.name}"
                if _net_module(node.module) or _net_module(full):
                    found.add(f"import {full if _net_module(full) and not _net_module(node.module) else node.module}")
                if node.module == "os" and _OS_PROCESS.match(a.name):
                    found.add(f"call os.{a.name}")
        elif isinstance(node, ast.Call):
            f = node.func
            if isinstance(f, ast.Name) and f.id in _DYNAMIC:
                found.add(f"call {f.id}")
            elif (isinstance(f, ast.Attribute) and isinstance(f.value, ast.Name) and f.value.id == "os"
                  and _OS_PROCESS.match(f.attr)):
                found.add(f"call os.{f.attr}")
    return sorted(found)


def _product_files(root: Path) -> list[Path]:
    files = [p for app in PRODUCT_APPS for p in (root / app).rglob("*.py") if "tests" not in p.relative_to(root).parts]
    if (root / "manage.py").exists():
        files.append(root / "manage.py")
    return sorted(files)


def product_network(root: Path) -> dict[str, list[str]]:
    out = {}
    for p in _product_files(root):
        surface = network_surface(p)
        if surface:
            out[p.relative_to(root).as_posix()] = surface
    return out


def _operator_constant(root: Path, name: str):
    """A literal constant of the Operator's runtime allowlist (``tfai_site/egress.py``), read with ``ast``: the value,
    ``["<computed>"]`` for a value that is not a literal, None when it is missing."""
    path = root / OPERATOR_EGRESS
    if not path.exists():
        return None
    for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == name for t in node.targets):
            try:
                return ast.literal_eval(node.value.args[0] if isinstance(node.value, ast.Call) else node.value)
            except (ValueError, IndexError, AttributeError):
                return ["<computed>"]
    return None


def operator_egress(root: Path) -> list[str] | None:
    """``EGRESS_HOSTS`` of the Operator's runtime allowlist (``tfai_site/egress.py``), sorted."""
    value = _operator_constant(root, "EGRESS_HOSTS")
    return None if value is None else sorted(value)


def operator_forbidden(root: Path) -> list[str] | None:
    """``FORBIDDEN_HOST_PATTERNS`` of the Operator's runtime allowlist, in order (R1A-REV-001)."""
    value = _operator_constant(root, "FORBIDDEN_HOST_PATTERNS")
    return None if value is None else list(value)


def _module_files(root: Path) -> dict[str, Path]:
    """Dotted module name -> file, for every product module (tests and migrations excluded)."""
    mods: dict[str, Path] = {}
    for app in PRODUCT_APPS:
        for py in (root / app).rglob("*.py"):
            rel = py.relative_to(root)
            if "migrations" in rel.parts or "tests" in rel.parts:
                continue
            parts = list(rel.with_suffix("").parts)
            if parts[-1] == "__init__":
                parts = parts[:-1]
            mods[".".join(parts)] = py
    return mods


def _imports(mod: str, path: Path, mods: dict[str, Path]) -> set[str]:
    """Product modules imported by ``mod`` (absolute and relative; ``from pkg import name`` counts the submodule)."""
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    pkg = mod if path.name == "__init__.py" else mod.rpartition(".")[0]
    found: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names = [a.name for a in node.names]
        elif isinstance(node, ast.ImportFrom):
            base = node.module or ""
            if node.level:
                anchor = pkg.split(".")
                anchor = anchor[:len(anchor) - (node.level - 1)] if node.level > 1 else anchor
                base = ".".join([*anchor, base] if base else anchor)
            names = [base] + [f"{base}.{a.name}" for a in node.names]
        else:
            continue
        for n in names:
            while n:
                if n in mods:
                    found.add(n)
                    break
                n = n.rpartition(".")[0]
    return found


def operator_commands(root: Path) -> dict[str, set[str]]:
    """Each product management command (``tfai_*``) with the external hosts its import closure can reach."""
    mods = _module_files(root)
    hosts = {m: {h.lower() for h in HOST.findall(p.read_text(encoding="utf-8"))} for m, p in mods.items()}
    edges = {m: _imports(m, p, mods) for m, p in mods.items()}
    out: dict[str, set[str]] = {}
    for m, p in mods.items():
        if "management.commands." not in m or not p.stem.startswith("tfai_"):
            continue
        seen, todo = set(), [m]
        while todo:
            cur = todo.pop()
            if cur in seen:
                continue
            seen.add(cur)
            todo.extend(edges.get(cur, ()))
        out[p.stem] = set().union(*(hosts[s] for s in seen))
    return out


def product_hosts(root: Path) -> set[str]:
    return set().union(*({h.lower() for h in HOST.findall(p.read_text(encoding="utf-8"))}
                         for p in _module_files(root).values()))


def collect(root: Path, tools: list[tuple[str, bool]], harness: set[str]) -> dict:
    """The live inventory. ``tools`` are the catalogue rows (name, read_only) read from the database; ``harness`` the
    named routes of the Django URLconf (the local test harness; no server-rendered UI in production)."""
    w = worker_analysis(root)
    ag = agent_analysis(root)
    return {
        "tools": {name: {"read_only": bool(ro)} for name, ro in tools},
        "worker_routes": {r: {} for r in w["routes"]},
        "harness_routes": {r: {} for r in harness},
        "scheduled_jobs": {j: {} for j in w["jobs"] | ag["jobs"]},
        "operator_commands": {c: {"hosts": sorted(h)} for c, h in operator_commands(root).items()},
        "worker_hosts": sorted(w["hosts"]),
        "product_hosts": sorted(product_hosts(root)),
        "agent_hosts": sorted(ag["hosts"]),
        # WP00-REV-002: the closed surfaces and the runtime allowlists
        "worker_unknown": w["unknown"],
        "worker_surface": w["surface"],
        "worker_egress": w["egress"],
        "worker_suffixes": w["suffixes"],
        "agent_unknown": ag["unknown"],
        "agent_surface": ag["surface"],
        "product_network": product_network(root),
        "operator_egress": operator_egress(root),
        # R1A-REV-001: both runtime allowlists refuse the registry's forbidden hosts themselves
        "worker_forbidden": w["forbidden"],
        "operator_forbidden": operator_forbidden(root),
    }


def static_inventory(root: Path, reg: dict) -> dict:
    """The inventory of every surface that needs no database: the catalogue tools and the harness routes are taken
    from the registry (``tests/test_wp00_scope_guard.py`` checks them against the database and the URLconf)."""
    ro = set(reg["read_only_effects"])
    return collect(root, [(n, e.get("effect") in ro) for n, e in reg["tools"].items()], set(reg["harness_routes"]))


def _diff(live, declared) -> str:
    if isinstance(live, list) and isinstance(declared, list):
        a, b = Counter(live), Counter(declared)
        return f"added {sorted((a - b).elements())}, removed {sorted((b - a).elements())}"
    if isinstance(live, dict) and isinstance(declared, dict):
        keys = sorted(set(live) | set(declared))
        return ", ".join(f"{k}: {declared.get(k)} -> {live.get(k)}" for k in keys if live.get(k) != declared.get(k))
    return f"{declared!r} -> {live!r}"


# ---------------------------------------------------------------------------------------------- the check
def check(inv: dict, reg: dict) -> list[str]:
    problems: list[str] = []
    permitted = set(reg["effect_classes"])
    forbidden = set(reg["forbidden_effect_classes"])
    allow = {h.lower() for h in reg["hosts"]}
    deny = [re.compile(p, re.I) for p in reg["forbidden_host_patterns"]]
    if permitted & forbidden:
        problems.append(f"effect classes both permitted and forbidden: {sorted(permitted & forbidden)}")
    for host in sorted(allow):
        if any(d.search(host) for d in deny):
            problems.append(f"allowlisted host {host} is a filing, ledger or payment service")
    for surface in SURFACES:
        live, declared = inv[surface], reg[surface]
        for name in sorted(set(live) - set(declared)):
            problems.append(f"{surface}: {name} has no declared effect class (unclassified entry)")
        for name in sorted(set(declared) - set(live)):
            problems.append(f"{surface}: {name} is declared but does not exist (stale registry entry)")
        for name, entry in sorted(declared.items()):
            effect = entry.get("effect")
            if effect in forbidden:
                problems.append(f"{surface}: {name} has the forbidden effect {effect}")
            elif effect not in permitted:
                problems.append(f"{surface}: {name} has an unknown effect class {effect!r}")
            for host in entry.get("hosts", []):
                if host.lower() not in allow:
                    problems.append(f"{surface}: {name} contacts {host}, which is not on the host allowlist")
                if any(d.search(host) for d in deny):
                    problems.append(f"{surface}: {name} contacts {host}, a filing, ledger or payment service")
    for name, entry in sorted(reg["tools"].items()):
        live = inv["tools"].get(name)
        if live is None:
            continue
        if live["read_only"] and entry.get("effect") not in set(reg["read_only_effects"]):
            problems.append(f"tools: {name} is read_only in the catalogue but declared {entry.get('effect')}")
        if not live["read_only"] and entry.get("effect") == "READ":
            problems.append(f"tools: {name} writes but is declared READ")
    # declared hosts must equal what the source can contact
    declared_worker = set().union(*(set(e.get("hosts", [])) for e in reg["worker_routes"].values()))
    if set(inv["worker_hosts"]) != declared_worker:
        problems.append(f"worker hosts in the source {sorted(inv['worker_hosts'])} differ from the hosts declared for "
                        f"the Worker routes {sorted(declared_worker)}")
    for name, live in sorted(inv["operator_commands"].items()):
        entry = reg["operator_commands"].get(name)
        if entry is not None and sorted(set(entry.get("hosts", []))) != live["hosts"]:
            problems.append(f"operator_commands: {name} can reach {live['hosts']} but declares "
                            f"{sorted(set(entry.get('hosts', [])))}")
    for host in sorted(set(inv["worker_hosts"]) | set(inv["product_hosts"]) | set(inv["agent_hosts"])):
        if host not in allow:
            problems.append(f"source contacts {host}, which is not on the host allowlist")
        if any(d.search(host) for d in deny):
            problems.append(f"source contacts {host}, a filing, ledger or payment service")
    problems += _closed_surfaces(inv, reg, allow, deny)
    return problems


def _closed_surfaces(inv: dict, reg: dict, allow: set[str], deny: list) -> list[str]:
    """WP00-REV-002: the reviewed Worker and agent surfaces, the product network surface and the runtime egress
    allowlists."""
    problems = [f"worker source {u}" for u in inv["worker_unknown"]] + [f"agent source {u}" for u in inv["agent_unknown"]]
    for kind, key in (("worker", "worker_surface"), ("agent", "agent_surface")):
        live, declared = inv[key], reg.get(key, {})
        for f in sorted(set(live) - set(declared)):
            problems.append(f"{kind} source {f} is not in the reviewed surface (unreviewed file)")
        for f in sorted(set(declared) - set(live)):
            problems.append(f"{kind} source {f} is in the reviewed surface but does not exist (stale registry entry)")
        for f in sorted(set(live) & set(declared)):
            for k in sorted(set(live[f]) | set(declared[f])):
                if live[f].get(k) != declared[f].get(k):
                    problems.append(f"{kind} source {f}: {k} differs from the reviewed surface "
                                    f"({_diff(live[f].get(k), declared[f].get(k))})")
    live, declared = inv["product_network"], reg.get("product_network", {})
    for f in sorted(set(live) | set(declared)):
        if live.get(f) != declared.get(f):
            problems.append(f"product network surface of {f} differs from the reviewed surface "
                            f"({_diff(live.get(f, []), declared.get(f, []))})")
    egress = reg.get("egress", {})
    if inv["worker_egress"] != egress.get("worker_origins"):
        problems.append(f"worker egress allowlist {inv['worker_egress']} differs from the registry "
                        f"{egress.get('worker_origins')}")
    # Owner order of 2026-12-25: the push services that give each region its own host under one domain
    if (inv.get("worker_suffixes") or []) != egress.get("worker_suffixes", []):
        problems.append(f"worker egress suffixes {inv['worker_suffixes']} differ from the registry "
                        f"{egress.get('worker_suffixes')}")
    for s in egress.get("worker_suffixes", []):
        if not re.fullmatch(r"(\.[a-z0-9-]+){3,}", s) or f"*{s}" not in allow:
            problems.append(f"worker egress suffix {s!r} is not a subdomain on the host allowlist (*{s})")
        if any(d.search("x" + s) for d in deny):
            problems.append(f"worker egress suffix {s} is of a filing, ledger or payment service")
    operator_hosts = sorted(set().union(*(set(e.get("hosts", [])) for e in reg["operator_commands"].values())))
    if inv["operator_egress"] != operator_hosts:
        problems.append(f"operator egress allowlist {inv['operator_egress']} differs from the hosts declared for the "
                        f"Operator commands {operator_hosts}")
    for side in ("worker", "operator"):
        if inv[f"{side}_forbidden"] != reg["forbidden_host_patterns"]:
            problems.append(f"{side} runtime forbidden host patterns {inv[f'{side}_forbidden']} differ from the "
                            f"registry's forbidden_host_patterns")
    origins = [o for o in egress.get("worker_origins") or [] if isinstance(o, str)]
    for host in sorted({re.sub(r"^https://", "", o) for o in origins} | set(inv["operator_egress"] or [])):
        if host not in allow:
            problems.append(f"egress allowlist admits {host}, which is not on the host allowlist")
        if any(d.search(host) for d in deny):
            problems.append(f"egress allowlist admits {host}, a filing, ledger or payment service")
    for o in origins:
        if not re.fullmatch(r"https://[a-z0-9.-]+", o):
            problems.append(f"worker egress origin {o!r} is not an https origin")
    return problems


def surface(root: Path) -> dict:
    """What a reviewer compares with the registry after a change (``--surface``)."""
    w = worker_analysis(root)
    ag = agent_analysis(root)
    return {"worker_routes": sorted(w["routes"]), "scheduled_jobs": sorted(w["jobs"] | ag["jobs"]),
            "worker_hosts": sorted(w["hosts"]), "worker_unknown": w["unknown"], "worker_egress": w["egress"],
            "worker_surface": w["surface"], "agent_hosts": sorted(ag["hosts"]), "agent_unknown": ag["unknown"],
            "agent_surface": ag["surface"],
            "product_network": product_network(root), "operator_egress": operator_egress(root),
            "worker_forbidden": w["forbidden"], "operator_forbidden": operator_forbidden(root),
            "operator_commands": {c: sorted(h) for c, h in sorted(operator_commands(root).items())}}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="TaxFinanceAI scope guard (FSD 1.0 FU-24; WP00-REV-002)")
    ap.add_argument("--surface", action="store_true", help="print the live surfaces as JSON for review and exit")
    ap.add_argument("--root", type=Path, default=ROOT)
    args = ap.parse_args(argv)
    if args.surface:
        print(json.dumps(surface(args.root), indent=2, sort_keys=True))
        return 0
    reg = load_registry(args.root)
    problems = check(static_inventory(args.root, reg), reg)
    for p in problems:
        print(f"VIOLATION {p}")
    print(f"SCOPE_GUARD {'FAIL' if problems else 'PASS'}: Worker routes, scheduled jobs, Operator commands, hosts, "
          "the reviewed Worker, agent and product network surfaces and the egress allowlists"
          f"{'' if problems else ' match the registry'} (catalogue tools and harness routes: "
          "tests/test_wp00_scope_guard.py)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
