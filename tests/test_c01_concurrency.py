"""S01R-01 / S01R-02 (REV-CHATGPT-006): account deactivation vs membership changes under concurrency.

Every scenario uses independent connections. Interleavings are made
deterministic by holding one transaction open and waiting until the competing
backend is observed blocked on a lock (pg_stat_activity), or by forcing the
deferred backstops to run inside the transaction (SET CONSTRAINTS ALL
IMMEDIATE). No sleep-only ordering. Lock protocol: docs/design/TFAI_C01_Lock_Protocol.md.

WP-00 (FSD 1.0 FU-35, D-04): the runtime can no longer invite, accept or change a
membership, so these R0 scenarios are retired: T01-24 invitation by, and acceptance
by, an account deactivated while waiting; T01-29 acceptance of an invitation whose
inviter became inactive; T01-29 promotion racing deactivation (every membership is
OWNER). The actor-recheck, owner-set-growth and no-deadlock scenarios now drive the
remaining paths: company creation (actor lock), a company writer's weak lock, and a
direct superuser revocation.
"""
import threading
import time

import psycopg
import pytest

from .conftest import app_dsn, migrator_dsn, super_dsn, super_sql
from .fixtures import add_member, make_user
from .test_b03_membership import create_self, grant, membership_id

DEADLOCK = "40P01"


# ---------------------------------------------------------------- helpers
def owners_company(tmp_path, label, n_owners=2, members=()):
    """Company whose creator and n_owners-1 harness-added accounts are Owners (FU-35: one role)."""
    first = make_user(f"{label}-O1", tmp_path)
    grant(first, "COMPANY_CREATE")
    cid = create_self(first, f"CO-{label} Synthetic")
    owners = [first]
    for i in range(2, n_owners + 1):
        o = make_user(f"{label}-O{i}", tmp_path)
        add_member(cid, o)
        owners.append(o)
    extra = {}
    for mlabel, role in members:
        m = make_user(f"{label}-{mlabel}", tmp_path)
        add_member(cid, m)
        extra[mlabel] = m
    return cid, owners, extra


def ctx(conn, user, company=None):
    conn.execute("SELECT set_config('app.user_id', %s, true)", [str(user.pk)])
    if company is not None:
        conn.execute("SELECT set_config('app.company_id', %s, true)", [str(company)])


def wait_blocked(pid, timeout=10.0):
    end = time.time() + timeout
    while time.time() < end:
        if super_sql("SELECT wait_event_type FROM pg_stat_activity WHERE pid = %s", [pid]) == [("Lock",)]:
            return True
        time.sleep(0.02)
    return False


class Background:
    """Run fn(conn) on its own connection in a thread; expose backend pid and outcome."""

    def __init__(self, dsn, fn):
        self.out = {}
        self.conn = psycopg.connect(dsn)
        self.pid = self.conn.info.backend_pid
        self.thread = threading.Thread(target=self._run, args=(fn,))
        self.thread.start()

    def _run(self, fn):
        try:
            with self.conn.transaction():
                fn(self.conn)
            self.out["result"] = "OK"
        except psycopg.Error as exc:
            self.out["result"] = exc.diag.message_primary
            self.out["sqlstate"] = exc.sqlstate
        finally:
            self.conn.close()

    def join(self):
        self.thread.join(20)
        assert not self.thread.is_alive(), "background transaction did not finish"
        return self.out.get("result"), self.out.get("sqlstate")


def deactivate(conn, user):
    conn.execute("SELECT tfai_op_set_account_active(%s, false)", [user.pk])


def active_account_owners(cid):
    return super_sql(
        "SELECT count(*) FROM tfai_membership m JOIN auth_user u ON u.id = m.user_id "
        "WHERE m.company_id = %s AND m.role = 'OWNER' AND m.status = 'ACTIVE' AND u.is_active", [cid])[0][0]


def is_active(user):
    return super_sql("SELECT is_active FROM auth_user WHERE id = %s", [user.pk])[0][0]


# ---------------------------------------------------------------- S01R-01: actor rechecked after serialization
# FSD 1.0 FU-35 (D-04) removed membership_change, member_invite and invitation_accept. The
# R0 scenarios that drove those functions are retired (see the module docstring); the actor
# re-check is exercised through company creation, the remaining actor-locking path.
def create_company_as(conn, user, name):
    ctx(conn, user)
    return conn.execute("SELECT tfai_create_company(%s)", [name]).fetchone()[0]


def companies_created_by(user):
    return super_sql("SELECT id FROM tfai_company WHERE created_by_id = %s ORDER BY id", [user.pk])


@pytest.mark.tid("T01-24")
def test_actor_deactivated_while_waiting_for_the_account_lock_is_refused(tmp_path):
    cid, (o1, o2), _ = owners_company(tmp_path, "ACT1")
    before = companies_created_by(o1)
    op = psycopg.connect(migrator_dsn())
    deactivate(op, o1)  # holds the account row; O1 is not the last active-account Owner
    bg = Background(app_dsn(), lambda c: create_company_as(c, o1, "CO-ACT1 Late Synthetic"))
    assert wait_blocked(bg.pid), "creation did not wait for the deactivation"
    op.commit()
    op.close()
    assert bg.join()[0] == "E-AUTH-REQUIRED"
    assert companies_created_by(o1) == before


@pytest.mark.tid("T01-24")
def test_company_creation_first_then_deactivation_of_the_creator_waits_and_is_refused(tmp_path):
    cid, (o1, _), _ = owners_company(tmp_path, "ACT4")
    acc = psycopg.connect(app_dsn())
    new_cid = create_company_as(acc, o1, "CO-ACT4 New Synthetic")
    bg = Background(migrator_dsn(), lambda c: deactivate(c, o1))
    assert wait_blocked(bg.pid), "deactivation did not wait for the in-flight creation"
    acc.commit()
    acc.close()
    result, state = bg.join()
    assert result == "E-CONFLICT" and state != DEADLOCK  # the Owner set grew while it waited
    assert is_active(o1) is True and active_account_owners(new_cid) == 1


# ---------------------------------------------------------------- S01R-02: one lock protocol, both orders
@pytest.mark.tid("T01-29")
def test_direct_revocation_first_then_deactivation_of_the_remaining_owner_is_refused(tmp_path):
    """Revocation has no product path after FU-35; a direct superuser revocation still serializes."""
    cid, (o1, o2), _ = owners_company(tmp_path, "ORD1")
    t = psycopg.connect(super_dsn())
    t.execute("UPDATE tfai_membership SET status = 'REVOKED' WHERE id = %s", [membership_id(cid, o2)])
    t.execute("SET CONSTRAINTS ALL IMMEDIATE")  # the backstop takes the company lock now
    bg = Background(migrator_dsn(), lambda c: deactivate(c, o1))
    assert wait_blocked(bg.pid)
    t.commit()
    t.close()
    result, state = bg.join()
    assert result == "E-AUTH-LAST-OWNER-ACCOUNT" and state != DEADLOCK
    assert is_active(o1) is True and active_account_owners(cid) == 1


@pytest.mark.tid("T01-29")
def test_competing_operator_deactivations_of_the_last_two_owners(tmp_path):
    cid, (o1, o2), _ = owners_company(tmp_path, "ORD2")
    first = psycopg.connect(migrator_dsn())
    deactivate(first, o1)
    bg = Background(migrator_dsn(), lambda c: deactivate(c, o2))
    assert wait_blocked(bg.pid)
    first.commit()
    first.close()
    assert bg.join()[0] == "E-AUTH-LAST-OWNER-ACCOUNT"
    assert active_account_owners(cid) == 1


@pytest.mark.tid("T01-29")
def test_direct_superuser_deactivations_cannot_write_skew(tmp_path):
    """Two transactions each deactivate a different Owner; the backstop serializes on the company."""
    cid, (o1, o2), _ = owners_company(tmp_path, "SKEW")
    s1 = psycopg.connect(super_dsn())
    s1.execute("UPDATE auth_user SET is_active = false WHERE id = %s", [o1.pk])
    s1.execute("SET CONSTRAINTS ALL IMMEDIATE")  # backstop runs now and holds the company lock
    bg = Background(super_dsn(), lambda c: (
        c.execute("UPDATE auth_user SET is_active = false WHERE id = %s", [o2.pk]),
        c.execute("SET CONSTRAINTS ALL IMMEDIATE")))
    assert wait_blocked(bg.pid), "second backstop did not serialize on the company"
    s1.commit()
    s1.close()
    assert bg.join()[0] == "E-AUTH-LAST-OWNER"
    assert active_account_owners(cid) == 1


@pytest.mark.tid("T01-29")
def test_direct_owner_change_under_repeatable_read_is_refused(tmp_path):
    cid, (o1, o2), _ = owners_company(tmp_path, "RR")
    with psycopg.connect(super_dsn()) as c:
        c.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ
        with pytest.raises(psycopg.Error, match="E-ISOLATION"):
            with c.transaction():
                c.execute("UPDATE auth_user SET is_active = false WHERE id = %s", [o1.pk])
    assert is_active(o1) is True


@pytest.mark.tid("T01-29")
def test_multi_company_deactivation_orders_locks_without_deadlock(tmp_path):
    c_a, (u, a2), _ = owners_company(tmp_path, "MCA")
    c_b, (b1, b2), _ = owners_company(tmp_path, "MCB")
    add_member(c_b, u)
    first, second = sorted([c_a, c_b], key=lambda x: str(x))
    holder_owner = a2 if second == c_a else b1
    hold = psycopg.connect(app_dsn())
    ctx(hold, holder_owner, second)
    hold.execute("SELECT tfai_lock_company_for_write()")  # a company writer holds L1 (weak)
    bg = Background(migrator_dsn(), lambda c: deactivate(c, u))
    assert wait_blocked(bg.pid)
    hold.commit()
    hold.close()
    result, state = bg.join()
    assert result == "OK" and state != DEADLOCK
    assert is_active(u) is False


@pytest.mark.tid("T01-29")
def test_repeated_company_creation_vs_deactivation_of_the_creator_never_deadlocks(tmp_path):
    """Stress actor lock (creation) against the operator toggle with a barrier; either order is safe."""
    outcomes = []
    for i in range(12):
        cid, (o1, o2, o3), _ = owners_company(tmp_path, f"DL{i}", n_owners=3)
        barrier = threading.Barrier(2)
        res = {}

        def create():
            with psycopg.connect(app_dsn()) as c:
                try:
                    with c.transaction():
                        ctx(c, o1)
                        barrier.wait()
                        c.execute("SELECT tfai_create_company(%s)", [f"CO-DL{i} New Synthetic"])
                    res["create"] = "OK"
                except psycopg.Error as e:
                    res["create"] = e.sqlstate

        def deact():
            with psycopg.connect(migrator_dsn()) as c:
                try:
                    with c.transaction():
                        barrier.wait()
                        deactivate(c, o1)
                    res["deact"] = "OK"
                except psycopg.Error as e:
                    res["deact"] = e.sqlstate

        ts = [threading.Thread(target=create), threading.Thread(target=deact)]
        [t.start() for t in ts]
        [t.join(20) for t in ts]
        outcomes.append(res)
        assert not (res.get("create") == "OK" and res.get("deact") == "OK"), res
        for (company,) in companies_created_by(o1):
            assert active_account_owners(company) >= 1
    assert not any(DEADLOCK in r.values() for r in outcomes), outcomes


# ---------------------------------------------------------------- REV-CHATGPT-007 S01R-02-R
@pytest.mark.tid("T01-29")
def test_membership_company_and_user_identity_are_immutable(tmp_path):
    """Moving the only active Owner membership to another company must not orphan the old company."""
    c_a, (a1,), _ = owners_company(tmp_path, "IMMA", n_owners=1)
    c_b, (b1,), _ = owners_company(tmp_path, "IMMB", n_owners=1)
    mid = membership_id(c_a, a1)
    for sql, params in (("UPDATE tfai_membership SET company_id = %s WHERE id = %s", [c_b, mid]),
                        ("UPDATE tfai_membership SET user_id = %s WHERE id = %s", [b1.pk, mid])):
        with pytest.raises(psycopg.Error, match="E-MEMBERSHIP-IMMUTABLE"):
            super_sql(sql, params)
    assert super_sql("SELECT company_id, user_id FROM tfai_membership WHERE id = %s", [mid]) == [(c_a, a1.pk)]
    assert active_account_owners(c_a) == 1 and active_account_owners(c_b) == 1


@pytest.mark.tid("T01-29")
def test_owner_set_growth_between_enumeration_and_lock_is_refused_with_rollback(tmp_path):
    """Operator enumerates U's Owner companies, waits on one of them, U creates a company
    and that commits: the re-enumeration after locking refuses E-CONFLICT and changes nothing."""
    c1, (u, a1), _ = owners_company(tmp_path, "GROW1")
    hold = psycopg.connect(app_dsn())
    ctx(hold, a1, c1)
    hold.execute("SELECT tfai_lock_company_for_write()")  # a company writer holds L1 (weak)
    bg = Background(migrator_dsn(), lambda c: deactivate(c, u))
    assert wait_blocked(bg.pid), "operator did not wait on the enumerated company"
    with psycopg.connect(app_dsn()) as grow:  # commits while the operator waits
        grown = create_company_as(grow, u, "CO-GROW New Synthetic")
    hold.commit()
    hold.close()
    result, state = bg.join()
    assert result == "E-CONFLICT" and state != DEADLOCK
    assert is_active(u) is True and active_account_owners(grown) == 1
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE subject_ref = %s AND action = 'ACCOUNT_DEACTIVATED'",
                     [f"user:{u.pk}"])[0][0] == 0
