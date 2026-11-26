"""Outbound-network failure mock for every test session (FSD 0.3 B-11; T02-08, T04-14).

Any socket connection that is not loopback or a local (AF_UNIX) socket is refused with
OutboundBlocked and recorded. conftest installs the guard before any product code runs and
fails the test during which an attempt was recorded. psycopg/libpq connects in C to the local
test database and is unaffected; product code has no other network path."""
import contextlib
import ipaddress
import socket

ATTEMPTS = []
_PROBING = [False]
_real_connect = socket.socket.connect
_real_connect_ex = socket.socket.connect_ex
_real_getaddrinfo = socket.getaddrinfo


class OutboundBlocked(OSError):
    pass


def _local(sock, address):
    if sock.family == getattr(socket, "AF_UNIX", None):
        return True
    host = address[0] if isinstance(address, tuple) else address
    if host in ("localhost",):
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False  # a name would need DNS: refused


def _check(sock, address):
    if not _local(sock, address):
        ATTEMPTS.append({"family": int(sock.family), "address": repr(address), "probe": _PROBING[0]})
        raise OutboundBlocked(f"outbound network blocked in tests: {address!r}")


def _connect(self, address):
    _check(self, address)
    return _real_connect(self, address)


def _connect_ex(self, address):
    _check(self, address)
    return _real_connect_ex(self, address)


def _getaddrinfo(host, *args, **kwargs):
    """Name resolution is itself outbound (DNS); only loopback names and IP literals resolve."""
    name = host.decode() if isinstance(host, bytes) else host
    if name not in (None, "", "localhost"):
        try:
            ipaddress.ip_address(name)
        except ValueError:
            ATTEMPTS.append({"family": 0, "address": repr(name), "probe": _PROBING[0]})
            raise OutboundBlocked(f"DNS resolution blocked in tests: {name!r}") from None
    return _real_getaddrinfo(host, *args, **kwargs)


def install():
    socket.socket.connect = _connect
    socket.socket.connect_ex = _connect_ex
    socket.getaddrinfo = _getaddrinfo


def installed():
    return (socket.socket.connect is _connect and socket.socket.connect_ex is _connect_ex
            and socket.getaddrinfo is _getaddrinfo)


def real_attempts():
    return [a for a in ATTEMPTS if not a["probe"]]


@contextlib.contextmanager
def probe():
    """Deliberate attempts that prove the guard works; not counted as product calls."""
    _PROBING[0] = True
    try:
        yield
    finally:
        _PROBING[0] = False
