"""B-20 full export, offboarding, custody status and post-removal denial (FSD 0.3 FC-10.06–10.08, W9;
T12-02, T12-03, T12-04, T12-06, T05-11, T01-02.5). Synthetic companies only."""
import hashlib
import json
import uuid

import pytest

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user, revoke_member
from .mcp import call, code, ok, settle
from .test_b03_membership import create_self, grant
from .test_b06_proposals import LINES
from .test_b05_banking import BANK_MAP, csv_bytes
from .test_h1_sources import register

BUSINESS = ("tfai_source_record", "tfai_custody_binding", "tfai_source_text", "tfai_statement", "tfai_txn_line",
            "tfai_economic_event", "tfai_proposal", "tfai_proposal_version", "tfai_confirmation", "tfai_exception",
            "tfai_account", "tfai_csv_mapping", "tfai_profile_version", "tfai_ledger_designation")


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b20")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-AB", "USER-X", "OWNER-B", "USER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    b = create_self(u["OWNER-B"], "CO-B Export Synthetic")
    add_member(b, u["USER-B"])
    return {"u": u, "B": b}


def company(users):
    u = users["u"]
    a = create_self(u["OWNER-A"], f"CO-A {uuid.uuid4().hex[:6]} Synthetic")
    for k, role in (("USER-A", "USER"), ("CPA-AB", "CPA"), ("USER-X", "USER")):
        add_member(a, u[k])
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = settle(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    smap = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    src = register(u["USER-A"], a, csv_bytes(("date", "description", "amount", "ref"), [("2026-03-05", "Synthetic", "-120.00", "")]),
                   f"s-{uuid.uuid4().hex[:8]}.csv", "text/csv")["source_id"]
    st = ok(u["USER-A"], "statement_import", company_id=a, source_id=src, account_id=acct, mapping_id=smap,
            period_start="2026-03-01", period_end="2026-03-31", opening="120.00", closing="0.00")["statement_id"]
    line = str(super_sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
    ev = ok(u["USER-A"], "event_confirm", company_id=a, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
    p = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
           content={"entry_date": "2026-03-05", "memo": "Synthetic chair", "lines": LINES})
    p = ok(u["USER-A"], "proposal_validate", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    p = ok(u["USER-A"], "proposal_submit", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
    ok(u["OWNER-A"], "proposal_decide", company_id=a, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
       version_no=p["version_no"], content_sha256=p["content_sha256"], decision="APPROVE")
    return {"u": u, "A": a, "src": src, "line": line, "proposal": p["proposal_id"]}


def counts(cid):
    return {t: super_sql(f"SELECT count(*) FROM {t} WHERE company_id = %s", [cid])[0][0] for t in BUSINESS}


# ---------------------------------------------------------------- FC-10.06 full export (T12-02, T12-03)
@pytest.mark.tid("T12-02")
def test_owner_full_export_carries_sources_hashes_and_non_executable_approvals(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    ex = ok(u["OWNER-A"], "full_export", company_id=a)
    files = ex["files"]
    assert ex["label"] == "FULL EXPORT" and ex["secret_scan"] == "CLEAN" and "README.md" in files
    # SHA256SUMS covers every file and every verified original (by its Drive copy, H-2 §12); the hashes are right
    sums = dict(reversed(line.split("  ", 1)) for line in ex["SHA256SUMS"].splitlines())
    for name, text in files.items():
        assert sums[name] == hashlib.sha256(text.encode()).hexdigest(), name
    originals = {o["copy_file_id"]: o for o in ex["originals"]}
    for copy_id, o in originals.items():
        assert sums[f"drive/{copy_id}"] == o["sha256"]
    assert set(sums) == set(files) | {f"drive/{k}" for k in originals}
    assert json.loads(files["originals.json"]) == ex["originals"] and "blobs" not in ex
    # source links and hashes
    sources = [json.loads(x) for x in files["tables/tfai_source_record.jsonl"].splitlines()]
    s = next(x for x in sources if x["id"] == fx["src"])
    assert s["blob_sha256"] in {o["sha256"] for o in originals.values()} and s["integrity_state"] == "VERIFIED"
    lines = [json.loads(x) for x in files["tables/tfai_txn_line.jsonl"].splitlines()]
    assert {x["source_id"] for x in lines} == {fx["src"]}
    # approvals and activations are history, never executable
    confs = [json.loads(x) for x in files["tables/tfai_confirmation.jsonl"].splitlines()]
    assert confs and all(c["non_executable"] is True for c in confs)
    # only this company; no password hashes, sessions, invitation token hashes or connections
    text = json.dumps(ex)
    assert str(users["B"]) not in text and "token_sha256" not in text and "subject_sha256" not in text
    assert "md5$" not in text and "pbkdf2_" not in text and "tables/tfai_connection.jsonl" not in files
    members = json.loads(files["members.json"])
    assert {m["role"] for m in members["members"]} == {"OWNER"} and "password" not in files["members.json"]
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'FULL_EXPORT'", [a])[0][0] == 1


@pytest.mark.tid("T12-02")
def test_export_refuses_when_the_secret_sentinel_would_leave(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    sentinel = super_sql("SELECT value FROM tfai_secret_sentinel")[0][0]
    # WP-03 (NFR-020): a registered text is stored masked, so a sentinel with a run of digits no longer survives that
    # path (the sentinel is random). The scan is the last line of defence for any path: the row is written directly.
    body = f"Synthetic note quoting {sentinel}\n"
    super_sql("INSERT INTO tfai_source_text (company_id, sha256, body, char_count) VALUES (%s, %s, %s, %s)",
              [a, hashlib.sha256(body.encode()).hexdigest(), body, len(body)])
    assert code(u["OWNER-A"], "full_export", company_id=a) == "E-EXPORT-SECRET"
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s AND action = 'FULL_EXPORT'", [a])[0][0] == 0


@pytest.mark.tid("T12-03")
def test_full_export_is_owner_only(users):
    """FU-35: every member is an Owner; a non-member is refused like an absent company (T01-02.5 covers the audit)."""
    fx = company(users)
    assert code(fx["u"]["USER-B"], "full_export", company_id=fx["A"]) == "E-NOT-FOUND"
    assert super_sql("SELECT DISTINCT role FROM tfai_membership WHERE company_id = %s", [fx["A"]]) == [("OWNER",)]
    assert super_sql("SELECT roles FROM tfai_authority WHERE action = 'FULL_EXPORT'") == [(["OWNER", "CPA"],)]  # TFAI-DEC-NEXT-002: the CPA of the company as well
    assert ok(fx["u"]["USER-A"], "workpaper_list", company_id=fx["A"])  # ordinary reads unaffected


# ---------------------------------------------------------------- forged routes (T01-02.5)
@pytest.mark.tid("T01-02.5", "T01-02.2")
def test_forged_company_export_requests_are_indistinguishable_from_absent(users):
    fx = company(users)
    ub = fx["u"]["USER-B"]
    for tool, kw in (("full_export", {}), ("workpaper_export", {"workpaper_id": str(uuid.uuid4())}),
                     ("draft_preview", {"proposal_id": fx["proposal"]})):
        forged = call(ub, tool, company_id=fx["A"], **kw)
        absent = call(ub, tool, company_id=str(uuid.uuid4()), **kw)
        assert forged == absent and (forged["ok"], forged["code"]) == (False, "E-NOT-FOUND"), tool
        assert set(forged) == {"ok", "code", "companies"} and str(fx["A"]) not in {c["company_id"] for c in forged["companies"]}, tool  # R-023: the companies this person has
    denies = super_sql("SELECT count(*) FROM tfai_audit_event WHERE actor_user_id = %s AND action = 'DENY_COMPANY_ACCESS' "
                       "AND subject_ref = %s", [ub.pk, f"company:{fx['A']}"])[0][0]
    assert denies == 3


# ---------------------------------------------------------------- FC-10.07 offboarding (T05-11, T12-04)
@pytest.mark.tid("T05-11", "T12-04")
def test_offboarding_exports_and_deletes_nothing(users):
    """FU-35: every membership is OWNER and no product path revokes one, so offboarding has no non-Owner membership to
    revoke (the R0 revocation list is empty; the role refusal of a CPA is retired). The T12-04 member removal is a
    harness revocation."""
    fx = company(users)
    u, a = fx["u"], fx["A"]
    before = counts(a)
    # T12-04: a removed member loses every path; the others are unaffected
    revoke_member(a, u["USER-X"])
    for tool, kw in (("source_get", {"source_id": fx["src"]}), ("full_export", {}), ("proposal_list", {}),
                     ("task_run_start", {"task_id": str(uuid.uuid4()), "provider": "MOCK_A"}),
                     ("task_get", {"task_id": str(uuid.uuid4())})):
        assert code(u["USER-X"], tool, company_id=a, **kw) == "E-NOT-FOUND", tool
    assert ok(u["USER-A"], "source_get", company_id=a, source_id=fx["src"])["integrity"] == "VERIFIED"
    assert counts(a) == before
    # T05-11: company offboarding
    off = ok(u["OWNER-A"], "company_offboard", company_id=a)
    assert off["export"]["label"] == "FULL EXPORT" and off["offboarding_id"]
    assert off["revoked"] == []
    assert super_sql("SELECT DISTINCT role FROM tfai_membership WHERE company_id = %s", [a]) == [("OWNER",)]
    assert counts(a) == before  # no deletion
    rec = super_sql("SELECT actor_id, export_sha256 FROM tfai_offboarding WHERE company_id = %s", [a])
    assert rec == [(u["OWNER-A"].pk, hashlib.sha256(off["export"]["SHA256SUMS"].encode()).hexdigest())]
    assert ok(u["OWNER-A"], "proposal_get", company_id=a, proposal_id=fx["proposal"])["status"] == "APPROVED_PENDING_POSTING"


# ---------------------------------------------------------------- FC-10.08 custody (T12-06)
@pytest.mark.tid("T12-06")
@pytest.mark.req("NFR-013")  # (4) the R0 custody status record behaves as in R0
def test_custody_status_is_append_only_with_evidence(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    assert ok(u["USER-A"], "custody_status", company_id=a)["status"] == "UNVERIFIED"
    ev = register(u["OWNER-A"], a, b"Synthetic custody confirmation letter\n", "custody.txt")["source_id"]
    assert code(u["OWNER-A"], "custody_record", company_id=a, status="COMPLETE") == "E-INPUT-EVIDENCE"
    # H-2 §8.3 (I-3): COMPLETE needs a current evidence package; the positive case is in tests/test_h2_i3_export.py
    assert code(u["OWNER-A"], "custody_record", company_id=a, status="COMPLETE", evidence_source_id=ev) == \
        "E-EXPORT-INCOMPLETE"
    assert ok(u["USER-A"], "custody_status", company_id=a)["status"] == "UNVERIFIED"
    assert code(u["CPA-AB"], "custody_record", company_id=a, status="INCOMPLETE") == "E-INPUT-GAP"
    ok(u["CPA-AB"], "custody_record", company_id=a, status="INCOMPLETE", gap="Synthetic: March bank statement not received")
    ok(u["CPA-AB"], "custody_record", company_id=a, status="INCOMPLETE", gap="Synthetic: April statement not received")
    st = ok(u["OWNER-A"], "custody_status", company_id=a)
    assert st["status"] == "INCOMPLETE"
    assert [(h["status"], h["evidence_source_id"], h["actor_id"]) for h in st["history"]] == [
        ("INCOMPLETE", None, u["CPA-AB"].pk), ("INCOMPLETE", None, u["CPA-AB"].pk)]  # every event is kept
    assert code(u["OWNER-A"], "custody_record", company_id=a, status="UNVERIFIED") == "E-INPUT-STATUS"
    with pytest.raises(Exception, match="permission denied"):
        with app_tx(u["OWNER-A"], a) as c:
            c.execute("UPDATE tfai_custody_event SET status = 'COMPLETE'")
