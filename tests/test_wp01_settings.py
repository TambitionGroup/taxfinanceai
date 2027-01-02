"""WP-01 company settings (FSD 1.0 FU-4, FU-27, FU-28, FU-35; SET-004, SET-005, SET-006, SET-008, SET-012, GATE-006,
NFR-017, UI-017 view coverage).

A settings version holds the whole company settings content keyed by field rule IDs; the first version and every
material change wait for the user's confirmation of the exact version (number and content hash). Synthetic companies
only: business numbers, program accounts and account digits are generated and belong to no real business."""
import json
import random
import re
import subprocess
import uuid
from pathlib import Path

import pytest

from .conftest import super_sql
from .fixtures import add_member, app_tx, make_user, scalar
from .mcp import call, code, ok
from .test_b03_membership import create_self, grant
from .test_b06_proposals import LINES, event
from .test_b07_ledger import KEY_GROUP, KEY_ONLY, entry, posted, snapshot
from .test_b07_ledger import company as ledger_company
from .test_h1_sources import register

ROOT = Path(__file__).resolve().parent.parent


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_wp01")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u}


def bn9():
    return str(random.randint(100_000_000, 999_999_999))


def short_code():
    """A synthetic company short code (F-012). The letter in the middle keeps its random hex from forming a run of 8
    digits, which the masking run scan reads as a kept number (the CI run of the push of 8972d55 drew S25537620)."""
    h = uuid.uuid4().hex.upper()
    return f"S{h[:4]}X{h[4:8]}"


def profile(**over):
    p = {"F-010": "Synthetic Holdings Ltd", "F-012": short_code(), "F-013": bn9(), "F-014": "RC0001", "F-015": "ON",
         "F-016": "2020-01-15", "F-017": "100 Synthetic Street", "F-018": "Toronto", "F-019": "ON", "F-020": "M5V 1A1",
         "F-021": "owner@synthetic.invalid", "F-023": "CAD", "F-024": "CANADA", "F-025": "CANADA", "F-026": "CANADA",
         "F-027": "CANADA"}
    p.update(over)
    return {k: v for k, v in p.items() if v is not None}


TAX = {"F-030": True, "F-031": True, "F-032": False, "F-033": "120000.00", "F-034": "500000.00", "F-035": "QUARTERLY",
       "F-036": True, "F-037": "RT0001", "F-038": "2020-02-01", "F-039": "QUARTERLY", "F-041": True, "F-042": "RP0001",
       "F-043": False}
TAX_NONE = {"F-030": True, "F-031": True, "F-032": False, "F-033": "120000.00", "F-034": "500000.00",
            "F-035": "QUARTERLY", "F-036": False, "F-041": False, "F-043": False}  # the R0 profile's registrations
Y2025 = {"F-052": "2025-01-01", "F-053": "2025-12-31", "F-054": "REGULAR", "F-056": "FINALIZED"}
Y2026 = {"F-052": "2026-01-01", "F-053": "2026-12-31", "F-054": "REGULAR", "F-056": "OPEN"}


def account(account_id, last4="4321", alias="Chequing", institution="Synthetic Bank"):
    return {"account_id": account_id, "F-060": alias, "F-061": "CHEQUING", "F-062": institution, "F-063": "CAD",
            "F-064": last4, "F-065": "2026-01-01", "F-066": "0.00", "F-067": "MONTHLY"}


def fiscal(periods=(Y2025, Y2026), fye=(12, 31), first=2025):
    return {"F-050": fye[0], "F-051": fye[1], "F-055": first, "periods": [dict(x) for x in periods]}


def ledger(lmap, identity="synthetic-books-1", name="Synthetic Books"):
    return {"F-090": name, "F-096": identity, "F-097": "LEDGER_ENTRY_ID", "F-098": lmap}


def new_company(fx, owner="OWNER-A"):
    u = fx["u"]
    cid = create_self(u[owner], f"CO-W {uuid.uuid4().hex[:6]} Synthetic")
    if owner == "OWNER-A":
        add_member(cid, u["USER-A"])
    return cid


def lmap_of(fx, cid, spec=KEY_ONLY, who="OWNER-A"):
    return ok(fx["u"][who], "mapping_create", company_id=cid, kind="LEDGER_SNAPSHOT", spec=spec)["mapping_id"]


def full(fx, cid, who="OWNER-A", **over):
    """A complete content: every required S02 to S05 and S08 field has a value."""
    c = {"profile": profile(), "tax": dict(TAX), "fiscal": fiscal(), "ledger": ledger(lmap_of(fx, cid, who=who))}
    c.update(over)
    return c


def current(who, cid):
    return ok(who, "settings_get", company_id=cid)


def submit(who, cid, content, unresolved=(), base=None):
    st = current(who, cid)
    base = st["current_version_no"] if base is None else base
    return call(who, "settings_submit", company_id=cid, base_version_no=base or 0, content=content,
                unresolved=list(unresolved))


def submitted(who, cid, content, unresolved=()):
    res = submit(who, cid, content, unresolved)
    assert res["ok"] is True, res
    return res["settings"]


def confirm(who, cid, version, **kw):
    return ok(who, "settings_confirm", company_id=cid, version_no=version["version_no"],
              content_sha256=version["content_sha256"], **kw)


def versions(cid):
    return super_sql("SELECT version_no, state FROM tfai_settings_version WHERE company_id = %s ORDER BY version_no",
                     [cid])


def stored(cid, version_no):
    return super_sql("SELECT content FROM tfai_settings_version WHERE company_id = %s AND version_no = %s",
                     [cid, version_no])[0][0]


# ---------------------------------------------------------------- SET-004
@pytest.mark.req("SET-004")
def test_identifiers_are_validated_stored_in_full_and_unique(users):
    """BN9 (F-013), program accounts (F-037, F-042) and the other S02 to S08 fields are one settings version under
    their rule IDs; an eight-digit business number and RT001 are refused by K3 with the rule ID and nothing changes."""
    u = users["u"]
    a = new_company(users)
    c = full(users, a)
    for section, rid, bad in (("profile", "F-013", "12345678"), ("tax", "F-037", "RT001"), ("tax", "F-042", "RP01"),
                              ("profile", "F-014", "RC001")):
        wrong = json.loads(json.dumps(c))
        wrong[section][rid] = bad
        res = submit(u["OWNER-A"], a, wrong)
        assert (res["ok"], res["code"], res["rule"], res["field"]) == (False, "E-FIELD-RULE", rid, f"{section}/{rid}")
    assert versions(a) == []  # no state change
    v1 = submitted(u["OWNER-A"], a, c)
    assert (v1["version_no"], v1["state"], v1["base_version_no"]) == (1, "PENDING_CONFIRMATION", None)
    assert ok(u["OWNER-A"], "settings_get", company_id=a)["accepted"] is None  # the first version always waits
    done = confirm(u["OWNER-A"], a, v1)
    assert done["state"] == "ACCEPTED"
    # stored in full and never masked (FU-3 item 5): the declared identifier fields hold the exact values
    s = stored(a, 1)
    assert s["profile"]["F-013"] == c["profile"]["F-013"] and len(s["profile"]["F-013"]) == 9
    assert (s["tax"]["F-037"], s["tax"]["F-042"], s["profile"]["F-014"]) == ("RT0001", "RP0001", "RC0001")
    assert s["fiscal"] == fiscal() and s["ledger"] == c["ledger"]
    got = ok(u["OWNER-A"], "profile_get", company_id=a)
    assert got["settings"]["accepted"]["content"]["profile"]["F-013"] == c["profile"]["F-013"]
    # the business number and the short code are unique in the installation (another company is refused)
    b = new_company(users, "OWNER-B")
    for rid in ("F-013", "F-012"):
        other = full(users, b, "OWNER-B", profile=profile(**{rid: c["profile"][rid]}))
        res = submit(u["OWNER-B"], b, other)
        assert (res["code"], res["rule"], res["field"]) == ("E-FIELD-RULE", rid, f"profile/{rid}"), res
    assert versions(b) == []


@pytest.mark.req("SET-004")
def test_a_field_left_blank_and_marked_unresolved_is_listed(users):
    u = users["u"]
    a = new_company(users)
    p = profile(**{"F-013": None, "F-014": None})
    tax = {k: v for k, v in TAX.items() if k not in ("F-037", "F-042")}
    c = full(users, a, profile=p, tax=dict(tax, **{"F-036": True}))
    # a blank required field must be listed as unresolved
    res = submit(u["OWNER-A"], a, c)
    assert (res["code"], res["rule"], res["field"]) == ("E-FIELD-RULE", "F-013", "profile/F-013")
    # the business number and the program accounts are left blank and listed; nothing is invented for them
    v = submitted(u["OWNER-A"], a, c, ["profile/F-013", "tax/F-037", "tax/F-042"])
    assert v["unresolved"] == ["profile/F-013", "tax/F-037", "tax/F-042"]
    # a path with a value cannot also be unresolved, and an unknown path is refused
    res = submit(u["OWNER-A"], a, full(users, a), ["profile/F-010"])
    assert (res["code"], res["field"]) == ("E-FIELD-RULE", "profile/F-010")
    res = submit(u["OWNER-A"], a, c, ["profile/F-999"])
    assert (res["code"], res["field"]) == ("E-SETTINGS-KEY", "profile/F-999")
    confirm(u["OWNER-A"], a, v)
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["unresolved"] == ["profile/F-013", "tax/F-037", "tax/F-042"]
    wl = ok(u["OWNER-A"], "worklist", company_id=a)["settings"]
    assert wl["unresolved"] == ["profile/F-013", "tax/F-037", "tax/F-042"]
    assert wl["accepted_version_no"] == v["version_no"] and wl["pending_version_no"] is None


@pytest.mark.req("SET-004")
@pytest.mark.req("SET-008")
def test_content_shape_credentials_and_stale_base_are_refused(users):
    u = users["u"]
    a = new_company(users)
    c = full(users, a)
    for bad, field in (({"membership": {}}, "membership"), ({"profile": {"F-099": "x"}}, "profile/F-099"),
                       ({"fiscal": dict(fiscal(), extra=1)}, "fiscal/extra"),
                       ({"accounts": [{"account_id": "not-a-uuid"}]}, "accounts/account_id")):
        res = submit(u["OWNER-A"], a, dict(c, **bad))
        assert (res["code"], res["field"]) == ("E-SETTINGS-KEY", field), res
    # credential-shaped values are refused in any field (FU-4)
    res = submit(u["OWNER-A"], a, dict(c, notes={"F-029": "token ghp_" + "A" * 30}))
    assert (res["code"], res["field"]) == ("E-SETTINGS-CREDENTIAL", "notes/F-029")
    v1 = submitted(u["OWNER-A"], a, c)
    # at most one pending version: a new submission from it replaces it (kept as history); an old base is stale
    v2 = submitted(u["OWNER-A"], a, dict(c, notes={"F-029": "Synthetic note"}))
    assert (v2["version_no"], v2["base_version_no"], v2["state"]) == (2, 1, "PENDING_CONFIRMATION")
    assert versions(a) == [(1, "SUPERSEDED"), (2, "PENDING_CONFIRMATION")]
    assert submit(u["OWNER-A"], a, c, base=1)["code"] == "E-SETTINGS-STALE"
    assert code(u["OWNER-A"], "settings_confirm", company_id=a, version_no=1,
                content_sha256=v1["content_sha256"]) == "E-SETTINGS-STALE"
    assert code(u["OWNER-A"], "settings_confirm", company_id=a, version_no=2,
                content_sha256="0" * 64) == "E-VER-STALE"
    # the same content again creates nothing
    again = submit(u["OWNER-A"], a, dict(c, notes={"F-029": "Synthetic note"}))["settings"]
    assert again["unchanged"] is True and again["version_no"] == 2


@pytest.mark.req("SET-004")
def test_the_first_year_to_process_is_named_by_the_year_in_which_it_begins(users):
    """R-162 (limit 37 of step 3): 2025 names the year from June 2025 to May 2026; the year of its end, as earlier versions stored it, stays valid."""
    u = users["u"]
    a = new_company(users)
    c = full(users, a, fiscal=fiscal(({"F-052": "2025-06-01", "F-053": "2026-05-31", "F-054": "REGULAR", "F-056": "OPEN"},), fye=(5, 31), first=2025))
    for wrong in (2024, 2027):
        res = submit(u["OWNER-A"], a, dict(c, fiscal=dict(c["fiscal"], **{"F-055": wrong})))
        assert (res["ok"], res["code"], res["field"]) == (False, "E-FIELD-RULE", "fiscal/F-055")
    v = submitted(u["OWNER-A"], a, c)
    assert stored(a, v["version_no"])["fiscal"]["F-055"] == 2025
    v = submitted(u["OWNER-A"], a, dict(c, fiscal=dict(c["fiscal"], **{"F-055": 2026})))
    assert stored(a, v["version_no"])["fiscal"]["F-055"] == 2026


# ---------------------------------------------------------------- SET-005
@pytest.mark.req("SET-005")
def test_value_provenance_entered_confirmed_source_and_cpa(users):
    u = users["u"]
    a = new_company(users)
    c = full(users, a, tax=dict(TAX, **{"F-037": "RT0002"}))
    v = submitted(u["OWNER-A"], a, c)
    # the user confirms only some values as correct: the rest stay ENTERED
    confirm(u["OWNER-A"], a, v, confirm_fields=["profile/F-010", "profile/F-012"])
    prov = current(u["OWNER-A"], a)["accepted"]["provenance"]
    assert prov["profile/F-010"]["state"] == prov["profile/F-012"]["state"] == "USER_CONFIRMED"
    assert prov["profile/F-010"]["by"] == u["OWNER-A"].pk and prov["fiscal/F-050"] == {"state": "ENTERED"}
    # a computation that needs a confirmed setting refuses an ENTERED-only value, naming the field
    res = call(u["OWNER-A"], "checklist_ontario", company_id=a)
    assert (res["code"], res["field"], res["rule"]) == ("E-SETTING-UNCONFIRMED", "fiscal/F-050", "F-050")
    vc = lambda **kw: call(u["OWNER-A"], "settings_value_confirm", company_id=a,  # noqa: E731
                           **{"version_no": v["version_no"], **kw})
    assert vc(field="fiscal/F-050", value=6)["code"] == "E-VER-STALE"  # not the value shown
    assert call(u["OWNER-A"], "settings_value_confirm", company_id=a, version_no=v["version_no"] + 1,
                field="fiscal/F-050", value=12)["code"] == "E-SETTINGS-STALE"
    assert vc(field="fiscal/F-099", value=12)["code"] == "E-SETTINGS-KEY"
    assert vc(field="fiscal/F-050", value=12, basis="GUESS")["code"] == "E-INPUT-KIND"
    assert vc(field="fiscal/F-050", value=12)["provenance"]["state"] == "USER_CONFIRMED"
    res = call(u["OWNER-A"], "checklist_ontario", company_id=a)
    assert (res["code"], res["field"]) == ("E-SETTING-UNCONFIRMED", "fiscal/F-051")
    vc(field="fiscal/F-051", value=31)
    assert ok(u["OWNER-A"], "checklist_ontario", company_id=a)
    # SOURCE_VERIFIED: the value stands as a whole token in the verified text of a registered source the user marked
    # VERIFIED; CPA_CONFIRMED: the same for a CPA-prepared document, with its reference
    art = register(u["USER-A"], a, b"Articles of incorporation\nName: Synthetic Holdings Ltd\n", "articles.txt")["source_id"]
    gst = register(u["USER-A"], a, b"Filed GST/HST return\nProgram account: RT0002\n", "gst-return.txt")["source_id"]
    near = register(u["USER-A"], a, b"Program account: RT00021\n", "near.txt")["source_id"]
    assert vc(field="profile/F-010", value="Synthetic Holdings Ltd", basis="SOURCE",
              document_source_id=art)["code"] == "E-SETTINGS-NO-MATCH"  # evidence not yet VERIFIED by the user
    for sid in (art, gst, near):
        st = ok(u["USER-A"], "source_get", company_id=a, source_id=sid)
        ok(u["USER-A"], "source_transition", company_id=a, source_id=sid, dimension="evidence", to="VERIFIED",
           version=st["state_version"], reason="checked against the signed original")
    res = vc(field="profile/F-010", value="Synthetic Holdings Ltd", basis="SOURCE")
    assert (res["code"], res["rule"]) == ("E-FIELD-RULE", "F-153")  # the document is required
    assert vc(field="tax/F-037", value="RT0002", basis="CPA_DOCUMENT", document_source_id=near)["code"] \
        == "E-SETTINGS-NO-MATCH"  # inside a longer token
    assert vc(field="tax/F-037", value="RT0002", basis="CPA_DOCUMENT", document_source_id=art)["code"] \
        == "E-SETTINGS-NO-MATCH"  # not in that document
    assert vc(field="profile/F-010", value="Synthetic Holdings Ltd", basis="SOURCE",
              document_source_id=art)["provenance"]["state"] == "SOURCE_VERIFIED"
    cpa = vc(field="tax/F-037", value="RT0002", basis="CPA_DOCUMENT", document_source_id=gst)["provenance"]
    assert (cpa["state"], cpa["document_source_id"]) == ("CPA_CONFIRMED", gst)
    # another company's source is never a match (RLS)
    b = new_company(users, "OWNER-B")
    other = register(u["OWNER-B"], b, b"Program account: RT0002\n", "b.txt")["source_id"]
    res = vc(field="tax/F-037", value="RT0002", basis="CPA_DOCUMENT", document_source_id=other)
    assert (res["code"], res["rule"]) == ("E-FIELD-RULE", "F-153")  # not a document of this company
    # a non-material version keeps every confirmed value; a changed value is ENTERED again
    acc = current(u["OWNER-A"], a)["accepted"]
    nv = submitted(u["OWNER-A"], a, dict(acc["content"], notes={"F-029": "Synthetic note"}))
    assert nv["state"] == "ACCEPTED"  # the note is not material: effective at once
    prov = current(u["OWNER-A"], a)["accepted"]["provenance"]
    assert prov["tax/F-037"]["state"] == "CPA_CONFIRMED" and prov["profile/F-010"]["state"] == "SOURCE_VERIFIED"
    assert prov["fiscal/F-050"]["state"] == "USER_CONFIRMED" and prov["notes/F-029"] == {"state": "ENTERED"}
    ch = submitted(u["OWNER-A"], a, dict(nv["content"], profile=dict(nv["content"]["profile"],
                                                                      **{"F-010": "Synthetic Renamed Ltd"})))
    assert ch["state"] == "PENDING_CONFIRMATION"
    confirm(u["OWNER-A"], a, ch, confirm_fields=[])  # accepted without confirming any value as correct
    prov = current(u["OWNER-A"], a)["accepted"]["provenance"]
    assert prov["profile/F-010"] == {"state": "ENTERED"} and prov["tax/F-037"]["state"] == "CPA_CONFIRMED"
    acts = [r[0] for r in super_sql("SELECT detail->>'provenance' FROM tfai_audit_event WHERE company_id = %s "
                                    "AND action = 'SETTINGS_VALUE_CONFIRMED' ORDER BY id", [a])]
    assert acts == ["USER_CONFIRMED", "USER_CONFIRMED", "SOURCE_VERIFIED", "CPA_CONFIRMED"]


# ---------------------------------------------------------------- SET-006
def settings_for(fx, **over):
    """The full content of a b07 ledger company: its account and designation as R0 made them."""
    c = {"profile": profile(), "tax": dict(TAX_NONE), "fiscal": fiscal(),
         "accounts": [account(fx["acct"])], "ledger": ledger(fx["lmap"], fx["identity"])}
    acc = current(fx["u"]["OWNER-A"], fx["A"])["accepted"]["content"]
    for k in ("skills", "reports"):
        if k in acc:
            c[k] = acc[k]
    c.update(over)
    return c


def row_hash(table, key, value):
    return super_sql(f"SELECT md5(t::text) FROM {table} t WHERE {key} = %s", [value])[0][0]  # noqa: S608


@pytest.mark.req("SET-006")
def test_impact_list_then_stale_consumers_and_a_correction_draft_with_finalized_2025_unchanged(users):
    """Fixture: an APPROVED (posted and read back) proposal and a workpaper in fiscal 2026, a FINALIZED fiscal 2025
    with its own proposal and workpaper. Action: a year end of 06-30 from 2027 and another chart-of-accounts snapshot
    mapping, in one version."""
    fx = ledger_company(users)
    u, a = fx["u"], fx["A"]
    confirm(u["OWNER-A"], a, submitted(u["OWNER-A"], a, settings_for(fx)))
    # fiscal 2026: a proposal approved, posted and read back (VERIFIED_POSTED), and a workpaper
    att = posted(fx)
    snapshot(fx, entry(att["key"]), who="OWNER-A")
    p26 = att["proposal_id"]
    assert super_sql("SELECT status FROM tfai_proposal WHERE id = %s", [p26])[0][0] == "VERIFIED_POSTED"
    tpl = [t for t in ok(u["OWNER-A"], "workpaper_template_list", company_id=a)["templates"] if t["enabled"]][0]
    ok(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
       template_sha256=tpl["sha256"])
    w26 = ok(u["USER-A"], "workpaper_create", company_id=a, template_id=tpl["template_id"], title="Synthetic 2026",
             period_start="2026-01-01", period_end="2026-12-31")["workpaper_id"]
    # fiscal 2025 (FINALIZED): a draft proposal and a workpaper
    ev, _ = event(fx)
    p25 = ok(u["USER-A"], "proposal_create", company_id=a, kind="EXPENSE", economic_event_id=ev,
             content={"entry_date": "2025-06-15", "memo": "Synthetic 2025 accrual", "lines": LINES})["proposal_id"]
    w25 = ok(u["USER-A"], "workpaper_create", company_id=a, template_id=tpl["template_id"], title="Synthetic 2025",
             period_start="2025-01-01", period_end="2025-12-31")["workpaper_id"]
    before25 = (row_hash("tfai_proposal", "id", p25), row_hash("tfai_workpaper", "id", w25))
    lmap2 = lmap_of(fx, a, KEY_GROUP)
    y2027 = {"F-052": "2027-01-01", "F-053": "2027-06-30", "F-054": "SHORT", "F-056": "OPEN"}
    new = settings_for(fx, fiscal=fiscal((Y2025, Y2026, y2027), fye=(6, 30)),
                       ledger=ledger(lmap2, fx["identity"]))
    v = submitted(u["OWNER-A"], a, new)
    assert v["state"] == "PENDING_CONFIRMATION"
    imp = v["impact"]
    assert {"fiscal/F-050", "fiscal/F-051", "fiscal/periods/2/F-052", "ledger/F-098"} <= set(imp["changed"])
    assert [(p["start"], p["status"], p["effect"]) for p in imp["periods"]] == [
        ("2025-01-01", "FINALIZED", "UNCHANGED"), ("2026-01-01", "OPEN", "STALE"), ("2027-01-01", "OPEN", "CHANGED")]
    assert [(p["proposal_id"], p["status"], p["effect"]) for p in imp["proposals"]] == [
        (p26, "VERIFIED_POSTED", "APPROVED_STALE")]  # the 2025 draft is not listed
    assert [(w["workpaper_id"], w["effect"]) for w in imp["workpapers"]] == [(w26, "STALE")]
    assert imp["checklists"] == [{"checklist": "ONTARIO_YEAR_END", "effect": "RECOMPUTED"}]
    assert imp["reports"] == []
    # nothing is applied before the confirmation
    assert super_sql("SELECT snapshot_mapping_id::text FROM tfai_ledger_designation WHERE company_id = %s "
                     "AND superseded_at IS NULL", [a])[0][0] == fx["lmap"]
    assert super_sql("SELECT count(*) FROM tfai_settings_stale WHERE company_id = %s", [a])[0][0] == 0
    # a change that would alter or remove the FINALIZED 2025 period is refused
    for periods in ((dict(Y2025, **{"F-053": "2025-12-30"}), dict(Y2026, **{"F-052": "2025-12-31"}), y2027),
                    (dict(Y2026), y2027), (dict(Y2025, **{"F-056": "OPEN"}), Y2026, y2027)):
        res = submit(u["OWNER-A"], a, dict(new, fiscal=fiscal(periods, fye=(6, 30), first=2026)))
        assert (res["code"], res["field"]) == ("E-PERIOD-FINALIZED", "fiscal/periods"), res
    assert versions(a)[-1] == (v["version_no"], "PENDING_CONFIRMATION")
    done = confirm(u["OWNER-A"], a, v)
    assert done["applied"]["designation_id"]
    assert super_sql("SELECT snapshot_mapping_id::text FROM tfai_ledger_designation WHERE company_id = %s "
                     "AND superseded_at IS NULL", [a])[0][0] == lmap2
    # the approved proposal is APPROVED_STALE with a correction draft (an ADJUSTMENT with the original date)
    st = super_sql("SELECT proposal_id::text, settings_version_no, status_at_flag, correction_proposal_id::text "
                   "FROM tfai_settings_stale WHERE company_id = %s", [a])
    assert [(r[0], r[1], r[2]) for r in st] == [(p26, v["version_no"], "VERIFIED_POSTED")]
    corr = ok(u["OWNER-A"], "proposal_get", company_id=a, proposal_id=st[0][3])
    assert (corr["kind"], corr["adjusts_proposal_id"], corr["status"]) == ("ADJUSTMENT", p26, "PROPOSED")
    assert corr["content"]["entry_date"] == "2026-03-15" and corr["content"]["lines"] == []
    assert ok(u["USER-A"], "workpaper_get", company_id=a, workpaper_id=w26)["stale"] is True
    # fiscal 2025 records are unchanged: same rows, no stale record, no correction
    assert (row_hash("tfai_proposal", "id", p25), row_hash("tfai_workpaper", "id", w25)) == before25
    assert super_sql("SELECT count(*) FROM tfai_settings_stale WHERE proposal_id = %s", [p25])[0][0] == 0
    # the current period of the R0 consumers stays fiscal 2026 (its own year end): a 2026 entry still validates
    prof = ok(u["OWNER-A"], "profile_get", company_id=a)
    assert (prof["fields"]["fiscal_period_start"], prof["fields"]["fiscal_year_end"]) == ("2026-01-01", "12-31")


@pytest.mark.req("SET-006")
def test_the_impact_list_is_shown_again_when_the_company_changed_since(users):
    fx = ledger_company(users)
    u, a = fx["u"], fx["A"]
    confirm(u["OWNER-A"], a, submitted(u["OWNER-A"], a, settings_for(fx)))
    tpl = [t for t in ok(u["OWNER-A"], "workpaper_template_list", company_id=a)["templates"] if t["enabled"]][0]
    ok(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
       template_sha256=tpl["sha256"])
    v = submitted(u["OWNER-A"], a, settings_for(fx, ledger=ledger(lmap_of(fx, a, KEY_GROUP), fx["identity"])))
    assert v["impact"]["workpapers"] == []
    # a pending version blocks the list tools that record versions of their own
    assert code(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
                template_sha256=tpl["sha256"]) == "E-SETTINGS-PENDING"
    ok(u["USER-A"], "workpaper_create", company_id=a, template_id=tpl["template_id"], title="Synthetic 2026",
       period_start="2026-01-01", period_end="2026-12-31")
    res = call(u["OWNER-A"], "settings_confirm", company_id=a, version_no=v["version_no"],
               content_sha256=v["content_sha256"])
    assert (res["code"], res["field"], res["version_no"]) == ("E-SETTINGS-STALE", "impact", v["version_no"])
    again = submitted(u["OWNER-A"], a, v["content"])
    assert again["version_no"] == v["version_no"] + 1 and len(again["impact"]["workpapers"]) == 1
    confirm(u["OWNER-A"], a, again)


# ---------------------------------------------------------------- SET-008
@pytest.mark.req("SET-008")
def test_sources_skills_and_reports_are_versions_and_a_pending_change_is_not_used(users):
    u = users["u"]
    a = new_company(users)
    acct = str(uuid.uuid4())
    c = full(users, a, accounts=[account(acct, last4="0042")])
    v1 = submitted(u["OWNER-A"], a, c)
    assert super_sql("SELECT count(*) FROM tfai_account WHERE id = %s", [acct])[0][0] == 0  # not before confirmation
    done = confirm(u["OWNER-A"], a, v1)
    assert done["applied"]["accounts"] == [acct]
    row = super_sql("SELECT kind, currency, institution, display_name, masked_identifier FROM tfai_account WHERE id = %s",
                    [acct])[0]
    assert row == ("BANK", "CAD", "Synthetic Bank", "Chequing", "****0042")
    for k in ("fiscal/F-050", "fiscal/F-051"):
        ok(u["OWNER-A"], "settings_value_confirm", company_id=a, version_no=1, field=k,
           value=stored(a, 1)["fiscal"][k.split("/")[1]])
    deadlines = ok(u["OWNER-A"], "checklist_ontario", company_id=a)
    profile_no = ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"]
    # a material change submitted without confirmation stays pending and is not used by new computations
    acc = current(u["OWNER-A"], a)["accepted"]["content"]
    y2027 = {"F-052": "2027-01-01", "F-053": "2027-06-30", "F-054": "SHORT", "F-056": "OPEN"}
    pend = submitted(u["OWNER-A"], a, dict(acc, fiscal=fiscal((Y2025, Y2026, y2027), fye=(6, 30))))
    assert pend["state"] == "PENDING_CONFIRMATION"
    assert ok(u["OWNER-A"], "checklist_ontario", company_id=a) == deadlines
    assert ok(u["OWNER-A"], "profile_get", company_id=a)["version_no"] == profile_no
    wl = ok(u["OWNER-A"], "worklist", company_id=a)["settings"]
    assert (wl["accepted_version_no"], wl["pending_version_no"]) == (1, pend["version_no"])
    # Skill activation and report choices: their own confirming tools, each an accepted version (refused while pending)
    tpl = [t for t in ok(u["OWNER-A"], "workpaper_template_list", company_id=a)["templates"] if t["enabled"]][0]
    assert code(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
                template_sha256=tpl["sha256"]) == "E-SETTINGS-PENDING"
    resub = submitted(u["OWNER-A"], a, acc)  # back to the accepted content: the pending version is replaced
    assert resub["state"] == "ACCEPTED"
    act = ok(u["OWNER-A"], "workpaper_template_activate", company_id=a, template_id=tpl["template_id"],
             template_sha256=tpl["sha256"])
    assert act["settings"]["state"] == "ACCEPTED" and act["settings"]["content"]["reports"] == [tpl["template_id"]]
    assert act["settings"]["origin"] == "TEMPLATE_ACTIVATE"
    # the lists are kept by those tools only; an account is never removed and its identity never changes
    now = current(u["OWNER-A"], a)["accepted"]["content"]
    res = submit(u["OWNER-A"], a, dict(now, reports=[]))
    assert (res["code"], res["field"]) == ("E-SETTINGS-KEY", "reports")
    res = submit(u["OWNER-A"], a, dict(now, accounts=[]))
    assert (res["code"], res["field"]) == ("E-ACCOUNT-REMOVED", f"accounts/{acct}")
    res = submit(u["OWNER-A"], a, dict(now, accounts=[account(acct, last4="0043")]))
    assert (res["code"], res["rule"], res["field"]) == ("E-ACCOUNT-IMMUTABLE", "F-064", f"accounts/{acct}/F-064")
    ren = submitted(u["OWNER-A"], a, dict(now, accounts=[dict(account(acct, last4="0042"), **{"F-060": "Operating",
                                                                                              "F-067": "QUARTERLY"})]))
    confirm(u["OWNER-A"], a, ren)
    assert super_sql("SELECT display_name FROM tfai_account WHERE id = %s", [acct])[0][0] == "Operating"
    # no AI cost or provider setting exists in the content
    assert "provider_policy" not in json.dumps(now) and "cost" not in json.dumps(now)


# ---------------------------------------------------------------- GATE-006
@pytest.mark.req("GATE-006")
def test_a_confirmation_records_user_time_version_and_hash_and_a_capacity_value_is_unknown(users):
    u = users["u"]
    a = new_company(users)
    v = submitted(u["OWNER-A"], a, full(users, a))
    res = call(u["OWNER-A"], "settings_confirm", company_id=a, version_no=v["version_no"],
               content_sha256=v["content_sha256"], capacity="CPA")
    assert (res["code"], res["param"]) == ("E-PARAM-UNKNOWN", "capacity")
    for extra in ({"role": "OWNER"}, {"acting_as": "CPA"}):
        assert code(u["OWNER-A"], "settings_confirm", company_id=a, version_no=v["version_no"],
                    content_sha256=v["content_sha256"], **extra) == "E-PARAM-UNKNOWN"
    assert versions(a) == [(1, "PENDING_CONFIRMATION")]
    confirm(u["OWNER-A"], a, v)
    row = super_sql("SELECT accepted_by, accepted_at IS NOT NULL, content_sha256 FROM tfai_settings_version "
                    "WHERE company_id = %s AND version_no = 1", [a])[0]
    assert row == (u["OWNER-A"].pk, True, v["content_sha256"])
    aud = super_sql("SELECT actor_user_id, detail->>'version_no', detail->>'content_sha256', at IS NOT NULL "
                    "FROM tfai_audit_event WHERE company_id = %s AND action = 'SETTINGS_VERSION_ACCEPTED'", [a])
    assert aud == [(u["OWNER-A"].pk, "1", v["content_sha256"], True)]
    # no tool takes a role or capacity value
    assert super_sql("SELECT count(*) FROM tfai_tool WHERE params && ARRAY['role', 'capacity', 'acting_as', "
                     "'on_behalf_of', 'approver_role']::text[]")[0][0] == 0


# ---------------------------------------------------------------- NFR-017
@pytest.mark.req("NFR-017")
def test_a_records_location_outside_canada_needs_a_recorded_arrangement(users):
    u = users["u"]
    a = new_company(users)
    c = full(users, a, profile=profile(**{"F-026": "OUTSIDE_CANADA"}))
    v = submitted(u["OWNER-A"], a, c)
    assert v["records_arrangement_required"] is True
    confirm(u["OWNER-A"], a, v)
    assert ok(u["OWNER-A"], "worklist", company_id=a)["settings"]["records_arrangement_required"] is True
    c2 = dict(c, profile=dict(c["profile"], **{"F-028": "CRA permission letter 2026-01"}))
    v2 = submitted(u["OWNER-A"], a, c2)
    assert v2["records_arrangement_required"] is False
    confirm(u["OWNER-A"], a, v2)
    assert ok(u["OWNER-A"], "worklist", company_id=a)["settings"]["records_arrangement_required"] is False
    # every location in Canada: nothing required
    b = new_company(users)
    confirm(u["OWNER-A"], b, submitted(u["OWNER-A"], b, full(users, b)))
    assert ok(u["OWNER-A"], "worklist", company_id=b)["settings"]["records_arrangement_required"] is False


# ---------------------------------------------------------------- SET-012 (100 companies)
TENANT = ("tfai_company", "tfai_settings_version", "tfai_company_key", "tfai_audit_event", "tfai_membership")


@pytest.mark.req("SET-012")
def test_one_user_with_100_isolated_companies(users):
    """FU-35 design target: one user, at least 100 companies; cross-company reads return nothing for sampled pairs."""
    u = users["u"]
    owner = u["OWNER-B"]
    ids = []
    for i in range(100):
        cid = create_self(owner, f"CO-{i:03d} Hundred Synthetic")
        res = submit(owner, cid, {"profile": {"F-010": f"Hundred {i:03d} Synthetic", "F-012": f"H{i:03d}{uuid.uuid4().hex[:4].upper()}"}},
                     unresolved=[f"profile/{k}" for k in ("F-013", "F-015", "F-016", "F-017", "F-018", "F-019",
                                                          "F-020", "F-021", "F-023", "F-024", "F-025", "F-026",
                                                          "F-027")]
                     + [f"tax/{k}" for k in ("F-030", "F-032", "F-035", "F-036", "F-041", "F-043")]
                     + ["fiscal/F-050", "fiscal/F-051", "fiscal/F-055", "fiscal/periods"]
                     + [f"ledger/{k}" for k in ("F-090", "F-096", "F-097", "F-098")])
        assert res["ok"], res
        ids.append(str(cid))
    listed = {c["company_id"] for c in ok(owner, "company_list")["companies"]}
    assert set(ids) <= listed
    rnd = random.Random(20261216)
    for x, y in [rnd.sample(ids, 2) for _ in range(25)]:
        with app_tx(user=owner, company=x) as conn:
            for table in TENANT:
                col = "id" if table == "tfai_company" else "company_id"
                assert scalar(conn, f"SELECT count(*) FROM {table} WHERE {col} = %s", [y]) == 0, (table, x, y)  # noqa: S608
                assert scalar(conn, f"SELECT count(*) FROM {table} WHERE {col} <> %s", [x]) == 0, (table, x, y)  # noqa: S608
        got = ok(owner, "settings_get", company_id=x)["pending"]["content"]["profile"]["F-010"]
        assert got == f"Hundred {ids.index(x):03d} Synthetic"
    # a user of another company reaches none of them
    assert all(not call(u["OWNER-A"], "settings_get", company_id=c)["ok"] for c in rnd.sample(ids, 10))


# ---------------------------------------------------------------- UI-017 (R1a view coverage)
R0_WRITE_PARAMS = {  # K3 write parameters that come from a user field (R0 tools kept for the AI hosts)
    "profile_set": {"legal_name": "F-010", "functional_currency": "F-023", "fiscal_year_end": "F-051",
                    "fiscal_period_start": "F-052", "tax_registrations": "F-036"},
    "account_register": {"display_name": "F-060", "kind": "F-061", "institution": "F-062", "currency": "F-063",
                         "identifier": "F-064"},
    "ledger_designate": {"system_name": "F-090", "ledger_identity": "F-096", "readback_key": "F-097",
                         "snapshot_mapping_id": "F-098"},
    "skill_activate": {"skill_version_id": "F-068"},
    "workpaper_template_activate": {"template_id": "F-069"},
    "settings_value_confirm": {"document_source_id": "F-153"},
    "cpa_authorization_record": {"document_source_id": "F-153", "reference": "F-150", "effective_from": "F-151",
                                 "effective_to": "F-152", "note": "F-154"},
    "cpa_authorization_draft": {"cpa_name": "F-155", "cpa_firm": "F-156"},
}


@pytest.mark.req("UI-017")
def test_every_settings_view_input_maps_to_one_r1a_rule_and_k3_agrees(tmp_path):
    rules = json.loads((ROOT / "proposals" / "rules" / "tfai_field_rules.json").read_text(encoding="utf-8"))["rules"]
    acct = "0f0f0f0f-0000-4000-8000-000000000001"
    content = {"profile": profile(), "tax": dict(TAX), "fiscal": fiscal(), "accounts": [account(acct)],
               "ledger": ledger("0f0f0f0f-0000-4000-8000-000000000002"), "notes": {"F-029": "n"}}
    script = tmp_path / "render.mjs"
    script.write_text(
        f"import {{ settingsPage }} from {json.dumps(str(ROOT / 'worker' / 'src' / 'settings_view.js'))};\n"
        f"const C = {json.dumps(content)};\n"
        "const call = async (tool) => tool === 'settings_get'\n"
        "  ? { ok: true, accepted: { content: C, unresolved: [], provenance: {} }, pending: null, current_version_no: 1 }\n"
        "  : { ok: true, skills: [], templates: [] };\n"
        "const page = await settingsPage(call, 'cid', 'csrf', 'Synthetic');\n"
        "console.log(JSON.stringify(page.body));\n", encoding="utf-8")
    res = subprocess.run(["node", str(script)], capture_output=True, text=True)
    assert res.returncode == 0, res.stderr
    body = json.loads(res.stdout)
    import re
    tags = re.findall(r"<(?:input|select)\b[^>]*>", body)
    named = [t for t in tags if 'name="v:' in t or 'name="u:' in t]
    assert named, body[:500]
    paths = []
    for t in named:
        name = re.search(r'name="([uv]):([^"]+)"', t)
        rule = re.search(r'data-rule="([^"]+)"', t)
        assert rule, t  # every user input names exactly one rule
        rid = rule.group(1)
        assert rid in rules and rules[rid]["release"] == "R1a", t
        if name.group(1) == "v":
            paths.append((name.group(2), rid))
    for t in tags:  # nothing else takes a user value: hidden inputs carry server values only
        assert 'type="hidden"' in t or "data-rule=" in t, t
    # K3 names the same rule for every path of a content (the add rows use placeholders and are skipped)
    real = [(p, r) for p, r in paths if "/new/" not in p and not p.startswith("fiscal/periods/2/")]
    k3 = dict(super_sql("SELECT x, public.tfai_settings_rule(x) FROM unnest(%s::text[]) x", [[p for p, _ in real]]))
    assert {p: r for p, r in real} == k3
    # the R0 write parameters from user fields map to R1a rules too
    for tool, params in R0_WRITE_PARAMS.items():
        declared = super_sql("SELECT params FROM tfai_tool WHERE name = %s", [tool])[0][0]
        for param, rid in params.items():
            # an R0 tool declares no parameter list (NULL): its arguments are checked by its own function
            assert (declared is None or param in declared) and rules[rid]["release"] == "R1a", (tool, param)


# ---------------------------------------------------------------- SET-012 (4): no user-visible role wording
ROLE_WORDS = re.compile(r"\b(?:roles?|invit\w*|members?|membership\w*|approvers?|reviewers?|approval[ -]levels?)\b",
                        re.I)
RETIRED_NAMES = {"member_invite", "invitation_accept", "membership_change", "member_list"}  # answer E-TOOL-UNKNOWN


def js_literals(text):
    """The string literals of a JavaScript file, comments and template expressions removed."""
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"(?m)(^|[^:\\'\"`])//[^\n]*", r"\1", text)
    lits = re.findall(r"'(?:[^'\\\n]|\\.)*'|\"(?:[^\"\\\n]|\\.)*\"|`(?:[^`\\]|\\.)*`", text)
    return [re.sub(r"\$\{[^}]*\}", " ", lit[1:-1]) for lit in lits]


def template_text(text):
    """The visible text of a Django template: tags, variables, comments and HTML markup removed."""
    for pat in (r"\{#.*?#\}", r"\{%.*?%\}", r"\{\{.*?\}\}", r"<[^>]+>"):
        text = re.sub(pat, " ", text, flags=re.S)
    return text


@pytest.mark.req("SET-012")
@pytest.mark.req("CORE-015")  # negative clause: no second approver, approval level or role is offered
def test_no_user_visible_text_mentions_roles_invitations_or_members(users):
    hits = []
    for name, desc in super_sql("SELECT name, description FROM tfai_tool ORDER BY name"):
        hits += [("tool", name, w) for w in ROLE_WORDS.findall(f"{name} {desc}")]
    for f in sorted((ROOT / "worker" / "src").glob("*.js")):
        for lit in js_literals(f.read_text(encoding="utf-8")):
            lit = re.sub(r' role="(?:img|status|alert|group|radiogroup|search| )"', "", lit)  # the ARIA attribute for a screen reader, not a text
            if lit not in RETIRED_NAMES and lit not in ("E-AUTH-ROLE", "E-PERSON-ROLE"):  # the code of a refusal; the page shows its sentence
                hits += [(f.name, lit[:60], w) for w in ROLE_WORDS.findall(lit)]
    for f in sorted(ROOT.glob("*/templates/**/*.html")):
        hits += [(f.name, "", w) for w in ROLE_WORDS.findall(template_text(f.read_text(encoding="utf-8")))]
    cpa = super_sql("SELECT tfai_cpa_authorization_template()::text")[0][0]
    hits += [("cpa template", "", w) for w in ROLE_WORDS.findall(cpa)]
    assert hits == [], hits
    # the scan finds the wording where it would be (planted)
    assert ROLE_WORDS.findall(template_text("<p>{{ x }} raised by a member</p>")) == ["member"]
    assert ROLE_WORDS.findall(" ".join(js_literals("const a = 'Invite a reviewer'; // role"))) == ["Invite", "reviewer"]
    assert ROLE_WORDS.findall("Choose the approval level and a second approver") == ["approval level", "approver"]
