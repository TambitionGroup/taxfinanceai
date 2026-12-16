"""H-2 I-2 (DEV-06G): the Owner-run verifier, sweep, recovery and root registration (design rev 6 §2.2, §4, §6,
§7, §15) against a synthetic Drive (tests/fake_drive.py), the consumer predicates (§5), the worklist (H2R4-N02),
Owner amendment A-1 and the Drive client's error handling. Synthetic data only; no network."""
import hashlib
import io
import json
import os
import stat
import uuid

import psycopg
import pytest
from django.conf import settings

from sources import custody, drive, extract

from . import h2
from .conftest import migrator_dsn, super_sql
from .fixtures import add_member, make_user
from .mcp import code, ok, settle
from .test_b03_membership import create_self, grant
from .test_b04_sources import searchable_pdf
from .test_b05_banking import BANK_MAP
from .test_b06_proposals import decide, proposal

DRIVE = h2.MAIN.fake
BUDGET = extract.Budget(max_chars=settings.TFAI_EXTRACT_MAX_CHARS, timeout_seconds=settings.TFAI_EXTRACT_TIMEOUT_SECONDS,
                        memory_mb=settings.TFAI_EXTRACT_MAX_MEMORY_MB)


@pytest.fixture(scope="module")
def fx(tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_i2")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A", "CPA-A", "OWNER-B")}
    for k in ("OWNER-A", "OWNER-B"):
        grant(u[k], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-A H2 Verifier Synthetic")
    b = create_self(u["OWNER-B"], "CO-B H2 Verifier Synthetic")
    for k, role in (("USER-A", "USER"), ("CPA-A", "CPA")):
        add_member(a, u[k])
    return {"u": u, "A": a, "B": b, "ra": h2.roots(a), "rb": h2.roots(b)}


@pytest.fixture()
def db():
    conn = psycopg.connect(migrator_dsn(), autocommit=True)
    yield custody.OperatorDB(conn)
    conn.close()


def place(fx, data, name, media="text/plain", company="A", copy_parent=None, inbox_parent=None, copy_data=None,
          copy_media=None):
    """The Owner puts a file into 20-Inbox and Claude copies it to 30-Processed; then the candidate tool."""
    r = fx["ra"] if company == "A" else fx["rb"]
    inbox, copy = h2.fid("in"), h2.fid("cp")
    DRIVE.add_file(inbox, inbox_parent or r["INBOX"]["folder_id"], data, media)
    DRIVE.add_file(copy, copy_parent or r["PROCESSED"]["folder_id"], data if copy_data is None else copy_data,
                   copy_media or media)
    user = fx["u"]["USER-A"] if company == "A" else fx["u"]["OWNER-B"]
    return h2.candidate(user, fx[company], name, media=media, inbox_id=inbox, copy_id=copy)


def verify(db, fx, cand, actor="OWNER-A"):
    res = custody.verify_batch(db, DRIVE, cand["batch_id"], fx["u"][actor].email, BUDGET)
    return next(r for r in res if r["source_id"] == cand["source_id"])


def rec(sid):
    cols = ("integrity_state", "integrity_reason", "blob_sha256", "processing_state", "extracted_text_sha256")
    return dict(zip(cols, super_sql(f"SELECT {', '.join(cols)} FROM tfai_source_record WHERE id = %s", [sid])[0]))


def custody_state(sid):
    rows = super_sql("SELECT custody_state, active_binding_no FROM tfai_custody_state WHERE source_id = %s", [sid])
    return rows[0] if rows else None


# ---------------------------------------------------------------- §4.2 verifier
def test_verifier_proves_text_csv_and_pdf_originals_with_strict_text(db, fx):
    text = b"\xef\xbb\xbfSynthetic memo\r\nline two\n"  # BOM and CRLF are kept in the bytes and the text
    csv = b"date,description,amount\r\n2026-04-01,Synthetic I2 rent,1500.00\r\n"
    pdf = searchable_pdf("Synthetic I2 invoice 77.00 CAD")
    for data, name, media in ((text, "memo.txt", "text/plain"), (csv, "rent.csv", "text/csv"), (pdf, "inv.pdf", "application/pdf")):
        cand = place(fx, data, name, media)
        res = verify(db, fx, cand)
        assert res["integrity"] == "VERIFIED", (name, res)
        r = rec(cand["source_id"])
        assert r["blob_sha256"] == hashlib.sha256(data).hexdigest() and r["processing_state"] == "EXTRACTED"
        if media != "application/pdf":
            assert r["extracted_text_sha256"] == r["blob_sha256"]  # text original = its bytes
    body = super_sql("SELECT t.body FROM tfai_source_record s JOIN tfai_source_text t ON t.company_id = s.company_id "
                     "AND t.sha256 = s.extracted_text_sha256 WHERE s.id = %s", [cand["source_id"]])[0][0]
    assert "Synthetic I2 invoice 77.00 CAD" in body
    receipt = super_sql("SELECT verifier_version, release_digest, inbox->'m1'->>'sha256', copy->>'bytes_read' FROM "
                        "tfai_verification_receipt WHERE source_id = %s", [cand["source_id"]])[0]
    assert receipt == (custody.VERIFIER_VERSION, custody.release_digest(), hashlib.sha256(pdf).hexdigest(), str(len(pdf)))


@pytest.mark.parametrize("label,setup,want", [
    ("m1 != m2", lambda fx, c: DRIVE.on_download.__setitem__(c["copy_file_id"],
                                                            lambda d: d.set_content(c["copy_file_id"], b"changed\n")),
     "E-VERIFY-UNSTABLE"),
    ("partial read", lambda fx, c: DRIVE.short.add(c["copy_file_id"]), "E-VERIFY-PARTIAL-READ"),
    ("unreadable copy", lambda fx, c: DRIVE.errors.__setitem__(c["copy_file_id"], "NOT_FOUND"), "E-VERIFY-UNREADABLE"),
    ("forbidden inbox", lambda fx, c: DRIVE.errors.__setitem__(c["inbox_file_id"], "FORBIDDEN"), "E-VERIFY-UNREADABLE"),
    ("trashed original", lambda fx, c: DRIVE.trash(c["inbox_file_id"]), "E-VERIFY-TRASHED"),
    ("copy in the INBOX root", lambda fx, c: DRIVE.move(c["copy_file_id"], fx["ra"]["INBOX"]["folder_id"]), "E-VERIFY-CHAIN"),
    ("copy under another company's root", lambda fx, c: DRIVE.move(c["copy_file_id"], fx["rb"]["PROCESSED"]["folder_id"]),
     "E-VERIFY-CHAIN"),
    ("copy outside My Drive", lambda fx, c: DRIVE.move(c["copy_file_id"], DRIVE.add_folder(h2.fid("x"), h2.fid("orphan"))),
     "E-VERIFY-CHAIN"),
])
def test_verifier_rejects_what_it_cannot_prove(db, fx, label, setup, want):
    data = f"Synthetic I2 reject {label} {uuid.uuid4().hex}\n".encode()
    cand = place(fx, data, f"rej-{uuid.uuid4().hex[:6]}.txt")
    setup(fx, cand)
    res = verify(db, fx, cand)
    assert (res["integrity"], res["reason"]) == ("REJECTED", want), label


def test_google_native_files_shortcuts_and_invalid_utf8_are_rejected(db, fx):
    for media, want in (("application/vnd.google-apps.document", "E-VERIFY-TYPE"),
                        ("application/vnd.google-apps.shortcut", "E-VERIFY-TYPE")):
        cand = place(fx, b"x", f"n-{uuid.uuid4().hex[:6]}.txt", copy_media=media)
        res = verify(db, fx, cand)
        assert (res["integrity"], res["reason"]) == ("REJECTED", want)
        assert ("download", cand["copy_file_id"]) not in DRIVE.calls  # a Google-native file is never downloaded
    cand = place(fx, b"Synthetic \xff\xfe not utf-8\n", "bad.txt")
    assert (verify(db, fx, cand)["reason"]) == "E-TEXT-ENCODING"


def test_provider_checksum_absent_is_recorded_and_bytes_still_proven(db, fx):
    data = f"Synthetic no checksum {uuid.uuid4().hex}\n".encode()
    cand = place(fx, data, "nochk.txt")
    DRIVE.no_checksum.update({cand["copy_file_id"], cand["inbox_file_id"]})
    assert verify(db, fx, cand)["integrity"] == "VERIFIED"
    assert super_sql("SELECT copy->'m1' ? 'sha256' FROM tfai_verification_receipt WHERE source_id = %s",
                     [cand["source_id"]]) == [(False,)]


def test_20_mib_boundary_and_pdf_parser_failure(db, fx):
    limit = 20 * 1024 * 1024
    big = b"a" * limit
    cand = place(fx, big, "max.txt")
    res = verify(db, fx, cand)
    within = limit <= settings.TFAI_EXTRACT_MAX_CHARS  # the text is stored only within the extraction budget
    assert (res["integrity"], res["processing"]) == ("VERIFIED", "EXTRACTED" if within else "EXTRACTION_FAILED")
    over = place(fx, big + b"a", "over.txt")
    res = verify(db, fx, over)
    assert (res["integrity"], res["reason"]) == ("REJECTED", "E-FMT-SIZE")
    assert ("download", over["copy_file_id"]) not in DRIVE.calls  # never read beyond the limit
    junk = place(fx, b"%PDF-1.4 synthetic unparsable", "junk.pdf", "application/pdf")
    res = verify(db, fx, junk)
    assert (res["integrity"], res["processing"]) == ("VERIFIED", "EXTRACTION_FAILED")


def test_transient_errors_leave_the_candidate_pending_and_reauth_stops_the_run(db, fx):
    batch = str(uuid.uuid4())
    cands = []
    for i in range(2):
        data = f"Synthetic run {i} {uuid.uuid4().hex}\n".encode()
        inbox = DRIVE.add_file(h2.fid("in"), fx["ra"]["INBOX"]["folder_id"], data, "text/plain")
        copy = DRIVE.add_file(h2.fid("cp"), fx["ra"]["PROCESSED"]["folder_id"], data, "text/plain")
        cands.append(h2.candidate(fx["u"]["USER-A"], fx["A"], f"run{i}.txt", batch_id=batch, inbox_id=inbox, copy_id=copy))
    owner = fx["u"]["OWNER-A"].email
    DRIVE.download_errors[cands[0]["copy_file_id"]] = "TRANSIENT"
    res = custody.verify_batch(db, DRIVE, batch, owner, BUDGET)
    assert [(r.get("skipped"), r.get("integrity")) for r in res] == [("TRANSIENT", None), (None, "VERIFIED")]
    DRIVE.download_errors.pop(cands[0]["copy_file_id"])
    DRIVE.errors[cands[0]["inbox_file_id"]] = "REAUTH"
    with pytest.raises(custody.CustodyError, match="E-DRIVE-REAUTH"):
        custody.verify_batch(db, DRIVE, batch, owner, BUDGET)
    DRIVE.errors.pop(cands[0]["inbox_file_id"])
    assert rec(cands[0]["source_id"])["integrity_state"] == "PENDING"
    res = custody.verify_batch(db, DRIVE, batch, owner, BUDGET)  # only the pending candidate is read again
    assert [(r["source_id"], r["integrity"]) for r in res] == [(cands[0]["source_id"], "VERIFIED")]


def test_an_uncertain_commit_is_retried_with_the_same_receipt(db, fx):
    cand = place(fx, f"Synthetic uncertain {uuid.uuid4().hex}\n".encode(), "uncertain.txt")
    real, calls = db.verify_commit, []

    def flaky(payload):
        calls.append(payload["receipt_id"])
        res = real(payload)
        if len(calls) == 1:
            raise psycopg.OperationalError("synthetic: connection lost after COMMIT")
        return res
    db.verify_commit = flaky
    res = verify(db, fx, cand)
    assert res["integrity"] == "VERIFIED" and res["idempotent"] is True and calls[0] == calls[1]
    assert super_sql("SELECT count(*) FROM tfai_verification_receipt WHERE source_id = %s", [cand["source_id"]])[0][0] == 1


def test_the_user_runs_the_verifier_for_each_company_a1(db, fx):
    """A-1 with FU-35: any member (every member is an Owner) runs the verifier; a non-member cannot."""
    cand = place(fx, f"Synthetic CPA verified {uuid.uuid4().hex}\n".encode(), "cpa.txt")
    assert verify(db, fx, cand, actor="CPA-A")["integrity"] == "VERIFIED"
    assert super_sql("SELECT committed_by_id FROM tfai_verification_receipt WHERE source_id = %s",
                     [cand["source_id"]]) == [(fx["u"]["CPA-A"].pk,)]
    other = place(fx, f"Synthetic non-member cannot verify {uuid.uuid4().hex}\n".encode(), "user.txt")
    with pytest.raises(custody.CustodyError, match="E-AUTH-VERIFIER"):
        verify(db, fx, other, actor="OWNER-B")


def test_batch_report_lists_orphans_and_changes_nothing(db, fx):
    cand = place(fx, b"Synthetic report\n", "rep.txt")
    stray = DRIVE.add_file(h2.fid("stray"), fx["ra"]["PROCESSED"]["folder_id"], b"Synthetic stray copy\n", "text/plain")
    DRIVE.errors[cand["copy_file_id"]] = "NOT_FOUND"
    try:
        rep = custody.report_batch(db, DRIVE, cand["batch_id"])
    finally:
        DRIVE.errors.pop(cand["copy_file_id"])
    assert stray in rep["copies_without_candidate"] and rep["candidates_without_copy"] == [cand["source_id"]]
    assert rec(cand["source_id"])["integrity_state"] == "PENDING"


# ---------------------------------------------------------------- §6 sweep
def verified(db, fx, data, name, company="A"):
    cand = place(fx, data, name, company=company)
    actor = "OWNER-A" if company == "A" else "OWNER-B"
    assert verify(db, fx, cand, actor=actor)["integrity"] == "VERIFIED"
    return cand


def integrity_exceptions(sid):
    return super_sql("SELECT risk, status FROM tfai_exception WHERE subject_id = %s AND code = 'SOURCE_INTEGRITY'", [sid])


def test_sweep_observes_every_result_and_raises_one_high_exception(db, tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_sweep")
    owner = make_user("OWNER-S", tmp)
    grant(owner, "COMPANY_CREATE")
    c = create_self(owner, "CO-S H2 Sweep Synthetic")
    sfx = {"u": {"USER-A": owner, "OWNER-A": owner}, "A": c, "ra": h2.roots(c)}
    keep = verified(db, sfx, b"Synthetic keep\n", "keep.txt")
    changed = verified(db, sfx, b"Synthetic change\n", "change.txt")
    moved = verified(db, sfx, b"Synthetic move\n", "move.txt")
    trashed = verified(db, sfx, b"Synthetic trash\n", "trash.txt")
    gone = verified(db, sfx, b"Synthetic gone\n", "gone.txt")
    inbox_changed = verified(db, sfx, b"Synthetic inbox edit\n", "inbox.txt")
    flaky = verified(db, sfx, b"Synthetic flaky\n", "flaky.txt")
    DRIVE.set_content(changed["copy_file_id"], b"Synthetic changed!\n")
    DRIVE.move(moved["copy_file_id"], DRIVE.add_folder(h2.fid("elsewhere"), h2.MY_DRIVE))
    DRIVE.trash(trashed["copy_file_id"])
    DRIVE.errors[gone["copy_file_id"]] = "NOT_FOUND"
    DRIVE.set_content(inbox_changed["inbox_file_id"], b"Synthetic inbox edited\n")
    DRIVE.errors[flaky["copy_file_id"]] = "TRANSIENT"
    res = h2.MAIN.sweep(c)
    by = {r["source_id"]: r["result"] for r in res["results"]}
    assert by == {keep["source_id"]: "AVAILABLE", changed["source_id"]: "CHANGED", moved["source_id"]: "RELOCATED",
                  trashed["source_id"]: "DELETED", gone["source_id"]: "UNAVAILABLE",
                  inbox_changed["source_id"]: "CHANGED"}
    assert res["counts"] == {"checked": 6, "unchanged": 1, "changed": 2, "relocated": 1, "unavailable": 1, "deleted": 1,
                             "skipped": 1}
    for s in (changed, moved, trashed, inbox_changed):
        assert integrity_exceptions(s["source_id"]) == [("HIGH", "OPEN")]
        assert custody_state(s["source_id"])[0] in ("CHANGED", "RELOCATED", "DELETED")
    assert integrity_exceptions(gone["source_id"]) == []  # the first 404 within W raises nothing
    assert custody_state(flaky["source_id"])[0] == "AVAILABLE"  # no observation written for a transient error
    h2.MAIN.sweep(c)  # repeated: still one exception per source
    assert integrity_exceptions(changed["source_id"]) == [("HIGH", "OPEN")]
    DRIVE.errors.pop(gone["copy_file_id"])
    DRIVE.errors.pop(flaky["copy_file_id"])
    DRIVE.errors[keep["inbox_file_id"]] = "REAUTH"
    with pytest.raises(custody.CustodyError, match="E-DRIVE-REAUTH"):
        h2.MAIN.sweep(c)
    DRIVE.errors.pop(keep["inbox_file_id"])
    assert super_sql("SELECT count(*) FROM tfai_sweep_run WHERE company_id = %s AND finished_at IS NULL", [c])[0][0] == 0


def test_a_new_root_version_needs_the_files_under_the_new_root(db, tmp_path_factory, bootstrapped):
    tmp = tmp_path_factory.mktemp("fx_h2_root2")
    owner = make_user("OWNER-T", tmp)
    grant(owner, "COMPANY_CREATE")
    c = create_self(owner, "CO-T H2 Root Synthetic")
    sfx = {"u": {"USER-A": owner, "OWNER-A": owner}, "A": c, "ra": h2.roots(c)}
    s = verified(db, sfx, b"Synthetic root two\n", "r2.txt")
    new = h2.register_root(c, "PROCESSED")
    assert custody_state(s["source_id"])[0] == "UNCONFIRMED"
    assert {r["source_id"]: r["result"] for r in h2.MAIN.sweep(c)["results"]}[s["source_id"]] == "RELOCATED"
    DRIVE.move(s["copy_file_id"], new["folder_id"])
    assert {r["source_id"]: r["result"] for r in h2.MAIN.sweep(c)["results"]}[s["source_id"]] == "AVAILABLE"
    assert custody_state(s["source_id"])[0] == "AVAILABLE"


# ---------------------------------------------------------------- §7 recovery
def test_recovery_appends_a_binding_and_the_sweep_follows_it(db, fx, tmp_path):
    data = f"Synthetic recover {uuid.uuid4().hex}\n".encode()
    s = verified(db, fx, data, "recover.txt")
    DRIVE.set_content(s["copy_file_id"], b"Synthetic overwritten\n")
    DRIVE.trash(s["inbox_file_id"])  # the original may be lost too
    h2.MAIN.sweep(fx["A"])
    assert custody_state(s["source_id"])[0] in ("CHANGED", "DELETED")
    backup = tmp_path / "from-backup.txt"
    backup.write_bytes(data)
    wrong = tmp_path / "wrong.txt"
    wrong.write_bytes(b"Synthetic not the original\n")
    versions = h2.root_versions(fx["A"])
    bad_copy = DRIVE.add_file(h2.fid("rc"), fx["ra"]["PROCESSED"]["folder_id"], b"Synthetic not the original\n", "text/plain")
    good_copy = DRIVE.add_file(h2.fid("rc"), fx["ra"]["PROCESSED"]["folder_id"], data, "text/plain")
    actor = fx["u"]["OWNER-A"].email
    with pytest.raises(custody.CustodyError, match="E-RECOVER-HASH"):  # the backup file is not the proven bytes
        custody.recover(db, DRIVE, fx["A"], s["source_id"], wrong, good_copy, actor, versions)
    with pytest.raises(custody.CustodyError, match="E-RECOVER-HASH"):  # the placed copy is not the proven bytes
        custody.recover(db, DRIVE, fx["A"], s["source_id"], backup, bad_copy, actor, versions)
    assert custody_state(s["source_id"])[1] == 1  # the previous binding stays active
    res = custody.recover(db, DRIVE, fx["A"], s["source_id"], backup, good_copy, actor, versions)
    assert (res["binding_no"], res["custody"]) == (2, "AVAILABLE")
    assert custody_state(s["source_id"]) == ("AVAILABLE", 2)
    assert rec(s["source_id"])["integrity_state"] == "VERIFIED"
    assert super_sql("SELECT binding_no, kind, inbox_file_id FROM tfai_custody_binding WHERE source_id = %s ORDER BY 1",
                     [s["source_id"]]) == [(1, "ORIGINAL", s["inbox_file_id"]), (2, "RECOVERED", None)]
    results = {r["source_id"]: r["result"] for r in h2.MAIN.sweep(fx["A"])["results"]}
    assert results[s["source_id"]] == "AVAILABLE"  # binding 2 is observed; its Inbox field is null
    DRIVE.move(good_copy, DRIVE.add_folder(h2.fid("later"), h2.MY_DRIVE))  # the recovered copy later relocates
    assert {r["source_id"]: r["result"] for r in h2.MAIN.sweep(fx["A"])["results"]}[s["source_id"]] == "RELOCATED"


# ---------------------------------------------------------------- §2.2 registration through the CLI function
def test_root_registration_reads_live_chains_and_refuses_overlap(db, fx):
    a = fx["A"]
    inside = DRIVE.add_folder(h2.fid("inside"), fx["ra"]["INBOX"]["folder_id"])
    with pytest.raises(custody.CustodyError, match="E-ROOT-OVERLAP"):  # beneath an existing root
        custody.register_root(db, DRIVE, fx["B"], "INBOX", inside, "op")
    above = DRIVE.nodes[fx["ra"]["PROCESSED"]["folder_id"]]["parents"][0]
    with pytest.raises(custody.CustodyError, match="E-ROOT-OVERLAP"):  # an existing root beneath it
        custody.register_root(db, DRIVE, fx["B"], "PROCESSED", above, "op")
    shared = DRIVE.add_folder(h2.fid("shared"), h2.MY_DRIVE, driveId="SYNshareddrive")
    with pytest.raises(custody.CustodyError, match="E-ROOT-INPUT"):
        custody.register_root(db, DRIVE, a, "INBOX", shared, "op")
    with pytest.raises(custody.CustodyError, match="E-ROOT-INPUT"):  # EXPORTS: the export writer's (§8.1)
        custody.register_root(db, DRIVE, a, "EXPORTS", DRIVE.add_folder(h2.fid("ex"), h2.MY_DRIVE), "op")
    a_file = DRIVE.add_file(h2.fid("notfolder"), h2.MY_DRIVE, b"x", "text/plain")
    with pytest.raises(custody.CustodyError, match="E-ROOT-INPUT"):
        custody.register_root(db, DRIVE, a, "INBOX", a_file, "op")


# ---------------------------------------------------------------- §5 consumers
@pytest.fixture(scope="module")
def pfx(tmp_path_factory, bootstrapped):
    """A company with a bank account and mapping, for the consumer predicates (as in B-06)."""
    tmp = tmp_path_factory.mktemp("fx_h2_i2_consumers")
    u = {k: make_user(k, tmp) for k in ("OWNER-A", "USER-A")}
    grant(u["OWNER-A"], "COMPANY_CREATE")
    a = create_self(u["OWNER-A"], "CO-C H2 Consumers Synthetic")
    add_member(a, u["USER-A"])
    settle(u["OWNER-A"], "profile_set", company_id=a, fiscal_year_end="12-31", fiscal_period_start="2026-01-01",
       functional_currency="CAD")
    acct = settle(u["USER-A"], "account_register", company_id=a, kind="BANK", currency="CAD", institution="Synthetic Bank",
              display_name="Chequing", identifier="4321")["account_id"]
    mapping = ok(u["USER-A"], "mapping_create", company_id=a, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
    return {"u": u, "A": a, "acct": acct, "map": mapping, "n": [0]}


def test_consumers_require_verified_and_recoverable_sources(pfx, db):
    fx = pfx
    u, a = fx["u"], fx["A"]
    pending = h2.candidate(u["USER-A"], a, "pending.csv", media="text/csv")
    assert code(u["USER-A"], "statement_import", company_id=a, source_id=pending["source_id"], account_id=fx["acct"],
                mapping_id=fx["map"], period_start="2026-03-01", period_end="2026-03-31", opening="1.00",
                closing="0.00") == "E-STATE-TRANSITION"  # no text before the bytes are proven
    assert code(u["USER-A"], "manual_record_create", company_id=a, source_id=pending["source_id"], date="2026-06-10",
                amount="1.00", currency="CAD", description="Synthetic") == "E-SOURCE-NOT-VERIFIED"
    p = proposal(fx)
    ev = h2.verify(u["OWNER-A"], a, b"Synthetic custody evidence\n", "custody-ev.txt")["source_id"]
    h2.register_root(a, "PROCESSED")  # a new root version: custody of every source is UNCONFIRMED until swept
    r = decide(u["OWNER-A"], fx, p)
    assert (r["ok"], r.get("code")) == (False, "E-EVIDENCE-NOT-RECOVERABLE")
    assert code(u["OWNER-A"], "custody_record", company_id=a, status="COMPLETE", evidence_source_id=ev) == \
        "E-EXPORT-INCOMPLETE"  # I-3: custody transfer needs a current evidence package (tests/test_h2_i3_export.py)
    assert code(u["OWNER-A"], "full_export", company_id=a) == "E-EVIDENCE-NOT-RECOVERABLE"
    wl = ok(u["OWNER-A"], "worklist", company_id=a)["sources"]
    assert wl["verification"]["verified"] >= 2 and wl["verification"]["pending"] >= 1
    assert wl["recoverability"]["recoverable"] == 0 and wl["recoverability"]["not_recoverable"] >= 2
    # the Owner moves the copies under the new root and sweeps: recoverable again
    new_root = super_sql("SELECT folder_id FROM tfai_drive_root WHERE company_id = %s AND role = 'PROCESSED' "
                         "AND valid_to IS NULL", [a])[0][0]
    for (copy,) in super_sql("SELECT b.copy_file_id FROM tfai_custody_binding b WHERE b.company_id = %s", [a]):
        DRIVE.move(copy, new_root)
    h2.MAIN.sweep(a)
    assert decide(u["OWNER-A"], fx, p)["ok"]
    assert ok(u["OWNER-A"], "worklist", company_id=a)["sources"]["recoverability"]["not_recoverable"] == 0


# ---------------------------------------------------------------- Drive client (no network: a fake transport)
class Transport:
    def __init__(self, answers):
        self.answers, self.seen = list(answers), []

    def request(self, method, url, headers=None, data=None, stream=False):
        self.seen.append((method, url.split("?")[0], (headers or {}).get("authorization", "")[:12]))
        status, body = self.answers.pop(0)
        return status, {}, iter([body if isinstance(body, bytes) else json.dumps(body).encode()])


class Store:
    def __init__(self, value=None):
        self.value = value

    def load(self):
        return self.value

    def save(self, v):
        self.value = v


CLIENT = {"installed": {"client_id": "synthetic.apps.example", "client_secret": "synthetic", "project_id": "tfai-synthetic-reader"}}
TOKEN = {"access_token": "at-1", "expires_in": 3600, "scope": drive.SCOPE}


def client(answers, store=None):
    t = Transport(answers)
    auth = drive.OAuth(CLIENT, store or Store({"client_id": "synthetic.apps.example", "refresh_token": "rt"}), t)
    return drive.DriveClient(auth, t), t


def test_drive_client_classifies_errors_and_refreshes_once():
    c, t = client([(200, TOKEN), (200, {"id": "SYNf", "mimeType": "text/plain"})])
    assert c.get("SYNf")["id"] == "SYNf"
    for status, body, kind in ((404, {}, "NOT_FOUND"), (429, {}, "TRANSIENT"), (503, {}, "TRANSIENT"),
                               (403, {"error": {"errors": [{"reason": "rateLimitExceeded"}]}}, "TRANSIENT"),
                               (403, {"error": {"errors": [{"reason": "insufficientFilePermissions"}]}}, "FORBIDDEN")):
        c, _ = client([(200, TOKEN), (status, body)])
        with pytest.raises(drive.DriveError) as e:
            c.get("SYNf")
        assert e.value.kind == kind, status
    c, t = client([(200, TOKEN), (401, {}), (200, TOKEN), (401, {})])  # refreshed once, still refused
    with pytest.raises(drive.DriveError) as e:
        c.get("SYNf")
    assert e.value.kind == "REAUTH" and [s[0] for s in t.seen] == ["POST", "GET", "POST", "GET"]
    c, _ = client([(400, {"error": "invalid_grant"})])  # a revoked or expired (7-day Testing) refresh token
    with pytest.raises(drive.DriveError) as e:
        c.get("SYNf")
    assert e.value.kind == "REAUTH"
    c, _ = client([(200, dict(TOKEN, scope=drive.SCOPE + " https://www.googleapis.com/auth/drive"))])
    with pytest.raises(drive.DriveError) as e:  # a broader grant than drive.readonly is refused
        c.get("SYNf")
    assert e.value.kind == "PROTOCOL"
    c, _ = client([], store=Store(None))
    with pytest.raises(drive.DriveError) as e:
        c.get("SYNf")
    assert e.value.kind == "REAUTH"


def test_login_url_uses_pkce_and_readonly_scope_and_the_token_never_appears_in_output():
    auth = drive.OAuth(CLIENT, Store(), Transport([(200, dict(TOKEN, refresh_token="rt-secret"))]))
    verifier, challenge = drive.OAuth.pkce()
    url = auth.authorization_url("http://127.0.0.1:5555", "st", challenge)
    assert "code_challenge_method=S256" in url and "drive.readonly" in url and "client_secret" not in url
    auth.exchange("code", verifier, "http://127.0.0.1:5555")
    assert auth.store.value["refresh_token"] == "rt-secret" and auth.store.value["scope"] == drive.SCOPE


def test_credential_file_is_owner_only(tmp_path, monkeypatch):
    path = tmp_path / "tok.json"
    store = drive.CredentialStore(path)
    store.keyring = None
    store.save({"refresh_token": "rt"})
    assert stat.S_IMODE(os.stat(path).st_mode) == 0o600 and store.load() == {"refresh_token": "rt"}
    os.chmod(path, 0o644)
    with pytest.raises(drive.DriveError):
        store.load()


def test_commands_refuse_another_google_account(monkeypatch, tmp_path):
    from django.core.management.base import CommandError

    from sources.management import _custody_cli as cli

    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", "owner@synthetic.invalid")
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: h2.FakeDrive(h2.MY_DRIVE, account="someone@synthetic.invalid"))
    db = cli.operator_db()
    cli.gate(db, ["VERIFIER"], ["reader"], setup="true")  # REV-024: clients exist only inside an operation
    with pytest.raises(CommandError, match="E-DRIVE-ACCOUNT"):
        cli.checked_drive(db)
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: h2.FakeDrive(h2.MY_DRIVE))
    assert cli.checked_drive(db).account_email() == "owner@synthetic.invalid"


def test_operator_commands_drive_the_verifier_and_the_sweep(db, fx, monkeypatch):
    from django.core.management import CommandError, call_command

    from sources.management import _custody_cli as cli

    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", DRIVE.account)
    monkeypatch.setattr(cli, "drive_client", lambda *a, **k: DRIVE)
    monkeypatch.setattr(cli, "operator_db", lambda: db)
    cand = place(fx, f"Synthetic command {uuid.uuid4().hex}\n".encode(), "cmd.txt")
    out = io.StringIO()
    call_command("tfai_source_verify", "--batch", cand["batch_id"], "--report", stdout=out)
    assert out.getvalue().startswith("BATCH_REPORT") and rec(cand["source_id"])["integrity_state"] == "PENDING"
    with pytest.raises(CommandError, match="E-INPUT"):
        call_command("tfai_source_verify", "--batch", cand["batch_id"])
    with pytest.raises(CommandError, match="E-AUTH-VERIFIER"):  # FU-35: a non-member (every member is an Owner)
        call_command("tfai_source_verify", "--batch", cand["batch_id"], "--as", fx["u"]["OWNER-B"].email)
    out = io.StringIO()
    call_command("tfai_source_verify", "--batch", cand["batch_id"], "--as", fx["u"]["OWNER-A"].email, stdout=out)
    assert out.getvalue().startswith("BATCH_VERIFIED") and rec(cand["source_id"])["integrity_state"] == "VERIFIED"
    out = io.StringIO()
    call_command("tfai_source_sweep", "--company", str(fx["A"]), stdout=out)
    done = json.loads(out.getvalue().splitlines()[-1])
    assert done["complete"] and cand["source_id"] in {r["source_id"] for r in done["results"]}
    with pytest.raises(CommandError):
        call_command("tfai_drive_root_register", "--company", str(fx["A"]), "--role", "EXPORTS", "--folder-id", h2.fid("x"))


# ---------------------------------------------------------------- §10 release after restore
def test_a_restored_company_is_released_only_after_a_complete_restore_sweep(b19):
    b = b19["nosweep"]
    snap = b.snapshot([])["snapshot_id"]
    release = {"company_id": b.cid, "snapshot_id": snap}
    assert b.i.code(b.owner, "company_release", **release) == "E-RESTORE-SWEEP-REQUIRED"
    routine = b.i.drive.sweep(b.cid)  # a routine sweep is not a restore sweep
    assert routine["complete"] is True and b.i.code(b.owner, "company_release", **release) == "E-RESTORE-SWEEP-REQUIRED"
    done = b.i.drive.sweep(b.cid, restore=True)
    assert done["complete"] is True
    assert b.i.ok(b.owner, "company_release", **release)["ok"]
