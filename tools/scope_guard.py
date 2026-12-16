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

``collect`` builds the live inventory from a repository root (and the tool rows and harness routes the caller reads
from a database and the URLconf); ``check`` returns the list of violations (empty when the guard passes). The tests
in ``tests/test_wp00_scope_guard.py`` run it on the live inventory and on injected entries.
"""
from __future__ import annotations

import ast
import json
import re
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REGISTRY = Path("governance") / "TFAI_Scope_Guard.json"
SURFACES = ("tools", "worker_routes", "harness_routes", "scheduled_jobs", "operator_commands")
PRODUCT_APPS = ("api", "banking", "core", "exceptions", "ledger", "proposals", "skills", "sources", "tenancy", "tfai_site",
                "workpapers", "workspace", "delivery", "operations")
HOST = re.compile(r"https://([A-Za-z0-9.-]+\.[A-Za-z]{2,})")
ROUTE = re.compile(r"(?:url\.pathname|\bpath)\s*===\s*'(/[^']*)'")
PREFIX = re.compile(r"(?:url\.pathname|\bpath)\.startsWith\('(/[^']*)'\)")
PATTERN_ROUTE = re.compile(r"\bpath\.match\(/\^((?:\\/[^$]*)?)\$/\)")  # path.match(/^\/app\/p\/([^/]+)$/)
PROVIDER_ROUTE = re.compile(r"\b(?:apiRoute|authorizeEndpoint|tokenEndpoint|clientRegistrationEndpoint)\s*:\s*'(/[^']*)'")
SCHEDULED = re.compile(r"\bscheduled\s*\(|\bscheduled\s*:")
TRIGGER = re.compile(r"\bnewTrigger\s*\(\s*(?:'([A-Za-z_]\w*)'\s*\)|[^)]*\))")  # Apps Script time triggers


def load_registry(root: Path = ROOT) -> dict:
    return json.loads((root / REGISTRY).read_text(encoding="utf-8"))


# ---------------------------------------------------------------------------------------------- live inventory
def worker_routes(root: Path) -> set[str]:
    """Paths the Worker serves: the literal path comparisons, prefix dispatches (``/app/*``), path patterns
    (``/app/p/{}/{}``, one ``{}`` per capture group), the OAuth provider's configured endpoints and the metadata
    documents the provider library serves."""
    routes: set[str] = set()
    for js in sorted((root / "worker" / "src").glob("*.js")):
        text = js.read_text(encoding="utf-8")
        routes |= set(ROUTE.findall(text)) | set(PROVIDER_ROUTE.findall(text))
        routes |= {p + "*" for p in PREFIX.findall(text)}
        routes |= {re.sub(r"\((?:[^()\\]|\\.)*\)", "{}", p.replace("\\/", "/")) for p in PATTERN_ROUTE.findall(text)}
        if "new OAuthProvider(" in text:
            routes.add("/.well-known/oauth-authorization-server")
        if "resourceMetadata:" in text:
            routes.add("/.well-known/oauth-protected-resource")
    return routes


def worker_hosts(root: Path) -> set[str]:
    hosts: set[str] = set()
    for js in sorted((root / "worker" / "src").glob("*.js")):
        hosts |= {h.lower() for h in HOST.findall(js.read_text(encoding="utf-8"))}
    return hosts


def scheduled_jobs(root: Path) -> set[str]:
    """Cron triggers of the Worker configuration, any scheduled handler in the Worker source, and every trigger the
    Apps Script agent creates (``agent-trigger:<file>:<handler>``; a handler that is not a string literal is listed as
    ``<not a literal>`` and so fails the guard)."""
    jobs: set[str] = set()
    conf = root / "worker" / "wrangler.toml"
    if conf.exists():
        triggers = tomllib.loads(conf.read_text(encoding="utf-8")).get("triggers", {})
        jobs |= {f"cron:{c}" for c in triggers.get("crons", [])}
    for js in sorted((root / "worker" / "src").glob("*.js")):
        if SCHEDULED.search(js.read_text(encoding="utf-8")):
            jobs.add(f"worker-scheduled:{js.name}")
    agent = root / "agent"
    for js in sorted(agent.rglob("*.js")) if agent.is_dir() else []:
        for m in TRIGGER.finditer(js.read_text(encoding="utf-8")):
            jobs.add(f"agent-trigger:{js.relative_to(agent).as_posix()}:{m.group(1) or '<not a literal>'}")
    return jobs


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
    return {
        "tools": {name: {"read_only": bool(ro)} for name, ro in tools},
        "worker_routes": {r: {} for r in worker_routes(root)},
        "harness_routes": {r: {} for r in harness},
        "scheduled_jobs": {j: {} for j in scheduled_jobs(root)},
        "operator_commands": {c: {"hosts": sorted(h)} for c, h in operator_commands(root).items()},
        "worker_hosts": sorted(worker_hosts(root)),
        "product_hosts": sorted(product_hosts(root)),
    }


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
    for host in sorted(set(inv["worker_hosts"]) | set(inv["product_hosts"])):
        if host not in allow:
            problems.append(f"source contacts {host}, which is not on the host allowlist")
        if any(d.search(host) for d in deny):
            problems.append(f"source contacts {host}, a filing, ledger or payment service")
    return problems
