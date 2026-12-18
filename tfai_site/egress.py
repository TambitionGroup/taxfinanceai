"""Runtime egress allowlist of the Operator command line (WP00-REV-002, R1A-REV-001, R1A-REV-002; FSD 1.0 FU-24;
CORE-003, CORE-016).

``manage.py`` installs it before any command runs, so no Operator command, and no library it loads, can open a
connection to a host outside ``EGRESS_HOSTS``: a name lookup of any other host and a connection to any address that
was not resolved from an allowed name are refused with ``EgressRefused`` (``E-EGRESS-REFUSED``) before a packet leaves
the machine. Loopback and local (``AF_UNIX``) sockets stay open (the Drive sign-in receives its redirect on
127.0.0.1). Child processes (``pg_dump``, ``pdftotext``) are limited to the reviewed invocations of the product
network surface.

Database connections (R1A-REV-001, R1A-REV-002). libpq opens the Operator's database connections in C, below this
guard, but psycopg 3.3 first resolves each database host name in Python (``psycopg/_conninfo_attempts.py``
``_resolve_hostnames``) and hands libpq the address as ``hostaddr``. The guard admits exactly the name lookups that
psycopg makes for the connections the Operator environment defines (``database_lookups``), and nothing more:

* The connections: Django's (``TFAI_DB_HOST``, default 127.0.0.1, and ``TFAI_DB_PORT``) and the connection strings
  in ``DATABASE_URL_VARIABLES``, the only variables an Operator command reads as one. Any other variable (a
  ``TFAI_NOTE_URL``, the QA script's ``TFAI_PG_SUPER_URL``) admits nothing.
* The formats: libpq keyword/value strings and ``postgres://`` or ``postgresql://`` URIs, split as psycopg 3.3.9
  splits them (``_conninfo_utils.split_attempts``): a comma list of hosts, hostaddrs and ports gives one attempt per
  host; a parameter the string does not give is read from ``PGHOST``, ``PGHOSTADDR`` or ``PGPORT``; the port defaults
  to 5432. An attempt with a ``hostaddr`` (in the string or in ``PGHOSTADDR``), a socket directory or an IP address
  needs no lookup and admits nothing. A string psycopg cannot parse or split admits nothing.
* ``service`` is not supported. psycopg does not read service files, so the host of a service would be resolved and
  connected by libpq in C, where no check of this module applies. A connection string naming a service, or a
  ``PGSERVICE`` in the environment, is refused (``refused_databases``).
* A lookup is admitted for its host and its database port only, and the addresses it returns are not admitted for a
  Python connection: libpq connects in C, so no Python socket needs them, and naming a host as a database never
  opens a Python connection to it.
* A host that matches ``FORBIDDEN_HOST_PATTERNS`` (filing, ledger and payment services) is never admitted, whatever
  variable names it, with or without a ``hostaddr``; it is recorded in ``refused_databases``.

``manage.py`` refuses to run any command while ``refused_databases()`` is not empty, so a database connection libpq
would open in C to a refused target is never attempted. (The first QA run on Neon stopped at the upgrade's PREFLIGHT
with E-EGRESS-REFUSED for the database host, 2026-12-18; local runs use 127.0.0.1, a loopback address.)

``EGRESS_HOSTS`` equals the union of the hosts declared for the Operator commands in
``governance/TFAI_Scope_Guard.json`` and ``FORBIDDEN_HOST_PATTERNS`` its ``forbidden_host_patterns``;
``tools/scope_guard.py`` fails when either differs, when a host is not on the registry's host allowlist, or when it
is a filing, ledger or payment service. The lists live in the product package so an installation without the
governance files keeps the same allowlist."""
from __future__ import annotations

import ipaddress
import os
import re
import socket

EGRESS_HOSTS = frozenset({"accounts.google.com", "api.github.com", "oauth2.googleapis.com", "www.googleapis.com"})
FORBIDDEN_HOST_PATTERNS = (
    r"(^|\.)gc\.ca$", r"(^|\.)canada\.ca$", r"cra-arc", r"(^|\.)ontario\.ca$", r"(^|\.)waveapps\.com$",
    r"(^|\.)wave\.com$", r"(^|\.)intuit\.com$", r"quickbooks", r"(^|\.)xero\.com$", r"(^|\.)sage\.com$", r"freshbooks",
    r"(^|\.)stripe\.com$", r"paypal", r"interac", r"(^|\.)plaid\.com$", r"(^|\.)moneris\.", r"(^|\.)squareup\.com$",
    r"(^|\.)wise\.com$", r"efile", r"netfile")
# the connection strings the Operator commands read: tfai_rollback_inventory, tfai_backup (operations/backup.py),
# tfai_bk (the tfai_backup login), tfai_recover (the restore target)
DATABASE_URL_VARIABLES = ("TFAI_ABANDONED_DB_URL", "TFAI_BACKUP_DB_URL", "TFAI_BK_LOGIN_URL", "TFAI_RECOVER_TARGET_URL")
DEFAULT_PORT = "5432"  # libpq's compiled default, which psycopg uses when no port is given
_ENVIRONMENT = {"host": "PGHOST", "hostaddr": "PGHOSTADDR", "port": "PGPORT"}
_DENY = tuple(re.compile(p, re.I) for p in FORBIDDEN_HOST_PATTERNS)
_LOCAL_NAMES = frozenset({"localhost", "localhost.localdomain"})
_installed: dict = {}


class EgressRefused(ConnectionRefusedError):
    """E-EGRESS-REFUSED: the destination is not on the Operator's egress allowlist."""


def _name(host) -> str:
    return (host.decode() if isinstance(host, bytes) else str(host)).lower().rstrip(".")


def _loopback(host: str) -> bool:
    try:
        return ipaddress.ip_address(host.split("%")[0]).is_loopback
    except ValueError:
        return False


def _is_address(host: str) -> bool:
    try:
        ipaddress.ip_address(host)
        return True
    except ValueError:
        return False


def forbidden(host) -> bool:
    """True for a filing, ledger or payment service (``FORBIDDEN_HOST_PATTERNS``)."""
    h = _name(host)
    return any(d.search(h) for d in _DENY)


def _attempts(params: dict, env) -> list[tuple[str, str, str, str]] | None:
    """The connection attempts psycopg 3.3.9 makes for ``params`` (``split_attempts``): (host, hostaddr, port,
    where the host came from: ``params`` or ``PGHOST``). None when psycopg refuses the lists (their lengths differ)."""
    def param(key):  # psycopg's get_param: the connection string first, then the PG* variable
        if key in params:
            return str(params[key]), "params"
        value = env.get(_ENVIRONMENT[key])
        return (value, _ENVIRONMENT[key]) if value is not None else (None, None)

    def split(key):
        value = param(key)[0]
        return value.split(",") if value else []

    hosts, addrs, ports = split("host"), split("hostaddr"), split("port")
    if hosts and addrs and len(hosts) != len(addrs):
        return None
    n = max(len(hosts), len(addrs))
    if 1 < len(ports) != n:
        return None
    (host, origin), addr, port = param("host"), param("hostaddr")[0], param("port")[0]
    if n <= 1:
        return [(host or "", addr or "", port or "", origin or "params")]
    if len(ports) == 1:
        ports *= n
    return [(hosts[i] if hosts else host or "", addrs[i] if addrs else addr or "", ports[i] if ports else port or "",
             origin) for i in range(n)]


def _connections(env):
    """(variable, connection parameters) of each database connection the environment defines; parameters are None
    for a value psycopg cannot parse."""
    from psycopg.conninfo import conninfo_to_dict

    django = {}
    if env.get("TFAI_DB_HOST", "127.0.0.1"):  # tfai_site/settings.py; Django passes HOST and PORT when not empty
        django["host"] = env.get("TFAI_DB_HOST", "127.0.0.1")
    if env.get("TFAI_DB_PORT", DEFAULT_PORT):
        django["port"] = env.get("TFAI_DB_PORT", DEFAULT_PORT)
    yield "TFAI_DB_HOST", django
    for variable in DATABASE_URL_VARIABLES:
        value = env.get(variable, "")
        if value:
            try:
                yield variable, conninfo_to_dict(value)
            except Exception:  # noqa: BLE001 - psycopg refuses the string, so it opens nothing
                yield variable, None


def database_lookups(environ=None) -> tuple[frozenset, tuple]:
    """(admitted, refused). ``admitted``: the (host, port) name lookups psycopg makes for the Operator's database
    connections (see the module text). ``refused``: (variable, target) of each database target the guard refuses,
    a filing, ledger or payment service or a ``service``."""
    env = os.environ if environ is None else environ
    admitted: set[tuple[str, str]] = set()
    refused: list[tuple[str, str]] = []
    if env.get("PGSERVICE"):
        refused.append(("PGSERVICE", f"service {env['PGSERVICE']}"))
    for variable, params in _connections(env):
        if params is None:
            continue
        if params.get("service"):
            refused.append((variable, f"service {params['service']}"))
            continue
        for host, addr, port, origin in _attempts(params, env) or []:
            h = _name(host)
            if not h or h.startswith("/") or h[1:2] == ":":
                continue  # no host, a socket directory or a Windows path: nothing to resolve
            if forbidden(h):
                refused.append((variable if origin == "params" else origin, h))
                continue
            if addr or _is_address(h):
                continue  # libpq connects to the address in C; psycopg resolves nothing
            admitted.add((h, port or DEFAULT_PORT))
    return frozenset(admitted), tuple(dict.fromkeys(refused))


def install(hosts=EGRESS_HOSTS, databases=None) -> None:
    """Put the allowlist in front of name resolution and socket connections of this process (idempotent). Besides
    ``hosts``, the name lookups of the Operator's own databases are admitted (``databases``: (host, port) pairs; by
    default read once, here, from the environment by ``database_lookups``), without their addresses."""
    if _installed:
        return
    refused: tuple = ()
    if databases is None:
        databases, refused = database_lookups()
    allow = frozenset(_name(h) for h in hosts)
    lookups = frozenset((_name(h), str(p)) for h, p in databases)
    resolved: set[str] = set()
    real_getaddrinfo, real_connect, real_connect_ex = socket.getaddrinfo, socket.socket.connect, socket.socket.connect_ex

    def permitted(host) -> bool:
        if host is None:
            return True  # a local bind, not a destination
        h = _name(host)
        return h in allow or h in _LOCAL_NAMES or _loopback(h) or h in resolved

    def getaddrinfo(host, port, *args, **kwargs):
        if host is not None and (_name(host), str(port)) in lookups and not forbidden(host):
            return real_getaddrinfo(host, port, *args, **kwargs)  # a database lookup; its addresses stay closed
        if not permitted(host) or (host is not None and forbidden(host)):
            raise EgressRefused(f"E-EGRESS-REFUSED: {_name(host)} is not on the Operator egress allowlist")
        out = real_getaddrinfo(host, port, *args, **kwargs)
        if host is not None and _name(host) in allow:
            resolved.update(str(info[4][0]) for info in out)
        return out

    def check(sock, address):
        if sock.family in (socket.AF_INET, socket.AF_INET6) and not permitted(address[0]):
            raise EgressRefused(f"E-EGRESS-REFUSED: {address[0]} is not on the Operator egress allowlist")

    def connect(self, address):
        check(self, address)
        return real_connect(self, address)

    def connect_ex(self, address):
        check(self, address)
        return real_connect_ex(self, address)

    socket.getaddrinfo = getaddrinfo
    socket.socket.connect = connect
    socket.socket.connect_ex = connect_ex
    _installed.update(hosts=allow, databases=lookups, refused=tuple(refused), getaddrinfo=getaddrinfo, connect=connect,
                      connect_ex=connect_ex)


def refused_databases() -> tuple:
    """(variable, target) of each database target ``install`` refused: a filing, ledger or payment service, or a
    ``service``. ``manage.py`` runs no command while it is not empty."""
    return _installed.get("refused", ())


def installed() -> bool:
    return bool(_installed) and socket.getaddrinfo is _installed["getaddrinfo"] \
        and socket.socket.connect is _installed["connect"]
