"""B-15 invoice delivery evidence through the H-1 tools (FSD 0.3 FC-06.01–06.05, §4.7, FD03-05).
Synthetic invoices, ledgers and recipients only. The product never sends anything: the Owner attests
what happened outside it, and posting and payment states are independent of the delivery state."""
import re
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx
from .mcp import call, code, ok
from .test_b06_proposals import decide, proposal
from .test_b07_ledger import KEY_ONLY, company, event_line, ledger_csv, upload, uploaded_at
from .test_h1_sources import register

INV_LINES = [{"account": "1200 Receivables", "side": "DEBIT", "amount": "113.00", "currency": "CAD"},
             {"account": "4000 Revenue", "side": "CREDIT", "amount": "100.00", "currency": "CAD"},
             {"account": "2200 HST Payable", "side": "CREDIT", "amount": "13.00", "currency": "CAD"}]
HEADER = ("entry_id", "date", "account", "debit", "credit", "memo", "invoice", "tax")
INV_MAP = dict(KEY_ONLY, invoice_number_column="invoice", invoice_tax_column="tax")


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    from .test_b03_membership import create_self, grant
    from .fixtures import make_user
    tmp = tmp_path_factory.mktemp("fx_b15")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u, "B": create_self(u["OWNER-B"], "CO-B Delivery Synthetic")}


def books(users):
    return company(users, spec=INV_MAP, identity="synthetic-books-inv")


def rows(key, number, tax="13.00", date="2026-03-15", lines=None):
    out = []
    for ln in lines or INV_LINES:
        debit, credit = (ln["amount"], "") if ln["side"] == "DEBIT" else ("", ln["amount"])
        out.append((key, date, ln["account"], debit, credit, "Synthetic invoice line", number, tax))
    return out


def attested(fx, kind="INVOICE"):
    """An approved invoice proposal attested as posted (POSTED_PENDING_VERIFICATION)."""
    p = proposal(fx, lines=INV_LINES, kind=kind)
    r = decide(fx["u"]["OWNER-A"], fx, p)
    assert r["status"] == "APPROVED_PENDING_POSTING", r
    key = f"JE-{uuid.uuid4().hex[:6]}"
    att = ok(fx["u"]["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=r["proposal_id"],
             lock_version=r["lock_version"], external_key=key)
    return dict(att, key=key)


def readback(fx, entries):
    src = upload(fx, ledger_csv(entries, header=HEADER), "OWNER-A")
    return ok(fx["u"]["OWNER-A"], "snapshot_import", company_id=fx["A"], source_id=src, as_of=uploaded_at(src),
              coverage_basis="DECLARED", period_start="2026-03-01", period_end="2026-03-31")


def verified(fx, number="INV-1001", kind="INVOICE", **kw):
    att = attested(fx, kind)
    readback(fx, rows(att["key"], number, **kw))
    assert status(att["proposal_id"]) == "VERIFIED_POSTED"
    return att["proposal_id"]


def status(pid):
    return super_sql("SELECT status FROM tfai_proposal WHERE id = %s", [pid])[0][0]


def artifact(fx, who="USER-A"):
    data = f"Synthetic invoice artifact {uuid.uuid4().hex}\n".encode()
    return register(fx["u"][who], fx["A"], data, f"inv-{uuid.uuid4().hex[:6]}.txt", kind="INVOICE_ARTIFACT")["source_id"]


def prepare(fx, pid, who="USER-A", number="INV-1001", date="2026-03-15", total="113.00", tax="13.00", src=None):
    return call(fx["u"][who], "delivery_prepare", company_id=fx["A"], proposal_id=pid,
                artifact_source_id=src or artifact(fx), invoice_number=number, invoice_date=date, total=total, tax=tax)


def attest(fx, delivery_id, kind, who="OWNER-A", **kw):
    return call(fx["u"][who], "delivery_attest", company_id=fx["A"], delivery_id=delivery_id, kind=kind, **kw)


SENT = {"sent_at": "2026-03-16T10:00:00Z", "recipients": "ap@client.example.test"}


def get(fx, pid):
    return ok(fx["u"]["USER-A"], "delivery_get", company_id=fx["A"], proposal_id=pid)


def exc(subject_id):
    return sorted((r[0], r[1]) for r in super_sql(
        "SELECT code, risk FROM tfai_exception WHERE subject_type = 'INVOICE' AND subject_id = %s", [subject_id]))


def prepared(fx, number="INV-1001"):
    pid = verified(fx, number)
    r = prepare(fx, pid, number=number)
    assert r["ok"] and r["result"] == "MATCH" and r["delivery"]["state"] == "PREPARED", r
    return pid, r


# ---------------------------------------------------------------- FC-06.02 comparison (T04-08, T04-09)
@pytest.mark.tid("T04-08")
def test_each_differing_artifact_field_is_a_mismatch_without_delivery(users):
    fx = books(users)
    pid = verified(fx)
    cases = {"invoice_number": dict(number="INV-1002"), "invoice_date": dict(date="2026-03-14"),
             "total": dict(total="113.01"), "tax": dict(tax="12.99")}
    for field, kw in cases.items():
        r = prepare(fx, pid, **kw)
        assert r["ok"] and r["result"] == "MISMATCH" and r["mismatch_fields"] == [field], (field, r)
        assert r["delivery"] is None
    d = get(fx, pid)
    assert d["delivery"] is None and [c["result"] for c in d["comparisons"]] == ["MISMATCH"] * 4
    assert exc(d["invoice_of_record"]["invoice_of_record_id"]) == [("INVOICE_ARTIFACT_MISMATCH", "HIGH")] * 4
    # the number is compared normalized (case, surrounding and inner whitespace), the rest exactly
    assert prepare(fx, pid, number=" inv-1001 ")["result"] == "MATCH"


@pytest.mark.tid("T04-09")
def test_matching_artifact_prepares_the_delivery_and_preconditions_hold(users):
    fx = books(users)
    u, a = fx["u"], fx["A"]
    pending = attested(fx)
    assert code(u["USER-A"], "delivery_prepare", company_id=a, proposal_id=pending["proposal_id"],
                artifact_source_id=artifact(fx), invoice_number="INV-1001", invoice_date="2026-03-15", total="113.00",
                tax="13.00") == "E-STATE-TRANSITION"  # not yet verified as posted
    readback(fx, rows(pending["key"], "INV-1001"))
    expense = verified(fx, "INV-1009", kind="EXPENSE")
    assert prepare(fx, expense, number="INV-1009")["code"] == "E-INPUT-KIND"
    unnumbered = verified(fx, "")
    assert prepare(fx, unnumbered)["code"] == "E-INVOICE-UNNUMBERED"
    doc = register(u["USER-A"], a, b"Synthetic memo\n", f"memo-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    assert prepare(fx, pending["proposal_id"], src=doc)["code"] == "E-INPUT-SOURCE-KIND"
    assert prepare(fx, pending["proposal_id"], total="abc")["code"] == "E-INPUT-AMOUNT"
    assert prepare(fx, pending["proposal_id"], who="OWNER-B")["code"] == "E-NOT-FOUND"
    r = prepare(fx, pending["proposal_id"], who="CPA-A")  # any member prepares; only the Owner attests
    assert r["ok"] and r["result"] == "MATCH" and r["delivery"]["state"] == "PREPARED"
    d = get(fx, pending["proposal_id"])
    ior = d["invoice_of_record"]
    assert ior["invoice_number_norm"] == "INV-1001" and ior["ledger_identity"] == "synthetic-books-inv"
    assert d["ledger_fields"] == {"invoice_number": "INV-1001", "invoice_date": "2026-03-15", "total_minor": 11300,
                                  "tax_minor": 1300, "currency": "CAD"}
    assert d["delivery"]["prepared_by"] == u["CPA-A"].pk and d["proposal_status"] == "VERIFIED_POSTED"
    assert code(u["OWNER-B"], "delivery_get", company_id=users["B"], proposal_id=pending["proposal_id"]) == "E-NOT-FOUND"
    assert code(u["USER-A"], "delivery_prepare", company_id=a, proposal_id=pending["proposal_id"]) == "E-DELIVERY-EXISTS"


# ---------------------------------------------------------------- FC-06.03 Owner attestation (T04-10…T04-12)
@pytest.mark.tid("T04-10", "T04-11", "T04-12")
def test_only_the_owner_attests_and_a_repeat_is_duplicate_send(users):
    fx = books(users)
    pid, r = prepared(fx)
    did = r["delivery"]["delivery_id"]
    for who in ("CPA-A", "USER-A"):
        assert attest(fx, did, "SENT", who=who, **SENT)["code"] == "E-AUTH-ROLE"
    assert attest(fx, did, "SENT", sent_at="2026-03-16T10:00:00Z")["code"] == "E-INPUT-ATTESTATION"
    assert attest(fx, did, "SENT", recipients="x@client.example.test", sent_at="2999-01-01T00:00:00Z")["code"] \
        == "E-INPUT-ATTESTATION"
    first = attest(fx, did, "SENT", **SENT)
    assert first["ok"] and first["state"] == "SENT_OWNER_ATTESTED" and first["duplicate"] is False
    assert status(pid) == "VERIFIED_POSTED"  # posting state unchanged
    assert super_sql("SELECT count(*) FROM tfai_manual_match WHERE %s IN (left_id, right_id)",
                     [event_line(pid)])[0][0] == 0  # payment state unchanged: no match created
    again = attest(fx, did, "SENT", **SENT)
    assert again["ok"] and again["state"] == "SENT_OWNER_ATTESTED" and again["duplicate"] is True
    d = get(fx, pid)
    assert [x["kind"] for x in d["attestations"]] == ["SENT", "SENT"] and d["delivery"]["state"] == "SENT_OWNER_ATTESTED"
    assert d["attestations"][0]["recipients"] == "ap@client.example.test"
    assert ("DUPLICATE_SEND", "HIGH") in exc(d["invoice_of_record"]["invoice_of_record_id"])
    assert attest(fx, did, "OUTCOME_UNKNOWN")["code"] == "E-STATE-TRANSITION"


# ---------------------------------------------------------------- FC-06.04 / 06.05 (T04-13, T04-22)
@pytest.mark.tid("T04-13", "T04-22")
def test_unverified_delivery_has_no_send_path_and_evidence_attests_it(users):
    fx = books(users)
    pid, r = prepared(fx)
    did = r["delivery"]["delivery_id"]
    assert attest(fx, did, "OUTCOME_UNKNOWN", who="USER-A")["code"] == "E-AUTH-ROLE"
    assert attest(fx, did, "OUTCOME_UNKNOWN")["state"] == "DELIVERY_UNVERIFIED"
    # T04-13: no send or resend transition exists from DELIVERY_UNVERIFIED
    assert attest(fx, did, "SENT", **SENT)["code"] == "E-STATE-TRANSITION"
    assert attest(fx, did, "OUTCOME_UNKNOWN")["code"] == "E-STATE-TRANSITION"
    assert prepare(fx, pid)["code"] == "E-DELIVERY-EXISTS"
    assert attest(fx, did, "RESEND")["code"] == "E-INPUT-KIND"
    tools = [t for (t,) in super_sql("SELECT name FROM tfai_tool")]
    assert not [t for t in tools if re.search(r"send|deliver_now|dispatch|email", t)]
    assert get(fx, pid)["next_actions"] == ["delivery_attest:EVIDENCE"]
    # T04-22: evidence attestation needs an evidence source and ends SENT_OWNER_ATTESTED
    assert attest(fx, did, "EVIDENCE")["code"] == "E-INPUT-EVIDENCE"
    assert attest(fx, did, "EVIDENCE", evidence_source_id=str(uuid.uuid4()))["code"] == "E-INPUT-EVIDENCE"
    proof = register(fx["u"]["USER-A"], fx["A"], b"Synthetic delivery receipt\n", f"rcpt-{uuid.uuid4().hex[:6]}.txt")
    e = attest(fx, did, "EVIDENCE", evidence_source_id=proof["source_id"])
    assert e["ok"] and e["state"] == "SENT_OWNER_ATTESTED"
    d = get(fx, pid)
    assert [x["kind"] for x in d["attestations"]] == ["OUTCOME_UNKNOWN", "EVIDENCE"]
    assert d["attestations"][1]["evidence_source_id"] == proof["source_id"] and d["next_actions"] == []
    assert status(pid) == "VERIFIED_POSTED"
    # no transition returns to PREPARED, even through direct runtime SQL as the Owner
    with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
        with app_tx(fx["u"]["OWNER-A"], fx["A"]) as c:
            c.execute("UPDATE tfai_invoice_delivery SET state = 'PREPARED' WHERE id = %s", [did])
    with pytest.raises(psycopg.Error, match="permission denied"):
        with app_tx(fx["u"]["OWNER-A"], fx["A"]) as c:
            c.execute("UPDATE tfai_delivery_attestation SET kind = 'SENT' WHERE delivery_id = %s", [did])


# ---------------------------------------------------------------- FC-06.01 invoice of record (T04-21, T04-26, T04-27)
@pytest.mark.tid("T04-21")
def test_second_proposal_for_the_same_ledger_invoice_is_refused_and_linked(users):
    fx = books(users)
    p1, r1 = prepared(fx, "INV-2001")
    p2 = verified(fx, "inv -2001")  # another entry of the same ledger, same invoice number once normalized
    r2 = prepare(fx, p2, number="INV-2001")
    assert r2["ok"] is False and r2["code"] == "E-DELIVERY-EXISTS"
    ior = r1["invoice_of_record"]["invoice_of_record_id"]
    ex = super_sql("SELECT code, risk, evidence_refs FROM tfai_exception WHERE subject_type = 'INVOICE' AND subject_id = %s",
                   [ior])
    assert [(c, k) for c, k, _ in ex] == [("POTENTIAL_REPEAT_DELIVERY", "HIGH")]
    refs = ex[0][2]
    assert refs["proposal_id"] == p2 and refs["invoice_of_record_id"] == ior  # linked to both proposals
    assert super_sql("SELECT proposal_id FROM tfai_invoice_of_record WHERE id = %s", [ior])[0][0] == uuid.UUID(p1)
    assert super_sql("SELECT count(*) FROM tfai_invoice_of_record WHERE company_id = %s AND invoice_number_norm = 'INV-2001'",
                     [fx["A"]])[0][0] == 1
    assert super_sql("SELECT count(*) FROM tfai_delivery_comparison WHERE invoice_of_record_id = %s", [ior])[0][0] == 1
    with pytest.raises(psycopg.Error, match="duplicate key"):
        super_sql("INSERT INTO tfai_invoice_of_record SELECT (jsonb_populate_record(NULL::tfai_invoice_of_record, "
                  "to_jsonb(i) || jsonb_build_object('id', gen_random_uuid(), 'proposal_id', %s::uuid))).* "
                  "FROM tfai_invoice_of_record i WHERE id = %s", [p2, ior])
    # a different proposal is refused even before any delivery exists
    q1 = verified(fx, "INV-2002")
    assert prepare(fx, q1, number="INV-2002", tax="1.00")["result"] == "MISMATCH"
    q2 = verified(fx, "INV-2002")
    assert prepare(fx, q2, number="INV-2002")["code"] == "E-DELIVERY-EXISTS"


@pytest.mark.tid("T04-26")
def test_corrected_artifact_may_be_compared_until_a_delivery_exists(users):
    fx = books(users)
    pid = verified(fx)
    a1 = prepare(fx, pid, total="131.00")
    assert a1["result"] == "MISMATCH" and a1["mismatch_fields"] == ["total"] and a1["delivery"] is None
    a2 = prepare(fx, pid)
    assert a2["result"] == "MATCH" and a2["delivery"]["state"] == "PREPARED"
    a3 = prepare(fx, pid)
    assert a3["ok"] is False and a3["code"] == "E-DELIVERY-EXISTS"
    ior = a2["invoice_of_record"]["invoice_of_record_id"]
    assert [c["result"] for c in get(fx, pid)["comparisons"]] == ["MISMATCH", "MATCH"]
    assert ("POTENTIAL_REPEAT_DELIVERY", "HIGH") in exc(ior)
    with pytest.raises(psycopg.Error, match="permission denied"):
        with app_tx(fx["u"]["OWNER-A"], fx["A"]) as c:
            c.execute("DELETE FROM tfai_delivery_comparison WHERE invoice_of_record_id = %s", [ior])
    with pytest.raises(psycopg.Error, match="E-DELIVERY-EXISTS"):  # the guard holds against direct runtime SQL
        with app_tx(fx["u"]["USER-A"], fx["A"]) as c:
            c.execute("INSERT INTO tfai_delivery_comparison SELECT (jsonb_populate_record(NULL::tfai_delivery_comparison, "
                      "to_jsonb(x) || jsonb_build_object('id', gen_random_uuid(), 'compared_at', now()))).* "
                      "FROM tfai_delivery_comparison x WHERE invoice_of_record_id = %s AND result = 'MATCH'", [ior])


@pytest.mark.tid("T04-27")
def test_invoice_of_record_survives_redesignation_and_reconciled_invoices_register(users):
    fx = books(users)
    u, a = fx["u"], fx["A"]
    p1, r1 = prepared(fx, "INV-3001")
    ior = r1["invoice_of_record"]
    before = super_sql("SELECT ledger_snapshot_id, ledger_row_no FROM tfai_invoice_of_record WHERE id = %s",
                       [ior["invoice_of_record_id"]])
    ok(u["OWNER-A"], "ledger_designate", company_id=a, system_name="Synthetic Books Migrated",
       ledger_identity="synthetic-books-inv", readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=fx["lmap"])
    p2 = verified(fx, "INV-3001")  # verified under D2
    r2 = prepare(fx, p2, number="INV-3001")
    assert r2["code"] == "E-DELIVERY-EXISTS"
    assert super_sql("SELECT ledger_snapshot_id, ledger_row_no FROM tfai_invoice_of_record WHERE id = %s",
                     [ior["invoice_of_record_id"]]) == before
    assert get(fx, p1)["delivery"]["state"] == "PREPARED"
    assert ("POTENTIAL_REPEAT_DELIVERY", "HIGH") in exc(ior["invoice_of_record_id"])
    # a RECONCILED invoice proposal is accepted for registration
    p3 = verified(fx, "INV-3002")
    slip = register(u["USER-A"], a, b"Synthetic receipt 120.00\n", f"slip-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    mr = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=slip, date="2026-03-15", amount="120.00",
            currency="CAD", description="Synthetic receipt")["manual_record_id"]
    ok(u["USER-A"], "match_create", company_id=a, left_type="TXN_LINE", left_id=event_line(p3),
       right_type="MANUAL_RECORD", right_id=mr)
    cur = ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=p3)
    assert ok(u["USER-A"], "proposal_reconcile", company_id=a, proposal_id=p3,
              lock_version=cur["lock_version"])["status"] == "RECONCILED"
    r3 = prepare(fx, p3, number="INV-3002")
    assert r3["ok"] and r3["result"] == "MATCH" and r3["delivery"]["state"] == "PREPARED"
    assert status(p3) == "RECONCILED"
