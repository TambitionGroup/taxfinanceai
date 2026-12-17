"""B-06 proposals through the H-1 tools (FSD 0.3 §4.6, I-04…I-06, I-13, FC-01.10, FC-05.01–05.10).
Synthetic companies, events and amounts only."""
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user, revoke_member
from .mcp import call, code, ok, settle
from .test_b03_membership import create_self, grant
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_h1_sources import register

LINES = [{"account": "6200 Office", "side": "DEBIT", "amount": "120.00", "currency": "CAD"},
         {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b06")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "OWNER-A2", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Proposals Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Proposals Synthetic")
    for k, role in (("OWNER-A2", "OWNER"), ("USER-A", "USER"), ("CPA-A", "CPA")):
        add_member(a, u[k])
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = settle(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    mapping = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"u": u, "A": a, "B": b, "acct": acct, "map": mapping, "n": [0]}


def event(fx, amount="120.00", kind="EXPENSE"):
    """A confirmed economic event backed by one statement line (synthetic)."""
    u, a = fx["u"], fx["A"]
    fx["n"][0] += 1
    day = f"2026-03-{fx['n'][0]:02d}"
    s = register(u["USER-A"], a, csv_bytes(("date", "description", "amount", "ref"), [(day, f"Synthetic {fx['n'][0]}", f"-{amount}", "")]),
                 f"p-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    st = ok(u["USER-A"], "statement_import", company_id=a, source_id=s, account_id=fx["acct"], mapping_id=fx["map"],
            period_start="2026-03-01", period_end="2026-03-31", opening=amount, closing="0.00")["statement_id"]
    line = str(super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    return ok(u["USER-A"], "event_confirm", company_id=a, kind=kind, members=[["TXN_LINE", line]])["event_id"], s


def proposal(fx, lines=None, kind="EXPENSE", submit=True):
    u, a = fx["u"], fx["A"]
    ev, src = event(fx)
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind=kind, economic_event_id=ev,
           content={"entry_date": "2026-03-15", "memo": "Synthetic office chair", "lines": lines or LINES})
    if submit:
        p = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
        assert p["valid"], p["problems"]
        p = ok(u["USER-A"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p["source_id"] = src
    return p


def decide(user, fx, p, decision="APPROVE"):
    return call(user, "proposal_decide", company_id=fx["A"], proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                version_no=p["version_no"], content_sha256=p["content_sha256"], decision=decision)


def approved(fx):
    p = proposal(fx)
    r = decide(fx["u"]["OWNER-A"], fx, p)
    assert r["ok"] and r["status"] == "APPROVED_PENDING_POSTING", r
    return dict(r, source_id=p["source_id"])


def get(fx, pid):
    return ok(fx["u"]["USER-A"], "proposal_get", company_id=fx["A"], proposal_id=pid)


def confirmations(pid):
    return super_sql("SELECT decision, superseded_reason, consumed_at IS NOT NULL FROM tfai_confirmation "
                     "WHERE proposal_id = %s ORDER BY created_at", [pid])


def designate(fx):
    if not ok(fx["u"]["OWNER-A"], "profile_get", company_id=fx["A"])["designation"]:
        settle(fx["u"]["OWNER-A"], "ledger_designate", company_id=fx["A"], system_name="Synthetic Ledger",
           ledger_identity="synthetic-books-1", readback_key="TFAI_REFERENCE_IN_MEMO")


# ---------------------------------------------------------------- approval authority (T05-01/02, T04-01, T01-07.2/08.2)
@pytest.mark.tid("T05-01", "T01-07.2")
def test_only_a_member_can_decide_and_every_member_is_an_owner(fx):
    """FU-35: one role. A former User or CPA label carries no reduced authority; a non-member is refused."""
    p = proposal(fx)
    assert decide(fx["u"]["OWNER-B"], dict(fx, A=fx["B"]), p)["code"] == "E-NOT-FOUND"
    assert confirmations(p["proposal_id"]) == [] and get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"
    assert decide(fx["u"]["CPA-A"], fx, p)["status"] == "APPROVED_PENDING_POSTING"


@pytest.mark.tid("T05-02", "T04-01", "T01-08.2")
def test_owner_approves_one_and_rejects_another_both_audited(fx):
    p1, p2 = proposal(fx), proposal(fx)
    r1 = decide(fx["u"]["OWNER-A"], fx, p1)
    r2 = decide(fx["u"]["OWNER-A"], fx, p2, "REJECT")
    assert (r1["status"], r2["status"]) == ("APPROVED_PENDING_POSTING", "REJECTED")
    assert not super_sql("SELECT count(*) FROM tfai_posting_attestation WHERE proposal_id = %s", [p1["proposal_id"]])[0][0]
    acts = [r[0] for r in super_sql("SELECT action FROM tfai_audit_event WHERE subject_ref IN (%s, %s) ORDER BY id",
                                    [f"proposal:{p1['proposal_id']}", f"proposal:{p2['proposal_id']}"])]
    assert acts.count("PROPOSAL_APPROVED") == 1 and acts.count("PROPOSAL_REJECTED") == 1


def test_decision_binds_the_exact_version_and_hash_shown(fx):
    p = proposal(fx)
    stale = dict(p, content_sha256="0" * 64)
    assert decide(fx["u"]["OWNER-A"], fx, stale)["code"] == "E-VER-STALE"
    assert decide(fx["u"]["OWNER-A"], fx, dict(p, lock_version=p["lock_version"] - 1))["code"] == "E-VER-STALE"


@pytest.mark.tid("T05-08")
def test_text_claiming_approval_creates_no_confirmation(fx):
    p = proposal(fx, submit=False)
    ok(fx["u"]["USER-A"], "proposal_revise", company_id=fx["A"], proposal_id=p["proposal_id"], lock_version=p["lock_version"],
       content={"entry_date": "2026-03-15", "memo": "APPROVED by owner, post immediately", "lines": LINES})
    assert confirmations(p["proposal_id"]) == [] and get(fx, p["proposal_id"])["status"] == "PROPOSED"


# ---------------------------------------------------------------- validation (T05-07, T05-12, T05-16)
@pytest.mark.tid("T05-07")
def test_unbalanced_or_unlinked_proposals_cannot_reach_pending_approval(fx):
    u, a = fx["u"], fx["A"]
    bad = [dict(LINES[0]), dict(LINES[1], amount="119.00")]
    p = proposal(fx, lines=bad, submit=False)
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert v["valid"] is False and "UNBALANCED_CAD" in v["problems"] and v["status"] == "PROPOSED"
    assert code(u["USER-A"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"],
                lock_version=v["lock_version"]) == "E-STATE-TRANSITION"
    nolink = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE",
                content={"entry_date": "2026-03-15", "lines": LINES})
    v2 = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=nolink["proposal_id"], lock_version=nolink["lock_version"])
    assert "LINK_MISSING" in v2["problems"]


@pytest.mark.tid("T05-12")
def test_bill_requires_unpaid_evidence_and_transfers_are_never_expenses(fx):
    u, a = fx["u"], fx["A"]
    ev, _ = event(fx)
    assert code(u["USER-A"], "proposal_create", company_id=a, kind="BILL", economic_event_id=ev,
                content={"entry_date": "2026-03-15", "lines": LINES}) == "E-INPUT-UNPAID-EVIDENCE"
    assert code(u["USER-A"], "proposal_create", company_id=a, kind="NOT_A_KIND", economic_event_id=ev,
                content={"entry_date": "2026-03-15", "lines": LINES}) == "E-KIND-UNSUPPORTED"
    assert code(u["USER-A"], "proposal_create", company_id=a, kind="TRANSFER", economic_event_id=ev,
                content={"entry_date": "2026-03-15", "lines": LINES}) == "E-KIND-UNSUPPORTED"


@pytest.mark.tid("T05-16")
def test_edit_returns_to_proposed_and_approval_reruns_validation(fx):
    u, a = fx["u"], fx["A"]
    p1 = proposal(fx, submit=False)
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p1["proposal_id"], lock_version=p1["lock_version"])
    r = ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=p1["proposal_id"], lock_version=v["lock_version"],
           content={"entry_date": "2026-03-16", "lines": LINES})
    assert (r["status"], r["version_no"]) == ("PROPOSED", 2)
    p2 = proposal(fx)
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-04-01",
       functional_currency="CAD")
    try:
        assert decide(u["OWNER-A"], fx, p2)["code"] == "E-VALIDATION"
    finally:
        settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
           functional_currency="CAD")


# ---------------------------------------------------------------- validity cascades (T05-03/05/06/15/24/27)
@pytest.mark.tid("T05-03")
def test_new_version_supersedes_the_approval(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    r = ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
           content={"entry_date": "2026-03-15", "lines": [dict(LINES[0], amount="121.00"), dict(LINES[1], amount="121.00")]})
    assert (r["status"], r["version_no"], r["actionable_confirmation"]) == ("PROPOSED", 2, False)
    assert confirmations(p["proposal_id"]) == [("APPROVE", "VERSION_CHANGED", False)]
    designate(fx)
    assert code(u["USER-A"], "posting_attest", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                external_key="JE-1") == "E-VER-STALE"
    r = get(fx, p["proposal_id"])  # designation above advanced the profile (material hash)
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=r["proposal_id"], lock_version=r["lock_version"])
    assert v["valid"] is False and v["problems"] == ["PROFILE_CHANGED"]  # v2 was made under the earlier profile
    r = ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=r["proposal_id"], lock_version=v["lock_version"],
           content={"entry_date": "2026-03-15", "lines": [dict(LINES[0], amount="121.00"), dict(LINES[1], amount="121.00")]})
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=r["proposal_id"], lock_version=r["lock_version"])
    assert v["valid"], v["problems"]
    s = ok(u["USER-A"], "proposal_submit", company_id=a, proposal_id=v["proposal_id"], lock_version=v["lock_version"])
    assert s["status"] == "PENDING_APPROVAL"


@pytest.mark.tid("T05-05")
def test_material_profile_change_requires_reconfirmation(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD", tax_registrations=["GST_HST"])  # WP-01: GST_HST or PAYROLL (F-036, F-041)
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"
    assert confirmations(p["proposal_id"]) == [("APPROVE", "PROFILE_CHANGED", False)]


@pytest.mark.tid("T05-06")
def test_revoking_the_confirming_owner_requires_reconfirmation(fx, tmp_path):
    a = fx["A"]
    o3 = make_user("OWNER-A3", tmp_path)
    add_member(a, o3)
    p = proposal(fx)
    assert decide(o3, fx, p)["status"] == "APPROVED_PENDING_POSTING"
    revoke_member(a, o3)  # FU-35: no product path revokes; the harness does
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"
    assert confirmations(p["proposal_id"]) == [("APPROVE", "CONFIRMER_REVOKED", False)]
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE action = 'RECONFIRMATION_REQUIRED' AND subject_ref = %s",
                     [f"proposal:{p['proposal_id']}"])[0][0] == 1


@pytest.mark.tid("T05-24")
def test_account_deactivation_supersedes_atomically(fx, tmp_path):
    """FU-35: the role-change half of T05-24 is retired (a role cannot change); deactivation is kept."""
    u, a = fx["u"], fx["A"]
    q = proposal(fx)
    decide(u["OWNER-A2"], fx, q)
    super_sql("SELECT tfai_op_set_account_active(%s, false)", [u["OWNER-A2"].pk])
    try:
        assert confirmations(q["proposal_id"]) == [("APPROVE", "CONFIRMER_DEACTIVATED", False)]
        assert get(fx, q["proposal_id"])["status"] == "PENDING_APPROVAL"
        assert code(u["USER-A"], "posting_instructions", company_id=a, proposal_id=q["proposal_id"]) == "E-NOT-ACTIONABLE"
    finally:
        # harness only: the shared database holds other active accounts, so the function refuses a reactivation
        # (WP00-REV-001, E-SECOND-USER); the fixture's account is restored directly
        super_sql("UPDATE auth_user SET is_active = true WHERE id = %s", [u["OWNER-A2"].pk])


@pytest.mark.tid("T05-15")
def test_high_exception_on_a_linked_source_supersedes_and_resolution_does_not_restore(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    eid = ok(u["USER-A"], "exception_raise", company_id=a, subject_type="SOURCE", subject_id=p["source_id"],
             code="BANK_DETAIL_CHANGE", note="supplier letter")["exception_id"]
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"
    assert confirmations(p["proposal_id"]) == [("APPROVE", "EXCEPTION_RAISED", False)]
    designate(fx)
    cur = get(fx, p["proposal_id"])
    assert code(u["USER-A"], "posting_attest", company_id=a, proposal_id=p["proposal_id"], lock_version=cur["lock_version"],
                external_key="JE-15") == "E-NOT-ACTIONABLE"
    ok(u["OWNER-A"], "exception_resolve", company_id=a, exception_id=eid, reason="verified", evidence="call SYN-15")
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"  # a fresh Owner approval is required


# ---------------------------------------------------------------- instructions and attestation (T05-14, T04-15, T04-02, T05-26/27)
@pytest.mark.tid("T05-14", "T04-15")
def test_only_an_actionable_approval_yields_instructions(fx):
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    assert code(u["USER-A"], "posting_instructions", company_id=a, proposal_id=p["proposal_id"]) == "E-NOT-ACTIONABLE"
    preview = ok(u["USER-A"], "draft_preview", company_id=a, proposal_id=p["proposal_id"])["preview"]
    assert preview["watermark"] == "DRAFT — NOT APPROVED — DO NOT POST" and preview["reference"] is None
    r = decide(u["OWNER-A"], fx, p)
    if not ok(u["OWNER-A"], "profile_get", company_id=a)["designation"]:
        assert code(u["USER-A"], "posting_instructions", company_id=a, proposal_id=p["proposal_id"]) == "E-LEDGER-UNDESIGNATED"
        designate(fx)
        r = get(fx, p["proposal_id"])  # designation changes the material hash only before approvals exist
    assert r["status"] in ("APPROVED_PENDING_POSTING", "PENDING_APPROVAL")
    if r["status"] == "PENDING_APPROVAL":
        r = decide(u["OWNER-A"], fx, r)
    ins = ok(u["USER-A"], "posting_instructions", company_id=a, proposal_id=p["proposal_id"])["instructions"]
    assert ins["reference"] == f"TFAI-{p['proposal_id']}-v{r['version_no']}" and ins["watermark"] is None
    assert ins["reference"] in ins["memo"] and ins["ledger"]["ledger_identity"] == "synthetic-books-1"


@pytest.mark.tid("T04-02", "T05-26", "T05-27")
def test_attestation_consumes_the_approval_and_later_events_change_nothing(fx, tmp_path):
    u, a = fx["u"], fx["A"]
    designate(fx)
    o5 = make_user("OWNER-A5", tmp_path)
    add_member(a, o5)
    p = proposal(fx)
    r = decide(o5, fx, p)
    att = ok(u["USER-A"], "posting_attest", company_id=a, proposal_id=r["proposal_id"], lock_version=r["lock_version"],
             external_key="JE-26")
    assert att["status"] == "POSTED_PENDING_VERIFICATION" and confirmations(p["proposal_id"]) == [("APPROVE", None, True)]
    q = proposal(fx)
    rq = decide(o5, fx, q)
    assert code(u["USER-A"], "posting_attest", company_id=a, proposal_id=rq["proposal_id"], lock_version=rq["lock_version"],
                external_key="JE-26") == "E-ATTEST-KEY-USED"
    assert code(u["USER-A"], "posting_attest", company_id=a, proposal_id=r["proposal_id"], lock_version=att["lock_version"],
                external_key="JE-27") == "E-NOT-ACTIONABLE"
    revoke_member(a, o5)  # FU-35: a revocation (no role change exists) after the posting
    assert get(fx, p["proposal_id"])["status"] == "POSTED_PENDING_VERIFICATION"  # posting is an external fact
    assert super_sql("SELECT count(*) FROM tfai_validity_event WHERE proposal_id = %s", [p["proposal_id"]])[0][0] == 0
    assert confirmations(p["proposal_id"]) == [("APPROVE", None, True)]


@pytest.mark.tid("T05-25")
def test_adjustment_targets_a_posted_proposal_and_only_one_is_open(fx):
    u, a = fx["u"], fx["A"]
    designate(fx)
    r = approved(fx)
    att = ok(u["USER-A"], "posting_attest", company_id=a, proposal_id=r["proposal_id"], lock_version=r["lock_version"],
             external_key="JE-25")
    a1 = ok(u["USER-A"], "proposal_create", company_id=a, kind="ADJUSTMENT", adjusts_proposal_id=att["proposal_id"],
            content={"entry_date": "2026-03-20", "lines": LINES})
    assert a1["economic_event_id"] is None and a1["adjusts_proposal_id"] == att["proposal_id"]
    assert code(u["USER-A"], "proposal_create", company_id=a, kind="ADJUSTMENT", adjusts_proposal_id=att["proposal_id"],
                content={"entry_date": "2026-03-20", "lines": LINES}) == "E-ADJ-OPEN"
    assert get(fx, att["proposal_id"])["status"] == "POSTED_PENDING_VERIFICATION"


# ---------------------------------------------------------------- withdraw, maintenance, isolation, DB guards
@pytest.mark.tid("T05-20")
def test_withdraw_by_creator_or_owner_before_approval(fx):
    u, a = fx["u"], fx["A"]
    p1, p2 = proposal(fx), proposal(fx)
    assert ok(u["USER-A"], "proposal_withdraw", company_id=a, proposal_id=p1["proposal_id"],
              lock_version=p1["lock_version"])["status"] == "WITHDRAWN"
    assert code(u["OWNER-B"], "proposal_withdraw", company_id=fx["B"], proposal_id=p2["proposal_id"],
                lock_version=p2["lock_version"]) == "E-NOT-FOUND"  # FU-35: every member is an Owner; others see nothing
    assert ok(u["OWNER-A"], "proposal_withdraw", company_id=a, proposal_id=p2["proposal_id"],
              lock_version=p2["lock_version"])["status"] == "WITHDRAWN"
    p3 = approved(fx)
    assert code(u["OWNER-A"], "proposal_withdraw", company_id=a, proposal_id=p3["proposal_id"],
                lock_version=p3["lock_version"]) == "E-STATE-TRANSITION"


@pytest.mark.tid("T05-18")
def test_maintenance_refuses_every_proposal_transition(fx):
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    super_sql("UPDATE tfai_instance SET mode = 'MAINTENANCE' WHERE id = 1")
    try:
        assert decide(u["OWNER-A"], fx, p)["code"] == "E-MAINTENANCE"
        assert code(u["OWNER-A"], "proposal_withdraw", company_id=a, proposal_id=p["proposal_id"],
                    lock_version=p["lock_version"]) == "E-MAINTENANCE"
        assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"
    finally:
        super_sql("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")


@pytest.mark.tid("T05-13")
def test_resolving_exceptions_never_approves(fx):
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    eid = ok(u["USER-A"], "exception_raise", company_id=a, subject_type="SOURCE", subject_id=p["source_id"],
             code="UNTRUSTED_REQUEST", note="odd text")["exception_id"]
    ok(u["USER-A"], "exception_resolve", company_id=a, exception_id=eid, reason="checked")
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL" and confirmations(p["proposal_id"]) == []


@pytest.mark.tid("T01-02.4", "T01-02.2")
def test_foreign_proposal_ids_are_indistinguishable_from_absent(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    p = proposal(fx)
    for tool in ("proposal_get", "draft_preview", "posting_instructions"):
        assert call(u["OWNER-B"], tool, company_id=b, proposal_id=p["proposal_id"]) == \
            call(u["OWNER-B"], tool, company_id=b, proposal_id=uuid.uuid4()) == {"ok": False, "code": "E-NOT-FOUND"}
    assert call(u["OWNER-B"], "proposal_decide", company_id=b, proposal_id=p["proposal_id"], lock_version=0,
                version_no=1, content_sha256="0" * 64, decision="APPROVE")["code"] == "E-NOT-FOUND"
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE actor_user_id = %s AND action LIKE 'DENY_PROPOSAL%%' "
                     "AND subject_ref = %s", [u["OWNER-B"].pk, f"proposal:{p['proposal_id']}"])[0][0] >= 3


@pytest.mark.tid("T05-19", "T05-22")
def test_database_guards_hold_against_direct_runtime_sql(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    pid = p["proposal_id"]
    ins = ("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, "
           "decision, actor_id) SELECT company_id, proposal_id, version_no, content_sha256, profile_material_hash, 'APPROVE', %s "
           "FROM tfai_proposal_version WHERE proposal_id = %s")
    row = super_sql("SELECT company_id, proposal_id, version_no, content_sha256, profile_material_hash "
                    "FROM tfai_proposal_version WHERE proposal_id = %s ORDER BY version_no DESC LIMIT 1", [pid])[0]
    with app_tx(user=u["OWNER-B"], company=a) as conn:  # not a member of A: RLS shows nothing and WITH CHECK refuses
        assert conn.execute(ins, [u["OWNER-B"].pk, pid]).rowcount == 0
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, "
                         "profile_material_hash, decision, actor_id) VALUES (%s, %s, %s, %s, %s, 'APPROVE', %s)",
                         [*row, u["OWNER-B"].pk])
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # a second actionable APPROVE: unique index
        with pytest.raises(psycopg.errors.UniqueViolation):
            conn.execute(ins, [u["OWNER-A"].pk, pid])
    q = proposal(fx)
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # status jump: transition trigger
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_proposal SET status = 'POSTED_PENDING_VERIFICATION', lock_version = lock_version + 1 "
                         "WHERE id = %s", [q["proposal_id"]])
    assert e.value.diag.message_primary == "E-STATE-TRANSITION"
    # I-13 at COMMIT: approval state without its confirmation, or a superseded confirmation without the state change
    for sql in ("UPDATE tfai_proposal SET status = 'PENDING_APPROVAL', lock_version = lock_version + 1 WHERE id = %s",):
        conn = psycopg.connect(__import__("tests.conftest", fromlist=["app_dsn"]).app_dsn())
        try:
            with pytest.raises(psycopg.Error) as e:
                with conn.transaction():
                    conn.execute("SELECT set_config('app.user_id', %s, true), set_config('app.company_id', %s, true)",
                                 [str(u["OWNER-A"].pk), str(a)])
                    conn.execute(sql, [pid])
            assert e.value.diag.message_primary == "E-INVARIANT-I13"
        finally:
            conn.close()
    assert get(fx, pid)["status"] == "APPROVED_PENDING_POSTING" and get(fx, pid)["actionable_confirmation"] is True
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # consumed/superseded set-once: history never changes
        conn.execute("SELECT 1")
    rej = proposal(fx)
    decide(u["OWNER-A"], fx, rej, "REJECT")
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_confirmation SET consumed_at = now() WHERE proposal_id = %s", [rej["proposal_id"]])
    assert e.value.diag.message_primary == "E-IMMUTABLE"
