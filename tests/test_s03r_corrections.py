"""Corrections for TFAI-MVP-REV-CHATGPT-011 (S03R-01…S03R-07), each failure tested separately.
Synthetic companies only. Direct runtime SQL stands for a defective or bypassing caller: the database
must still refuse (financially critical invariants, FSD 0.3 I-04/I-05/I-06/I-13, D2-R, FC-05.06)."""
import uuid

import psycopg
import pytest
from skills.adapters import MockA

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user
from .mcp import call, code, ok, settle
from .test_b03_membership import create_self, grant
from .test_b05_banking import BANK_MAP
from .test_b06_proposals import LINES, approved, decide, designate, get, proposal


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_s03r")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "OWNER-A2", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A S03R Synthetic")
    for k, role in (("OWNER-A2", "OWNER"), ("USER-A", "USER"), ("CPA-A", "CPA")):
        add_member(a, u[k])
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = settle(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    mapping = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    fx = {"u": u, "A": a, "acct": acct, "map": mapping, "n": [0]}
    designate(fx)
    return fx


def commit_fails(user, company, *stmts):
    """Run ``stmts`` as the runtime role in one transaction; return the refusal raised (at COMMIT at the latest)."""
    with pytest.raises(psycopg.Error) as e:
        with app_tx(user=user, company=company) as conn:
            for sql, params in stmts:
                conn.execute(sql, params)
    return e.value.diag.message_primary or str(e.value)


def attested(fx, key=None):
    p = approved(fx)
    return ok(fx["u"]["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=p["proposal_id"],
              lock_version=p["lock_version"], external_key=key or f"JE-{uuid.uuid4().hex[:6]}")


def actionable(pid):
    return super_sql("SELECT id FROM tfai_confirmation WHERE proposal_id = %s AND decision = 'APPROVE' "
                     "AND superseded_at IS NULL AND consumed_at IS NULL", [pid])[0][0]


BUMP = "UPDATE tfai_proposal SET status = %s, lock_version = lock_version + 1 WHERE id = %s"


# ---------------------------------------------------------------- S03R-01 commit-time invariants
@pytest.mark.tid("T05-22")
def test_s03r01_standalone_validity_event_is_refused(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    msg = commit_fails(u["OWNER-A"], a, (
        "INSERT INTO tfai_validity_event (company_id, proposal_id, reason, trigger_ref, actor_kind, actor_id, from_status, "
        "to_status) VALUES (%s, %s, 'PROFILE_CHANGED', 'forged', 'USER', %s, 'APPROVED_PENDING_POSTING', 'PENDING_APPROVAL')",
        [a, p["proposal_id"], u["OWNER-A"].pk]))
    assert "permission denied" in msg  # only the validity function writes events (with its supersession)
    assert get(fx, p["proposal_id"])["status"] == "APPROVED_PENDING_POSTING"


@pytest.mark.tid("T05-22")
def test_s03r01_attestation_without_consumption_and_transition_is_refused_at_commit(fx):
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    cid = actionable(p["proposal_id"])
    att = ("INSERT INTO tfai_posting_attestation (company_id, proposal_id, version_no, confirmation_id, designation_id, "
           "ledger_identity, external_key, actor_id) SELECT %s, %s, 1, %s, id, ledger_identity, %s, %s "
           "FROM tfai_ledger_designation WHERE company_id = %s AND superseded_at IS NULL")
    key = f"JE-{uuid.uuid4().hex[:6]}"
    assert commit_fails(u["USER-A"], a, (att, [a, p["proposal_id"], cid, key, u["USER-A"].pk, a])) == "E-INVARIANT-I13"
    # nor with the transition but without consuming the approval
    assert commit_fails(u["USER-A"], a, (att, [a, p["proposal_id"], cid, key, u["USER-A"].pk, a]),
                        (BUMP, ["POSTED_PENDING_VERIFICATION", p["proposal_id"]])) == "E-INVARIANT-I13"
    # nor in another actor's name
    assert "row-level security" in commit_fails(u["USER-A"], a, (att, [a, p["proposal_id"], cid, key, u["OWNER-A"].pk, a]))
    assert get(fx, p["proposal_id"])["status"] == "APPROVED_PENDING_POSTING"


@pytest.mark.tid("T05-22")
def test_s03r01_confirmation_consumed_by_an_unrelated_attestation_is_refused(fx):
    u, a = fx["u"], fx["A"]
    other = attested(fx)
    p = approved(fx)
    cid = actionable(p["proposal_id"])
    msg = commit_fails(u["OWNER-A"], a,
                       ("UPDATE tfai_confirmation SET consumed_at = now(), consumed_by_attestation_id = %s WHERE id = %s",
                        [other["attestation_id"], cid]),
                       (BUMP, ["POSTED_PENDING_VERIFICATION", p["proposal_id"]]))
    assert msg == "E-INVARIANT-I13"


@pytest.mark.tid("T05-22")
def test_s03r01_confirmation_superseded_by_another_proposals_event_is_refused(fx):
    u, a = fx["u"], fx["A"]
    q = approved(fx)
    cur = get(fx, q["proposal_id"])
    ok(u["USER-A"], "proposal_revise", company_id=a, proposal_id=q["proposal_id"], lock_version=cur["lock_version"],
       content={"entry_date": "2026-03-15", "memo": "Synthetic revised", "lines": LINES})  # writes q's own event
    ev = super_sql("SELECT id FROM tfai_validity_event WHERE proposal_id = %s", [q["proposal_id"]])[0][0]
    p = approved(fx)
    cid = actionable(p["proposal_id"])
    msg = commit_fails(u["OWNER-A"], a,
                       ("UPDATE tfai_confirmation SET superseded_at = now(), superseded_reason = 'VERSION_CHANGED', "
                        "superseded_by_event_id = %s WHERE id = %s", [ev, cid]),
                       (BUMP, ["PENDING_APPROVAL", p["proposal_id"]]))
    assert msg == "E-INVARIANT-I13"


@pytest.mark.tid("T05-22")
def test_s03r01_rejection_needs_its_reject_record_and_approval_its_exact_hashes(fx):
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    assert commit_fails(u["OWNER-A"], a, (BUMP, ["REJECTED", p["proposal_id"]])) == "E-INVARIANT-I13"
    ins = ("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, "
           "decision, actor_id) SELECT company_id, proposal_id, version_no, %s, %s, 'APPROVE', %s "
           "FROM tfai_proposal_version WHERE proposal_id = %s")
    good_content = super_sql("SELECT content_sha256 FROM tfai_proposal_version WHERE proposal_id = %s", [p["proposal_id"]])[0][0]
    good_profile = ok(u["OWNER-A"], "profile_get", company_id=a)["material_hash"]
    for content, profile in (("0" * 64, good_profile), (good_content, "0" * 64)):
        msg = commit_fails(u["OWNER-A"], a, (ins, [content, profile, u["OWNER-A"].pk, p["proposal_id"]]),
                           (BUMP, ["APPROVED_PENDING_POSTING", p["proposal_id"]]))
        assert msg == "E-INVARIANT-I13", (content[:4], profile[:4])
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"


@pytest.mark.tid("T05-22")
def test_rev013_s03r01_consumed_approval_must_leave_the_proposal_posted(fx):
    """REV-013 S03R-01: a correct attestation consuming its own approval, then a move back to PENDING_APPROVAL."""
    u, a = fx["u"], fx["A"]
    p = approved(fx)
    cid = actionable(p["proposal_id"])
    key = f"JE-{uuid.uuid4().hex[:6]}"
    att = ("INSERT INTO tfai_posting_attestation (company_id, proposal_id, version_no, confirmation_id, designation_id, "
           "ledger_identity, external_key, actor_id) SELECT %s, %s, 1, %s, id, ledger_identity, %s, %s "
           "FROM tfai_ledger_designation WHERE company_id = %s AND superseded_at IS NULL RETURNING id")
    with pytest.raises(psycopg.Error) as e:
        with app_tx(user=u["USER-A"], company=a) as conn:
            aid = conn.execute(att, [a, p["proposal_id"], cid, key, u["USER-A"].pk, a]).fetchone()[0]
            conn.execute("UPDATE tfai_confirmation SET consumed_at = now(), consumed_by_attestation_id = %s WHERE id = %s",
                         [aid, cid])
            conn.execute(BUMP, ["PENDING_APPROVAL", p["proposal_id"]])
    assert (e.value.diag.message_primary or str(e.value)) == "E-INVARIANT-I13"
    assert get(fx, p["proposal_id"])["status"] == "APPROVED_PENDING_POSTING"


@pytest.mark.tid("T05-22")
def test_rev013_d01_wrong_profile_approval_is_refused_without_a_status_change(fx):
    """REV-013 S03R-D01: an actionable approval with the right version and content but another profile hash."""
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    ins = ("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, "
           "decision, actor_id) SELECT company_id, proposal_id, version_no, content_sha256, %s, 'APPROVE', %s "
           "FROM tfai_proposal_version WHERE proposal_id = %s")
    msg = commit_fails(u["OWNER-A"], a, (ins, ["0" * 64, u["OWNER-A"].pk, p["proposal_id"]]))
    assert msg == "E-INVARIANT-I13"
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"


@pytest.mark.tid("T05-22")
def test_s03r01_owner_only_inserts_are_bound_to_the_authenticated_actor(fx, tmp_path):
    u, a = fx["u"], fx["A"]
    p = proposal(fx)
    other = u["OWNER-A2"].pk
    cases = [
        ("INSERT INTO tfai_confirmation (company_id, proposal_id, version_no, content_sha256, profile_material_hash, decision, "
         "actor_id) SELECT company_id, proposal_id, version_no, content_sha256, %s, 'REJECT', %s FROM tfai_proposal_version "
         "WHERE proposal_id = %s", ["x", other, p["proposal_id"]]),
        ("INSERT INTO tfai_profile_version (company_id, version_no, fields, material_hash, created_by) "
         "SELECT company_id, version_no + 100, fields, material_hash, %s FROM tfai_profile_version WHERE company_id = %s "
         "ORDER BY version_no DESC LIMIT 1", [other, a]),
        ("INSERT INTO tfai_ledger_designation (company_id, system_name, ledger_identity, readback_key, designated_by) "
         "VALUES (%s, 'Forged', 'forged-books', 'LEDGER_ENTRY_ID', %s)", [a, other]),
        ("INSERT INTO tfai_provider_policy (company_id, version_no, allowed_providers, allowed_categories, max_calls_per_task, "
         "actor_id) VALUES (%s, 99, '{MOCK_A}', '{AMOUNTS}', 1, %s)", [a, other]),
    ]
    cases.append(("INSERT INTO tfai_skill_activation (company_id, skill_version_id, spec_sha256, delta_sha256, actor_id) "
                  "VALUES (%s, %s, %s, %s, %s)", [a, str(uuid.uuid4()), "0" * 64, "0" * 64, other]))
    for sql, params in cases:
        assert "row-level security" in commit_fails(u["OWNER-A"], a, (sql, params)), sql[:40]
    # the same Owner acting in their own name is accepted (positive control)
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        conn.execute("INSERT INTO tfai_provider_policy (company_id, version_no, allowed_providers, allowed_categories, "
                     "max_calls_per_task, actor_id) VALUES (%s, 98, '{MOCK_A}', '{AMOUNTS}', 1, %s)", [a, u["OWNER-A"].pk])


# ---------------------------------------------------------------- S03R-02 validity changers vs approval/attestation
from .test_b06_concurrency import Held, concurrently, decide_args, finish, invariants  # noqa: E402
from .test_b07_ledger import company as ledger_company, posted, status  # noqa: E402


def profile_change(fx):
    return dict(company_id=fx["A"], fiscal_year_end="06-30", fiscal_period_start="2026-01-01", functional_currency="CAD")


def high_exception(fx, p):
    return dict(company_id=fx["A"], subject_type="SOURCE", subject_id=p["source_id"], code="BANK_DETAIL_CHANGE",
                note="synthetic: payee bank details changed")


@pytest.fixture(scope="module")
def cusers(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_s03r02")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    return {"u": u}


def designation_change(fx):
    return dict(company_id=fx["A"], system_name="Synthetic Books 2", ledger_identity="synthetic-books-2",
                readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=fx["lmap"])


@pytest.mark.tid("T05-17")
@pytest.mark.parametrize("change", ["profile", "exception", "designation"])
@pytest.mark.parametrize("first", ["approve", "change"])
def test_s03r02_approval_and_a_validity_change_serialize(cusers, change, first):
    """After WP-01 (FSD 1.0 FU-4) a profile or designation change takes effect when the user confirms the settings
    version, so the validity change that races the approval is settings_confirm."""
    fx = ledger_company(cusers)
    u = fx["u"]
    p = proposal(fx)
    if change == "exception":
        tool, args, who = "exception_raise", high_exception(fx, p), u["USER-A"]
    else:
        submit = (("profile_set", profile_change(fx)) if change == "profile"
                  else ("ledger_designate", designation_change(fx)))
        pend = ok(u["OWNER-A"], submit[0], **submit[1])["settings"]
        assert pend["state"] == "PENDING_CONFIRMATION"
        tool, args, who = "settings_confirm", dict(company_id=fx["A"], version_no=pend["version_no"],
                                                   content_sha256=pend["content_sha256"]), u["OWNER-A"]
    if first == "approve":
        held = Held(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
        t, box = concurrently(who, tool, **args)
    else:
        held = Held(who, tool, **args)
        t, box = concurrently(u["OWNER-A"], "proposal_decide", **decide_args(fx, p))
    assert held.res["ok"] and box["blocked"], (held.res, box)  # the second waits for the first to commit
    second = finish(held, t, box)
    st = invariants(p["proposal_id"])
    conf = super_sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s", [p["proposal_id"]])
    identity = super_sql("SELECT ledger_identity FROM tfai_ledger_designation WHERE company_id = %s AND superseded_at IS NULL",
                         [fx["A"]])[0][0]
    if first == "approve":  # the change sees the committed approval
        if change == "exception":
            assert second["ok"] and st == "PENDING_APPROVAL" and conf == [("EXCEPTION_RAISED",)]
        else:  # the impact list the user confirmed no longer holds (the proposal is approved now): shown again
            assert second["code"] == "E-SETTINGS-STALE" and second["field"] == "impact", second
            assert st == "APPROVED_PENDING_POSTING" and conf == [(None,)] and identity == fx["identity"]
            if change == "profile":  # confirmed again with the new impact list: the R0 re-confirmation applies
                again = ok(u["OWNER-A"], "profile_set", **profile_change(fx))["settings"]
                effects = {x["proposal_id"]: x["effect"] for x in again["impact"]["proposals"]}
                assert effects[p["proposal_id"]] == "RECONFIRMATION_REQUIRED"
                ok(u["OWNER-A"], "settings_confirm", company_id=fx["A"], version_no=again["version_no"],
                   content_sha256=again["content_sha256"])
                assert invariants(p["proposal_id"]) == "PENDING_APPROVAL"
                assert super_sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s",
                                 [p["proposal_id"]]) == [("PROFILE_CHANGED",)]
            else:  # a designation change waits for the pending posting
                assert code(u["OWNER-A"], "ledger_designate", **designation_change(fx)) == "E-LEDGER-PENDING"
    else:  # the approval sees the committed change
        if change == "exception":
            assert second["code"] == "E-EXC-OPEN" and st == "PENDING_APPROVAL" and conf == []
        else:  # the version was prepared under the previous material profile: revalidation first
            assert second["code"] == "E-VALIDATION" and st == "PENDING_APPROVAL" and conf == []


# ---------------------------------------------------------------- S03R-03 complete lineage and BILL/date checks
from .test_b05_banking import csv_bytes  # noqa: E402,F401
from .test_h1_sources import register  # noqa: E402


def submitted(fx, p):
    u, a = fx["u"], fx["A"]
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert v["valid"], v["problems"]
    return ok(u["USER-A"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=v["lock_version"])


def manual_event(fx):
    """An economic event whose only member is a manual record (its receipt is not a SOURCE member)."""
    u, a = fx["u"], fx["A"]
    receipt = register(u["USER-A"], a, f"Synthetic receipt {uuid.uuid4().hex[:6]}: 120.00 CAD\n".encode(),
                       f"r-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    m = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=receipt, date="2026-04-02", amount="120.00",
           currency="CAD", description="Synthetic cash purchase")["manual_record_id"]
    return ok(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE", members=[["MANUAL_RECORD", m]])["event_id"], receipt


@pytest.mark.tid("T05-12")
def test_s03r03_manual_record_receipt_is_a_proposal_subject(fx):
    u, a = fx["u"], fx["A"]
    ev, receipt = manual_event(fx)
    p = submitted(fx, ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
                         content={"entry_date": "2026-04-02", "lines": LINES}))
    r = decide(u["OWNER-A"], fx, p)
    assert r["ok"], r
    ok(u["USER-A"], "exception_raise", **dict(high_exception(fx, {"source_id": receipt})))
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"  # the approval lost effect
    assert super_sql("SELECT superseded_reason FROM tfai_confirmation WHERE proposal_id = %s",
                     [p["proposal_id"]]) == [("EXCEPTION_RAISED",)]


@pytest.mark.tid("T05-12")
def test_s03r03_bill_unpaid_evidence_is_kept_and_is_a_subject(fx):
    u, a = fx["u"], fx["A"]
    ev, _ = manual_event(fx)
    unpaid = register(u["USER-A"], a, b"Synthetic vendor bill: due 2026-05-01, balance owing 120.00\n",
                      f"bill-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind="BILL", economic_event_id=ev,
           content={"entry_date": "2026-04-02", "lines": LINES, "unpaid_evidence_source_id": unpaid})
    assert code(u["USER-A"], "proposal_revise", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                content={"entry_date": "2026-04-02", "lines": LINES}) == "E-INPUT-UNPAID-EVIDENCE"
    p = submitted(fx, p)
    ok(u["USER-A"], "exception_raise", **dict(high_exception(fx, {"source_id": unpaid})))
    assert decide(u["OWNER-A"], fx, p)["code"] in ("E-EXC-OPEN", "E-VALIDATION")  # the evidence is now disputed
    assert get(fx, p["proposal_id"])["status"] == "PENDING_APPROVAL"


@pytest.mark.tid("T05-07")
@pytest.mark.parametrize("entry_date,valid", [("2026-12-31", True), ("2027-01-01", False), ("2025-12-31", False)])
def test_s03r03_entry_date_must_lie_inside_the_fiscal_period(fx, entry_date, valid):
    u, a = fx["u"], fx["A"]
    ev, _ = manual_event(fx)
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
           content={"entry_date": entry_date, "lines": LINES})
    v = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    assert v["valid"] is valid and (("DATE_OUTSIDE_FISCAL_PERIOD" in v["problems"]) is not valid), v


# ---------------------------------------------------------------- S03R-04 statement identity, parsing, currency
from .test_b05_banking import CARD_MAP  # noqa: E402

HDR = ("date", "description", "amount", "ref")


def new_account(fx, kind="BANK", currency="CAD", company=None, user=None):
    return settle(user or fx["u"]["USER-A"], "account_register", company_id=company or fx["A"], kind=kind, currency=currency,
              institution="Synthetic Bank", display_name=f"Acct {uuid.uuid4().hex[:4]}", identifier="9876")["account_id"]


def csv_source(fx, rows, header=HDR, company=None, user=None, name=None):
    return register(user or fx["u"]["USER-A"], company or fx["A"], csv_bytes(header, rows),
                    name or f"s-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]


def import_args(fx, source, acct, mapping=None, opening="0.00", closing="0.00", company=None):
    return dict(company_id=company or fx["A"], source_id=source, account_id=acct, mapping_id=mapping or fx["map"],
                period_start="2026-05-01", period_end="2026-05-31", opening=opening, closing=closing)


def txn(statement):
    return super_sql("SELECT id::text, duplicate_of_id::text, effect, amount_minor FROM tfai_txn_line WHERE statement_id = %s "
                     "ORDER BY line_no", [statement])


ROWS = [("2026-05-02", "Synthetic coffee", "-4.50", ""), ("2026-05-02", "Synthetic coffee", "-4.50", "")]


@pytest.mark.tid("T03-07")
def test_s03r04_concurrent_reimport_of_the_same_file_is_serialized_per_account(fx):
    u = fx["u"]
    acct = new_account(fx)
    s1, s2 = csv_source(fx, ROWS, name="may.csv"), csv_source(fx, ROWS, name="may-again.csv")  # identical bytes
    held = Held(u["USER-A"], "statement_import", **import_args(fx, s1, acct, opening="9.00"))
    t, box = concurrently(u["USER-A"], "statement_import", **import_args(fx, s2, acct, opening="9.00"))
    assert held.res["ok"] and box["blocked"], (held.res, box)
    second = finish(held, t, box)
    first = txn(held.res["statement_id"])
    assert [r[1] for r in txn(second["statement_id"])] == [r[0] for r in first]  # each linked to its own occurrence
    assert all(r[1] is None for r in first)


@pytest.mark.tid("T03-07")
def test_s03r04_matching_lines_of_a_different_file_stay_distinct_candidates(fx):
    acct = new_account(fx)
    a1 = ok(fx["u"]["USER-A"], "statement_import", **import_args(
        fx, csv_source(fx, [("2026-05-03", "Synthetic wire 123456789", "-10.00", "R1")]), acct, opening="10.00"))
    masked_twin = csv_source(fx, [("2026-05-03", "Synthetic wire 987656789", "-10.00", "R1")])  # same masked text
    a2 = ok(fx["u"]["USER-A"], "statement_import", **import_args(fx, masked_twin, acct, opening="10.00"))
    (l2,) = txn(a2["statement_id"])
    assert l2[1] is None and super_sql("SELECT count(*) FROM tfai_exception WHERE subject_id = %s", [l2[0]])[0][0] == 0
    exact_twin = csv_source(fx, [("2026-05-03", "Synthetic wire 123456789", "-10.00", "R1"),
                                 ("2026-05-04", "Synthetic fee", "-1.00", "")])  # another file: not proof of a reimport
    a3 = ok(fx["u"]["USER-A"], "statement_import", **import_args(fx, exact_twin, acct, opening="11.00"))
    l3 = txn(a3["statement_id"])[0]
    assert l3[1] is None
    assert super_sql("SELECT code, risk, status, evidence_refs->>'candidate_of' FROM tfai_exception WHERE subject_id = %s",
                     [l3[0]]) == [("DUPLICATE_CANDIDATE", "HIGH", "OPEN", txn(a1["statement_id"])[0][0])]


@pytest.mark.tid("T03-03")
def test_s03r04_debit_and_credit_columns_are_validated_as_a_pair(fx):
    u, a = fx["u"], fx["A"]
    card = new_account(fx, kind="CARD")
    cmap = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=CARD_MAP)["mapping_id"]
    h = ("date", "description", "debit", "credit")
    good = csv_source(fx, [("2026-05-05", "Synthetic shop", "50.00", "0.00"), ("2026-05-06", "Synthetic refund", "", "5.00")], h)
    r = ok(u["USER-A"], "statement_import", **import_args(fx, good, card, cmap, closing="45.00"))
    assert r["balance_state"] == "BALANCED" and [(x[2], x[3]) for x in txn(r["statement_id"])] == \
        [("INCREASE", 5000), ("DECREASE", 500)]
    for bad in ([("2026-05-05", "Synthetic both", "5.00", "5.00")], [("2026-05-05", "Synthetic negative", "-5.00", "")],
                [("2026-05-05", "Synthetic negative", "", "-5.00")]):
        assert code(u["USER-A"], "statement_import", **import_args(fx, csv_source(fx, bad, h), card, cmap)) == "E-INPUT-AMOUNT"


@pytest.mark.tid("T03-03")
def test_s03r04_import_honours_source_kind_and_needs_a_profile(fx):
    u, a = fx["u"], fx["A"]
    doc = register(u["USER-A"], a, csv_bytes(HDR, ROWS), f"d-{uuid.uuid4().hex[:6]}.txt", "text/plain")["source_id"]
    assert code(u["USER-A"], "statement_import", **import_args(fx, doc, new_account(fx), opening="9.00")) == "E-INPUT-KIND"
    c = create_self(u["OWNER-A"], "CO-A3 No Profile Synthetic")
    acct = new_account(fx, company=c, user=u["OWNER-A"])
    m = ok(u["OWNER-A"], "mapping_create", company_id=c, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    s = csv_source(fx, ROWS, company=c, user=u["OWNER-A"])
    assert code(u["OWNER-A"], "statement_import", **import_args(fx, s, acct, m, opening="9.00", company=c)) == \
        "E-PROFILE-MISSING"


@pytest.mark.tid("T03-08")
def test_s03r04_functional_currency_comes_from_the_profile(fx):
    u = fx["u"]
    c = create_self(u["OWNER-A"], "CO-A4 USD Synthetic")
    settle(u["OWNER-A"], "profile_set", company_id=c, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="USD")
    m = ok(u["OWNER-A"], "mapping_create", company_id=c, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    out = {}
    for cur in ("CAD", "USD"):
        acct = new_account(fx, currency=cur, company=c, user=u["OWNER-A"])
        s = csv_source(fx, ROWS[:1], company=c, user=u["OWNER-A"])
        st = ok(u["OWNER-A"], "statement_import", **import_args(fx, s, acct, m, opening="4.50", company=c))["statement_id"]
        out[cur] = super_sql("SELECT code FROM tfai_exception WHERE subject_id = %s", [txn(st)[0][0]])
    assert out == {"CAD": [("FX_UNSUPPORTED",)], "USD": []}


@pytest.mark.tid("T03-07")
def test_s03r04_an_event_groups_members_of_one_currency_and_amount(fx):
    u, a = fx["u"], fx["A"]
    st = ok(u["USER-A"], "statement_import", **import_args(
        fx, csv_source(fx, [("2026-05-07", "Synthetic lunch", "-20.00", "")]), new_account(fx), opening="20.00"))
    (line,) = txn(st["statement_id"])
    receipt = register(u["USER-A"], a, f"Synthetic receipt {uuid.uuid4().hex[:6]}\n".encode(), "rcpt.txt")["source_id"]

    def manual(amount, currency):
        return ok(u["USER-A"], "manual_record_create", company_id=a, source_id=receipt, date="2026-05-07", amount=amount,
                  currency=currency, description="Synthetic lunch receipt")["manual_record_id"]
    usd, other = manual("20.00", "USD"), manual("21.00", "CAD")
    assert code(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE",
                members=[["TXN_LINE", line[0]], ["MANUAL_RECORD", usd]]) == "E-CURRENCY-MIX"
    assert code(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE",
                members=[["TXN_LINE", line[0]], ["MANUAL_RECORD", other]]) == "E-INPUT-MEMBERS"
    assert ok(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", line[0]]])["event_id"]


# ---------------------------------------------------------------- S03R-05 machine-readable CSV binds the original bytes
import hashlib  # noqa: E402

from . import h2  # noqa: E402
from .test_b07_ledger import ledger_csv  # noqa: E402


def sha(b):
    return hashlib.sha256(b).hexdigest()


def reg(user, company, data, kind, text, media="text/csv"):
    """H-2: candidate, then the Owner-run verifier's commit with ``text`` as the verifier's decoded text."""
    return h2.verify(user, company, data, f"x-{uuid.uuid4().hex[:6]}.csv", media=media, kind=kind, text=text)


@pytest.mark.tid("T03-03")
@pytest.mark.parametrize("kind", ["STATEMENT_CSV", "LEDGER_SNAPSHOT"])
def test_s03r05_csv_text_other_than_the_original_bytes_is_refused(cusers, kind):
    fx = ledger_company(cusers)
    usr, a = fx["u"]["USER-A"], fx["A"]
    data = csv_bytes(HDR, [("2026-05-02", f"Synthetic coffee {uuid.uuid4().hex[:4]}", "-4.50", "")])
    for text in (data.decode() + "\n", data.decode().replace("-4.50", "-0.45")):  # other size, other bytes
        res = reg(usr, a, data, kind, text)
        assert (res["integrity"], res["reason"]) == ("REJECTED", "E-VERIFY-TEXT")
    assert reg(usr, a, data, kind, data.decode())["ok"]
    note = f"%PDF-1.4 synthetic note {uuid.uuid4().hex[:4]} -4.50".encode()  # a document's text stays evidence only
    assert reg(usr, a, note, "DOCUMENT", "read by the verifier: 4.50", media="application/pdf")["ok"]


@pytest.mark.tid("T03-03")
def test_s03r05_importers_fail_closed_on_text_not_bound_to_the_original(cusers):
    fx = ledger_company(cusers)
    usr, a = fx["u"]["USER-A"], fx["A"]
    stmt = csv_bytes(HDR, [("2026-05-02", f"Synthetic coffee {uuid.uuid4().hex[:4]}", "-4.50", "")])
    snap = ledger_csv([("JE-1", "", "2026-03-15", "6200 Office", "120.00", "", "")])
    s1 = reg(usr, a, stmt, "STATEMENT_CSV", stmt.decode())["source_id"]
    s2 = reg(usr, a, snap, "LEDGER_SNAPSHOT", snap.decode())["source_id"]
    for data in (stmt, snap):  # a legacy or altered text row: its body no longer hashes to its key
        super_sql("UPDATE tfai_source_text SET body = replace(replace(body, '4.50', '0.45'), '120.00', '12.00') "
                  "WHERE company_id = %s AND sha256 = %s", [a, sha(data)])
    assert code(usr, "statement_import", **import_args(fx, s1, fx["acct"], fx["map"], closing="-4.50", company=a)) == \
        "E-INPUT-SOURCE-TEXT"
    assert code(usr, "snapshot_import", company_id=a, source_id=s2, as_of=str(super_sql(
        "SELECT uploaded_at FROM tfai_source_record WHERE id = %s", [s2])[0][0]), coverage_basis="DECLARED",
        period_start="2026-03-01", period_end="2026-03-31") == "E-INPUT-SOURCE-TEXT"
    body = "forged text"
    msg = commit_fails(usr, a, ("INSERT INTO tfai_source_text (company_id, sha256, body, char_count) VALUES (%s, %s, %s, %s)",
                                [a, "0" * 64, body, len(body)]))
    assert "E-INPUT-SOURCE-TEXT" in msg


# ---------------------------------------------------------------- S03R-06 contradictory keys and stable entry identity
from .test_b07_ledger import KEY_GROUP, MEMO_GROUP, entry, result_for, snapshot  # noqa: E402


@pytest.mark.tid("T04-29")
def test_s03r06_memo_mode_entry_carrying_another_external_key_mismatches(cusers):
    fx = ledger_company(cusers, readback_key="TFAI_REFERENCE_IN_MEMO", spec=KEY_GROUP)
    att = posted(fx, key="JE-A1")
    r = result_for(snapshot(fx, entry(key="JE-OTHER", group="G1", memo=att["token"])), att)
    assert (r["result"], r["mismatch_fields"]) == ("MISMATCH", ["key"])
    assert result_for(snapshot(fx, entry(key="JE-A1", group="G2", memo=att["token"])), att)["result"] == "MATCH"


@pytest.mark.tid("T04-29")
def test_s03r06_an_entry_verified_under_another_identity_form_is_not_verified_again(cusers):
    fx = ledger_company(cusers)  # entry identity by external key
    u = fx["u"]
    att1 = posted(fx, key="JE-R1")
    assert result_for(snapshot(fx, entry("JE-R1")), att1)["result"] == "MATCH"
    memo_map = ok(u["USER-A"], "mapping_create", company_id=fx["A"], kind="LEDGER_SNAPSHOT", spec=MEMO_GROUP)["mapping_id"]
    settle(u["OWNER-A"], "ledger_designate", company_id=fx["A"], system_name="Synthetic Books", ledger_identity=fx["identity"],
       readback_key="TFAI_REFERENCE_IN_MEMO", snapshot_mapping_id=memo_map)
    att2 = posted(fx, key="JE-R2")
    # the same ledger entry, now identified only by its journal group and carrying the second token
    r = result_for(snapshot(fx, entry(group="JE-R1", memo=att2["token"])), att2)
    assert r["result"] == "UNSUPPORTED", r  # prior identity cannot be compared: never assumed distinct
    assert status(att2["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


# ---------------------------------------------------------------- S03R-07 real clock and serialized policy/skill changes
import datetime  # noqa: E402
import time  # noqa: E402

from .conftest import super_dsn  # noqa: E402
from .test_b10_skills import result, run_row, skill_company, start, task  # noqa: E402


@pytest.fixture
def sx(cusers):
    super_sql("DELETE FROM tfai_clock_override")
    yield skill_company(cusers, members=(("USER-A", "USER"), ("CPA-A", "CPA")))
    super_sql("DELETE FROM tfai_clock_override")


def proposals_of(a):
    return super_sql("SELECT count(*) FROM tfai_proposal WHERE company_id = %s AND origin = 'SKILL'", [a])[0][0]


@pytest.mark.tid("T09-17")
def test_s03r07_a_result_that_waited_past_the_lease_is_abandoned(sx):
    s = start(sx, task(sx))
    super_sql("UPDATE tfai_task_run SET lease_expires_at = clock_timestamp() + interval '1.5 seconds' WHERE id = %s",
              [s["run_id"]])
    holder = psycopg.connect(super_dsn())  # another writer holds the task across the lease expiry
    holder.execute("SELECT 1 FROM tfai_task WHERE id = (SELECT task_id FROM tfai_task_run WHERE id = %s) FOR UPDATE",
                   [s["run_id"]])
    t, box = concurrently(sx["u"]["USER-A"], "task_run_result", company_id=sx["A"], run_id=s["run_id"], epoch=s["epoch"],
                          output={"drafts": []})
    time.sleep(2.0)
    holder.commit()
    holder.close()
    t.join(15)
    res = box["r"]
    assert box["blocked"] and (res["accepted"], res["run_status"], res["reason"]) == (False, "ABANDONED", "LEASE_EXPIRED")
    assert proposals_of(sx["A"]) == 0


# WP-00 (FSD 1.0 FU-35, D-04 item 14): provider_policy_set is removed and no product path changes the provider policy,
# so the R0 races between a policy change and a run are retired: the "policy" case of
# test_s03r07_a_policy_or_skill_change_and_a_result_serialize, test_s03r07_a_result_in_flight_holds_back_the_policy_change
# and test_s03r07_a_start_waits_for_a_policy_change_in_flight (T09-14). The Skill-version race is kept.
@pytest.mark.tid("T09-14")
def test_s03r07_a_skill_change_and_a_result_serialize(sx):
    from skills.adapters import MockA
    s = start(sx, task(sx))
    out = MockA().invoke(s["request"])["output"]
    res_args = dict(company_id=sx["A"], run_id=s["run_id"], epoch=s["epoch"], output=out)
    v2 = ok(sx["owner"], "skill_draft", company_id=sx["A"], template_key="TXN_CATEGORIZE_V1")["skill_version_id"]
    d = ok(sx["owner"], "skill_delta", company_id=sx["A"], skill_version_id=v2)
    held = Held(sx["owner"], "skill_activate", company_id=sx["A"], skill_version_id=v2,
                delta_sha256=d["delta_sha256"])  # the change is in flight
    t, box = concurrently(sx["u"]["USER-A"], "task_run_result", **res_args)
    assert held.res["ok"] and box["blocked"], (held.res, box)
    res = finish(held, t, box)
    assert (res["run_status"], res["reason"]) == ("REJECTED_STALE", "SKILL_VERSION")
    assert proposals_of(sx["A"]) == 0


@pytest.mark.tid("T09-13")
def test_rev013_s03r07_only_the_initiating_connection_relays_a_live_run(sx):
    """REV-013 S03R-07: the original rule is kept: the initiating session (the logical connection the run was
    started through), not merely the same user, writes a live run's result."""
    from .mcp import connect
    s = start(sx, task(sx))
    assert result(sx, s, who="CPA-A")["code"] == "E-RUN-STALE"  # another member
    second = connect(sx["u"]["USER-A"])  # a second, valid connection of the same user
    out = MockA().invoke(s["request"])["output"]
    assert call(second, "task_run_result", company_id=sx["A"], run_id=s["run_id"], epoch=s["epoch"],
                output=out)["code"] == "E-RUN-STALE"
    assert run_row(s["run_id"])[0] == "RUNNING"
    assert result(sx, s, who="USER-A")["accepted"] is True  # the initiating connection


@pytest.mark.tid("T05-17")
def test_s03r02_designation_that_waited_for_a_profile_change_keeps_that_change(cusers):
    fx = ledger_company(cusers)
    u = fx["u"]
    held = Held(u["OWNER-A"], "profile_set", company_id=fx["A"], fiscal_year_end="06-30", fiscal_period_start="2026-01-01",
                functional_currency="CAD")
    t, box = concurrently(u["OWNER-A"], "ledger_designate", **designation_change(fx))
    assert held.res["ok"] and box["blocked"], (held.res, box)
    second = finish(held, t, box)
    assert second["ok"], second
    # WP-01: the designation's version is built on the pending profile version it read after the lock (its base),
    # so confirming it applies both
    v = second["settings"]
    assert v["base_version_no"] == held.res["settings"]["version_no"]
    ok(u["OWNER-A"], "settings_confirm", company_id=fx["A"], version_no=v["version_no"], content_sha256=v["content_sha256"])
    prof = ok(u["OWNER-A"], "profile_get", company_id=fx["A"])
    assert prof["fields"]["fiscal_year_end"] == "06-30", prof
    assert prof["designation"]["ledger_identity"] == "synthetic-books-2"


@pytest.mark.tid("T05-17")
def test_rev013_s03r02_designation_waits_for_an_attestation_in_flight(cusers):
    """REV-013 S03R-02: a redesignation waits for an attestation in flight and then sees the pending posting.
    (Designation first cannot hold while an approval is pending: it is refused E-LEDGER-PENDING at once; the
    approve-versus-designation orders are test_s03r02_approval_and_a_validity_change_serialize.)"""
    fx = ledger_company(cusers)
    u = fx["u"]
    p = approved(fx)
    held = Held(u["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=p["proposal_id"],
                lock_version=p["lock_version"], external_key=f"JE-{uuid.uuid4().hex[:6]}")
    t, box = concurrently(u["OWNER-A"], "ledger_designate", company_id=fx["A"], system_name="Synthetic Books 2",
                          ledger_identity="synthetic-books-2", readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=fx["lmap"])
    assert held.res["ok"] and box["blocked"], (held.res, box)
    second = finish(held, t, box)
    identity = super_sql("SELECT ledger_identity FROM tfai_ledger_designation WHERE company_id = %s AND superseded_at IS NULL",
                         [fx["A"]])[0][0]
    st = super_sql("SELECT status FROM tfai_proposal WHERE id = %s", [p["proposal_id"]])[0][0]
    assert second["code"] == "E-LEDGER-PENDING" and identity == fx["identity"] and st == "POSTED_PENDING_VERIFICATION"


@pytest.mark.tid("T04-29")
def test_rev013_s03r06_group_keys_from_another_export_field_are_not_comparable(cusers):
    """REV-013 S03R-06: the same ledger, redesignated to group by another export field. A group key from another
    field is not the same identifier namespace, so the earlier verification cannot be ruled out: UNSUPPORTED."""
    fx = ledger_company(cusers, spec=KEY_GROUP)  # entry ID column and journal group column
    u = fx["u"]
    att1 = posted(fx, key="JE-N1")
    assert result_for(snapshot(fx, entry("JE-N1", group="G100")), att1)["result"] == "MATCH"
    other_field = dict(KEY_GROUP)
    other_field.pop("external_key_column")
    other_field["group_column"] = "entry_id"  # groups now come from another export field
    m = ok(u["USER-A"], "mapping_create", company_id=fx["A"], kind="LEDGER_SNAPSHOT", spec=other_field)["mapping_id"]
    settle(u["OWNER-A"], "ledger_designate", company_id=fx["A"], system_name="Synthetic Books", ledger_identity=fx["identity"],
       readback_key="TFAI_REFERENCE_IN_MEMO", snapshot_mapping_id=m)
    att2 = posted(fx, key="JE-N2")
    r = result_for(snapshot(fx, entry("BATCH-A100", group="", memo=att2["token"])), att2)
    assert r["result"] == "UNSUPPORTED", r
    # the same field on both sides stays comparable: an unrelated new entry still verifies
    fx2 = ledger_company(cusers, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_GROUP)
    a1 = posted(fx2)
    assert result_for(snapshot(fx2, entry(group="J1", memo=a1["token"])), a1)["result"] == "MATCH"
    a2 = posted(fx2)
    assert result_for(snapshot(fx2, entry(group="J2", memo=a2["token"])), a2)["result"] == "MATCH"
