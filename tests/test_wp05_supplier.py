"""WP-05 increment F, K3: supplier documents (FSD 1.0 Part B §22 FU-19; AP-001, AP-002, AP-003, AP-006, PAY-010;
TFAI-DEC-R1B-001). The AT-060 builder form: a company-paid receipt against an owner-paid one, a duplicate across a bill
and a card line, a different supplier not flagged, unresolved remuneration, an unmapped account refused. Synthetic data
only."""
import hashlib
import uuid

import pytest

from .b19_world import Books, Inst
from .test_wp05_chain import csv_import, new_account
from .test_wp05_match import world

CARD_LINES = [("2026-03-06", "NORTHWIND OFFICE 0042", "-113.00"), ("2026-03-08", "SUMMIT COURIER 77", "-56.50")]
TB = ("Code,Account,Balance\n1010,Chequing,5000.00\n2100,Corporate card,\n2000,Accounts payable,\n"
      "2400,Due to shareholder,\n2210,HST recoverable,\n5200,Office supplies,\n1500,Equipment,\n1400,Prepaid,\n")


def val(key, value, line):
    return {"key": key, "value": value, "locator": {"page": 1, "line": line}, "confidence": 0.97}


def reading(bk, values, kind="RECEIPT", last4=None, confirm=True, data=None, currency=None):
    """A PDF bill or receipt and the host's reading of it, each present value confirmed by the user unless told not to."""
    i = bk.i
    data = data or f"%PDF-1.4 synthetic {kind.lower()} {uuid.uuid4().hex}".encode()
    sid = i.register(bk.usr, bk.cid, data, f"{kind.lower()}-{uuid.uuid4().hex[:6]}.pdf", media="application/pdf")
    cp = i.sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1",
               [sid])[0][0]
    extra = {k: v for k, v in (("account_last4", last4), ("currency", currency)) if v}
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=sid, copy_file_id=cp, host="claude",
               model="synthetic-model-1", observed_sha256=hashlib.sha256(data).hexdigest(),
               classification={"kind": kind, "evidence": ["supplier header", "document total"]},
               values=[val(k, v, 10 + n) for n, (k, v) in enumerate(values)], **extra)
    if confirm:
        res = i.web_call(bk.owner, "extraction_confirm", company_id=bk.cid, record_id=rec["record_id"],
                         decisions=[{"value_id": v["value_id"], "value_sha256": v["value_sha256"], "decision": "CONFIRM"}
                                    for v in rec["values"] if v["present"]])
        assert res.get("ok") is True, res
    return sid, rec["record_id"]


def doc(supplier, total, day, number=None, subtotal=None, tax=None, lines=(), **more):
    out = [("supplier", supplier), ("issue_date", day), ("total", total)]
    out += [(k, v) for k, v in (("document_number", number), ("subtotal", subtotal), ("tax_amount", tax)) if v]
    if tax:
        out.append(("tax_code", "HST"))
    for n, (text, amount) in enumerate(lines, 1):
        out += [(f"line.{n}.description", text), (f"line.{n}.amount", amount)]
    return out + list(more.items())


R1 = doc("Northwind Office Supply", "113.00", "2026-03-05", "R-1001", "100.00", "13.00", [("Paper and toner", "100.00")])
R2 = doc("Lakeside Cafe", "45.20", "2026-03-09", "C-88", "40.00", "5.20", paid_by="OWNER")
R3 = doc("Harbour Hardware", "30.00", "2026-03-11", "H-5")
B1 = doc("Granite Legal LLP", "565.00", "2026-03-15", "INV-77", "500.00", "65.00", [("March advice", "500.00")],
         due_date="2026-04-14", payment_status="BALANCE DUE")


@pytest.fixture(scope="module")
def sw(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "f")
    bk = Books(inst, "RF")
    card = new_account(bk, "5511", kind="CARD", name="Corporate card")
    _, cs = csv_import(bk, card, "2026-03-01", "2026-03-31", CARD_LINES, "0.00", "169.50")
    _, bs = csv_import(bk, bk.acct, "2026-03-01", "2026-03-31", [("2026-03-10", "PAYROLL J SMITH", "-2000.00")],
                       "5000.00", "3000.00")
    assert cs["balance_state"] == bs["balance_state"] == "BALANCED", (cs, bs)
    src = inst.register(bk.usr, bk.cid, TB.encode(), "tb.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    tb = inst.ok(bk.owner, "trial_balance_import", company_id=bk.cid, source_id=src, as_of="2026-02-28",
                 columns={"account": "Code", "name": "Account", "balance": "Balance"})
    assert tb["outcome"] == "RECORDED", tb
    inst.dok(bk.owner, "reconciliation_rules_set", company_id=bk.cid, reason="Synthetic reconciliation rules",
            rules={"tolerances": {}, "ledger_accounts": {bk.acct: "1010", card: "2100"}, "fx_rates": []})

    def line(st, text):
        return str(inst.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s AND description = %s",
                            [st["statement_id"], text])[0][0])

    ids = {t: line(cs, t) for _, t, _ in CARD_LINES}
    ids["PAYROLL J SMITH"] = line(bs, "PAYROLL J SMITH")
    yield {"inst": inst, "bk": bk, "card": card, "ids": ids, "card_stmt": cs["statement_id"],
           "bank_stmt": bs["statement_id"]}


def register(w, values, **kw):
    bk = w["bk"]
    sid, rid = reading(bk, values, **kw)
    return sid, w["inst"].ok(bk.usr, "supplier_document_register", company_id=bk.cid, record_id=rid)


# the synthetic PDF bytes have no text layer: WP-03 raises UNSUPPORTED_FORMAT (MEDIUM) on each; it is left aside here
SKIP = {"UNSUPPORTED_FORMAT"}


def codes(w, source_id):
    return sorted(r[0] for r in w["inst"].sql("SELECT code FROM tfai_exception WHERE subject_id = %s AND status = 'OPEN'",
                                              [source_id]) if r[0] not in SKIP)


def mine(exceptions):
    return [e for e in exceptions if e["code"] not in SKIP]


def resolve(w, source_id, code):
    bk, i = w["bk"], w["inst"]
    for (eid,) in i.sql("SELECT id FROM tfai_exception WHERE subject_id = %s AND code = %s AND status = 'OPEN'",
                        [source_id, code]):
        i.ok(bk.owner, "exception_resolve", company_id=bk.cid, exception_id=str(eid), reason="Checked by the user",
             evidence="Synthetic: both documents compared")


# ---------------------------------------------------------------- AP-001, AP-003
@pytest.mark.req("AP-001")
@pytest.mark.req("AP-003")
def test_documents_keep_their_values_and_the_payer_follows_the_payment_evidence(sw):
    i, bk = sw["inst"], sw["bk"]
    # a reading with values the user has not confirmed is refused; a bank statement is not a supplier document
    _, rid = reading(bk, R1, last4="5511", confirm=False)
    res = i.call(bk.usr, "supplier_document_register", company_id=bk.cid, record_id=rid)
    assert (res["ok"], res["code"], res["field"]) == (False, "E-VALUE-UNCONFIRMED", "supplier")
    _, rid = reading(bk, [("period_start", "2026-03-01")], kind="BANK_STATEMENT", last4="4321")
    assert i.code(bk.usr, "supplier_document_register", company_id=bk.cid, record_id=rid) == "E-INPUT-KIND"
    # the company card pays R1: PAID_CORPORATE_EXPENSE, payer COMPANY, the card line as evidence
    src, d = register(sw, R1, last4="5511")
    assert (d["outcome"], d["kind"], d["supplier"], d["document_number"], d["issue_date"], d["currency"]) == (
        "RECORDED", "RECEIPT", "Northwind Office Supply", "R-1001", "2026-03-05", "CAD")
    assert (d["subtotal"], d["tax_amount"], d["tax_code"], d["total"], d["totals_state"], d["payment_status"]) == (
        "100.00", "13.00", "HST", "113.00", "AGREE", "PAID")
    assert d["lines"] == [{"line": "1", "description": "Paper and toner", "amount": "100.00", "tax_code": None}]
    assert d["values"]["total"]["locator"] == {"page": 1, "line": 12} and d["values"]["total"]["value_id"]
    assert (d["class"]["class"], d["class"]["payer"], d["class"]["basis"], d["class"]["line_id"]) == (
        "PAID_CORPORATE_EXPENSE", "COMPANY", "PAYMENT_LINE", sw["ids"]["NORTHWIND OFFICE 0042"])
    assert d["duplicates"] == [] and mine(d["exceptions"]) == [] and d["proposals"] == []
    again = i.ok(bk.usr, "supplier_document_register", company_id=bk.cid, record_id=d["record_id"])
    assert (again["outcome"], again["document_id"], again["class"]["version_no"]) == ("UNCHANGED", d["document_id"], 1)
    # paid by the owner, with a card of no company account: OWNER_PAID_REIMBURSEMENT
    _, d2 = register(sw, R2, last4="9876")
    assert (d2["payer_marking"], d2["class"]["class"], d2["class"]["payer"], d2["class"]["basis"]) == (
        "OWNER", "OWNER_PAID_REIMBURSEMENT", "OWNER", "OWNER_MARKING")
    # a bill read as unpaid: UNPAID_SUPPLIER_BILL
    _, b1 = register(sw, B1, kind="BILL")
    assert (b1["kind"], b1["due_date"], b1["payment_status"], b1["class"]["class"], b1["class"]["payer"]) == (
        "BILL", "2026-04-14", "UNPAID", "UNPAID_SUPPLIER_BILL", "NONE")
    # negative: no payment evidence and no owner marking stays UNRESOLVED
    _, d3 = register(sw, R3)
    assert (d3["class"]["class"], d3["class"]["basis"]) == ("UNRESOLVED", "NONE")
    # the user's classes, each with a reason (the five that are never automatic among them); the user's class stays
    did = d3["document_id"]
    assert i.code(bk.owner, "supplier_document_classify", company_id=bk.cid, document_id=did,
                  **{"class": "ASSET_ACQUISITION"}) == "E-INPUT-REASON"
    assert i.code(bk.owner, "supplier_document_classify", company_id=bk.cid, document_id=did, reason="Owner's card",
                  payer="OWNER", **{"class": "PAID_CORPORATE_EXPENSE"}) == "E-INPUT"
    assert i.code(bk.owner, "supplier_document_classify", company_id=bk.cid, document_id=did, reason="Unknown class",
                  **{"class": "WAGES"}) == "E-INPUT"
    seen = {d["class"]["class"], d2["class"]["class"], b1["class"]["class"], d3["class"]["class"]}
    for n, cls in enumerate(["SHAREHOLDER_PAYABLE", "ASSET_ACQUISITION", "PREPAYMENT", "ADJUSTMENT",
                             "NO_POSTING_REQUIRED"], 2):
        r = i.dok(bk.owner, "supplier_document_classify", company_id=bk.cid, document_id=did,
                 reason=f"Synthetic: the user's class {cls}", **{"class": cls})
        assert (r["class"]["class"], r["class"]["basis"], r["class"]["version_no"]) == (cls, "CONFIRMATION", n)
        seen.add(cls)
    assert seen == {"UNPAID_SUPPLIER_BILL", "PAID_CORPORATE_EXPENSE", "OWNER_PAID_REIMBURSEMENT", "SHAREHOLDER_PAYABLE",
                    "ASSET_ACQUISITION", "PREPAYMENT", "ADJUSTMENT", "NO_POSTING_REQUIRED", "UNRESOLVED"}
    kept = i.ok(bk.usr, "supplier_document_classify", company_id=bk.cid, document_id=did)
    assert (kept["class"]["class"], kept["class"]["version_no"]) == ("NO_POSTING_REQUIRED", 6)
    listed = i.ok(bk.usr, "supplier_document_get", company_id=bk.cid)["documents"]
    assert {x["document_id"] for x in listed} >= {d["document_id"], d2["document_id"], b1["document_id"], did}
    # AP-001 negative: a total that is not lines plus taxes: MISMATCH, exception open, no proposal
    src, bad = register(sw, doc("Northwind Office Supply", "120.00", "2026-03-20", "R-1099", "100.00", "13.00"))
    assert bad["totals_state"] == "MISMATCH" and "DOCUMENT_TOTAL_MISMATCH" in codes(sw, src)
    res = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=bad["document_id"],
                 debit_account="5200", tax_account="2210")
    assert (res["ok"], res["code"]) == (False, "E-DOCUMENT-TOTALS")


# ---------------------------------------------------------------- AP-002
@pytest.mark.req("AP-002")
def test_duplicates_across_documents_a_card_line_and_the_same_file(sw):
    i, bk = sw["inst"], sw["bk"]
    # the card line is proposed first, as an expense of its own (R0)
    ev = i.ok(bk.usr, "event_confirm", company_id=bk.cid, kind="EXPENSE",
              members=[["TXN_LINE", sw["ids"]["SUMMIT COURIER 77"]]])["event_id"]
    p = i.ok(bk.usr, "proposal_create", company_id=bk.cid, kind="EXPENSE", economic_event_id=ev,
             content={"entry_date": "2026-03-08", "memo": "Courier", "lines": [
                 {"account": "5200", "side": "DEBIT", "amount": "56.50", "currency": "CAD"},
                 {"account": "2100", "side": "CREDIT", "amount": "56.50", "currency": "CAD"}]})
    # then its bill: a duplicate across a bill and a card line; no proposal
    src, cb = register(sw, doc("Summit Courier", "56.50", "2026-03-07", "SC-301", payment_status="PAID"), kind="BILL")
    assert cb["class"]["class"] == "PAID_CORPORATE_EXPENSE"
    assert cb["duplicates"] == [{"basis": "PAYMENT_LINE_PROPOSED", "line_id": sw["ids"]["SUMMIT COURIER 77"],
                                 "proposal_id": p["proposal_id"]}]
    assert codes(sw, src) == ["SUSPECTED_DUPLICATE"]
    res = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=cb["document_id"],
                 debit_account="5200")
    assert (res["ok"], res["code"], res["field"], res["fields"]) == (False, "E-EXC-OPEN", "document_id",
                                                                     ["SUSPECTED_DUPLICATE"])
    first = str(i.sql("SELECT id FROM tfai_supplier_document WHERE company_id = %s "
                      "AND supplier_key = 'NORTHWINDOFFICESUPPLY' ORDER BY seq LIMIT 1", [bk.cid])[0][0])  # R1
    # same supplier and number (another reading of R-1001 on another file)
    src2, same_no = register(sw, doc("Northwind Office Supply", "226.00", "2026-04-02", "R-1001"))
    assert same_no["duplicates"] == [{"basis": "SAME_NUMBER", "other_document_id": first}]
    # same supplier, amount and date within 3 days
    src3, near = register(sw, doc("NORTHWIND OFFICE SUPPLY", "113.00", "2026-03-07", "R-1002"))
    assert near["duplicates"] == [{"basis": "SAME_AMOUNT_DATE", "other_document_id": first}]
    assert codes(sw, src2) == codes(sw, src3) == ["SUSPECTED_DUPLICATE"]
    # negative: another supplier with the same amount and date is not one
    _, other = register(sw, doc("Pinecrest Stationers", "113.00", "2026-03-05", "P-1"))
    assert other["duplicates"] == [] and mine(other["exceptions"]) == []
    # the same file registered again as another source (the same bytes)
    data = f"%PDF-1.4 synthetic receipt {uuid.uuid4().hex}".encode()
    _, f1 = register(sw, doc("Quarry Print Shop", "12.00", "2026-03-02", "Q-1"), data=data)
    src5, f2 = register(sw, doc("Quarry Print Shop", "12.00", "2026-03-02", "Q-1"), data=data)
    assert {x["basis"] for x in f2["duplicates"]} >= {"SAME_FILE"}
    assert "SUSPECTED_DUPLICATE" in codes(sw, src5)
    # the user resolves a finding with a reason: it is not raised again
    resolve(sw, src3, "SUSPECTED_DUPLICATE")
    assert codes(sw, src3) == []
    i.ok(bk.usr, "supplier_document_classify", company_id=bk.cid, document_id=near["document_id"])
    again = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=near["document_id"],
                   debit_account="5200")
    assert again.get("code") != "E-EXC-OPEN" and codes(sw, src3) == []


# ---------------------------------------------------------------- AP-006
@pytest.mark.req("AP-006")
def test_a_classed_document_gives_a_proposal_with_mapped_accounts_and_nothing_is_entered(sw):
    i, bk = sw["inst"], sw["bk"]
    docs = {r[0]: str(r[1]) for r in i.sql("SELECT document_number, id FROM tfai_supplier_document "
                                            "WHERE company_id = %s AND document_number IN ('C-88', 'INV-77', 'H-5')",
                                            [bk.cid])}
    r1 = str(i.sql("SELECT id FROM tfai_supplier_document WHERE company_id = %s AND document_number = 'R-1001' "
                   "ORDER BY seq LIMIT 1", [bk.cid])[0][0])
    res = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=r1, debit_account="9999",
                 tax_account="2210")
    assert (res["ok"], res["code"], res["field"]) == (False, "E-ACCOUNT-UNMAPPED", "debit_account")
    res = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=r1, debit_account="5200")
    assert (res["ok"], res["code"], res["field"]) == (False, "E-INPUT-MISSING", "tax_account")
    assert i.code(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=r1, debit_account="5200",
                  tax_account="2210", posted=True) == "E-PARAM-UNKNOWN"
    out = i.ok(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=r1, debit_account="5200",
               tax_account="2210")
    p = out["proposal"]
    assert (p["kind"], p["status"]) == ("EXPENSE", "PROPOSED")
    lines = [(x["account"], x["side"], x["amount_minor"], x["tax_code"], bool(x.get("value_id")))
             for x in p["content"]["lines"]]
    assert lines == [("5200", "DEBIT", 10000, "", True), ("2210", "DEBIT", 1300, "HST", True),
                     ("2100", "CREDIT", 11300, "", True)]
    src = out["source_id"]
    assert p["content"]["source_ids"] == [src] and mine(out["exceptions"]) == []
    assert [x["proposal_id"] for x in out["proposals"]] == [p["proposal_id"]]
    assert i.code(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=r1, debit_account="5200",
                  tax_account="2210") == "E-CONFLICT"
    # the Owner Gate: validated, submitted, approved; the posting instructions are for the user to enter in the ledger
    q = i.ok(bk.usr, "proposal_validate", company_id=bk.cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    q = i.ok(bk.usr, "proposal_submit", company_id=bk.cid, proposal_id=q["proposal_id"], lock_version=q["lock_version"])
    q = i.ok(bk.owner, "proposal_decide", company_id=bk.cid, proposal_id=q["proposal_id"], lock_version=q["lock_version"],
             version_no=q["version_no"], content_sha256=q["content_sha256"], decision="APPROVE")
    assert q["status"] == "APPROVED_PENDING_POSTING"
    i.ok(bk.owner, "posting_instructions", company_id=bk.cid, proposal_id=p["proposal_id"])
    assert bk.status(p["proposal_id"]) == "APPROVED_PENDING_POSTING"  # nothing is posted (CORE-016)
    # an unpaid bill: BILL against accounts payable, the bill itself as the evidence that it is unpaid
    b = i.ok(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=docs["INV-77"], debit_account="5200",
             tax_account="2210", credit_account="2000")["proposal"]
    assert (b["kind"], b["content"]["unpaid_evidence_source_id"], b["content"]["lines"][-1]["account"]) == (
        "BILL", b["content"]["source_ids"][0], "2000")
    # paid by the owner: REIMBURSEMENT to the shareholder's account; without a credit account it is refused
    assert i.code(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=docs["C-88"],
                  debit_account="5200", tax_account="2210") == "E-INPUT-MISSING"
    o = i.ok(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=docs["C-88"], debit_account="5200",
             tax_account="2210", credit_account="2400")["proposal"]
    assert (o["kind"], o["content"]["lines"][-1]["account"]) == ("REIMBURSEMENT", "2400")
    # the user's NO_POSTING_REQUIRED: a NO_POSTING proposal without lines
    n = i.ok(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=docs["H-5"])["proposal"]
    assert (n["kind"], n["content"]["lines"]) == ("NO_POSTING", [])


# ---------------------------------------------------------------- PAY-010
@pytest.mark.req("PAY-010")
def test_remuneration_is_unresolved_and_blocking_until_the_user_classes_and_resolves_it(sw):
    i, bk = sw["inst"], sw["bk"]
    src, d = register(sw, doc("J Smith", "800.00", "2026-03-25", "JS-3", lines=[("Contractor services March", "800.00")],
                              payment_status="UNPAID", due_date="2026-04-24"), kind="BILL")
    assert (d["remuneration"], d["class"]["class"], d["class"]["basis"]) == (["CONTRACTOR"], "UNRESOLVED", "REMUNERATION")
    assert codes(sw, src) == ["UNRESOLVED_REMUNERATION"]
    res = i.call(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=d["document_id"],
                 debit_account="5200", credit_account="2000")
    assert (res["code"], res["fields"]) == ("E-EXC-OPEN", ["UNRESOLVED_REMUNERATION"])
    # the user's class with a reason, and the finding resolved: then the proposal
    c = i.dok(bk.owner, "supplier_document_classify", company_id=bk.cid, document_id=d["document_id"],
             reason="Independent contractor invoice, not employment", **{"class": "UNPAID_SUPPLIER_BILL"})
    assert (c["class"]["class"], c["class"]["basis"]) == ("UNPAID_SUPPLIER_BILL", "CONFIRMATION")
    assert i.code(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=d["document_id"],
                  debit_account="5200", credit_account="2000") == "E-EXC-OPEN"
    resolve(sw, src, "UNRESOLVED_REMUNERATION")
    p = i.ok(bk.usr, "supplier_document_propose", company_id=bk.cid, document_id=d["document_id"],
             debit_account="5200", credit_account="2000")["proposal"]
    assert p["kind"] == "BILL"
    # a statement line paid to an individual as payroll: flagged when classed by default, blocking its dependants
    line = sw["ids"]["PAYROLL J SMITH"]
    i.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=sw["bank_stmt"])
    assert codes(sw, line) == ["UNRESOLVED_REMUNERATION"]
    refs = i.sql("SELECT evidence_refs, risk FROM tfai_exception WHERE subject_id = %s", [line])[0]
    assert refs == ({"matched": ["PAYROLL"]}, "HIGH")
    # the user's class with a reason raises nothing more; the finding stays until the user resolves it
    i.dok(bk.owner, "line_classify", company_id=bk.cid, line_id=line, reason="Owner's salary, payroll from R5",
         **{"class": "OPERATING_EXPENSE"})
    assert i.sql("SELECT count(*) FROM tfai_exception WHERE subject_id = %s", [line])[0][0] == 1
    # card lines of suppliers are not remuneration
    i.ok(bk.usr, "line_classify", company_id=bk.cid, statement_id=sw["card_stmt"])
    assert codes(sw, sw["ids"]["NORTHWIND OFFICE 0042"]) == []


@pytest.mark.req("OPS-015")
def test_the_supplier_migration_is_reversible(tmp_path_factory, bootstrapped):
    t = Inst("wp05fr", tmp_path_factory.mktemp("wp05-supplier-rev")).install()

    def state():
        return t.sql("SELECT (SELECT column_default FROM information_schema.columns WHERE table_name = 'tfai_instance' "
                     "AND column_name = 'schema_head'), to_regclass('public.tfai_supplier_document') IS NOT NULL, "
                     "(SELECT count(*) FROM tfai_tool WHERE name LIKE 'supplier_document_%%'), "
                     "(SELECT count(*) FROM pg_trigger WHERE tgname = 'tfai_line_class_remuneration')")[0]

    head = state()
    assert head == ("51", True, 4, 1)
    res = t.manage("migrate", "--database", "operator", "banking", "0012_wp05_report", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == ("26", False, 0, 0)
    res = t.manage("migrate", "--database", "operator", "--noinput", check=False)
    assert res.returncode == 0, res.stdout + res.stderr
    assert state() == head
