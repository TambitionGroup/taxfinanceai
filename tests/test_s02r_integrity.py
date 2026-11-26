"""REV-CHATGPT-009 S02R-01, S02R-06 (isolated composite-key negatives) and S02R-07.

Each negative uses an otherwise valid same-company row, so exactly one reference is foreign
and the violated constraint is asserted by name. The superuser bypasses RLS, so these show
the database keys and triggers hold independently of row-level security.
"""
import uuid

import psycopg
import pytest

from .conftest import super_sql
from .fixtures import app_tx, make_user
from .test_b03_membership import accept, create_self, grant, http, invite, membership_id
from .test_b04_sources import record, searchable_pdf, upload

INSERT_RECORD = ("INSERT INTO tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, "
                 "uploaded_by_id, uploaded_at, identity_state, related_source_id, kind, processing_state, "
                 "evidence_state, state_version, extractor_version, extracted_text_sha256) "
                 "VALUES (gen_random_uuid(), %s, %s, %s, 'text/plain', %s, now(), %s, %s, 'DOCUMENT', 'NEW', "
                 "'UNREVIEWED', 0, '', %s)")
INSERT_EXC = ("INSERT INTO tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs, "
              "raised_by_kind, raised_by_id, status, raised_at, resolution_reason, resolution_evidence, assignee_id) "
              "VALUES (gen_random_uuid(), %s, 'UNTRUSTED_REQUEST', 'MEDIUM', %s, %s, %s::jsonb, 'SYSTEM', NULL, 'OPEN', "
              "now(), %s, '', %s)")


def violated(sql, params):
    with pytest.raises(psycopg.Error) as e:
        super_sql(sql, params)
    return e.value.diag.constraint_name or e.value.diag.message_primary


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_s02r")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "OWNER-B", "OUTSIDER")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A Integrity Synthetic")
    b = create_self(u["OWNER-B"], "CO-B Integrity Synthetic")
    assert accept(u["USER-A"], invite(u["OWNER-A"], a, u["USER-A"].email, "USER")).status_code == 302
    a_src = upload(u["USER-A"], a, "a-notice.pdf", searchable_pdf("Synthetic memo for company A"))
    b_src = upload(u["OWNER-B"], b, "b-local.txt", b"Synthetic local text for company B\n")
    return {"u": u, "A": a, "B": b, "a_src": a_src, "b_src": b_src}


# ---------------------------------------------------------------- composite keys, one foreign reference each
@pytest.mark.tid("T01-03.2")
def test_each_composite_source_key_rejects_exactly_its_foreign_reference(fx):
    u, b = fx["u"], fx["B"]
    a_rec, b_rec = record(fx["a_src"]), record(fx["b_src"])
    assert a_rec["text_sha"] and a_rec["text_sha"] != a_rec["sha"]  # CO-A has a derived-text blob
    by = u["OWNER-B"].pk
    # original blob foreign (CO-A bytes not stored in CO-B)
    assert violated(INSERT_RECORD, [b, a_rec["sha"], "x.txt", by, "UNIQUE", None, None]) == "tfai_source_record_blob_fk"
    # valid local blob; related parent is CO-A's record
    assert violated(INSERT_RECORD, [b, b_rec["sha"], "b-local.txt", by, "EXACT_DUPLICATE", fx["a_src"], None]) \
        == "tfai_source_record_related_fk"
    # valid local blob; derived text is CO-A's text blob
    assert violated(INSERT_RECORD, [b, b_rec["sha"], "y.txt", by, "UNIQUE", None, a_rec["text_sha"]]) \
        == "tfai_source_record_text_fk"
    # control: the same row with only local references is accepted
    super_sql(INSERT_RECORD, [b, b_rec["sha"], "b-local.txt", by, "EXACT_DUPLICATE", fx["b_src"], b_rec["text_sha"]])


@pytest.mark.tid("T01-03.2")
def test_exception_subject_and_evidence_links_must_be_same_company(fx):
    b = fx["B"]
    local_text = record(fx["b_src"])["text_sha"] or record(fx["b_src"])["sha"]
    ok = [b, "SOURCE", fx["b_src"], '{"rules": ["r1"]}', "", None]
    super_sql(INSERT_EXC, ok)  # control
    assert violated(INSERT_EXC, [b, "SOURCE", fx["a_src"], "{}", "", None]) == "E-INPUT-SUBJECT"  # foreign source
    assert violated(INSERT_EXC, [b, "SOURCE", str(uuid.uuid4()), "{}", "", None]) == "E-INPUT-SUBJECT"  # nonexistent
    assert violated(INSERT_EXC, [b, "PROPOSAL", str(uuid.uuid4()), "{}", "", None]) == "E-INPUT-SUBJECT"  # unsupported
    assert violated(INSERT_EXC, [b, "SOURCE", None, "{}", "", None]) == "E-INPUT-SUBJECT"
    foreign_text = record(fx["a_src"])["text_sha"]
    assert violated(INSERT_EXC, [b, "SOURCE", fx["b_src"], f'{{"text_sha256": "{foreign_text}"}}', "", None]) \
        == "E-INPUT-EVIDENCE-REFS"
    super_sql(INSERT_EXC, [b, "SOURCE", fx["b_src"], f'{{"text_sha256": "{local_text}"}}', "", None])


def test_evidence_refs_shape_and_insert_without_resolution_metadata(fx):
    b, sid = fx["B"], fx["b_src"]
    for refs in ('[]', '"x"', '{"source_id": "x"}', '{"rules": "r1"}', '{"text_sha256": "ABC"}'):
        assert violated(INSERT_EXC, [b, "SOURCE", sid, refs, "", None]) == "E-INPUT-EVIDENCE-REFS", refs
    assert violated(INSERT_EXC, [b, "SOURCE", sid, "{}", "pre-resolved", None]) == "E-STATE-TRANSITION"
    with app_tx(user=fx["u"]["OWNER-B"], company=b) as conn:  # refused at runtime too (trigger fires first)
        with pytest.raises(psycopg.Error):
            conn.execute(INSERT_EXC, [b, "SOURCE", sid, "{}", "pre-resolved", None])
    check = super_sql("SELECT with_check FROM pg_policies WHERE policyname = 'exception_app_insert'")[0][0]
    assert "resolution_reason = ''" in check and "resolution_evidence = ''" in check  # second layer


def test_assignee_must_be_an_active_member_of_the_company(fx):
    u, a, b = fx["u"], fx["A"], fx["B"]
    sid = fx["b_src"]
    assert violated(INSERT_EXC, [b, "SOURCE", sid, "{}", "", u["OUTSIDER"].pk]) == "E-INPUT-ASSIGNEE"
    assert violated(INSERT_EXC, [b, "SOURCE", sid, "{}", "", u["USER-A"].pk]) == "E-INPUT-ASSIGNEE"  # other company
    super_sql(INSERT_EXC, [b, "SOURCE", sid, "{}", "", u["OWNER-B"].pk])
    eid = super_sql("SELECT id FROM tfai_exception WHERE company_id = %s AND assignee_id = %s", [b, u["OWNER-B"].pk])[0][0]
    with app_tx(user=u["OWNER-B"], company=b) as conn:
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_exception SET assignee_id = %s WHERE id = %s", [u["USER-A"].pk, eid])
    assert e.value.diag.message_primary == "E-INPUT-ASSIGNEE"
    x = u["USER-A"]  # revoked member is no longer assignable in CO-A
    assert http(u["OWNER-A"]).post(f"/c/{a}/members/{membership_id(a, x)}/", {"action": "REVOKE"}).status_code == 302
    assert violated(INSERT_EXC, [a, "SOURCE", fx["a_src"], "{}", "", x.pk]) == "E-INPUT-ASSIGNEE"


def test_exception_id_is_immutable(fx):
    b = fx["B"]
    eid = super_sql("SELECT id FROM tfai_exception WHERE company_id = %s LIMIT 1", [b])[0][0]
    assert violated("UPDATE tfai_exception SET id = gen_random_uuid() WHERE id = %s", [eid]) == "E-IMMUTABLE"


# ---------------------------------------------------------------- S02R-07 source trigger hardening
def test_identity_classification_must_match_the_linked_record(fx):
    u, b = fx["u"], fx["B"]
    rec = record(fx["b_src"])
    other = upload(u["OWNER-B"], b, "b-other.txt", b"Synthetic other text for company B\n")
    orec = record(other)
    by = u["OWNER-B"].pk
    # EXACT_DUPLICATE whose linked record has other bytes
    assert violated(INSERT_RECORD, [b, orec["sha"], "z.txt", by, "EXACT_DUPLICATE", fx["b_src"], None]) \
        == "E-INPUT-IDENTITY"
    # CHANGED whose linked record has another filename, or the same bytes
    assert violated(INSERT_RECORD, [b, orec["sha"], "renamed.txt", by, "CHANGED", fx["b_src"], None]) \
        == "E-INPUT-IDENTITY"
    assert violated(INSERT_RECORD, [b, rec["sha"], "b-local.txt", by, "CHANGED", fx["b_src"], None]) \
        == "E-INPUT-IDENTITY"
    super_sql(INSERT_RECORD, [b, orec["sha"], "b-local.txt", by, "CHANGED", fx["b_src"], None])  # control


def test_a_transition_changes_exactly_one_state_dimension(fx):
    u, b = fx["u"], fx["B"]
    sid = upload(u["OWNER-B"], b, "one-dimension.txt", b"Synthetic dimension check\n")
    v = record(sid)["version"]
    with app_tx(user=u["OWNER-B"], company=b) as conn:
        with pytest.raises(psycopg.Error) as e:
            conn.execute("UPDATE tfai_source_record SET processing_state = 'PROCESSED', evidence_state = 'VERIFIED', "
                         "state_version = state_version + 1 WHERE id = %s", [sid])
    assert e.value.diag.message_primary == "E-STATE-TRANSITION"
    assert record(sid)["version"] == v

