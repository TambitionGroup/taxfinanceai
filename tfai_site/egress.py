"""Runtime egress allowlist of the Operator command line (WP00-REV-002; FSD 1.0 FU-24; CORE-003, CORE-016).

``manage.py`` installs it before any command runs, so no Operator command, and no library it loads, can open a
connection to a host outside ``EGRESS_HOSTS``: a name lookup of any other host and a connection to any address that
was not resolved from an allowed name are refused with ``EgressRefused`` (``E-EGRESS-REFUSED``) before a packet leaves
the machine. Loopback and local (``AF_UNIX``) sockets stay open (the Drive sign-in receives its redirect on
127.0.0.1). The database connection is made by libpq in C and is not affected; child processes (``pg_dump``,
``pdftotext``) are limited to the reviewed invocations of the product network surface.

``EGRESS_HOSTS`` equals the union of the hosts declared for the Operator commands in
``governance/TFAI_Scope_Guard.json``; ``tools/scope_guard.py`` fails when they differ, when a host is not on the
registry's host allowlist, or when it is a filing, ledger or payment service. The list lives in the product package so
an installation without the governance files keeps the same allowlist."""
from __future__ import annotations

import ipaddress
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


def install(hosts=EGRESS_HOSTS) -> None:
    """Put the allowlist in front of name resolution and socket connections of this process (idempotent)."""
    if _installed:
        return
    allow = frozenset(_name(h) for h in hosts)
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
    _installed.update(hosts=allow, getaddrinfo=getaddrinfo, connect=connect, connect_ex=connect_ex)


def installed() -> bool:
    return bool(_installed) and socket.getaddrinfo is _installed["getaddrinfo"] \
        and socket.socket.connect is _installed["connect"]
