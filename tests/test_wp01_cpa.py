"""WP-01 CPA authorization record (FSD 1.0 FU-23, FU-35; OD-052, OD-070; SET-013, SET-014, GATE-006).

The authorization is a company record, not a control: registering, replacing or letting it expire changes no tool
result, and no K3 function or tool other than the record and list tools reads it. The draft comes from the product
template with the accepted company settings and the CPA values given. Synthetic documents and names only."""
import hashlib
import json
import re
from pathlib import Path

import pytest

from .conftest import super_sql
from .mcp import call, ok
from .test_b06_proposals import decide, proposal
from .test_b07_ledger import company as ledger_company
from .test_h1_sources import register
from .test_wp01_settings import confirm, full, new_company, submitted, users  # noqa: F401 (users is a fixture)

ROOT = Path(__file__).resolve().parent.parent
LETTER = (b"Synthetic CPA authorization\nCompany: Synthetic Holdings Ltd\nCPA: Synthetic CPA Name\n"
          b"Signed by both parties (synthetic)\n")


def rec(who, cid, **kw):
    return call(who, "cpa_authorization_record", company_id=cid, **kw)


def listed(who, cid):
    return ok(who, "cpa_authorization_list", company_id=cid)["authorizations"]


def reads(fx):
    """What the product answers for the company, read only."""
    u, a = fx["u"], fx["A"]
    return {t: ok(u["OWNER-A"], t, company_id=a)
            for t in ("checklist_ontario", "worklist", "profile_get", "settings_get", "proposal_list")}


def rows(cid):
    return super_sql("SELECT count(*) FROM tfai_cpa_authorization WHERE company_id = %s", [cid])[0][0]


# ---------------------------------------------------------------- SET-013
@pytest.mark.req("SET-013")
def test_a_record_is_registered_replaced_with_history_and_listed_with_its_document(users):
    u = users["u"]
    a = new_company(users)
    letter = register(u["USER-A"], a, LETTER, "cpa-authorization-signed.txt")["source_id"]
    first = rec(u["OWNER-A"], a, document_source_id=letter, reference="ENG-2026-01", effective_from="2026-01-01",
                effective_to="2026-12-31", note="Synthetic engagement for the 2026 fiscal year")
    assert first["ok"] and (first["version_no"], first["replaced_version_no"]) == (1, None), first
    got = listed(u["OWNER-A"], a)
    assert len(got) == 1 and got[0]["current"]["document_source_id"] == letter
    assert (got[0]["current"]["reference"], got[0]["current"]["effective_from"]) == ("ENG-2026-01", "2026-01-01")
    # a replacement is a new version from the version shown; the earlier version stays as history
    aid = first["authorization_id"]
    second = rec(u["OWNER-A"], a, authorization_id=aid, base_version_no=1, document_source_id=letter,
                 reference="ENG-2026-01-R", effective_from="2026-01-01", effective_to="2027-12-31")
    assert (second["version_no"], second["replaced_version_no"]) == (2, 1)
    got = listed(u["OWNER-A"], a)[0]
    assert [v["version_no"] for v in got["versions"]] == [2, 1]
    assert [v["reference"] for v in got["versions"]] == ["ENG-2026-01-R", "ENG-2026-01"]
    assert got["current"]["version_no"] == 2
    assert rec(u["OWNER-A"], a, authorization_id=aid, base_version_no=1, document_source_id=letter,
               reference="late", effective_from="2026-01-01")["code"] == "E-VER-STALE"
    assert rec(u["OWNER-A"], a, authorization_id="00000000-0000-4000-8000-000000000000", base_version_no=1,
               document_source_id=letter, reference="x", effective_from="2026-01-01")["code"] == "E-NOT-FOUND"
    assert super_sql("SELECT count(*) FROM tfai_audit_event WHERE company_id = %s "
                     "AND action = 'CPA_AUTHORIZATION_RECORDED'", [a])[0][0] == 2
    # every value is checked by its field rule; nothing is stored on a refusal
    for kw, rule in (({"document_source_id": None}, "F-153"), ({"reference": ""}, "F-150"),
                     ({"effective_from": "2026-02-30"}, "F-151"), ({"effective_to": "2025-12-31"}, "F-152"),
                     ({"note": "x" * 501}, "F-154")):
        args = dict({"document_source_id": letter, "reference": "R", "effective_from": "2026-01-01"}, **kw)
        res = rec(u["OWNER-A"], a, **{k: v for k, v in args.items() if v is not None})
        assert (res["code"], res["rule"]) == ("E-FIELD-RULE", rule), (kw, res)
    res = rec(u["OWNER-A"], a, document_source_id=letter, reference="R", effective_from="2026-01-01",
              note="token ghp_" + "B" * 30)
    assert (res["code"], res["field"]) == ("E-SETTINGS-CREDENTIAL", "note")
    # another company's source is not a document of this company; that company sees none of these records
    b = new_company(users, "OWNER-B")
    other = register(u["OWNER-B"], b, LETTER, "b-letter.txt")["source_id"]
    res = rec(u["OWNER-A"], a, document_source_id=other, reference="R", effective_from="2026-01-01")
    assert (res["code"], res["rule"]) == ("E-FIELD-RULE", "F-153")
    assert listed(u["OWNER-B"], b) == [] and rows(a) == 2
    # a capacity or approver value does not exist
    for extra in ({"capacity": "CPA"}, {"approved_by": "x"}):
        res = rec(u["OWNER-A"], a, document_source_id=letter, reference="R", effective_from="2026-01-01", **extra)
        assert res["code"] == "E-PARAM-UNKNOWN", res


@pytest.mark.req("SET-013")
@pytest.mark.req("GATE-006")
def test_no_tool_result_depends_on_the_record_absent_current_expired_or_replaced(users):
    fx = ledger_company(users)
    u, a = fx["u"], fx["A"]
    letter = register(u["USER-A"], a, LETTER, "cpa-authorization-signed.txt")["source_id"]
    pending = [proposal(fx) for _ in range(3)]
    states = []
    # absent: the approval succeeds in a company with no record
    before = reads(fx)
    states.append(decide(u["OWNER-A"], fx, pending[0])["status"])
    after_absent = reads(fx)
    # current: recording changes no read result; the next approval gives the same result
    r = ok(u["OWNER-A"], "cpa_authorization_record", company_id=a, document_source_id=letter, reference="ENG-1",
           effective_from="2026-01-01")
    assert reads(fx) == after_absent
    states.append(decide(u["OWNER-A"], fx, pending[1])["status"])
    after_current = reads(fx)
    # replaced by an expired version: still the same
    ok(u["OWNER-A"], "cpa_authorization_record", company_id=a, authorization_id=r["authorization_id"],
       base_version_no=1, document_source_id=letter, reference="ENG-1", effective_from="2020-01-01",
       effective_to="2020-12-31")
    assert listed(u["OWNER-A"], a)[0]["date_state"] == "EXPIRED"
    assert reads(fx) == after_current
    states.append(decide(u["OWNER-A"], fx, pending[2])["status"])
    assert states == ["APPROVED_PENDING_POSTING"] * 3
    assert before["checklist_ontario"] == after_current["checklist_ontario"]
    # the confirmation records user, time, version and hash; no capacity
    for p in pending:
        row = super_sql("SELECT actor_user_id, detail ? 'capacity', detail ? 'role' FROM tfai_audit_event "
                        "WHERE company_id = %s AND action = 'PROPOSAL_APPROVED' AND subject_ref = %s",
                        [a, f"proposal:{p['proposal_id']}"])
        assert row and row[0] == (u["OWNER-A"].pk, False, False), row


BACKUP_CLASS_ROW = "  ('tfai_cpa_authorization', 'BUSINESS_HISTORY', NULL),\n"


@pytest.mark.req("SET-013")
@pytest.mark.req("GATE-006")
def test_no_k3_function_tool_view_or_web_code_reads_the_record():
    """OD-070: the code search of the criterion, over the installed K3 functions and the repository."""
    readers = {r[0] for r in super_sql(
        "SELECT p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
        "WHERE n.nspname = 'public' AND p.prosrc ~ 'tfai_cpa_authorization\\M'")}
    assert readers == {"tfai_tool_cpa_authorization_record", "tfai_tool_cpa_authorization_list"}
    assert super_sql("SELECT count(*) FROM pg_policies WHERE qual ~ 'cpa_authorization' "
                     "OR with_check ~ 'cpa_authorization'")[0][0] == 0
    assert super_sql("SELECT count(*) FROM pg_views WHERE definition ~ 'cpa_authorization'")[0][0] == 0
    assert super_sql("SELECT count(*) FROM pg_trigger t JOIN pg_proc p ON p.oid = t.tgfoid "
                     "WHERE p.prosrc ~ 'cpa_authorization'")[0][0] == 0
    # the CPA adjustments of WP-06 E (cpa_adjustment_*) read the CPA's report, the CPA package of WP-16 (cpa_package) the
    # company's papers, the details of the firm on the papers (cpa_firm_set) their own table and the tools for the CPAs of an installation (TFAI-DEC-NEXT-002) their accounts,
    # the wish of a user for another CPA (cpa_change*, TFAI-DEC-NEXT-006) its own table, not this record: the readers above
    tools = {r[0]: r[1] for r in super_sql("SELECT name, fn FROM tfai_tool WHERE name LIKE 'cpa%%' "
                                           "AND name NOT LIKE 'cpa\\_adjustment\\_%%' AND name NOT IN ('cpa_package', 'cpa_firm_set', 'cpa_add', 'cpa_admit', 'cpa_list', "
                                           "'cpa_change', 'cpa_change_get', 'cpa_change_end')")}
    assert tools == {"cpa_authorization_record": "tfai_tool_cpa_authorization_record",
                     "cpa_authorization_list": "tfai_tool_cpa_authorization_list",
                     "cpa_authorization_draft": "tfai_tool_cpa_authorization_draft"}
    # the Worker, the web views and the Python runtime never name the record (only migrations and tests do)
    pattern = re.compile(r"cpa_authorization")
    for base in ("worker/src", "tenancy", "sources", "proposals", "api", "operations", "banking", "workpapers",
                 "skills", "delivery", "web"):
        for path in (ROOT / base).rglob("*"):
            if not path.is_file() or path.suffix not in (".js", ".py", ".html", ".sql"):
                continue
            rel = path.relative_to(ROOT).as_posix()
            if rel.startswith("proposals/sql/wp01_cpa_authorization") or "migrations" in path.parts:
                continue  # the record's own SQL and the migration runner
            text = path.read_text(encoding="utf-8")
            if rel == "operations/sql/wp09a_backup.sql":
                # WP-09a: the backup layer's class declaration names every table (BDR §9: one recorded class decision
                # per table); the backup exports and restores rows generically and never reads this one by name.
                # Exactly this one class row is exempt.
                assert text.count(BACKUP_CLASS_ROW) == 1, rel
                text = text.replace(BACKUP_CLASS_ROW, "")
            if rel == "worker/src/contracts.js":  # WP-07: the generated types of the arguments, one row for each tool
                text, n = re.subn(r"(?m)^  cpa_authorization_(?:record|draft): \{[^{}]*\},\n", "", text)
                assert n, rel
            assert not pattern.search(text), rel


# ---------------------------------------------------------------- SET-014
@pytest.mark.req("SET-014")
def test_a_draft_comes_from_the_template_and_the_profiles_and_the_signed_copy_joins_the_history(users):
    u = users["u"]
    a = new_company(users)
    # before any accepted settings: every company value reads "to be completed"; no approval or signature step
    d0 = ok(u["OWNER-A"], "cpa_authorization_draft", company_id=a, cpa_name="Synthetic CPA Name")
    assert d0["settings_version_no"] is None and d0["label"] == "DRAFT"
    assert "- Legal name: [to be completed]" in d0["text"] and "- Firm: [to be completed]" in d0["text"]
    c = full(users, a)
    confirm(u["OWNER-A"], a, submitted(u["OWNER-A"], a, c))
    d = ok(u["OWNER-A"], "cpa_authorization_draft", company_id=a, cpa_name="Synthetic CPA Name",
           cpa_firm="Synthetic & Partners LLP")
    p = c["profile"]
    for line in (f"- Legal name: {p['F-010']}", f"- Business number: {p['F-013']}",
                 f"- Corporate income tax account: {p['F-014']}",
                 f"- Address: {p['F-017']}, {p['F-018']}, {p['F-019']} {p['F-020']}",
                 "- Fiscal year end (month-day): 12-31", "- Name: Synthetic CPA Name",
                 "- Firm: Synthetic & Partners LLP"):
        assert line in d["text"], line
    assert d["settings_version_no"] == 1 and "{{" not in d["text"]
    tpl = super_sql("SELECT public.tfai_cpa_authorization_template()::text")[0][0]
    assert (d["template_id"], d["template_sha256"]) == ("CPA_AUTHORIZATION_V1",
                                                        hashlib.sha256(tpl.encode("utf-8")).hexdigest())
    assert json.loads(tpl)["template_id"] == "CPA_AUTHORIZATION_V1"
    assert rows(a) == 0  # the draft stores nothing
    res = call(u["OWNER-A"], "cpa_authorization_draft", company_id=a, cpa_name="")
    assert (res["code"], res["rule"]) == ("E-FIELD-RULE", "F-155")
    # the signed copy placed in the Inbox is registered as a source and recorded: it appears in the history and no
    # read result changes
    signed = register(u["USER-A"], a, LETTER, "cpa-authorization-signed.txt")["source_id"]
    before = {t: ok(u["OWNER-A"], t, company_id=a) for t in ("settings_get", "worklist", "checklist_ontario",
                                                             "source_list")}
    r = ok(u["OWNER-A"], "cpa_authorization_record", company_id=a, document_source_id=signed, reference="ENG-2026-02",
           effective_from="2026-02-01")
    got = listed(u["OWNER-A"], a)
    assert [(x["authorization_id"], x["current"]["document_source_id"]) for x in got] == \
        [(r["authorization_id"], signed)]
    after = {t: ok(u["OWNER-A"], t, company_id=a) for t in ("settings_get", "worklist", "checklist_ontario",
                                                            "source_list")}
    assert after == before
