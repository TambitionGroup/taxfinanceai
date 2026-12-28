"""TFAI-DEC-NEXT-003, step 4 of the next version, K3: the Inbox can be changed until the year is closed (banking 0058; TFAI-NVR-002 R-057, R-059 to R-063,
R-066, R-067; criteria 7.5 to 7.9, 7.14 to 7.18 and 7.20). The AI says what it sees in a new file, a person decides; a file that something speaks
against waits and is named; what a person corrects or takes out stops counting at once. The agent is signed as K4 signs. Isolated synthetic
instances; synthetic data only. The page has its own tests in worker/test/inbox_change.test.mjs, the agent in worker/test/k4_desk.test.mjs."""
import json
import uuid

import psycopg
import pytest

from .b19_world import Books
from .h2 import fid
from .test_invoice_review import another, bought, counted, numbers, press, state, years, JUNE
from .test_r1c_clients import CSV, ag, cpa, cpa_no, cw, did, enter, look, use  # noqa: F401 (cw is the installation with the agent)
from .test_wp02_intake import at, files, ok, refused, reg_body, register
from .test_wp05_match import world
from .test_wp13_invoices import buy, refused as no, web
from .test_wp15_registers import made
from .test_wp16_cpa import TODAY, chart, tb
from .test_wui_folders import _functions, _head

BANK, BILLS = "2026/21-Banking", "2026/24-Invoice-Expense"


def entry(f, name, folder=BANK):
    return {"file_id": f["file_id"], "revision": f["m1"]["head_revision"], "name": name, "folder": folder, "sha256": f["sha256"]}


def ref(e):
    return {"file_id": e["file_id"], "revision": e["revision"]}


def end(w, co, rid, items=()):
    return ok(ag(w, "agent_intake_progress", {"company_id": co["cid"], "request_id": rid, "items": list(items), "run_state": "DONE"}, company=co["cid"]))


def take_in(w, co, f, c, e):
    """One accepted file through the Drive agent: copied, checked and on record."""
    cpa(w, co, "inbox_decide", decision="ACCEPT", files=[ref(e)])
    rid, seen = look(w, co, e)
    assert seen[e["file_id"]]["state"] == "PENDING", seen
    r = ok(register(w, co, reg_body(w, co, f, c, name=e["name"], request_id=rid)))
    assert r["outcome"] == "REGISTERED", r
    end(w, co, rid, [e])
    return w["inst"].sql("SELECT id::text FROM tfai_source_record WHERE company_id = %s AND inbox_file_id = %s", [co["cid"], e["file_id"]])[0][0]


def shown(w, co, name):
    r = [f for f in cpa(w, co, "inbox_list")["files"] if f["name"] == name]
    assert len(r) == 1, r
    return r[0]


def jobs(w, *kinds, answer=None):
    """What the Drive agent is told to do now, of these kinds; everything else is answered on the way."""
    out = []
    for _ in range(20):
        n = ok(ag(w, "agent_desk_next", {}, when=w["now"]))
        for f in n["folders"]:
            ok(ag(w, "agent_desk_ack", {"folders": [{**{k: f[k] for k in ("company_id", "path", "parent_id") if k in f}, "folder_id": f.get("folder_id") or fid("made")}]}, when=w["now"]))
        j = n.get("job")
        if j:
            if j["kind"] in kinds:
                out.append(j)
            ok(ag(w, "agent_desk_ack", {"job": {"kind": j["kind"], "id": j["id"], **({"result_id": "perm-1"} if j["kind"] == "SHARE" else {}), **((answer or {}) if j["kind"] in kinds else {})}}, when=w["now"]))
        elif not n["folders"]:
            return out
    raise AssertionError("the agent never ends")


# ---------------------------------------------------------------- new files (R-059 to R-062; 7.5 to 7.9, 7.18)
def test_the_same_content_under_another_name_is_named_and_never_taken_in_twice(cw):  # noqa: F811
    a, b, inst = cw["cos"]["A"], cw["cos"]["B"], cw["inst"]
    data = b"date,amount\n2026-07-02,10.00\n"
    f1, c1 = files(cw, a, data, media=CSV)
    f2, _ = files(cw, a, data, media=CSV)
    e1, e2 = entry(f1, "july.csv"), entry(f2, "again.csv", BILLS)
    rid, _ = look(cw, a, e1)
    end(cw, a, rid, [e1])
    take_in(cw, a, f1, c1, e1)
    rid, seen = look(cw, a, e1, e2)
    end(cw, a, rid, [e1, e2])
    got = shown(cw, a, "again.csv")
    assert got["state"] == "WAITING" and [(x["code"], x["name"], x["kind"], x["folder"], bool(x["at"])) for x in got["findings"]] == [("DUPLICATE", "july.csv", "BANKING", BANK, True)]
    r = inst.web_call(a["owner"], "inbox_decide", company_id=a["cid"], decision="ACCEPT", files=[ref(e2)])
    assert (r["ok"], r["code"]) == (False, "E-INBOX-DUPLICATE"), r
    assert cpa(cw, a, "inbox_decide", decision="ACCEPT", all=True, files=[ref(e2)])["files"] == 0
    assert inst.sql("SELECT count(*) FROM tfai_source_record WHERE company_id = %s AND blob_sha256 = %s", [a["cid"], f1["sha256"]]) == [(1,)]
    # another company may have the same paper, and hears nothing of this one
    f3, c3 = files(cw, b, data, media=CSV)
    e3 = entry(f3, "july.csv")
    rid, _ = look(cw, b, e3)
    end(cw, b, rid, [e3])
    assert "findings" not in shown(cw, b, "july.csv") or not shown(cw, b, "july.csv")["findings"]
    take_in(cw, b, f3, c3, e3)


def test_the_year_and_the_kind_the_ai_sees_change_nothing_until_a_person_does(cw):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    f1, c1 = files(cw, a, b"an invoice of another year", media=CSV)
    f2, c2 = files(cw, a, b"a statement among the invoices", media=CSV)
    e1, e2 = entry(f1, "old bill.csv", BILLS), entry(f2, "statement.csv", BILLS)
    rid, _ = look(cw, a, e1, e2)
    end(cw, a, rid, [e1, e2])
    ai = lambda e, **p: inst.call(a["owner"], "inbox_check", company_id=a["cid"], **ref(e), **p)  # noqa: E731
    assert [x["code"] for x in did(ai(e1, year=2025, kind="INVOICE_EXPENSE", company_ok=True, legible=True, note="Dated 2025-06-30"))["findings"]] == ["YEAR"]
    assert did(ai(e2, year=2026, kind="BANKING", company_ok=False))["findings"] == [{"code": "KIND", "proposed": "BANKING"}, {"code": "COMPANY"}]
    assert ai(e2, kind="LETTER")["code"] == "E-INPUT" and ai(e2, year=12)["field"] == "year"
    assert inst.call(a["owner"], "inbox_check", company_id=a["cid"], file_id=e2["file_id"], revision="another", kind="BANKING")["code"] == "E-INBOX-CHANGED"
    assert [(x["folder"], x["state"], x["findings"][0]["proposed"]) for x in (shown(cw, a, "old bill.csv"), shown(cw, a, "statement.csv"))] == [(BILLS, "WAITING", 2025), (BILLS, "WAITING", "BANKING")]
    r = cpa(cw, a, "inbox_decide", decision="ACCEPT", all=True, kind="INVOICE_EXPENSE", files=[ref(e1), ref(e2)])
    assert r["files"] == 0 and {x["name"] for x in r["waiting"]} == {"old bill.csv", "statement.csv"}
    # the AI cannot make the change itself; the press of a person in the web app does
    assert inst.call(a["owner"], "inbox_change", company_id=a["cid"], **ref(e2), action="CHANGE", kind="BANKING")["code"] == "E-CONFIRM-PERSON"
    assert cpa_no(cw, a, "inbox_change", **ref(e2), action="CHANGE", kind="INVOICE_EXPENSE") == "E-INBOX-SAME"
    assert cpa_no(cw, a, "inbox_change", **ref(e2), action="CHANGE") == "E-INPUT-MISSING"
    assert cpa_no(cw, a, "inbox_change", **ref(e2), action="TAKE_BACK") == "E-INBOX-STATE"
    assert cpa(cw, a, "inbox_change", **ref(e2), action="CHANGE", kind="BANKING")["folder"] == BANK
    assert cpa(cw, a, "inbox_change", **ref(e1), action="CHANGE", year=2025)["folder"] == "2025/24-Invoice-Expense"
    now = shown(cw, a, "statement.csv")
    assert (now["folder"], now["drive_folder"], now["state"], [x["code"] for x in now["findings"]]) == (BANK, BILLS, "WAITING", ["COMPANY"])
    # the agent finds the file where it was, and hears the corrected place: the copy gets the right year
    rid, seen = look(cw, a, e1, e2)
    assert seen[e1["file_id"]]["folder"] == "2025/24-Invoice-Expense" and seen[e2["file_id"]]["folder"] == BANK
    end(cw, a, rid, [e1, e2])
    assert shown(cw, a, "old bill.csv")["folder"] == "2025/24-Invoice-Expense"
    take_in(cw, a, f1, c1, e1)
    assert inst.sql("SELECT folder FROM tfai_intake_item WHERE company_id = %s AND file_id = %s AND source_id IS NOT NULL", [a["cid"], e1["file_id"]]) == [("2025/24-Invoice-Expense",)]
    # moved in Google Drive afterwards: the new place counts
    rid, _ = look(cw, a, entry(f2, "statement.csv", "2026/25-Tax-Form"))
    end(cw, a, rid, [e1, entry(f2, "statement.csv", "2026/25-Tax-Form")])
    assert [shown(cw, a, "statement.csv").get(k) for k in ("folder", "drive_folder")] == ["2026/25-Tax-Form", None]


def test_twenty_files_of_one_kind_are_processed_and_the_two_unreadable_ones_wait_with_their_reason(cw):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    many = [entry(files(cw, a, f"receipt {n}".encode(), media=CSV)[0], f"receipt {n:02}.csv", "2026/23-Invoice-Income") for n in range(20)]
    other = entry(files(cw, a, b"a letter", media=CSV)[0], "letter.csv", "2026/29-CRA-Notices")
    rid, _ = look(cw, a, *many, other)
    end(cw, a, rid, [*many, other])
    for e in many[3:5]:
        did(inst.call(a["owner"], "inbox_check", company_id=a["cid"], **ref(e), legible=False, note="Only the upper half is on the picture"))
    r = cpa(cw, a, "inbox_decide", decision="ACCEPT", all=True, kind="INVOICE_INCOME", files=[ref(e) for e in many])
    assert r["files"] == 18 and [(x["name"], [f["code"] for f in x["findings"]]) for x in sorted(r["waiting"], key=lambda x: x["name"])] == [("receipt 03.csv", ["LEGIBLE"]), ("receipt 04.csv", ["LEGIBLE"])]
    states = dict(inst.sql("SELECT name, state FROM tfai_inbox_file WHERE company_id = %s AND (name LIKE 'receipt %%' OR name = 'letter.csv')", [a["cid"]]))
    assert states.pop("letter.csv") == "WAITING" and sorted(k for k, v in states.items() if v == "WAITING") == ["receipt 03.csv", "receipt 04.csv"] and len(states) == 20
    # a person who looked at one of them may take it all the same
    assert cpa(cw, a, "inbox_decide", decision="ACCEPT", files=[ref(many[3])])["files"] == 1


# ---------------------------------------------------------------- files on record (R-057, R-063, R-066, R-067; 7.14 to 7.17)
def test_the_copy_follows_the_correction_and_the_original_is_never_touched(cw):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    f, c = files(cw, a, b"date,amount\n2026-08-02,30.00\n", media=CSV)
    e = entry(f, "august.csv")
    rid, _ = look(cw, a, e)
    end(cw, a, rid, [e])
    src = take_in(cw, a, f, c, e)
    jobs(cw)
    cpa(cw, a, "client_set", code="a123", gmail="pat.example@gmail.com", month_limit="744")  # the code of the company is the first part of the name of a copy
    assert cpa_no(cw, a, "inbox_change", **ref(e), action="CHANGE", year=2025) == "E-INPUT-TEXT"  # it was read already: the reason is asked
    r = cpa(cw, a, "inbox_change", **ref(e), action="CHANGE", year=2025, reason="It belongs to the year before")
    assert (r["folder"], r["sources"]) == ("2025/21-Banking", 1)
    [j] = jobs(cw, "MOVE")
    assert (j["id"], j["folder_id"], j["path"]) == (c["file_id"], a["roots"]["PROCESSED"]["folder_id"], ["2025"]) and jobs(cw, "MOVE") == []
    assert inst.sql("SELECT moved_at IS NOT NULL, code FROM tfai_copy_move WHERE copy_file_id = %s", [c["file_id"]]) == [(True, None)]
    assert inst.sql("SELECT name FROM tfai_copy_name WHERE company_id = %s AND source_id = %s", [a["cid"], src]) == [("A123_2025_21-Banking_august.csv",)]
    # taken out: marked, its copy goes to the archive, and nothing reads it any more; the record itself stays
    done = lambda: [x["name"] for x in cpa(cw, a, "processed_list")["files"]]  # noqa: E731
    r = cpa(cw, a, "inbox_change", **ref(e), action="TAKE_OUT", reason="Not of this company")
    now = shown(cw, a, "august.csv")
    assert (now["state"], now["reason"]) == ("REMOVED", "Not of this company") and cpa(cw, a, "inbox_list")["counts"]["REMOVED"] == 1
    assert "august.csv" not in done() and inst.sql("SELECT integrity_state FROM tfai_source_record WHERE id = %s", [src]) == [("VERIFIED",)]
    assert inst.call(a["owner"], "source_get", company_id=a["cid"], source_id=src)["ok"] is False
    [j] = jobs(cw, "MOVE", answer={"code": "E-DESK-GONE"})
    assert (j["id"], j["folder_id"], j["path"]) == (c["file_id"], a["home"], ["90-Archive", "2025"])
    assert inst.sql("SELECT moved_at, code FROM tfai_copy_move WHERE copy_file_id = %s", [c["file_id"]]) == [(None, "E-DESK-GONE")]
    assert cpa_no(cw, a, "inbox_decide", decision="ACCEPT", files=[ref(e)]) == "E-INBOX-REMOVED"
    rid, seen = look(cw, a, e)
    end(cw, a, rid, [e])
    assert shown(cw, a, "august.csv")["state"] == "REMOVED"  # still in the Inbox, still out
    r = cpa(cw, a, "inbox_change", **ref(e), action="TAKE_BACK", reason="It was right")
    assert shown(cw, a, "august.csv")["state"] == "ACCEPTED" and "august.csv" in done()
    assert [j["path"] for j in jobs(cw, "MOVE")] == [["2025"]]
    text = json.dumps(cpa(cw, a, "log_list"))
    assert "File taken out: august.csv." in text and "File taken back: august.csv." in text and "from 2026/21-Banking to 2025/21-Banking" in text
    assert inst.sql("SELECT count(*) FROM tfai_copy_move WHERE copy_file_id = %s", [e["file_id"]]) == [(0,)]


def test_a_client_changes_nothing_and_a_closed_year_refuses_everyone(cw):  # noqa: F811
    a, inst = cw["cos"]["A"], cw["inst"]
    cpa(cw, a, "client_set", code="a123", gmail="pat.example@gmail.com", month_limit="744")
    r, s = enter(cw, "google-client-inbox", "pat.example@gmail.com")
    did(r)
    f, _ = files(cw, a, b"a closed year", media=CSV)
    e = entry(f, "closed.csv")
    rid, _ = look(cw, a, e)
    end(cw, a, rid, [e])
    assert use(cw, s, "inbox_change", a, **ref(e), action="TAKE_OUT")["code"] == "E-AUTH-ROLE"
    inst.sql("INSERT INTO tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at) VALUES (%s, '2026-06-01', '2027-05-31', 'LOCK', 'Synthetic', '{}', %s, now())", [a["cid"], a["owner"]["id"]])
    try:
        assert shown(cw, a, "closed.csv")["locked"] is True
        for p in ({"action": "TAKE_OUT"}, {"action": "CHANGE", "year": 2025}, {"action": "CHANGE", "kind": "TAX_SLIP"}):
            r = inst.web_call(a["owner"], "inbox_change", company_id=a["cid"], **ref(e), **p, reason="Synthetic")
            assert (r["ok"], r["code"], r["year"], r["period_end"]) == (False, "E-YEAR-LOCKED", 2026, "2027-05-31"), r
        assert shown(cw, a, "closed.csv")["folder"] == BANK
    finally:
        inst.sql("DELETE FROM tfai_year_lock WHERE company_id = %s", [a["cid"]])
    assert cpa(cw, a, "inbox_change", **ref(e), action="TAKE_OUT")["sources"] == 0  # nothing was read from it: no reason is asked


# R-024 (7.20), the part of the database: the agent says which labels it saw
def test_a_mail_with_the_labels_of_two_companies_waits_and_an_own_answer_is_skipped(cw):  # noqa: F811
    a, b, inst = cw["cos"]["A"], cw["cos"]["B"], cw["inst"]
    for co, code in ((a, "a123"), (b, "b123")):
        cpa(cw, co, "client_set", code=code, gmail=f"{code}.example@gmail.com", month_limit="744")
    inst.call(a["owner"], "intake_request", company_id=a["cid"])
    rid = str(inst.sql("SELECT id FROM tfai_intake_request WHERE company_id = %s AND state IN ('REQUESTED', 'RUNNING')", [a["cid"]])[0][0])
    ok(ag(cw, "agent_run_requests", {}, when=cw["now"]))
    step = lambda s, **p: ag(cw, "agent_mail", {"company_id": a["cid"], "request_id": rid, "step": s, **p}, company=a["cid"], when=cw["now"])  # noqa: E731
    r = ok(step("START"))
    assert r["label"].endswith("/A123") and len(r["others"]) == 1 and r["others"][0].endswith("/B123")
    ok(step("FOUND", ids=["two-1", "own-1"]))
    ok(step("NEXT"))
    assert ok(step("DONE", message={"id": "two-1", "code": "E-MAIL-TWO"}))["state"] == "ASKED"
    assert ok(step("DONE", message={"id": "own-1", "code": "E-MAIL-OWN"}))["state"] == "OWN"
    mail = cpa(cw, a, "inbox_list")["mail"]
    assert [x.get("asked") for x in mail["open"]] == [True] and cpa(cw, b, "inbox_list")["mail"]["open"] == []
    # the question stays until the labels are right: with the next look the message is asked for again
    ok(step("FOUND", ids=["two-1", "own-1"]))
    assert dict(inst.sql("SELECT message_id, state FROM tfai_mail_message WHERE company_id = %s AND message_id IN ('two-1', 'own-1')", [a["cid"]])) == {"two-1": "NEW", "own-1": "OWN"}
    assert refused(step("ELSE")) == "E-AGENT-MALFORMED"
    ok(ag(cw, "agent_intake_progress", {"company_id": a["cid"], "request_id": rid, "items": [], "run_state": "DONE"}, company=a["cid"]))


# ---------------------------------------------------------------- what rests on a file (7.14, 7.16)
def in_inbox(w, src, folder, name="paper.pdf"):
    """The file of a source as it lies in the Inbox, accepted and on record."""
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        f, copy, sha, size = c.execute("SELECT inbox_file_id, copy_file_id, blob_sha256, size_bytes FROM tfai_source_record WHERE id = %s", [src]).fetchone()
        c.execute("INSERT INTO tfai_inbox_file (company_id, file_id, revision, name, folder, state, first_seen, last_seen, sha256) VALUES (%s, %s, '1', %s, %s, 'ACCEPTED', now(), now(), %s)", [w["bk"].cid, f, name, folder, sha])
        c.execute("INSERT INTO tfai_intake_receipt (id, company_id, inbox_file_id, inbox_revision, kind, outcome, source_id, sha256, md5, size_bytes, copy_file_id, copy_revision, verifier_kind, verifier_version, agent_id, recorded_at) "
                  "VALUES (%s, %s, %s, '1', 'FILE', 'REGISTERED', %s, %s, %s, %s, %s, '1', 'APPS_SCRIPT', 'synthetic', %s, now())", [str(uuid.uuid4()), w["bk"].cid, f, src, sha, "0" * 32, size, copy, str(uuid.uuid4())])
    return {"file_id": f, "revision": "1"}


def written(w, report, year):
    """A report of the year, as the agent wrote it an hour ago."""
    r = web(w, "output_request", report=report, fiscal_year=year)
    with psycopg.connect(w["inst"].super_url(), autocommit=False) as c:
        c.execute("SET LOCAL session_replication_role = replica")
        c.execute("UPDATE tfai_output SET state = 'WRITTEN', closed_at = now(), requested_at = requested_at - interval '1 hour' WHERE id = %s", [r["output_id"]])
    return r["output_id"]


def versions(w, report):
    return {v["output_id"]: v for v in web(w, "output_list")["versions"] if v["report"] == report}


@pytest.fixture(scope="module")
def vw(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "ibx", accept=False)
    years(w, *JUNE)
    web(w, "invoice_series_set", expense="T", income="Tam")
    return w


def test_a_corrected_invoice_loses_its_number_and_what_used_it_is_made_again(vw):
    w, inst = vw, vw["inst"]
    src, _, _ = bought(w, "Maple Supplies", "113.00", "2025-07-02", number="M-1", tax="13.00", subtotal="100.00")
    keep, _, _ = bought(w, "Birch Tools", "226.00", "2025-08-02", number="B-1", tax="26.00", subtotal="200.00")
    for s in (src, keep):
        press(w, s)
    assert numbers(w) == [("T-Y25-0001", "GIVEN"), ("T-Y25-0002", "GIVEN")] and set(counted(w)[0]) == {"M-1", "B-1"}
    e = in_inbox(w, src, "2025/24-Invoice-Expense")
    out = written(w, "EXPENSE_INVOICES", 2025)
    assert not versions(w, "EXPENSE_INVOICES")[out].get("out_of_date")
    assert no(w, "inbox_change", **e, action="CHANGE", year=2026)[0] == "E-INPUT-TEXT"
    r = web(w, "inbox_change", **e, action="CHANGE", year=2026, reason="The service was in the next year")
    assert (r["numbers"], r["out_of_date"], r["folder"]) == (["T-Y25-0001"], 1, "2026/24-Invoice-Expense")
    assert numbers(w) == [("T-Y25-0001", "VOID"), ("T-Y25-0002", "GIVEN")] and state(w, src) == "WAITING"
    docs = web(w, "invoice_list", fiscal_year=2025, side="EXPENSE", details=True)["sides"][0]["documents"]  # without a new check: it was made with the change
    assert [d["number"] for d in docs] == ["B-1"] and versions(w, "EXPENSE_INVOICES")[out]["out_of_date"] is True
    inst.sql("SELECT tfai_outdated_remake(ARRAY[%s]::uuid[])", [w["bk"].cid])
    now = versions(w, "EXPENSE_INVOICES")
    assert len(now) == 2 and [(v["version"], v["state"]) for k, v in now.items() if k != out] == [(2, "REQUESTED")]
    spec = json.dumps(inst.sql("SELECT spec FROM tfai_output WHERE company_id = %s AND version_no = 2 AND report = 'EXPENSE_INVOICES'", [w["bk"].cid])[0][0])
    assert "Birch Tools" in spec and "Maple Supplies" not in spec
    inst.sql("SELECT tfai_outdated_remake(ARRAY[%s]::uuid[])", [w["bk"].cid])
    assert len(versions(w, "EXPENSE_INVOICES")) == 2  # once
    press(w, src)
    assert ("T-Y25-0001", "VOID") in numbers(w) and len(numbers(w)) == 3  # accepted again it has another number


def test_another_kind_and_a_removal_take_the_figures_away_and_taking_back_brings_the_paper_not_the_number(vw):
    w, inst = vw, vw["inst"]
    src, rid, _ = bought(w, "Cedar Print", "56.50", "2025-09-02", number="C-1", tax="6.50", subtotal="50.00")
    press(w, src)
    e = in_inbox(w, src, "2025/24-Invoice-Expense")
    assert "C-1" in counted(w)[0]
    r = web(w, "inbox_change", **e, action="CHANGE", kind="BANKING", reason_code="OTHER", reason="It is a bank paper")
    assert r["folder"] == "2025/21-Banking" and "C-1" not in counted(w)[0]
    assert inst.sql("SELECT hidden FROM tfai_source_out WHERE source_id = %s", [src]) == [(["INCOME", "EXPENSE", "LEDGER", "REFERENCE", "PAYROLL"],)]
    assert inst.sql("SELECT count(*) FROM tfai_supplier_document WHERE source_id = %s", [src]) == [(1,)]  # the row stays
    assert inst.web_call(w["bk"].owner, "invoice_mark", company_id=w["bk"].cid, source_id=src, mark="ACCEPTED")["ok"] is False
    web(w, "inbox_change", **e, action="CHANGE", kind="INVOICE_EXPENSE", reason="It was an invoice after all")
    press(w, src)
    assert "C-1" in counted(w)[0]
    web(w, "inbox_change", **e, action="TAKE_OUT", reason="Paid by somebody else")
    assert "C-1" not in counted(w)[0] and inst.call(w["bk"].owner, "extraction_get", company_id=w["bk"].cid, record_id=rid)["ok"] is False
    web(w, "inbox_change", **e, action="TAKE_BACK", reason="Ours")
    assert state(w, src) == "WAITING" and "C-1" not in counted(w)[0]
    given = [n for n, s in numbers(w) if s == "VOID"]
    press(w, src)
    assert "C-1" in counted(w)[0] and [n for n, s in numbers(w) if s == "GIVEN"][-1] not in given


def test_the_same_change_does_not_reach_another_company(vw):
    o = another(vw, "IBO", "CO-IBO Synthetic")
    src, _, _ = bought(o, "Elm Works", "10.00", "2025-07-02", number="E-1", gst=None, buyer="CO-IBO Synthetic")
    e = in_inbox(o, src, "2025/24-Invoice-Expense")
    assert no(vw, "inbox_change", **e, action="TAKE_OUT", reason="Synthetic")[0] == "E-NOT-FOUND"
    web(o, "inbox_change", **e, action="TAKE_OUT", reason="Synthetic")
    assert vw["inst"].sql("SELECT count(*) FROM tfai_source_out o JOIN tfai_source_record s ON s.id = o.source_id WHERE s.company_id <> o.company_id") == [(0,)]


# a reviewed year: the figures of the return that change are shown first
def test_a_reviewed_year_shows_the_lines_that_change_and_asks(tmp_path_factory, bootstrapped):
    w = made(tmp_path_factory, "ibf")
    inst, bk = w["inst"], w["bk"]
    at(inst, TODAY)
    chart(w)
    tb(w, "2026-12-31")
    src = inst.sql("SELECT s.id::text FROM tfai_source_record s WHERE s.company_id = %s AND s.original_filename = 'trial balance 2026-12-31.csv'", [bk.cid])[0][0]
    e = in_inbox(w, src, "2026/28-Ledger-Report", "trial balance.csv")
    inst.sql("INSERT INTO tfai_year_review (company_id, period_id, act, facts_sha256, shown, acted_by_id, acted_at) SELECT company_id, id, 'REVIEWED', repeat('0', 64), '{}', %s, now() FROM tfai_fiscal_period WHERE company_id = %s AND end_date = '2026-12-31' AND status <> 'WITHDRAWN'", [bk.owner["id"], bk.cid])
    r = inst.web_call(bk.owner, "inbox_change", company_id=bk.cid, **e, action="TAKE_OUT", reason="An older export")
    assert (r["ok"], r["code"], r["field"]) == (False, "E-FIGURES-CHANGE", "confirm") and r["items"], r
    assert all(x["stated"] != x["calculated"] for x in r["items"]) and inst.sql("SELECT count(*) FROM tfai_inbox_change") == [(0,)]
    assert inst.sql("SELECT state FROM tfai_inbox_file WHERE file_id = %s", [e["file_id"]]) == [("ACCEPTED",)]
    r = web(w, "inbox_change", **e, action="TAKE_OUT", reason="An older export", confirm=True)
    assert r["figures"] and inst.sql("SELECT state FROM tfai_inbox_file WHERE file_id = %s", [e["file_id"]]) == [("REMOVED",)]


# ---------------------------------------------------------------- the way back
def test_the_changes_go_back_and_forward_and_stay_once_a_person_made_one(tmp_path_factory, bootstrapped):
    inst = world(tmp_path_factory, "ibr", accept=False)
    bk = Books(inst, "IBR")
    w = {"inst": inst, "bk": bk}
    src, _ = buy(w, "Harbour Hardware", "30.00", "2026-03-11", number="H-5", gst=None, buyer=None)
    e = in_inbox(w, src, "2026/24-Invoice-Expense")
    head = _head(inst)
    seen = lambda: (_functions(inst), inst.sql("SELECT name, params, types, client_use, description FROM tfai_tool ORDER BY name"),  # noqa: E731
                    inst.sql("SELECT tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies ORDER BY 1, 2"))
    was = seen()
    inst.manage("migrate", "--database", "operator", "banking", "0057_pay_runs")
    assert _head(inst) == 71 and inst.sql("SELECT to_regclass('public.tfai_source_out') IS NULL AND to_regprocedure('public.tfai_inbox_change_do(uuid,bigint,jsonb)') IS NULL") == [(True,)]
    inst.manage("migrate", "--database", "operator")
    assert _head(inst) == head and seen() == was
    web(w, "inbox_change", **e, action="TAKE_OUT", reason="Synthetic")
    r = inst.manage("migrate", "--database", "operator", "banking", "0057_pay_runs", check=False)
    assert r.returncode != 0 and "E-INBOX-HISTORY" in r.stderr and _head(inst) == 72
