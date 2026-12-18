"""Runtime egress allowlist of the Operator command line (WP00-REV-002; FSD 1.0 FU-24; CORE-003, CORE-016).

``manage.py`` installs it before any command runs, so no Operator command, and no library it loads, can open a
connection to a host outside ``EGRESS_HOSTS``: a name lookup of any other host and a connection to any address that
was not resolved from an allowed name are refused with ``EgressRefused`` (``E-EGRESS-REFUSED``) before a packet leaves
the machine. Loopback and local (``AF_UNIX``) sockets stay open (the Drive sign-in receives its redirect on
127.0.0.1). The Operator's own databases stay reachable: libpq connects in C, below this guard, but psycopg (3.2 and
later) first resolves a database host name in Python, so the hosts that the Operator environment names as databases
(``database_hosts``: ``TFAI_DB_HOST``, ``PGHOST`` and the host of each PostgreSQL connection string in a ``TFAI_*_URL``
variable) are admitted as well; any other host stays refused. (The first QA run on Neon stopped at the upgrade's
PREFLIGHT with E-EGRESS-REFUSED for the database host, 2026-12-18; local runs use 127.0.0.1, a loopback address.)
Child processes (``pg_dump``, ``pdftotext``) are limited to the reviewed invocations of the product network surface.

``EGRESS_HOSTS`` equals the union of the hosts declared for the Operator commands in
``governance/TFAI_Scope_Guard.json``; ``tools/scope_guard.py`` fails when they differ, when a host is not on the
registry's host allowlist, or when it is a filing, ledger or payment service. The list lives in the product package so
an installation without the governance files keeps the same allowlist."""
from __future__ import annotations

import ipaddress
import os
import re
import socket

EGRESS_HOSTS = frozenset({"accounts.google.com", "api.github.com", "oauth2.googleapis.com", "www.googleapis.com"})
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


_URL_VARIABLE = re.compile(r"^TFAI_[A-Z0-9_]*_URL$")


def database_hosts(environ=None) -> frozenset:
    """The host names that the Operator environment names as its PostgreSQL databases: ``TFAI_DB_HOST`` (Django's
    two connections), ``PGHOST`` and the hosts of every value of a ``TFAI_*_URL`` variable that libpq reads as a
    connection string (``TFAI_BACKUP_DB_URL``, ``TFAI_BK_LOGIN_URL``, ``TFAI_RECOVER_TARGET_URL``,
    ``TFAI_ABANDONED_DB_URL``, ``TFAI_PG_SUPER_URL`` ...). A value that is not a connection string (an ``https://``
    address, plain text) adds nothing; nor does a socket path or an IP address, which psycopg does not resolve."""
    from psycopg.conninfo import conninfo_to_dict

    env = os.environ if environ is None else environ
    names = [env.get("TFAI_DB_HOST", ""), env.get("PGHOST", "")]
    for key, value in env.items():
        if _URL_VARIABLE.match(key) and value:
            try:
                names.append(conninfo_to_dict(value).get("host") or "")
            except Exception:  # noqa: BLE001 - not a connection string: admits nothing
                continue
    hosts = set()
    for listed in names:
        for host in str(listed).split(","):
            h = _name(host.strip())
            if h and not h.startswith("/") and not _loopback(h) and not _is_address(h):
                hosts.add(h)
    return frozenset(hosts)


def _is_address(host: str) -> bool:
    try:
        ipaddress.ip_address(host.split("%")[0])
        return True
    except ValueError:
        return False


def install(hosts=EGRESS_HOSTS, databases=None) -> None:
    """Put the allowlist in front of name resolution and socket connections of this process (idempotent). Besides
    ``hosts``, the Operator's own database hosts are admitted (``databases``; by default read once, here, from the
    environment by ``database_hosts``)."""
    if _installed:
        return
    databases = database_hosts() if databases is None else databases
    allow = frozenset(_name(h) for h in hosts) | frozenset(_name(h) for h in databases)
    resolved: set[str] = set()
    real_getaddrinfo, real_connect, real_connect_ex = socket.getaddrinfo, socket.socket.connect, socket.socket.connect_ex

    def permitted(host) -> bool:
        if host is None:
            return True  # a local bind, not a destination
        h = _name(host)
        return h in allow or h in _LOCAL_NAMES or _loopback(h) or h in resolved

    def getaddrinfo(host, port, *args, **kwargs):
        if not permitted(host):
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
    _installed.update(hosts=allow, databases=frozenset(databases), getaddrinfo=getaddrinfo, connect=connect,
                      connect_ex=connect_ex)


def installed() -> bool:
    return bool(_installed) and socket.getaddrinfo is _installed["getaddrinfo"] \
        and socket.socket.connect is _installed["connect"]
