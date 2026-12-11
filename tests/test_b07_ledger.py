"""B-07 ledger snapshot import, readback evaluation and reconcile through the H-1 tools
(FSD 0.3 FC-04.02–04.04, FC-05.11; D2-R entry identity). Synthetic ledgers, keys and amounts only.

Each scenario runs in its own synthetic company because a designation cannot change while any
proposal is pending verification (E-LEDGER-PENDING), and unverified proposals stay pending."""
import datetime
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .mcp import call, code, ok
from .test_b03_membership import accept, create_self, grant, invite
from .test_b05_banking import BANK_MAP
from .test_b06_proposals import LINES, approved, decide, proposal
from .test_h1_sources import register

HEADER = ("entry_id", "journal", "date", "account", "debit", "credit", "memo")
BASE = {"date_column": "date", "date_format": "%Y-%m-%d", "account_column": "account", "debit_column": "debit",
        "credit_column": "credit", "memo_column": "memo"}
KEY_GROUP = dict(BASE, external_key_column="entry_id", group_column="journal", entry_identity="GROUP_COLUMN")
KEY_ONLY = dict(BASE, external_key_column="entry_id", entry_identity="EXTERNAL_KEY")
MEMO_GROUP = dict(BASE, group_column="journal", entry_identity="GROUP_COLUMN")
MEMO_NOGROUP = dict(BASE)  # no group column, hence no entry identity: form UNSUPPORTED (D2-R)


@pytest.fixture(scope="module")
def users(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_b07")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    return {"u": u, "B": create_self(u["OWNER-B"], "CO-B Ledger Synthetic")}


def company(users, readback_key="LEDGER_ENTRY_ID", spec=KEY_ONLY, identity="synthetic-books-1"):
    u = users["u"]
    a = create_self(u["OWNER-A"], f"CO-L {uuid.uuid4().hex[:6]} Synthetic")
    for k, role in (("USER-A", "USER"), ("CPA-A", "CPA")):
        assert accept(u[k], invite(u["OWNER-A"], a, u[k].email, role)).status_code == 302
    ok(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = ok(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    smap = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    lmap = ok(u["USER-A"], "mapping_create", company_id=a, kind="LEDGER_SNAPSHOT", spec=spec)["mapping_id"]
    ok(u["OWNER-A"], "ledger_designate", company_id=a, system_name="Synthetic Books", ledger_identity=identity,
       readback_key=readback_key, snapshot_mapping_id=lmap)
    return {"u": u, "A": a, "acct": acct, "map": smap, "lmap": lmap, "n": [0], "identity": identity}


def posted(fx, key=None, lines=None, who="USER-A"):
    """An approved proposal attested as posted (POSTED_PENDING_VERIFICATION)."""
    p = proposal(fx, lines=lines)
    r = decide(fx["u"]["OWNER-A"], fx, p)
    assert r["status"] == "APPROVED_PENDING_POSTING", r
    key = key or f"JE-{uuid.uuid4().hex[:6]}"
    att = ok(fx["u"][who], "posting_attest", company_id=fx["A"], proposal_id=r["proposal_id"],
             lock_version=r["lock_version"], external_key=key)
    return dict(att, key=key, token=f"TFAI-{att['proposal_id']}-v{att['version_no']}", source_id=p["source_id"])


def entry(key="", group="", lines=None, date="2026-03-15", memo=""):
    """Ledger rows of one entry in CSV column order."""
    out = []
    for i, ln in enumerate(lines or LINES):
        debit, credit = (ln["amount"], "") if ln["side"] == "DEBIT" else ("", ln["amount"])
        out.append((key, group, date, ln["account"], debit, credit, memo if i == 0 else "Synthetic line"))
    return out


def ledger_csv(rows, header=HEADER, preamble=()):
    lines = list(preamble) + [",".join(header)] + [",".join(r) for r in rows]
    return ("\n".join(lines) + "\n").encode()


def upload(fx, data, who="USER-A"):
    s = register(fx["u"][who], fx["A"], data, f"ledger-{uuid.uuid4().hex[:8]}.csv", "text/csv", kind="LEDGER_SNAPSHOT")
    return s["source_id"]


def uploaded_at(src):
    return super_sql("SELECT uploaded_at FROM tfai_source_record WHERE id = %s", [src])[0][0]


def snapshot(fx, rows=None, who="USER-A", data=None, as_of=None, src=None, **kw):
    src = src or upload(fx, data or ledger_csv(rows), who)
    inp = {"coverage_basis": "DECLARED", "period_start": "2026-03-01", "period_end": "2026-03-31"} | kw
    return ok(fx["u"][who], "snapshot_import", company_id=fx["A"], source_id=src, as_of=as_of or uploaded_at(src), **inp)


def result_for(snap, att):
    rb = [r for r in snap["readbacks"] if r["proposal_id"] == att["proposal_id"]]
    assert len(rb) == 1, snap
    return rb[0]


def status(pid):
    return super_sql("SELECT status FROM tfai_proposal WHERE id = %s", [pid])[0][0]


def exc(pid):
    return sorted((r[0], r[1]) for r in super_sql(
        "SELECT code, risk FROM tfai_exception WHERE subject_type = 'PROPOSAL' AND subject_id = %s", [pid]))


# ---------------------------------------------------------------- FC-04.03 / 04.04 freshness (T04-03, T04-18)
@pytest.mark.tid("T04-03")
def test_snapshot_older_than_the_attestation_is_stale(users):
    fx = company(users)
    att = posted(fx)
    attested = super_sql("SELECT attested_at FROM tfai_posting_attestation WHERE id = %s", [att["attestation_id"]])[0][0]
    snap = snapshot(fx, entry(att["key"]), as_of=attested - datetime.timedelta(minutes=1))
    assert result_for(snap, att)["result"] == "STALE"
    assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    assert ("SNAPSHOT_STALE", "INFO") in exc(att["proposal_id"])


@pytest.mark.tid("T04-18")
def test_byte_identical_reupload_is_never_fresh_evidence(users):
    fx = company(users)
    p = approved(fx)
    data = ledger_csv(entry("JE-T418"))
    snapshot(fx, data=data)  # pre-attestation export of the same entry
    att = ok(fx["u"]["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=p["proposal_id"],
             lock_version=p["lock_version"], external_key="JE-T418")
    src = upload(fx, data)  # same bytes again, later as_of declared
    assert super_sql("SELECT identity_state FROM tfai_source_record WHERE id = %s", [src])[0][0] == "EXACT_DUPLICATE"
    snap = snapshot(fx, src=src)
    assert snap["fresh_source"] is False
    assert result_for(snap, att)["result"] == "STALE" and status(p["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


# ---------------------------------------------------------------- MATCH and PST-004 links (T04-04, T04-07)
@pytest.mark.tid("T04-04", "T04-07")
def test_fresh_exact_entry_verifies_with_links_and_self_evidence_is_flagged(users):
    fx = company(users)
    p1, p2 = posted(fx), posted(fx)
    s1 = snapshot(fx, entry(p1["key"]), who="OWNER-A")  # uploaded by someone other than the attester
    r1 = result_for(s1, p1)
    assert r1["result"] == "MATCH" and status(p1["proposal_id"]) == "VERIFIED_POSTED"
    assert result_for(s1, p2)["result"] == "NO_MATCH" and status(p2["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    rb = ok(fx["u"]["USER-A"], "readback_list", company_id=fx["A"], proposal_id=p1["proposal_id"])["readbacks"]
    m = [x for x in rb if x["result"] == "MATCH"][0]
    assert m["attestation_id"] == p1["attestation_id"] and m["confirmation_id"] and m["snapshot"]["source_id"]
    assert len(m["matched_rows"]) == 2 and all(x["ledger_row_id"] for x in m["matched_rows"])  # PST-004
    assert m["self_evidenced"] is False and ("SELF_EVIDENCED", "INFO") not in exc(p1["proposal_id"])
    s2 = snapshot(fx, entry(p2["key"]), who="USER-A")  # USER-A also recorded p2's attestation
    assert result_for(s2, p2)["result"] == "MATCH" and ("SELF_EVIDENCED", "INFO") in exc(p2["proposal_id"])
    meta = ok(fx["u"]["USER-A"], "snapshot_get", company_id=fx["A"], snapshot_id=s2["snapshot_id"])
    assert meta["uploaded_by"] == fx["u"]["USER-A"].pk and meta["coverage_basis"] == "DECLARED"
    assert meta["age_seconds"] >= 0 and meta["form"] == "JOURNAL_LINES" and meta["row_count"] == 2


# ---------------------------------------------------------------- DUPLICATE (T04-05, T04-30, T04-19)
@pytest.mark.tid("T04-05", "T04-30")
def test_key_in_two_groups_is_duplicate_and_groups_are_never_combined(users):
    fx = company(users, spec=KEY_GROUP)
    full, split = posted(fx), posted(fx)
    rows = entry(full["key"], "J1") + entry(full["key"], "J2")                          # T04-05: two whole entries
    halves = entry(split["key"], "J3", LINES[:1]) + entry(split["key"], "J4", LINES[1:])  # T04-30: halves sum to it
    snap = snapshot(fx, rows + halves)
    for att in (full, split):
        assert result_for(snap, att)["result"] == "DUPLICATE"
        assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
        assert ("READBACK_DUPLICATE", "HIGH") in exc(att["proposal_id"])


@pytest.mark.tid("T04-19")
def test_reused_key_is_refused_and_an_already_verified_entry_is_duplicate(users):
    fx = company(users, spec=KEY_GROUP)
    p1 = posted(fx, key="JE-T419")
    again = approved(fx)
    assert code(fx["u"]["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=again["proposal_id"],
                lock_version=again["lock_version"], external_key="JE-T419") == "E-ATTEST-KEY-USED"
    assert result_for(snapshot(fx, entry("JE-T419", "J1")), p1)["result"] == "MATCH"
    p2 = posted(fx, key="JE-T419-B")
    rows = entry("JE-T419", "J1")
    rows[1] = ("JE-T419-B",) + rows[1][1:]  # P2's key appears inside the entry already verified for P1
    snap = snapshot(fx, rows)
    assert result_for(snap, p2)["result"] == "DUPLICATE" and ("READBACK_DUPLICATE", "HIGH") in exc(p2["proposal_id"])
    assert status(p1["proposal_id"]) == "VERIFIED_POSTED" and status(p2["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    assert not [r for r in snap["readbacks"] if r["proposal_id"] == p1["proposal_id"]]  # P1 is not re-evaluated


# ---------------------------------------------------------------- MISMATCH (T04-06, T04-16, T04-20)
@pytest.mark.tid("T04-06")
def test_different_amount_is_mismatch_with_field_list(users):
    fx = company(users)
    att = posted(fx)
    wrong = [dict(LINES[0], amount="121.00"), dict(LINES[1], amount="121.00")]
    r = result_for(snapshot(fx, entry(att["key"], lines=wrong)), att)
    assert r["result"] == "MISMATCH" and "amount" in r["mismatch_fields"] and "entry_date" not in r["mismatch_fields"]
    assert ("READBACK_MISMATCH", "HIGH") in exc(att["proposal_id"])
    assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


@pytest.mark.tid("T04-16")
def test_unrelated_entry_reusing_the_key_mismatches_and_superseded_designation_rows_are_ignored(users):
    fx = company(users)
    old = snapshot(fx, entry("JE-T416"))  # a matching entry, but exported under designation D1
    ok(fx["u"]["OWNER-A"], "ledger_designate", company_id=fx["A"], system_name="Synthetic Books", ledger_identity=fx["identity"],
       readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=fx["lmap"])  # D2, same ledger
    att = posted(fx, key="JE-T416")
    again = ok(fx["u"]["USER-A"], "readback_evaluate", company_id=fx["A"], snapshot_id=old["snapshot_id"])
    assert again["readbacks"] == [] and again["designation_superseded"] is True
    reuse = entry("JE-T416", lines=[dict(LINES[0], account="9100 Unrelated")], date="2026-04-02")
    r = result_for(snapshot(fx, reuse), att)
    assert r["result"] == "MISMATCH" and {"account", "entry_date"} <= set(r["mismatch_fields"])
    assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


@pytest.mark.tid("T04-20")
def test_line_multiset_is_order_independent_and_exact(users):
    fx = company(users)
    three = [{"account": "6200 Office", "side": "DEBIT", "amount": "70.00", "currency": "CAD"},
             {"account": "6300 Travel", "side": "DEBIT", "amount": "50.00", "currency": "CAD"},
             {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]
    p1, p2 = posted(fx, lines=three), posted(fx, lines=three)
    rows = entry(p1["key"], lines=three)
    assert result_for(snapshot(fx, [rows[2], rows[0], rows[1]]), p1)["result"] == "MATCH"
    moved = [dict(three[0], amount="50.00"), dict(three[1], amount="70.00"), three[2]]
    r = result_for(snapshot(fx, entry(p2["key"], lines=moved)), p2)
    assert r["result"] == "MISMATCH" and "lines" in r["mismatch_fields"]
    assert status(p1["proposal_id"]) == "VERIFIED_POSTED" and status(p2["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


# ---------------------------------------------------------------- UNSUPPORTED (T04-17, T04-23, T04-29, T04-31)
@pytest.mark.tid("T04-17")
def test_snapshot_without_account_and_amount_columns_is_unsupported(users):
    fx = company(users, spec={"date_column": "date", "date_format": "%Y-%m-%d", "external_key_column": "entry_id",
                              "entry_identity": "EXTERNAL_KEY"})
    att = posted(fx)
    snap = snapshot(fx, entry(att["key"]))
    assert snap["form"] == "UNSUPPORTED" and result_for(snap, att)["result"] == "UNSUPPORTED"
    assert ("READBACK_UNSUPPORTED", "MEDIUM") in exc(att["proposal_id"])
    assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


@pytest.mark.tid("T04-23")
def test_memo_reference_without_group_identity_is_unsupported(users):
    fx = company(users, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_NOGROUP)
    att = posted(fx)
    one = snapshot(fx, entry(memo=att["token"]))                                  # (a) token on one row
    two_rows = entry(memo=att["token"])
    two_rows[1] = two_rows[1][:6] + (att["token"],)
    two = snapshot(fx, two_rows)                                                  # (b) token on two rows
    for snap in (one, two):
        assert snap["form"] == "UNSUPPORTED" and result_for(snap, att)["result"] == "UNSUPPORTED"
    assert ("READBACK_UNSUPPORTED", "MEDIUM") in exc(att["proposal_id"])
    assert ("READBACK_DUPLICATE", "HIGH") not in exc(att["proposal_id"])
    assert status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"


@pytest.mark.tid("T04-29")
def test_blank_group_keys_and_foreign_tokens(users):
    fx = company(users, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_GROUP)
    p1, p2 = posted(fx), posted(fx)
    for blank in ("", "   "):  # (a) empty and whitespace-only group key on the token row
        rows = entry(group="G1", memo=p1["token"])
        rows[0] = (rows[0][0], blank) + rows[0][2:]
        assert result_for(snapshot(fx, rows), p1)["result"] == "UNSUPPORTED"
    rows = entry(group="G1", memo=p1["token"])
    rows[1] = rows[1][:6] + (p2["token"],)  # (b) P1's group also carries P2's token
    snap = snapshot(fx, rows)
    r = result_for(snap, p1)
    assert r["result"] == "MISMATCH" and r["mismatch_fields"] == ["key"]
    assert status(p1["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    fk = company(users, spec=KEY_ONLY)  # (c) LEDGER_ENTRY_ID snapshot with a blank entry ID anywhere
    q1, q2 = posted(fk), posted(fk)
    snap = snapshot(fk, entry(q1["key"]) + entry("", lines=LINES[:1]))
    assert {result_for(snap, q)["result"] for q in (q1, q2)} == {"UNSUPPORTED"}


@pytest.mark.tid("T04-31")
def test_any_ungrouped_row_makes_membership_unknowable(users):
    fx = company(users, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_GROUP)
    att = posted(fx)
    rows = entry(group="G1", memo=att["token"]) + [("", "", "2026-03-15", "6900 Other", "5.00", "", "Synthetic stray")]
    r = result_for(snapshot(fx, rows), att)
    assert r["result"] == "UNSUPPORTED" and status(att["proposal_id"]) == "POSTED_PENDING_VERIFICATION"
    nf = company(users, readback_key="TFAI_REFERENCE_IN_MEMO",
                 spec={k: v for k, v in MEMO_GROUP.items() if k != "entry_identity"})
    q = posted(nf)
    snap = snapshot(nf, entry(group="G1", memo=q["token"]))
    assert snap["form"] == "UNSUPPORTED" and result_for(snap, q)["result"] == "UNSUPPORTED"


# ---------------------------------------------------------------- memo token and group membership (T04-24, T04-28)
@pytest.mark.tid("T04-24")
def test_only_the_exact_whole_token_matches(users):
    fx = company(users, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_GROUP)
    att = posted(fx)
    assert att["version_no"] == 1
    decoys = (entry(group="G2", memo=att["token"] + "0")                      # ...-v10
              + entry(group="G3", memo=att["token"][:30])                     # truncated UUID
              + entry(group="G4", memo=att["token"] + "x")                    # not delimited
              + entry(group="G5", memo=att["token"].replace("TFAI", "tfai")))  # case-sensitive
    assert result_for(snapshot(fx, decoys), att)["result"] == "NO_MATCH"
    r = result_for(snapshot(fx, decoys + entry(group="G1", memo=f"Posted ({att['token']}).")), att)
    assert r["result"] == "MATCH" and status(att["proposal_id"]) == "VERIFIED_POSTED"


@pytest.mark.tid("T04-28")
def test_every_row_of_the_group_is_compared_including_tokenless_rows(users):
    fx = company(users, readback_key="TFAI_REFERENCE_IN_MEMO", spec=MEMO_GROUP)
    p1, p2 = posted(fx), posted(fx)
    rows = entry(group="G1", memo=p1["token"])  # (a) second row has no token but is part of the entry
    assert result_for(snapshot(fx, rows), p1)["result"] == "MATCH"
    extra = entry(group="G2", memo=p2["token"]) + [("", "G2", "2026-03-15", "6900 Other", "5.00", "", "Synthetic extra")]
    r = result_for(snapshot(fx, extra), p2)  # (b) an extra tokenless line in the group is never ignored
    assert r["result"] == "MISMATCH" and "lines" in r["mismatch_fields"]


# ---------------------------------------------------------------- designation across verification (T04-25)
@pytest.mark.tid("T04-25")
def test_key_uniqueness_spans_redesignation_of_the_same_ledger(users):
    fx = company(users)
    att = posted(fx, key="JE-T425")
    designate = dict(company_id=fx["A"], system_name="Synthetic Books", ledger_identity=fx["identity"],
                     readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=fx["lmap"])
    assert code(fx["u"]["OWNER-A"], "ledger_designate", **designate) == "E-LEDGER-PENDING"
    assert result_for(snapshot(fx, entry("JE-T425")), att)["result"] == "MATCH"
    ok(fx["u"]["OWNER-A"], "ledger_designate", **dict(designate, ledger_identity=fx["identity"].upper()))
    p3 = approved(fx)
    assert code(fx["u"]["USER-A"], "posting_attest", company_id=fx["A"], proposal_id=p3["proposal_id"],
                lock_version=p3["lock_version"], external_key="JE-T425") == "E-ATTEST-KEY-USED"


# ---------------------------------------------------------------- FC-05.11 reconcile (T05-21)
def event_line(pid):
    return str(super_sql("SELECT m.member_id FROM tfai_proposal p JOIN tfai_event_member m ON m.event_id = p.economic_event_id "
                         "AND m.member_type = 'TXN_LINE' WHERE p.id = %s", [pid])[0][0])


@pytest.mark.tid("T05-21")
def test_reconcile_requires_a_matched_or_resolved_bank_line(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    p1, p2 = posted(fx), posted(fx)
    snap = snapshot(fx, entry(p1["key"]) + entry(p2["key"]))
    assert {result_for(snap, p)["result"] for p in (p1, p2)} == {"MATCH"}
    slip = register(u["USER-A"], a, b"Synthetic receipt 120.00\n", f"slip-{uuid.uuid4().hex[:6]}.txt")["source_id"]
    mr1 = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=slip, date="2026-03-15", amount="120.00",
             currency="CAD", description="Synthetic receipt")["manual_record_id"]
    mr2 = ok(u["USER-A"], "manual_record_create", company_id=a, source_id=slip, date="2026-03-15", amount="119.00",
             currency="CAD", description="Synthetic short receipt")["manual_record_id"]
    assert ok(u["USER-A"], "match_create", company_id=a, left_type="TXN_LINE", left_id=event_line(p1["proposal_id"]),
              right_type="MANUAL_RECORD", right_id=mr1)["state"] == "MATCHED"
    m2 = ok(u["USER-A"], "match_create", company_id=a, left_type="TXN_LINE", left_id=event_line(p2["proposal_id"]),
            right_type="MANUAL_RECORD", right_id=mr2)
    assert m2["state"] == "UNRESOLVED"

    def reconcile(pid):
        cur = ok(u["USER-A"], "proposal_get", company_id=a, proposal_id=pid)
        return call(u["USER-A"], "proposal_reconcile", company_id=a, proposal_id=pid, lock_version=cur["lock_version"])

    assert reconcile(p1["proposal_id"])["status"] == "RECONCILED"
    assert reconcile(p2["proposal_id"])["code"] == "E-STATE-TRANSITION"
    assert code(u["USER-A"], "match_resolve", company_id=a, match_id=m2["match_id"], reason="short receipt",
                evidence="synthetic note") == "E-AUTH-ROLE"
    ok(u["OWNER-A"], "match_resolve", company_id=a, match_id=m2["match_id"], reason="short receipt agreed",
       evidence="synthetic note SYN-2")
    assert reconcile(p2["proposal_id"])["status"] == "RECONCILED"
    assert super_sql("SELECT difference_minor FROM tfai_manual_match WHERE id = %s", [m2["match_id"]])[0][0] == 100


# ---------------------------------------------------------------- inputs, isolation and database guards
def test_snapshot_inputs_and_mappings_are_validated(users):
    fx = company(users)
    u, a = fx["u"], fx["A"]
    assert code(u["USER-A"], "mapping_create", company_id=a, kind="LEDGER_SNAPSHOT",
                spec=dict(BASE, entry_identity="GROUP_COLUMN")) == "E-MAP-INVALID"  # GROUP_COLUMN needs a group column
    assert code(u["USER-A"], "mapping_create", company_id=a, kind="LEDGER_SNAPSHOT",
                spec=dict(KEY_ONLY, surprise="x")) == "E-MAP-INVALID"
    memo_key = ok(u["USER-A"], "mapping_create", company_id=a, kind="LEDGER_SNAPSHOT",
                  spec=dict(KEY_ONLY, memo_column="memo"))["mapping_id"]
    assert code(u["OWNER-A"], "ledger_designate", company_id=a, system_name="Synthetic Books", ledger_identity="other-books",
                readback_key="TFAI_REFERENCE_IN_MEMO", snapshot_mapping_id=memo_key) == "E-MAP-INVALID"  # EXTERNAL_KEY
    src = upload(fx, ledger_csv(entry("JE-IN")))
    up = uploaded_at(src)
    base = dict(company_id=a, source_id=src, coverage_basis="DECLARED", period_start="2026-03-01", period_end="2026-03-31")
    assert code(u["USER-A"], "snapshot_import", **base, as_of=up + datetime.timedelta(minutes=5)) == "E-SNAPSHOT-ASOF"
    assert code(u["USER-A"], "snapshot_import", **dict(base, period_end="2026-02-01"), as_of=up) == "E-SNAPSHOT-PERIOD"
    assert code(u["USER-A"], "snapshot_import", **dict(base, coverage_basis="GUESS"), as_of=up) == "E-SNAPSHOT-PERIOD"
    assert code(u["USER-A"], "snapshot_import", **dict(base, coverage_basis="EVIDENCE_SOURCE"), as_of=up) == "E-SNAPSHOT-PERIOD"
    ok(u["USER-A"], "snapshot_import", **base, as_of=up)
    assert code(u["USER-A"], "snapshot_import", **base, as_of=up) == "E-STATE-TRANSITION"  # one snapshot per source
    stmt = register(u["USER-A"], a, b"date,description,amount,ref\n2026-03-01,x,1.00,\n", f"s-{uuid.uuid4().hex[:6]}.csv",
                    "text/csv")["source_id"]
    assert code(u["USER-A"], "snapshot_import", **dict(base, source_id=stmt), as_of=uploaded_at(stmt)) == "E-INPUT-KIND"
    hdr = dict(KEY_ONLY, header_rows="2", period_start_label="From", period_end_label="To")
    hx = company(users)
    hmap = ok(u["USER-A"], "mapping_create", company_id=hx["A"], kind="LEDGER_SNAPSHOT", spec=hdr)["mapping_id"]
    ok(u["OWNER-A"], "ledger_designate", company_id=hx["A"], system_name="Synthetic Books", ledger_identity=hx["identity"],
       readback_key="LEDGER_ENTRY_ID", snapshot_mapping_id=hmap)
    snap = snapshot(hx, data=ledger_csv(entry("JE-HDR"), preamble=("From,2026-03-01", "To,2026-03-31")),
                    coverage_basis="EXPORT_HEADER", period_start=None, period_end=None)
    meta = ok(u["USER-A"], "snapshot_get", company_id=hx["A"], snapshot_id=snap["snapshot_id"])
    assert (meta["period_start"], meta["period_end"], meta["coverage_basis"]) == ("2026-03-01", "2026-03-31", "EXPORT_HEADER")


def test_snapshots_and_readbacks_are_isolated_and_immutable(users):
    fx = company(users)
    u, a, b = fx["u"], fx["A"], users["B"]
    att = posted(fx)
    wrong_src = upload(fx, ledger_csv(entry(att["key"], lines=[dict(LINES[0], amount="1.00"), dict(LINES[1], amount="1.00")])))
    snap = snapshot(fx, src=wrong_src)
    assert result_for(snap, att)["result"] == "MISMATCH"
    assert code(u["OWNER-B"], "snapshot_get", company_id=b, snapshot_id=snap["snapshot_id"]) == "E-NOT-FOUND"
    assert code(u["OWNER-B"], "readback_evaluate", company_id=b, snapshot_id=snap["snapshot_id"]) == "E-NOT-FOUND"
    assert code(u["OWNER-B"], "readback_list", company_id=b, proposal_id=att["proposal_id"]) == "E-NOT-FOUND"
    rb = super_sql("SELECT id FROM tfai_readback WHERE attestation_id = %s", [att["attestation_id"]])[0][0]
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # posted history never changes
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE tfai_readback SET result = 'MATCH' WHERE id = %s", [rb])
    with app_tx(user=u["OWNER-A"], company=a) as conn:
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE tfai_ledger_row SET debit_minor = 12000 WHERE snapshot_id = %s", [snap["snapshot_id"]])
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # no MATCH row for a mismatching or non-fresh comparison
        with pytest.raises(psycopg.Error, match="E-READBACK-GUARD"):
            conn.execute("INSERT INTO tfai_readback (company_id, proposal_id, attestation_id, snapshot_id, result, "
                         "ledger_identity, entry_key) VALUES (%s, %s, %s, %s, 'MATCH', %s, 'K:forged')",
                         [a, att["proposal_id"], att["attestation_id"], snap["snapshot_id"], fx["identity"]])
    lv = super_sql("SELECT lock_version FROM tfai_proposal WHERE id = %s", [att["proposal_id"]])[0][0]
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # VERIFIED_POSTED only with a MATCH readback
        with pytest.raises(psycopg.Error, match="E-READBACK-GUARD"):
            conn.execute("UPDATE tfai_proposal SET status = 'VERIFIED_POSTED', lock_version = %s WHERE id = %s",
                         [lv + 1, att["proposal_id"]])
    good = posted(fx)
    assert result_for(snapshot(fx, entry(good["key"])), good)["result"] == "MATCH"
    lv = super_sql("SELECT lock_version FROM tfai_proposal WHERE id = %s", [good["proposal_id"]])[0][0]
    with app_tx(user=u["OWNER-A"], company=a) as conn:  # RECONCILED only with a matched or resolved bank line
        with pytest.raises(psycopg.Error, match="E-STATE-TRANSITION"):
            conn.execute("UPDATE tfai_proposal SET status = 'RECONCILED', lock_version = %s WHERE id = %s",
                         [lv + 1, good["proposal_id"]])
