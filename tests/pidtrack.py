"""REV-025 advice H2L-N01: concurrency cases assert that the specific competing backend is blocked by the specific
holder backend (pg_blocking_pids), not that some backend is.

``install`` wraps ``psycopg.connect`` (the call Django's PostgreSQL backend also makes) so that every connection opened
inside an ``Op`` thread records its backend PID on that ``Op``; connections opened elsewhere and used by the
operation are named with ``pids=``. Synthetic test databases only."""
import threading

import psycopg

from .conftest import super_sql

_local = threading.local()
_connect = psycopg.connect


def _tracking_connect(*a, **k):
    conn = _connect(*a, **k)
    pids = getattr(_local, "pids", None)
    if pids is not None:
        pids.append(conn.info.backend_pid)
    return conn


def install(monkeypatch):
    monkeypatch.setattr(psycopg, "connect", _tracking_connect)


class Op:
    """One complete operation in its own thread; ``pids`` are the backends it uses."""

    def __init__(self, fn, pids=()):
        self.pids = list(pids)
        self.result, self.error, self.done = None, None, threading.Event()
        threading.Thread(target=self._run, args=(fn,), daemon=True).start()

    def _run(self, fn):
        _local.pids = self.pids
        try:
            self.result = fn()
        except BaseException as e:  # noqa: BLE001 (re-raised in get)
            self.error = e
        finally:
            _local.pids = None
            try:
                from django.db import connections
                connections.close_all()  # the thread's Django connections end with it
            except Exception:  # noqa: BLE001, S110
                pass
            self.done.set()

    def get(self, timeout=30):
        assert self.done.wait(timeout), "the operation did not finish"
        if self.error is not None:
            raise self.error
        return self.result


def blocked(op, holder_pid):
    """True when one of ``op``'s backends is reported blocked by exactly ``holder_pid``."""
    if not op.pids:
        return False
    return bool(super_sql("SELECT 1 FROM pg_stat_activity WHERE pid = ANY (%s) AND %s = ANY (pg_blocking_pids(pid))",
                          [list(op.pids), holder_pid]))
