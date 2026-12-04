"""REV-025 corrections (TFAI-MVP-REV-CHATGPT-025): regression cases for the residual failures of H2I-B03 and H2I-B04,
each traced with ``@finding``, and for advice H2L-N02 (the MCP entry consumes its proof only after the write fence).
The H2L-N01 changes (backend-specific waits, the pause right after the source check with a successful-upload control)
are in tests/test_h2_r24_corrections.py. Synthetic data only; no Google request is made."""
import io
import json
import uuid

import psycopg
import pytest
from django.conf import settings
from django.core.management import CommandError, call_command

from operations import admission
from sources import drive
from sources.management import _custody_cli as cli

from . import pidtrack
from . import test_h2_i5_admission as i5
from . import test_h2_r22_corrections as r22
from .conftest import TEST_CHANNEL_KEY, TEST_DRIVE_ACCOUNT, TEST_PROJECTS, super_dsn, super_sql
from .mcp import cred_of
from .pidtrack import Op
from .test_h2_i5_admission import REPO, FakeGitHub
from .test_h2_r22_corrections import binding
from .test_h2_r23_corrections import d16, placed_candidate, until
from .test_h2_r24_corrections import bound5, proof

FINDINGS = ["H2I-B03", "H2I-B04"]
fx, reviews = r22.fx, r22.reviews
TRACE = {}
APPROVED, UNAPPROVED = TEST_PROJECTS[0], "tfai-unapproved-project"


def finding(*ids):
    def mark(fn):
        for i in ids:
            assert i in FINDINGS, i
            TRACE.setdefault(i, []).append(fn.__name__)
        return fn
    return mark


@pytest.fixture(autouse=True)
def _track_backends(monkeypatch):
    pidtrack.install(monkeypatch)


# ---------------------------------------------------------------- H2I-B03 the effective OAuth client
def installed(project, client_id="synthetic-r25.apps.example"):
    return {"client_id": client_id, "client_secret": "synthetic", "project_id": project}


# client files whose project, as the pre-REV-025 gate read it, is the approved one, while the client actually built
# from them (or a strict reader) is another one, or is not one Desktop-app client at all
AMBIGUOUS = {
    "metadata-first": json.dumps({"meta": {"project_id": APPROVED}, "installed": installed(UNAPPROVED)}),
    "top-level-project": json.dumps({"installed": {"client_id": "synthetic-r25.apps.example"}, "project_id": APPROVED}),
    "duplicate-installed": ('{"installed": ' + json.dumps(installed(APPROVED)) + ', "installed": '
                            + json.dumps(installed(UNAPPROVED)) + "}"),
    "web-client": json.dumps({"web": installed(APPROVED)}),
    "unknown-field": json.dumps({"installed": {**installed(APPROVED), "quota_project_id": UNAPPROVED}}),
}


@pytest.fixture()
def no_google(monkeypatch):
    """Records every OAuth client constructed and every HTTPS request attempted; a request is refused."""
    built, requests = [], []
    init = drive.OAuth.__init__

    def record_init(self, client, *a, **k):
        init(self, client, *a, **k)
        built.append(self.project_id)

    def request(self, method, url, *a, **k):
        requests.append(url)
        raise drive.DriveError("REAUTH", "synthetic: no Google request in tests")
    monkeypatch.setattr(drive.OAuth, "__init__", record_init)
    monkeypatch.setattr(drive.UrllibTransport, "request", request)
    monkeypatch.setenv("TFAI_DRIVE_ACCOUNT", TEST_DRIVE_ACCOUNT)
    return {"built": built, "requests": requests}


def client_file(tmp_path, monkeypatch, var, text):
    f = tmp_path / f"{var}-{uuid.uuid4().hex[:6]}.json"
    f.write_text(text)
    monkeypatch.setenv(var, str(f))


@finding("H2I-B03")
@pytest.mark.parametrize("form", sorted(AMBIGUOUS))
def test_a_client_file_whose_effective_client_differs_from_the_checked_project_refuses_before_any_google_request(
        fx, no_google, tmp_path, monkeypatch, form):
    c = placed_candidate(fx, f"r25-{form}.txt")
    client_file(tmp_path, monkeypatch, "TFAI_DRIVE_CLIENT_FILE", AMBIGUOUS[form])
    with pytest.raises(CommandError, match="E-DRIVE-CLIENT"):
        call_command("tfai_source_verify", batch=c["batch_id"], report=True, stdout=io.StringIO())
    assert no_google == {"built": [], "requests": []}


@finding("H2I-B03")
@pytest.mark.parametrize("writer", [False, True])
def test_the_sign_in_refuses_an_ambiguous_client_file_before_the_consent_address(fx, no_google, tmp_path, monkeypatch,
                                                                                  writer):
    var = "TFAI_DRIVE_WRITER_CLIENT_FILE" if writer else "TFAI_DRIVE_CLIENT_FILE"
    client_file(tmp_path, monkeypatch, var, AMBIGUOUS["metadata-first"])
    out = io.StringIO()
    with pytest.raises(CommandError, match="E-DRIVE-CLIENT"):
        call_command("tfai_drive_login", writer=writer, stdout=out)
    assert "accounts.google.com" not in out.getvalue() and no_google == {"built": [], "requests": []}


@finding("H2I-B03")
def test_admission_reads_the_client_projects_with_the_same_strict_parser(tmp_path, monkeypatch):
    from operations.management.commands import tfai_real_data_admit
    client_file(tmp_path, monkeypatch, "TFAI_DRIVE_CLIENT_FILE", json.dumps({"installed": installed(APPROVED)}))
    client_file(tmp_path, monkeypatch, "TFAI_DRIVE_WRITER_CLIENT_FILE", AMBIGUOUS["metadata-first"])
    with pytest.raises(CommandError, match="E-ADMIT-CONFIG: E-DRIVE-CLIENT"):
        tfai_real_data_admit.project_ids()


@finding("H2I-B03")
def test_a_canonical_client_file_builds_exactly_the_client_the_operation_approved(fx, no_google, tmp_path, monkeypatch):
    """The positive control: the gate opens the operation with the project and the hash of the normalized
    configuration, and the client is built from exactly that configuration (the actual command reaches the client
    and is refused only by the synthetic transport, never by the configuration)."""
    canonical = {"installed": {**installed(APPROVED), "auth_uri": "https://accounts.google.com/o/oauth2/auth",
                               "redirect_uris": ["http://localhost"]}}
    client_file(tmp_path, monkeypatch, "TFAI_DRIVE_CLIENT_FILE", json.dumps(canonical, indent=2))
    normalized = {"installed": installed(APPROVED)}
    db = cli.operator_db()
    cli.gate(db, ["VERIFIER"], ["reader"], company_id=str(fx["A"]))
    assert db.config["clients"]["reader"] == normalized
    row = super_sql("SELECT client_projects, client_files FROM tfai_op_operation WHERE id = %s",
                    [db.operation["operation_id"]])[0]
    assert row == ({"reader": APPROVED}, {"reader": drive.client_digest(normalized)})
    auth = cli.drive_client(db).auth
    assert (auth.project_id, auth.client_id) == (APPROVED, "synthetic-r25.apps.example")
    no_google["built"].clear()
    c = placed_candidate(fx, "r25-canonical.txt")
    with pytest.raises(CommandError) as e:
        call_command("tfai_source_verify", batch=c["batch_id"], report=True, stdout=io.StringIO())
    assert "E-DRIVE-CLIENT" not in str(e.value) and "E-COMPLIANCE-CONFIG" not in str(e.value)
    assert no_google["built"] == [APPROVED]


# ---------------------------------------------------------------- H2I-B04 malformed records never disappear
@pytest.fixture()
def strict(reviews):
    """Later D-16 records on the synthetic repository: P closes H2-B05; then one newer record per malformed form;
    the final implementation review F is APPROVE and silent on H2-B05."""
    rv = reviews
    c0, c1 = rv["c0"], rv["c1"]
    bodies = {
        "P": d16("TFAI-REV-SYN-040", c1, "| H2-B05 | CLOSED |\n", "REQUEST_CHANGES"),
        "NOSTATE": d16("TFAI-REV-SYN-041", c1, "| H2-B05 |\n", "REQUEST_CHANGES"),
        "NOSTATE_TAB": d16("TFAI-REV-SYN-042", c1, "H2-B05\n", "REQUEST_CHANGES").replace("H2-B05\n", "H2-B05\t\n"),
        "F": d16("TFAI-REV-SYN-043", c1, "| H2-B02 | NOT REOPENED |\n"),
        "COMMIT2": d16("TFAI-REV-SYN-044", c1, "| H2-B05 | CLOSED |\n").replace(
            f"| Commit reviewed | `{c1}` |", f"| Commit reviewed | `{c1}` | `{c0}` |"),
        "VERDICT2": d16("TFAI-REV-SYN-045", c1, "| H2-B05 | CLOSED |\n").replace(
            "| Verdict | APPROVE |", "| Verdict | APPROVE | REQUEST_CHANGES |"),
        "VERDICTX": d16("TFAI-REV-SYN-046", c1, "| H2-B05 | CLOSED |\n").replace(
            "| Verdict | APPROVE |", "| Verdict | APPROVE — REQUEST_CHANGES |"),
    }
    recs = {k: (b.splitlines()[0].split()[1], 160 + 2 * i, b) for i, (k, b) in enumerate(bodies.items())}
    c3 = i5.commit_files(rv["repo"], {f"docs/reviews/independent/{rid}.md": i5.stored(body)
                                      for rid, _, body in recs.values()}, "REV-025 strict-format records")
    gh = FakeGitHub()
    gh.comments = dict(rv["gh"].comments)
    for rid, cn, body in recs.values():
        gh.add(cn, f"REVIEW-REQUEST {rid}\n**Commit to review:** `{c1[:7]}`\n")
        gh.add(cn + 1, body)
    base = [dict(r) for r in rv["list"]["records"]]
    base[-1]["implementation_review"] = False

    def lst(*keys):
        out = list(base)
        for k in keys:
            rid, cn, _ = recs[k]
            out.append({"id": rid, "kind": "D16", "repository": REPO, "pr": 10, "request_comment_id": cn,
                        "record_comment_id": cn + 1, "provenance_confirmed": True, "implementation_review": k == keys[-1]})
        return {**rv["list"], "records": out}
    return {**rv, "c3": c3, "gh": gh, "lst": lst, "recs": recs}


def refused(sq, lst):
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(sq["repo"], lst, sq["c3"], sq["gh"])
    return str(e.value)


@finding("H2I-B04")
@pytest.mark.parametrize("newer", ["NOSTATE", "NOSTATE_TAB"])
def test_a_newer_row_without_a_state_after_an_earlier_closure_refuses(strict, newer):
    msg = refused(strict, strict["lst"]("P", newer, "F"))
    assert f"{strict['recs'][newer][0]}: malformed disposition for H2-B05" in msg, msg


@finding("H2I-B04")
def test_an_extra_conflicting_commit_cell_refuses(strict):
    rid = strict["recs"]["COMMIT2"][0]
    assert f"{rid}: malformed 'Commit reviewed' row" in refused(strict, strict["lst"]("P", "COMMIT2"))


@finding("H2I-B04")
@pytest.mark.parametrize("final", ["VERDICT2", "VERDICTX"])
def test_an_ambiguous_final_verdict_refuses(strict, final):
    rid = strict["recs"][final][0]
    msg = refused(strict, strict["lst"]("P", final))
    assert f"{rid}: malformed 'Verdict'" in msg and "verdict APPROVE)" not in msg, msg


@finding("H2I-B04")
def test_the_header_rows_of_the_supported_formats_parse_exactly():
    assert admission.verdict("| Verdict | **APPROVE** |\n") == "APPROVE"
    assert admission.verdict("Verdict\tREQUEST_CHANGES\n") == "REQUEST_CHANGES"  # the legacy tab format (REV-018)
    assert admission.single_reviewed_commit("Commit reviewed\taf6e077b46801234d2df5efc9a2e99ec401ed2df\n") == \
        "af6e077b46801234d2df5efc9a2e99ec401ed2df"
    for bad in ("| Verdict | APPROVE_PENDING |\n", "| Verdict |  |\n", "| Verdict | APPROVE | |  x |\n"):
        with pytest.raises(admission.Ambiguous):
            admission.verdict(bad)


@finding("H2I-B04")
def test_the_real_records_rev022_to_rev025_parse_and_link_with_their_open_findings():
    """REV-025 H2I-B04: the real records REV-022 to REV-025 and their real request comments pass every parser and
    linkage check (single designation equal to the reviewed commit, single header rows, strict states, no duplicate
    or malformed row, review order). Admission is refused only for what is really outstanding: D-15, the findings
    REV-025 leaves PARTIALLY_CLOSED or OPEN, and a final review that is REQUEST_CHANGES."""
    for n, states in ((22, {"H2I-B01": "OPEN", "H2I-B04": "OPEN"}),
                      (23, {"H2I-B01": "CLOSED", "H2I-B04": "PARTIALLY_CLOSED", "H2J-B01": "OPEN"}),
                      (24, {"H2I-B02": "PARTIALLY_CLOSED", "H2I-B07": "PARTIALLY_CLOSED", "H2J-B01": "CLOSED"}),
                      (25, {"H2I-B02": "CLOSED", "H2I-B03": "PARTIALLY_CLOSED", "H2I-B04": "PARTIALLY_CLOSED",
                            "H2I-B07": "CLOSED", "H2-B11": "OPEN", "H2R3-B05": "OPEN", "H2R4-B04": "OPEN"})):
        _, body = admission.stored_body(settings.BASE_DIR, "HEAD", f"TFAI-MVP-REV-CHATGPT-0{n}")
        disp, conflicts, malformed, duplicates = admission.dispositions(body)
        assert (conflicts, malformed, duplicates) == (set(), set(), set())
        assert {f: disp[f] for f in states} == states
    root, store, lst, gh = i5.real_reviews(25)
    with pytest.raises(admission.AdmissionRefused) as e:
        admission.check_reviews(root, lst, store, gh)
    problems = str(e.value).split("; ")
    assert problems == ([f"TFAI-MVP-REV-CHATGPT-0{n}: required by D-15 but missing from the required-review list"
                         for n in (14, 15, 16)]
                        + [f"TFAI-MVP-REV-CHATGPT-025: the final review does not dispose of outstanding {f}"
                           for f in ("H2-B11", "H2I-B03", "H2I-B04", "H2R3-B05", "H2R4-B04")]
                        + ["H2-B11: latest disposition OPEN", "H2I-B03: latest disposition PARTIALLY_CLOSED",
                           "H2I-B04: latest disposition PARTIALLY_CLOSED", "H2R3-B05: latest disposition OPEN",
                           "H2R4-B04: latest disposition OPEN",
                           "TFAI-MVP-REV-CHATGPT-025: the implementation review must be the last record and its "
                           "verdict APPROVE (verdict REQUEST_CHANGES)"])


# ---------------------------------------------------------------- H2L-N02 the proof is consumed only by a runnable call
def nonce_seen(prf):
    return bool(super_sql("SELECT 1 FROM tfai_channel_nonce WHERE nonce = %s", [prf["nonce"]]))


def test_a_call_refused_in_maintenance_does_not_consume_its_proof(fx):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    inp = {"company_id": str(a), "batch_id": str(uuid.uuid4())}
    prf = proof(cred, "source_batch_open", "claude-client")
    super_sql("UPDATE tfai_instance SET mode = 'MAINTENANCE' WHERE id = 1")
    try:
        assert bound5(cred, "source_batch_open", inp, prf)["code"] == "E-MAINTENANCE"
        assert not nonce_seen(prf)
        listed = proof(cred, "company_list", "claude-client")  # a read-only call still runs, and records its proof
        assert bound5(cred, "company_list", {}, listed)["ok"] and nonce_seen(listed)
    finally:
        super_sql("UPDATE tfai_instance SET mode = 'NORMAL' WHERE id = 1")
    assert bound5(cred, "source_batch_open", inp, prf)["ok"] and nonce_seen(prf)  # the same proof, now runnable


def test_a_call_that_waited_through_a_deployment_transition_does_not_consume_its_proof(fx):
    o, a = fx["owner"], fx["A"]
    cred = {**cred_of(o), "client_id": "claude-client"}
    inp = {"company_id": str(a), "batch_id": str(uuid.uuid4())}
    prf, old = proof(cred, "source_batch_open", "claude-client"), binding()
    hold = psycopg.connect(super_dsn())
    try:
        hold.execute("SELECT pg_advisory_xact_lock(tfai_backup_lock_key())")  # a transition holds the fence
        call = Op(lambda: bound5(cred, "source_batch_open", inp, prf))
        until(lambda: call.done.is_set() or pidtrack.blocked(call, hold.info.backend_pid), "the call to wait")
        assert not call.done.is_set(), (call.result, call.error)
        hold.execute("UPDATE tfai_instance SET deploy_epoch = deploy_epoch + 1 WHERE id = 1")
    finally:
        hold.commit()
        hold.close()
    assert call.get()["code"] == "E-BINDING-MISMATCH" and not nonce_seen(prf)
    assert binding()["deploy_epoch"] == old["deploy_epoch"] + 1
    assert bound5(cred, "source_batch_open", inp, prf)["ok"]  # the same proof, under the current binding


def test_the_channel_key_is_not_readable_by_the_runtime_and_is_verifiable_without_change(fx, monkeypatch):
    # the runtime login cannot read the key or the nonces; they are readable only by the function owner tfai_svc and
    # by the Operator role tfai_migrator that owns every table (and could already redefine any function)
    for table in ("tfai_channel_key", "tfai_channel_nonce"):
        assert super_sql("SELECT has_table_privilege('tfai_app', %s, 'SELECT'), "
                         "has_table_privilege('tfai_app', %s, 'INSERT')", [table, table])[0] == (False, False)
        holders = {r[0] for r in super_sql(
            "SELECT DISTINCT r.rolname FROM pg_class c, aclexplode(c.relacl) a JOIN pg_roles r ON r.oid = a.grantee "
            "WHERE c.oid = %s::regclass", [f"public.{table}"])}
        assert holders == {"tfai_migrator", "tfai_svc"}, holders
    before = super_sql("SELECT fingerprint, set_at FROM tfai_channel_key")
    out = io.StringIO()
    call_command("tfai_channel_key", verify=True, stdout=out)
    assert out.getvalue().startswith("CHANNEL_KEY_MATCH fingerprint=") and TEST_CHANNEL_KEY not in out.getvalue()
    monkeypatch.setenv("TFAI_CHANNEL_KEY", "11" * 32)
    with pytest.raises(CommandError, match="E-CHANNEL-KEY-MISMATCH"):
        call_command("tfai_channel_key", verify=True, stdout=io.StringIO())
    assert super_sql("SELECT fingerprint, set_at FROM tfai_channel_key") == before


# ---------------------------------------------------------------- traceability
def test_every_rev025_finding_has_regression_cases():
    missing = [f for f in FINDINGS if f not in TRACE]
    assert not missing, f"no regression case for {missing}"
