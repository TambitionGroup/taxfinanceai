"""TFAI-DEC-NEXT-003, step 4 of the next version, K3: the review of the invoices and their numbers (banking 0054; TFAI-NVR-002 R-076 to R-081, R-160, R-171,
R-172, R-181; criteria 9.1 to 9.22). An AI looks at every invoice first, the fixed checks run beside it, a person decides, and only then the invoice counts and
gets its number. Isolated synthetic instances in which nothing is accepted beforehand; every expected number and amount is worked out here by hand.
Synthetic data only. The page has its own tests in worker/test/invoice_review.test.mjs."""
import json
import time
import uuid

import psycopg
import pytest

from . import coa_seed
from .b19_world import Books
from .test_wp05_match import world
from .test_wp05_supplier import doc
from .test_wp03_dependency import val
from .test_wp13_invoices import buy, export, refused, sell, web
from .test_wp15_registers import made
from .test_wui_folders import _functions, _head

NAME = "CO-INV Synthetic"


def years(w, *spans):
    """The fiscal years of the company, as the settings of a company of June 2025 would give them."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("DELETE FROM tfai_fiscal_period WHERE company_id = %s", [w["bk"].cid])
        for name, a, b in spans:
            c.execute("INSERT INTO tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason, settings_version_no, year_name) "
                      "VALUES (%s, %s, %s, %s, 'SHORT', 'OPEN', 'FIRST_YEAR', 1, %s)", [w["bk"].cid, "FY" + b, a, b, name])


JUNE = (("2025", "2025-06-10", "2026-05-31"), ("2026", "2026-06-01", "2027-05-31"))


def another(w, name, legal, *spans):
    """A further company of the same installation, under the name it is registered with."""
    bk = Books(w["inst"], name)
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_company SET legal_name = %s WHERE id = %s", [legal, bk.cid])
    n = {"inst": w["inst"], "bk": bk, "gst": "987654321RT0001"}
    years(n, *(spans or JUNE))
    return n


def ai(w, rid, result="OK", **p):
    r = w["inst"].call(w["bk"].owner, "invoice_review", company_id=w["bk"].cid, record_id=rid, result=result, **p)
    assert r.get("ok") is True, r
    return r


def press(w, src, mark="ACCEPTED", who=None, **p):
    r = w["inst"].web_call(who or w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, source_id=src, mark=mark, **p)
    assert r.get("ok") is True, r
    return r


def pressed_no(w, src, mark="ACCEPTED", who=None, **p):
    r = w["inst"].web_call(who or w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, source_id=src, mark=mark, **p)
    assert r.get("ok") is False, r
    return r


def bought(w, party, total, day, look="OK", points=None, **kw):
    """An expense invoice that was read and looked at by the AI: (source, reading, what the review said)."""
    src, rid = buy(w, party, total, day, confirm=False, **{"buyer": NAME, **kw})
    return src, rid, ai(w, rid, look, **({"points": points} if points else {}))


def sold(w, party, total, day, number, **kw):
    src, rid = sell(w, party, total, day, number, confirm=False, **kw)
    return src, rid, ai(w, rid)


def again(w, src, rid, v):
    """An AI reads an invoice a second time: what the server says to the new reading."""
    copy = w["inst"].sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]
    return w["inst"].call(w["bk"].owner, "extraction_submit", company_id=w["bk"].cid, source_id=src, copy_file_id=copy[0], host="claude", model="synthetic-model-1", observed_sha256=copy[1], supersedes_record_id=rid,
                          classification={"kind": "RECEIPT", "evidence": ["supplier header"]}, values=[val(k, x, 10 + i) for i, (k, x) in enumerate(v)])


def beside(w, src, v, sha=None, kind="RECEIPT"):
    """An AI reads a file a second time and names no earlier reading; the reading is bound to the file only with its right checksum."""
    copy = w["inst"].sql("SELECT copy_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY binding_no DESC LIMIT 1", [src])[0][0]
    return w["inst"].call(w["bk"].owner, "extraction_submit", company_id=w["bk"].cid, source_id=src, copy_file_id=copy, host="claude", model="synthetic-model-1", **({"observed_sha256": sha} if sha else {}),
                          classification={"kind": kind, "evidence": ["supplier header"]}, values=[val(k, x, 10 + i) for i, (k, x) in enumerate(v)])


def readings(w, src):
    return [str(x) for x, in w["inst"].sql("SELECT id FROM tfai_extraction_record WHERE source_id = %s AND state = 'ACTIVE' ORDER BY seq", [src])]


def page(w, side="EXPENSE", year=2025, who=None, **p):
    r = w["inst"].web_call(who or w["bk"].owner, "invoice_documents", company_id=w["bk"].cid, side=side, fiscal_year=year, view="REVIEW", **p)
    assert r.get("ok") is True, r
    return r["review"]


def numbers(w):
    return w["inst"].sql("SELECT number, state FROM tfai_invoice_number WHERE company_id = %s ORDER BY side, label, no", [w["bk"].cid])


def state(w, src):
    return w["inst"].sql("SELECT tfai_invoice_state(%s, %s)", [w["bk"].cid, src])[0][0]


def counted(w, year=2025, side="EXPENSE"):
    """The invoices that count, by their own number, after a new check; and how many wait."""
    r = web(w, "invoice_reconcile", fiscal_year=year, side=side)["sides"][0]
    d = web(w, "invoice_list", fiscal_year=year, side=side, details=True)["sides"][0]["documents"]
    return {x["number"]: x for x in d}, r["counts"].get("review", 0)


@pytest.fixture(scope="module")
def rw(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "rvw", accept=False)
    years(w, *JUNE)
    assert web(w, "invoice_series_set", expense="T", income="Tam")["outcome"] == "RECORDED"
    return w


# R-076, R-077 (9.1, 9.3)
def test_nothing_counts_and_nothing_has_a_number_before_a_person_pressed(rw):
    w, inst = rw, rw["inst"]
    src, rid, r = bought(w, "Northwind Office Supply", "113.00", "2025-07-01", number="N-1", subtotal="100.00", tax="13.00")
    assert (r["result"], r["findings"], r["state"], r["waits_for"]) == ("OK", [], "WAITING", "PERSON")
    assert numbers(w) == [] and counted(w) == ({}, 1)
    p = page(w)
    assert (p["invoice"]["source_id"], p["invoice"]["state"], p["invoice"]["values"]["total"]["value"], p["invoice"]["reviews"][0]["result"]) == (src, "WAITING", "113.00", "OK")
    # an AI connection cannot press, not even as a proposal; several at once are refused
    r = inst.call(w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, source_id=src, mark="ACCEPTED")
    assert (r["ok"], r["code"]) == (False, "E-CONFIRM-PERSON"), r
    assert pressed_no(w, [src, src])["code"].startswith("E-INPUT")
    assert state(w, src) == "WAITING" and numbers(w) == []
    assert press(w, src)["number"] == "T-Y25-0001"
    got, waits = counted(w)
    assert set(got) == {"N-1"} and waits == 0
    assert press(w, src)["outcome"] == "UNCHANGED"
    w["first"] = src


# R-079, R-172 (9.4, 9.5, 9.6)
def test_the_number_carries_the_year_in_which_the_fiscal_year_begins_and_is_never_given_twice(rw):
    w, inst = rw, rw["inst"]
    b = bought(w, "Granite Legal LLP", "50.00", "2026-03-01", number="G-1", gst=None)[0]
    c = bought(w, "Harbour Hardware", "30.00", "2026-06-01", number="H-1", gst=None)[0]
    assert [press(w, x)["number"] for x in (b, c)] == ["T-Y25-0002", "T-Y26-0001"]
    # in US dollars: the currency is in the number, and the copy in the Processed folder gets number and amount as its name (TFAI-DEC-NEXT-007)
    inst.bank_rates(("USD", "2025-08-05", "1.4000"))
    d = bought(w, "Cloudline Inc", "100.00", "2025-08-05", number="CL-9", gst=None, currency="USD")[0]
    was = page(w, source_id=d)["invoice"]["name"]
    assert press(w, d)["number"] == "T-Y25-0003-USD"
    assert inst.sql("SELECT name, named_at FROM tfai_copy_name WHERE source_id = %s", [d]) == [("T-Y25-0003-USD_U100.00.pdf", None)]
    assert page(w, source_id=d)["invoice"]["name"] == was != "T-Y25-0003-USD_U100.00.pdf"  # the name it came with stays
    jobs = []
    while (j := inst.sql("SELECT tfai_client_job_next(ARRAY[%s]::uuid[])", [w["bk"].cid])[0][0]) is not None:  # as the Drive agent fetches them
        jobs.append((j["kind"], j["name"]))
        assert inst.sql("SELECT tfai_client_job_ack(NULL, %s::jsonb)", [json.dumps({"kind": "NAME", "id": j["id"]})])[0][0]["state"] == "DONE"
    assert jobs == [("NAME", f"T-{x}.pdf") for x in ("Y25-0001_$113.00", "Y25-0002_$50.00", "Y26-0001_$30.00", "Y25-0003-USD_U100.00")]
    # moved into the next year by a corrected date: a reason is asked for, the old number stays as void and is not given again
    assert pressed_no(w, b, values={"issue_date": "2026-07-01"})["code"] == "E-REASON-MISSING"
    r = press(w, b, values={"issue_date": "2026-07-01"}, reason="The date was read from the due date")
    assert (r["number"], r["change"], r["fiscal_year"]) == ("T-Y26-0002", {"issue_date": {"old": "2026-03-01", "new": "2026-07-01"}}, 2026)
    assert [(x["number"], x["reason"]) for x in page(w)["void"]] == [("T-Y25-0002", "The invoice belongs to another fiscal year")]
    e = bought(w, "Elmwood Stationers", "22.60", "2025-09-02", number="E-41", gst=None)[0]
    assert press(w, e)["number"] == "T-Y25-0004"
    assert numbers(w) == [("T-Y25-0001", "GIVEN"), ("T-Y25-0002", "VOID"), ("T-Y25-0003-USD", "GIVEN"), ("T-Y25-0004", "GIVEN"), ("T-Y26-0001", "GIVEN"), ("T-Y26-0002", "GIVEN")]


# R-078 (9.7, 9.8, 9.13)
def test_what_a_fixed_check_refuses_is_not_accepted_and_a_double_waits_beside_the_first(rw):
    w = rw
    src = bought(w, "Maple Computers", "113.00", "2025-10-02", number="M-300", subtotal="100.00", tax="13.00")[0]
    r = pressed_no(w, src, values={"total": "131.00"}, reason="Typed from the paper")
    assert (r["code"], [x["code"] for x in r["items"]], r["difference"]) == ("E-INVOICE-CHECK", ["BAD_ARITHMETIC"], {"total": "18.00"}), r
    now = page(w, source_id=src)["invoice"]
    assert (now["state"], now["values"]["total"]["value"], len(now["reviews"])) == ("WAITING", "113.00", 1)  # nothing of the press stayed
    # the same receipt as a photo
    twin, _, said = bought(w, "Northwind Office Supply", "113.00", "2025-07-01", number="N-1", subtotal="100.00", tax="13.00")
    assert (said["result"], said["said"], [x["code"] for x in said["findings"]]) == ("QUESTION", "OK", ["DUPLICATE"])
    f = page(w, source_id=twin)["invoice"]["findings"][0]
    assert (f["code"], f["weight"], f["twin"]["source_id"], f["twin"]["state"]) == ("DUPLICATE", "REASON", w["first"], "ACCEPTED")
    assert pressed_no(w, twin)["code"] == "E-INVOICE-REASON"
    assert press(w, twin, "REJECTED", note="The same receipt again").get("number") is None
    assert set(counted(w)[0]) == {"N-1", "CL-9", "E-41"}
    # a foreign amount without a rate: it stops, and no reason helps
    eur, _, said = bought(w, "Blaupunkt Werke", "100.00", "2025-10-10", number="BW-1", gst=None, currency="EUR")
    assert said["result"] == "QUESTION" and {x["code"] for x in said["findings"]} <= {"RATE_MISSING", "RATE_FETCHING"} and said["findings"]
    r = pressed_no(w, eur, reason="Accepted all the same")
    assert r["code"] == "E-INVOICE-CHECK" and r["items"][0]["code"] in ("RATE_MISSING", "RATE_FETCHING")
    # only those with a question
    assert [x["source_id"] for x in page(w)["rows"] if x["state"] == "WAITING"] == [src, eur]
    assert page(w, filter="QUESTION")["invoice"]["source_id"] == eur and page(w)["invoice"]["source_id"] == src
    press(w, eur, "REPLACE", note="Send the invoice in Canadian dollars")
    assert press(w, src)["number"] == "T-Y25-0005"


# R-080, R-160, R-171 (9.9, 9.14, 9.15, 9.16, 9.17)
def test_the_income_series_counts_by_itself_and_a_printed_number_is_kept(rw):
    w = rw
    a = sold(w, "Acme Industrial", "113.00", "2025-07-15", "1042", tax="13.00", subtotal="100.00")[0]
    assert press(w, a)["number"] == "Tam-Y25-0001"
    row = [x for x in page(w, "INCOME")["rows"] if x["source_id"] == a][0]
    assert (row["number"], row["given"]) == ("1042", "Tam-Y25-0001")  # the number that was printed stays, and both are shown
    b = sold(w, "Bluewater Ltd", "226.00", "2025-08-15", "1043", tax="26.00", subtotal="200.00")[0]
    assert press(w, b)["number"] == "Tam-Y25-0002"
    # the beginnings
    for p in ({"expense": "T", "income": "t"}, {"expense": "TAM", "income": "Tam"}):
        assert refused(w, "invoice_series_set", **p)[0] in ("E-SERIES-SAME", "E-SERIES-USED"), p
    assert refused(w, "invoice_series_set", income="Abc") == ("E-SERIES-USED", "income")
    assert refused(w, "invoice_series_set", income="9x")[0] == "E-INPUT"
    # a number of the series that is printed already: free, it is taken over and the next one follows it
    c = sold(w, "Cedar Clinic", "113.00", "2025-09-15", "Tam-Y25-0007", tax="13.00", subtotal="100.00")[0]
    assert press(w, c)["number"] == "Tam-Y25-0007"
    d = sold(w, "Dover Mills", "113.00", "2025-10-15", "1044", tax="13.00", subtotal="100.00")[0]
    assert press(w, d)["number"] == "Tam-Y25-0008"
    # taken: it waits for a person, who may give it the next one
    e = sold(w, "Elm Dental", "113.00", "2025-11-15", "Tam-Y25-0001", tax="13.00", subtotal="100.00")[0]
    r = pressed_no(w, e)
    assert (r["code"], r["number"], r["next"]) == ("E-NUMBER-TAKEN", "Tam-Y25-0001", "Tam-Y25-0009") and state(w, e) == "WAITING"
    assert press(w, e, next_number=True)["number"] == "Tam-Y25-0009"
    assert numbers(w)[-2:] == [("Tam-Y25-0008", "GIVEN"), ("Tam-Y25-0009", "GIVEN")]


# R-160, R-171 (9.10, 9.16)
def test_a_company_that_set_nothing_gets_its_beginnings_from_its_name(rw):
    w = another(rw, "BRC", "Birch Test Inc.")
    assert page(w)["series"] == {"EXPENSE": {"prefix": "B", "used": False}, "INCOME": {"prefix": "Bir", "used": False}}
    a = bought(w, "Harbour Hardware", "30.00", "2025-07-01", number="H-1", gst=None, buyer="Birch Test Inc.")[0]
    assert press(w, a)["number"] == "B-Y25-0001"
    # the one that was used stays; the other one can still be changed, and back
    assert refused(w, "invoice_series_set", expense="Q") == ("E-SERIES-USED", "expense")
    assert web(w, "invoice_series_set", income="Inc")["series"]["INCOME"]["prefix"] == "Inc"
    assert refused(w, "invoice_series_set", income="b") == ("E-SERIES-SAME", "income")
    web(w, "invoice_series_set", income="Bir")
    b = sold(w, "Acme Industrial", "100.00", "2025-07-15", "1", own=False)[0]
    assert press(w, b)["number"] == "Bir-Y25-0001"


# R-181 (9.22)
def test_a_second_year_that_begins_in_the_same_calendar_year_goes_on_counting(rw):
    w = another(rw, "SEC", "Tern Test Inc.", ("2025", "2025-01-01", "2025-06-09"), ("2025-2", "2025-06-10", "2026-05-31"))
    for n, (day, number) in enumerate((("2025-02-01", "T-Y25-0001"), ("2025-05-01", "T-Y25-0002"), ("2025-07-01", "T-Y25-0003"))):
        src = bought(w, "Harbour Hardware", "30.00", day, number=f"H-{n}", gst=None, buyer="Tern Test Inc.")[0]
        assert press(w, src)["number"] == number
    assert w["inst"].sql("SELECT f.year_name FROM tfai_invoice_number n JOIN tfai_fiscal_period f ON f.id = n.period_id WHERE n.company_id = %s ORDER BY n.no", [w["bk"].cid]) == [("2025",), ("2025",), ("2025-2",)]


# R-076, R-078 (finding N1 of the review of step 4)
def test_a_file_counts_once_however_often_it_was_read(rw):
    w = another(rw, "TWI", "Twin Test Inc.")
    v = lambda total, number, day="2025-07-01": doc("Harbour Hardware", total, day, number, buyer="Twin Test Inc.")  # noqa: E731
    src, rid, _ = bought(w, "Harbour Hardware", "30.00", "2025-07-01", number="K-1", gst=None, buyer="Twin Test Inc.")
    press(w, src)
    # accepted: an AI puts no second reading beside it, whether it names no checksum or a wrong one, the same values or others, and as an income invoice neither
    for sha in (None, "0" * 64):
        for values, kind in ((v("30.00", "K-1"), "RECEIPT"), (v("99.00", "K-9"), "BILL"), ([("customer", "Harbour Hardware"), ("document_number", "K-9"), ("issue_date", "2025-07-01"), ("total", "99.00")], "INVOICE")):
            r = beside(w, src, values, sha, kind)
            assert (r["ok"], r["code"], r["field"]) == (False, "E-INVOICE-REVIEWED", "source_id"), r
    right = w["inst"].sql("SELECT blob_sha256 FROM tfai_source_record WHERE id = %s", [src])[0][0]
    assert beside(w, src, v("99.00", "K-9"), right)["outcome"] == "CONFLICT"  # as before
    assert readings(w, src) == [rid] and {k: x["total"] for k, x in counted(w)[0].items()} == {"K-1": 3000}
    # it waits and is read twice: one invoice in the list, the newer reading, with a remark; the older one is no longer reviewed
    two, old, _ = bought(w, "Harbour Hardware", "40.00", "2025-07-20", number="K-2", gst=None, buyer="Twin Test Inc.")
    r = beside(w, two, v("44.00", "K-3", "2025-07-20"))
    assert r.get("ok") is True, r
    new = r["record_id"]
    assert readings(w, two) == [old, new]
    r = w["inst"].call(w["bk"].owner, "invoice_review", company_id=w["bk"].cid, record_id=old, result="OK")
    assert (r["ok"], r["code"]) == (False, "E-EXTRACT-SUPERSEDED"), r
    r = ai(w, new)
    assert (r["result"], [x["code"] for x in r["findings"]]) == ("QUESTION", ["OTHER_READING"]), r
    assert [(x["record_id"], x["total"]) for x in page(w)["rows"] if x["source_id"] == two] == [(new, "44.00")]
    assert [x["number"] for x in web(w, "invoice_documents", side="EXPENSE", fiscal_year=2025)["documents"]] == ["K-3", "K-1"]
    assert counted(w)[1] == 1
    # the press ends the other reading, and the file counts once
    press(w, two)
    got, waits = counted(w)
    assert ({k: x["total"] for k, x in got.items()}, waits, readings(w, two)) == ({"K-1": 3000, "K-3": 4400}, 0, [new])
    assert [n for n, _ in numbers(w)] == ["T-Y25-0001", "T-Y25-0002"]
    # a file that is no longer accepted may be read again
    press(w, src, "REPLACE", note="Send the corrected one")
    assert beside(w, src, v("31.00", "K-1"))["ok"] is True


# R-059, R-081 (9.11, 9.12)
def test_a_receipt_without_the_number_of_the_supplier_costs_and_claims_nothing_and_a_paper_that_is_no_invoice_uses_no_number(rw):
    w = rw
    src = bought(w, "Quillworks", "150.00", "2025-11-03", number="Q-1", gst=None, subtotal="132.74", tax="17.26")[0]
    before = len(numbers(w))
    press(w, src)
    d = counted(w)[0]["Q-1"]
    assert (d["total"], d["itc"], [x["code"] for x in d["findings"]]) == (15000, 0, ["NO_SUPPLIER_NUMBER"])
    # a bank letter among the invoices
    src, rid = buy(w, "Harbour Bank", "10.00", "2025-11-04", gst=None, buyer=None, confirm=False)
    r = ai(w, rid, "NOT_INVOICE", document_kind="BANKING", points=[{"field": "document", "reason": "A notice about the fees of an account"}])
    assert r["result"] == "NOT_INVOICE"
    assert pressed_no(w, src, "NOT_INVOICE")["field"] == "document_kind"
    press(w, src, "NOT_INVOICE", document_kind="BANKING")
    assert len(numbers(w)) == before + 1
    assert [(x["source_id"], x["document_kind"]) for x in page(w)["other_kinds"]] == [(src, "BANKING")]


def test_the_number_of_a_policy_comes_back_after_a_year_and_a_name_in_chinese_is_a_seller(rw):
    w = another(rw, "POL", "Policy Test Inc.")
    who = {"gst": None, "buyer": "Policy Test Inc."}
    first = bought(w, "Lakehead Insurance", "500.00", "2025-07-02", number="POL-77", **who)[0]
    press(w, first)
    # 335 days later with another amount: the next year of the policy; the same amount, or a day nearby, stays a question
    assert bought(w, "Lakehead Insurance", "540.00", "2026-06-02", number="POL-77", **who)[2]["findings"] == []
    for total, day in (("500.00", "2026-06-03"), ("545.00", "2025-09-01")):
        said = bought(w, "Lakehead Insurance", total, day, number="POL-77", **who)[2]
        assert "DUPLICATE" in [x["code"] for x in said["findings"]], (total, day, said)
    # a seller printed in Chinese only is known by its letters, each one by its own
    a, b = (bought(w, n, "88.00", "2025-08-0" + d, number="Z-1", **who) for n, d in (("示例文具店", "1"), ("示例快递公司", "2")))
    assert a[2]["findings"] == [] and b[2]["findings"] == []
    assert press(w, a[0])["outcome"] == "RECORDED"
    assert "DUPLICATE" in [x["code"] for x in bought(w, "示例 文具店", "88.00", "2025-08-01", number="Z-1", **who)[2]["findings"]]
    key = lambda n: w["inst"].sql("SELECT tfai_supplier_key(%s)", [n])[0][0]  # noqa: E731
    assert len(key("示例文具店")) == 33 and key("示例文具店") == key("示例 文具店（）") != key("示例快递公司")
    assert (key("Lakehead 示例"), key("Café 9"), key("--"), key(None)) == ("LAKEHEAD", "CAF9", None, None)


def put_in(w, src, folder):
    """The Inbox folder in which the file of a source was found."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("INSERT INTO tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, outcome, source_id, folder, updated_at) "
                  "VALUES (%s, %s, %s, '1', 'paper.pdf', 'FILE', 'REGISTERED', 'DONE', 'REGISTERED', %s, %s, now())", [w["bk"].cid, str(uuid.uuid4()), uuid.uuid4().hex, src, folder])


# R-077 (9.18): the reading of a synthetic paper is typed here, so this shows what the fixed checks find whatever the AI says; what a real AI finds is seen at go-live
def test_ten_prepared_faults_and_an_ai_that_says_in_order_to_each_of_them(rw):
    w = rw
    ex, inc = "21-Invoice-Expense/2025", "22-Invoice-Income/2025"
    faults = [
        ("OTHER_BUYER", dict(buyer="Someone Else Ltd", number="F-1"), "2025-12-01", ex),
        ("BAD_ARITHMETIC", dict(subtotal="90.00", tax="13.00", number="F-2"), "2025-12-02", ex),
        ("NO_YEAR", dict(number="F-3"), "2019-12-03", ex),                                            # a wrong date: no fiscal year has it
        ("WRONG_YEAR", dict(number="F-4"), "2026-06-04", ex),                                         # it lies in the folder of the year before
        ("DUPLICATE", dict(number="N-1"), "2025-12-05", ex),                                          # the number of the first invoice, from the same supplier
        ("NO_SUPPLIER_NUMBER", dict(subtotal="100.00", tax="13.00", gst=None, number="F-6"), "2025-12-06", ex),
        (None, dict(number="F-7", gst=None), "2025-12-07", ex),                                                 # a private purchase: only a reader can see it
        (None, dict(number="F-8", buyer=None, gst=None), "2025-12-08", ex),                                     # no invoice at all: only a reader can see it
        (None, dict(number="F-9", gst=None), "2025-12-09", ex),                                                 # foreign, without a code: only a reader can see it
        ("WRONG_FOLDER", dict(number="F-10"), "2025-12-10", inc),
    ]
    found, missed = [], []
    for code, kw, day, folder in faults:
        src, rid = buy(w, "Northwind Office Supply", "113.00", day, confirm=False, **{"buyer": NAME, **kw})
        put_in(w, src, folder)
        r = ai(w, rid)
        codes = [x["code"] for x in r["findings"]]
        if code:
            assert code in codes and (r["result"], r["said"]) == ("QUESTION", "OK"), (code, r)
            found.append(code)
        else:
            assert (codes, r["result"]) == ([], "OK"), r
            missed.append(kw["number"])
            # an AI that does see it says so, and that is what the person reads
            r = ai(w, rid, "QUESTION", points=[{"field": "total", "reason": "Looks private, or is no invoice, or names no currency"}])
            assert r["result"] == "QUESTION" and page(w, source_id=src)["invoice"]["reviews"][0]["points"][0]["field"] == "total"
        assert state(w, src) == "WAITING"
        press(w, src, "REJECTED", note="A prepared fault")
    assert (len(found), missed) == (7, ["F-7", "F-8", "F-9"])


# R-078, R-081, R-169 (9.19, 9.20)
def test_the_decision_of_a_person_survives_the_ai_and_a_later_change_shows_who_and_why(rw):
    w, inst, bk = rw, rw["inst"], rw["bk"]
    src, rid, _ = bought(w, "Summit Couriers", "56.50", "2026-01-08", "REJECT", [{"field": "supplier", "reason": "The name is not readable"}], number="S-1", gst=None)
    assert pressed_no(w, src, who=bk.cpa, values={"party": "Summit Courier"})["code"] == "E-INVOICE-REASON"
    r = press(w, src, who=bk.cpa, values={"party": "Summit Courier"}, account="5200", reason="The paper shows the name")
    n = r["number"]
    # the AI runs again: a new reading is refused, a new review changes nothing
    now = page(w, source_id=src)["invoice"]
    assert now["record_id"] != rid and (now["values"]["supplier"]["value"], now["values"]["supplier"]["corrected"]) == ("Summit Courier", True)
    r = again(w, src, now["record_id"], doc("Summit Couriers", "56.50", "2026-01-08", "S-1"))
    assert (r["ok"], r["code"]) == (False, "E-INVOICE-REVIEWED"), r
    r = ai(w, now["record_id"], "REJECT", points=[{"field": "supplier", "reason": "Still not readable"}])
    assert (r["result"], r["state"]) == ("REJECT", "ACCEPTED")
    now = page(w, source_id=src)["invoice"]
    assert [(x["actor"], x["result"]) for x in now["reviews"]] == [("AI", "REJECT"), ("PERSON", "ACCEPTED"), ("AI", "REJECT")] and "S-1" in counted(w)[0]
    # the owner changes the account that the CPA accepted
    assert pressed_no(w, src, account="5300")["code"] == "E-REASON-MISSING"
    r = press(w, src, account="5300", reason="It was the monthly contract")
    assert (r["number"], r["change"]) == (n, {"account": {"old": "5200", "new": "5300"}})
    rows = {who: [x for x in inst.web_call(u, "invoice_documents", company_id=bk.cid, side="EXPENSE", fiscal_year=2025)["documents"] if x["source_id"] == src][0] for who, u in (("cpa", bk.cpa), ("owner", bk.owner))}
    assert (rows["cpa"]["changed"]["change"], rows["cpa"]["changed"]["reason"]) == ({"account": {"old": "5200", "new": "5300"}}, "It was the monthly contract")
    assert rows["owner"].get("changed") is None
    assert page(w, source_id=src, who=bk.cpa)["invoice"]["changed"]["result"] == "ACCEPTED"
    # what was corrected or decided is never deleted
    with pytest.raises(psycopg.Error):
        with psycopg.connect(inst.app_dsn(), autocommit=True) as c:
            c.execute("DELETE FROM tfai_invoice_review")


# correction 2 (Owner, 2026-12-28): the invoices without any question are accepted from one list, each one can be taken off it
def test_the_invoices_without_a_question_are_accepted_from_one_list(rw):
    w, inst = another(rw, "LST", "List Test Inc."), rw["inst"]
    kw = {"gst": None, "buyer": "List Test Inc."}
    a, b, d, e = (bought(w, f"Synthetic Supplier {x}", f"{n}0.00", f"2025-07-0{n}", number=f"L-{n}", **kw) for n, x in ((1, "A"), (2, "B"), (3, "D"), (4, "E")))
    asked = bought(w, "Synthetic Supplier F", "50.00", "2025-07-05", look="QUESTION", points=[{"field": "total", "reason": "Not clear"}], number="L-5", **kw)
    unseen = buy(w, "Synthetic Supplier G", "60.00", "2025-07-06", confirm=False, number="L-6", **kw)
    twin = bought(w, "Synthetic Supplier A", "10.00", "2025-07-01", number="L-1", **kw)
    assert twin[2]["result"] == "QUESTION"
    # in order for the AI, but with a doubt about one field: a person has to look at it (review round 1)
    doubt = bought(w, "Synthetic Supplier H", "70.00", "2025-07-07", points=[{"field": "document_number", "reason": "The last digit is hard to read"}], number="L-7", **kw)
    assert doubt[2]["result"] == "OK" and next(x["question"] for x in page(w)["rows"] if x["source_id"] == doubt[0]) is True
    r = page(w, filter="CLEAR")
    shown = [x["source_id"] for x in r["clear"]]
    assert {b[0], d[0], e[0]} <= set(shown) <= {a[0], b[0], d[0], e[0]} and r["clear_more"] is False and r["filter"] == "CLEAR"
    assert not {asked[0], unseen[0], twin[0], doubt[0]} & set(shown)
    row = next(x for x in r["clear"] if x["source_id"] == b[0])
    assert (row["record_id"], row["party"], row["number"], row["total"], row["issue"]) == (b[1], "Synthetic Supplier B", "L-2", "20.00", "2025-07-02") and row["copy_file_id"]
    ids = lambda *xs: [{"source_id": x[0], "record_id": x[1]} for x in xs]  # noqa: E731
    many = lambda who=None, call=inst.web_call, **p: call(who or w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, **{"mark": "ACCEPTED", **p})  # noqa: E731
    # wrong inputs, and nobody but a person in the web app
    for p in ({"invoices": []}, {"invoices": [{"source_id": b[0]}]}, {"invoices": ids(b, b)}, {"invoices": ids(b), "source_id": b[0]}, {"invoices": ids(b), "reason": "All of them"}, {"invoices": ids(*[b] * 51)}):
        r = many(**p)
        assert (r["ok"], r["code"], r["field"]) == (False, "E-INPUT", "invoices"), (p, r)
    r = many(invoices=ids(b), mark="REJECTED")
    assert (r["code"], r["field"]) == ("E-INPUT-TEXT", "reason")  # more than one may be rejected together, never without a reason
    r = many(invoices=ids(b), mark="OTHER")
    assert (r["code"], r["field"]) == ("E-INPUT", "mark")
    assert many(call=inst.call, invoices=ids(b))["ok"] is False and many(source_id=b[0], in_list=True)["code"] == "E-PARAM-UNKNOWN"
    assert numbers(w) == [] and page(w, filter="CLEAR")["clear"]
    r = many(invoices=ids(doubt))
    assert (r["outcome"], r["accepted"], [x["code"] for x in r["left"]], state(w, doubt[0])) == ("UNCHANGED", 0, ["E-INVOICE-REASON"], "WAITING")
    # one was decided meanwhile, one has a question, one was read as something else: they are left and named, the others count
    press(w, d[0], "REJECTED", note="Not ours")
    r = many(invoices=ids(b, d, asked, (e[0], b[1])))
    assert (r["ok"], r["outcome"], r["accepted"], len(r["numbers"])) == (True, "RECORDED", 1, 1), r
    assert [(x["source_id"], x["code"]) for x in r["left"]] == [(d[0], "E-STATE-TRANSITION"), (asked[0], "E-INVOICE-REASON"), (e[0], "E-NOT-FOUND")] and all(x["name"] for x in r["left"])
    assert (state(w, b[0]), state(w, d[0]), state(w, asked[0]), state(w, e[0])) == ("ACCEPTED", "REJECTED", "WAITING", "WAITING")
    r = many(invoices=ids(e, b))
    assert (r["accepted"], [x["code"] for x in r["left"]]) == (1, ["E-STATE-TRANSITION"])
    assert [s for _, s in numbers(w)] == ["GIVEN", "GIVEN"] and {"L-2", "L-4"} == set(counted(w)[0])
    r = many(invoices=ids(d))
    assert (r["ok"], r["outcome"], r["accepted"], r["numbers"]) == (True, "UNCHANGED", 0, [])
    # who decided stands on each invoice, as after its own press
    h = page(w, source_id=b[0])["invoice"]["reviews"]
    assert [(x["actor"], x["result"]) for x in h] == [("PERSON", "ACCEPTED"), ("AI", "OK")]


def ids(*xs):
    return [{"source_id": x[0], "record_id": x[1]} for x in xs]


def many(w, who=None, call=None, **p):
    return (call or w["inst"].web_call)(who or w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, **p)


def left(r):
    return [(x["source_id"], x["code"], x.get("findings")) for x in r["left"]]


# step 7, block 7.0 (R-243; 9.36, 9.37, 9.38)
def test_invoices_with_the_same_question_are_accepted_together_with_one_reason(rw):
    w, inst = another(rw, "QUE", "Question Test Inc."), rw["inst"]
    kw = {"gst": None, "buyer": "Someone Else Ltd"}
    ask = [bought(w, f"Synthetic Seller {x}", f"{n}1.00", f"2025-07-0{n}", number=f"Q-{n}", **kw) for n, x in enumerate("ABCD", 1)]
    two = bought(w, "Synthetic Seller E", "51.00", "2025-07-05", number="Q-5", **kw)
    put_in(w, two[0], "21-Invoice-Expense/2026")  # and it lies in the folder of another year
    clear = bought(w, "Synthetic Seller F", "61.00", "2025-07-06", number="Q-6", gst=None, buyer="Question Test Inc.")
    said = ai(w, two[1])
    assert {x["code"] for x in said["findings"]} == {"OTHER_BUYER", "WRONG_YEAR"}, said
    # the page: every question with its count, and the papers of the one that is chosen
    r = page(w, filter="FINDING", finding="OTHER_BUYER")
    assert (r["filter"], r["finding"], r["accept"], r["reason"], r["more"]) == ("FINDING", "OTHER_BUYER", True, True, False)
    assert {g["code"]: (g["count"], g["weight"]) for g in r["groups"]} == {"OTHER_BUYER": (5, "REASON"), "WRONG_YEAR": (1, "REASON")}
    rows = {x["source_id"]: x for x in r["list"]}
    assert set(rows) == {x[0] for x in [*ask, two]} and clear[0] not in rows
    assert all(rows[x[0]]["fits"] is True and "others" not in rows[x[0]] for x in ask)
    assert (rows[two[0]]["fits"], rows[two[0]]["stays"], rows[two[0]]["others"]) == (False, "E-INVOICE-REASON", ["WRONG_YEAR"])
    assert page(w, filter="FINDING")["finding"] == "OTHER_BUYER"  # the largest one first
    # without its reason, with a reason that is none, with a question that no list may answer: nothing is decided
    five = ids(*ask, two)
    p = {"mark": "ACCEPTED", "finding": "OTHER_BUYER", "reason": "Bought by a director for the company"}
    for change, code, field in (({"reason": None}, "E-INVOICE-REASON", "reason"), ({"reason": "ok"}, "E-INVOICE-REASON", "reason"), ({"finding": "BAD_ARITHMETIC"}, "E-INPUT", "finding"), ({"finding": "NO_AI_REVIEW"}, "E-INPUT", "finding"),
                                ({"finding": "SOMETHING"}, "E-INPUT", "finding"), ({"mark": "REJECTED"}, "E-INPUT", "finding"), ({"document_kind": "BANKING"}, "E-INPUT", "document_kind")):
        r = many(w, invoices=five, **{k: v for k, v in {**p, **change}.items() if v is not None})
        assert (r["ok"], r["code"], r["field"]) == (False, code, field), (change, r)
    assert many(w, call=inst.call, invoices=five, **p)["ok"] is False and numbers(w) == []
    # all five are ticked: four are accepted, the fifth stays with its second question
    r = many(w, invoices=five, **p)
    assert (r["ok"], r["outcome"], r["mark"], r["decided"], r["accepted"]) == (True, "RECORDED", "ACCEPTED", 4, 4), r
    assert left(r) == [(two[0], "E-INVOICE-REASON", ["WRONG_YEAR"])] and r["left"][0]["name"]
    assert len(set(r["numbers"])) == 4 and [s for _, s in numbers(w)] == ["GIVEN"] * 4
    assert state(w, two[0]) == state(w, clear[0]) == "WAITING"
    for x in ask:
        h = page(w, source_id=x[0])["invoice"]["reviews"][0]
        assert (h["actor"], h["result"], h["reason"]) == ("PERSON", "ACCEPTED", "Bought by a director for the company")
    assert set(counted(w)[0]) == {"Q-1", "Q-2", "Q-3", "Q-4"}

    # one that no reason helps, sent by a direct call: it is refused by itself, the others are accepted
    bad = bought(w, "Synthetic Seller G", "53.00", "2025-08-01", number="Q-7", subtotal="40.00", tax="5.20", **kw)
    more = [bought(w, f"Synthetic Seller {x}", f"{n}2.00", f"2025-08-0{n}", number=f"Q-{n}", **kw) for n, x in ((8, "H"), (9, "I"))]
    r = many(w, invoices=ids(more[0], bad, more[1]), **p)
    assert (r["accepted"], left(r)) == (2, [(bad[0], "E-INVOICE-REASON", ["BAD_ARITHMETIC"])]), r
    assert state(w, bad[0]) == "WAITING" and len(numbers(w)) == 6
    assert next(x for x in page(w, filter="FINDING", finding="OTHER_BUYER")["list"] if x["source_id"] == bad[0])["fits"] is False

    # one that was read again after the list was opened: it stays, and the person is told so
    kept, changed = (bought(w, f"Synthetic Seller {x}", f"{n}3.00", f"2025-09-0{n}", number=f"Q-1{n}", **kw) for n, x in ((1, "J"), (2, "K")))
    opened = {x["source_id"]: x["record_id"] for x in page(w, filter="FINDING", finding="OTHER_BUYER")["list"]}
    v = [(k, x) for k, x in inst.sql("SELECT key, value FROM tfai_extracted_value WHERE record_id = %s AND present ORDER BY ord", [changed[1]])]
    assert again(w, changed[0], changed[1], [(k, "24.00" if k == "total" else x) for k, x in v])["ok"] is True
    r = many(w, invoices=[{"source_id": x[0], "record_id": opened[x[0]]} for x in (kept, changed)], **p)
    assert (r["accepted"], left(r)) == (1, [(changed[0], "E-NOT-FOUND", None)]) and state(w, changed[0]) == "WAITING", r


# step 7, block 7.0 (R-244; 9.39)
def test_papers_are_rejected_or_called_no_invoice_together(rw):
    w = another(rw, "REJ", "Reject Test Inc.")
    kw = {"gst": None, "buyer": "Reject Test Inc."}
    first = bought(w, "Synthetic Seller", "10.00", "2025-07-01", number="R-1", **kw)
    press(w, first[0])
    twins = [bought(w, "Synthetic Seller", "10.00", "2025-07-01", number="R-1", **kw) for _ in range(3)]
    papers = [buy(w, f"Synthetic Bank {n}", f"{n}5.00", f"2025-07-1{n}", confirm=False, **kw) for n in (1, 2, 3)]
    for x in papers:
        ai(w, x[1], "NOT_INVOICE", document_kind="BANKING", points=[{"field": "total", "reason": "It is a statement of a bank"}])
    given = numbers(w)
    groups = {g["code"]: (g["count"], g["weight"]) for g in page(w, filter="FINDING")["groups"]}
    assert (groups["DUPLICATE"], groups["AI_NOT_INVOICE"]) == ((3, "REASON"), (3, "AI"))
    assert page(w, filter="FINDING", finding="AI_NOT_INVOICE")["accept"] is False
    for p, field in (({"mark": "REJECTED"}, "reason"), ({"mark": "NOT_INVOICE"}, "document_kind"), ({"mark": "NOT_INVOICE", "document_kind": "HOLIDAY"}, "document_kind"), ({"mark": "REJECTED", "reason": "The same again", "document_kind": "BANKING"}, "document_kind")):
        r = many(w, invoices=ids(*twins), **p)
        assert (r["ok"], r["field"]) == (False, field), (p, r)
    r = many(w, invoices=ids(*twins), mark="REJECTED", reason="The same receipt again")
    assert (r["outcome"], r["mark"], r["decided"], r["accepted"], r["numbers"], r["left"]) == ("RECORDED", "REJECTED", 3, 0, [], []), r
    r = many(w, invoices=ids(*papers), mark="NOT_INVOICE", document_kind="BANKING")
    assert (r["decided"], r["left"]) == (3, []), r
    assert [state(w, x[0]) for x in (*twins, *papers)] == ["REJECTED"] * 3 + ["NOT_INVOICE"] * 3 and numbers(w) == given
    # each of the six has its own decision in its history; one is changed back later, with a reason
    assert [page(w, source_id=x[0])["invoice"]["reviews"][0]["reason"] for x in twins] == ["The same receipt again"] * 3
    assert w["inst"].sql("SELECT count(*), count(DISTINCT source_id) FROM tfai_invoice_review WHERE company_id = %s AND actor = 'PERSON' AND result <> 'ACCEPTED'", [w["bk"].cid]) == [(6, 6)]
    r = press(w, papers[0][0], reason="It is an invoice of the bank")
    assert numbers(w) == [*given, (r["number"], "GIVEN")] and state(w, papers[0][0]) == "ACCEPTED"
    r = many(w, invoices=[{"source_id": str(uuid.uuid4()), "record_id": str(uuid.uuid4())} for _ in range(51)], mark="REJECTED", reason="All of them")
    assert (r["ok"], r["code"], r["field"], r["max"]) == (False, "E-INPUT", "invoices", 50)


# step 7, block 7.0 (R-247; 9.40)
def test_a_small_difference_between_the_lines_and_the_printed_total_is_accepted_with_a_reason(rw):
    w = another(rw, "SML", "Rounding Test Inc.")
    kw = {"gst": None, "buyer": "Rounding Test Inc."}
    small = bought(w, "Synthetic Grocer", "25.00", "2025-07-01", number="S-1", lines=[("Tea", "12.02"), ("Rice", "13.01")], **kw)
    edge = bought(w, "Synthetic Market", "26.00", "2025-07-02", number="S-2", lines=[("Tea", "12.00"), ("Rice", "15.00")], **kw)
    over = bought(w, "Synthetic Bazaar", "26.00", "2025-07-03", number="S-3", lines=[("Tea", "12.00"), ("Rice", "15.01")], **kw)
    large = bought(w, "Synthetic Store", "25.00", "2025-07-04", number="S-4", lines=[("Tea", "15.00"), ("Rice", "15.00")], **kw)
    assert [[x["code"] for x in s[2]["findings"]] for s in (small, edge, over, large)] == [["SMALL_DIFFERENCE"], ["SMALL_DIFFERENCE"], ["BAD_ARITHMETIC"], ["BAD_ARITHMETIC"]]
    r = pressed_no(w, large[0], reason="Never mind")
    assert (r["code"], [x["code"] for x in r["items"]], r["difference"]) == ("E-INVOICE-CHECK", ["BAD_ARITHMETIC"], {"total": "-5.00", "lines": "-5.00"}), r
    assert pressed_no(w, small[0])["code"] == "E-INVOICE-REASON"
    r = many(w, invoices=ids(small, edge, over), mark="ACCEPTED", finding="SMALL_DIFFERENCE", reason="Rounded at the till")
    assert (r["accepted"], left(r)) == (2, [(over[0], "E-INVOICE-REASON", ["BAD_ARITHMETIC"])]), r
    got = counted(w)[0]
    assert set(got) == {"S-1", "S-2"}  # the printed total counts, not the sum of the lines
    assert w["inst"].sql("SELECT document_number, total_minor FROM tfai_supplier_document WHERE company_id = %s AND source_id::text = ANY (%s) ORDER BY 1", [w["bk"].cid, [small[0], edge[0]]]) == [("S-1", 2500), ("S-2", 2600)]
    assert w["inst"].sql("SELECT status, count(*) FROM tfai_exception WHERE company_id = %s AND code = 'DOCUMENT_TOTAL_MISMATCH' AND subject_id::text = ANY (%s) GROUP BY 1", [w["bk"].cid, [small[0], edge[0]]]) == [("RESOLVED", 2)]


# correction 2: while invoices wait for the review, nobody can say that no T4A is needed
def test_the_t4a_is_open_while_invoices_wait_for_the_review(rw):
    w = another(rw, "TFA", "Slip Test Inc.")
    said = lambda: {x["type"]: x for x in web(w, "tax_worksheets", fiscal_year=2025)["returns"] if str(x["year"]) == "2025"}  # noqa: E731
    assert (said()["T4A"]["applies"], said()["T4A_NR"]["applies"]) == ("NO", "NO")
    src = bought(w, "Synthetic Helper", "800.00", "2025-08-01", number="H-1", gst=None, buyer="Slip Test Inc.")[0]
    assert (said()["T4A"]["applies"], said()["T4A_NR"]["applies"]) == ("UNCERTAIN", "UNCERTAIN")
    press(w, src, "REJECTED", note="Not ours")
    assert said()["T4A"]["applies"] == "NO"


# correction 2: a ledger whose accounts have only names (no chart of accounts was read)
def test_the_accounts_of_a_ledger_without_a_chart_get_their_kind_from_the_name(rw):
    w = another(rw, "NAM", "Names Test Inc.")
    coa_seed.NO_CHART.add(w["bk"].cid)
    names = {"Parking": "COST", "Vehicle Fuel": "COST", "Internet": "COST", "Allowance for doubtful accounts": "OTHER", "Accounts Payable": "PAYABLE", "Synthetic Something": "OTHER"}
    rows = "".join(f"{n},2025-07-0{i},Synthetic entry,{'10.00' if i % 2 else ''},{'' if i % 2 else '10.00'}\n" for i, n in enumerate(names, 1))
    export(w, "Synthetic\nAccount Transactions (General Ledger)\nDate Range: 2025-06-10 to 2026-05-31\n\nAccount,Date,Description,Debit,Credit\n" + rows, "GL_DETAIL",
           {"account": "Account", "date": "Date", "description": "Description", "debit": "Debit", "credit": "Credit"})
    assert dict(w["inst"].sql("SELECT account, role FROM tfai_invoice_roles(%s)", [w["bk"].cid])) == names


# R-076 (9.2)
def test_thirty_invoices_go_one_after_the_other_within_a_second_each(rw):
    w = another(rw, "THI", "Thirty Test Inc.")
    made_of = [bought(w, f"Synthetic Supplier {n:02d}", "30.00", f"2025-{7 + n // 28:02d}-{1 + n % 28:02d}", number=f"X-{n}", gst=None, buyer="Thirty Test Inc.")[0] for n in range(30)]
    at_hand, slowest = page(w)["invoice"]["source_id"], 0
    for src in made_of[:5]:
        assert at_hand == src
        start = time.monotonic()
        press(w, src)
        nxt = page(w, after=src)["invoice"]
        slowest = max(slowest, time.monotonic() - start)
        at_hand = nxt["source_id"]
        assert nxt["copy_file_id"] and nxt["values"]["total"]["value"] == "30.00"
    assert slowest < 1, slowest


# R-076 (finding B2 of the review of step 4)
def test_an_acceptance_of_a_person_before_the_review_goes_on_and_what_only_the_system_took_in_waits(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "rvu", ledger=False, accept=False)
    inst, bk = w["inst"], w["bk"]
    years(w, ("2024", "2024-06-10", "2025-06-09"), *JUNE)
    back = lambda: inst.manage("migrate", "--database", "operator", "banking", "0053_exchange_rates")  # noqa: E731
    back()
    # the older version: read, confirmed and registered; no review
    src, rid = {}, {}
    for n, k in enumerate(("mark", "inbox", "system", "later", "rejected", "closed", "twice")):
        src[k], rid[k] = buy(w, f"Synthetic Supplier {k}", f"{30 + n}.00", "2025-03-01" if k == "closed" else f"2025-07-{10 + n}", number=f"{k}-1", gst=None, buyer=NAME)
    # one file was read a second time beside the first reading, and both were confirmed: the older version counts it twice
    other = beside(w, src["twice"], doc("Synthetic Supplier twice", "99.00", "2025-07-16", "twice-2", buyer=NAME))
    web(w, "extraction_confirm", record_id=other["record_id"], decisions=[{"value_id": x["value_id"], "value_sha256": x["value_sha256"], "decision": "CONFIRM"} for x in other["values"] if x["present"]])
    web(w, "invoice_reconcile", fiscal_year=2025, side="EXPENSE")  # the check of the older version took them into its list
    assert inst.sql("SELECT count(*) FROM tfai_supplier_document WHERE company_id = %s", [bk.cid]) == [(8,)]
    T = "2025-12-01T10:00:00+00:00"
    with psycopg.connect(inst.super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        # system: the file was registered before the Inbox asked for a decision; later: a person decided only after the file had been read
        for k, by, at in (("inbox", bk.cpa["id"], T), ("system", None, None), ("later", bk.cpa["id"], "2099-01-01T00:00:00+00:00")):
            c.execute("UPDATE tfai_source_record SET inbox_file_id = %s WHERE id = %s", [f"SyntheticCarried-{k}", src[k]])
            c.execute("INSERT INTO tfai_inbox_file (company_id, file_id, revision, name, folder, state, reason, decided_at, decided_by_id, first_seen, last_seen) "
                      "VALUES (%s, %s, 'r1', %s, '30-Expense-Invoice', 'ACCEPTED', %s, %s, %s, now(), now())", [bk.cid, f"SyntheticCarried-{k}", f"{k}.pdf", "Paid by card" if by else None, at, by])
        for k, m, note in (("mark", "ACCEPTED", None), ("twice", "ACCEPTED", None), ("rejected", "REJECTED", "Not ours")):
            c.execute("INSERT INTO tfai_invoice_mark (company_id, source_id, mark, note, marked_by_id, marked_at) VALUES (%s, %s, %s, %s, %s, %s)", [bk.cid, src[k], m, note, bk.owner["id"], T])
        c.execute("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, proof, acted_by_id, acted_at) VALUES (%s, '2024-06-10', '2025-06-09', 'LOCK', '{}', %s, %s)", [bk.cid, bk.cpa["id"], T])
    old = inst.sql("SELECT source_id, mark, note, marked_by_id, marked_at FROM tfai_invoice_mark ORDER BY source_id")
    inst.manage("migrate", "--database", "operator", "--noinput")
    name = {v: k for k, v in src.items()}
    held = lambda: {name[str(s)]: x for s, *x in inst.sql("SELECT source_id, mark, carried, note, marked_by_id, marked_at = %s FROM tfai_invoice_mark WHERE company_id = %s", [T, bk.cid])}  # noqa: E731
    want = {"mark": ["ACCEPTED", "MARK", None, bk.owner["id"], True], "inbox": ["ACCEPTED", "INBOX", "Paid by card", bk.cpa["id"], True], "closed": ["ACCEPTED", "YEAR", None, bk.cpa["id"], True],
            "twice": ["ACCEPTED", "MARK", None, bk.owner["id"], True], "rejected": ["REJECTED", None, "Not ours", bk.owner["id"], True]}
    assert held() == want, "each with its own person and time; what only the system accepted has none"
    # back: the older version finds what it had; forward again: the same
    back()
    assert inst.sql("SELECT source_id, mark, note, marked_by_id, marked_at FROM tfai_invoice_mark ORDER BY source_id") == old
    inst.manage("migrate", "--database", "operator", "--noinput")
    assert held() == want
    # what was accepted counts, what waits is said and listed, first in the review
    got, waits = counted(w)
    assert (sorted(got), waits) == (["inbox-1", "mark-1", "twice-1"], 2), "the file that was read twice counts once, with the reading that was registered first"
    assert {name[x["source_id"]]: (x["mark"], x.get("carried")) for x in web(w, "invoice_documents", side="EXPENSE", fiscal_year=2025)["documents"]} == {
        "mark": ("ACCEPTED", "MARK"), "inbox": ("ACCEPTED", "INBOX"), "system": ("WAITING", None), "later": ("WAITING", None), "rejected": ("REJECTED", None), "twice": ("ACCEPTED", "MARK")}
    assert page(w)["invoice"]["source_id"] == src["system"] and numbers(w) == []
    said = page(w, source_id=src["inbox"])["invoice"]
    assert (said["state"], said["carried"]["from"], said.get("reviews") or []) == ("ACCEPTED", "INBOX", []) and said["carried"]["by"] and said["carried"]["at"].startswith("2025-12-01"), "no review is made up"
    # an AI does not replace it by a new reading; one that waits may be read again
    v = lambda k, total: doc(f"Synthetic Supplier {k}", total, "2025-07-11", f"{k}-1")  # noqa: E731
    assert again(w, src["inbox"], rid["inbox"], v("inbox", "99.00"))["code"] == "E-INVOICE-REVIEWED"
    assert again(w, src["system"], rid["system"], v("system", "32.00"))["ok"] is True
    # the review of a person takes its place, and gives the number
    r = press(w, src["inbox"], reason="Compared with the paper")
    assert r["number"] == "C-Y25-0001", r
    assert held()["inbox"][:2] == ["ACCEPTED", None]
    # the file that had been read twice: nothing is put beside it, the person sees the remark, and the press ends the second reading
    assert beside(w, src["twice"], v("twice", "36.00"))["code"] == "E-INVOICE-REVIEWED"
    now = page(w, source_id=src["twice"])["invoice"]
    assert (now["record_id"], [x["code"] for x in now["findings"]]) == (rid["twice"], ["OTHER_READING"]) and readings(w, src["twice"]) == [rid["twice"], other["record_id"]]
    assert press(w, src["twice"], reason="Compared with the paper")["number"] == "C-Y25-0002"
    assert readings(w, src["twice"]) == [rid["twice"]] and counted(w)[0]["twice-1"]["total"] == 3600


def test_the_review_goes_back_and_forward_and_stays_once_a_person_has_decided(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "rvr", accept=False)
    bk = Books(inst, "RVR")
    w = {"inst": inst, "bk": bk}
    src, rid = buy(w, "Harbour Hardware", "30.00", "2026-03-11", number="H-5", gst=None, buyer=None)
    ai(w, rid)
    head = _head(inst)
    was = _functions(inst), inst.sql("SELECT name, params, types, client_use, description FROM tfai_tool ORDER BY name")
    inst.manage("migrate", "--database", "operator", "banking", "0053_exchange_rates")
    assert _head(inst) == 67 and inst.sql("SELECT to_regclass('public.tfai_invoice_review') IS NULL AND to_regprocedure('public.tfai_invoice_decide_do(uuid,bigint,jsonb)') IS NULL") == [(True,)]
    inst.manage("migrate", "--database", "operator")
    assert _head(inst) == head and (_functions(inst), inst.sql("SELECT name, params, types, client_use, description FROM tfai_tool ORDER BY name")) == was
    press(w, src, reason="No AI looked at it")
    r = inst.manage("migrate", "--database", "operator", "banking", "0053_exchange_rates", check=False)
    assert r.returncode != 0 and "E-REVIEW-HISTORY" in r.stderr and _head(inst) == 68  # the later ones are undone, this one stands
